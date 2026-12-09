extends RefCounted
## Replay player: time cursor + interpolation over recorded frames.
##
## JP: リプレイの再生(SPECS/replay.md R2)。記録したフレーム列を、時刻のカーソルでなぞる。
## 物理は再計算しない。`sample()` が、いまの時刻のフレーム(隣り合う 2 つの間を補間)を返す。
## 不連続の印(`FLAG_CUT`)の手前とのあいだは補間せず、手前のフレームを保つ(再スタート・位置の飛びで、機体が飛ばないように)。
## 速さは SPEEDS の中から選ぶ(負 = 巻き戻し)。端に着くと止まる(再生の向きの端)。

const Recorder = preload("res://scripts/replay_recorder.gd")

const SPEEDS := [-4.0, -2.0, -1.0, -0.5, 0.25, 0.5, 1.0, 2.0, 4.0, 8.0]
const DEFAULT_SPEED_INDEX := 6
## シーク(←→)の秒数。
const SEEK_S := 5.0

var frames := PackedFloat64Array()
var header := {}
var count := 0
var duration := 0.0        # 先頭から末尾までの長さ(s)
var time := 0.0            # 先頭からの経過(s)
var speed_index := DEFAULT_SPEED_INDEX
var playing := true

## R4: フレームと同じ番号の、ワールド(PackedFloat32Array。`game_range.snapshot()`)と HUD のゲームの文字。無ければ空。
var world: Array = []
var texts := PackedStringArray()
## 直前の advance で、順方向に越えたフレームの範囲(crossed_from < i <= crossed_to)。爆発のイベントを出すのに使う。
## 越えていない・逆方向・シーク・不連続では、crossed_to = crossed_from(空)。
var crossed_from := 0
var crossed_to := 0

var _t0 := 0.0
var _jumped := false       # シーク・不連続を越えた(外観の補間を切るため)


## 記録を入れる。2 フレーム未満・形が合わないときは false。w・t = ワールドと文字(フレームと同じ数。合わなければ使わない)。
func load_frames(f: PackedFloat64Array, h := {}, w := [], t := PackedStringArray()) -> bool:
	if f.size() % Recorder.STRIDE != 0 or f.size() < Recorder.STRIDE * 2:
		return false
	frames = f
	header = h
	count = f.size() / Recorder.STRIDE
	world = w if w.size() == count else []
	texts = t if t.size() == count else PackedStringArray()
	crossed_from = 0
	crossed_to = 0
	_t0 = f[Recorder.F_T]
	duration = f[(count - 1) * Recorder.STRIDE + Recorder.F_T] - _t0
	time = 0.0
	speed_index = DEFAULT_SPEED_INDEX
	playing = true
	_jumped = true
	return true


func speed() -> float:
	return SPEEDS[speed_index]


func faster() -> void:
	speed_index = mini(speed_index + 1, SPEEDS.size() - 1)


func slower() -> void:
	speed_index = maxi(speed_index - 1, 0)


## 時刻を動かす。端に着いたら止める。戻り値 = 不連続の印を越えた(またはシークした)か(外観の補間を切るため)。
func advance(dt: float) -> bool:
	crossed_from = 0
	crossed_to = 0
	if playing:
		var before := index_at(time)
		time += dt * speed()
		if time >= duration:
			time = duration
			if speed() > 0.0:
				playing = false                   # 再生の向きの端に着いたときだけ止める(向きと逆の端にいるだけなら、止めない)
		elif time <= 0.0:
			time = 0.0
			if speed() < 0.0:
				playing = false
		var after := index_at(time)
		if before != after:
			var lo := mini(before, after) + 1
			var hi := maxi(before, after)
			if hi - lo > 8:
				_jumped = true                    # 一度に大きく動いた(高速・長い遅れ)。途中の印を数えない
			else:
				for i in range(lo, hi + 1):
					if (int(frames[i * Recorder.STRIDE + Recorder.F_FLAGS]) & Recorder.FLAG_CUT) != 0:
						_jumped = true
			if after > before and hi - lo <= 8:
				crossed_from = before             # 不連続の印を越えても、越えたフレームの爆発は出す(墜落の直前の撃墜など)。大きく跳んだときは出さない
				crossed_to = after
	var j := _jumped
	_jumped = false
	return j


## 先頭からの秒数へ移る(範囲に収める)。
func seek(t: float) -> void:
	time = clampf(t, 0.0, duration)
	_jumped = true


func seek_by(dt: float) -> void:
	seek(time + dt)


