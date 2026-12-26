extends RefCounted
## Four-wheel rigid-body car model in the rotating frame of the colony (ground mode of the vehicle).
##
## JP: 4 輪の自動車の運動モデル(ビークルの走行モード。`SPECS/vehicle.md`)。剛体 6 自由度 + 4 輪。
## 遠心力とコリオリの力は `ColonyPhysics.acceleration_at` から出し、特別な補正は入れない(走る向きで重さが変わる)。
## 回転の式は、`f16_flight.gd` と同じ(慣性系の角速度で解く)。
## 地面は、Callable `ground.call(位置)` で与える: {"h": 床からの高さ, "kind": "paved"(舗装)/ "ground"、建物の屋根なら "roof": true}。
## 摩擦と駆動力は、斜面の傾きで変えない(諸元のまま。登れる所まで登る。user 指示 2026-12-24)。
## 斜面で登れなくなったら・止まったら、その場に留まる(`parked`。下りの向きへの操作で解ける)。
## 壁: 建物などの段差(WALL_STEP)と、傾きが約 70° を超える地形の上り。
## `class_name` は付けない(`--script` の検査で認識されないため)。

const AIR_DENSITY := 1.2
const SUBSTEP := 1.0 / 240.0
const SLIP_REF := 0.09                ## 横すべり角(rad)。この角で、摩擦の約 76 %
const V_SLIP_MIN := 2.5               ## すべり角の計算に使う、前進の速さの下限(m/s)
const V_ROLL := 0.3                   ## 転がり抵抗を滑らかにする速さ
const HOLD_GAIN := 20.0                ## 停止の保持の強さ(速さ 1 m/s あたり、荷重の何倍の力か)
const WALL_STEP := 0.55               ## 車輪の下の地面が、傾き MAX_SLOPE の分より、これ以上急に高くなれば、壁(m)
const MAX_SLOPE := 2.75               ## 登れる地形の傾き(高さ / 水平距離。約 70°)
const PARK_TILT := 0.175              ## この傾き(rad。約 10°)より急な所で、その場に留める
const PARK_SETTLE := 0.2              ## 始めてから、この秒数は留めない(急斜面では、滑り出す前に留める)
const PARK_STALL := 1.0               ## 登りの向きへ押しても進まない時間(秒)が、これを超えたら留める
const INPUT_MIN := 0.1                ## 前後の操作を、押しているとみなす下限
const CLIMB_MIN := 0.05               ## 進む向きの上り(sin)が、これより大きければ、登り
const PARK_CATCH := 2.0                ## 操作を離していて、これより遅ければ、斜面で留める(m/s。急斜面に置いて滑り出す分を含む)
const ROLLBACK := 0.4                 ## この速さ(m/s)でずり下がったら、留める
const WALL_RISE_MIN := 0.003         ## 1 回の刻みで、地面がこれ以下しか上がらなければ、壁にしない(m)
const STABLE_ANGLE := 0.17            ## 姿勢の安定(spec の stabilize): 地面からの傾きがこれ(rad)を超えたら、戻す
const STABLE_RATE := 2.0              ## 戻す速さ(rad/s)
const STABLE_DAMP := 3.0              ## そのときの、ピッチ・ロールの回転の減らし方(1/s)
const HARD_MARGIN := 0.1              ## 沈み込みの限界(静止の沈み + stroke + この値)。超えた分は、押し戻す
const STEER_RATE := 2.5               ## 舵が切れる速さ(全量 / 秒)
const NORMAL_SPAN := 0.4              ## 地面の傾きを調べる距離(m)

var physics: Node
var ground: Callable
var spec: Dictionary

var pos := Vector3.ZERO               ## 重心の位置
var vel := Vector3.ZERO
var basis := Basis.IDENTITY
var w := Vector3.ZERO                 ## 角速度(車体の局所軸。回転座標系に対して)

var axis_drive := 0.0                 ## 前後の操作(-1〜1)。前向きに走っていて負なら制動、止まれば後退
var axis_steer := 0.0                 ## 左右の操作(-1〜1。+ = 右)
var handbrake := false

