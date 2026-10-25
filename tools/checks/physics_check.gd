extends SceneTree
## JP: colony_physics.gd の数値が、元プロジェクトの SPEC.md 8.3 の表と合うか確かめる使い捨てスクリプト。
## godot4 --headless --script res://tools/checks/physics_check.gd --path .

func _initialize() -> void:
	var cp = preload("res://scripts/colony_physics.gd").new()
	var g: float = cp.SURFACE_GRAVITY

	print("周期 = %.1f 秒 (期待 109.9)" % (TAU / cp.OMEGA))
	print("周速度 = %.1f m/s (期待 171.6)" % (cp.OMEGA * cp.RADIUS))
	print("円周 = %.0f m (期待 18850)" % (TAU * cp.RADIUS))

	print("\n-- 高度と重力 (帰結1) --")
	for alt in [0.0, 100.0, 1000.0, 2500.0, 3000.0]:
		var p: Vector3 = cp.surface_position(0.0, 0.0, alt)
		print("  高度 %5.0fm  r=%6.0f  %.2f G  (up=%s)" % [
			alt, cp.radius_at(p), cp.static_gravity_at(p).length() / g, cp.up_at(p)])

	print("\n-- 走行方向と体感重力 (帰結2) --")
	var ground: Vector3 = cp.surface_position(0.0, 0.0, 0.0)
	var spin: Vector3 = cp.spinward_at(ground)
	print("  スピンワード方向 = %s (期待 (0,-1,0))" % spin)
	for kmh in [100.0, 0.0, -100.0, 300.0, -300.0]:
		var v: Vector3 = spin * (kmh / 3.6)
		print("  %+7.0f km/h  %.2f G" % [kmh, cp.felt_gravity(ground, v)])
	var v_zero: Vector3 = spin * -cp.OMEGA * cp.RADIUS
	print("  %+7.1f m/s  %.2f G (慣性系で静止 → 0.00 のはず)" % [
		-cp.OMEGA * cp.RADIUS, cp.felt_gravity(ground, v_zero)])

	print("\n-- 上昇時の横流れ (帰結3) --")
	var up: Vector3 = cp.up_at(ground)
	var a_up: Vector3 = cp.acceleration_at(ground, up * 10.0)
	var lateral: float = a_up.dot(spin)
	print("  10 m/s で上昇 → スピンワード成分 %+.2f m/s^2 (期待 +1.14)" % lateral)
	var a_down: Vector3 = cp.acceleration_at(ground, -up * 10.0)
	print("  10 m/s で下降 → スピンワード成分 %+.2f m/s^2 (期待 -1.14)" % a_down.dot(spin))

	print("\n-- 軸方向の移動 (帰結4) --")
	var a_ax: Vector3 = cp.acceleration_at(ground, Vector3(50.0, 0, 0))
	var a_still: Vector3 = cp.acceleration_at(ground, Vector3.ZERO)
	print("  軸方向 50 m/s とのコリオリ差 = %.6f m/s^2 (期待 0)" % (a_ax - a_still).length())

	print("\n-- セクタ角度 --")
	for deg in [0.0, 60.0, 90.0, 180.0, -30.0]:
		var p: Vector3 = cp.surface_position(deg, 0.0)
		print("  %+6.1f 度 → %s → 逆算 %+6.1f 度" % [deg, p, cp.angle_deg_at(p)])

	quit()
