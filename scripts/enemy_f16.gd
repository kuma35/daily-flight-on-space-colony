class_name EnemyF16
extends RefCounted
## 敵機(F-16)。自機と同じ F-16 の運動方程式(F16Flight)と制御則(F16FCS)で、物理で飛ぶ。操縦するのは、簡単な AI。
##
## JP: 「ルーキー」(最弱の 1 段階)。SPECS/weapons.md の決定: 陸のセクタごとに、その上空 2000 ft(地面から)を、おおむねオーバル
## (長円)のパターンで周回する。速度は失速しない程度(巡回 95 m/s。失速速度の目安は 1G で約 60 m/s、旋回中は 80 m/s 前後)。**自機が敵機の視界に入ったら、追尾して攻撃しようとする**。視界から外れて
## 一定時間たつと、周回に戻る。攻撃は、機首の前方に自機を捉えたときの簡易なダメージ(発射レート × 命中率 × 時間。細かい弾道は計算しない)。
## 操縦は、制御則の入力(操縦桿の前後・左右)だけを使う。中立で飛行経路を保つので、バンクして旋回しても高度が保たれる。

const Flight = preload("res://scripts/f16_flight.gd")
const FCS = preload("res://scripts/f16_fcs.gd")
const Weapons = preload("res://scripts/f16_weapons.gd")

enum State { PATROL, PURSUE }

const FEET := 0.3048
## 巡回の高度(地面からの高さ。2000 ft)と、巡回の速度・追尾の速度(m/s。失速速度は 1G で約 60 m/s、旋回中は 80 m/s 前後)。
const PATROL_ALT := 2000.0 * FEET
const PATROL_SPEED := 95.0
const PURSUE_SPEED := 125.0
## オーバルの大きさ: 軸方向の半長と、周方向の半幅(m。角度には、巡回の高度での半径から直す。高度 610 m で約 12.5°)。
## 四隅の点を順に追い、角は旋回で丸くなる。旋回の半径は、95 m/s・バンク 60° で数百 m〜1 km(体感重力が向きで変わるので、
## 一定でない)。はみ出して陸のセクタ(幅 60°)から出た敵機は、自機から離れていれば、出発点へ戻す(RESPAWN)。
const OVAL_HALF_LENGTH := 3000.0
const OVAL_HALF_WIDTH := 520.0
## 次の点に着いたとみなす距離(m)。
const WAYPOINT_RADIUS := 500.0
## 最大バンク(度)と、ロールの操縦桿を全開にするバンクの誤差(度)。
const BANK_MAX := 60.0
const BANK_FULL_ERR := 25.0
## 巡回の旋回: ロールの上限(度)と、引く操縦桿の最大(旋回の誤差が 30° 以上で最大)。
const PATROL_BANK_MAX := 70.0
const PATROL_PULL := 0.45
## 視界: 機首からの半角(度)と距離(m)。この近さ(m)は、後ろでも気づく。
const VIEW_HALF_ANGLE := 70.0
const VIEW_RANGE := 3500.0
const VIEW_ANY_RANGE := 600.0
## 視界から外れて、この秒数たつと、追尾をやめて巡回へ戻る。
const LOSE_TIME := 10.0
## 攻撃: 撃ち始める距離(m)と機首の角度(度)、発射レート(発/s。自機の M61 の半分)、近いときの命中率と遠いときの命中率。
## ダメージは自機が受ける分(`F16Weapons.GUN_DAMAGE` = 1 発 1 %)。ルーキーなので、当たりにくい。
const FIRE_RANGE := 1200.0
const FIRE_ANGLE := 8.0
const GUN_RATE := 50.0
const HIT_NEAR := 0.30
const HIT_FAR := 0.08
## 地面に近づいたときに引き起こす高さ(地面から、m)。
const GROUND_FLOOR := 250.0
## 地面に当たるまでの時間(地面からの高さ ÷ 降下率)がこれ(s)より短いと、引き起こす。150 m/s の降下なら、地面から 900 m で始める。
const GROUND_TTI := 6.0
## 端の壁(±15000 m)の手前で、外へ向かっていたら中心へ戻る距離。
const WALL_MARGIN := 2500.0
## 巡回がオーバルから流されたとき、中心へ戻り始める、中心からの角度(度)と軸方向の距離(m)。
const RECENTER_DEG := 28.0
const RECENTER_AXIAL := 5500.0
## 出発のときの、迎角・水平尾翼のトリム・推力(自機の出発(f16_scene.gd)と同じ、150 m/s の水平飛行の釣り合い)。
const START_ALPHA := 2.19
const START_TRIM_DH := -2.03
const START_THRUST := 8960.0
## 耐久(自機のガンの弾数ぶん。1 発 = GUN_DAMAGE)。
const HEALTH := 100.0
## 出現してから、自機に気づかない秒数。
const SPAWN_GRACE := 12.0
## 巡回から外れた敵機を出発点へ戻してよい、自機からの距離(m)。敵機の今の位置と、戻す先(出発点)の両方がこれより遠いときだけ戻す(目の前で消えも、現れもしない)。
const RESPAWN_MIN_DISTANCE := 4000.0