var steer := 0.0                      ## 今の舵(-1〜1)
var wheels: Array = []                ## 車輪ごとの {"pos", "front", "contact", "load", "kind", "depth"}
var contacts := 0
var blocked := false                  ## この step で、壁に止められた
var blocked_by_roof := false          ## その壁が、建物
var load_total := 0.0                 ## 車輪の法線力の合計(N)
var lateral := 0.0                    ## 車輪から受ける、右向きの加速度(m/s²)
var parked := false                   ## 斜面で、その場に留まっている
var ground_tilt := 0.0                ## 接地している地面の傾き(rad)
var _age := 0.0
var _stall := 0.0
var _dir_was := 0
var _brake_was := false
var _advanced := false                ## 今の押し方で、一度進んだ
var _from_rest := false               ## 今の押し方は、止まった状態(下がっていない)から始めた
var _park_axis := 0.0                 ## 留まったときの、操作の量
var no_park := false                  ## 留めない(頂上付近で、水平にしている間)
var speed_limit := INF                ## 前進の速さの上限(m/s。駆動を切る)
var reverse_limit := 8.0              ## 後退の速さの上限(m/s)

var _good_pos := Vector3.ZERO         ## 壁にめり込んでいなかった最後の位置と向き(止められたら、ここへ戻す)
var _good_basis := Basis.IDENTITY
var _good_ground: Array = []          ## そのときの、車輪ごとの地面 {"p": 車輪の位置, "h": 地面の高さ}


func _init(p_physics: Node, p_ground: Callable, p_spec: Dictionary) -> void:
	physics = p_physics
	ground = p_ground
	spec = p_spec
	var x0: float = spec["mass"] * 9.81 / 4.0 / spec["spring"]          # 静止時の沈み
	for z in [-spec["front"], spec["rear"]]:
		for x in [-spec["track"] * 0.5, spec["track"] * 0.5]:
			# 接地点(脚が伸びきった位置)。静止時に、重心が cg_height になる
			wheels.append({"pos": Vector3(x, -(spec["cg_height"] + x0), z), "front": z < 0.0, "contact": false, "load": 0.0, "kind": "road", "depth": 0.0})


## 地面の上の、向き heading(前向きの単位ベクトル)の静止の状態にする。
func place(ground_pos: Vector3, heading: Vector3) -> void:
	var up: Vector3 = physics.up_at(ground_pos)
	var g: Dictionary = ground.call(ground_pos)
	var on: Vector3 = ground_pos + up * (float(g["h"]) - physics.altitude_at(ground_pos))
	var normal := _normal_of(up, _gradient(on, up, g))       # 斜面では、車体を地面の向きに合わせて置く
	var fwd := (heading - normal * heading.dot(normal)).normalized()
	start(on + normal * float(spec["cg_height"]), Basis(fwd.cross(normal), normal, -fwd).orthonormalized(), Vector3.ZERO)


## 重心の位置・向き・速度を決めて、始める(飛行からの切り替え・出現・位置の復元)。
func start(at: Vector3, p_basis: Basis, velocity: Vector3) -> void:
	pos = at
	basis = p_basis.orthonormalized()
	vel = velocity
	w = Vector3.ZERO
	steer = 0.0
	parked = false
	ground_tilt = 0.0
	_age = 0.0
	_stall = 0.0
	_dir_was = 0
	_brake_was = false
	_advanced = false
	_from_rest = false
	_park_axis = 0.0
	lateral = 0.0
	blocked = false
	contacts = 0
	_good_pos = pos
	_good_basis = basis
	_good_ground = []
	for wheel in wheels:
		var p: Vector3 = pos + basis * (wheel["pos"] as Vector3)
		_good_ground.append({"p": p, "h": float(ground.call(p)["h"])})


func forward() -> Vector3:
	return -basis.z


## 前向きの速さ(m/s。後退は負)。
func speed() -> float:
	return vel.dot(forward())


func step(dt: float) -> void:
	blocked = false
	blocked_by_roof = false
	_update_park_input()
	if parked:
		vel = Vector3.ZERO
		w = Vector3.ZERO
		return
	var n := maxi(ceili(dt / SUBSTEP), 1)
	for i in n:
		_substep(dt / n)
		if blocked:
			break
	_check_park(dt)


## 押している向き(1 = 前進、-1 = 後退、0 = 離している)。
func _direction() -> int:
	return 0 if absf(axis_drive) <= INPUT_MIN else (1 if axis_drive > 0.0 else -1)


