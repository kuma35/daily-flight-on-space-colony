extends SceneTree
## JP: 離陸の機首上げの挙動を測る診断(headless で動く。合否ではなく、表を出す)。
##
##   godot4 --headless --path . --script res://tools/checks/takeoff_probe_check.gd          (引数なし = 合否つきの検査)
##   godot4 --headless --path . --script res://tools/checks/takeoff_probe_check.gd -- 36 | 27 | 09 | abort | r   (診断の表)
##
## (引数なし = 合否つきの検査。引数あり = 診断の表)全開で滑走し、速さ v_pull に達したら、スティックを 0 → s まで 1 s で引く(s = 0 は手放し)。**機首が RELEASE_PITCH 度に達したら、スティックを放す**(離陸のあとの上昇の姿勢を保つ、人の操縦に近い)。
## 見るもの: 離地までの時間・離地の速さ・ピッチレートの最大(離地前後)・機首の角度の最大・迎角の最大・尻もち(墜落)・離地後 3 s の迎角。
## 浮く速さは、手放しと少し引くで、2〜5 m/s しか違わない(機首を上げられる限界 = 舵の効きで決まるため)。
## 目安(`SPECS/airport.md`): ピッチレートは 8°/s 以下が自然。迎角が 25° へ張り付くのは、引きすぎ。

const Flight = preload("res://scripts/f16_flight.gd")
const FCS = preload("res://scripts/f16_fcs.gd")
const AirportScript = preload("res://scripts/airport.gd")
const FieldScript = preload("res://scripts/terrain_field.gd")
const SetScript = preload("res://scripts/terrain_set.gd")
const DT := 1.0 / 60.0

var _physics
var _terrain
var _airport
var _shared_fcs
const RELEASE_PITCH := 12.0
## 離陸の中止の試験: スティックを押し始める速さ(m/s。離陸速度の手前)。
const PUSH_FROM := 85.0
## 「飛んでいる」とみなす電波高度(m。重心。静止の重心は約 1.9 m)。
const FLYING_AGL := 4.0


func _initialize() -> void:
	_physics = root.get_node("ColonyPhysics")
	var n := 60 * 12
	var h := PackedFloat32Array()
	h.resize(n)
	var fl := PackedByteArray()
	fl.resize(n)
	var f = FieldScript.new()
	f.set_arrays(2, 60, 12, h, fl)
	_airport = AirportScript.new()
	_airport.sector = 2
	_airport.angle_deg = 120.0
	_airport.axial_m = 6000.0
	f.airport = _airport
	_terrain = SetScript.new()
	_terrain.add_field(f)
	_shared_fcs = FCS.new()
	var only := ""
	for a in OS.get_cmdline_user_args():
		only = a
	if only == "":
		_asserts()
		return
	var groups := [
		["36", "axial", 1.0, [60.0, 75.0, 90.0]],
		["27", "circ", -1.0, [40.0, 50.0, 60.0]],
		["09", "circ", 1.0, [100.0, 127.0, 150.0]],
	]
	if only == "r":
		_print_r()
		quit(0)
		return
	if only == "trace":
		_run_abort(95.0, 0.0, 0.6, true)
		quit(0)
		return
	if only == "abort":
		_abort_table()
		quit(0)
		return
	print("離陸の機首上げ(全開。v_pull に達したら、1 s でスティック s まで引く)")
	print("  進入 v_pull  s | 離地まで(s)・離地の速さ | ピッチレート最大 °/s(離地前 / 離地後 3 s)| 機首最大 ° | 迎角最大 ° | 離地後 3 s の迎角 ° | 墜落")
	for g in groups:
		if only != "" and only != g[0]:
			continue
		for v in g[3]:
			for s in [0.0, 0.3, 1.0]:
				_run(g[0], g[1], g[2], v, s)
	quit(0)


func _make(kind: String, sign: float):
	var fl = Flight.new(_physics)
	fl.terrain = _terrain
	fl.gear_down = true
	var alt := 0.27 + 1.9 - 0.16
	if kind == "axial":
		var w: Vector2 = _airport.to_world(-1400.0 * sign, 0.0)
		fl.pos = _physics.surface_position(w.x, w.y, alt)
		var up: Vector3 = _physics.up_at(fl.pos)
		var d := Vector3(sign, 0, 0)
		fl.basis = Basis(d.cross(up).normalized(), up, -d)
	else:
		var w2: Vector2 = _airport.to_world(AirportScript.CROSS_S, -1150.0 * sign)
		fl.pos = _physics.surface_position(w2.x, w2.y, alt)
		var up2: Vector3 = _physics.up_at(fl.pos)
		var d2: Vector3 = (_physics.spinward_at(fl.pos) as Vector3).normalized() * sign
		fl.basis = Basis(d2.cross(up2).normalized(), up2, -d2)
	fl.thrust = 0.0
	_shared_fcs.reset()
	_shared_fcs.prepare(fl)
	return fl


