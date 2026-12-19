extends SceneTree
## JP: UH-1J の自動着陸(`heli_autoland.gd`)の確認(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/heli_autoland_check.gd [-- verbose]
##
## 合成した平らな陸に空港を置き、2 本の滑走路の交差点(着陸帯)の手前の、いろいろな距離・方位・高さ・速さ・向きから、自動着陸に任せる。
## 確認: 墜落しない・着陸帯の近く(15 m 以内)に、小さい沈下速度(1.5 m/s 未満)で接地して、止まる・
## 進入のパスの角度が進入角に近い(着陸帯の手前 40〜250 m で、仰角が 5〜14°)・前進の速さが小さい(10 m/s 未満)ときの降下速度が上限以下・
## 垂直降下が無い(速さがほぼ 0 のまま、高さ 8 m を超える所から降りない)。

const Flight = preload("res://scripts/f16_flight.gd")
const FCS = preload("res://scripts/f16_fcs.gd")
const Heli = preload("res://scripts/heli_autoland.gd")
const AirportScript = preload("res://scripts/airport.gd")
const FieldScript = preload("res://scripts/terrain_field.gd")
const SetScript = preload("res://scripts/terrain_set.gd")
const DT := 1.0 / 60.0

var _failed := 0
var _physics
var _spec := {}
var _ts
var _ap
var _verbose := false