## 押している向きが、登りか。
func _climbing(dir: int) -> bool:
	return dir != 0 and forward().dot(physics.up_at(pos)) * dir > CLIMB_MIN


## 留まるのを解く: 下りの向きへ押した・押し直した・さらに強く押した・駐車ブレーキ・水平にしている間(no_park)。
func _update_park_input() -> void:
	if handbrake:                                     # 駐車ブレーキの間は、留めたまま
		_brake_was = true
		_stall = 0.0
		return
	var dir := _direction()
	if _brake_was:                                    # 離した: 前後の操作があれば、押し直したのと同じ(坂道発進)
		_brake_was = false
		_dir_was = 0
	var pressed := dir != 0 and dir != _dir_was
	_dir_was = dir
	if pressed:
		_stall = 0.0
		_advanced = false
	if pressed:
		_from_rest = speed() * dir > -0.2
	if no_park or pressed or (dir != 0 and not _climbing(dir)) or (dir != 0 and absf(axis_drive) > _park_axis + 0.2):
		if parked:
			_stall = 0.0
		parked = false


## 斜面で、登れない(押しても進まない・進んだ後でずり下がる)か、操作を離して止まったら、その場に留める。前進も後退も同じ。
func _check_park(dt: float) -> void:
	_age += dt
	var dir := 0 if handbrake else _direction()
	if no_park or ground_tilt < PARK_TILT or contacts == 0 or _age < PARK_SETTLE or overturned() or (dir != 0 and not _climbing(dir)):
		_stall = 0.0
		return
	if dir == 0:
		parked = vel.length() < PARK_CATCH
	else:
		var along := speed() * dir
		_advanced = _advanced or along > 0.5
		_stall = _stall + dt if along < 0.3 and along > -1.0 else 0.0        # 速く下がっている間(ブレーキ中)は、数えない
		# 進んだ後か、止まった状態から押し始めて、ずり下がったら、すぐ留める
		parked = _stall > PARK_STALL or ((_advanced or _from_rest) and along < -ROLLBACK)
	if parked:
		_park_axis = absf(axis_drive)
		vel = Vector3.ZERO
		w = Vector3.ZERO


