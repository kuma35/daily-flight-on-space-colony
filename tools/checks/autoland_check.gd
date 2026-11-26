extends SceneTree
## JP: ILS 自動着陸のデモ(`f16_autoland.gd`)の確認(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/autoland_check.gd
##
## 合成した平らな陸に空港を置き、進入(36・18・27)の最終進入に F-16(脚を出し、フラップ最大)を置いて、自動着陸に任せる。
## 確認: 墜落しない・接地の沈下速度が小さい・接地点が接地帯(目標の手前 300 m〜奥 900 m)・滑走路の中に止まる・中心線からのずれが小さい。
## ずれた位置(横・高さ)からでも、コースへ戻って着陸する。

const Flight = preload("res://scripts/f16_flight.gd")
const FCS = preload("res://scripts/f16_fcs.gd")
const Autoland = preload("res://scripts/f16_autoland.gd")
const AirportScript = preload("res://scripts/airport.gd")
const FieldScript = preload("res://scripts/terrain_field.gd")
const SetScript = preload("res://scripts/terrain_set.gd")
const DT := 1.0 / 60.0

var _failed := 0
var _physics
var _shared_fcs


func _initialize() -> void:
	_physics = root.get_node("ColonyPhysics")
	_shared_fcs = FCS.new()
	var cases := [
		["36 コース上・グライドパス上(5 km)", "36", 5000.0, 0.0, 0.0],
		["36 右へ 150 m・高さ +40 m(5 km)", "36", 5000.0, 150.0, 40.0],
		["36 左へ 200 m・低さ −25 m(6 km)", "36", 6000.0, -200.0, -25.0],
		["18 コース上(5 km)", "18", 5000.0, 0.0, 0.0],
		["27(円周方向。アンチスピンワード)コース上(4 km)", "27", 4000.0, 0.0, 0.0],
	]
	for c in cases:
		_run_case(c[0], c[1], c[2], c[3], c[4])
	_check_cancel_state()
	print("自動着陸チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)


func _make_airport():
	var n := 60 * 12
	var h := PackedFloat32Array()
	h.resize(n)
	var fl := PackedByteArray()
	fl.resize(n)
	var f = FieldScript.new()
	f.set_arrays(2, 60, 12, h, fl)
	var a = AirportScript.new()
	a.sector = 2
	a.angle_deg = 120.0
	a.axial_m = 6000.0
	f.airport = a
	var s = SetScript.new()
	s.add_field(f)
	return [s, a]


func _run_case(label: String, name: String, along: float, lateral: float, alt_off: float) -> void:
	var made: Array = _make_airport()
	var ts = made[0]
	var ap = made[1]
	var approach: Dictionary = {}
	for a in ap.ils_approaches():
		if a["name"] == name:
			approach = a
	var d: Vector2 = approach["dir"]
	var dx: float = -along * d.x + lateral * (-d.y)
	var dy: float = -along * d.y + lateral * d.x
	var angle: float = float(approach["td_angle"]) + rad_to_deg(dy / 3000.0)
	var axial: float = float(approach["td_axial"]) + dx
	var alt: float = along * tan(deg_to_rad(3.0)) + alt_off
	var fl = Flight.new(_physics)
	fl.terrain = ts
	fl.gear_down = true
	fl.flap_pos = 20.0
	fl.pos = _physics.surface_position(angle, axial, alt)
	var up: Vector3 = _physics.up_at(fl.pos)
	var dirv := Vector3(d.x, 0.0, 0.0) if d.x != 0.0 else (_physics.spinward_at(fl.pos) as Vector3).normalized() * d.y
	var right: Vector3 = dirv.cross(up).normalized()
	var g := deg_to_rad(-3.0)
	fl.vel = (dirv * cos(g) + up * sin(g)) * 82.0
	fl.basis = Basis(right, deg_to_rad(5.0)) * Basis(right, up, -dirv)
	fl.thrust = 25000.0
	fl.throttle = 0.25
	_shared_fcs.reset()
	_shared_fcs.prepare(fl)
	var fcs = FCS.new()
	fcs.share_tables_from(_shared_fcs)
	fcs.reset()
	var al = Autoland.new()
	al.reset(0.25)
	var course: float = approach["heading"]
	var t := 0.0
	var td_along := 1.0e9
	var td_sink := 0.0
	var touched := false
	var done := false
	var max_lat := 0.0
	for k in 60 * 300:
		var pos_angle: float = _physics.angle_deg_at(fl.pos)
		var dev: Dictionary = AirportScript.ils_deviation(approach, pos_angle, fl.pos.x, _physics.altitude_at(fl.pos))
		var data: Dictionary = fl.flight_data()
		var heading := _heading(fl)
		var vs: float = fl.vel.dot(_physics.up_at(fl.pos))
		done = al.update(dev, course, heading, float(data["roll_deg"]), vs, fl.vel.length(), float(data["altitude"]), fl.wow, float(data["felt_g"]), DT)
		fl.throttle = al.throttle
		fl.brake = al.brake
		fl.airbrake = al.airbrake
		fcs.update(fl, al.stick_pitch, al.stick_roll, al.pedal, DT)
		fl.step(DT)
		t += DT
		if fl.wow and not touched:
			touched = true
			td_along = float(dev["along"])
			td_sink = fl.touchdown_sink
		if touched:
			max_lat = maxf(max_lat, absf(float(dev["lateral"])))
		if fl.crashed or done:
			break
	var dev_end: Dictionary = AirportScript.ils_deviation(approach, _physics.angle_deg_at(fl.pos), fl.pos.x, 0.0)
	print("  %s: 接地 %s・接地点の手前 %.0f m(目標 0)・沈下 %.2f m/s・停止 %s(%.0f s)・中心線から %.1f m(最大 %.1f m)・墜落 %s %s・フェーズ %s" % [label, touched, td_along, td_sink, done, t, float(dev_end["lateral"]), max_lat, fl.crashed, fl.crash_reason, al.phase])
	_expect("%s: 墜落しない" % label, not fl.crashed, true)
	_expect("%s: 接地して、止まる" % label, touched and done, true)
	_expect("%s: 接地点が、目標の手前 300 m〜奥 900 m(along = −900〜+300)" % label, td_along > -900.0 and td_along < 300.0, true)
	_expect("%s: 接地の沈下速度が小さい(3 m/s 未満)" % label, td_sink < 3.0, true)
	_expect("%s: 停止したとき、中心線から 15 m 以内(滑走路の幅 45 m の内側)" % label, absf(float(dev_end["lateral"])) < 15.0, true)
	_expect("%s: 滑走路の内に止まる(接地点の奥 2900 m 以内)" % label, float(dev_end["along"]) > -2900.0, true)


func _heading(fl) -> float:
	var up: Vector3 = _physics.up_at(fl.pos)
	var right: Vector3 = Vector3(1, 0, 0).cross(up).normalized()
	var fwd: Vector3 = fl.to_world(Vector3.RIGHT, fl.basis)
	return fposmod(rad_to_deg(atan2(fwd.dot(right), fwd.dot(Vector3(1, 0, 0)))), 360.0)


func _check_cancel_state() -> void:
	print("\n[状態]")
	var al = Autoland.new()
	al.reset(0.4)
	_expect("reset: APPROACH・スロットルは初期値・ブレーキなし", [al.phase, al.throttle, al.brake], ["APPROACH", 0.4, 0.0])


func _expect(label: String, got, want) -> void:
	var ok: bool = got == want
	if not ok:
		_failed += 1
	print("%s %s%s" % ["OK " if ok else "NG ", label, "" if ok else "  (got %s, want %s)" % [str(got), str(want)]])