func _initialize() -> void:
	_physics = root.get_node("ColonyPhysics")
	_verbose = "verbose" in OS.get_cmdline_user_args()
	_spec = load("res://scripts/aircraft_spec.gd").load_spec("uh1j")
	var n := 60 * 12
	var h := PackedFloat32Array()
	h.resize(n)
	var fl := PackedByteArray()
	fl.resize(n)
	var f = FieldScript.new()
	f.set_arrays(2, 60, 12, h, fl)
	_ap = AirportScript.new()
	_ap.sector = 2
	_ap.angle_deg = 120.0
	_ap.axial_m = 6000.0
	f.airport = _ap
	_ts = SetScript.new()
	_ts.add_field(f)
	# [ラベル, 距離 m, 着陸帯から見た自機の方位(度。0 = 軸方向の +x、90 = スピンワード)、高さ m、前進の速さ m/s、向きのずれ 度]
	var cases := [
		["軸方向の手前 1.5 km・高さ 100 m・30 m/s・正対", 1500.0, 180.0, 100.0, 30.0, 0.0],
		["軸方向の奥 1.5 km・高さ 100 m・30 m/s・正対", 1500.0, 0.0, 100.0, 30.0, 0.0],
		["スピンワード側 1 km・高さ 60 m・20 m/s・正対", 1000.0, 90.0, 60.0, 20.0, 0.0],
		["アンチスピンワード側 1 km・高さ 60 m・20 m/s・正対", 1000.0, 270.0, 60.0, 20.0, 0.0],
		["斜め 600 m・高さ 40 m・ホバー(0 m/s)・向きが 90° ずれ", 600.0, 135.0, 40.0, 0.0, 90.0],
		["近い 400 m・高さ 15 m・10 m/s・向きが 40° ずれ", 400.0, 225.0, 15.0, 10.0, 40.0],
		["遠い 4 km・高さ 150 m・40 m/s", 4000.0, 200.0, 150.0, 40.0, 0.0],
		["背を向けた 500 m・高さ 40 m・20 m/s・向きが 180° ずれ", 500.0, 180.0, 40.0, 20.0, 180.0],
		["パスより高い 1 km・高さ 170 m(9.7°)・30 m/s", 1000.0, 300.0, 170.0, 30.0, 0.0],
		["近くて高い 400 m・高さ 70 m(10°)・20 m/s", 400.0, 60.0, 70.0, 20.0, 0.0],
		["低い 2 km・高さ 12 m・20 m/s(30 m まで上がってから進む)", 2000.0, 90.0, 12.0, 20.0, 0.0],
	]
	for c in cases:
		_run_case(c[0], c[1], c[2], c[3], c[4], c[5])
	print("ヘリの自動着陸チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)


func _wrap_rel(angle: float, axial: float, pad: Dictionary) -> Vector2:
	return Vector2(axial - float(pad["axial"]), deg_to_rad(wrapf(angle - float(pad["angle"]), -180.0, 180.0)) * AirportScript.RADIUS)


func _run_case(label: String, dist: float, bearing: float, alt: float, speed: float, head_off: float) -> void:
	var pad: Dictionary = _ap.crossing()
	var rel0 := Vector2(cos(deg_to_rad(bearing)), sin(deg_to_rad(bearing))) * dist
	var angle: float = float(pad["angle"]) + rad_to_deg(rel0.y / AirportScript.RADIUS)
	var axial: float = float(pad["axial"]) + rel0.x
	var fl = Flight.new(_physics, _spec)
	fl.terrain = _ts
	fl.pos = _physics.surface_position(angle, axial, alt)
	var up: Vector3 = _physics.up_at(fl.pos)
	var spin: Vector3 = (_physics.spinward_at(fl.pos) as Vector3).normalized()
	var to_pad := (-rel0).normalized()
	var dirw := Vector3(1, 0, 0) * to_pad.x + spin * to_pad.y
	dirw = dirw.rotated(up, deg_to_rad(-head_off))
	var right: Vector3 = dirw.cross(up).normalized()
	fl.basis = Basis(right, up, -dirw)
	fl.vel = dirw * speed
	var thr_hover: float = fl.MASS * 9.81 / fl.ROTOR_THRUST_MAX
	fl.throttle = thr_hover
	fl.thrust = fl.thrust_target(fl.pos)
	var fcs = FCS.new()
	fcs.apply_spec(_spec)
	fcs.heli_assist = true
	fcs.reset()
	var al = Heli.new()
	al.reset(rel0, alt, thr_hover, thr_hover)
	var t := 0.0
	var touched := false
	var td_err := 0.0
	var td_sink := 0.0
	var done := false
	var worst_elev_lo := 90.0                    # 手前 40〜250 m の仰角の範囲
	var worst_elev_hi := 0.0
	var max_vs_slow := 0.0                       # 前進が 10 m/s 未満のときの降下速度の最大
	var vertical := false                        # 垂直降下(ほぼ止まって、高さ 8 m を超える所から降りる)
	var next_log := 0.0
	for k in 60 * 400:
		var rel := _wrap_rel(_physics.angle_deg_at(fl.pos), fl.pos.x, pad)
		var data: Dictionary = fl.flight_data()
		var vs: float = fl.vel.dot(_physics.up_at(fl.pos))
		var sp: Vector3 = (_physics.spinward_at(fl.pos) as Vector3).normalized()
		var vh := Vector2(fl.vel.x, fl.vel.dot(sp))
		var along := -rel.dot(Vector2(cos(deg_to_rad(al.course)), sin(deg_to_rad(al.course))))
		done = al.update(rel, vh, _heading(fl), float(data["pitch_deg"]), float(data["roll_deg"]), float(data["altitude"]), vs, fl.wow, float(data["felt_g"]), DT)
		fl.throttle = al.throttle
		fcs.update(fl, al.stick_pitch, al.stick_roll, al.pedal, DT)
		fl.step(DT)
		t += DT
		var agl: float = float(data["altitude"])
		if al.phase == Heli.PHASE_APPROACH and along > 40.0 and along < 250.0 and agl < _h_start(alt) - 3.0:
			var el := rad_to_deg(atan2(agl - Heli.HOVER_AGL, along))
			worst_elev_lo = minf(worst_elev_lo, el)
			worst_elev_hi = maxf(worst_elev_hi, el)
		if al.phase == Heli.PHASE_APPROACH and vh.length() < Heli.SETTLE_SPEED - 2.0 and agl < Heli.HOVER_AGL + 30.0 and along < 300.0:
			max_vs_slow = maxf(max_vs_slow, -vs)
		if al.phase == Heli.PHASE_APPROACH and vh.length() < 1.0 and agl > 8.0 and vs < -1.0 and along < 60.0:
			vertical = true
		if _verbose and t >= next_log:
			next_log += 2.0
			print("    t=%5.1f %s along=%6.0f lat=%5.0f agl=%5.1f v=%5.1f vs=%5.1f pitch=%5.1f roll=%5.1f hdg=%5.1f thr=%.2f stk=%5.2f/%5.2f ped=%5.2f" % [t, al.phase, along, rel.dot(Vector2(-sin(deg_to_rad(al.course)), cos(deg_to_rad(al.course)))), agl, vh.length(), vs, float(data["pitch_deg"]), float(data["roll_deg"]), _heading(fl), al.throttle, al.stick_pitch, al.stick_roll, al.pedal])
		if fl.wow and not touched:
			touched = true
			td_err = rel.length()
			td_sink = fl.touchdown_sink
		if fl.crashed or done:
			break
	var rel_end := _wrap_rel(_physics.angle_deg_at(fl.pos), fl.pos.x, pad)
	print("  %s: 接地 %s・着陸帯から %.1f m・沈下 %.2f m/s・停止 %s(%.0f s)・墜落 %s %s・手前 40〜250 m の仰角 %.1f〜%.1f°・低速の降下の最大 %.2f m/s・垂直降下 %s・フェーズ %s" % [label, touched, td_err, td_sink, done, t, fl.crashed, fl.crash_reason, worst_elev_lo, worst_elev_hi, max_vs_slow, vertical, al.phase])
	_expect("%s: 墜落しない" % label, not fl.crashed, true)
	_expect("%s: 接地して、止まる" % label, touched and done, true)
	_expect("%s: 着陸帯の 15 m 以内に接地" % label, td_err < 15.0, true)
	_expect("%s: 接地の沈下速度が小さい(1.5 m/s 未満)" % label, td_sink < 1.5, true)
	_expect("%s: 進入の仰角が 5〜14°(手前 40〜250 m)" % label, worst_elev_hi == 0.0 or (worst_elev_lo > 5.0 and worst_elev_hi < 14.0), true)
	_expect("%s: 低速の降下速度が上限(%.1f m/s)以下" % [label, Heli.SETTLE_VS_MAX], max_vs_slow <= Heli.SETTLE_VS_MAX + 0.5, true)
	_expect("%s: 垂直降下が無い" % label, not vertical, true)
	_expect("%s: 停止の位置が着陸帯から 15 m 以内" % label, rel_end.length() < 15.0, true)


## 開始の高さ(進入のパスに乗る前の判定。パスの高さの目安として、開始の高さより低い所だけ見る)
func _h_start(alt: float) -> float:
	return alt


func _heading(fl) -> float:
	var up: Vector3 = _physics.up_at(fl.pos)
	var right: Vector3 = Vector3(1, 0, 0).cross(up).normalized()
	var fwd: Vector3 = fl.to_world(Vector3.RIGHT, fl.basis)
	return fposmod(rad_to_deg(atan2(fwd.dot(right), fwd.dot(Vector3(1, 0, 0)))), 360.0)


func _expect(label: String, got, want) -> void:
	var ok: bool = got == want
	if not ok:
		_failed += 1
	print("%s %s%s" % ["OK " if ok else "NG ", label, "" if ok else "  (got %s, want %s)" % [str(got), str(want)]])
