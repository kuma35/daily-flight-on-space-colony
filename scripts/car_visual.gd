extends RefCounted
## Appearance of a car loaded from user://models/<name>/, with the four wheels cut out of the mesh.
##
## JP: ビークルの種類の外観(`user://models/<名前>/`。リポジトリに入れない)。`rig.json` の `yaw_deg`(機首を -Z に向ける回転)と
## `length_m`(全長)に合わせ、原点を 4 輪の中央の地面に置く。車輪は別部品でなくてもよい: 頂点を共有しない塊のうち、
## 一番下に届き、横から見て丸く、幅が直径より小さい 4 つを車輪とする(4 つでなければ、車輪は動かさず車体に含める)。
## モデルに無いものを足す(user 指示 2026-12-26): 車体の底(下が開いているモデル)、ホイールの裏板(すき間から向こうが
## 見える)。
## `class_name` は付けない。

const Visual = preload("res://scripts/aircraft_visual.gd")


static func available(name: String) -> bool:
	var dir := Visual.model_dir(name)
	return dir != "" and Visual._model_file(dir) != ""


## 読めなければ {}。戻り値: {"node": Node3D, "wheels": [{"steer", "spin", "front"}], "radius": 車輪の半径(m)}。
static func create(name: String) -> Dictionary:
	if not available(name):
		return {}
	var dir := Visual.model_dir(name)
	var model := Visual._load_glb(Visual._model_file(dir))
	if model == null:
		return {}
	var rig := {}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("rig.json")))
	if parsed is Dictionary:
		rig = parsed
	var turn := Transform3D(Basis(Vector3.UP, deg_to_rad(float(rig.get("yaw_deg", 0.0)))), Vector3.ZERO)
	var parts: Array = []                            # 塊ごと: {"mesh", "xf", "surface", "indices", "box"}
	for node in model.find_children("*", "MeshInstance3D", true, false):
		var inst := node as MeshInstance3D
		var xf := inst.transform
		var parent := inst.get_parent()
		while parent != null and parent != model:
			if parent is Node3D:
				xf = (parent as Node3D).transform * xf
			parent = parent.get_parent()
		xf = turn * model.transform * xf
		for s in inst.mesh.get_surface_count():
			_split(parts, inst.mesh, s, xf)
	model.free()
	if parts.is_empty():
		return {}
	var all: AABB = parts[0]["box"]
	for part in parts:
		all = all.merge(part["box"])
	var wheels := parts.filter(func(part: Dictionary) -> bool:
		var b: AABB = part["box"]
		return (b.position.y - all.position.y < all.size.y * 0.05 and b.size.y > all.size.y * 0.2
			and absf(b.size.y - b.size.z) < b.size.y * 0.15 and b.size.x < b.size.y * 0.8))
	if wheels.size() != 4:
		push_warning("車輪を 4 つ見つけられない(%d 個): %s" % [wheels.size(), name])
		wheels = []
	var centre := all.get_center()
	if not wheels.is_empty():
		centre = Vector3.ZERO
		for wheel in wheels:
			centre += (wheel["box"] as AABB).get_center() / 4.0
	var k := float(rig.get("length_m", all.size.z)) / all.size.z
	var fit := Transform3D(Basis.from_scale(Vector3.ONE * k), -Vector3(centre.x, all.position.y, centre.z) * k)

	var out := {"node": Node3D.new(), "wheels": [], "radius": 0.3}
	var body_part: Dictionary = {}                                # 一番大きい塊 = 車体(底を張る)
	for part in parts:
		if not wheels.has(part) and (body_part.is_empty() or part["indices"].size() > body_part["indices"].size()):
			body_part = part
	for part in parts:
		var mesh := MeshInstance3D.new()
		mesh.mesh = _build(part)
		mesh.transform = fit * (part["xf"] as Transform3D)
		if not wheels.has(part):
			out["node"].add_child(mesh)
			if is_same(part, body_part):
				var floor_mesh := _floor(part, fit)
				if floor_mesh != null:
					out["node"].add_child(floor_mesh)
			continue
		var at: Vector3 = fit * (part["box"] as AABB).get_center()
		var steer := Node3D.new()
		steer.position = at
		var spin := Node3D.new()
		mesh.transform = Transform3D(Basis.IDENTITY, -at) * mesh.transform
		spin.add_child(mesh)
		steer.add_child(spin)
		out["node"].add_child(steer)
		var radius: float = (part["box"] as AABB).size.y * 0.5 * k
		spin.add_child(_backing(radius * 0.72))
		out["radius"] = radius
		out["wheels"].append({"steer": steer, "spin": spin, "front": at.z < 0.0})
	return out


static func _dark() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.06, 0.06, 0.07)
	mat.roughness = 0.9
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return mat


## ホイールの裏板(車軸の中央の、暗い円板。軸は左右 = X)。
static func _backing(radius: float) -> MeshInstance3D:
	var disc := CylinderMesh.new()
	disc.top_radius = radius
	disc.bottom_radius = radius
	disc.height = 0.01
	disc.radial_segments = 16
	disc.rings = 0
	var out := MeshInstance3D.new()
	out.mesh = disc
	out.material_override = _dark()
	out.rotation.z = PI * 0.5
	return out


