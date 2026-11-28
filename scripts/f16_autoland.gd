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

var phase := PHASE_APPROACH
var _speed_i := 0.0
var _v_app := APPROACH_SPEED                # 進入速度の目標(体感の重力で決め、ゆっくり追わせる)
var _t_rollout := 0.0
var _t_air := 0.0                            # 接地後に、浮いている時間(跳ねたとき)
var _initial_throttle := 0.3
## 出力(毎ステップ `update` が更新する)
var stick_pitch := 0.0
var stick_roll := 0.0
var pedal := 0.0
var throttle := 0.3
var brake := 0.0
var airbrake := false                        # エアブレーキ(速度が目標より 5 m/s 以上高いとき。接地後も)


func reset(initial_throttle: float) -> void:
	phase = PHASE_APPROACH
	_speed_i = 0.0
	_t_rollout = 0.0
	_v_app = APPROACH_SPEED
	_initial_throttle = initial_throttle
	throttle = initial_throttle
	stick_pitch = 0.0
	stick_roll = 0.0
	pedal = 0.0
	brake = 0.0
	airbrake = false


## 1 ステップ。dev = `Airport.ils_deviation` の結果、course = コースの HUD の方位(度)、heading = 機首の HUD の方位(度)、bank = バンク角(度。右翼下げが正)、
## vs = 垂直速度(m/s。上昇が正)、speed = 速さ(m/s)、agl = 電波高度(m)、wow = 接地中か、felt_g = 体感の重力(G)、pitch_deg = 機首の角度(度。上が正)。完了したら true。
func update(dev: Dictionary, course: float, heading: float, bank: float, vs: float, speed: float, agl: float, wow: bool, felt_g: float, dt: float, pitch_deg: float) -> bool:
	if phase == PHASE_DONE:
		return true
	var along: float = dev["along"]
	if wow and phase != PHASE_ROLLOUT:
		phase = PHASE_ROLLOUT
		_t_rollout = 0.0
	elif phase == PHASE_APPROACH and agl < FLARE_ALT and not wow:
		phase = PHASE_FLARE
	if phase == PHASE_ROLLOUT:
		_t_air = 0.0 if wow else _t_air + dt
		if _t_air > 1.0:                                  # 跳ねて、浮いた: 引き起こしへ戻る(押し続けない)
			phase = PHASE_FLARE
			_t_air = 0.0
			return false
		_t_rollout += dt
		throttle = 0.0
		airbrake = true                                                                    # 接地後は、エアブレーキ(体感の重力が小さい向きで、浮き上がらない・減速)
		stick_roll = 0.0
		stick_pitch = clampf(K_NOSE_PITCH * (NOSE_PITCH_TARGET - pitch_deg), -NOSE_STICK_MAX, NOSE_STICK_MAX)   # 機首の角度を保つ(前輪が底づきしない・浮かない)
		brake = clampf((BRAKE_ZERO_ABOVE - speed) / (BRAKE_ZERO_ABOVE - BRAKE_FULL_BELOW), 0.0, 1.0) if _t_rollout > BRAKE_DELAY else 0.0
		var herr := wrapf(heading - course, -180.0, 180.0)
		pedal = clampf(-K_STEER_HDG * herr - K_STEER_LAT * float(dev["lateral"]), -1.0, 1.0)    # コースの上を走る(右へ外れたら左ペダル)
		brake = maxf(brake, STEER_BRAKE_MIN * absf(pedal))          # 高速でも、差動ブレーキで中心線へ戻れるよう、ペダルに応じた弱いブレーキは入れる(全ブレーキは、機首が下がる)
		if speed < STOP_SPEED:
			phase = PHASE_DONE
			brake = 1.0
			return true
		return false
	# --- 空中: 横 ---
	var track_cmd := course - clampf(K_LOC * float(dev["loc_deg"]), -MAX_INTERCEPT, MAX_INTERCEPT)
	var bank_cmd := clampf(K_HDG * wrapf(track_cmd - heading, -180.0, 180.0), -MAX_BANK, MAX_BANK)
	if phase == PHASE_FLARE:
		bank_cmd *= 0.5
	stick_roll = clampf(K_BANK * (bank_cmd - bank), -1.0, 1.0)
	pedal = 0.0
	brake = 0.0
	airbrake = speed > _v_app + (2.0 if airbrake else 5.0)      # ヒステリシス(開く +5 m/s、閉じる +2 m/s)。実機のエアブレーキは、数秒かけて動くので、パタパタ開閉させない
	# --- 空中: 縦(降下速度の目標を追う) ---
	var vs_target: float
	if phase == PHASE_FLARE:
		vs_target = -clampf(FLARE_VS_PER_M * maxf(agl, 0.0), FLARE_VS_MIN, FLARE_VS_MAX)
	else:
		vs_target = -speed * sin(deg_to_rad(3.0)) - K_GS * clampf(float(dev["gs_deg"]), -3.0, 3.0)
	stick_pitch = clampf(K_VS * (vs_target - vs), -0.5, 0.5)
	# --- 空中: 速度(スロットルの PI)。フレアのあとは、アイドル ---
	if phase == PHASE_FLARE:
		throttle = move_toward(throttle, 0.0, 0.5 * dt)
	else:
		var v_goal := clampf(APPROACH_SPEED * sqrt(maxf(felt_g, 0.05)), APPROACH_SPEED_MIN, APPROACH_SPEED_MAX)
		_v_app = lerpf(_v_app, v_goal, clampf(dt / 3.0, 0.0, 1.0))                # 3 s の時定数で追う
		var err := _v_app - speed
		_speed_i = clampf(_speed_i + K_SPEED_I * err * dt, -0.3, 0.4)
		throttle = clampf(_initial_throttle + K_SPEED * err + _speed_i, 0.0, 1.0)
	return false
