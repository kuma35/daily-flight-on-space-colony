extends SceneTree
## JP: 屋外シーンの確認用の使い捨てスクリプト。
## 内壁にとどまるか、落下して着地するか、姿勢が上方向に揃うかを見る。

var _root_node: Node3D
var _player: CharacterBody3D
var _gs
var _cp
var _frames := 0


func _initialize() -> void:
	_root_node = load("res://scenes/colony.tscn").instantiate()
	root.add_child(_root_node)
	_player = _root_node.get_node("Player")
	_gs = root.get_node("GravityState")
	_cp = root.get_node("ColonyPhysics")



func _inspect() -> void:
	print("重力ソース = %s (1 = COLONY)" % _gs.source)

	var shell := _root_node.get_node("ColonyShell")
	var tris := 0
	var verts := 0
	for child in shell.get_children():
		if child is MeshInstance3D:
			var mesh: ArrayMesh = child.mesh
			var arrays := mesh.surface_get_arrays(0)
			verts += arrays[Mesh.ARRAY_VERTEX].size()
			tris += arrays[Mesh.ARRAY_INDEX].size() / 3
			var aabb := mesh.get_aabb()
			print("  %-8s 頂点%6d  AABB size=%s" % [child.name, arrays[Mesh.ARRAY_VERTEX].size(), aabb.size])
		elif child is MultiMeshInstance3D:
			print("  %-8s インスタンス %d" % [child.name, child.multimesh.instance_count])
	print("内壁 合計 頂点%d 三角形%d" % [verts, tris])


func _physics_process(_delta: float) -> bool:
	_frames += 1
	if _frames == 5:
		_inspect()
	elif _frames == 30:
		_report("[1] 開始位置で静止")
	elif _frames == 31:
		# JP: 高度500mから落とす。1G弱なので着地まで約10秒 = 600フレーム。
		# 居住区(軸方向 ±1000m)の外へずらす。建物の屋根に載ると高度が 0 にならないため。
		_player.global_position = _cp.surface_position(0.0, 3000.0, 500.0)
		_player.velocity = Vector3.ZERO
		print("\n高度500m(x=3000、建物のない場所)へ移動 → 落下させる")
	elif _frames == 700:
		_report("[2] 落下後")
	elif _frames == 701:
		_player.global_position = _cp.surface_position(120.0, 8000.0, 0.0)
		_player.velocity = Vector3.ZERO
		print("\n陸地Bの θ=120度 / x=8000m へ移動")
	elif _frames == 760:
		_report("[3] 別セクタ")
	elif _frames == 761:
		# JP: 軸方向の端の外へ押し出して、止められるか見る。
		_player.global_position = _cp.surface_position(0.0, 20000.0, 0.0)
	elif _frames == 800:
		print("\n[4] 端の外(x=20000)へ置いた → x=%.1f (期待 17999.0 = 半球の奥の手前)" % _player.global_position.x)
		quit()
	return false


func _report(label: String) -> void:
	var pos: Vector3 = _player.global_position
	var up: Vector3 = _cp.up_at(pos)
	var body_up: Vector3 = _player.global_transform.basis.y
	print("%s r=%.3f (期待 3000.000) 高度=%.3f 接地=%s" % [
		label, _cp.radius_at(pos), _cp.altitude_at(pos), _player.on_ground])
	print("     上方向と機体Y軸のずれ = %.4f 度  体感重力 %.2f G" % [
		rad_to_deg(body_up.angle_to(up)), _cp.felt_gravity(pos, _player.velocity)])