func _substep(dt: float) -> void:
	steer = move_toward(steer, clampf(axis_steer, -1.0, 1.0), STEER_RATE * dt)
	var v := speed()
	var drive := 0.0
	var brake := 0.0
	var axis := clampf(axis_drive, -1.0, 1.0)
	if axis > 0.0:
		if v < -0.5:
			brake = axis
		else:
			drive = axis * minf(spec["drive_force"], spec["power"] / maxf(absf(v), 1.0)) * clampf(speed_limit - v, 0.0, 1.0)
	elif axis < 0.0:
		if v > 0.5:
			brake = -axis
		else:
			drive = axis * spec["drive_force"] * 0.6 * clampf(reverse_limit + v, 0.0, 1.0)
	elif bool(spec.get("release_brake", false)):
		brake = 1.0                                   # 操作を離すと、すぐ止まる(今のビークル並みの扱い)
	var hold := handbrake or (axis == 0.0 and vel.length() < 0.6)
	var steer_limit := minf(deg_to_rad(spec["steer_deg"]), atan((spec["front"] + spec["rear"]) * spec["steer_accel"] / maxf(v * v, 1.0)))
	var steer_angle := steer * steer_limit

	var force := -vel * vel.length() * 0.5 * AIR_DENSITY * float(spec["cda"])
	var moment := Vector3.ZERO                        # 世界の成分
	var w_world := basis * w
	var driven: String = spec["drive_wheels"]
	var n_driven := 2.0 if driven != "all" else 4.0
	var static_depth: float = spec["mass"] * 9.81 / 4.0 / spec["spring"]
	var depths := []                                  # 地面に垂直な沈み込み
	var normals := []
	var grounds := []
	for i in wheels.size():
		var wheel: Dictionary = wheels[i]
		var p := pos + basis * (wheel["pos"] as Vector3)
		var up: Vector3 = physics.up_at(p)
		var g: Dictionary = ground.call(p)
		var h := float(g["h"])
		var under: float = h - physics.altitude_at(p)         # 鉛直の沈み込み
		var normal := up
		var depth := under
		if under > -0.5:                              # 宙に高く浮いた車輪は、傾きを調べない
			var grad := _gradient(p, up, g)
			normal = _normal_of(up, grad)
			depth = under * normal.dot(up)
			if under > 0.0 and _is_wall(p, g, grad, _good_ground[i]):
				blocked = true
				blocked_by_roof = blocked_by_roof or bool(g.get("roof", false))
		depths.append(depth)
		normals.append(normal)
		grounds.append({"p": p, "h": h})
		wheel["kind"] = g["kind"]
		wheel["depth"] = depth
		wheel["contact"] = depth > 0.0
		wheel["load"] = 0.0
	if blocked:                                       # 壁: めり込む前の位置へ戻して止める(戻さないと、次も壁の中で、動けなくなる)
		pos = _good_pos
		basis = _good_basis
		vel = Vector3.ZERO
		w = Vector3.ZERO
		return
	_good_pos = pos
	_good_basis = basis
	_good_ground = grounds
	contacts = 0                                      # 壁で止まった刻みは、前の接地の数を残す(地上にいるのに、宙と扱わない)
	load_total = 0.0
	var deepest := -1
	for i in wheels.size():
		var wheel: Dictionary = wheels[i]
		if not wheel["contact"]:
			continue
		contacts += 1
		var r: Vector3 = basis * (wheel["pos"] as Vector3)
		var p := pos + r
		var up: Vector3 = physics.up_at(p)
		var normal: Vector3 = normals[i]
		var vp := vel + w_world.cross(r)
		var vn := vp.dot(normal)
		var depth: float = depths[i]
		var other: float = maxf(depths[i ^ 1], 0.0)                 # 左右の相手の車輪
		if depth > static_depth + spec["stroke"] + HARD_MARGIN and (deepest < 0 or depth > float(depths[deepest])):
			deepest = i
		var load: float = spec["spring"] * depth - spec["damper"] * vn + spec["anti_roll"] * (depth - other)
		if depth > static_depth + spec["stroke"]:
			load += spec["spring"] * 15.0 * (depth - static_depth - spec["stroke"])
		load = clampf(load, 0.0, spec["mass"] * 9.81 * 4.0)
		wheel["load"] = load
		load_total += load
		var fwd := forward() - normal * forward().dot(normal)
		fwd = fwd.normalized()
		if wheel["front"] and steer_angle != 0.0:
			fwd = fwd.rotated(normal, -steer_angle)
		var right := fwd.cross(normal).normalized()
		var v_f := vp.dot(fwd)
		var v_l := vp.dot(right)
		var paved: bool = wheel["kind"] != "ground"
		var mu: float = spec["mu"] if paved else spec["mu_ground"]
		var roll: float = spec["roll_road"] if paved else spec["roll_ground"]
		var f_long := -roll * load * tanh(v_f / V_ROLL)
		var is_driven: bool = driven == "all" or (driven == "front") == bool(wheel["front"])
		if is_driven:
			f_long += drive / n_driven
		if brake > 0.0:
			f_long -= spec["brake_force"] * brake * (0.3 if wheel["front"] else 0.2) * tanh(v_f / V_ROLL)
		var f_side := -mu * load * tanh(v_l / maxf(absf(v_f), V_SLIP_MIN) / SLIP_REF)
		if hold:                                      # 停止の保持(坂でも動かない)
			f_long = -v_f * load * HOLD_GAIN
			f_side = -v_l * load * HOLD_GAIN
		var limit := mu * load
		var total := Vector2(f_long, f_side).length()
		if total > limit and total > 0.0:             # 摩擦円
			f_long *= limit / total
			f_side *= limit / total
		var friction := fwd * f_long + right * f_side
		force += normal * load + friction
		# 駆動・制動・横の力の腕の長さ(上下)は force_arm 倍(1 = 実車どおり)。小さいと、急な加速・急斜面で、ひっくり返りにくい
		var arm: Vector3 = r - basis.y * (r.dot(basis.y) * (1.0 - float(spec.get("force_arm", 1.0))))
		moment += r.cross(normal * load) + arm.cross(friction)

	var ground_up := Vector3.ZERO                     # 接地している車輪の下の、地面の向きの平均(宙では、床の「上」)
	for i in wheels.size():
		if wheels[i]["contact"]:
			ground_up += normals[i] as Vector3
	ground_tilt = 0.0 if ground_up == Vector3.ZERO else ground_up.angle_to(physics.up_at(pos))
	lateral = lerpf(lateral, force.dot(basis.x) / float(spec["mass"]), minf(dt * 10.0, 1.0))
	var acc: Vector3 = force / float(spec["mass"]) + physics.acceleration_at(pos, vel)
	vel += acc * dt
	pos += vel * dt
	if deepest >= 0:                                  # 落下の着地などで、ばねを突き抜けた分は、押し戻す
		var n_out: Vector3 = normals[deepest]
		var excess: float = float(depths[deepest]) - (static_depth + float(spec["stroke"]) + HARD_MARGIN)
		pos += n_out * excess
		_good_pos = pos
		vel -= n_out * minf(vel.dot(n_out), 0.0)
	# 回転: 慣性系に対する角速度 wa = w + Ω(車体の成分)。I dwa/dt + wa × (I wa) = M
	var inv := basis.inverse()
	var spin: Vector3 = inv * physics.SPIN
	var wa := w + spin
	var inertia: Vector3 = spec["inertia"]
	var wa_dot: Vector3 = (inv * moment - wa.cross(inertia * wa)) / inertia
	w += (wa_dot + w.cross(spin)) * dt
	var turn := (basis * w) * dt
	if turn.length_squared() > 1e-16:
		basis = (Basis(turn.normalized(), turn.length()) * basis).orthonormalized()
	if bool(spec.get("stabilize", false)):
		_stabilize(physics.up_at(pos) if ground_up == Vector3.ZERO else ground_up.normalized(), dt)


