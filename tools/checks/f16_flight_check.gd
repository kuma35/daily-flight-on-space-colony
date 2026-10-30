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
