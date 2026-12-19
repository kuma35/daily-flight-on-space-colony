extends RefCounted
## Helicopter autoland: approaches the pad (the runway crossing) on a fixed glide angle, decelerates, hovers just above the ground and touches down.
##
## JP: UH-1J の自動着陸(2026-12-19 user 要望)。**2 本の滑走路の中央(十字の交差点)**へ、実際のヘリの進入のように降りる: 着陸帯に正対し、
## 一定の進入角(既定 9°。7〜12° が実際の目安)を保ちながら、徐々に減速して、地上ホバー(重心の高さ `HOVER_AGL`)へ移り、そこから接地する。
## 真上でホバーしてからの垂直降下はしない。理由(user): オートローテーションの安全(前進の速さを残す)と、セットリング・ウィズ・パワー
## (自分の吹き下ろしに巻き込まれて急降下する現象)の回避。低速では、降下速度の上限を小さくする(`SETTLE_SPEED`・`SETTLE_VS_MAX`)。
##
## 出力は、補助あり(`F16FCS.heli_assist`)の操縦の意味: stick_pitch = 姿勢の指令(− = 機首下げ = 前進)、stick_roll = バンクの指令、pedal = 回頭レートの指令、throttle = コレクティブ。
## 座標は (軸方向 x, スピンワード y)(m。`Airport.ils_deviation` と同じ。HUD の方位 0° = +x、90° = +y)。
## フェーズ: APPROACH(正対して、進入角のパスを降りる)→ TOUCHDOWN(着陸帯の上。ゆっくり接地)→ DONE(接地して、コレクティブを 0 にした)。
## 試験は `tools/checks/heli_autoland_check.gd`(headless)。

const PHASE_APPROACH := "APPROACH"
const PHASE_TOUCHDOWN := "TOUCHDOWN"
const PHASE_DONE := "DONE"

## 進入角(度)・地上ホバーの重心の高さ(m。スキッドの下に約 1.5 m)・巡航の速さ(m/s)・減速(m/s²。なめらかに止まる)
const GLIDE_DEG := 9.0
const HOVER_AGL := 3.0
const V_CRUISE := 30.0
## 減速の目標の、着陸帯の手前の余裕(m。この距離で、速さの目標が 0 になる)
const STOP_MARGIN := 2.0
const A_DEC := 1.2
## 速さの差(m/s)→ 加速度(m/s²)。加速度 → 機首の角度(atan(a / g))。姿勢の指令の上限(度。`HELI_PITCH_MAX` = 18°・`HELI_ROLL_MAX` = 22° の内側)
const K_SPEED := 0.6
const PITCH_LIM := 15.0
const ROLL_LIM := 12.0
## 横: 横のずれ(m)→ 横の速さの目標(m/s)・横の速さの差 → 加速度
const K_LAT := 0.15
const V_LAT_MAX := 4.0
const K_VLAT := 0.6
## 回頭: 針路の差(度)→ ペダル(− 1〜1。全量 45°/s)
const K_HDG := 0.04
## 縦: 高さの差(m)→ 降下速度の目標(m/s)・降下速度の差(m/s)→ コレクティブ(1 m/s あたり。ロータの推力が重さを超える加速度 ÷ 時定数)
const K_ALT := 0.3
## 進入のパスの先読み(s。前進の速さ × この時間だけ、手前のパスの高さを目標にする)
const PATH_LEAD_S := 1.0
const K_VS := 0.12
const K_VS_I := 0.03
## セットリング・ウィズ・パワーの防止: 前進の速さ(m/s)がこれ未満では、降下速度の上限を小さくする
const SETTLE_SPEED := 10.0
const SETTLE_VS_MAX := 1.5
const VS_MAX := 7.0
const VS_UP_MAX := 3.0
## 接地: 重心の高さがこれ(m。スキッドが触れる高さ)の上では、降下速度の目標 = −0.6 m/s、触れる直前は −0.3 m/s。着陸帯の上と見なす距離(m)・速さ(m/s)
const TOUCH_VS := 0.6
const TOUCH_AGL := 1.6
const PAD_RADIUS := 5.0
const PAD_SPEED := 3.0
## 接地後: コレクティブを下げる割合(1/s)と、停止と見なす速さ(m/s)
const COLLECTIVE_DOWN := 0.4
const STOP_SPEED := 0.3
## 接地したときの速さがこれ以上なら、コレクティブを下げず、止まるまで水平の制御を続ける(滑りながら下げない)
const SLIDE_SPEED := 2.0
## 進入の最低の高さ(m)。低く始めても、この高さまで上がってから進む(建物・塔を避ける)
const MIN_HOLD_AGL := 30.0

