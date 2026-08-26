extends SceneTree
## JP: 屋外シーンの描画物の量を数える。
## godot4 --headless --script res://tools/checks/scene_stats.gd --path .

var _frames := 0


func _initialize() -> void:
	root.add_child(load("res://scenes/colony.tscn").instantiate())


func _physics_process(_delta: float) -> bool:
	_frames += 1
	if _frames < 5:
		return false

	var meshes := 0
	var multimesh_nodes := 0
	var multimesh_instances := 0
	var bodies := 0
	var triangles := 0
	var collision_shapes := 0

	for node in root.find_children("*", "", true, false):
		if node is MultiMeshInstance3D:
			multimesh_nodes += 1
			multimesh_instances += node.multimesh.instance_count
		elif node is MeshInstance3D:
			meshes += 1
			triangles += _triangles(node.mesh)
		elif node is StaticBody3D:
			bodies += 1
		elif node is CollisionShape3D:
			collision_shapes += 1

	print("屋外シーンの規模")
	print("  MeshInstance3D       %4d 個  (三角形 %d)" % [meshes, triangles])
	print("  MultiMeshInstance3D  %4d 個  (インスタンス %d)" % [
		multimesh_nodes, multimesh_instances])
	print("  StaticBody3D         %4d 個" % bodies)
	print("  CollisionShape3D     %4d 個" % collision_shapes)
	print("  描画呼び出しの目安    %4d" % (meshes + multimesh_nodes))
	quit()
	return false


func _triangles(mesh: Mesh) -> int:
	if mesh == null:
		return 0
	var total := 0
	for surface in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(surface)
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		if indices.size() > 0:
			total += indices.size() / 3
		else:
			total += arrays[Mesh.ARRAY_VERTEX].size() / 3
	return total
