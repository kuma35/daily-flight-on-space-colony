extends SceneTree
## Car dynamics (car_dynamics.gd): weight, spinward/antispinward load, braking, cornering, slope hold, off-road, wall.
##
## JP: 自動車の運動モデルの検査(画面なし)。床の上・合成の坂・舗装の外・壁で、値を確かめる。急な坂は、登れる所まで登り、登れなければその場に留まることを見る。
##     godot4 --headless --path . --script res://tools/checks/car_dynamics_check.gd

const Dyn = preload("res://scripts/car_dynamics.gd")
const Spec = preload("res://scripts/car_spec.gd")
const DT := 1.0 / 60.0

var _fail := 0
var _physics: Node
var _mode := "flat"
var _grade := 0.12


func _expect(label: String, ok: bool, got = null) -> void:
	print("%s %s%s" % ["OK " if ok else "NG ", label, "" if got == null else "  (%s)" % str(got)])
	if not ok:
		_fail += 1


## 検査用の地面。flat = 全部が舗装、slope = 軸方向に _grade の上り坂、narrow = |s| < 4 m だけ舗装、wall = x > 20 に 3 m の壁。
func _ground(p: Vector3) -> Dictionary:
	var s := atan2(-p.y, -p.z) * 3000.0
	match _mode:
		"slope":
			return {"h": _grade * p.x + 100.0, "kind": "ground"}
		"narrow":
			return {"h": 0.0, "kind": "paved" if absf(s) < 4.0 else "ground"}
		"wall":
			return {"h": 3.0 if p.x > 20.0 else 0.0, "kind": "paved"}
	return {"h": 0.0, "kind": "paved"}


func _car(heading: Vector3, x := 0.0, h := 0.0, spec: Dictionary = Spec.CARS["sedan"]):
	var car = Dyn.new(_physics, _ground, spec)
	car.place(Vector3(x, 0.0, -(3000.0 - h)), heading)
	return car


func _run(car, seconds: float, drive := 0.0, steer := 0.0) -> void:
	car.axis_drive = drive
	car.axis_steer = steer
	for i in int(seconds / DT):
		car.step(DT)


## 速さ target(m/s)を保って走る。
func _cruise(car, seconds: float, target: float) -> void:
	for i in int(seconds / DT):
		car.axis_drive = clampf((target - car.speed()) * 0.5, 0.0, 1.0)
		car.step(DT)