var phase := PHASE_APPROACH
## 出力(毎ステップ `update` が更新する)
var stick_pitch := 0.0
var stick_roll := 0.0
var pedal := 0.0
var throttle := 0.7
## 内部
var course := 0.0                          # 進入のコース(HUD の方位。度)。開始した位置から着陸帯への方位
var _c := Vector2.RIGHT                    # コースの向き(単位ベクトル。(軸方向, スピンワード))
var _thr_hover := 0.7                      # 1 G のホバーのコレクティブ(体感の重力 1 G。推力 = 重さ)
var _h_hold := 0.0                         # 開始したときの高さ(m)。進入角のパスがこれより高い間は、この高さを保つ
var _vs_i := 0.0


## rel = 開始位置から見た、自機の位置(着陸帯が原点。(軸方向, スピンワード) m)。agl = 開始時の重心の高さ。thr_hover = 1 G のホバーのコレクティブ(重さ ÷ 全開の推力)。
func reset(rel: Vector2, agl: float, thr_hover: float, initial_throttle: float) -> void:
	phase = PHASE_APPROACH
	_c = (-rel).normalized() if rel.length() > 1.0 else Vector2.RIGHT
	course = fposmod(rad_to_deg(atan2(_c.y, _c.x)), 360.0)
	_thr_hover = thr_hover
	_h_hold = maxf(agl, MIN_HOLD_AGL)
	_vs_i = 0.0
	throttle = initial_throttle
	stick_pitch = 0.0
	stick_roll = 0.0
	pedal = 0.0


## 進入のパスの高さ(m)。着陸帯までの距離 along(手前が正)の関数。
static func path_height(along: float) -> float:
	return HOVER_AGL + maxf(along, 0.0) * tan(deg_to_rad(GLIDE_DEG))