var flight                         # F16Flight
var fcs                            # F16FCS
var physics: Node
var state := State.PATROL
var alive := true
var firing := false
var center_angle := 0.0
var center_axial := 0.0
var altitude := PATROL_ALT         # 巡回の高度(床から。地面の高さ + 2000 ft)
var visual: Node3D                 # 外観(AircraftVisual)。場面が付ける
var last_step_frame := 0           # 物理を最後に進めた物理フレームの番号(Engine.get_physics_frames)。外観を、カメラと同じ時刻へ外挿するための基準(場面が書く)
var _waypoints: Array[Vector3] = []
var _wp := 0
var _lost := 0.0
var _roll_side := 1.0           # 目標が真後ろ・真下のときのロールの向き(右 = +1)
var grace := 0.0                 # 出現してからの猶予(s)。この間は、自機に気づかない(出現した瞬間に追われないため)
var respawn_count := 0           # 巡回から外れて(または墜落して)、自機から離れた所で巡回の出発点へ戻した回数
var _thr_i := 0.13


## physics = ColonyPhysics、shared_fcs = 迎角の表を作り終えた制御則(表を共有する)、terrain・colliders は自機と同じもの。
## angle(度)・axial(m)は、オーバルの中心。ground は、そのあたりの地面の最高の高さ(床から。m)。
func setup(p_physics: Node, shared_fcs, terrain, colliders: PackedFloat32Array, angle: float, axial: float, ground_max: float) -> void:
	physics = p_physics
	center_angle = angle
	center_axial = axial
	altitude = ground_max + PATROL_ALT
	flight = Flight.new(physics)
	flight.terrain = terrain
	flight.colliders = colliders
	fcs = FCS.new()
	fcs.share_tables_from(shared_fcs)
	fcs.reset()
	_waypoints.clear()
	var half_width_deg := rad_to_deg(OVAL_HALF_WIDTH / maxf(physics.RADIUS - altitude, 1.0))
	for p in [[-1.0, -1.0], [-1.0, 1.0], [1.0, 1.0], [1.0, -1.0]]:
		_waypoints.append(physics.surface_position(
			center_angle + float(p[0]) * half_width_deg, center_axial + float(p[1]) * OVAL_HALF_LENGTH, altitude))
	grace = SPAWN_GRACE
	_start_at(0, 1.0)


