extends RefCounted
## ILS autoland demo: flies the ILS approach (localizer + 3 degree glide path), flares, touches down, brakes and stops on the runway.
##
## JP: ILS 自動着陸のデモ(2026-11-26 user 要望。手動の着陸が難しいので、手順を見せる)。選んだ進入(`airport.gd` の ILS)のコースとグライドパスを追い、
## 引き起こし(フレア)・接地・ブレーキ・停止までを、操縦入力(スティック・ペダル・スロットル・ブレーキ)として出す。**操縦入力があると、その場で解除する**(判定は `f16_scene.gd`)。
## 制御則(`f16_fcs.gd`)の上に乗る: 操縦桿は荷重の指令(中立 = その場の経路を保つ)、ロールはロールレートの指令なので、
##   縦 = 降下速度(VS)の目標との差 → 操縦桿(8 G / 全量。小さいゲイン)、横 = コースへの針路(ローカライザの偏差から迎え角を決める)→ バンクの目標 → ロールレート、
##   速度 = スロットルの PI、接地 = スロットル 0・ブレーキ・前輪の操向でコースの上を走る。
## フェーズ: APPROACH(進入)→ FLARE(引き起こし)→ ROLLOUT(接地後の滑走)→ DONE(停止)。
## 試験は `tools/checks/autoland_check.gd`(headless)。
##
## 機種対応(2026-12-19 user 要望): F-16 のほか、F-4EJ(前輪式・FBW)・零戦・SPAD XIII(尾輪式・直結の FCS)でも使う。`reset` に機体(`F16Flight`)と FCS の型を渡すと、
## 進入速度(`approach_speed`)・フレアの高さ・縦横のゲイン(直結は、操縦桿 = 舵角なので、姿勢・レートの減衰を足す)・接地後の姿勢(尾輪式は 3 点姿勢を保つ)・ブレーキ(尾輪式は弱く)が、機体の値になる。

const PHASE_APPROACH := "APPROACH"
const PHASE_FLARE := "FLARE"
const PHASE_ROLLOUT := "ROLLOUT"
const PHASE_DONE := "DONE"

## 進入速度(m/s。軸方向(体感の重力 1 G)で約 155 kt。AOA 約 8°)。体感の重力が小さい向き(アンチスピンワード)では、揚力に必要な速さが小さい(V ∝ √体感の重力)ので、下げる(45〜100 m/s)。・フレアを始める電波高度(m)・フレアの降下速度の目標(高度 × この値、下限・上限)。
const APPROACH_SPEED := 80.0
const APPROACH_SPEED_MIN := 45.0
const APPROACH_SPEED_MAX := 100.0
const FLARE_ALT := 14.0
const FLARE_VS_PER_M := 0.28
const FLARE_VS_MIN := 0.7
const FLARE_VS_MAX := 3.8
## グライドパスの追従: 降下速度の目標 = −速度 × sin 3° − K_GS × (縦のずれ(度。上が正))
const K_GS := 2.2
## 降下速度の差(m/s)→ 操縦桿(8 G / 全量。1 m/s の差 ≒ 0.03 G で数秒で戻す)
const K_VS := 0.012
## 横: 針路の目標 = コース − K_LOC × (横のずれ角)(±MAX_INTERCEPT)。バンクの目標 = K_HDG × 針路の差(±MAX_BANK)。ロール操縦桿 = K_BANK × バンクの差。
const K_LOC := 7.0
const MAX_INTERCEPT := 22.0
const K_HDG := 1.6
const MAX_BANK := 22.0
const K_BANK := 0.05
## スロットルの PI(速度の差 m/s → スロットル)と、積分の範囲
const K_SPEED := 0.02
const K_SPEED_I := 0.004
## 接地後: ブレーキを始めるまでの時間(s)・機首の角度の目標(度。前輪が地面について、主脚と同じ高さ = 約 0°。少し下げて、前輪を押さえる)と、操縦桿のゲイン・前輪の操向のゲイン
## ブレーキは、速さに応じて段階的に: BRAKE_FULL_BELOW 以下で全量、BRAKE_ZERO_ABOVE 以上でゼロ(高速の全ブレーキは、主脚のブレーキ力で機首が下がり、前輪が底づきして、機首が接地面に触れて墜落した。試験で発見)。
const BRAKE_DELAY := 1.0
const BRAKE_ZERO_ABOVE := 60.0
const BRAKE_FULL_BELOW := 35.0
const STEER_BRAKE_MIN := 0.3
const NOSE_PITCH_TARGET := -0.5
const K_NOSE_PITCH := 0.08
const NOSE_STICK_MAX := 0.4
const K_STEER_HDG := 0.06
const K_STEER_LAT := 0.012
const STOP_SPEED := 1.5
## 機種対応: F-16 以外の進入速度 = 着陸形態の 1 G の失速速度 × この値(海面の空気密度 1.225 kg/m³)。フレア高度 = 進入速度 × FLARE_ALT_PER_MS。
const APPROACH_FACTOR := 1.35
const RHO_REF := 1.225
const FLARE_ALT_PER_MS := 0.22
## 直結の FCS(操縦桿 = 舵角): 降下速度の差(m/s)→ 操縦桿、ピッチレート(rad/s)・ロールレート(rad/s)の減衰、バンクの差(度)→ 操縦桿
const D_K_VS := 0.03
const D_K_Q := 0.25
const D_K_BANK := 0.04
const D_K_P := 0.12
## 尾輪式: 接地後のブレーキの上限(前のめりを避ける)・ブレーキを始める速さ(進入速度との比)
const TAIL_BRAKE_MAX := 0.5
## 尾輪式のフレア: 機首の角度の目標(フレアの始めの角度 → 3 点姿勢)へ寄せる操縦桿のゲイン(1 度あたり)と上限
## 接地の直前の姿勢合わせ(2026-12-19 user 要望): 電波高度が ALIGN_ALT 以下で、バンクを 0°・機首を滑走路の向きにそろえ(機首の上げ下げは今のまま)、主脚の左右を同時に接地させる。
## 時定数 1 / ALIGN_RATE 秒の補間。速度ベクトルは変えない(数度のずれは、タイヤの横滑りとして車輪が吸収する)。コリオリの横の力を打ち消すためのバンクは、それまで保つ。
const ALIGN_ALT := 3.0                       # 既定(f が無いとき)。機体があれば、車輪の高さ + ALIGN_MARGIN
const ALIGN_MARGIN := 1.2
const ALIGN_RATE := 8.0
const TAIL_FLARE_K := 0.03
const TAIL_FLARE_MAX := 0.25