## 1 ステップ。rel = 着陸帯から見た自機の位置((軸方向, スピンワード) m)、vel = 速度の水平成分((軸方向, スピンワード) m/s)、heading = 機首の HUD の方位(度)、
## pitch_deg・roll_deg = 機首の角度(上が正)・バンク角(右翼下げが正)、agl = 重心の電波高度(m)、vs = 垂直速度(m/s。上昇が正)、wow = 接地中か、felt_g = 体感の重力(G)。完了したら true。
func update(rel: Vector2, vel: Vector2, heading: float, pitch_deg: float, roll_deg: float, agl: float, vs: float, wow: bool, felt_g: float, dt: float) -> bool:
	if phase == PHASE_DONE:
		return true
	var right := Vector2(-_c.y, _c.x)
	var along := -rel.dot(_c)                                  # 着陸帯までの距離(手前が正)
	var lateral := rel.dot(right)                              # コースの右へのずれ
	var v_along := vel.dot(_c)                                 # 着陸帯へ向かう速さ
	var v_lat := vel.dot(right)
	var g := 9.81 * maxf(felt_g, 0.05)
	if wow and phase == PHASE_APPROACH and rel.length() < 30.0:
		phase = PHASE_TOUCHDOWN
	if phase == PHASE_APPROACH and along < PAD_RADIUS and absf(lateral) < PAD_RADIUS and absf(v_along) < PAD_SPEED and agl < HOVER_AGL + 4.0:
		phase = PHASE_TOUCHDOWN
	# --- 回頭: コースへ正対(着陸帯の上でも、コースの向きを保つ) ---
	var herr := wrapf(course - heading, -180.0, 180.0)
	pedal = clampf(K_HDG * herr, -0.6, 0.6)
	# --- 前後: 速さの目標(減速してなめらかに止まる。向きがコースからずれているときは、進まない) ---
	var v_tgt: float
	var a_ff := 0.0                                            # 減速の前向き補償(速さの目標が、距離とともに下がる割合)
	if phase == PHASE_APPROACH:
		var a_dec := A_DEC * clampf(felt_g, 0.4, 1.0)              # 体感の重力が小さい向き(アンチスピンワードへの飛行)は、同じ傾きでも減速が小さい: 減速を弱くして、早めに始める
		v_tgt = minf(V_CRUISE, sqrt(2.0 * a_dec * maxf(along - STOP_MARGIN, 0.0)))
		if v_tgt < V_CRUISE - 0.5:
			a_ff = -a_dec
		v_tgt *= clampf(1.0 - absf(herr) / 45.0, 0.0, 1.0)
	else:                                                      # 着陸帯の上: その場を保つ(位置の誤差 → 速さ)
		v_tgt = clampf(0.4 * along, -1.5, 1.5)
	var a_fwd := a_ff + K_SPEED * (v_tgt - v_along)
	# --- 左右: コースの上(横のずれ → 横の速さ → 加速度) ---
	var vl_tgt := clampf(-K_LAT * lateral, -V_LAT_MAX, V_LAT_MAX)
	var a_lat := K_VLAT * (vl_tgt - v_lat)
	# 加速度(コースの向き)を、機首の向きの軸へ回してから、姿勢の指令にする(回頭の途中でも、向きが逆にならない)
	var a_world := _c * a_fwd + right * a_lat
	var hr := deg_to_rad(heading)
	var a_body_f := a_world.dot(Vector2(cos(hr), sin(hr)))
	var a_body_r := a_world.dot(Vector2(-sin(hr), cos(hr)))
	var pitch_cmd := -rad_to_deg(atan2(a_body_f, g))            # 前へ加速 = 機首下げ(負)
	stick_pitch = clampf(pitch_cmd, -PITCH_LIM, PITCH_LIM) / 18.0
	var roll_cmd := rad_to_deg(atan2(a_body_r, g))
	stick_roll = clampf(roll_cmd, -ROLL_LIM, ROLL_LIM) / 22.0
	# --- 縦: 降下速度の目標 → コレクティブ ---
	var vs_target: float
	if phase == PHASE_APPROACH:
		var dist := rel.length()                                   # 横にずれている間は、降りない(着陸帯までの直線距離でパスの高さを決める)
		var h_path := path_height(dist - PATH_LEAD_S * maxf(v_along, 0.0))      # 降下の応答の遅れを見込んで、少し早めに降り始める(低速では 0 に近づく)
		var h_cmd := minf(_h_hold, h_path)                      # パスが開始時の高さより高い間は、その高さを保つ
		var vs_ff := -maxf(v_along, 0.0) * tan(deg_to_rad(GLIDE_DEG)) if h_path < _h_hold else 0.0       # パスに乗っている間は、パスの降下速度(前進の速さ × tan 進入角)
		vs_target = vs_ff + K_ALT * (h_cmd - agl)
		var vs_down := SETTLE_VS_MAX if absf(v_along) < SETTLE_SPEED else VS_MAX             # 低速の降下の上限(セットリング・ウィズ・パワーの防止)
		vs_target = clampf(vs_target, -vs_down, VS_UP_MAX)
	else:
		vs_target = -(TOUCH_VS if agl > TOUCH_AGL + 1.0 else 0.3)
	if phase == PHASE_TOUCHDOWN and wow and vel.length() < SLIDE_SPEED:
		throttle = move_toward(throttle, 0.0, COLLECTIVE_DOWN * dt)
		stick_pitch = 0.0
		stick_roll = 0.0
		pedal = 0.0
		if throttle <= 0.02 and vel.length() < STOP_SPEED:
			phase = PHASE_DONE
			throttle = 0.0
			return true
		return false
	var err := vs_target - vs
	_vs_i = clampf(_vs_i + K_VS_I * err * dt, -0.2, 0.2)
	throttle = clampf(_thr_hover * felt_g / cos(deg_to_rad(clampf(pitch_deg, -30.0, 30.0))) / cos(deg_to_rad(clampf(roll_deg, -30.0, 30.0))) + K_VS * err + _vs_i, 0.0, 1.0)
	return false
