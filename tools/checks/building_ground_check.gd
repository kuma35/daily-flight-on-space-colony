extends SceneTree
const Collision = preload("res://scripts/colony_collision.gd")
## JP: 建物の屋根がロボット・ビークルの地面になることの検査(headless)。
##
##   godot4 --headless --path . --script res://tools/checks/building_ground_check.gd
##
##  1. 合成の建物 1 棟: 屋根の高さ、足跡の外は 0、複数棟は高いほう
##  2. 壁にぶつかると止まる(崖と同じ扱い)。屋根の上では載る。縁から出ると落ちる(屋根の高さではなくなる)
## `class_name` は `--script` では認識されないので preload を使う。

const GroundScript = preload("res://scripts/building_ground.gd")

var _failed := 0
var _physics: Node


func _initialize() -> void:
	_physics = root.get_node("ColonyPhysics")


func _process(_delta: float) -> bool:
	_test_roof()
	_test_wall_and_roof()
	_test_real_data()
	_physics.buildings = null
	print("建物の屋根の地面チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)
	return true


func _expect(label: String, got, want) -> void:
	var ok: bool = got == want
	if not ok:
		_failed += 1
	print("%s %s%s" % ["OK " if ok else "NG ", label, "" if ok else "  (got %s, want %s)" % [str(got), str(want)]])


## 角度 deg・軸方向 axial の床に立つ、幅 w・奥行き d・高さ h の建物を足す(幅はスピンワード側、奥行きは軸方向)。
func _add_building(ground, deg: float, axial: float, w: float, d: float, h: float) -> void:
	var base: Vector3 = _physics.surface_position(deg, axial, 0.0)
	var up: Vector3 = _physics.up_at(base)
	var right: Vector3 = _physics.spinward_at(base)
	ground.add(base, up, right, w, d, h)




## 利用者の地形の建物(user://terrain/*/buildings.f32)があれば、colony.tscn が屋根を登録し、全棟の屋根の高さが建物の高さ以上であること。
func _test_real_data() -> void:
	print("\n[実データ(colony.tscn)]")
	if not FileAccess.file_exists("user://terrain/kurashiki/buildings.f32") and not FileAccess.file_exists("user://terrain/okutama/buildings.f32"):
		print("  (利用者の建物データが無いので省略)")
		return
	_physics.buildings = null
	var _scene: Node = load("res://scenes/colony.tscn").instantiate()
	root.add_child(_scene)
	var props = _scene.get_node("ColonyProps")
	_expect("ColonyPhysics.buildings に登録された", _physics.buildings != null, true)
	if _physics.buildings == null:
		return
	var g = _physics.buildings
	# LOD2 の衝突判定を分割した建物は、判定の枠(裾の箱を含む)と屋根の地面の箱の数が違う。元の建物の数(分割の枠を除いた数)は、同じ
	var flight_extra := 0
	var ground_extra := 0
	for ci in props._slots:
		flight_extra += (props._slots[ci].c as Array).size()
		ground_extra += (props._slots[ci].g as Array).size()
	_expect("棟数(分割の枠を除く)が判定の箱(F-16)の数と同じ", g.count() - ground_extra, props.colliders.size() / Collision.STRIDE - flight_extra)
	var bad := 0
	for i in range(0, g.count(), 7):
		var o: int = i * Collision.STRIDE
		var up := Vector3(g.boxes[o + 3], g.boxes[o + 4], g.boxes[o + 5])
		var mid := Vector3(g.boxes[o], g.boxes[o + 1], g.boxes[o + 2]) + up * 0.5
		if g.roof_altitude_at(mid) < g.boxes[o + 11] - 0.1 and g.roof_altitude_at(mid) < _physics.ground_height_at(mid) - 0.1:
			bad += 1
	_expect("屋根の高さは建物の高さ未満にならない(標本)", bad, 0)
	root.remove_child(_scene)
	_scene.free()
	_expect("場面を出ると登録が外れる", _physics.buildings, null)


func _test_roof() -> void:
	print("[屋根の高さ]")
	var g = GroundScript.new()
	_add_building(g, 0.0, 100.0, 40.0, 30.0, 25.0)
	_add_building(g, 0.0, 100.0, 10.0, 10.0, 60.0)             # 同じ場所の高い塔
	_expect("棟の数", g.count(), 2)
	var inside: Vector3 = _physics.surface_position(0.0, 110.0, 0.0)
	var tower: Vector3 = _physics.surface_position(0.0, 100.0, 0.0)
	var outside: Vector3 = _physics.surface_position(0.0, 200.0, 0.0)
	_expect("足跡の中は屋根の高さ(25 m)", absf(g.roof_altitude_at(inside) - 25.0) < 0.05, true)
	_expect("塔の足跡は高いほう(60 m)", absf(g.roof_altitude_at(tower) - 60.0) < 0.05, true)
	_expect("足跡の外は 0", g.roof_altitude_at(outside), 0.0)
	_physics.buildings = g
	_expect("ground_height_at が屋根を返す", absf(_physics.ground_height_at(inside) - 25.0) < 0.05, true)
	_physics.buildings = null
	_expect("登録しなければ 0(今までどおり)", _physics.ground_height_at(inside), 0.0)


func _test_wall_and_roof() -> void:
	print("\n[壁と屋根の上]")
	var g = GroundScript.new()
	_add_building(g, 0.0, 100.0, 40.0, 30.0, 25.0)             # 軸方向 85〜115 m、幅 ±20 m
	_physics.buildings = g
	var body := CharacterBody3D.new()
	root.add_child(body)
	body.global_position = _physics.surface_position(0.0, 84.5, 0.5)                       # 地面の少し上(前の位置が記録される)
	_expect("建物の手前の空中では、何もしない", _physics.constrain_to_shell(body), false)
	body.global_position = _physics.surface_position(0.0, 84.5, -0.01)
	_physics.constrain_to_shell(body)                                                       # 地面に載る
	var prev: Vector3 = body.global_position
	body.velocity = Vector3(5.0, 0.0, 0.0)
	body.global_position = _physics.surface_position(0.0, 85.5, 0.0)                       # 壁の中へ 1 ステップ(1 m)
	var blocked: bool = _physics.constrain_to_shell(body)
	_expect("壁に入ると前の位置へ戻される(突き抜けない)", (body.global_position - prev).length() < 0.01, true)
	_expect("前の位置は地面なので、接地のまま", blocked, true)
	# 屋根の上: 上から降りる(ビークルが屋根に着陸)
	var body2 := CharacterBody3D.new()
	root.add_child(body2)
	body2.global_position = _physics.surface_position(0.0, 100.0, 40.0)
	_physics.constrain_to_shell(body2)
	body2.global_position = _physics.surface_position(0.0, 100.0, 24.0)                    # 屋根(25 m)の 1 m 下に食い込む
	_physics.constrain_to_shell(body2)
	_expect("屋根の上に載る(屋根の高さ 25 m)", absf(_physics.clearance_at(body2.global_position)) < 0.05, true)
	# 屋根の上を歩く: 屋根の端まで進むと、縁から出て、地面の高さ(落ちる)になる
	var edge: Vector3 = _physics.surface_position(0.0, 120.0, 25.0)
	_expect("縁の外は屋根の高さではない(0)", _physics.ground_height_at(edge), 0.0)
	var roof_pos: Vector3 = body2.global_position
	body2.global_position = roof_pos + _physics.spinward_at(roof_pos) * 0.5
	_physics.constrain_to_shell(body2)
	_expect("屋根の上を水平に動いても載ったまま(崖ではない)", absf(_physics.clearance_at(body2.global_position)) < 0.05, true)
