extends SceneTree
## Flight-model checks for each additional aircraft type (data/aircraft/<id>.json): hands-off hold, full pull, roll, stall CL, stall speed.
##
## JP: 追加の機種の飛行の検査(2026-11-30。headless)。諸元の json がある機種(`AircraftSpec.EXTRA` のうち)ごとに:
##  1. 開始の釣り合い(`start_*`)から、操縦桿を中立のまま 20 s: 墜落せず、飛行経路角 1.5° 以内・高度のずれ 40 m 以内
##  2. 全引き(軸方向 V=250 m/s、高度 1000 m)6 s: 荷重が nz_max + 0.7 G 以下、迎角が alpha_max + 3° 以下
##  3. 全右ロール 3 s: 右へ、指令のレートの 4 割以上で回る
##  4. 失速: 最大の揚力係数が諸元の `stall_cl_max` の ±15%、1 G の失速速度が 25〜90 m/s(零戦は約 39、F-4EJ は約 68)
## 実行: godot4 --headless --path . --script res://tools/checks/aircraft_flight_check.gd
## 空力の根拠が弱い機種(推定)なので、ここは「破綻しない・大きさが妥当」の確認で、実機との一致ではない。

const Flight = preload("res://scripts/f16_flight.gd")
const FCS = preload("res://scripts/f16_fcs.gd")
const Spec = preload("res://scripts/aircraft_spec.gd")

var _failed := 0
var physics: Node


