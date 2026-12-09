extends RefCounted
## Replay recorder: fixed-size ring buffer of flight frames.
##
## JP: リプレイの記録(SPECS/replay.md R1)。自機の状態を、30 Hz のフレームとして、
## 固定長のリング・バッファに入れる。一杯になったら、古いものから捨てる(直近の
## CAPACITY_S 秒が残る)。保存は `replay_file.gd`。
##
## 記録するのは「結果」: 位置・姿勢・速度・角速度(回転座標系)と、動翼の実際の値
## (`F16Flight.surfaces()` = FCS の後。指令ではない)・LEF・フラップ・エアブレーキ・推力。
## 再生は、記録をなぞる(物理を再計算しない)。
##
## 物理は変えない・読むだけ。F16Flight には触らない(状態を読む)。

## 1 フレームの doubles の数と、各項目の位置
const STRIDE := 25
const F_T := 0            # 記録の経過時間(s)
const F_POS := 1          # 位置 x, y, z(回転座標系)
const F_QUAT := 4         # 姿勢 x, y, z, w
const F_VEL := 8          # 速度 x, y, z
const F_OMEGA := 11       # 角速度 p, q, r(機体軸)
const F_DH := 14          # 水平尾翼(度)
const F_DA := 15          # 補助翼(度)
const F_DR := 16          # 方向舵(度)
const F_LEF := 17         # 前縁フラップ(度)
const F_FLAP := 18        # 後縁フラップ(度)
const F_BRAKE := 19       # エアブレーキ(0〜1)
const F_THRUST := 20      # 推力(N)
const F_THROTTLE := 21    # スロットル(0〜1)
const F_FLAGS := 22       # ビット: FLAG_*
const F_CLOCK := 23       # ゲーム内の時刻(s。TimeState.time_sec)
const F_WHEEL := 24       # 車輪の沈み(m。追尾視点の外観の上下に使う。F16Flight.wheel_depth)

const FLAG_GEAR := 1      # 脚が下りている
const FLAG_WOW := 2       # 接地している
const FLAG_CRASHED := 4   # 墜落している
const FLAG_CUT := 8       # この直前が不連続(再スタート・位置の飛び)。補間してはいけない
## 墜落の理由は、フラグの 4 ビット目から(値 = CRASH_REASONS の番号)。0 = 墜落していない / 不明
const CRASH_SHIFT := 4
const CRASH_REASONS := ["", "ground", "end_wall", "building", "hard_landing"]

const RATE_HZ := 30.0
const CAPACITY_S := 600.0     # 既定で残す長さ(秒)

var interval := 1.0 / RATE_HZ
var capacity := int(CAPACITY_S * RATE_HZ)
var enabled := true
## true の間、書いたフレームを「まだファイルに書いていない分」にも溜める(自動保存用。`take_pending()` で取り出す)
var keep_pending := false
var _pending := PackedFloat64Array()
var _pending_world: Array = []               # 自動保存の書き残し(ワールド。フレームと同じ数)
var _pending_text := PackedStringArray()

## ワールド(R4。ゲームの敵機・MSL・弾・爆発・標的・リング。`game_range.snapshot()` の配列)と、HUD のゲームの文字。
## フレームと同じ番号で並べる(リング・バッファの位置も同じ)。ゲームなし = 空の配列・空の文字列。
var _wbuf: Array = []
var _tbuf := PackedStringArray()

var _buf := PackedFloat64Array()
var _head := 0            # 次に書く位置(フレーム番号)
var _count := 0           # 入っているフレーム数
var _acc := 0.0           # 次のフレームまでの時間
var _t := 0.0             # 記録の経過時間
var _cut := true          # 次のフレームを不連続とする(最初のフレームも)


func _init(capacity_s := CAPACITY_S) -> void:
	capacity = maxi(2, int(capacity_s * RATE_HZ))
	_buf.resize(capacity * STRIDE)
	_wbuf.resize(capacity)
	_tbuf.resize(capacity)


## 次のフレームを、不連続として記録する(再スタート・位置が飛んだとき)。
func mark_cut() -> void:
	_cut = true
	_acc = interval          # 次の capture で、すぐ 1 フレーム取る


## まだファイルに書いていないフレームを、取り出して空にする(STRIDE の倍数)。
func take_pending() -> PackedFloat64Array:
	var out := _pending
	_pending = PackedFloat64Array()
	return out


## まだファイルに書いていないワールドと文字([Array, PackedStringArray])。`take_pending()` と対で呼ぶ(数がそろう)。
func take_pending_world() -> Array:
	var out: Array = [_pending_world, _pending_text]
	_pending_world = []
	_pending_text = PackedStringArray()
	return out


func pending_count() -> int:
	return _pending.size() / STRIDE


## 全部捨てる。
func clear() -> void:
	_pending = PackedFloat64Array()
	_pending_world = []
	_pending_text = PackedStringArray()
	_wbuf.fill(null)
	_tbuf.fill("")
	_head = 0
	_count = 0
	_acc = interval
	_t = 0.0
	_cut = true


func frame_count() -> int:
	return _count


## 記録の長さ(秒)。
func duration() -> float:
	if _count < 2:
		return 0.0
	return _buf[_index_of(_count - 1) * STRIDE + F_T] - _buf[_index_of(0) * STRIDE + F_T]


