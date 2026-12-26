extends SceneTree
## Ground driving of the vehicle in the real colony scene: climbing the end mountain, tilting, levelling in drone mode.
##
## JP: 屋外の場面で、ビークルの走行を確かめる: 端の山(手元の user://endcap/)の麓から走って、登れなくなったらその場に留まるか、頂上付近で水平になるか、車体が斜面に合わせて傾くか、
## 飛行に切り替えると水平へ戻るか、乗り降りと位置の復元。端の山のデータが無ければ、山の項目は飛ばす。
##     godot4 --headless --path . --script res://tools/checks/vehicle_drive_check.gd

var _scene: Node3D
var _vehicle: CharacterBody3D
var _cp: Node
var _frames := 0
var _walls: Array = []
var _fail := 0


func _expect(label: String, ok: bool, got = null) -> void:
	print("%s %s%s" % ["OK " if ok else "NG ", label, "" if got == null else "  (%s)" % str(got)])
	if not ok:
		_fail += 1


func _initialize() -> void:
	_scene = load("res://scenes/colony.tscn").instantiate()
	root.add_child(_scene)
	_vehicle = _scene.get_node("Vehicle")
	_cp = root.get_node("ColonyPhysics")


## 走行を seconds 秒(操作 drive)。場面の物理は使わず、ここから進める。
## aim = 走らせたい向き(軸方向 ±1。0 = ハンドルを切らない)。
func _run(seconds: float, drive: float, aim := 0.0) -> void:
	for i in int(seconds * 60.0):
		if _vehicle.mode != _vehicle.Mode.GROUND:
			return
		_vehicle._dyn.axis_drive = drive
		var steer := 0.0
		if aim != 0.0:
			var b: Basis = _vehicle._dyn.basis
			var want := Vector3(aim, 0.0, 0.0)
			steer = clampf(b.x.dot(want) * 2.0 + (0.0 if (-b.z).dot(want) > 0.0 else signf(b.x.dot(want) + 1e-6)), -1.0, 1.0)
		_vehicle._dyn.axis_steer = steer
		_vehicle._dyn.speed_limit = 30.0
		_vehicle.drive(1.0 / 60.0)


func _tilt() -> float:
	return rad_to_deg(acos(clampf(_vehicle.global_transform.basis.y.dot(_cp.up_at(_vehicle.global_position)), -1.0, 1.0)))


## 角度 angle・軸方向 x の地面に、軸の向き heading_x で置く。
func _put(angle: float, x: float, heading_x: float) -> void:
	var at: Vector3 = _cp.surface_position(angle, x, _cp.ground_height_at(_cp.surface_position(angle, x)))
	var up: Vector3 = _cp.up_at(at)
	var fwd := Vector3(heading_x, 0.0, 0.0)
	_vehicle.global_transform = Transform3D(Basis(fwd.cross(up), up, -fwd).orthonormalized(), at)
	_vehicle.velocity = Vector3.ZERO


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames < 5:
		return false
	if _frames == 5:
		_setup_walls()
		return false
	if _frames < 30:                                   # 物理の世界と SpringArm が、壁を見つけるまで待つ
		return false
	_check_walls()

	_put(0.0, 1000.0, 1.0)
	_run(2.0, 0.0)
	_expect("平地: 接地して、止まっている", _vehicle.on_ground and _vehicle.velocity.length() < 0.2, [_vehicle.on_ground, _vehicle.velocity.length()])
	_expect("平地: 降りられる", _vehicle.can_dismount())
	var x0: float = _vehicle.global_position.x
	_run(3.0, 1.0)
	_expect("平地: 前へ走る", _vehicle.global_position.x > x0 + 10.0, _vehicle.global_position.x - x0)
	_expect("平地を走るだけでは、飛行に切り替わらない", _vehicle.mode == _vehicle.Mode.GROUND)

	_check_building()

	var terrain = _cp.terrain
	if terrain == null or terrain.end_mountains.is_empty():
		print("端の山のデータが無いので、山の項目は飛ばす")
	else:
		_climb(terrain)

	quit(1 if _fail > 0 else 0)
	print("ビークルの走行の検査: %s" % ("すべて OK" if _fail == 0 else "NG %d 件" % _fail))
	return true


## 平地に置き、前と後ろに固定の物(StaticBody)の壁を立てる。
func _setup_walls() -> void:
	_scene._toggle_ride()
	_vehicle.set_physics_process(false)
	if _vehicle.mode != _vehicle.Mode.GROUND:
		_vehicle.toggle_mode()
	_put(0.0, 1000.0, 1.0)
	for offset: float in [-4.0, 8.0]:                    # 後ろ(カメラの側)と前
		var body := StaticBody3D.new()
		var shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(10.0, 10.0, 0.4)
		shape.shape = box
		body.add_child(shape)
		_scene.add_child(body)
		var t: Transform3D = _vehicle.global_transform
		body.global_transform = Transform3D(t.basis, t.origin - t.basis.z * offset + t.basis.y * 3.0)
		_walls.append(body)


