extends SceneTree
## JP: F-16 の地上の物理(車輪・ブレーキ・墜落の条件。`f16_gear.gd`・`f16_flight.gd`・`f16_fcs.gd` の地上モード。空港 段階 3)の確認(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/f16_ground_check.gd
##
## 合成した平らな陸(セクタ 2)に、空港(中心 角度 120°・軸方向 6000 m)を置いて、次を確かめる:
##  1. 静止: 脚を出して床に置くと、静的な沈みで止まる。10 s 動かない。脚が上がっていれば車輪の力は 0
##  2. 離陸: 軸方向(+x・−x)・円周方向のアンチスピンワード(27)・スピンワード(09)。27 は軸方向より短く、09 は長い。離地で、舵が跳ねない
##  3. 着陸: 軟着陸 → ブレーキで滑走路内に止まる。ブレーキが効く。駐機の保持(アイドルで動き出さない)
##  4. 墜落: ハードランディング・脚上げの着陸・尻もち(機首上げ)・翼端
##  5. 接地面(舗装・芝・地面)・前輪の操向・ホイールブレーキの強さ
## 試験用の操縦(スティックの動かし方)は、この検査の中で決める(離陸: 回転速度から、機首上げ角を保つ)。

const Flight = preload("res://scripts/f16_flight.gd")
const FCS = preload("res://scripts/f16_fcs.gd")
const Gear = preload("res://scripts/f16_gear.gd")
const AirportScript = preload("res://scripts/airport.gd")
const FieldScript = preload("res://scripts/terrain_field.gd")
const SetScript = preload("res://scripts/terrain_set.gd")

const DT := 1.0 / 60.0

var _failed := 0
## 機種の諸元(環境変数 AC=<id>。無ければ F-16 = 諸元なし)。F-16 以外では、判定の数値(離陸距離など)は F-16 用なので、結果を読んで判断する。
var _spec := {}
var _physics
var _shared_fcs
var _terrain
var _airport


