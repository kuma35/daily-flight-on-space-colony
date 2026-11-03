extends RefCounted
## Builds the mesh of one terrain sector from a TerrainField.
##
## JP: 高さの表(TerrainField)から、陸 1 枚ぶんのメッシュを作る。`colony_shell.gd` の平らな陸のメッシュと同じ並び・
## 向き(内側から見て表になる向き)に張るので、差し替えるだけで使える。
##   - 頂点は、セルの中心の値を、step セルおきに取る(step = 1 で 10 m 間隔)。セクタの縁(±30°)と軸方向の端(±15 km)には、
##     その縁ちょうどに頂点を置く(隣の採光窓のセクタ・端の壁と、すき間なくつなぐ)。
##   - 縁の高さが 0 でないときは、縁から高さ 0 まで垂直の面(スカート。両面)を下ろして、隣のセクタ・端の壁とのすき間をふさぐ。
##   - 地形のある範囲と、ない範囲(今の床)の境は、高さが 1 セルの間に変わるので、急な斜面になる(垂直の壁に近い)。
##   - 色は頂点カラー: 湖 = 青、川 = 水色、地形 = 高さで緑 → 茶 → 灰、地形なし = 今の床の色(flat_color)。
## 法線は、隣の頂点からの外積で出し、中心軸の側を向ける。
## `class_name` は付けない(`--script` の検査で認識されないため。使う側は preload する)。`ColonyPhysics`(Autoload)を使うので、
## 検査は `load()` で実行時に読む。

const Field = preload("res://scripts/terrain_field.gd")

const COLOR_LAKE := Color(0.17, 0.35, 0.66)
const COLOR_RIVER := Color(0.30, 0.55, 0.82)
## 高さの色の上限(m)。これ以上は同じ色。
const COLOR_HEIGHT_MAX := 700.0


## 軸方向または角度のノード(頂点を置く位置)を作る。cells = セルの数、span = 全体の幅、step = 間引き。
## 返す: [セルの番号の配列, 位置(span の中での 0〜span)の配列]。両端は、縁ちょうど(位置 0 と span)。
static func _nodes(cells: int, span: float, step: int) -> Array:
	var idx := PackedInt32Array()
	var pos := PackedFloat32Array()
	var cell := span / float(cells)
	idx.append(0)
	pos.append(0.0)
	var i := step / 2
	while i < cells - 1:
		if i > 0:
			idx.append(i)
			pos.append((float(i) + 0.5) * cell)
		i += step
	idx.append(cells - 1)
	pos.append(span)
	return [idx, pos]


static func _height_color(h: float) -> Color:
	var t := clampf(h / COLOR_HEIGHT_MAX, 0.0, 1.0)
	if t < 0.35:
		return Color(0.24, 0.50, 0.27).lerp(Color(0.58, 0.63, 0.31), t / 0.35)
	if t < 0.7:
		return Color(0.58, 0.63, 0.31).lerp(Color(0.51, 0.39, 0.27), (t - 0.35) / 0.35)
	return Color(0.51, 0.39, 0.27).lerp(Color(0.95, 0.95, 0.95), (t - 0.7) / 0.3)