func _run(name: String, kind: String, sign: float, v_pull: float, s_target: float, quiet := false, gear_up_after := -1.0) -> Dictionary:
	var fl = _make(kind, sign)
	var fcs = FCS.new()
	fcs.share_tables_from(_shared_fcs)
	fcs.reset()
	for k in 180:
		fcs.update(fl, 0.0, 0.0, 0.0, DT)
		fl.step(DT)
	fl.throttle = 1.0
	var t := 0.0
	var t_pull := -1.0
	var t_lift := -1.0
	var v_lift := 0.0
	var q_max_ground := 0.0
	var q_max_air := 0.0
	var pitch_max := -90.0
	var alpha_max := -90.0
	var alpha_3s := -90.0
	var prev_pitch: float = fl.flight_data()["pitch_deg"]
	var crashed := ""
	var released := false
	for k in 60 * 70:
		var spd: float = fl.vel.length()
		if t_pull < 0.0 and spd >= v_pull:
			t_pull = t
		var stick := 0.0
		if t_pull >= 0.0 and not released:
			stick = s_target * clampf((t - t_pull) / 1.0, 0.0, 1.0)
		fcs.update(fl, stick, 0.0, 0.0, DT)
		fl.step(DT)
		t += DT
		var data: Dictionary = fl.flight_data()
		var pitch: float = data["pitch_deg"]
		if pitch >= RELEASE_PITCH:
			released = true
		var q: float = (pitch - prev_pitch) / DT
		prev_pitch = pitch
		if t_pull >= 0.0:
			if t_lift < 0.0:
				q_max_ground = maxf(q_max_ground, q)
			else:
				if t - t_lift <= 3.0:
					q_max_air = maxf(q_max_air, q)
			pitch_max = maxf(pitch_max, pitch)
			alpha_max = maxf(alpha_max, float(data["alpha"]))
		if t_lift < 0.0 and t_pull >= 0.0 and float(data["altitude"]) > FLYING_AGL:
			t_lift = t
			v_lift = spd
		if gear_up_after >= 0.0 and t_lift >= 0.0 and t - t_lift >= gear_up_after and fl.gear_down:
			fl.gear_down = false                                 # 離地の直後に、脚を上げる
		if t_lift >= 0.0 and absf((t - t_lift) - 3.0) < DT * 0.5:
			alpha_3s = float(data["alpha"])
		if fl.crashed:
			crashed = "%s/%s" % [fl.crash_reason, fl.crash_detail]
			break
		if t_lift >= 0.0 and t - t_lift > 6.0:
			break
		if t_pull >= 0.0 and t - t_pull > 25.0:
			break
	if not quiet:
		print("  %s %5.0f %4.1f | %s | %5.1f / %5.1f | %5.1f | %5.1f | %s | %s" % [name, v_pull, s_target,
			("%5.1f s・%5.1f m/s" % [t_lift - t_pull, v_lift]) if t_lift >= 0.0 else "浮かない(25 s)",
			q_max_ground, q_max_air, pitch_max, alpha_max, ("%5.1f" % alpha_3s) if alpha_3s > -90.0 else "  -  ", crashed if crashed != "" else "-"])
	return {"lifted": t_lift >= 0.0, "v_lift": v_lift, "q_ground": q_max_ground, "q_air": q_max_air, "pitch_max": pitch_max, "alpha_max": alpha_max, "alpha_3s": alpha_3s, "crashed": crashed}


## 離陸の中止(user の仕様 2026-11-27): 全開で滑走し、v_abort に達したら、スロットルを絞り、スティックを押し(s)、ブレーキ(b)。浮かず、水平のまま止まるか。
func _abort_table() -> void:
	print("離陸の中止(36。全開で滑走。PUSH_FROM からスティックを押す → v_abort で、スロットル 0・ブレーキ。押し 0 は、押さない)")
	print("  v_abort 押し ブレーキ | 浮いたか | 機首の角度 最小 / 最大 ° | 迎角 最大 ° | 最高速 m/s | 停止までの距離 m | 墜落")
	for v in [80.0, 100.0, 120.0, 140.0]:
		for push in [0.0, -0.2, -0.4]:
			for brk in [0.0, 0.6]:
				_run_abort(v, push, brk)


