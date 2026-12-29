extends SceneTree
## Ground driving of the vehicle in the real colony scene: climbing the end mountain, tilting, levelling in drone mode.
##
## JP: 屋外の場面で、ビークルの走行を確かめる: 端の山(手元の user://endcap/)の麓から走って、登れなくなったらその場に留まるか、頂上でバタつかないか、車体が斜面に合わせて傾くか、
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
	root.get_node("UiState").cfg_path = "user://ui_check.cfg"      # user の設定は変えない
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
	_check_seat()
	_check_rim()
	_check_step()
	_check_look()

	var terrain = _cp.terrain
	if terrain == null or not _has_mountain(terrain):
		print("端の山のデータが無いので、山の項目は飛ばす")
	else:
		_climb(terrain)

	quit(1 if _fail > 0 else 0)
	print("ビークルの走行の検査: %s" % ("すべて OK" if _fail == 0 else "NG %d 件" % _fail))
	return true


## 平地に置き、前と後ろに固定の物(StaticBody)の壁を立てる。
func _setup_walls() -> void:
	root.get_node("UiState").set_vehicle_kind("mystery")           # 走りの項目は、謎ビークルで確かめる
	root.get_node("UiState").set_vehicle_tuned(true)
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


## 種類 AE86: 外観と車輪、ローターは飛行中だけ。モデルが置かれていなければ飛ばす。設定は検査用の ui.cfg に書く。
func _check_look() -> void:
	var ui := root.get_node("UiState")
	var kinds = load("res://scripts/vehicle_kinds.gd")
	if not kinds.available(kinds.index_of("ae86")):
		print("AE86 の外観モデルが無いので、外観の項目は飛ばす")
		return
	var saved: String = ui.vehicle_kind
	ui.set_vehicle_kind("ae86")
	var car: Dictionary = _vehicle._car
	_expect("AE86: 車輪を 4 つ切り出す", not car.is_empty() and car["wheels"].size() == 4)
	_expect("AE86: 前輪は 2 つ", car["wheels"].filter(func(w: Dictionary) -> bool: return w["front"]).size() == 2)
	_expect("AE86: 走行中は、ローターが無い", not _vehicle.rotors.visible)
	_put(0.0, 1000.0, 1.0)
	_run(2.0, 1.0)
	_vehicle._dyn.axis_steer = 1.0
	_vehicle.drive(0.2)
	_vehicle._turn_wheels(0.1)
	var front: Array = car["wheels"].filter(func(w: Dictionary) -> bool: return w["front"])
	_expect("AE86: 走ると車輪が回り、前輪が右を向く", absf(front[0]["spin"].rotation.x) > 0.01 and front[0]["steer"].rotation.y < -0.01, front[0]["steer"].rotation.y)
	_expect("AE86: 車体の底がある", car["node"].has_node("Floor"))
	_vehicle.toggle_mode()
	_expect("AE86: 飛行中は、ローターが出る", _vehicle.rotors.visible)
	_vehicle.toggle_mode()
	_check_fall()
	ui.set_vehicle_kind("mystery")
	_expect("謎ビークル: 車体とローターが戻る", _vehicle._car.is_empty() and _vehicle.rotors.visible and _vehicle.body.get_node("Hull").visible)
	ui.set_vehicle_kind(saved)


## AE86 で、空中(高さ・前後左右の速さ・前進の操作)から走行にする: 落ち着くまでは謎ビークルの諸元、その後は AE86。横転しない。
func _check_fall() -> void:
	var rolled := []
	var stuck := []
	var first := true
	# [高さ, 前向きの速さ, 横の速さ, 前進の操作]
	var cases := [[5.0, 0.0, 0.0, 0.0], [20.0, 0.0, 10.0, 0.0], [34.0, 40.0, 0.0, 0.0], [60.0, 30.0, 10.0, 0.0],
		[300.0, 0.0, 0.0, 0.0], [300.0, 30.0, 0.0, 0.0], [300.0, 0.0, 20.0, 0.0], [300.0, 40.0, 20.0, 0.0], [300.0, 30.0, 10.0, 1.0]]
	for c: Array in cases:
		if _vehicle.mode != _vehicle.Mode.DRONE:
			_vehicle.toggle_mode()
		_put(0.0, 1000.0, 1.0)
		var up: Vector3 = _cp.up_at(_vehicle.global_position)
		_vehicle.global_position += up * float(c[0])
		_vehicle.velocity = Vector3(c[1], 0.0, 0.0) + _vehicle.global_transform.basis.x * float(c[2])
		_vehicle.toggle_mode()
		_run(1.0 / 60.0 + 1e-6, c[3])
		first = first and _vehicle._falling and _vehicle._dyn.spec["name"] == "謎ビークル"
		var worst := 0.0
		for i in 1500:
			_run(1.0 / 60.0 + 1e-6, c[3])
			worst = maxf(worst, _tilt())
		if _vehicle._falling or _vehicle._dyn.spec["name"] != "AE86":
			stuck.append(c)
		if worst > 45.0:
			rolled.append([c, int(worst)])
	_expect("AE86: 落下を始めたときは、謎ビークルの諸元", first)
	_expect("AE86: 着地が落ち着くと、AE86 の諸元", stuck.is_empty(), stuck)
	_expect("AE86: 空中で走行にして着地しても、横転しない", rolled.is_empty(), rolled)

	if _vehicle.mode != _vehicle.Mode.DRONE:                    # 斜面: 安定しなくても、操作があれば替わる
		_vehicle.toggle_mode()
	_put(125.0, 2000.0, 1.0)
	_vehicle.global_position += _cp.up_at(_vehicle.global_position) * 300.0
	_vehicle.toggle_mode()
	_run(30.0, 0.0)
	_run(5.0, 0.5)
	_expect("AE86: 斜面に落ちた後でも、操作があれば AE86 の諸元になる", not _vehicle._falling, [_vehicle._falling, _vehicle._dyn.contacts, _tilt()])