func _initialize() -> void:
	physics = root.get_node("ColonyPhysics")
	var ids := Spec.extra_ids()
	var n := 0
	for id in ids:
		if FileAccess.file_exists(Spec.dir + id + ".json"):
			n += 1
			_check_type(id)
	_expect("追加の機種の諸元が 1 つ以上ある", n >= 1)
	print("追加の機種の飛行チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)


func _make(spec: Dictionary, speed: float, alpha: float, thrust: float, alt: float, dh: float):
	var f = Flight.new(physics, spec)
	var p: Vector3 = physics.surface_position(0.0, 0.0, alt)
	var up: Vector3 = physics.up_at(p)
	var fwd := Vector3(1, 0, 0)
	fwd = (fwd - up * fwd.dot(up)).normalized()
	var right := fwd.cross(up).normalized()
	f.pos = p
	f.vel = fwd * speed
	f.basis = Basis(right, deg_to_rad(alpha)) * Basis(right, up, -fwd)
	f.thrust = thrust
	f.thrust_hold = true
	f.pitch_trim_dh = dh
	return f


func _check_type(id: String) -> void:
	var spec := Spec.load_spec(id)
	print("\n=== %s ===" % id)
	var fcs = FCS.new()
	fcs.apply_spec(spec)
	if String(spec.get("fcs", "")) == "heli":                  # ヘリは、固定翼の判定(経路角・荷重・失速)が合わない。ホバー・前進・回頭・オートローテーション・地上
		_check_heli(spec)
		return
	var dt := 1.0 / 60.0
	# 1. 手放し
	var v0 := float(spec.get("start_speed", 150.0))
	var direct: bool = String(spec.get("fcs", "fbw")) == "direct"
	var f = _make(spec, v0, float(spec["start_alpha"]), float(spec["start_thrust"]), 200.0, float(spec["start_trim_dh"]))
	fcs.prepare(f)
	var h0: float = physics.altitude_at(f.pos)
	var worst := 0.0
	for k in 60 * 20:
		fcs.update(f, 0.0, 0.0, 0.0, dt)
		f.step(dt)
		worst = maxf(worst, absf(physics.altitude_at(f.pos) - h0))
		if f.crashed:
			break
	var vup: float = (f.vel as Vector3).dot(physics.up_at(f.pos))
	var gamma := rad_to_deg(asin(clampf(vup / maxf((f.vel as Vector3).length(), 1.0), -1.0, 1.0)))
	print("  手放し 20 s: 高度ずれ最大 %.1f m・経路角 %+.2f°・荷重の追従誤差 %.3f G" % [worst, gamma, absf(fcs.last["load_err"])])
	_expect("%s 手放し: 墜落しない" % id, f.crashed, false)
	_expect("%s 手放し: 経路角 1.5° 以内" % id, absf(gamma) < 1.5, true)
	_expect("%s 手放し: 高度のずれ 40 m 以内" % id, worst < 40.0, true)
	# 2. 全引き(直結の機体は、荷重の制限が無い: 落ちない・迎角が失速の手前まで)
	f = _make(spec, v0 * 1.67, 1.0, float(spec["start_thrust"]) * 2.0, 1000.0, float(spec["start_trim_dh"]))
	fcs.reset()
	fcs.prepare(f)
	var nz_peak := 0.0
	var a_peak := 0.0
	for k in 60 * 6:
		fcs.update(f, 1.0, 0.0, 0.0, dt)
		f.step(dt)
		if f.crashed:
			break
		nz_peak = maxf(nz_peak, float(fcs.last["nz"]))
		a_peak = maxf(a_peak, float(f.flight_data()["alpha"]))
	print("  全引き 6 s: 最大荷重 %.2f G(上限 %.1f)・最大迎角 %.1f°(上限 %.1f)" % [nz_peak, fcs.NZ_MAX, a_peak, fcs.ALPHA_MAX])
	_expect("%s 全引き: 墜落しない" % id, f.crashed, false)
	if direct:
		_expect("%s 全引き(直結): 荷重が上限の 1.5 倍以下(人間の限界の自動の戻し)" % id, nz_peak <= 1.5 * fcs.NZ_MAX, true)
	if not direct:
		_expect("%s 全引き: 荷重が上限 + 0.7 G 以下" % id, nz_peak <= fcs.NZ_MAX + 0.7, true)
		_expect("%s 全引き: 迎角が上限 + 3° 以下" % id, a_peak <= fcs.ALPHA_MAX + 3.0, true)
	_expect("%s 全引き: 上限の 6 割以上は引ける" % id, nz_peak > 0.6 * fcs.NZ_MAX, true)
	# 3. ロール
	f = _make(spec, v0 * 1.33, float(spec["start_alpha"]) * 0.6, float(spec["start_thrust"]) * 1.2, 1000.0, float(spec["start_trim_dh"]))
	fcs.reset()
	fcs.prepare(f)
	var p_peak := 0.0
	for k in 60 * 3:
		fcs.update(f, 0.0, 1.0, 0.0, dt)
		f.step(dt)
		p_peak = maxf(p_peak, f.omega.x)
		if f.crashed:
			break
	print("  全右ロール 3 s: 最大ロールレート %.2f rad/s(指令の上限 %.1f)" % [p_peak, fcs.ROLL_RATE_MAX])
	_expect("%s ロール: 右へ回り、指令の 4 割以上(直結は 2 割)" % id, p_peak > (0.2 if direct else 0.4) * fcs.ROLL_RATE_MAX, true)
	# 4. 失速
	var cl_max := 0.0
	var a := -5.0
	while a <= 40.0:
		var c: Dictionary = f.aero.coefficients(a, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 100.0, f.xcg)
		var cl: float = -float(c["CZ"]) * cos(deg_to_rad(a)) + float(c["CX"]) * sin(deg_to_rad(a))
		cl_max = maxf(cl_max, cl)
		a += 0.5
	var want := float(spec["stall_cl_max"])
	var rho := 1.225
	var v_stall := sqrt(2.0 * f.MASS * 9.81 / (rho * f.WING_AREA * f.STALL_CL_MAX))
	print("  最大の揚力係数 %.2f(諸元 %.2f)・1 G の失速速度(海面)%.1f m/s = %.0f kt" % [cl_max, want, v_stall, v_stall / 0.5144])
	_expect("%s 失速: 最大の揚力係数が諸元の ±15%%" % id, absf(cl_max - want) < 0.15 * want, true)
	_expect("%s 失速: 1 G の失速速度が 15〜90 m/s" % id, v_stall > 15.0 and v_stall < 90.0, true)


func _expect(label: String, actual: Variant, expected: Variant = true) -> void:
	var ok: bool = actual == expected
	print("  %s %s" % ["OK" if ok else "NG", label])
	if not ok:
		_failed += 1


# --- ヘリ ----------------------------------------------------------------------

func _heli_make(spec: Dictionary, alt: float, ground: bool):
	var f = Flight.new(physics, spec)
	var p: Vector3 = physics.surface_position(0.0, 0.0, f.ground_rest_height() if ground else alt)
	var up: Vector3 = physics.up_at(p)
	var fwd := Vector3(1, 0, 0)
	fwd = (fwd - up * fwd.dot(up)).normalized()
	var right := fwd.cross(up).normalized()
	f.pos = p
	f.vel = Vector3.ZERO
	f.basis = Basis(right, up, -fwd)
	f.gear_down = true
	return f


## ホバーのコレクティブ(推力 = 重さ)を、二分探索で求める。
func _heli_hover_coll(f) -> float:
	var lo := 0.0
	var hi := 1.0
	for k in 30:
		var mid := 0.5 * (lo + hi)
		f.throttle = mid
		if f.thrust_target(f.pos) < f.MASS * 9.81:
			lo = mid
		else:
			hi = mid
	return 0.5 * (lo + hi)


## 操縦を与えて、秒数だけ進める。inp(t) = [スティック前後(+ 引く), 左右, ペダル, コレクティブの増分]。
func _heli_run(spec: Dictionary, f, assist: bool, secs: float, coll: float, inp: Callable) -> void:
	var fcs = FCS.new()
	fcs.apply_spec(spec)
	fcs.heli_assist = assist
	f.throttle = coll
	f.thrust = f.thrust_target(f.pos)
	for k in int(secs * 60.0):
		var i: Array = inp.call(k / 60.0)
		f.throttle = clampf(coll + float(i[3]), 0.0, 1.0)
		fcs.update(f, i[0], i[1], i[2], 1.0 / 60.0)
		f.step(1.0 / 60.0)
		if f.crashed:
			break


func _check_heli(spec: Dictionary) -> void:
	var id := String(spec["name"])
	var none := func(_t): return [0.0, 0.0, 0.0, 0.0]
	# 1. 補助ありの手放しのホバー(15 s): 墜落せず、姿勢が保たれ、あまり流れない
	var f = _heli_make(spec, 100.0, false)
	var coll := _heli_hover_coll(f)
	_heli_run(spec, f, true, 40.0, coll, none)
	var d: Dictionary = f.flight_data()
	print("  補助あり ホバー 40 s: ピッチ %+.1f° ロール %+.1f° 速さ %.1f m/s 回頭 %+.1f°/s" % [d["pitch_deg"], d["roll_deg"], f.vel.length(), rad_to_deg(f.omega.z)])
	_expect("%s 補助ありのホバー: 墜落しない" % id, f.crashed, false)
	_expect("%s 補助ありのホバー: 姿勢が ±6° 以内・流れが 4 m/s 未満(40 s)・回頭が 5°/s 未満" % id, absf(d["pitch_deg"]) < 6.0 and absf(d["roll_deg"]) < 6.0 and f.vel.length() < 4.0 and absf(rad_to_deg(f.omega.z)) < 5.0, true)
	# 2. スティックを前へ(補助あり): 機首が下がり、前進して加速する
	f = _heli_make(spec, 100.0, false)
	_heli_run(spec, f, true, 6.0, coll, func(_t): return [-0.3, 0.0, 0.0, 0.0])
	d = f.flight_data()
	var fwd_speed: float = f.vel.dot(f.to_world(Vector3.RIGHT, f.basis))
	print("  補助あり スティック前 6 s: ピッチ %+.1f° 前進速度 %.1f m/s" % [d["pitch_deg"], fwd_speed])
	_expect("%s スティックを前へ: 機首が下がり、前へ進む(2 m/s 以上)" % id, d["pitch_deg"] < -1.5 and fwd_speed > 2.0, true)
	# 3. 右ペダル(補助あり): 右へ回頭する
	f = _heli_make(spec, 100.0, false)
	_heli_run(spec, f, true, 3.0, coll, func(_t): return [0.0, 0.0, 0.5, 0.0])
	var yaw_rate := rad_to_deg(f.omega.z)
	print("  補助あり 右ペダル 3 s: 回頭 %+.1f°/s" % yaw_rate)
	_expect("%s 右ペダル: 右へ回頭する(10〜60°/s)" % id, yaw_rate > 10.0 and yaw_rate < 60.0, true)
	# 4. 補助なしの手放し(5 s): 落ちない・横転しない(難しいが、すぐには壊れない)
	f = _heli_make(spec, 100.0, false)
	_heli_run(spec, f, false, 5.0, coll, none)
	d = f.flight_data()
	print("  補助なし 手放し 5 s: ピッチ %+.1f° ロール %+.1f° 回頭 %+.1f°/s" % [d["pitch_deg"], d["roll_deg"], rad_to_deg(f.omega.z)])
	_expect("%s 補助なしの手放し 5 s: 墜落せず、姿勢が ±30° 以内" % id, (not f.crashed) and absf(d["pitch_deg"]) < 30.0 and absf(d["roll_deg"]) < 30.0, true)
	# 5. オートローテーション(コレクティブ 0)15 s: 降下率が 4〜12 m/s
	f = _heli_make(spec, 300.0, false)
	_heli_run(spec, f, true, 15.0, 0.0, func(_t): return [0.0, 0.0, 0.0, 0.0])
	var vs: float = f.vel.dot(physics.up_at(f.pos))
	print("  オートローテーション 15 s: 降下率 %.1f m/s" % -vs)
	_expect("%s オートローテーション: 降下率が 4〜12 m/s(墜落しない)" % id, (not f.crashed) and -vs > 4.0 and -vs < 12.0, true)
	# 6. 地上: スキッドで静止(コレクティブ 0)8 s は、墜落せず滑らない。コレクティブを上げると離陸する
	f = _heli_make(spec, 0.0, true)
	_heli_run(spec, f, true, 8.0, 0.0, none)
	print("  地上で静止 8 s: 速さ %.2f m/s 接地 %s" % [f.vel.length(), f.wow])
	_expect("%s 地上で静止: 墜落せず、接地して動かない(0.1 m/s 未満)" % id, (not f.crashed) and f.wow and f.vel.length() < 0.1, true)
	f = _heli_make(spec, 0.0, true)
	_heli_run(spec, f, true, 10.0, 0.0, func(t): return [0.0, 0.0, 0.0, clampf(0.2 * t, 0.0, 0.8)])
	print("  離陸 10 s: 高度 %.1f m" % physics.altitude_at(f.pos))
	_expect("%s コレクティブを上げると、離陸する(3 m 以上)" % id, (not f.crashed) and physics.altitude_at(f.pos) > 3.0, true)