var phase := PHASE_APPROACH
var _speed_i := 0.0
var _v_app := APPROACH_SPEED                # 進入速度の目標(体感の重力で決め、ゆっくり追わせる)
var _t_rollout := 0.0
var _t_air := 0.0                            # 接地後に、浮いている時間(跳ねたとき)
var _initial_throttle := 0.3
var _direct := false                         # 直結の FCS(零戦・SPAD XIII)
var _tail := false                           # 尾輪式(3 点姿勢で接地・滑走する)
var _pitch_ground := 0.0                     # 尾輪式の 3 点姿勢の機首上げ角(度)
var _brake_max := 1.0                        # ブレーキの上限(ブレーキの無い機体は 0)
var _has_airbrake := true
var _v_base := APPROACH_SPEED
var _flare_alt := FLARE_ALT
var _align_alt := ALIGN_ALT                  # 姿勢合わせを始める電波高度(m)
var _pitch_flare0 := 0.0                     # フレアを始めたときの機首の角度(度)
## 出力(毎ステップ `update` が更新する)
var stick_pitch := 0.0
var stick_roll := 0.0
var pedal := 0.0
var throttle := 0.3
var brake := 0.0
var airbrake := false                        # エアブレーキ(速度が目標より 5 m/s 以上高いとき。接地後も)


## 進入速度(m/s。体感の重力 1 G)。F-16(is_default)は `APPROACH_SPEED`、それ以外は、着陸形態(フラップ最大)の失速速度 × `APPROACH_FACTOR`。f = `F16Flight`。
static func approach_speed(f, is_default: bool) -> float:
	if is_default or f == null:
		return APPROACH_SPEED
	var cl_max: float = f.STALL_CL_MAX + f.FLAP_CL
	var vs: float = sqrt(2.0 * f.MASS * 9.81 / (RHO_REF * f.WING_AREA * cl_max))
	return APPROACH_FACTOR * vs


## f = `F16Flight`(機種の値。null なら F-16 の既定)、direct = 直結の FCS か、v_base = `approach_speed` の値。
func reset(initial_throttle: float, f = null, direct := false, v_base := APPROACH_SPEED) -> void:
	_direct = direct
	_v_base = v_base
	_flare_alt = FLARE_ALT if v_base == APPROACH_SPEED else v_base * FLARE_ALT_PER_MS
	_align_alt = ALIGN_ALT if f == null else f.WHEEL_Z + ALIGN_MARGIN
	_tail = f != null and f.ground_pitch_deg > 0.5
	_pitch_ground = f.ground_pitch_deg if _tail else 0.0
	_brake_max = 1.0 if f == null or f.WHEEL_BRAKE > 0.0 else 0.0
	_has_airbrake = f == null or f.AIRBRAKE_CD > 0.0
	phase = PHASE_APPROACH
	_speed_i = 0.0
	_t_rollout = 0.0
	_v_app = v_base
	_initial_throttle = initial_throttle
	throttle = initial_throttle
	stick_pitch = 0.0
	stick_roll = 0.0
	pedal = 0.0
	brake = 0.0
	airbrake = false


