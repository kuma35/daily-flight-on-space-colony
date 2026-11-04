extends SceneTree
## JP: ロボット・ビークルの地面(`ColonyPhysics.ground_height_at` / `constrain_to_shell`)が、見えている地形に潜らないことの検査(headless)。
##
##   godot4 --headless --path . --script res://tools/checks/terrain_walk_check.gd
##
##  1. 合成の地形で: 地形の中へ置いた物体は、地面の高さまで押し戻される / 地面より上の物体は動かない / 地形が無ければ(null)今までどおり内壁(高度 0)
##  2. 利用者の地形(user://terrain/okutama)があれば: 描画メッシュの面(三角形)の高さより下へ潜る標本が 0(`surface_altitude` >= メッシュの面 − 0.05 m)
## `class_name` は、`--script` では認識されないので、preload / 実行時の load を使う。

const FieldScript = preload("res://scripts/terrain_field.gd")
const SetScript = preload("res://scripts/terrain_set.gd")

var _failed := 0
var _physics: Node


func _initialize() -> void:
	_physics = root.get_node("ColonyPhysics")


## ノードが木に入ってから(最初のフレームで)検査する。`_initialize` の中では、add_child したノードがまだ木の中ではない。
func _process(_delta: float) -> bool:
	_test_synthetic()
	_test_cliff()
	_test_slopes()
	_test_user_data()
	_physics.terrain = null
	print("地形の歩行チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)
	return true


func _expect(label: String, got, want) -> void:
	var ok: bool = got == want
	if not ok:
		_failed += 1
	print("%s %s%s" % ["OK " if ok else "NG ", label, "" if ok else "  (got %s, want %s)" % [str(got), str(want)]])


func _field(sector: int, h: float):
	var n_ax := 60
	var n_an := 12
	var heights := PackedFloat32Array()
	var flags := PackedByteArray()
	heights.resize(n_ax * n_an)
	flags.resize(n_ax * n_an)
	for i in n_ax:
		for j in n_an:
			heights[i * n_an + j] = h + 2.0 * j                    # 角度の番号が増えるほど高い斜面
			flags[i * n_an + j] = FieldScript.FLAG_COVERED
	var f = FieldScript.new()
	f.set_arrays(sector, n_ax, n_an, heights, flags)
	return f


func _test_synthetic() -> void:
	print("[合成の地形]")
	var set = SetScript.new()
	var field = _field(0, 10.0)
	var mesh_script = load("res://scripts/terrain_mesh.gd")
	var nodes: Array = mesh_script.nodes_for(field, 3)
	field.set_mesh_nodes(nodes[0], nodes[1])
	set.add_field(field)
	_physics.terrain = set
	var body := CharacterBody3D.new()
	root.add_child(body)
	var pos: Vector3 = _physics.surface_position(0.0, 100.0, 0.0)
	var ground: float = _physics.ground_height_at(pos)
	_expect("地面の高さは 10 m 以上(斜面。角度 0 は中央)", ground >= 10.0, true)
	body.global_position = _physics.surface_position(0.0, 100.0, ground - 6.0)       # 地面の 6 m 下
	body.velocity = _physics.up_at(body.global_position) * -3.0                      # 地面へ向かう速度
	var grounded: bool = _physics.constrain_to_shell(body)
	_expect("地形の中へ置くと、地面の高さまで押し戻され、接地になる", grounded and absf(_physics.clearance_at(body.global_position)) < 0.01, true)
	body.global_position = _physics.surface_position(0.0, 100.0, ground + 5.0)
	var grounded_up: bool = _physics.constrain_to_shell(body)
	_expect("地面より 5 m 上なら動かない(接地でない)", (not grounded_up) and absf(_physics.clearance_at(body.global_position) - 5.0) < 0.01, true)
	# 描画メッシュの面と同じ高さ: 節の間の点で、surface_altitude は表の補間より低くならない
	var below := 0
	var rng := RandomNumberGenerator.new()
	rng.seed = 1
	for i in 2000:
		var ang := rng.randf_range(-29.0, 29.0)
		var ax := rng.randf_range(-14000.0, 14000.0)
		if field.surface_altitude(ang, ax) < field.ground_altitude(ang, ax) - 1e-4:
			below += 1
	_expect("surface_altitude は、判定の表の補間より低くならない(2000 点)", below, 0)
	_physics.terrain = null
	body.global_position = _physics.surface_position(0.0, 100.0, -3.0)
	_physics.constrain_to_shell(body)
	_expect("地形が無ければ(null)、今までどおり内壁(高度 0)", absf(_physics.altitude_at(body.global_position)) < 0.01, true)
	body.queue_free()


## 崖(ほぼ垂直の段差)は、登らず、壁として止める。ゆるい段差(1 m)は登る。物理でなく移動(離れた位置)なら、地面へ登る。
func _test_cliff() -> void:
	print("\n[崖]")
	var n_ax := 60
	var n_an := 120                                              # 角度 0.5° ごと(約 26 m)
	var heights := PackedFloat32Array()
	var flags := PackedByteArray()
	heights.resize(n_ax * n_an)
	flags.resize(n_ax * n_an)
	for i in n_ax:
		for j in n_an:
			heights[i * n_an + j] = 120.0 if j >= 60 else 0.0       # 角度の中央(0°)に、高さ 120 m の崖。スピンワード側が高い
			flags[i * n_an + j] = FieldScript.FLAG_COVERED
	var f = FieldScript.new()
	f.set_arrays(0, n_ax, n_an, heights, flags)
	var nodes: Array = load("res://scripts/terrain_mesh.gd").nodes_for(f, 1)
	f.set_mesh_nodes(nodes[0], nodes[1])
	var set = SetScript.new()
	set.add_field(f)
	_physics.terrain = set
	var body := CharacterBody3D.new()
	root.add_child(body)
	var low: Vector3 = _physics.surface_position(-0.3, 100.0, 0.0)             # 崖の手前(低い側)の地面
	body.global_position = _physics.surface_position(-0.3, 100.0, -0.01)         # 地面に接している(0.01 m 食い込む)
	_expect("手前の地面(崖の前)では、接地する(地面の上に載る)", _physics.constrain_to_shell(body) and (body.global_position - low).length() < 0.05, true)
	low = body.global_position
	var up_low: Vector3 = _physics.up_at(low)
	var spin_low: Vector3 = _physics.spinward_at(low)
	body.velocity = spin_low * 5.0 + up_low * 2.0              # 崖へ向かう水平の速度 5 m/s と、上向きの速度 2 m/s
	var inside: Vector3 = _physics.surface_position(0.0, 100.0, 0.0)           # 崖の途中(約 15 m 先。地面は 60 m 高い)
	body.global_position = inside
	var blocked: bool = _physics.constrain_to_shell(body)
	_expect("崖(60 m の段差)へ 1 ステップ(15 m 進む)で入ると、登らず、前の位置へ戻される(壁)", blocked and (body.global_position - low).length() < 0.01, true)
	var v_up: float = body.velocity.dot(up_low)
	var v_h: Vector3 = body.velocity - up_low * v_up
	_expect("水平の速度は 0 になる(止まる)。上下の速度は残る(壁沿いに落ちる・上がる)", v_h.length() < 1e-4 and absf(v_up - 2.0) < 0.01, true)
	# ゆるい段差: 低い側の隣の列(高さ 1 m)へ
	var body2 := CharacterBody3D.new()
	root.add_child(body2)
	body2.global_position = _physics.surface_position(-0.6, 100.0, 0.0)
	_physics.constrain_to_shell(body2)
	body2.global_position = _physics.surface_position(-0.55, 100.0, -1.0)       # 地面の 1 m 下(同じ低い側)
	_physics.constrain_to_shell(body2)
	_expect("ゆるい(1 m)食い込みは、地面の高さへ押し上げる(崖ではない)", absf(_physics.clearance_at(body2.global_position)) < 0.02, true)
	# テレポート: 前の位置から 20 m を超えて離れていれば、戻さず地面へ登る
	var body3 := CharacterBody3D.new()
	root.add_child(body3)
	body3.global_position = _physics.surface_position(-0.6, 100.0, 0.0)
	_physics.constrain_to_shell(body3)
	body3.global_position = _physics.surface_position(0.3, 5000.0, 0.0)           # 遠い、崖の向こう側(120 m の地面の中)
	_physics.constrain_to_shell(body3)
	_expect("離れた位置(テレポート)は、戻さず、地面の高さ(120 m)へ登る", absf(_physics.clearance_at(body3.global_position)) < 0.02 and _physics.altitude_at(body3.global_position) > 100.0, true)
	for b in [body, body2, body3]:
		b.queue_free()
	_physics.terrain = null


## 斜面の傾きごとに、ロボットの 1 ステップ(0.067 m = 4 m/s)・ビークルの 1 ステップ(0.5 m)で進んだとき、止まるか登るか。
## 地面の傾き 1.7(約 60°)を超えたら、速さに依らず止まる。1.0 以下は登る。
func _test_slopes() -> void:
	print("\n[斜面の傾きと止まる・登る]")
	var n_ax := 60
	var n_an := 120                                              # 角度 0.5° ごと(約 26.18 m)
	for slope in [1.0, 1.5, 2.0, 4.0, 7.0]:
		var heights := PackedFloat32Array()
		var flags := PackedByteArray()
		heights.resize(n_ax * n_an)
		flags.resize(n_ax * n_an)
		for i in n_ax:
			for j in n_an:
				heights[i * n_an + j] = 10.0 + float(slope) * 26.18 * float(j)       # 角度方向に、傾き slope の斜面(線形)
				flags[i * n_an + j] = FieldScript.FLAG_COVERED
		var f = FieldScript.new()
		f.set_arrays(0, n_ax, n_an, heights, flags)
		var nodes: Array = load("res://scripts/terrain_mesh.gd").nodes_for(f, 1)
		f.set_mesh_nodes(nodes[0], nodes[1])
		var set = SetScript.new()
		set.add_field(f)
		_physics.terrain = set
		for step_m in [0.067, 0.5]:
			var body := CharacterBody3D.new()
			root.add_child(body)
			var deg_a := -29.0                                                    # 斜面の下の端の近く(高さが半径を超えないように)
			body.global_position = _physics.surface_position(deg_a, 100.0, _physics.ground_height_at(_physics.surface_position(deg_a, 100.0)) - 0.001)
			_physics.constrain_to_shell(body)                                       # 斜面の上に載せる(前の位置を覚える)
			var before := body.global_position
			# 斜面の上り方向(角度が増える向き)へ step_m 進む。高さは変えない(地面が持ち上がる)
			var alt: float = _physics.altitude_at(before)
			body.global_position = _physics.surface_position(deg_a + rad_to_deg(step_m / 3000.0), 100.0, alt)
			_physics.constrain_to_shell(body)
			var moved: float = (body.global_position - before).length()
			var blocked: bool = moved < step_m * 0.5                                 # 戻された(ほぼ動いていない)
			var want_blocked: bool = slope > 1.7
			_expect("傾き %.1f(%.0f°)・1 ステップ %.3f m: %s" % [slope, rad_to_deg(atan(slope)), step_m, "止まる" if want_blocked else "登る"], blocked, want_blocked)
			body.queue_free()
	_physics.terrain = null


func _test_user_data() -> void:
	print("\n[利用者の地形(奥多摩)]")
	var set = SetScript.new()
	if not set.load_base("user://terrain", PackedStringArray(["okutama"])):
		print("利用者の地形が無いので、飛ばす")
		return
	var field = set.field_for_sector(2)
	var mesh_script = load("res://scripts/terrain_mesh.gd")
	var step := 3
	var nodes: Array = mesh_script.nodes_for(field, step)
	field.set_mesh_nodes(nodes[0], nodes[1])
	var mesh: ArrayMesh = mesh_script.build(field, step, func(_d: float, _a: float) -> Color: return Color.WHITE)
	var arrays := mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var ap: PackedFloat32Array = nodes[0][1]
	var cp: PackedFloat32Array = nodes[1][1]
	var n_ax := ap.size()
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261105
	var radius: float = _physics.RADIUS
	var sunk := 0
	var checked := 0
	var worst := 0.0
	for i in 6000:
		var rel := rng.randf_range(0.5, field.sector_degrees - 0.5)
		var axial := rng.randf_range(-field.length_m * 0.5 + 50.0, field.length_m * 0.5 - 50.0)
		var b := _seg(ap, axial + field.length_m * 0.5)
		var a := _seg(cp, rel)
		var v0 := a * n_ax + b
		var ang := deg_to_rad(field.center_deg() + rel - field.sector_degrees * 0.5)
		var dir := Vector3(0.0, -sin(ang), -cos(ang))
		var origin := Vector3(axial, 0.0, 0.0)
		var hit_alt := NAN
		for t in [[v0, v0 + 1, v0 + n_ax], [v0 + 1, v0 + n_ax + 1, v0 + n_ax]]:
			var hit = Geometry3D.ray_intersects_triangle(origin, dir, vertices[t[0]], vertices[t[1]], vertices[t[2]])
			if hit != null:
				hit_alt = radius - (hit as Vector3 - origin).length()
				break
		if is_nan(hit_alt):
			continue
		checked += 1
		var s: float = field.surface_altitude(field.center_deg() + rel - field.sector_degrees * 0.5, axial)
		worst = maxf(worst, hit_alt - s)
		if s < hit_alt - 0.05:
			sunk += 1
			if sunk <= 3:
				print("   潜り: rel=%.4f axial=%.2f 面=%.3f surface=%.3f 表=%.3f 節(軸 %d・角度 %d)" % [rel, axial, hit_alt, s, field.ground_altitude(field.center_deg() + rel - field.sector_degrees * 0.5, axial), b, a])
	_expect("%d 点の標本で、見えるメッシュの面より 5 cm 以上潜る点が 0(最大の潜り %.3f m)" % [checked, worst], sunk, 0)
	_expect("標本が十分ある", checked > 5000, true)


func _seg(pos_arr: PackedFloat32Array, pos: float) -> int:
	var lo := 0
	var hi := pos_arr.size() - 1
	while hi - lo > 1:
		var mid := (lo + hi) / 2
		if pos_arr[mid] <= pos:
			lo = mid
		else:
			hi = mid
	return lo