## 最初の点から、次の点のほうへ、軸方向に向けて飛び始める。
func _start_at(index: int, heading: float) -> void:
	var pos: Vector3 = _waypoints[index]
	var up: Vector3 = physics.up_at(pos)
	var fwd := Vector3(signf(heading), 0.0, 0.0)
	var right: Vector3 = fwd.cross(up).normalized()
	flight.pos = pos
	flight.vel = fwd * PATROL_SPEED
	flight.basis = Basis(right, deg_to_rad(START_ALPHA)) * Basis(right, up, -fwd)
	flight.thrust = START_THRUST
	flight.pitch_trim_dh = START_TRIM_DH
	_thr_i = _throttle_for_thrust(START_THRUST)
	flight.throttle = _thr_i
	_wp = (index + 1) % _waypoints.size()
	state = State.PATROL
	_lost = 0.0
	grace = SPAWN_GRACE
	alive = true


func _throttle_for_thrust(thrust: float) -> float:
	var lo := 0.0
	var hi := 1.0
	for k in 30:
		var mid := 0.5 * (lo + hi)
		flight.throttle = mid
		if flight.thrust_target(flight.pos) < thrust:
			lo = mid
		else:
			hi = mid
	return 0.5 * (lo + hi)


## 1 物理ステップ進める。player_pos は自機の位置。戻り値: このステップで自機に与えたダメージ(%)。
func step(dt: float, player_pos: Vector3) -> float:
	firing = false
	if not alive:
		return 0.0
	var d: Vector3 = flight.basis.inverse() * (player_pos - flight.pos)        # 機体の座標: x = 右、y = 上、z = 後ろ
	var range_m: float = d.length()
	var angle_off: float = rad_to_deg(acos(clampf(-d.z / maxf(range_m, 0.001), -1.0, 1.0)))       # 機首からの角度
	grace = maxf(grace - dt, 0.0)
	var seen: bool = grace <= 0.0 and ((range_m < VIEW_RANGE and angle_off < VIEW_HALF_ANGLE) or range_m < VIEW_ANY_RANGE)
	if seen:
		state = State.PURSUE
		_lost = 0.0
	elif state == State.PURSUE:
		_lost += dt
		if _lost > LOSE_TIME:
			state = State.PATROL
			_wp = _nearest_waypoint()
	var info: Dictionary = flight.flight_data()
	var stick_pitch := 0.0
	var stick_roll := 0.0
	var target_speed := PATROL_SPEED
	var agl: float = info["altitude"]
	var up: Vector3 = physics.up_at(flight.pos)
	var vs: float = flight.vel.dot(up)
	var avoid_wall: bool = absf(flight.pos.x) > physics.LENGTH * 0.5 - WALL_MARGIN and flight.vel.x * flight.pos.x > 0.0
	# 地面が近い: 当たるまでの時間が短い(降下中)、地面から GROUND_FLOOR 未満、または前方の地形が高い → 翼を水平にして引き起こす
	var tti: float = agl / (-vs) if vs < -1.0 else 1e9
	if agl < GROUND_FLOOR or tti < GROUND_TTI or _terrain_ahead(float(info["altitude_abs"]), vs):
		var roll_now: float = float(info["roll_deg"])
		stick_roll = clampf(-roll_now / BANK_FULL_ERR, -1.0, 1.0)
		# 引く量は、翼が水平(ロール 0°)で最大、90° 以上(横・背面)では引かない(引くと、地面へ引き込む。先に翼を水平にする)
		stick_pitch = 0.9 * clampf(1.0 - absf(roll_now) / 90.0, 0.0, 1.0)
		target_speed = PURSUE_SPEED
	elif seen and not avoid_wall:
		target_speed = PURSUE_SPEED
		var roll_to: float = rad_to_deg(atan2(d.x, d.y))                       # 揚力の向きを自機へ向けるロール(右が正)
		stick_roll = clampf(roll_to / 40.0, -1.0, 1.0) if angle_off > 2.0 else 0.0
		var aligned: float = clampf(1.0 - absf(roll_to) / 60.0, 0.15, 1.0)    # ロールが合うほど、強く引く
		stick_pitch = clampf(angle_off / 25.0, 0.0, 1.0) * aligned * 0.8
		if d.z > 0.0:
			stick_pitch = maxf(stick_pitch, 0.25)                        # 後ろにいるときも、旋回で向き直る
		# 高度の下限(巡回の高度より下へは、地面の近くでは降りない)
		if agl < 2.5 * GROUND_FLOOR and vs < 0.0:
			stick_pitch = maxf(stick_pitch, 0.3)
	else:
		# 陸のセクタから出かかった(角度 28° 超・軸方向 5500 m 超)ときも、壁の回避と同じに、オーバルの中心へ戻る
		var dev: float = absf(wrapf(physics.angle_deg_at(flight.pos) - center_angle, -180.0, 180.0))
		var recenter: bool = avoid_wall or dev > RECENTER_DEG or absf(flight.pos.x - center_axial) > RECENTER_AXIAL
		var target: Vector3 = _waypoints[_wp] if not recenter else physics.surface_position(center_angle, center_axial, altitude)
		if flight.pos.distance_to(target) < WAYPOINT_RADIUS and not recenter:
			_wp = (_wp + 1) % _waypoints.size()
			target = _waypoints[_wp]
		# 巡回も、追尾と同じ「揚力の向きを目標へ向けて引く」則で、次の点を追う(バンクだけだと、反スピンワードへ飛ぶ間は
		# 体感重力がほぼ 0 になって曲がれず、周回しながら流れて陸のセクタから出る)。
		var dw: Vector3 = flight.basis.inverse() * (target - flight.pos)
		var wp_range: float = dw.length()
		var wp_off: float = rad_to_deg(acos(clampf(-dw.z / maxf(wp_range, 0.001), -1.0, 1.0)))
		var rw: float = rad_to_deg(atan2(dw.x, dw.y))
		if absf(rw) > 90.0:
			# 目標が揚力の面の下(真後ろ・真下を含む): 背面にはならず、バンクして引く。向きは、前回と同じ側を保つ(微小な差で、左右に振れない)
			if absf(dw.x) > 5.0:
				_roll_side = signf(dw.x)
			rw = _roll_side * PATROL_BANK_MAX
		rw = clampf(rw, -PATROL_BANK_MAX, PATROL_BANK_MAX)
		stick_roll = clampf(rw / 40.0, -1.0, 1.0) if wp_off > 2.0 else 0.0
		# 背面に近づいたら、それ以上ロールしない
		var roll_now: float = float(info["roll_deg"])
		if (roll_now > 80.0 and stick_roll > 0.0) or (roll_now < -80.0 and stick_roll < 0.0):
			stick_roll = 0.0
		var aligned_w: float = clampf(1.0 - absf(rw) / 90.0 + 0.3, 0.2, 1.0)
		stick_pitch = clampf(wp_off / 30.0, 0.0, 1.0) * aligned_w * PATROL_PULL
		# 高度: 目標の高度との差から上昇率を決めて、操縦桿に足す(点の高さだけだと、旋回で高度が大きく揺れる)
		var alt_err: float = altitude - float(info["altitude_abs"])
		var cmd_vs: float = clampf(0.12 * alt_err, -12.0, 12.0)
		stick_pitch += clampf(0.02 * (cmd_vs - vs), -0.2, 0.25) * clampf(1.0 - absf(roll_now) / 90.0, 0.0, 1.0)     # バンクが深いときは足さない(降下を深めない)
		# 次の点を行き過ぎた(後ろにある)ときは、点を進める
		if dw.z > 0.0 and wp_range < 3.0 * WAYPOINT_RADIUS:
			_wp = (_wp + 1) % _waypoints.size()
	# 端の壁へ向かっている: 引きを足して、強く旋回する
	if avoid_wall:
		stick_pitch += 0.35 * clampf(1.0 - absf(float(info["roll_deg"])) / 90.0, 0.0, 1.0)       # 翼が水平に近いときだけ足す
	# 天井: 回転軸(高度 RADIUS)に近づいたら、頭を下げる(空気が薄く、無重力に近い)
	if float(info["altitude_abs"]) > physics.RADIUS - 500.0 and vs > 0.0:
		stick_pitch = -0.4
	# 速度: 目標の速度へ(推力は、比例 + 積分)
	var verr: float = target_speed - float(info["speed"])
	_thr_i = clampf(_thr_i + 0.004 * verr * dt, 0.03, 1.0)
	flight.throttle = clampf(_thr_i + 0.01 * verr, 0.03, 1.0)
	fcs.update(flight, stick_pitch, stick_roll, 0.0, dt)
	flight.step(dt)
	# 巡回から大きく外れた・地面に近すぎる・墜落した敵機は、自機から十分離れていれば、巡回の出発点へ戻す(ルーキーの操縦は荒く、
	# 反スピンワードの旋回で流されて、陸のセクタから出たり、地面に当たったりするため)。自機の近くでの墜落は、そのまま墜落(撃墜と同じ扱い)
	var away: bool = flight.pos.distance_to(player_pos) > RESPAWN_MIN_DISTANCE and _waypoints[0].distance_to(player_pos) > RESPAWN_MIN_DISTANCE
	if away and (flight.crashed or _out_of_bounds(agl)):
		respawn_count += 1
		flight.crashed = false
		flight.crash_reason = ""
		flight.crash_detail = ""
		fcs.reset()
		_start_at(0, 1.0)
		return 0.0
	if flight.crashed:
		alive = false
		return 0.0
	# 攻撃: 自機が機首の前方にいるとき、簡易のダメージ(命中率は、近いほど・機首に近いほど高い)
	if state == State.PURSUE and range_m < FIRE_RANGE and angle_off < FIRE_ANGLE and d.z < 0.0:
		firing = true
		var hit: float = lerpf(HIT_NEAR, HIT_FAR, clampf(range_m / FIRE_RANGE, 0.0, 1.0)) * (1.0 - angle_off / FIRE_ANGLE)
		return GUN_RATE * hit * Weapons.GUN_DAMAGE * dt
	return 0.0