## メッシュを作る。flat_color は、地形のない所の色を返す Callable(角度[度], 軸方向[m]) -> Color。
static func build(field, step: int, flat_color: Callable) -> ArrayMesh:
	step = maxi(step, 1)
	var ax: Array = _nodes(field.axial_cells, field.length_m, step)
	var an: Array = _nodes(field.angle_cells, field.sector_degrees, step)
	var ai: PackedInt32Array = ax[0]
	var ap: PackedFloat32Array = ax[1]
	var ci: PackedInt32Array = an[0]
	var cp: PackedFloat32Array = an[1]
	var n_ax := ai.size()
	var n_an := ci.size()
	var center: float = field.center_deg()
	var half_len: float = field.length_m * 0.5
	var half_deg: float = field.sector_degrees * 0.5

	var vertices := PackedVector3Array()
	var colors := PackedColorArray()
	vertices.resize(n_ax * n_an)
	colors.resize(n_ax * n_an)
	for a in n_an:
		var deg: float = center - half_deg + cp[a]
		for b in n_ax:
			var axial: float = -half_len + ap[b]
			var cell: int = ai[b] * field.angle_cells + ci[a]
			var h: float = field.heights[cell]
			var f: int = field.flags[cell]
			var v := a * n_ax + b
			vertices[v] = ColonyPhysics.surface_position(deg, axial, h)
			if f & Field.FLAG_LAKE:
				colors[v] = COLOR_LAKE
			elif f & Field.FLAG_RIVER:
				colors[v] = COLOR_RIVER
			elif f & Field.FLAG_COVERED:
				colors[v] = _height_color(h)
			else:
				colors[v] = flat_color.call(deg, axial)

	# 法線: 軸方向と角度方向の隣の頂点の差の外積。中心軸の側を向ける
	var normals := PackedVector3Array()
	normals.resize(n_ax * n_an)
	for a in n_an:
		var a0 := maxi(a - 1, 0)
		var a1 := mini(a + 1, n_an - 1)
		for b in n_ax:
			var b0 := maxi(b - 1, 0)
			var b1 := mini(b + 1, n_ax - 1)
			var t_axial := vertices[a * n_ax + b1] - vertices[a * n_ax + b0]
			var t_angle := vertices[a1 * n_ax + b] - vertices[a0 * n_ax + b]
			var n := t_angle.cross(t_axial)
			var v := a * n_ax + b
			var up := ColonyPhysics.up_at(vertices[v])
			if n.length_squared() < 1e-12:
				n = up
			n = n.normalized()
			normals[v] = n if n.dot(up) >= 0.0 else -n

	var indices := PackedInt32Array()
	indices.resize((n_an - 1) * (n_ax - 1) * 6)
	var k := 0
	for a in n_an - 1:
		for b in n_ax - 1:
			var v0 := a * n_ax + b
			var v1 := v0 + 1
			var v2 := v0 + n_ax
			var v3 := v2 + 1
			# JP: colony_shell.gd と同じ向き(内側から見て表)
			indices[k] = v0
			indices[k + 1] = v1
			indices[k + 2] = v2
			indices[k + 3] = v1
			indices[k + 4] = v3
			indices[k + 5] = v2
			k += 6

	# JP: スカート。セクタの縁(±30°)と軸方向の端(±15 km)は、隣の採光窓・端の壁が高さ 0 にあるので、縁の高さが 0 でないと
	# すき間が開く。縁の頂点から高さ 0 まで、垂直の面を下ろしてふさぐ(面の向きが決めにくいので、両面を張る)。
	var edges := []                                                    # 縁ごとの [頂点の番号, 角度, 軸方向] の列
	var e_lo := []
	var e_hi := []
	for b in n_ax:
		e_lo.append([b, center - half_deg + cp[0], -half_len + ap[b]])
		e_hi.append([(n_an - 1) * n_ax + b, center - half_deg + cp[n_an - 1], -half_len + ap[b]])
	edges.append(e_lo)
	edges.append(e_hi)
	var e_w := []
	var e_e := []
	for a in n_an:
		e_w.append([a * n_ax, center - half_deg + cp[a], -half_len + ap[0]])
		e_e.append([a * n_ax + n_ax - 1, center - half_deg + cp[a], -half_len + ap[n_ax - 1]])
	edges.append(e_w)
	edges.append(e_e)
	var extra_idx := PackedInt32Array()
	for edge in edges:
		var bottoms := PackedInt32Array()
		for node in edge:
			var top: int = node[0]
			vertices.append(ColonyPhysics.surface_position(node[1], node[2], 0.0))
			normals.append(ColonyPhysics.up_at(vertices[vertices.size() - 1]))
			colors.append(colors[top])
			bottoms.append(vertices.size() - 1)
		for seg in edge.size() - 1:
			var t0: int = edge[seg][0]
			var t1: int = edge[seg + 1][0]
			var b0 := bottoms[seg]
			var b1 := bottoms[seg + 1]
			extra_idx.append_array(PackedInt32Array([t0, t1, b0, t1, b1, b0, t0, b0, t1, t1, b0, b1]))
	indices.append_array(extra_idx)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