## 物理ステップごとに呼ぶ(`flight.step()` の後)。dt の合計が interval に達するたびに、1 フレーム取る。
## clock は TimeState.time_sec(ゲーム内の時刻)。world = フレームを取るときだけ呼ぶ([PackedFloat32Array, String] を返す。
## R4 のワールドと HUD のゲームの文字。無効なら空)。戻り値 = このステップでフレームを取ったか。
func capture(dt: float, flight, clock := 0.0, world := Callable()) -> bool:
	if not enabled:
		return false
	_acc += dt
	_t += dt
	if _acc < interval - 1e-9:
		return false
	_acc = fmod(_acc, interval) if _acc < interval * 2.0 else 0.0
	var w: Array = world.call() if world.is_valid() else [PackedFloat32Array(), ""]
	_write(flight, clock, w[0], w[1])
	return true


func _write(flight, clock: float, world: PackedFloat32Array, text: String) -> void:
	var o := _head * STRIDE
	var q: Quaternion = (flight.basis as Basis).get_rotation_quaternion()
	var vb: Vector3 = flight.to_body(flight.vel, flight.basis)
	var speed := vb.length()
	var alpha := rad_to_deg(atan2(vb.z, vb.x)) if speed > 0.5 else 0.0
	var s: Dictionary = flight.surfaces()
	var flags := 0
	if flight.gear_down:
		flags |= FLAG_GEAR
	if flight.wow:
		flags |= FLAG_WOW
	if flight.crashed:
		flags |= FLAG_CRASHED
		flags |= maxi(CRASH_REASONS.find(flight.crash_reason), 0) << CRASH_SHIFT
	if _cut:
		flags |= FLAG_CUT
		_cut = false
	_buf[o + F_T] = _t
	var p: Vector3 = flight.pos
	_buf[o + F_POS] = p.x
	_buf[o + F_POS + 1] = p.y
	_buf[o + F_POS + 2] = p.z
	_buf[o + F_QUAT] = q.x
	_buf[o + F_QUAT + 1] = q.y
	_buf[o + F_QUAT + 2] = q.z
	_buf[o + F_QUAT + 3] = q.w
	var v: Vector3 = flight.vel
	_buf[o + F_VEL] = v.x
	_buf[o + F_VEL + 1] = v.y
	_buf[o + F_VEL + 2] = v.z
	var w: Vector3 = flight.omega
	_buf[o + F_OMEGA] = w.x
	_buf[o + F_OMEGA + 1] = w.y
	_buf[o + F_OMEGA + 2] = w.z
	_buf[o + F_DH] = float(s["dh"])
	_buf[o + F_DA] = float(s["da"])
	_buf[o + F_DR] = float(s["dr"])
	_buf[o + F_LEF] = flight.lef_deflection(alpha)
	_buf[o + F_FLAP] = flight.flap_pos
	_buf[o + F_BRAKE] = flight.airbrake_pos
	_buf[o + F_THRUST] = flight.thrust
	_buf[o + F_THROTTLE] = flight.throttle
	_buf[o + F_FLAGS] = float(flags)
	_buf[o + F_CLOCK] = clock
	_buf[o + F_WHEEL] = flight.wheel_depth
	_wbuf[_head] = world
	_tbuf[_head] = text
	if keep_pending:
		_pending.append_array(_buf.slice(o, o + STRIDE))
		_pending_world.append(world)
		_pending_text.append(text)
	_head = (_head + 1) % capacity
	_count = mini(_count + 1, capacity)


## 古い順の何番目(0 = 最も古い)かから、バッファの中のフレーム番号へ。
func _index_of(i: int) -> int:
	return (_head - _count + i + capacity * 2) % capacity


## 古い順に並べたフレーム列(STRIDE × フレーム数)。保存用に新しい配列を返す。
## 先頭のフレームは、前が無いので不連続(FLAG_CUT)にする。
func frames() -> PackedFloat64Array:
	var out := PackedFloat64Array()
	if _count == 0:
		return out
	var start := _index_of(0)
	if start + _count <= capacity:
		out = _buf.slice(start * STRIDE, (start + _count) * STRIDE)
	else:
		out = _buf.slice(start * STRIDE, capacity * STRIDE)
		out.append_array(_buf.slice(0, (start + _count - capacity) * STRIDE))
	if _count > 0:
		out[F_FLAGS] = float(int(out[F_FLAGS]) | FLAG_CUT)
	return out


## `frames()` と同じ順の、ワールドと文字([Array(PackedFloat32Array), PackedStringArray])。
func world_frames() -> Array:
	var w: Array = []
	var t := PackedStringArray()
	for i in _count:
		var k := _index_of(i)
		w.append(_wbuf[k] if _wbuf[k] != null else PackedFloat32Array())
		t.append(_tbuf[k])
	return [w, t]


## フラグから、墜落の理由(F16Flight.crash_reason の文字列)。墜落していない・不明なら ""。
static func crash_reason_of(flags: int) -> String:
	var i := (flags >> CRASH_SHIFT) & 7
	return CRASH_REASONS[i] if i < CRASH_REASONS.size() else ""
