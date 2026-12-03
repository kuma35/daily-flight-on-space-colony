extends Node
## Android: turns specular off on every BaseMaterial3D in the scene tree.
##
## JP: Android(SH-54D の Adreno 710・Mobile レンダラー)では、鏡面反射の計算が化けることがある(2026-12-03):
## 空港の舗装が真っ黒、採光窓と端の壁が高速に白く光る(切れかけの蛍光灯のよう)、黒い四角が飛んで見える。
## 物体ごとに探して直す代わりに、Android では、すべての材質の鏡面反射を切る(見た目は、艶・照り返しが無くなるだけ)。
## 木に足されたノード(場面の切り替え・あとから作る建物や機体)も、足された直後(次のフレームの前)に直す。
## ShaderMaterial(自作のシェーダー)は対象外。PC では使わない(`tools/android/flight_stats.gd` が root に置く)。

## 直した材質(同じ材質を何度も見ない)
var _seen := {}


func _ready() -> void:
	get_tree().node_added.connect(_on_node_added)
	_fix_tree(get_tree().root)


func _on_node_added(node: Node) -> void:
	if node is GeometryInstance3D:
		_fix_node.call_deferred(node)          # 足した側が、add_child のあとで mesh・材質を入れることが多いので、少し待つ


func _fix_tree(node: Node) -> void:
	if node is GeometryInstance3D:
		_fix_node(node)
	for c in node.get_children():
		_fix_tree(c)


func _fix_node(node) -> void:          # 型なし: deferred の前に free されたとき、型の検査より先に is_instance_valid で弾く
	if not is_instance_valid(node):
		return
	var g := node as GeometryInstance3D
	_fix_material(g.material_override)
	_fix_material(g.material_overlay)
	var mesh: Mesh = null
	if g is MeshInstance3D:
		var mi := g as MeshInstance3D
		mesh = mi.mesh
		for i in mi.get_surface_override_material_count():
			_fix_material(mi.get_surface_override_material(i))
	elif g is MultiMeshInstance3D and (g as MultiMeshInstance3D).multimesh != null:
		mesh = (g as MultiMeshInstance3D).multimesh.mesh
	if mesh != null:
		for i in mesh.get_surface_count():
			_fix_material(mesh.surface_get_material(i))


func _fix_material(m: Material) -> void:
	if m == null or _seen.has(m.get_instance_id()):
		return
	_seen[m.get_instance_id()] = true
	if m is BaseMaterial3D:
		(m as BaseMaterial3D).specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	_fix_material(m.next_pass)