func _initialize() -> void:
	_physics = root.get_node("ColonyPhysics")
	var weight: float = 1400.0 * 9.81
	var car = _car(Vector3(1, 0, 0))
	_run(car, 4.0)
	_expect("静止: 4 輪が接地", car.contacts == 4, car.contacts)
	_expect("静止: 荷重の合計 = 重さ(2 % 以内)", absf(car.load_total / weight - 1.0) < 0.02, car.load_total / weight)
	_expect("静止: 重心の高さ 0.55 m", absf(_physics.altitude_at(car.pos) - 0.55) < 0.03, _physics.altitude_at(car.pos))
	_expect("静止: 動かない", car.vel.length() < 0.02, car.vel.length())
	var start: Vector3 = car.pos
	_run(car, 30.0)
	_expect("静止: 30 秒で 10 cm 以上ずれない", car.pos.distance_to(start) < 0.1, car.pos.distance_to(start))

	var v100 := 100.0 / 3.6
	for case in [["スピンワード", 1.0, 1.35], ["アンチスピンワード", -1.0, 0.70]]:
		var c = _car(_physics.spinward_at(Vector3(0, 0, -3000.0)) * case[1])
		_cruise(c, 25.0, v100)
		_expect("%s 100 km/h に達する" % case[0], absf(c.speed() - v100) < 1.5, c.speed() * 3.6)
		var g: float = c.load_total / weight
		_expect("%s の荷重 %.2f G" % [case[0], case[2]], absf(g - case[2]) < 0.05, g)

	car = _car(Vector3(1, 0, 0))
	_cruise(car, 20.0, v100)
	var x0: float = car.pos.x
	var t := 0.0
	car.axis_drive = -1.0
	while car.speed() > 0.3 and t < 10.0:
		car.step(DT)
		t += DT
	_expect("制動: 100 km/h から 30〜60 m で止まる", car.pos.x - x0 > 30.0 and car.pos.x - x0 < 60.0, car.pos.x - x0)

	car = _car(Vector3(1, 0, 0))
	_run(car, 6.0, -1.0)
	_expect("止まった状態で後ろを押すと、後退する", car.speed() < -2.0, car.speed())

	car = _car(Vector3(1, 0, 0))
	_cruise(car, 10.0, 15.0)
	var f0: Vector3 = car.forward()
	for i in 120:
		car.axis_steer = 1.0
		car.axis_drive = clampf((15.0 - car.speed()) * 0.5, 0.0, 1.0)
		car.step(DT)
	var turned: float = f0.signed_angle_to(car.forward(), _physics.up_at(car.pos))
	_expect("右に切ると、右へ曲がる", turned < -0.3, rad_to_deg(turned))
	var a_lat: float = absf((car.basis * car.w).dot(_physics.up_at(car.pos))) * car.speed()
	_expect("15 m/s の旋回の横加速度は 3〜8 m/s²", a_lat > 3.0 and a_lat < 8.0, a_lat)
	_expect("横転しない", not car.overturned())

	_mode = "slope"
	car = _car(Vector3(1, 0, 0), 0.0, 100.0)
	_run(car, 3.0)
	start = car.pos
	_run(car, 20.0)
	_expect("12 % の坂で、止まっていられる", car.pos.distance_to(start) < 1.0, car.pos.distance_to(start))
	_run(car, 6.0, 1.0)
	_expect("12 % の坂を登れる", car.speed() > 5.0, car.speed())

	for case in [["謎ビークル", Spec.mystery(), 15.0, true], ["謎ビークル", Spec.mystery(), 45.0, false], ["謎ビークル", Spec.mystery(), 65.0, false],
			["乗用車", Spec.CARS["sedan"], 30.0, false]]:
		var label := "%s: %.0f° の坂" % [case[0], case[2]]
		_grade = tan(deg_to_rad(case[2]))
		car = _car(Vector3(1, 0, 0), 0.0, 100.0, case[1])
		_run(car, 3.0)
		start = car.pos
		_run(car, 5.0)
		_expect("%s で、止まっていられる" % label, car.pos.distance_to(start) < 1.0, car.pos.distance_to(start))
		_run(car, 8.0, 1.0)
		if case[3]:
			var tilt := rad_to_deg(acos(clampf(car.basis.y.dot(_physics.up_at(car.pos)), -1.0, 1.0)))
			_expect("%s を登れる" % label, car.pos.x - start.x > 30.0 * cos(deg_to_rad(case[2])) and not car.overturned(), car.pos.x - start.x)
			_expect("%s で、車体が傾く(±5°)" % label, absf(tilt - case[2]) < 5.0, tilt)
		else:
			_expect("%s は登れず、その場に留まる" % label, car.parked and car.pos.distance_to(start) < 2.0 and not car.overturned(), [car.parked, car.pos.x - start.x])
			var held: Vector3 = car.pos
			_run(car, 10.0, 1.0)
			_expect("%s で押し続けても、ずり下がらない" % label, car.pos.distance_to(held) < 0.5, car.pos.distance_to(held))
			_run(car, 3.0, -1.0)
			_expect("%s から、後退で下りられる" % label, car.pos.x < held.x - 1.0, car.pos.x - held.x)

	# 後退で下りている途中で前進を押しても、固まらない。半分の操作でも発進できる。駐車ブレーキを離せば、坂道発進できる
	_grade = tan(deg_to_rad(15.0))
	car = _car(Vector3(1, 0, 0), 0.0, 100.0, Spec.mystery())
	_run(car, 2.0)
	_run(car, 3.0, -1.0)
	var low: float = car.pos.x
	_run(car, 12.0, 1.0)
	_expect("後退で下りている途中で前進を押すと、また登る", car.pos.x > low + 10.0 and not car.parked, [car.pos.x - low, car.parked])
	car = _car(Vector3(1, 0, 0), 0.0, 100.0, Spec.mystery())
	_run(car, 2.0)
	start = car.pos
	_run(car, 6.0, 0.8)
	_expect("15° の坂で、半分の操作でも発進できる", car.pos.x > start.x + 3.0, car.pos.x - start.x)
	car = _car(Vector3(1, 0, 0), 0.0, 100.0, Spec.mystery())
	_run(car, 2.0)
	start = car.pos
	car.handbrake = true
	_run(car, 3.0, 1.0)
	car.handbrake = false
	_run(car, 4.0, 1.0)
	_expect("駐車ブレーキを離すと、坂道発進できる", car.pos.x > start.x + 3.0, car.pos.x - start.x)
	_grade = tan(deg_to_rad(45.0))
	car = _car(Vector3(1, 0, 0), 0.0, 100.0, Spec.mystery())
	_run(car, 2.0)
	start = car.pos
	car.handbrake = true
	_run(car, 4.0)
	_run(car, 2.0, 1.0)
	_expect("45° で駐車ブレーキを押しても(前進と同時でも)、滑り落ちない", car.pos.distance_to(start) < 1.0, car.pos.distance_to(start))
	car.handbrake = false
	_grade = tan(deg_to_rad(65.0))
	car = _car(Vector3(-1, 0, 0), 0.0, 100.0, Spec.mystery())
	_run(car, 3.0)
	start = car.pos
	_run(car, 6.0, -1.0)
	_expect("65° の坂は後退でも登れず、その場に留まる", car.parked and car.pos.distance_to(start) < 2.0, [car.parked, car.pos.distance_to(start)])

	_mode = "wall"
	car = _car(Vector3(1, 0, 0))
	var hit := false
	car.axis_drive = 1.0
	for i in 600:
		car.step(DT)
		hit = hit or car.blocked
	_expect("壁で止まる(越えない)", hit and car.pos.x < 20.0, car.pos.x)

	var stuck: Vector3 = car.pos
	_run(car, 4.0, -1.0)
	_expect("壁に当てた後、後退で離れられる", car.pos.x < stuck.x - 3.0, stuck.x - car.pos.x)

	_mode = "flat"
	for height in [10.0, 40.0, 500.0]:
		car = _car(Vector3(1, 0, 0), 0.0, 0.0, Spec.mystery())
		car.pos += _physics.up_at(car.pos) * height
		var lowest := INF
		for i in int(25.0 / DT):
			car.step(DT)
			lowest = minf(lowest, _physics.altitude_at(car.pos))
		_expect("%.0f m 落ちても、地面に潜らない" % height, lowest > -0.3 and car.contacts > 0, [lowest, car.contacts, car.overturned()])

	var m = _car(Vector3(1, 0, 0), 0.0, 0.0, Spec.mystery())
	m.speed_limit = 30.0
	_run(m, 1.0, 1.0)
	_expect("謎ビークル: 実車並みの加速(1 秒で 2〜7 m/s)", m.speed() > 2.0 and m.speed() < 7.0, m.speed())
	_run(m, 25.0, 1.0)
	_expect("謎ビークル: 上限 30 m/s", absf(m.speed() - 30.0) < 2.0, m.speed())
	_run(m, 6.0, 0.0)
	_expect("謎ビークル: 操作を離すと、止まる", m.vel.length() < 0.5, m.vel.length())

	var v = _car(Vector3(1, 0, 0), 0.0, 0.0, Spec.vehicle_like(Spec.mystery()))
	v.speed_limit = 30.0
	_run(v, 1.0, 1.0)
	_expect("加速のチェックを外すと、以前の謎ビークル並み(1 秒で 10 m/s 以上)", v.speed() > 10.0, v.speed())

	print("自動車の運動の検査: %s" % ("すべて OK" if _fail == 0 else "NG %d 件" % _fail))
	quit(1 if _fail > 0 else 0)