## 再生 / 停止。末尾で止まっているとき(再生の向きが前)は、先頭から。先頭で止まっているとき(向きが後ろ)は、末尾から。
func toggle_play() -> void:
	if not playing:
		if speed() > 0.0 and time >= duration:
			seek(0.0)
		elif speed() < 0.0 and time <= 0.0:
			seek(duration)
	playing = not playing


## 時刻 t(先頭からの秒数)の手前で最も近いフレームの番号。
func index_at(t: float) -> int:
	var target := _t0 + t
	var lo := 0
	var hi := count - 1
	while lo < hi:
		var mid := (lo + hi + 1) / 2
		if frames[mid * Recorder.STRIDE + Recorder.F_T] <= target:
			lo = mid
		else:
			hi = mid - 1
	return lo


## 時刻 t を含む「連続した区間」の始まりの時刻(それより前に、不連続の印のフレームがあれば、その時刻)。
func segment_start(t: float) -> float:
	var i := index_at(clampf(t, 0.0, duration))
	while i > 0 and (int(frames[i * Recorder.STRIDE + Recorder.F_FLAGS]) & Recorder.FLAG_CUT) == 0:
		i -= 1
	return frames[i * Recorder.STRIDE + Recorder.F_T] - _t0


## いまの時刻のフレーム(STRIDE 個)。隣の 2 つの間を補間する。不連続の印の手前とは補間しない。
func sample() -> PackedFloat64Array:
	return sample_at(time)


## 先頭からの秒数 t のフレーム(範囲に収める)。カメラが、先の位置(フライバイのアンカー)を調べるのにも使う。
func sample_at(at: float) -> PackedFloat64Array:
	var S := Recorder.STRIDE
	at = clampf(at, 0.0, duration)
	var i := index_at(at)
	var out := frames.slice(i * S, (i + 1) * S)
	if i >= count - 1:
		return out
	var j := i + 1
	if (int(frames[j * S + Recorder.F_FLAGS]) & Recorder.FLAG_CUT) != 0:
		return out
	var ta := frames[i * S + Recorder.F_T]
	var tb := frames[j * S + Recorder.F_T]
	var a := clampf((_t0 + at - ta) / maxf(tb - ta, 1e-9), 0.0, 1.0)
	for k in [Recorder.F_POS, Recorder.F_POS + 1, Recorder.F_POS + 2, Recorder.F_VEL, Recorder.F_VEL + 1, Recorder.F_VEL + 2,
			Recorder.F_OMEGA, Recorder.F_OMEGA + 1, Recorder.F_OMEGA + 2, Recorder.F_DH, Recorder.F_DA, Recorder.F_DR,
			Recorder.F_LEF, Recorder.F_FLAP, Recorder.F_BRAKE, Recorder.F_THRUST, Recorder.F_THROTTLE, Recorder.F_WHEEL]:      # F_CLOCK は補間しない(日付をまたぐ 86399 → 0 で、正午を通って空がちらつく。前のフレームの値のまま)
		out[k] = lerpf(frames[i * S + k], frames[j * S + k], a)
	var qa := Quaternion(frames[i * S + Recorder.F_QUAT], frames[i * S + Recorder.F_QUAT + 1], frames[i * S + Recorder.F_QUAT + 2], frames[i * S + Recorder.F_QUAT + 3])
	var qb := Quaternion(frames[j * S + Recorder.F_QUAT], frames[j * S + Recorder.F_QUAT + 1], frames[j * S + Recorder.F_QUAT + 2], frames[j * S + Recorder.F_QUAT + 3])
	var q := qa.slerp(qb, a)
	out[Recorder.F_QUAT] = q.x
	out[Recorder.F_QUAT + 1] = q.y
	out[Recorder.F_QUAT + 2] = q.z
	out[Recorder.F_QUAT + 3] = q.w
	return out


## 先頭からの秒数 at の、ワールドの補間の手がかり: [i(手前のフレーム), j(次。補間しないなら i), a(0〜1), 秒(i からの経過)]。
func locate(at: float) -> Array:
	var S := Recorder.STRIDE
	at = clampf(at, 0.0, duration)
	var i := index_at(at)
	var ta := frames[i * S + Recorder.F_T]
	var sec := maxf(_t0 + at - ta, 0.0)
	if i >= count - 1 or (int(frames[(i + 1) * S + Recorder.F_FLAGS]) & Recorder.FLAG_CUT) != 0:
		return [i, i, 0.0, 0.0]
	var tb := frames[(i + 1) * S + Recorder.F_T]
	return [i, i + 1, clampf(sec / maxf(tb - ta, 1e-9), 0.0, 1.0), sec]


## "m:ss"(秒を切り捨て)。
static func clock_text(t: float) -> String:
	var s := maxi(int(t), 0)
	return "%d:%02d" % [s / 60, s % 60]