## 描く車体: 一番近いタイヤが、地面に TIRE_SINK だけ入る(平地と、山の斜面)。飛行では、ずらさない。
func _check_seat() -> void:
	var sink: float = _vehicle.TIRE_SINK
	var results := []
	var places := [[0.0, 1000.0]]
	if _cp.terrain != null and _has_mountain(_cp.terrain):
		for d: float in [500.0, 900.0, 1200.0]:            # 南の端から、半球の中へ
			places.append([0.0, -15000.0 - d])
	for at: Array in places:
		if _vehicle.mode != _vehicle.Mode.GROUND:
			_vehicle.toggle_mode()
		_put(at[0], at[1], 1.0)
		_run(3.0, 0.0)
		for i in 60:
			_vehicle._seat_body(1.0 / 60.0)
		var was: Vector3 = _vehicle.global_position                             # ずらした後の位置で測り直す
		_vehicle.global_position = _vehicle.body.global_position
		var gap: float = _vehicle._visual_gap()
		_vehicle.global_position = was
		results.append([snappedf(gap, 0.001), snappedf(-_vehicle.body.position.y, 0.01)])
	_expect("描く車体: タイヤが地面に %.2f m 入る(平地。[すき間, 下げた量])" % sink, absf(results[0][0] + sink) < 0.01, results)
	# 半球の斜面は、ずらすと当たる位置も動くので、面の折れ目の近くでは差が出る。浮かず、潜りすぎないこと
	_expect("描く車体: 半球の斜面で、タイヤが浮かず、4 cm より潜らない", results.all(func(r: Array) -> bool: return r[0] < -0.005 and r[0] > -0.04), results)
	_vehicle.toggle_mode()
	_vehicle._seat_body(1.0)
	_expect("描く車体: 飛行では、ずらさない", absf(_vehicle.body.position.y) < 1e-4, _vehicle.body.position.y)
	_vehicle.toggle_mode()


## 陸の端(x = +15000)に高さがある所は、半球(高度 0)との段差になる。陸からは落ちて走り続けられ、半球からは壁で止まる。
func _check_rim() -> void:
	var terrain = _cp.terrain
	if terrain == null:
		return
	var h: float = terrain.surface_at(_cp.surface_position(0.0, 14998.5, 0.0))
	if _vehicle.mode != _vehicle.Mode.GROUND:
		_vehicle.toggle_mode()
	_put(0.0, 14950.0, 1.0)
	_run(1.0, 0.0)
	_run(8.0, 1.0)
	_run(8.0, 0.0)
	var p: Vector3 = _vehicle.global_position
	var above: float = _cp.altitude_at(p) - terrain.surface_at(p)
	_expect("陸の端(高さ %.0f m)から半球へ下りて、面の上にいる" % h, p.x > 15000.0 and above > -0.5 and above < 2.0 and _cp.altitude_at(p) < h * 0.5, [p.x, _cp.altitude_at(p), above])
	_put(0.0, 15060.0, 1.0)
	_vehicle.global_transform.basis = _vehicle.global_transform.basis.rotated(_cp.up_at(_vehicle.global_position), PI)
	_run(1.0, 0.0)
	_run(8.0, 1.0)
	p = _vehicle.global_position
	above = _cp.altitude_at(p) - terrain.surface_at(p)
	_expect("半球の側からは、段差の壁で止まる(登らない・埋まらない)", p.x > 14998.0 and p.x < 15060.0 and above > -0.5 and _cp.altitude_at(p) < 3.0, [p.x, _cp.altitude_at(p), above])


