extends RefCounted
## Wireframe of the colony cylinder (unused part; the Outside camera was removed).
##
## JP: 円筒のワイヤーフレーム(使っていない部品。遠景カメラ OUTSIDE は 2026-12-10 に削除。将来コロニーの外を作るときに使う。SPECS/removed-features.md)。リング(軸方向 RING_STEP_M ごと)と縦線(角度 LINE_STEP_DEG ごと。
## 区画の境界は明るい色)を、頂点色つきの線(PRIMITIVE_LINES)で 1 つの Mesh にする。床の座標(コロニーの座標)で作る。

const RING_STEP_M := 1500.0
const LINE_STEP_DEG := 15.0
const SECTOR_DEG := 60.0
const SEGMENTS := 72
const COLOR_RING := Color(0.35, 0.62, 1.0, 0.9)
const COLOR_LINE := Color(0.30, 0.52, 0.85, 0.7)
const COLOR_SECTOR := Color(1.0, 0.82, 0.25, 1.0)


## 線の頂点(2 点ずつ)と色。検査のため、メッシュと分けてある。{"verts": PackedVector3Array, "colors": PackedColorArray}
static func lines(radius: float, length: float) -> Dictionary:
	var v := PackedVector3Array()
	var c := PackedColorArray()
	var half := length * 0.5
	var rings := int(round(length / RING_STEP_M))
	for i in rings + 1:
		var x := -half + length * float(i) / float(rings)
		var end := i == 0 or i == rings
		for s in SEGMENTS:
			var a0 := TAU * float(s) / SEGMENTS
			var a1 := TAU * float(s + 1) / SEGMENTS
			v.append(Vector3(x, -sin(a0) * radius, -cos(a0) * radius))
			v.append(Vector3(x, -sin(a1) * radius, -cos(a1) * radius))
			var col := COLOR_SECTOR if end else COLOR_RING
			c.append(col)
			c.append(col)
	var n_lines := int(round(360.0 / LINE_STEP_DEG))
	for k in n_lines:
		var deg := float(k) * LINE_STEP_DEG
		var a := deg_to_rad(deg)
		var boundary := is_zero_approx(fposmod(deg, SECTOR_DEG))
		v.append(Vector3(-half, -sin(a) * radius, -cos(a) * radius))
		v.append(Vector3(half, -sin(a) * radius, -cos(a) * radius))
		c.append(COLOR_SECTOR if boundary else COLOR_LINE)
		c.append(COLOR_SECTOR if boundary else COLOR_LINE)
	return {"verts": v, "colors": c}


## ワイヤーフレームの MeshInstance3D(影を落とさない・光に依らない)。
static func make(radius: float, length: float) -> MeshInstance3D:
	var d := lines(radius, length)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = d["verts"]
	arrays[Mesh.ARRAY_COLOR] = d["colors"]
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mesh.surface_set_material(0, mat)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.custom_aabb = AABB(Vector3(-length, -radius * 2.0, -radius * 2.0), Vector3(length * 2.0, radius * 4.0, radius * 4.0))
	mi.visible = false
	return mi