## 1 ステップ。dev = `Airport.ils_deviation` の結果、course = コースの HUD の方位(度)、heading = 機首の HUD の方位(度)、bank = バンク角(度。右翼下げが正)、
## vs = 垂直速度(m/s。上昇が正)、speed = 速さ(m/s)、agl = 電波高度(m)、wow = 接地中か、felt_g = 体感の重力(G)、pitch_deg = 機首の角度(度。上が正)。完了したら true。
## rates = 機体軸の角速度 (p, q, r)(rad/s。直結の FCS の減衰に使う)。
func update(dev: Dictionary, course: float, heading: float, bank: float, vs: float, speed: float, agl: float, wow: bool, felt_g: float, dt: float, pitch_deg: float, rates := Vector3.ZERO) -> bool:
	if phase == PHASE_DONE:
		return true
	var along: float = dev["along"]
	if wow and phase != PHASE_ROLLOUT:
		phase = PHASE_ROLLOUT
		_t_rollout = 0.0
	elif phase == PHASE_APPROACH and agl < _flare_alt and not wow:
		phase = PHASE_FLARE
		_pitch_flare0 = pitch_deg
	if phase == PHASE_ROLLOUT:
		_t_air = 0.0 if wow else _t_air + dt
		if _t_air > 1.0:                                  # 跳ねて、浮いた: 引き起こしへ戻る(押し続けない)
			phase = PHASE_FLARE
			_t_air = 0.0
			return false
		_t_rollout += dt
		throttle = 0.0
		airbrake = _has_airbrake                                                           # 接地後は、エアブレーキ(体感の重力が小さい向きで、浮き上がらない・減速)
		stick_roll = 0.0
		var nose_target := _pitch_ground if _tail else NOSE_PITCH_TARGET                  # 前輪式は水平(前輪を押さえる)、尾輪式は 3 点姿勢(尾輪を押さえる)
		stick_pitch = clampf(K_NOSE_PITCH * (nose_target - pitch_deg), -NOSE_STICK_MAX, NOSE_STICK_MAX)   # 機首の角度を保つ(前輪が底づきしない・浮かない)
		var brake_zero := BRAKE_ZERO_ABOVE if not _tail else _v_base * 0.8                 # 尾輪式は、遅くなってから(速いブレーキで前のめりになる)
		var brake_full := BRAKE_FULL_BELOW if not _tail else _v_base * 0.4
		brake = clampf((brake_zero - speed) / (brake_zero - brake_full), 0.0, 1.0) if _t_rollout > BRAKE_DELAY else 0.0
		brake = minf(brake, TAIL_BRAKE_MAX if _tail else 1.0) * _brake_max
		var herr := wrapf(heading - course, -180.0, 180.0)
		pedal = clampf(-K_STEER_HDG * herr - K_STEER_LAT * float(dev["lateral"]), -1.0, 1.0)    # コースの上を走る(右へ外れたら左ペダル)
		brake = maxf(brake, STEER_BRAKE_MIN * absf(pedal) * _brake_max)          # 高速でも、差動ブレーキで中心線へ戻れるよう、ペダルに応じた弱いブレーキは入れる(全ブレーキは、機首が下がる)
		if speed < STOP_SPEED:
			phase = PHASE_DONE
			brake = _brake_max
			return true
		return false
	# --- 空中: 横 ---
	var track_cmd := course - clampf(K_LOC * float(dev["loc_deg"]), -MAX_INTERCEPT, MAX_INTERCEPT)
	var k_hdg: float = K_HDG * minf(1.0, _v_base / APPROACH_SPEED)       # 針路の旋回率は g / 速さ × バンクなので、遅い機体は、同じ係数だと、針路の制御が強すぎて振動する(SPAD XIII で確認。2026-12-19)
	var bank_cmd := clampf(k_hdg * wrapf(track_cmd - heading, -180.0, 180.0), -MAX_BANK, MAX_BANK)
	if phase == PHASE_FLARE:
		bank_cmd *= 0.5
	if _direct:
		stick_roll = clampf(D_K_BANK * (bank_cmd - bank) - D_K_P * rates.x, -1.0, 1.0)         # 直結: 操縦桿 = 補助翼の角度。ロールレートで減衰
	else:
		stick_roll = clampf(K_BANK * (bank_cmd - bank), -1.0, 1.0)
	pedal = 0.0
	if agl <= _align_alt and not wow:                       # 接地の直前は、姿勢合わせ(`align_attitude`)に任せる(ロールの制御と引き合わない)
		stick_roll = 0.0
	brake = 0.0
	airbrake = _has_airbrake and speed > _v_app + (2.0 if airbrake else 5.0)      # ヒステリシス(開く +5 m/s、閉じる +2 m/s)。実機のエアブレーキは、数秒かけて動くので、パタパタ開閉させない
	# --- 空中: 縦(降下速度の目標を追う) ---
	var vs_target: float
	if phase == PHASE_FLARE:
		vs_target = -clampf(FLARE_VS_PER_M * maxf(agl, 0.0), FLARE_VS_MIN, FLARE_VS_MAX)
	else:
		vs_target = -speed * sin(deg_to_rad(3.0)) - K_GS * clampf(float(dev["gs_deg"]), -3.0, 3.0)
	if _direct:
		stick_pitch = clampf(D_K_VS * (vs_target - vs) - D_K_Q * rates.y, -0.5, 0.5)           # 直結: 操縦桿 = 昇降舵の角度(自動トリムが 1 G を支える)。ピッチレートで減衰
	else:
		stick_pitch = clampf(K_VS * (vs_target - vs), -0.5, 0.5)
	if _tail and phase == PHASE_FLARE:                    # 尾輪式: 高さが 0 に近づくにつれ、3 点姿勢へ機首を上げる(3 点で接地する)
		var tgt := lerpf(_pitch_ground, _pitch_flare0, clampf(agl / _flare_alt, 0.0, 1.0))
		stick_pitch = clampf(stick_pitch + clampf(TAIL_FLARE_K * (tgt - pitch_deg), -TAIL_FLARE_MAX, TAIL_FLARE_MAX), -0.6, 0.6)
	# --- 空中: 速度(スロットルの PI)。フレアのあとは、アイドル ---
	if phase == PHASE_FLARE:
		throttle = move_toward(throttle, 0.0, 0.5 * dt)
	else:
		var v_goal := clampf(_v_base * sqrt(maxf(felt_g, 0.05)), _v_base * APPROACH_SPEED_MIN / APPROACH_SPEED, _v_base * APPROACH_SPEED_MAX / APPROACH_SPEED)
		_v_app = lerpf(_v_app, v_goal, clampf(dt / 3.0, 0.0, 1.0))                # 3 s の時定数で追う
		var err := _v_app - speed
		var raw := _initial_throttle + K_SPEED * err + _speed_i
		if not ((raw <= 0.0 and err < 0.0) or (raw >= 1.0 and err > 0.0)):      # アンチワインドアップ: スロットルが 0 / 全開に張り付いている間は、積分を進めない(低速のプロペラ機が、減速しすぎて失速するのを防ぐ)
			_speed_i = clampf(_speed_i + K_SPEED_I * err * dt, -0.3, 0.4)
		throttle = clampf(_initial_throttle + K_SPEED * err + _speed_i, 0.0, 1.0)
	return false


