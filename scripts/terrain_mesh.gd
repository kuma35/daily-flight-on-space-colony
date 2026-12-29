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
## 空港の敷地から、穴の縁を内側へ引っ込める量(m)。芝の端(敷地の縁)より内側に穴を収め、すき間を作らない。
const AIRPORT_HOLE_INSET := 1.0


## 地形 field のメッシュの節(軸方向・角度)を、build() と同じ規則で返す(歩行の地面の判定に、見える面と同じ節を使うため)。
static func nodes_for(field, step: int) -> Array:
	step = maxi(step, 1)
	return [_nodes(field.axial_cells, field.length_m, step, _seam_cells(field), _end_drop(field)), _nodes(field.angle_cells, field.sector_degrees, step)]


## 軸方向または角度のノード(頂点を置く位置)を作る。cells = セルの数、span = 全体の幅、step = 間引き。
## 返す: [セルの番号の配列, 位置(span の中での 0〜span)の配列]。両端は、縁ちょうど(位置 0 と span)。
## extra = 必ずノードを置くセルの番号(片のつなぎ目の両側など。高さが飛ぶ所を、衝突の表と同じ 1 セルの幅の崖にするため)。
## end_cells = true なら、両端のセルの中心にも節を置く(端の 1 行を落とした陸で、衝突の表と同じ位置から立ち上げる)。
static func _nodes(cells: int, span: float, step: int, extra := PackedInt32Array(), end_cells := false) -> Array:
	var ids := PackedInt32Array()
	var i := step / 2
	while i < cells - 1:
		if i > 0:
			ids.append(i)
		i += step
	for e in extra:
		if e > 0 and e < cells - 1 and not (e in ids):
			ids.append(e)
	ids.sort()
	var idx := PackedInt32Array()
	var pos := PackedFloat32Array()
	var cell := span / float(cells)
	idx.append(0)
	pos.append(0.0)
	if end_cells:
		idx.append(0)
		pos.append(0.5 * cell)
	for k in ids:
		idx.append(k)
		pos.append((float(k) + 0.5) * cell)
	if end_cells:
		idx.append(cells - 1)
		pos.append(span - 0.5 * cell)
	idx.append(cells - 1)
	pos.append(span)
	return [idx, pos]


## 端の 1 行を 0 にした陸か(道具の drop_ends が meta に書く)。
static func _end_drop(field) -> bool:
	return field.meta.get("end_drop", false) == true


## 片のつなぎ目(strip_pieces.py の帯: meta の pieces)の両側のセルの番号。片の数 n で、軸方向を n 等分した境(高さが飛ぶ所)。
static func _seam_cells(field) -> PackedInt32Array:
	var out := PackedInt32Array()
	if _end_drop(field):                                    # 端の隣の行にも節を置き、衝突の表と同じ幅で落とす
		out.append(1)
		out.append(field.axial_cells - 2)
	var segments = field.meta.get("segments", [])
	if segments is Array and segments.size() > 1:        # 区間つきの帯(strip_segments.py): 区間の終わりの行が境(長さは不揃い)
		for k in range(0, segments.size() - 1):
			var g = segments[k]
			if not (g is Dictionary):
				continue
			var end_m: float = float(g.get("a_start_m", 0.0)) + float(g.get("length_m", 0.0))
			var b2: int = int(round(end_m / field.length_m * field.axial_cells))
			if b2 > 0 and b2 < field.axial_cells:
				out.append(b2 - 1)
				out.append(b2)
		return out
	var pieces = field.meta.get("pieces", [])
	if pieces is Array and pieces.size() > 1:
		for k in range(1, pieces.size()):
			var b: int = field.axial_cells * k / pieces.size()
			out.append(b - 1)
			out.append(b)
	return out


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
	var ax: Array = _nodes(field.axial_cells, field.length_m, step, _seam_cells(field), _end_drop(field))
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
	var uvs := PackedVector2Array()                    # 航空写真のテクスチャ(photo.webp)の位置。横 = 軸方向、縦 = 角度
	vertices.resize(n_ax * n_an)
	colors.resize(n_ax * n_an)
	uvs.resize(n_ax * n_an)
	for a in n_an:
		var deg: float = center - half_deg + cp[a]
		for b in n_ax:
			var axial: float = -half_len + ap[b]
			var cell: int = ai[b] * field.angle_cells + ci[a]
			var h: float = field.heights[cell]
			var f: int = field.flags[cell]
			var v := a * n_ax + b
			vertices[v] = ColonyPhysics.surface_position(deg, axial, h)
			uvs[v] = Vector2(ap[b] / field.length_m, cp[a] / field.sector_degrees)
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

	# JP: 空港の敷地の内側のセルは、張らない。空港の舗装・芝(地面から 0.15 m 以上浮かせた面)と、ほぼ同じ高さの面が重なって、
	# 遠く・深度の精度が低い GPU で、ちらついて空港が地形に紛れるため(2026-11-29。lite の `--compat`)。
	# 敷地は、高さ 0 の平らな所だけに置ける(`check_site`)ので、穴の下の地面の高さは変わらない(衝突は高さの表から引く)。
	var airport = field.airport
	var in_hole := PackedByteArray()
	in_hole.resize(n_ax * n_an)
	if airport != null:
		for a in n_an:
			var deg: float = center - half_deg + cp[a]
			for b in n_ax:
				in_hole[a * n_ax + b] = 1 if airport.contains(deg, -half_len + ap[b], -AIRPORT_HOLE_INSET) else 0
	var indices := PackedInt32Array()
	indices.resize((n_an - 1) * (n_ax - 1) * 6)
	var k := 0
	for a in n_an - 1:
		for b in n_ax - 1:
			var v0 := a * n_ax + b
			if in_hole[v0] == 1 and in_hole[v0 + 1] == 1 and in_hole[v0 + n_ax] == 1 and in_hole[v0 + n_ax + 1] == 1:
				# 十字の内側の角(へこみ)をまたぐ升は、穴にしない: 4 隅が別の帯にあっても、中心が敷地の外なら張る
				if airport.contains(center - half_deg + (cp[a] + cp[a + 1]) * 0.5, -half_len + (ap[b] + ap[b + 1]) * 0.5, -AIRPORT_HOLE_INSET):
					continue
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
	indices.resize(k)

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
			uvs.append(uvs[top])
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
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