## 車体の下の開いた縁(面が 1 つしか付かない辺の輪)を塞ぐ面。無ければ null。
static func _floor(part: Dictionary, fit: Transform3D) -> MeshInstance3D:
	var verts: PackedVector3Array = (part["mesh"] as Mesh).surface_get_arrays(part["surface"])[Mesh.ARRAY_VERTEX]
	var xf: Transform3D = fit * (part["xf"] as Transform3D)
	var list: Array = part["indices"]
	var points := {}                                              # まとめた位置 → 車の座標の点
	var edges := {}                                               # [a, b](位置の組)→ 使う面の数
	for t in range(0, list.size(), 3):
		var tri: Array = []
		for j in 3:
			var v: Vector3 = verts[list[t + j]]
			var key := v.snapped(Vector3.ONE * 1e-4)
			points[key] = xf * v
			tri.append(key)
		for j in 3:
			var a: Vector3 = tri[j]
			var b: Vector3 = tri[(j + 1) % 3]
			var edge := [a, b] if a < b else [b, a]
			edges[edge] = int(edges.get(edge, 0)) + 1
	var next := {}                                                # 開いた辺のつながり
	for edge: Array in edges:
		if edges[edge] == 1:
			next.get_or_add(edge[0], []).append(edge[1])
			next.get_or_add(edge[1], []).append(edge[0])
	var box: AABB = fit * (part["box"] as AABB)
	var faces := PackedVector3Array()
	var seen := {}
	for start in next:
		if seen.has(start):
			continue
		var loop: Array = []
		var at = start
		while at != null:
			seen[at] = true
			loop.append(points[at])
			var ahead = null
			for other in next[at]:
				if not seen.has(other):
					ahead = other
					break
			at = ahead
		if loop.size() < 8 or loop.any(func(p: Vector3) -> bool: return p.y > box.position.y + box.size.y * 0.35):
			continue                                              # 下のほうの大きい輪だけ
		var flat := PackedVector2Array()
		for p: Vector3 in loop:
			flat.append(Vector2(p.x, p.z))
		for i in Geometry2D.triangulate_polygon(flat):
			faces.append(loop[i])
	if faces.is_empty():
		return null
	var normals := PackedVector3Array()
	normals.resize(faces.size())
	normals.fill(Vector3.DOWN)
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = faces
	arrays[Mesh.ARRAY_NORMAL] = normals
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var out := MeshInstance3D.new()
	out.name = "Floor"
	out.mesh = mesh
	out.material_override = _dark()
	return out


## surface を、頂点の位置でつながった塊に分けて parts へ足す。
static func _split(parts: Array, mesh: Mesh, surface: int, xf: Transform3D) -> void:
	var arrays := mesh.surface_get_arrays(surface)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices := PackedInt32Array()
	if arrays[Mesh.ARRAY_INDEX] != null:
		indices = arrays[Mesh.ARRAY_INDEX]
	if indices.is_empty():
		indices = PackedInt32Array(range(verts.size()))
	var ids := {}                                    # 位置 → 番号(UV などで分かれた頂点を、同じ点にまとめる)
	var weld := PackedInt32Array()
	for v in verts:
		weld.append(ids.get_or_add(v.snapped(Vector3.ONE * 1e-4), ids.size()))
	var link := PackedInt32Array(range(ids.size()))
	for t in range(0, indices.size(), 3):
		var a := _root(link, weld[indices[t]])
		for j in [1, 2]:
			link[_root(link, weld[indices[t + j]])] = a
	var groups := {}
	for t in range(0, indices.size(), 3):
		var list: Array = groups.get_or_add(_root(link, weld[indices[t]]), [])
		list.append_array([indices[t], indices[t + 1], indices[t + 2]])
	for list: Array in groups.values():
		var box := AABB(xf * verts[list[0]], Vector3.ZERO)
		for i: int in list:
			box = box.expand(xf * verts[i])
		parts.append({"mesh": mesh, "surface": surface, "xf": xf, "indices": list, "box": box})


static func _root(link: PackedInt32Array, i: int) -> int:
	while link[i] != i:
		i = link[i]
	return i


## 塊だけの ArrayMesh(法線・UV などは元のまま)。
static func _build(part: Dictionary) -> ArrayMesh:
	var source: Mesh = part["mesh"]
	var arrays := source.surface_get_arrays(part["surface"])
	var count: int = (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	var remap := {}
	var indices := PackedInt32Array()
	for i: int in part["indices"]:
		indices.append(remap.get_or_add(i, remap.size()))
	var out: Array = []
	out.resize(Mesh.ARRAY_MAX)
	for kind in Mesh.ARRAY_MAX:
		if kind == Mesh.ARRAY_INDEX or arrays[kind] == null or arrays[kind].is_empty():
			continue
		var per: int = arrays[kind].size() / count                # 接線などは、1 頂点に複数の値
		var values = arrays[kind].duplicate()
		values.resize(remap.size() * per)
		for old: int in remap:
			for j in per:
				values[remap[old] * per + j] = arrays[kind][old * per + j]
		out[kind] = values
	out[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, out)
	mesh.surface_set_material(0, source.surface_get_material(part["surface"]))
	return mesh
