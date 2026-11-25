extends SceneTree
## JP: F-16 の飛行の運動方程式(F16Flight)の確認(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/f16_flight_check.gd
##
## 1. 空力と推力を切った自由な運動が、慣性系で等速直線運動になるか(コリオリ・遠心力の積分の確認)
## 2. 軸方向とスピンワードで、水平飛行の釣り合い(迎角・水平尾翼角・推力)を解く。値が妥当か
## 3. 釣り合いから少しずらすと発散する(素の空力は不安定。緩和静安定)ことの確認
##
## 空力データは文字認識による抽出(未検証)なので、ここでの値は妥当性の確認であって、F-16 実機との一致の保証ではない。

const Flight = preload("res://scripts/f16_flight.gd")

var _failed := 0
var physics: Node


func _initialize() -> void:
	physics = root.get_node("ColonyPhysics")
	_test_inertial_line()
	_test_free_rotation()
	_test_trim()
	_test_instability()
	_test_gear_flaps()
	print("F16Flight チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)


# --- 1. 慣性系で直線 -----------------------------------------------------------

func _inertial(p: Vector3, v: Vector3, t: float) -> Array:
	# 回転座標系の位置・速度 → 慣性系。座標系は SPIN まわりに角速度 |SPIN| で回っている。
	var spin: Vector3 = physics.SPIN
	var rot := Basis(spin.normalized(), spin.length() * t)
	return [rot * p, rot * (v + spin.cross(p))]


func _inertial_error(dt: float) -> float:
	var f = Flight.new(physics)
	f.aero_enabled = false
	f.thrust_enabled = false
	f.pos = physics.surface_position(30.0, 2000.0, 1500.0)
	f.vel = Vector3(120.0, 40.0, -35.0)
	f.basis = Basis.IDENTITY
	var i0 := _inertial(f.pos, f.vel, 0.0)
	var t := 0.0
	var worst := 0.0
	var steps := int(round(20.0 / dt))
	var every := int(round(1.0 / dt))
	for k in steps:
		f.step(dt)
		t += dt
		if k % every == every - 1:
			var now := _inertial(f.pos, f.vel, t)
			var expected: Vector3 = i0[0] + i0[1] * t
			worst = maxf(worst, (now[0] - expected).length())
			worst = maxf(worst, ((now[1] as Vector3) - (i0[1] as Vector3)).length())
	return worst


func _test_inertial_line() -> void:
	var e60 := _inertial_error(1.0 / 60.0)
	var e120 := _inertial_error(1.0 / 120.0)
	print("自由運動(20 s): 慣性系での直線からの最大のずれ: dt=1/60 → %s、dt=1/120 → %s(位置は m、速度は m/s の最大)" % [
		String.num_scientific(e60), String.num_scientific(e120)])
	# JP: 刻みを半分にしても縮まない(むしろ増える)ので、打ち切り誤差ではなく、単精度(32 ビット)の丸め誤差。
	# 位置は半径約 3000 m の値で約 0.25 mm 刻みなので、1,200 ステップで数 mm まで積もる。式の誤りなら、20 s で m 単位になる。
	_expect("慣性系で等速直線運動(dt=1/60 でずれ 1 cm 以下)", e60 < 0.01, true)
	_expect("dt=1/120 でも 1 cm 以下(刻みを細かくしても悪化しない)", e120 < 0.01, true)


# --- 脚・後縁フラップ(空港 段階 2) -----------------------------------------------

## 脚・フラップを入れたときの、力・モーメントの増分が、定数どおりか。
func _test_gear_flaps() -> void:
	print("\n[脚・後縁フラップ]")
	var f0 = Flight.new(physics)
	_expect("下げ角: 脚が上がっていて ALT FLAPS も OFF なら、速度によらず 0", [f0.flap_deflection(60.0), f0.flap_deflection(150.0)], [0.0, 0.0])
	f0.gear_down = true
	_expect("脚を出すと、123 m/s 以下で最大(20°)", [f0.flap_deflection(60.0), f0.flap_deflection(123.0)], [20.0, 20.0])
	_expect("190 m/s 以上で 0°(その間は直線)", [f0.flap_deflection(190.0), f0.flap_deflection(300.0), absf(f0.flap_deflection(156.5) - 10.0) < 0.01], [0.0, 0.0, true])
	f0.gear_down = false
	f0.alt_flaps = true
	_expect("ALT FLAPS だけでも(脚が上がっていても)下がる", f0.flap_deflection(100.0), 20.0)
	f0.alt_flaps = false
	f0.gear_down = true
	_expect("脚の制限速度(154 m/s)を超えると警告、以下なら警告なし", [f0.gear_overspeed(150.0), f0.gear_overspeed(160.0)], [false, true])
	f0.gear_down = false
	_expect("脚が上がっていれば、速くても警告なし", f0.gear_overspeed(300.0), false)
	var p: Vector3 = physics.surface_position(0.0, 0.0, 300.0)
	var fwd := Vector3(1.0, 0.0, 0.0)
	var f = Flight.new(physics)
	f.pos = p
	f.basis = _make_basis(p, fwd, 4.0)
	var spd := 100.0
	var v: Vector3 = fwd * spd
	var up: Vector3 = physics.up_at(p)
	f.vel = v
	f.thrust_enabled = false
	var base: Dictionary = f.evaluate(p, v, f.basis, Vector3.ZERO)
	var qs: float = float(base["qbar"]) * Flight.Aero.WING_AREA
	var alpha: float = deg_to_rad(float(base["alpha"]))
	f.gear_down = true
	f.flap_pos = f.flap_deflection(spd)                    # 実際の下げ角(動く速さは別に検査)。100 m/s なので最大
	var down: Dictionary = f.evaluate(p, v, f.basis, Vector3.ZERO)
	var d_cd := Flight.GEAR_CD + Flight.FLAP_CD            # 100 m/s なので、フラップは最大
	var want_fx: float = qs * (Flight.FLAP_CL * sin(alpha) - d_cd * cos(alpha))
	var want_fz: float = qs * (-Flight.FLAP_CL * cos(alpha) - d_cd * sin(alpha))
	var df: Vector3 = (down["force"] as Vector3) - (base["force"] as Vector3)
	print("  脚を出すと(100 m/s)の力の増分(機体軸 N): x = %.0f(期待 %.0f)、z = %.0f(期待 %.0f)" % [df.x, want_fx, df.z, want_fz])
	_expect("脚 + フラップ: 前後方向の力の増分が定数どおり", absf(df.x - want_fx) < absf(want_fx) * 0.01 + 1.0, true)
	_expect("脚 + フラップ: 上下方向の力の増分が定数どおり(揚力 + 抗力の成分)", absf(df.z - want_fz) < absf(want_fz) * 0.01 + 1.0, true)
	var dm: float = ((down["moment"] as Vector3) - (base["moment"] as Vector3)).y
	var want_dm: float = Flight.FLAP_CM * Flight.Aero.MEAN_CHORD * qs
	_expect("ピッチングモーメントの増分 = FLAP_CM(頭下げ)", absf(dm - want_dm) < absf(want_dm) * 0.01 + 1.0, true)
	_expect("抗力が増える(機体軸 x の力が減る)・揚力が増える(z の力がより負)", df.x < 0.0 and df.z < 0.0, true)
	f.gear_down = false
	f.alt_flaps = true
	f.flap_pos = f.flap_deflection(spd)
	var fl: Dictionary = f.evaluate(p, v, f.basis, Vector3.ZERO)
	var dfl: Vector3 = (fl["force"] as Vector3) - (base["force"] as Vector3)
	var want_fl_x: float = qs * (Flight.FLAP_CL * sin(alpha) - Flight.FLAP_CD * cos(alpha))
	_expect("ALT FLAPS だけ: 脚の抗力は足さない(フラップぶんだけ)", absf(dfl.x - want_fl_x) < absf(want_fl_x) * 0.01 + 1.0, true)
	f.alt_flaps = false
	f.gear_down = true
	f.flap_pos = f.flap_deflection(200.0)                  # 200 m/s では 0
	var vfast: Vector3 = fwd * 200.0
	var b2: Dictionary = Flight.new(physics).evaluate(p, vfast, f.basis, Vector3.ZERO)
	var d2: Dictionary = f.evaluate(p, vfast, f.basis, Vector3.ZERO)
	var q2: float = float(b2["qbar"]) * Flight.Aero.WING_AREA
	var a2: float = deg_to_rad(float(b2["alpha"]))
	var want2_x: float = -q2 * Flight.GEAR_CD * cos(a2)
	var got2_x: float = ((d2["force"] as Vector3) - (b2["force"] as Vector3)).x
	_expect("200 m/s では、フラップは 0 で、脚の抗力だけ", absf(got2_x - want2_x) < absf(want2_x) * 0.01 + 1.0, true)
	# 風軸で独立に確認する(実装の式を写さない): 迎角 15° で、力の増分を、速度の向き(抗力 = 逆向き)と、それに直交する上向き(揚力)に分ける
	var f15 = Flight.new(physics)
	f15.pos = p
	f15.basis = _make_basis(p, fwd, 15.0)
	f15.vel = fwd * 100.0
	f15.thrust_enabled = false
	var b15: Dictionary = f15.evaluate(p, f15.vel, f15.basis, Vector3.ZERO)
	f15.gear_down = true
	f15.flap_pos = 20.0
	var d15: Dictionary = f15.evaluate(p, f15.vel, f15.basis, Vector3.ZERO)
	var vb: Vector3 = f15.to_body(f15.vel, f15.basis)
	var vhat := vb.normalized()
	var lift_hat := Vector3(0.0, 0.0, -1.0) - vhat * vhat.dot(Vector3(0.0, 0.0, -1.0))
	lift_hat = lift_hat.normalized()                       # 速度に直交し、機体軸の上向き(−z)に近い向き
	var dforce: Vector3 = (d15["force"] as Vector3) - (b15["force"] as Vector3)
	var q15: float = float(b15["qbar"]) * Flight.Aero.WING_AREA
	var drag_inc: float = -dforce.dot(vhat) / q15
	var lift_inc: float = dforce.dot(lift_hat) / q15
	print("  迎角 15°(%.1f°)の風軸の増分: 抗力係数 %.4f(期待 %.4f)、揚力係数 %.4f(期待 %.4f)" % [float(b15["alpha"]), drag_inc, Flight.GEAR_CD + Flight.FLAP_CD, lift_inc, Flight.FLAP_CL])
	_expect("風軸で、抗力の増分 = GEAR_CD + FLAP_CD", absf(drag_inc - (Flight.GEAR_CD + Flight.FLAP_CD)) < 0.001, true)
	_expect("風軸で、揚力の増分 = FLAP_CL", absf(lift_inc - Flight.FLAP_CL) < 0.001, true)
	# 失速を過ぎる(迎角 35°)と、フラップの揚力は消える(抗力の増分は残る)
	var f35 = Flight.new(physics)
	f35.pos = p
	f35.basis = _make_basis(p, fwd, 35.0)
	f35.vel = fwd * 100.0
	f35.thrust_enabled = false
	var b35: Dictionary = f35.evaluate(p, f35.vel, f35.basis, Vector3.ZERO)
	f35.alt_flaps = true
	f35.flap_pos = 20.0
	var d35: Dictionary = f35.evaluate(p, f35.vel, f35.basis, Vector3.ZERO)
	var vb35: Vector3 = f35.to_body(f35.vel, f35.basis).normalized()
	var lift35 := (Vector3(0.0, 0.0, -1.0) - vb35 * vb35.dot(Vector3(0.0, 0.0, -1.0))).normalized()
	var lift_inc35: float = ((d35["force"] as Vector3) - (b35["force"] as Vector3)).dot(lift35) / (float(b35["qbar"]) * Flight.Aero.WING_AREA)
	_expect("迎角 35°(失速を過ぎる)では、フラップの揚力が消える", absf(lift_inc35) < 0.01, true)
	# フラップは、目標へ一定の速さで動く(即時に切り替えない)
	var fr = Flight.new(physics)
	fr.pos = p
	fr.basis = _make_basis(p, fwd, 4.0)
	fr.vel = fwd * 100.0
	fr.thrust_enabled = false
	fr.gear_down = true
	fr.step(0.5)
	_expect("0.5 s で FLAP_RATE_DPS × 0.5 = 4°(目標 20°)", absf(fr.flap_pos - Flight.FLAP_RATE_DPS * 0.5) < 0.01, true)
	for k in 240:
		fr.step(1.0 / 60.0)
	_expect("4.5 s 後は、目標(速度で決まる)に届く", absf(fr.flap_pos - fr.flap_deflection((fr.vel as Vector3).length())) < 0.01, true)
	fr.gear_down = false
	for k in 360:
		fr.step(1.0 / 60.0)
	_expect("脚を上げると、フラップも 0 へ戻る(動く速さは同じ)", fr.flap_pos, 0.0)
	# 長く飛ばして、脚を出すと減速が強い(定性)
	var speeds := []
	for gear in [false, true]:
		var g = Flight.new(physics)
		g.pos = p
		g.basis = _make_basis(p, fwd, 4.0)
		g.vel = fwd * 100.0
		g.thrust = 0.0
		g.thrust_enabled = false
		g.gear_down = gear
		for k in 120:
			g.step(1.0 / 60.0)
		speeds.append((g.vel as Vector3).length())
	print("  2 s 後の速度(脚 上げ / 下げ): %s" % [speeds])
	_expect("脚を出したほうが、2 s 後の速度が低い", speeds[1] < speeds[0] - 0.3, true)


# --- 2. 釣り合い ---------------------------------------------------------------

## 機体の向き: forward 方向を向き、その場の上を上にして、機首を alpha_deg 上げる。
func _make_basis(p: Vector3, forward: Vector3, alpha_deg: float) -> Basis:
	var up: Vector3 = physics.up_at(p)
	var fwd := (forward - up * forward.dot(up)).normalized()
	var right := fwd.cross(up).normalized()
	var b0 := Basis(right, up, -fwd)
	return Basis(right, deg_to_rad(alpha_deg)) * b0


## 釣り合いの残差: [上方向の加速度, 前方向の加速度, 機首上げ角加速度]
func _residual(x: Array, p: Vector3, forward: Vector3, speed: float) -> Array:
	var f = Flight.new(physics)
	f.pos = p
	var up: Vector3 = physics.up_at(p)
	var fwd := (forward - up * forward.dot(up)).normalized()
	f.vel = fwd * speed
	f.basis = _make_basis(p, forward, x[0])
	f.thrust = x[2]
	f.pitch_trim_dh = x[1]
	f.pitch = 0.0
	# JP: 円周に沿って一定高度で飛ぶには、速度の向きが円に沿って回るので、機首も一定のピッチレート |u|/r で上げ続ける
	f.omega = Vector3(0.0, _circle_rate(p, f.vel), 0.0)
	var d: Dictionary = f.derivative(f.state())
	var acc: Vector3 = d["vel"]
	# JP: 回転座標系で、周方向に一定高度で飛ぶとは、半径 r の円を描くこと。必要な加速度は軸向き(上)に u²/r。
	# 軸方向の飛行は直線なので 0。これを落とすと、円周方向の「釣り合い」は円の外へ出て、10 s で地面に落ちる。
	var u: float = (f.vel as Vector3).dot(physics.spinward_at(p))
	var needed_up: float = u * u / physics.radius_at(p)
	return [acc.dot(up) - needed_up, acc.dot(fwd), (d["w"] as Vector3).y]


## 円周に沿って一定高度で飛ぶためのピッチレート(rad/s)。軸方向の飛行は 0。
func _circle_rate(p: Vector3, v: Vector3) -> float:
	var u: float = v.dot(physics.spinward_at(p))
	return absf(u) / physics.radius_at(p)


func _hold_drift(x: Array, p: Vector3, forward: Vector3, speed: float, seconds: float) -> float:
	var f = Flight.new(physics)
	f.pos = p
	var up: Vector3 = physics.up_at(p)
	var fwd := (forward - up * forward.dot(up)).normalized()
	f.vel = fwd * speed
	f.basis = _make_basis(p, forward, x[0])
	f.thrust = x[2]
	f.thrust_hold = true
	f.pitch_trim_dh = x[1]
	f.omega = Vector3(0.0, _circle_rate(p, f.vel), 0.0)
	for k in int(seconds * 60.0):
		f.step(1.0 / 60.0)
	return physics.altitude_at(f.pos) - physics.altitude_at(p)


func _solve_trim(p: Vector3, forward: Vector3, speed: float) -> Array:
	var x := [4.0, -3.0, 12000.0]
	var scale := [0.05, 0.05, 50.0]
	for it in 40:
		var r := _residual(x, p, forward, speed)
		var jac := []
		for j in 3:
			var x2 := x.duplicate()
			var h: float = [0.01, 0.01, 10.0][j]
			x2[j] += h
			var r2 := _residual(x2, p, forward, speed)
			jac.append([(r2[0] - r[0]) / h, (r2[1] - r[1]) / h, (r2[2] - r[2]) / h])
		# jac[j][i] = d r_i / d x_j。3x3 連立方程式を解く
		var m := Basis(Vector3(jac[0][0], jac[0][1], jac[0][2]), Vector3(jac[1][0], jac[1][1], jac[1][2]), Vector3(jac[2][0], jac[2][1], jac[2][2]))
		if absf(m.determinant()) < 1e-12:
			break
		var dx := m.inverse() * Vector3(r[0], r[1], r[2])
		x[0] -= clampf(dx.x, -3.0, 3.0)
		x[1] -= clampf(dx.y, -5.0, 5.0)
		x[2] -= clampf(dx.z, -20000.0, 20000.0)
		x[2] = maxf(x[2], 0.0)
		if absf(dx.x) < 1e-6 and absf(dx.y) < 1e-6 and absf(dx.z) < 1e-3:
			break
	return x


func _test_trim() -> void:
	print("\n水平飛行の釣り合い(高度 200 m、V=150 m/s、スロットルは推力で直接指定)")
	print("  向き            α(度)  δh(度)  推力(kN)  体感重力(G)  残差(上, 前, 機首上げ)")
	var p: Vector3 = physics.surface_position(0.0, 0.0, 200.0)
	var axial := Vector3(1.0, 0.0, 0.0)
	var spin_dir: Vector3 = physics.spinward_at(p)
	var results := {}
	for entry in [["軸方向", axial], ["スピンワード", spin_dir], ["アンチスピンワード", -spin_dir]]:
		var x := _solve_trim(p, entry[1], 150.0)
		var r := _residual(x, p, entry[1], 150.0)
		var g: float = physics.felt_gravity(p, entry[1] * 150.0)
		print("  %s %6.2f  %6.2f  %7.2f   %8.2f     (%s, %s, %s)" % [(entry[0] as String).rpad(10, "　"), x[0], x[1], x[2] / 1000.0, g,
			String.num_scientific(r[0]), String.num_scientific(r[1]), String.num_scientific(r[2])])
		results[entry[0]] = [x, g, r]
		# 推力・舵角を固定して 3 s 飛ばしても高度を保つか(不安定なので長くは続かない。誤った釣り合いなら、すぐ外れる)
		var h0: float = physics.altitude_at(p)
		var drift := _hold_drift(x, p, entry[1], 150.0, 3.0)
		print("      3 s 飛ばしたときの高度のずれ = %.2f m" % drift)
		_expect("%s: 3 s 飛ばして高度のずれが 5 m 以内" % entry[0], absf(drift) < 5.0, true)
		var res: Array = r
		_expect("%s: 釣り合いが解けた(残差が小さい)" % entry[0], absf(res[0]) < 1e-3 and absf(res[1]) < 1e-3 and absf(res[2]) < 1e-5, true)
	var ax: Array = results["軸方向"][0]
	_expect("軸方向の釣り合い迎角が妥当(0〜12°)", ax[0] > 0.0 and ax[0] < 12.0, true)
	_expect("軸方向の水平尾翼角が限界内", absf(ax[1]) <= 25.0, true)
	_expect("軸方向の推力が正で、軍用推力以下", ax[2] > 0.0 and ax[2] < 70000.0, true)
	var sp: Array = results["スピンワード"][0]
	var an: Array = results["アンチスピンワード"][0]
	_expect("スピンワードは体感重力が大きく、より大きい迎角が要る", sp[0] > ax[0] and ax[0] > an[0], true)


# --- 3. 不安定性 ---------------------------------------------------------------

func _test_instability() -> void:
	print("\n素の空力の不安定性(釣り合いから迎角を +1° ずらして、操縦入力なし・推力固定で 3 s)")
	var p: Vector3 = physics.surface_position(0.0, 0.0, 200.0)
	var axial := Vector3(1.0, 0.0, 0.0)
	var x := _solve_trim(p, axial, 150.0)
	var f = Flight.new(physics)
	f.pos = p
	f.vel = axial * 150.0                              # 速度は水平のまま
	f.basis = _make_basis(p, axial, x[0] + 1.0)        # 機首だけ 1° 上げる(迎角が釣り合いより 1° 大きくなる)
	f.thrust = x[2]
	f.thrust_hold = true
	f.pitch_trim_dh = x[1]
	var a_start: float = f.flight_data()["alpha"]
	print("  開始時の迎角 = %.2f°(釣り合い %.2f° + 1°)" % [a_start, x[0]])
	_expect("開始時の迎角が、釣り合いより 1° 大きい", absf(a_start - (x[0] + 1.0)) < 0.01, true)
	var dt := 1.0 / 60.0
	var dev_1s := 0.0
	var dev_3s := 0.0
	for k in 180:
		f.step(dt)
		var d := f.flight_data()
		if k == 59:
			dev_1s = absf(d["alpha"] - x[0])
		if k == 179:
			dev_3s = absf(d["alpha"] - x[0])
		if k % 30 == 29:
			print("  t=%.1f s  α=%6.2f°(釣り合いとの差 %+5.2f°)  q=%6.2f°/s  V=%6.1f m/s  高度=%7.1f m" % [
				(k + 1) * dt, d["alpha"], d["alpha"] - x[0], rad_to_deg(f.omega.y), d["speed"], d["altitude"]])
	# 安定な機体なら、ずれは 1° から単調に小さくなる。不安定なら、3 s で 1° を超えて広がる
	print("  釣り合いとの迎角の差: 開始 1.00° → 1 s %.2f° → 3 s %.2f°" % [dev_1s, dev_3s])
	_expect("素の空力は不安定: 3 s で、迎角の差が開始時の 1° より大きくなる", dev_3s > 1.0, true)


## コロニーの自転と一緒に回る機体(慣性系で姿勢が変わらない)は、自由運動で慣性系の姿勢を保つ。
func _test_free_rotation() -> void:
	var f = Flight.new(physics)
	f.aero_enabled = false
	f.thrust_enabled = false
	f.pos = physics.surface_position(30.0, 2000.0, 1500.0)
	f.vel = Vector3(60.0, 0.0, 20.0)
	f.basis = Basis(Vector3(1, 0, 0), 0.3) * Basis(Vector3(0, 1, 0), 0.5)
	var b0: Basis = f.basis
	# 慣性系で回らない: 回転座標系に対する角速度 = −Ω(機体軸の成分)
	f.omega = -f.to_body(physics.SPIN)
	var spin: Vector3 = physics.SPIN
	var t := 0.0
	var dt := 1.0 / 60.0
	for k in 60 * 20:
		f.step(dt)
		t += dt
	var inertial: Basis = Basis(spin.normalized(), spin.length() * t) * f.basis    # 慣性系での姿勢
	var inertial0: Basis = b0
	var err := 0.0
	for i in 3:
		err = maxf(err, (inertial[i] - inertial0[i]).length())
	print("\n回転の自由運動(20 s): 慣性系で回らない姿勢からのずれ = %s" % String.num_scientific(err))
	_expect("慣性系で姿勢が変わらない(ずれ 1e-3 以下)", err < 1e-3, true)


func _expect(label: String, actual: Variant, expected: Variant) -> void:
	var ok: bool = actual == expected
	if not ok:
		_failed += 1
	print("  %s %s" % ["OK" if ok else "NG", label])