## 進む向きの前方 400・800・1400 m の地形が、その地点を通るときの高度(今の降下率で)より高い(余裕 120 m)なら true。地形が無ければ false。
func _terrain_ahead(alt_abs: float, vs: float) -> bool:
	if flight.terrain == null:
		return false
	var speed: float = maxf(flight.vel.length(), 1.0)
	var dir: Vector3 = flight.vel / speed
	for dist in [400.0, 800.0, 1400.0]:
		var ground: float = flight.terrain.ground_at(flight.pos + dir * dist)
		if ground + 120.0 > alt_abs + vs * (dist / speed):
			return true
	return false


## 陸のセクタから大きく外れた(角度 40° 超、軸方向 7000 m 超)、または地面に近すぎる(地面から 60 m 未満)。
func _out_of_bounds(agl: float) -> bool:
	var dev: float = absf(wrapf(physics.angle_deg_at(flight.pos) - center_angle, -180.0, 180.0))
	return dev > 40.0 or absf(flight.pos.x - center_axial) > 7000.0 or agl < 60.0


## 見失って巡回へ戻るとき、前方にある一番近い点を選ぶ(後ろの点を選ぶと、無駄な 180° 旋回になる)。前方に無ければ、一番近い点。
func _nearest_waypoint() -> int:
	var best := -1
	var best_d := 1e30
	var any_best := 0
	var any_d := 1e30
	var inv: Basis = flight.basis.inverse()
	for i in _waypoints.size():
		var dist: float = flight.pos.distance_to(_waypoints[i])
		if dist < any_d:
			any_d = dist
			any_best = i
		if (inv * (_waypoints[i] - flight.pos)).z < 0.0 and dist < best_d:
			best_d = dist
			best = i
	return best if best >= 0 else any_best


## 撃墜(自機の弾で耐久が尽きた)。
func destroy() -> void:
	alive = false
	firing = false
