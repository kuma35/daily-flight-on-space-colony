extends SceneTree
## Solves the level-flight trim at the flight scene's start (200 m, 150 m/s, axial) for an aircraft spec.
##
## JP: 機種の「開始の釣り合い」(迎角・水平尾翼のトリム・推力)を求める道具(2026-11-30)。値は、諸元の `start_alpha`・`start_trim_dh`・`start_thrust` に書く。
## 着陸形態の迎角: LAND=1 V=75 AC=f4ej ...(進入速度で、脚・フラップ最大の水平飛行)
## 実行: AC=f4ej godot4 --headless --path . --script res://tools/checks/aircraft_trim.gd
## 解き方は f16_flight_check.gd の `_solve_trim`(軸方向。ニュートン法)と同じ。

const Flight = preload("res://scripts/f16_flight.gd")
const Spec = preload("res://scripts/aircraft_spec.gd")
var physics: Node
var spec := {}


func _initialize() -> void:
	physics = root.get_node("ColonyPhysics")
	var id := OS.get_environment("AC") if OS.get_environment("AC") != "" else "f16"
	spec = Spec.load_spec(id)
	var speed := float(OS.get_environment("V")) if OS.get_environment("V") != "" else 150.0
	var p: Vector3 = physics.surface_position(0.0, 0.0, 200.0)
	var x := _solve(p, Vector3(1, 0, 0), speed)
	var r := _residual(x, p, Vector3(1, 0, 0), speed)
	print("%s V=%.0f: START_ALPHA=%.3f START_TRIM_DH=%.3f START_THRUST=%.0f  残差(上,前,機首上げ)=(%s, %s, %s)" % [id, speed, x[0], x[1], x[2], String.num_scientific(r[0]), String.num_scientific(r[1]), String.num_scientific(r[2])])
	quit()


func _basis(p: Vector3, forward: Vector3, alpha_deg: float) -> Basis:
	var up: Vector3 = physics.up_at(p)
	var fwd := (forward - up * forward.dot(up)).normalized()
	var right := fwd.cross(up).normalized()
	return Basis(right, deg_to_rad(alpha_deg)) * Basis(right, up, -fwd)


func _residual(x: Array, p: Vector3, forward: Vector3, speed: float) -> Array:
	var f = Flight.new(physics, spec)
	f.pos = p
	var up: Vector3 = physics.up_at(p)
	var fwd := (forward - up * forward.dot(up)).normalized()
	f.vel = fwd * speed
	f.basis = _basis(p, forward, x[0])
	f.thrust = x[2]
	f.pitch_trim_dh = x[1]
	if OS.get_environment("LAND") == "1":                 # 着陸形態(脚・フラップ最大)。進入の迎角を求める
		f.gear_down = true
		f.flap_pos = f.FLAP_MAX_DEG
	f.omega = Vector3.ZERO
	var d: Dictionary = f.derivative(f.state())
	var acc: Vector3 = d["vel"]
	return [acc.dot(up), acc.dot(fwd), (d["w"] as Vector3).y]


func _solve(p: Vector3, forward: Vector3, speed: float) -> Array:
	var x := [4.0, -3.0, 12000.0]
	for it in 60:
		var r := _residual(x, p, forward, speed)
		var jac := []
		for j in 3:
			var x2 := x.duplicate()
			var h: float = [0.01, 0.01, 10.0][j]
			x2[j] += h
			var r2 := _residual(x2, p, forward, speed)
			jac.append([(r2[0] - r[0]) / h, (r2[1] - r[1]) / h, (r2[2] - r[2]) / h])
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