func _run_abort(v_abort: float, push: float, brk: float, trace := false, quiet := false) -> Dictionary:
	var fl = _make("axial", 1.0)
	var fcs = FCS.new()
	fcs.share_tables_from(_shared_fcs)
	fcs.reset()
	for k in 180:
		fcs.update(fl, 0.0, 0.0, 0.0, DT)
		fl.step(DT)
	fl.throttle = 1.0
	var p0: Vector3 = fl.pos
	var t := 0.0
	var aborted := false
	var lifted := false
	var pitch_min := 90.0
	var pitch_max := -90.0
	var alpha_max := -90.0
	var v_top := 0.0
	var crashed := ""
	var d_stop := -1.0
	for k in 60 * 80:
		var spd: float = fl.vel.length()
		v_top = maxf(v_top, spd)
		if not aborted and spd >= v_abort:
			aborted = true
			fl.throttle = 0.0
		fl.brake = brk if aborted else 0.0
		fcs.update(fl, push if (aborted or spd >= PUSH_FROM) else 0.0, 0.0, 0.0, DT)
		fl.step(DT)
		t += DT
		var data: Dictionary = fl.flight_data()
		if aborted:
			pitch_min = minf(pitch_min, float(data["pitch_deg"]))
			pitch_max = maxf(pitch_max, float(data["pitch_deg"]))
			alpha_max = maxf(alpha_max, float(data["alpha"]))
			if float(data["altitude"]) > FLYING_AGL:
				lifted = true
		if trace and aborted and k % 12 == 0:
			print("    t=%5.2f v=%5.1f wow=%s pitch=%5.1f alpha=%5.1f nz=%.2f dh=%5.1f agl=%.2f sink=%5.2f" % [t, fl.vel.length(), fl.wow, float(data["pitch_deg"]), float(data["alpha"]), float(data.get("nz", 0.0)), fl.pitch_trim_dh, float(data["altitude"]), -fl.vel.dot(_physics.up_at(fl.pos))])
		if fl.crashed:
			crashed = "%s/%s" % [fl.crash_reason, fl.crash_detail]
			break
		if aborted and fl.vel.length() < 1.0:
			d_stop = absf(fl.pos.x - p0.x)
			break
		if aborted and lifted and t > 60.0:
			break
	if not quiet:
		print("  %5.0f %5.1f %4.1f | %s | %5.1f / %5.1f | %5.1f | %5.1f | %s | %s" % [v_abort, push, brk, "浮いた" if lifted else "浮かない", pitch_min, pitch_max, alpha_max, v_top, ("%.0f" % d_stop) if d_stop >= 0.0 else "-", crashed if crashed != "" else "-"])
	return {"lifted": lifted, "pitch_min": pitch_min, "pitch_max": pitch_max, "alpha_max": alpha_max, "crashed": crashed}


## 診断: 手放しの滑走で、速さ vs r(翼が体重を支えられる度合い)・手放しの基準荷重の割合・空中の制御則の重み・機首の角度・電波高度。
func _print_r() -> void:
	var fl = _make("axial", 1.0)
	var fcs = FCS.new()
	fcs.share_tables_from(_shared_fcs)
	fcs.reset()
	for k in 180:
		fcs.update(fl, 0.0, 0.0, 0.0, DT)
		fl.step(DT)
	fl.throttle = 1.0
	print("  v  | r | s_ref | w_air | pitch | agl | wow")
	var next_v := 60.0
	for k in 60 * 40:
		fcs.update(fl, 0.0, 0.0, 0.0, DT)
		fl.step(DT)
		var v: float = fl.vel.length()
		if v >= next_v:
			next_v += 4.0
			var l: Dictionary = fcs.last
			var data: Dictionary = fl.flight_data()
			print("  %5.1f | %.2f | %.2f | %.2f | %5.1f | %5.1f | %s" % [v, float(l.get("r_lift", -1.0)), float(l.get("s_ref", -1.0)), float(l.get("w_air", -1.0)), float(data["pitch_deg"]), float(data["altitude"]), fl.wow])
		if v > 130.0 or fl.crashed:
			break


var _failed := 0