## 固定の物の壁: 追尾カメラは手前に留まる。押し当てていても、接地のまま。
func _check_walls() -> void:
	var cam: Camera3D = _vehicle.chase_camera
	_expect("固定の物を背にすると、追尾カメラは手前に留まる", cam.position.z < 4.0, cam.position.z)
	_run(1.0, 0.0)
	var airborne := 0
	for i in 180:
		_run(1.0 / 60.0 + 1e-6, 1.0)
		if not _vehicle.can_dismount():
			airborne += 1
	var reach: float = _vehicle.global_position.x - 1000.0
	_expect("固定の物の壁で止まる", reach > 2.0 and reach < 8.0, reach)
	_expect("固定の物の壁に押し当てていても、接地のまま", airborne == 0, airborne)
	for body: Node in _walls:
		body.free()


## 建物の壁際で飛行から走行にしても屋根へ飛ばない。壁に押し当てている間も、接地のまま。
func _check_building() -> void:
	var b = _cp.buildings
	if b == null:
		print("建物のデータが無いので、建物の項目は飛ばす")
		return
	var tried := 0
	var jumped := 0
	var airborne := 0
	for i in range(-300, 300):
		if tried >= 30:
			break
		var x := 1000.0 + i * 3.0
		var here: Vector3 = _cp.surface_position(0.0, x, _cp.ground_height_at(_cp.surface_position(0.0, x)))
		var ahead: Vector3 = _cp.surface_position(0.0, x + 1.2, 1.0)
		if b.roof_altitude_at(here) > 0.1 or b.roof_altitude_at(ahead) < 4.0:
			continue                                          # 壁の手前(車輪が壁の中になる位置)だけ
		tried += 1
		if _vehicle.mode != _vehicle.Mode.DRONE:
			_vehicle.toggle_mode()
		_put(0.0, x, 1.0)
		_vehicle.toggle_mode()
		var h0: float = _cp.altitude_at(_vehicle.global_position)
		_run(0.5, 0.0)
		if _cp.altitude_at(_vehicle.global_position) - h0 > 2.0:
			jumped += 1
		_run(2.5, 1.0)
		if not _vehicle.can_dismount():
			airborne += 1
	_expect("建物の壁際で走行にしても、屋根の上へ飛ばない(%d か所)" % tried, tried > 0 and jumped == 0, jumped)
	_expect("壁に押し当てていても、接地のまま(降りられる)", airborne == 0, airborne)
	if _vehicle.mode != _vehicle.Mode.GROUND:
		_vehicle.toggle_mode()


## 陸の地形と端の山の、最も高い点(角度・端からの距離 or 軸方向)を、粗く探して、細かく詰める。
func _highest(angle0: float, angle1: float, x0: float, x1: float) -> Vector3:
	var terrain = _cp.terrain
	var best := Vector2(angle0, x0)
	var best_h := -INF
	var a := angle0
	while a <= angle1:
		var x := x0
		while x <= x1:
			var h: float = terrain.surface_altitude(a, x)
			if h > best_h:
				best_h = h
				best = Vector2(a, x)
			x += 25.0
		a += 0.5
	var center := best
	for i in range(-20, 21):
		for j in range(-20, 21):
			var q := center + Vector2(i * 0.03, j * 1.5)
			var h: float = terrain.surface_altitude(q.x, q.y)
			if h > best_h:
				best_h = h
				best = q
	return _cp.surface_position(best.x, best.y, best_h)


## 頂上に置くと水平になり、走り回っても、傾きが短い時間に切り替わらない。
func _check_summit(label: String, top: Vector3) -> void:
	if _vehicle.mode != _vehicle.Mode.GROUND:
		_vehicle.toggle_mode()
	_put(_cp.angle_deg_at(top), top.x, 1.0)
	_run(3.0, 0.0)
	_expect("%sの頂上(%.0f m)で、水平になる" % [label, _cp.altitude_at(top)], _vehicle._summit and _tilt() < 3.0, [_vehicle._summit, _tilt()])
	var changes := 0
	var was: bool = _vehicle._summit
	var worst := 0.0
	for i in 40:
		_run(0.1, 0.3)
		if _vehicle._summit != was:
			changes += 1
			was = _vehicle._summit
		if _vehicle._summit and _vehicle._level >= 1.0:
			worst = maxf(worst, _tilt())
	_expect("%sの頂上を走っても、判定がばたつかない" % label, changes <= 1, changes)
	_expect("%sの頂上付近では、傾かない" % label, worst < 8.0, worst)