## 接地の直前に、バンクを 0°・機首を滑走路の向き(course_dir = 世界の、進む向き)へ寄せる(上の `ALIGN_ALT`)。空中(接地していない)の間だけ。f = `F16Flight`、up = その位置の上向き、agl = 電波高度(m)。
## 機首の上げ下げ(ピッチ角)は、今の値のまま。角速度のうちロール・ヨーも、同じ割合で 0 へ寄せる(操縦の舵と競合しない)。
func align_attitude(f, up: Vector3, course_dir: Vector3, agl: float, dt: float) -> void:
	if f.wow or agl > _align_alt or phase == PHASE_DONE or phase == PHASE_ROLLOUT:
		return
	var fwd_now: Vector3 = f.to_world(Vector3.RIGHT, f.basis)
	var pitch := asin(clampf(fwd_now.dot(up), -1.0, 1.0))
	var fwd_h := (course_dir - up * course_dir.dot(up)).normalized()
	var right := fwd_h.cross(up).normalized()
	var target := Basis(right, pitch) * Basis(right, up, -fwd_h)
	var t := clampf(ALIGN_RATE * dt, 0.0, 1.0)
	f.basis = f.basis.slerp(target, t).orthonormalized()
	f.omega = Vector3(f.omega.x * (1.0 - t), f.omega.y, f.omega.z * (1.0 - t))