func _initialize() -> void:
	_physics = root.get_node("ColonyPhysics")
	if OS.get_environment("AC") != "":
		_spec = load("res://scripts/aircraft_spec.gd").load_spec(OS.get_environment("AC"))
		print("機種 %s の諸元で実行(判定の数値は F-16 用)" % OS.get_environment("AC"))
	var made := _make_set()
	_terrain = made[0]
	_airport = made[1]
	_shared_fcs = FCS.new()
	_shared_fcs.apply_spec(_spec)
	_check_surface()
	_check_static()
	_check_takeoffs()
	_check_landing()
	_check_crashes()
	_check_steer_brake()
	_check_handover_and_loopholes()
	print("地上の物理チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)


func _make_set() -> Array:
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


## 空港の局所座標 (s, t) の上に、機体を置く。dirv = 機首の向き(世界。接地面に平行)、alt = 重心の床からの高さ。
func _make_flight(s: float, t: float, alt: float, dirv: Vector3, gear := true) -> Flight:
	var fl = Flight.new(_physics, _spec)
	fl.terrain = _terrain
	fl.gear_down = gear
	var w: Vector2 = _airport.to_world(s, t)
	fl.pos = _physics.surface_position(w.x, w.y, alt)
	var up: Vector3 = _physics.up_at(fl.pos)
	var d := (dirv - up * dirv.dot(up)).normalized()
	fl.basis = Basis(d.cross(up).normalized(), up, -d)
	if gear:
		fl.basis = Basis(d.cross(up).normalized(), deg_to_rad(fl.ground_pitch_deg)) * fl.basis        # 尾輪式は、3 点姿勢(機首上げ。脚を出した場面だけ)
	fl.thrust = 0.0
	_shared_fcs.reset()
	_shared_fcs.prepare(fl)
	return fl


## 静止の接地の高さ(重心。舗装の上)。
func _rest_alt() -> float:
	return 0.27 + Flight.new(_physics, _spec).ground_rest_height()


func _new_fcs(fl) -> FCS:
	var fcs = FCS.new()
	fcs.apply_spec(_spec)
	fcs.share_tables_from(_shared_fcs)
	fcs.reset()
	return fcs


func _check_surface() -> void:
	print("[接地面]")
	var paved: Vector2 = _airport.to_world(0.0, 0.0)
	var grass: Vector2 = _airport.to_world(1000.0, 100.0)               # 軸方向の帯の中・舗装の外
	var outside: Vector2 = _airport.to_world(1000.0, 1000.0)            # 十字の帯の間の角(敷地の外)
	var sp: Dictionary = _terrain.surface_info(paved.x, paved.y)
	var sg: Dictionary = _terrain.surface_info(grass.x, grass.y)
	var so: Dictionary = _terrain.surface_info(outside.x, outside.y)
	_expect("滑走路の上は舗装(重ね 0.27 m)", [sp["kind"], absf(float(sp["lift"]) - 0.27) < 1e-6], ["paved", true])
	_expect("舗装の外の敷地は芝(重ね 0.15 m)", [sg["kind"], absf(float(sg["lift"]) - 0.15) < 1e-6], ["grass", true])
	_expect("敷地の外は地面(重ね 0)", [so["kind"], so["lift"]], ["ground", 0.0])
	var taxi: Vector2 = _airport.to_world(0.0, 180.0)
	_expect("誘導路も舗装(重ね 0.25 m)", [_terrain.surface_info(taxi.x, taxi.y)["kind"], absf(float(_terrain.surface_info(taxi.x, taxi.y)["lift"]) - 0.25) < 1e-6], ["paved", true])


func _check_static() -> void:
	print("\n[静止]")
	var fl := _make_flight(0.0, 0.0, _rest_alt(), Vector3(1, 0, 0))
	var fcs := _new_fcs(fl)
	for k in 600:
		fcs.update(fl, 0.0, 0.0, 0.0, DT)
		fl.step(DT)
	var alt: float = _physics.altitude_at(fl.pos)
	print("  10 s 後の重心の高さ %.3f m(静止の目安 %.3f m)・速さ %.3f m/s" % [alt, _rest_alt(), fl.vel.length()])
	_expect("脚を出して置くと、10 s 後も墜落せず、接地(wow)している", [fl.crashed, fl.wow], [false, true])
	_expect("静的な沈みで止まる(重心の高さが ±0.1 m)", absf(alt - _rest_alt()) < 0.1, true)
	_expect("動かない(速さ < 0.1 m/s。アイドルでも、駐機の保持)", fl.vel.length() < 0.1, true)
	var up_fl := _make_flight(0.0, 0.0, 1.0, Vector3(1, 0, 0), false)
	var g: Dictionary = Gear.forces(up_fl, up_fl.pos, up_fl.vel, up_fl.basis, up_fl.omega)
	_expect("脚が上がっていれば、車輪の力は 0", [g["contact"], (g["force"] as Vector3).length()], [0, 0.0])


# --- 離陸 ---------------------------------------------------------------------

## 離陸を試す。戻り値: {"dist": 離地までの距離(m)、"speed": 離地の速さ、"crashed": ..., "reason": ..., "max_trim_step": 離地のあと 2 s の水平尾翼の指令の最大の変化(度 / ステップ)}。
## 操縦: 全開。回転速度 v_rot から、機首上げ角を 11° に保つ(離地したら、スティックは中立)。
func _takeoff(kind: String, sign: float, v_rot: float) -> Dictionary:
	var fl: Flight
	var start_s := -1400.0
	if kind == "axial":
		fl = _make_flight(start_s * sign, 0.0, _rest_alt(), Vector3(sign, 0, 0))
	else:
		var w: Vector2 = _airport.to_world(AirportScript.CROSS_S, -1150.0 * sign)
		fl = _make_flight(AirportScript.CROSS_S, -1150.0 * sign, _rest_alt(), Vector3(1, 0, 0))
		var up: Vector3 = _physics.up_at(fl.pos)
		var dirv: Vector3 = (_physics.spinward_at(fl.pos) as Vector3).normalized() * sign
		fl.basis = Basis(dirv.cross(up).normalized(), up, -dirv)
		fl.basis = Basis(dirv.cross(up).normalized(), deg_to_rad(fl.ground_pitch_deg)) * fl.basis
	var fcs := _new_fcs(fl)
	for k in 180:                                   # 先に 3 s 静止(沈みを落ち着かせる)
		fcs.update(fl, 0.0, 0.0, 0.0, DT)
		fl.step(DT)
	fl.throttle = 1.0
	var p0: Vector3 = fl.pos
	var lifted := false
	var out := {"dist": -1.0, "speed": 0.0, "crashed": false, "reason": "", "max_trim_step": 0.0}
	var t_lift := -1.0
	var prev_trim: float = fl.pitch_trim_dh
	var t := 0.0
	for k in 60 * 40:
		var spd: float = fl.vel.length()
		var pitch_now: float = fl.flight_data()["pitch_deg"]
		var pull := 0.0
		var v_r: float = float(_spec.get("test_v_rot", v_rot)) if not _spec.is_empty() else v_rot
		var pitch_t: float = float(_spec.get("test_pitch_deg", 11.0))
		if spd > v_r and not lifted:
			pull = clampf(0.15 * (pitch_t - pitch_now), -0.3, 1.0)
		elif not lifted and _shared_fcs.direct:                                # 直結の機体: 回転の前は、ピッチ 0° を保つ
			pull = 0.0 if fl.ground_pitch_deg > 0.0 else clampf(0.1 * (0.0 - pitch_now), -0.3, 0.3)          # 尾輪式は、手放し(3 点姿勢のまま加速して、自分で浮く)
		var roll_cmd := 0.0
		if _shared_fcs.direct:                                                # 直結の機体(人が操縦する): 翼を水平に、離地後は上昇のピッチを保つ
			roll_cmd = clampf(-0.04 * float(fl.flight_data()["roll_deg"]) - 0.3 * fl.omega.x, -1.0, 1.0)
			if lifted:
				pull = clampf(0.1 * (pitch_t - pitch_now), -0.3, 0.5)
		fcs.update(fl, pull, roll_cmd, 0.0, DT)
		fl.step(DT)
		t += DT
		if lifted and t - t_lift < 2.0:
			out["max_trim_step"] = maxf(out["max_trim_step"], absf(fl.pitch_trim_dh - prev_trim))
		prev_trim = fl.pitch_trim_dh
		if not fl.wow and not lifted and spd > 30.0:
			lifted = true
			t_lift = t
			out["speed"] = spd
			if kind == "axial":
				out["dist"] = absf(fl.pos.x - p0.x)
			else:
				out["dist"] = _physics.RADIUS * deg_to_rad(absf(_physics.angle_deg_at(fl.pos) - _physics.angle_deg_at(p0)))
		if fl.crashed:
			out["crashed"] = true
			out["reason"] = fl.crash_reason
			if not _spec.is_empty():
				print("    (墜落: %s %s・t=%.1f s・速さ %.1f m/s・ピッチ %.1f°・バンク %.1f°)" % [fl.crash_reason, fl.crash_detail, t, fl.vel.length(), fl.flight_data()["pitch_deg"], fl.flight_data()["roll_deg"]])
			break
	if not lifted:
		print("    (離地せず: 40 s 後 %.1f m/s・走った距離 %.0f m・迎角 %.1f°)" % [fl.vel.length(), fl.pos.distance_to(p0), fl.flight_data()["alpha"]])
	return out


func _check_takeoffs() -> void:
	print("\n[離陸(全開。回転速度から機首上げ角 11° を保つ)]")
	var ax := _takeoff("axial", 1.0, 70.0)
	var ax2 := _takeoff("axial", -1.0, 70.0)
	var anti := _takeoff("circ", -1.0, 50.0)
	var spin := _takeoff("circ", 1.0, 130.0)
	for e in [["軸方向 +x(36)", ax], ["軸方向 −x(18)", ax2], ["円周 アンチスピンワード(27)", anti], ["円周 スピンワード(09)", spin]]:
		var r: Dictionary = e[1]
		print("  %s: 離地 %.0f m・%.1f m/s・墜落 %s %s・離地後 2 s の水平尾翼の最大の変化 %.2f°/ステップ" % [e[0], r["dist"], r["speed"], r["crashed"], r["reason"], r["max_trim_step"]])
		_expect("%s: 離地して、墜落しない(40 s)" % e[0], r["dist"] > 0.0 and not r["crashed"], true)
		_expect("%s: 離地の水平尾翼の指令が跳ねない(1 ステップ 1.1° 以下 = 速度制限 60°/s)" % e[0], r["max_trim_step"] <= 1.1, true)
	_expect("軸方向: 離地の距離が 300〜900 m、速さが 80〜120 m/s", ax["dist"] > 300.0 and ax["dist"] < 900.0 and ax["speed"] > 80.0 and ax["speed"] < 120.0, true)
	_expect("軸方向は、+x と −x で同じ距離(対称)", absf(ax["dist"] - ax2["dist"]) < 5.0, true)
	_expect("アンチスピンワード(27)は、軸方向より短い(60% 以下。体感の重力が小さい)", anti["dist"] < 0.6 * ax["dist"], true)
	_expect("スピンワード(09)は、軸方向より長い(2 倍以上)・滑走路(2500 m)に収まる", spin["dist"] > 2.0 * ax["dist"] and spin["dist"] < 2300.0, true)


# --- 着陸・ブレーキ ------------------------------------------------------------

## 軟着陸の試験: 高さ alt0・降下角 gamma(度)・速さ speed・機首上げ pitch(度)で、滑走路の手前から。FCS の中立で降りる。
## brake_after: 接地して(wow)から、この秒数のあとに、ホイールブレーキ。負なら、ブレーキなし。戻り値: {"td_sink", "stop_dist", "crashed", "reason", "t_stop"}
func _land(alt0: float, gamma: float, speed: float, pitch: float, brake_after: float, use_fcs := true) -> Dictionary:
	var fl := _make_flight(-1000.0, 0.0, alt0, Vector3(1, 0, 0))
	fl.flap_pos = 20.0
	var up: Vector3 = _physics.up_at(fl.pos)
	var dirv := Vector3(1, 0, 0)
	var g := deg_to_rad(gamma)
	fl.vel = (dirv * cos(g) + up * sin(g)) * speed
	var right: Vector3 = dirv.cross(up).normalized()
	fl.basis = Basis(right, deg_to_rad(pitch)) * Basis(right, up, -dirv)
	fl.thrust = 5000.0
	fl.throttle = 0.0
	fl.pitch_trim_dh = -2.0
	var fcs := _new_fcs(fl)
	var out := {"td_sink": 0.0, "stop_dist": -1.0, "crashed": false, "reason": "", "t_stop": -1.0}
	var td_t := -1.0
	var td_x := 0.0
	var t := 0.0
	for k in 60 * 120:
		var sink_before: float = -fl.vel.dot(_physics.up_at(fl.pos))
		fl.brake = 1.0 if (brake_after >= 0.0 and td_t >= 0.0 and t > td_t + brake_after) else 0.0
		if use_fcs:
			fcs.update(fl, 0.0, 0.0, 0.0, DT)
		fl.step(DT)
		t += DT
		if fl.wow and td_t < 0.0:
			td_t = t
			td_x = fl.pos.x
			out["td_sink"] = sink_before
		if fl.crashed:
			out["crashed"] = true
			out["reason"] = fl.crash_reason
			out["detail"] = "%s t=%.1f pitch=%.1f v=%.1f" % [fl.crash_detail, t, fl.flight_data()["pitch_deg"], fl.vel.length()]
			if fl.crash_reason == "hard_landing":
				out["td_sink"] = fl.touchdown_sink
			break
		if td_t >= 0.0 and fl.vel.length() < 0.5:
			out["stop_dist"] = fl.pos.x - td_x
			out["t_stop"] = t
			break
	return out


func _check_landing() -> void:
	print("\n[着陸・ブレーキ]")
	if not _spec.is_empty() and Flight.new(_physics, _spec).ground_pitch_deg > 0.0:          # 尾輪式(零戦): 遅い進入(約 45 m/s)・3 点に近い姿勢で降りる
		var tail := _land(3.0, -1.5, float(_spec.get("test_land_speed", 45.0)), Flight.new(_physics, _spec).ground_pitch_deg - 1.3, -1.0)
		print("  尾輪式の軟着陸(沈下 %.1f m/s)・ブレーキなし: 停止まで %.0f m(%.0f s)・墜落 %s %s" % [tail["td_sink"], tail["stop_dist"], tail["t_stop"], tail["crashed"], tail["reason"] + " " + str(tail.get("detail", ""))])
		_expect("尾輪式: 軟着陸して、墜落せず、止まる", not tail["crashed"] and tail["stop_dist"] > 0.0, true)
		return
	var braked := _land(6.0, -2.0, 75.0, 7.0, 1.0)
	print("  軟着陸(沈下 %.1f m/s)・ブレーキ: 停止まで %.0f m(%.0f s)・墜落 %s" % [braked["td_sink"], braked["stop_dist"], braked["t_stop"], braked["reason"]])
	_expect("軟着陸: 墜落しない・止まる", not braked["crashed"] and braked["stop_dist"] > 0.0, true)
	_expect("ブレーキで、接地から 400〜2000 m で止まる(滑走路 3000 m に収まる)", braked["stop_dist"] > 400.0 and braked["stop_dist"] < 2000.0, true)
	var coast := _land(6.0, -2.0, 75.0, 7.0, -1.0)
	print("  ブレーキなし(転がり抵抗と空力の抗力だけ): 停止 %s m・墜落 %s" % [coast["stop_dist"], coast["reason"]])
	_expect("ブレーキなしでも、墜落しない(舗装の上を転がる)", not coast["crashed"], true)
	_expect("ブレーキなしは、ブレーキありより、止まるのが遅い(停止していないか、距離が長い)", coast["stop_dist"] < 0.0 or coast["stop_dist"] > 1.3 * braked["stop_dist"], true)


# --- 墜落 ---------------------------------------------------------------------

func _check_crashes() -> void:
	print("\n[墜落の条件]")
	var hard := _land(14.0, -6.0, 75.0, 7.0, 1.0, false)               # FCS なし(引き起こさない): 沈下 約 7.8 m/s
	print("  ハードランディング(沈下 %.1f m/s): 墜落 %s %s" % [hard["td_sink"], hard["crashed"], hard["reason"]])
	_expect("沈下 4.5 m/s を超えて接地すると、hard_landing", [hard["crashed"], hard["reason"]], [true, "hard_landing"])
	var soft := _land(3.5, -2.0, 75.0, 7.0, 1.0, false)                 # 沈下 約 3 m/s(超えない)
	print("  やや強い着陸(沈下 %.1f m/s): 墜落 %s %s" % [soft["td_sink"], soft["crashed"], soft["reason"]])
	_expect("沈下 4.5 m/s 以下の着陸は、hard_landing にならない", not soft["crashed"] or soft["reason"] != "hard_landing", true)
	var gear_up := _land(6.0, -2.0, 75.0, 7.0, 1.0, false)
	var up_fl := _make_flight(-1000.0, 0.0, 6.0, Vector3(1, 0, 0), false)
	up_fl.vel = Vector3(75.0, 0.0, 0.0)
	for k in 240:
		up_fl.step(DT)
		if up_fl.crashed:
			break
	print("  脚上げの着陸(6 m から水平に 4 s): 墜落 %s %s" % [up_fl.crashed, up_fl.crash_reason])
	_expect("脚を上げたまま接地すると、ground で墜落(腹が触れる)", [up_fl.crashed, up_fl.crash_reason], [true, "ground"])
	_expect("(参考)脚を出していれば、同じ進入は墜落しない", not gear_up["crashed"] or gear_up["reason"] != "ground", true)
	# 尻もち: 脚を出して静止。機首上げ角 pitch で置く(機体を主脚の車輪まわりに回す)
	for pitch in [10.0, 17.0]:
		var fl := _make_flight(0.0, 0.0, _rest_alt() + 0.3, Vector3(1, 0, 0))
		var up: Vector3 = _physics.up_at(fl.pos)
		var right: Vector3 = fl.basis.x
		fl.basis = Basis(right, deg_to_rad(pitch)) * fl.basis
		fl.pos += up * (1.9 * sin(deg_to_rad(pitch)) + 0.0)          # 主脚の接地点を中心に回したぶん、持ち上げる(おおよそ)
		for k in 120:
			fl.step(DT)
			if fl.crashed:
				break
		print("  機首上げ %.0f° で静止: 墜落 %s %s" % [pitch, fl.crashed, fl.crash_reason])
		if pitch < 12.0:
			_expect("機首上げ %.0f° では、尻もちしない(約 14° まで)" % pitch, fl.crashed, false)
		else:
			_expect("機首上げ %.0f° で、尻もち(ground)" % pitch, [fl.crashed, fl.crash_reason], [true, "ground"])
	# 翼端: バンク
	for bank in [12.0, 35.0]:
		var fl := _make_flight(0.0, 0.0, _rest_alt() + 0.2, Vector3(1, 0, 0))
		var fwd: Vector3 = fl.to_world(Vector3.RIGHT, fl.basis)
		fl.basis = Basis(fwd, deg_to_rad(bank)) * fl.basis
		for k in 120:
			fl.step(DT)
			if fl.crashed:
				break
		print("  バンク %.0f° で静止: 墜落 %s %s" % [bank, fl.crashed, fl.crash_reason])
		if bank < 20.0:
			_expect("バンク %.0f° では、翼端が触れない" % bank, fl.crashed, false)
		else:
			_expect("バンク %.0f° で、翼端が地面に触れて墜落(ground)" % bank, [fl.crashed, fl.crash_reason], [true, "ground"])
	# 墜落の詳しい理由(crash_detail。HUD の CRASH TAIL など)
	for case in [[17.0, false, "tail"], [35.0, false, "wing"]]:
		var fl := _make_flight(0.0, 0.0, _rest_alt() + 0.3, Vector3(1, 0, 0))
		if case[2] == "tail":
			var up2: Vector3 = _physics.up_at(fl.pos)
			fl.basis = Basis(fl.basis.x, deg_to_rad(case[0])) * fl.basis
			fl.pos += up2 * (1.9 * sin(deg_to_rad(case[0])))
		else:
			fl.basis = Basis(fl.to_world(Vector3.RIGHT, fl.basis), deg_to_rad(case[0])) * fl.basis
		for k in 120:
			fl.step(DT)
			if fl.crashed:
				break
		_expect("墜落の詳しい理由(%s)" % case[2], fl.crash_detail.begins_with(case[2]), true)
	# 緩和(練習用): 尻もちの限界が約 18.7° に上がる。機首上げ 17° で尻もちしない・22° でする
	for pitch in [17.0, 22.0]:
		var fl := _make_flight(0.0, 0.0, _rest_alt() + 0.3, Vector3(1, 0, 0))
		fl.relaxed_tail = true
		var up3: Vector3 = _physics.up_at(fl.pos)
		fl.basis = Basis(fl.basis.x, deg_to_rad(pitch)) * fl.basis
		fl.pos += up3 * (1.9 * sin(deg_to_rad(pitch)))
		for k in 120:
			fl.step(DT)
			if fl.crashed:
				break
		print("  尻もちを緩める: 機首上げ %.0f° で静止: 墜落 %s %s" % [pitch, fl.crashed, fl.crash_detail])
		if pitch < 18.0:
			_expect("緩めると、機首上げ %.0f° では、尻もちしない" % pitch, fl.crashed, false)
		else:
			_expect("緩めても、機首上げ %.0f° では、尻もち(tail)" % pitch, [fl.crashed, fl.crash_detail], [true, "tail"])
	# 緩和(練習用): 沈下 5.2 m/s で、低い所で脚を出す。通常は、ハードランディング。上限 6 m/s なら、ハードランディングではない
	for relaxed in [false, true]:
		var fl := _make_flight(-1000.0, 0.0, 1.9, Vector3(1, 0, 0), false)
		fl.vel = _physics.up_at(fl.pos) * -5.2 + Vector3(75.0, 0.0, 0.0)
		fl.gear_down = true
		if relaxed:
			fl.hard_landing_sink = Gear.HARD_LANDING_SINK_RELAXED
		for k in 60:
			fl.step(DT)
			if fl.crashed:
				break
		print("  沈下 5.2 m/s(上限 %.1f): 墜落 %s %s" % [fl.hard_landing_sink, fl.crashed, fl.crash_reason])
		_expect("沈下 5.2 m/s で、ハードランディングになるのは、上限が 4.5 のときだけ(緩和 %s)" % relaxed, fl.crashed and fl.crash_reason == "hard_landing", not relaxed)


# --- 前輪操向・ブレーキ ------------------------------------------------------------

func _check_steer_brake() -> void:
	print("\n[前輪の操向・ブレーキの強さ]")
	_expect("前輪の舵角: 低速(3 m/s)で最大 20°、60 m/s では 0°", [Gear.steer_deg(1.0, 3.0), Gear.steer_deg(1.0, 60.0)], [20.0, 0.0])
	_expect("前輪の舵角: 左ペダルは逆向き(−20°)", Gear.steer_deg(-1.0, 3.0), -20.0)
	_expect("前輪の舵角: 横加速度の制限(0.15 g)で、速いほど小さい(8 m/s で約 5.4°・12 m/s で約 2.4°)", absf(Gear.steer_deg(1.0, 8.0) - 5.4) < 0.5 and absf(Gear.steer_deg(1.0, 12.0) - 2.4) < 0.5, true)
	# 8 m/s で転がりながら、右ペダル 3 s → 向きが右へ変わる
	var fl := _make_flight(-1000.0, 0.0, _rest_alt(), Vector3(1, 0, 0))
	fl.vel = Vector3(8.0, 0.0, 0.0)
	var fcs := _new_fcs(fl)
	var h0: float = _heading_deg(fl)
	var max_roll := 0.0
	for k in 180:
		fcs.update(fl, 0.0, 0.0, 1.0, DT)
		fl.step(DT)
		max_roll = maxf(max_roll, absf(fl.flight_data()["roll_deg"]))
	var dh: float = fposmod(_heading_deg(fl) - h0 + 180.0, 360.0) - 180.0
	print("  8 m/s で右ペダル 3 s: 向きが %.1f° 変わった・最大のバンク %.2f°" % [dh, max_roll])
	_expect("ペダルで前輪を操向しても、機体は傾かない(バンク 2° 未満・墜落しない)", max_roll < 2.0 and not fl.crashed, true)
	for v in [12.0, 20.0, 30.0]:                                  # 速いときも、全舵のペダルで、バンクが小さく、翼端が滑走路に触れない(user の報告: 翼端の接触で墜落)
		var f5 := _make_flight(-1000.0, 0.0, _rest_alt(), Vector3(1, 0, 0))
		f5.vel = Vector3(v, 0.0, 0.0)
		f5.throttle = 0.5
		var fcs5 := _new_fcs(f5)
		var mr := 0.0
		for k in 300:
			fcs5.update(f5, 0.0, 0.0, 1.0, DT)
			f5.step(DT)
			mr = maxf(mr, absf(f5.flight_data()["roll_deg"]))
			if f5.crashed:
				break
		print("  %.0f m/s で右ペダル(全舵)5 s: 最大のバンク %.2f°・墜落 %s %s" % [v, mr, f5.crashed, f5.crash_reason])
		_expect("%.0f m/s の全舵のペダルで、墜落しない・バンク 3.5° 未満" % v, not f5.crashed and mr < 3.5, true)
	_expect("低速で右ペダルを踏むと、機首が右へ向く(5° 以上)", dh > 5.0, true)
	var fl2 := _make_flight(-1000.0, 0.0, _rest_alt(), Vector3(1, 0, 0))
	fl2.vel = Vector3(8.0, 0.0, 0.0)
	var fcs2 := _new_fcs(fl2)
	var h2: float = _heading_deg(fl2)
	for k in 180:
		fcs2.update(fl2, 0.0, 0.0, 0.0, DT)
		fl2.step(DT)
	_expect("ペダルなしなら、向きはほぼ変わらない(2° 以内)", absf(fposmod(_heading_deg(fl2) - h2 + 180.0, 360.0) - 180.0) < 2.0, true)
	# ブレーキ: 20 m/s からの減速。ブレーキあり > なし
	var speeds := []
	for brake in [0.0, 1.0]:
		var f3 := _make_flight(-1000.0, 0.0, _rest_alt(), Vector3(1, 0, 0))
		f3.vel = Vector3(30.0, 0.0, 0.0)
		var fcs3 := _new_fcs(f3)
		f3.throttle = 0.5                                       # 駐機の保持(スロットルがアイドル未満のとき)に頼らない
		f3.brake = brake
		for k in 120:
			fcs3.update(f3, 0.0, 0.0, 0.0, DT)
			f3.step(DT)
		speeds.append(f3.vel.length())
	print("  30 m/s から 2 s 後の速さ(ブレーキなし / あり): %s" % [speeds])
	_expect("ブレーキありのほうが、2 s で 5 m/s 以上遅くなる", speeds[0] - speeds[1] > 5.0, true)
	# 駐機の保持: スロットルがアイドルで、ほぼ停止していれば、動き出さない(アイドル推力)
	var f4 := _make_flight(-1000.0, 0.0, _rest_alt(), Vector3(1, 0, 0))
	f4.thrust = 5000.0
	var fcs4 := _new_fcs(f4)
	for k in 1200:
		fcs4.update(f4, 0.0, 0.0, 0.0, DT)
		f4.step(DT)
	_expect("アイドルで 20 s 置いても、動き出さない(1 m/s 未満。駐機の保持)", f4.vel.length() < 1.0, true)


# --- 地上モード・空中の切り替えの連続性と、ハードランディングの抜け道 ------------------------------

func _check_handover_and_loopholes() -> void:
	print("\n[離地・接地の切り替えの連続性・ハードランディングの抜け道]")
	# 離陸: 全引き(スティック 1.0)のまま離地して、そのあと 2 s も引き続ける。舵面の水平尾翼の指令 dh(`surfaces()["dh"]`)が、1 ステップで 1.1°(速度制限 60°/s)より動かない
	var fl := _make_flight(-1400.0, 0.0, _rest_alt(), Vector3(1, 0, 0))
	var fcs := _new_fcs(fl)
	for k in 180:
		fcs.update(fl, 0.0, 0.0, 0.0, DT)
		fl.step(DT)
	fl.throttle = 1.0
	var prev_dh: float = fl.surfaces()["dh"]
	var max_jump := 0.0
	var lifted_t := -1.0
	var t := 0.0
	for k in 60 * 25:
		var spd: float = fl.vel.length()
		var pull := 0.0
		if spd > 70.0:
			pull = 0.6 if (lifted_t < 0.0 or t - lifted_t < 2.0) else 0.0
		fcs.update(fl, pull, 0.0, 0.0, DT)
		fl.step(DT)
		t += DT
		if not fl.wow and lifted_t < 0.0 and spd > 30.0:
			lifted_t = t
		var dh: float = fl.surfaces()["dh"]
		max_jump = maxf(max_jump, absf(dh - prev_dh))
		prev_dh = dh
		if fl.crashed:
			break
	print("  全引きのまま離地: 水平尾翼の舵角の 1 ステップの最大の変化 %.2f°(離地 t=%.1f s)" % [max_jump, lifted_t])
	_expect("離陸(引いたまま離地): 舵角が跳ばない(1 ステップ 1.1° 以下)・墜落しない", max_jump <= 1.1 and not fl.crashed and lifted_t > 0.0, true)
	# 着陸: フレアの舵(トリム)のまま接地 → 地上モード。接地の前後 1 s の舵角の変化
	var fl2 := _make_flight(-1000.0, 0.0, 5.0, Vector3(1, 0, 0))
	fl2.flap_pos = 20.0
	var up: Vector3 = _physics.up_at(fl2.pos)
	var right: Vector3 = Vector3(1, 0, 0).cross(up).normalized()
	fl2.vel = (Vector3(1, 0, 0) * cos(deg_to_rad(-2.0)) + up * sin(deg_to_rad(-2.0))) * 75.0
	fl2.basis = Basis(right, deg_to_rad(7.0)) * Basis(right, up, -Vector3(1, 0, 0))
	fl2.thrust = 5000.0
	fl2.pitch_trim_dh = -2.0
	var fcs2 := _new_fcs(fl2)
	var prev2: float = fl2.surfaces()["dh"]
	var max2 := 0.0
	for k in 60 * 8:
		fcs2.update(fl2, 0.0, 0.0, 0.0, DT)
		fl2.step(DT)
		var d2: float = fl2.surfaces()["dh"]
		max2 = maxf(max2, absf(d2 - prev2))
		prev2 = d2
		if fl2.crashed:
			break
	print("  着陸(接地を含む 8 s): 水平尾翼の舵角の 1 ステップの最大の変化 %.2f°" % max2)
	_expect("着陸(空中 → 接地): 舵角が跳ばない(1 ステップ 1.1° 以下)", max2 <= 1.1 and not fl2.crashed, true)
	# 抜け道 1: 低い所で脚を出す(出した時点で、もう接地している)。沈下 6 m/s なら、ハードランディング
	var fl3 := _make_flight(-1000.0, 0.0, 1.9, Vector3(1, 0, 0), false)
	fl3.vel = _physics.up_at(fl3.pos) * -6.0 + Vector3(75.0, 0.0, 0.0)
	fl3.gear_down = true
	for k in 12:
		fl3.step(DT)
		if fl3.crashed:
			break
	print("  低い所(重心 1.9 m)で脚を出す(沈下 6 m/s): 墜落 %s %s" % [fl3.crashed, fl3.crash_reason])
	_expect("低い所で、沈下 6 m/s のまま脚を出すと、ハードランディング(抜け道なし)", [fl3.crashed, fl3.crash_reason], [true, "hard_landing"])
	# 抜け道 2: 前輪だけが接地しているところへ、主脚が速く落ちる(ポーポイズ)。前輪が先に接地していても、主脚の接地で判定する
	var fl4 := _make_flight(-1000.0, 0.0, _rest_alt() + 0.1, Vector3(1, 0, 0))
	var f4_up: Vector3 = _physics.up_at(fl4.pos)
	var f4_right: Vector3 = fl4.basis.x
	fl4.basis = Basis(f4_right, deg_to_rad(-9.0)) * fl4.basis             # 機首下げ 9°: 前輪が先に接地し、主脚は浮く
	fl4.pos += f4_up * (-1.0)                                               # 前輪が潜る高さまで下げる
	fl4.vel = Vector3(60.0, 0.0, 0.0) + f4_up * -6.0
	for k in 60:
		fl4.step(DT)
		if fl4.crashed:
			break
	print("  前輪が先に接地し、主脚が沈下 6 m/s で落ちる: 墜落 %s %s" % [fl4.crashed, fl4.crash_reason])
	_expect("前輪が接地したままでも、主脚が沈下 4.5 m/s を超えて接地すれば、ハードランディング", fl4.crashed and fl4.crash_reason in ["hard_landing", "ground"], true)
	# 毎回の接地の沈下速度が記録される(touchdown_sink)
	var soft := _land(3.5, -2.0, 75.0, 7.0, 1.0, false)
	_expect("(参考)軟着陸は墜落しない", soft["crashed"], false)


func _heading_deg(fl) -> float:
	var up: Vector3 = _physics.up_at(fl.pos)
	var right: Vector3 = Vector3(1, 0, 0).cross(up).normalized()
	var fwd: Vector3 = fl.to_world(Vector3.RIGHT, fl.basis)
	return fposmod(rad_to_deg(atan2(fwd.dot(right), fwd.dot(Vector3(1, 0, 0)))), 360.0)


func _expect(label: String, got, want) -> void:
	var ok: bool = got == want
	if not ok:
		_failed += 1
	print("%s %s%s" % ["OK " if ok else "NG ", label, "" if ok else "  (got %s, want %s)" % [str(got), str(want)]])