## 頂上付近の斜面(傾き 18° 超)に置いても、水平になる。
func _check_summit_slopes() -> void:
	var tried := 0
	var tilted := []
	var rng := RandomNumberGenerator.new()
	rng.seed = 1
	for i in 40000:
		if tried >= 20:
			break
		var at: Vector3 = _cp.surface_position(rng.randf_range(-180.0, 180.0), rng.randf_range(-14000.0, 14000.0))
		var h: float = _cp.terrain.surface_at(at)
		var slope: float = (_cp.terrain.surface_at(at + Vector3(2.0, 0.0, 0.0)) - h) / 2.0
		if absf(slope) < 0.33 or not _vehicle._is_summit(at, false):
			continue
		tried += 1
		if _vehicle.mode != _vehicle.Mode.GROUND:
			_vehicle.toggle_mode()
		_put(_cp.angle_deg_at(at), at.x, 1.0)
		_run(4.0, 0.0)
		if _tilt() > 8.0:
			tilted.append(int(_tilt()))
	_expect("頂上付近の斜面に置いても、水平になる(%d か所)" % tried, tried > 0 and tilted.size() <= tried / 10, tilted)


func _climb(terrain) -> void:
	var m: Dictionary = terrain.end_mountains[0]
	var end_x: float = m["end_x"]
	var inward: float = m["inward"]
	var x_far := end_x + inward * 3450.0
	_check_summit("端の山", _highest(-180.0, 179.5, minf(end_x, x_far), maxf(end_x, x_far)))
	for f in terrain.fields:                          # 地形の山(奥多摩など)。端の山の範囲の外で、一番高い所
		var c: float = f.center_deg()
		var top := _highest(c - 29.0, c + 29.0, -11000.0, 11000.0)
		if _cp.altitude_at(top) > 100.0:
			_check_summit("地形の陸(%.0f°)" % c, top)

	_check_summit_slopes()

	# まっすぐ山へ向かって走る: 登れなくなっても、走行のまま、その場に留まる
	var stayed := []
	var modes_kept := true
	for k in 12:
		if _vehicle.mode != _vehicle.Mode.GROUND:
			_vehicle.toggle_mode()
		_put(k * 30.0 - 180.0, end_x + inward * 3400.0, -inward)
		for i in 180:
			_run(1.0, 1.0, -inward)
			if _vehicle._dyn.parked:
				break
		modes_kept = modes_kept and _vehicle.mode == _vehicle.Mode.GROUND
		if _vehicle._dyn.parked:
			var held: Vector3 = _vehicle.global_position
			_run(3.0, 1.0)
			_run(3.0, 0.0)
			stayed.append([int(_cp.altitude_at(held)), snappedf(_vehicle.global_position.distance_to(held), 0.1)])
	_expect("登れなくなっても、走行のまま(飛行に切り替えない)", modes_kept)
	_expect("斜面で留まった所から、動かない(3 m 以内)", not stayed.is_empty() and stayed.all(func(e: Array) -> bool: return e[1] < 3.0), stayed)

	_put(0.0, end_x + inward * 2600.0, -inward)
	_run(3.0, 0.0)
	var before := _tilt()
	_expect("斜面に置くと、傾いて止まっている", before > 10.0 and _vehicle.velocity.length() < 0.5, [before, _vehicle.velocity.length()])
	var at: Vector3 = _vehicle.global_position
	_run(5.0, 0.0)
	_expect("斜面で 5 秒、ずれない(1 m 以内)", _vehicle.global_position.distance_to(at) < 1.0, _vehicle.global_position.distance_to(at))
	_expect("斜面でも降りられる", _vehicle.can_dismount())
	var pose: Dictionary = _scene.capture_pose()
	_put(0.0, 1000.0, 1.0)
	_run(1.0, 0.0)
	_scene.restore_pose(pose)
	_vehicle.set_physics_process(false)
	_expect("位置の復元で、斜面の姿勢に戻る", _vehicle.global_position.distance_to(at) < 1.5 and absf(_tilt() - before) < 5.0, _tilt())

	_vehicle.toggle_mode()                                   # 飛行へ
	for i in 6:
		_vehicle._physics_process(1.0 / 60.0)
	var mid := _tilt()
	_expect("飛行に切り替えた直後は、まだ傾きが残る(なめらかに戻る)", mid > 0.5 and mid < before, mid)
	for i in 90:
		_vehicle._physics_process(1.0 / 60.0)
	_expect("約 1.5 秒で、水平に戻る", _tilt() < 1.0, _tilt())