func _expect(label: String, ok: bool, detail := "") -> void:
	if not ok:
		_failed += 1
	print("%s %s%s" % ["OK " if ok else "NG ", label, "" if ok else "  (%s)" % detail])


## 合否つきの検査(引数なし)。離陸の機首上げが、自然か(user の仕様 2026-11-27。`SPECS/airport.md`)。
func _asserts() -> void:
	print("[離陸の機首上げ(36)]")
	var hands := _run("36", "axial", 1.0, 75.0, 0.0, true)
	_expect("手放し: 自然に浮く(100〜140 m/s)・機首上げのレート 6°/s 以下・迎角 6° 以下・墜落しない", hands["lifted"] and hands["v_lift"] > 100.0 and hands["v_lift"] < 140.0 and hands["q_ground"] <= 6.0 and hands["alpha_max"] <= 6.0 and hands["crashed"] == "", str(hands))
	var pull := _run("36", "axial", 1.0, 90.0, 0.3, true)
	_expect("少し引く(0.3): 浮く・機首上げのレート 12°/s 以下(離地前後)・迎角の最大 12° 以下・尻もちしない", pull["lifted"] and pull["q_ground"] <= 12.0 and pull["q_air"] <= 12.0 and pull["alpha_max"] <= 12.0 and pull["crashed"] == "", str(pull))
	var hard := _run("36", "axial", 1.0, 90.0, 1.0, true)
	_expect("全引き(1.0): 機首上げのレート 14°/s 以下(以前は 23〜47°/s)・尻もちしない", hard["lifted"] and hard["q_ground"] <= 14.0 and hard["q_air"] <= 14.0 and hard["crashed"] == "", str(hard))
	_expect("少し引くほうが、手放しより、早く浮く(2 m/s 以上)", pull["v_lift"] < hands["v_lift"] - 2.0, "引き %.1f / 手放し %.1f m/s" % [pull["v_lift"], hands["v_lift"]])
	var gup := _run("36", "axial", 1.0, 90.0, 0.3, true, 0.3)
	_expect("離地の 0.3 s 後に脚を上げても、機首上げのレートが跳ばない(14°/s 以下)・墜落しない", gup["lifted"] and gup["q_air"] <= 14.0 and gup["crashed"] == "", str(gup))
	var rel := _run("36", "axial", 1.0, 90.0, 1.0, true)
	_expect("引いたまま(機首 12° で放す)、離地後、沈まない(離地後 3 s の迎角が 0° 以上)", rel["lifted"] and rel["alpha_3s"] > 0.0 and rel["crashed"] == "", str(rel))
	print("\n[離陸の機首上げ(27。アンチスピンワード)]")
	var h27 := _run("27", "circ", -1.0, 50.0, 0.0, true)
	var p27 := _run("27", "circ", -1.0, 50.0, 0.3, true)
	_expect("27 手放し: 自然に浮く・レート 6°/s 以下", h27["lifted"] and h27["q_ground"] <= 6.0 and h27["crashed"] == "", str(h27))
	_expect("27 少し引く: 浮く・レート 12°/s 以下", p27["lifted"] and p27["q_ground"] <= 12.0 and p27["q_air"] <= 12.0 and p27["crashed"] == "", str(p27))
	print("\n[離陸の機首上げ(09。スピンワード。体感の重力 約 3.5 G。難しい滑走路)]")
	var p09 := _run("09", "circ", 1.0, 120.0, 0.3, true)
	_expect("09 少し引く: 浮く・離地後、沈まず(墜落しない)・レート 14°/s 以下", p09["lifted"] and p09["q_ground"] <= 14.0 and p09["q_air"] <= 14.0 and p09["crashed"] == "", str(p09))
	print("\n[離陸の中止(36)。離陸速度の手前からスティックを押す。スロットルを絞り・ブレーキ]")
	for v in [100.0, 120.0, 140.0]:
		var a := _run_abort(v, -0.2, 0.6, false, true)
		_expect("%.0f m/s で中止: 浮かない・機首の角度 −4°〜+2°・墜落しない" % v, not a["lifted"] and a["pitch_min"] > -4.0 and a["pitch_max"] < 2.0 and a["crashed"] == "", str(a))
	var idle := _run_abort(92.0, 0.0, 0.6, false, true)
	_expect("押さなくても、スロットルを絞れば(アイドル)、浮かない(安全弁)・墜落しない", not idle["lifted"] and idle["crashed"] == "", str(idle))
	print("\n離陸の機首上げチェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)