## 車体が target から大きく傾いたら、戻す(起伏で跳ねても、横転しない。今のビークル並みの扱い。実車には無い)。
func _stabilize(target: Vector3, dt: float) -> void:
	var axis := basis.y.cross(target)
	var angle := basis.y.angle_to(target)
	if angle <= STABLE_ANGLE or axis.length_squared() < 1e-12:
		return
	basis = (Basis(axis.normalized(), minf(angle - STABLE_ANGLE, STABLE_RATE * dt)) * basis).orthonormalized()
	var keep := maxf(1.0 - STABLE_DAMP * dt, 0.0)
	w.x *= keep
	w.z *= keep


## p の下の地面の傾き (軸方向, 円周方向)。g = p の地面。建物の屋根と地面の境は、傾きに数えない。
func _gradient(p: Vector3, up: Vector3, g: Dictionary) -> Vector2:
	var es: Vector3 = up.cross(Vector3(1.0, 0.0, 0.0)).normalized()
	var roof := bool(g.get("roof", false))
	var h0 := float(g["h"])
	var out := Vector2.ZERO
	var axes := [Vector3(1.0, 0.0, 0.0), es]
	for k in 2:
		var other: Dictionary = ground.call(p + (axes[k] as Vector3) * NORMAL_SPAN)
		if bool(other.get("roof", false)) == roof:
			out[k] = (float(other["h"]) - h0) / NORMAL_SPAN
	return out


func _normal_of(up: Vector3, grad: Vector2) -> Vector3:
	var es: Vector3 = up.cross(Vector3(1.0, 0.0, 0.0)).normalized()
	return (up - Vector3(1.0, 0.0, 0.0) * clampf(grad.x, -MAX_SLOPE, MAX_SLOPE) - es * clampf(grad.y, -MAX_SLOPE, MAX_SLOPE)).normalized()


## 車輪が p(地面 g・傾き grad)へ来たとき、前の位置(before = {"p", "h"})から見て、壁かどうか。
func _is_wall(p: Vector3, g: Dictionary, grad: Vector2, before: Dictionary) -> bool:
	var rise: float = float(g["h"]) - float(before["h"])
	if rise <= WALL_RISE_MIN:
		return false                                  # 止まりかけのわずかな食い込みは、壁にしない(壁にすると、動けなくなる)
	var delta: Vector3 = p - (before["p"] as Vector3)
	var up: Vector3 = physics.up_at(p)
	var moved := (delta - up * delta.dot(up)).length()
	if rise > WALL_STEP + MAX_SLOPE * moved:
		return true                                   # 段差(建物・崖)
	return not bool(g.get("roof", false)) and grad.length() > MAX_SLOPE


## 横転しているか(車体の上が、床の「上」から 70° 以上傾いた)。
func overturned() -> bool:
	return basis.y.dot(physics.up_at(pos)) < 0.34