## 地形のごく狭い急な段差(高さ 0.3 m・幅 0.1 m)を、AE86 が越える。地形を合成の段差に差し替えて確かめる。
class StepTerrain:
	func surface_at(p: Vector3) -> float:
		return 0.3 * clampf((p.x - 1002.3) / 0.1, 0.0, 1.0)


func _check_step() -> void:
	var ui := root.get_node("UiState")
	var kinds = load("res://scripts/vehicle_kinds.gd")
	if not kinds.available(kinds.index_of("ae86")):
		print("AE86 の外観モデルが無いので、段差の項目は飛ばす")
		return
	var terrain = _cp.terrain
	var buildings = _cp.buildings
	_cp.terrain = StepTerrain.new()
	_cp.buildings = null
	ui.set_vehicle_kind("ae86")
	_vehicle._height_cache.clear()
	if _vehicle.mode != _vehicle.Mode.GROUND:
		_vehicle.toggle_mode()
	_put(0.0, 1000.0, 1.0)
	_run(1.0, 0.0)
	_run(4.0, 1.0)
	_expect("地形の狭い段差(0.3 m)を越える", _vehicle.global_position.x > 1006.0, _vehicle.global_position.x)
	ui.set_vehicle_kind("mystery")
	_cp.terrain = terrain
	_cp.buildings = buildings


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


## 南の半球に、山が貼ってあるか。
func _has_mountain(terrain) -> bool:
	return terrain.domes.has(-1) and terrain.domes[-1].mountain != null


## 陸の地形の、最も高い点(角度・端からの距離 or 軸方向)を、粗く探して、細かく詰める。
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


## 頂上: 止めると傾きが揺れず、走り回っても、横転せず、傾きの向きが短い時間に何度も入れ替わらない。
func _check_summit(label: String, top: Vector3) -> void:
	if _vehicle.mode != _vehicle.Mode.GROUND:
		_vehicle.toggle_mode()
	_put(_cp.angle_deg_at(top), top.x, 1.0)
	_run(3.0, 0.0)
	var low := _tilt()
	var high := low
	for i in 60:
		_run(1.0 / 60.0 + 1e-6, 0.0)
		low = minf(low, _tilt())
		high = maxf(high, _tilt())
	if _vehicle.velocity.length() > 1.0:                       # 急な所は、滑り下りる
		print("    %sの一番高い所は急で、止まれない(滑り下りる)" % label)
	else:
		_expect("%sの頂上(%.0f m)で止まると、傾きが揺れない" % [label, _cp.altitude_at(top)], high - low < 1.0, [low, high])
	var flips := 0                                             # 0.1 秒ごとの前後の傾きが、3°以上の幅で向きを変えた回数
	var worst := 0.0
	var turn := 0
	var mark := 0.0
	for i in 120:
		_run(0.1, 0.4 if i % 60 < 30 else -0.4)
		var up: Vector3 = _cp.up_at(_vehicle.global_position)
		var pitch := rad_to_deg(asin(clampf((-_vehicle.global_transform.basis.z).dot(up), -1.0, 1.0)))
		worst = maxf(worst, _tilt())
		if turn >= 0 and pitch < mark - 3.0:
			flips += 1
			turn = -1
		elif turn <= 0 and pitch > mark + 3.0:
			flips += 1
			turn = 1
		mark = maxf(mark, pitch) if turn > 0 else (minf(mark, pitch) if turn < 0 else mark)
	print("    %s: 12 秒の前後の走行で、傾きの向きの入れ替わり %d 回、最大の傾き %.0f°" % [label, flips, worst])
	_expect("%sの頂上を走っても、横転せず、バタつかない" % label, worst < 65.0 and flips <= 12, [flips, snappedf(worst, 1.0)])


func _climb(terrain) -> void:
	var end_x := -15000.0                                  # 南の端。inward = 円筒の内側の向き
	var inward := 1.0
	for f in terrain.fields:                          # 地形の山(奥多摩など)の一番高い所
		var c: float = f.center_deg()
		var top := _highest(c - 29.0, c + 29.0, -11000.0, 11000.0)
		if _cp.altitude_at(top) > 100.0:
			_check_summit("地形の陸(%.0f°)" % c, top)

	# まっすぐ山へ向かって走る: 登れなくなっても、走行のまま、その場に留まる
	var stayed := []
	var modes_kept := true
	for k in 12:
		if _vehicle.mode != _vehicle.Mode.GROUND:
			_vehicle.toggle_mode()
		_put(k * 30.0 - 180.0, end_x + inward * 100.0, -inward)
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

	_put(0.0, end_x - inward * 1100.0, -inward)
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
