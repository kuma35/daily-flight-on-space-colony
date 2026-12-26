extends RefCounted
## エンド(北・南)に貼る山。`tools/endcap/mountain_to_endcap.py` が作る `user://endcap/<north|south>/` を読み、メッシュを作る。
##
## データ(`meta.json` `height.f32` `photo.webp`):
##   - height.f32: float32 (n_phi, n_d)。行 = θ(北 0°・東回り。i·360/n_phi)、列 = d(エンドの壁からの距離。j·d_step)。値 = 高度 a(m)。
##   - コロニーの角度 φ = θ + phi0(`meta.json` の `phi0_deg`。どの陸にどの面を向けるかの設定 `face` から決まる。`--set-face` で変えられる)。
##   - 軸からの距離 r = RADIUS − a。位置 = ColonyPhysics.surface_position(φ, 端の x + d, a)。
##   - 写真の UV = 0.5 + (ρ sinθ, −ρ cosθ) / (2·tex_half)、ρ = d / k。
## データが無ければ、読み込みは null を返す(エンドは、今までの平らな壁のまま)。
## 仕様の章: SPECS/end-mountain.md

## コロニーの半径(m)。`ColonyPhysics.RADIUS`(Autoload のため、静的には引けないので、同じ値をここにも置く)。
const RADIUS := 3000.0

## メッシュを間引く刻み(データの刻みの何倍か)。角度は 0.5° おき・d は 10 m おきなので、1°・20 m おきにする。
const MESH_STEP_PHI := 2
const MESH_STEP_D := 2
## 床からこの高さ(m)より低い升は、床と重なる(描かない)。
const FLOOR_EPS := 0.05
## 接点の判定: 山が陸より、この高さ(m)を超えて高い所。
const CONTACT_EPS := 1.0
## 山の範囲の陸を、山の表面よりこの深さ(m)だけ下へ沈める(同じ面に重ねない)。
const BURY_DEPTH := 3.0
## 接点を角度の方向にならす、中央値の幅(セル)。
const MEDIAN_WIDTH := 7
const FOREST_LINE_ALTITUDE := 1300.0
const STRUCTURE_ALTITUDE := 2500.0
const FOREST_COLOR := Color(0.17, 0.35, 0.19)
const ROCK_COLOR := Color(0.44, 0.34, 0.25)
const STRUCTURE_COLOR := Color(0.55, 0.56, 0.58)

var side := "south"
var meta: Dictionary = {}
var n_phi := 0
var n_d := 0
var d_step := 10.0
var phi0_deg := 0.0
var k := 1.0
var tex_half := 1.0
## 高度 a(m)。添字 = phi_index * n_d + d_index
var heights := PackedFloat32Array()
var dir := ""
## 端の x(南 = −LENGTH/2、北 = +LENGTH/2)と、端から内側へ向かう向き(南 = +1、北 = −1)。`ColonyShell` が読み込み時に入れる。
var end_x := 0.0
var inward := 1.0


## `dir`(`user://endcap/south` など)から読む。データが無い・壊れていれば null。
static func load_dir(path: String, which: String):
	var meta_path := path.path_join("meta.json")
	var height_path := path.path_join("height.f32")
	if not FileAccess.file_exists(meta_path) or not FileAccess.file_exists(height_path):
		return null
	var m = JSON.parse_string(FileAccess.get_file_as_string(meta_path))
	if typeof(m) != TYPE_DICTIONARY:
		push_warning("エンドの山の meta.json が読めない: %s" % meta_path)
		return null
	for key in ["n_phi", "n_d", "d_step_m", "phi0_deg", "k", "tex_half_m"]:
		if not m.has(key):
			push_warning("エンドの山の meta.json に「%s」が無い: %s" % [key, meta_path])
			return null
	if int(m["n_phi"]) < 2 or int(m["n_phi"]) % 2 != 0 or int(m["n_d"]) < 2 or float(m["d_step_m"]) <= 0.0 or float(m["k"]) <= 0.0 or float(m["tex_half_m"]) <= 0.0:
		push_warning("エンドの山の meta.json の値が正しくない(n_phi は 2 以上の偶数、n_d は 2 以上、d_step_m・k・tex_half_m は正): %s" % meta_path)
		return null
	var self_script: GDScript = load("res://scripts/end_mountain.gd")
	var em = self_script.new()
	em.side = which
	em.dir = path
	em.meta = m
	em.n_phi = int(m["n_phi"])
	em.n_d = int(m["n_d"])
	em.d_step = float(m["d_step_m"])
	em.phi0_deg = float(m["phi0_deg"])
	em.k = float(m["k"])
	em.tex_half = float(m["tex_half_m"])
	var bytes := FileAccess.get_file_as_bytes(height_path)
	if bytes.size() != em.n_phi * em.n_d * 4:
		push_warning("エンドの山の height.f32 の大きさが meta.json と合わない: %s" % height_path)
		return null
	em.heights = bytes.to_float32_array()
	return em


## 山の高度 a(m)。角度 φ(度)・エンドの壁からの距離 d(m)。範囲の外(d < 0・d が最大より遠い)は 0。θ 方向は線形補間。
func altitude_at(angle_deg: float, d: float) -> float:
	if d < 0.0:
		return 0.0
	var fd := d / d_step
	if fd >= float(n_d - 1):
		return 0.0
	var theta := fposmod(angle_deg - phi0_deg, 360.0)
	var fp := theta / 360.0 * float(n_phi)
	var i0 := int(floorf(fp)) % n_phi
	var i1 := (i0 + 1) % n_phi
	var tp: float = fp - floorf(fp)
	var j0 := int(floorf(fd))
	var td: float = fd - float(j0)
	var a00 := heights[i0 * n_d + j0]
	var a01 := heights[i0 * n_d + j0 + 1]
	var a10 := heights[i1 * n_d + j0]
	var a11 := heights[i1 * n_d + j0 + 1]
	return lerpf(lerpf(a00, a01, td), lerpf(a10, a11, td), tp)


## 角度 φ(度)・端からの距離 d(m)の、**見えている山の面**の高さ(m)。`build_mesh` の三角形(2 点おき)と、放射方向の線の交点。
## `altitude_at`(細かい表)は、描画面より低い所があり(へこんだ斜面で数 m 以上)、歩行・走行が山に潜るため、こちらを使う。
func surface_altitude_at(angle_deg: float, d: float) -> float:
	if d < 0.0:
		return 0.0
	var cols := (n_d - 1) / MESH_STEP_D + 1
	var rows := n_phi / MESH_STEP_PHI
	var cj := int(floorf(d / (d_step * MESH_STEP_D)))
	if cj >= cols - 1:
		return 0.0
	var ri := int(floorf(fposmod(angle_deg - phi0_deg, 360.0) / 360.0 * float(rows))) % rows
	var p: Array[Vector3] = []                          # v0, v1, v2, v3(build_mesh と同じ並び。軸方向は、端からの距離)
	var alt: Array[float] = []
	for corner in [[ri, cj], [ri, cj + 1], [ri + 1, cj], [ri + 1, cj + 1]]:
		var i: int = (int(corner[0]) * MESH_STEP_PHI) % n_phi
		var j: int = int(corner[1]) * MESH_STEP_D
		var a := heights[i * n_d + j]
		var phi := deg_to_rad(float(i) * 360.0 / float(n_phi) + phi0_deg)
		alt.append(a)
		p.append(Vector3(float(j) * d_step, -sin(phi) * (RADIUS - a), -cos(phi) * (RADIUS - a)))
	if alt[0] < FLOOR_EPS and alt[1] < FLOOR_EPS and alt[2] < FLOOR_EPS and alt[3] < FLOOR_EPS:
		return 0.0                                      # 張っていない升
	var th := deg_to_rad(angle_deg)
	var origin := Vector3(d, 0.0, 0.0)
	var dir := Vector3(0.0, -sin(th), -cos(th))
	# 三角形は升の中の位置で 1 つに決め、その平面と交わらせる(当たり判定にすると、升の境目の上で外れる)
	var u := d / (d_step * MESH_STEP_D) - float(cj)
	var v := fposmod(angle_deg - phi0_deg, 360.0) / 360.0 * float(rows) - floorf(fposmod(angle_deg - phi0_deg, 360.0) / 360.0 * float(rows))
	var tri := [0, 1, 2] if u + v <= 1.0 else [1, 3, 2]
	var hit = Plane(p[tri[0]], p[tri[1]], p[tri[2]]).intersects_ray(origin, dir)
	return altitude_at(angle_deg, d) if hit == null else RADIUS - Vector2(hit.y, hit.z).length()


## 陸の地形 field(TerrainField)の、山の範囲の高さを、山の下へ埋める(「陸との接合」。端の x = end_x、端から内側へ向かう向き inward)。
## 角度ごとに、端から外へ向かって、山が陸より高い(m > l + CONTACT_EPS)最も外の点 = 接点 d_c を探す。接点から端までの陸は、
## 山の表面の BURY_DEPTH 下へ沈める(高さ = min(陸, 山 − BURY_DEPTH))。接点の外の陸は、そのまま(陸優先)。
## 山のメッシュと陸のメッシュは、接点で交わる(山の方が高い所は山、陸の方が高い所は陸が見える)。山の範囲で陸の地面を
## 山の下にするので、衝突(陸と山の高い方)は山になり、陸の丘が山の中に見えない壁として残らない。
## 接点は、角度の方向に、中央値(幅 MEDIAN_WIDTH セル)でならす(陸の小さな谷で、接点が飛ぶのを抑える)。
## 返す: {"lowered": 下げたセルの数, "contact_cells": 角度ごとの接点の軸方向のセル数(d_c / cell)}。
func merge_into_field(field, end_x: float, inward: float) -> Dictionary:
	if field.heights_original.is_empty():
		field.heights_original = field.heights.duplicate()          # 沈める前の原本(山を隠すとき、これへ戻す)
	var ac: int = field.axial_cells
	var nc: int = field.angle_cells
	var cell_a: float = field.length_m / float(ac)
	var cell_deg: float = field.sector_degrees / float(nc)
	var first_deg: float = field.center_deg() - field.sector_degrees * 0.5 + cell_deg * 0.5
	var d_max: float = float(n_d - 1) * d_step
	# 端からの距離 d = (axial − end_x)·inward のセル番号の範囲(i_near = d が 0 に最も近い側、i_far = d_max の側)
	var contact := PackedInt32Array()
	contact.resize(nc)
	var mtn := PackedFloat32Array()                     # 山の高度(角度 j・端からの距離のセル k)。メモリを抑えるため、範囲の分だけ
	var span := int(ceil(d_max / cell_a)) + 1
	mtn.resize(nc * span)
	for j in nc:
		var angle := first_deg + float(j) * cell_deg
		var found := -1
		for k in span:
			var d := (float(k) + 0.5) * cell_a
			var i := _axial_index(k, span, ac, inward)
			if i < 0 or i >= ac:
				mtn[j * span + k] = 0.0
				continue
			var m := altitude_at(angle, d)
			mtn[j * span + k] = m
			if m > field.heights[i * nc + j] + CONTACT_EPS:
				found = k
		contact[j] = found
	var smoothed := PackedInt32Array()
	smoothed.resize(nc)
	var half_w := MEDIAN_WIDTH / 2
	for j in nc:
		var win := []
		for q in range(maxi(j - half_w, 0), mini(j + half_w, nc - 1) + 1):
			win.append(contact[q])
		win.sort()
		smoothed[j] = win[win.size() / 2]
	var lowered := 0
	var zone := PackedByteArray()
	zone.resize(ac * nc)
	for j in nc:
		for k in range(0, smoothed[j] + 1):
			var i := _axial_index(k, span, ac, inward)
			if i < 0 or i >= ac:
				continue
			zone[i * nc + j] = 1
			var cap: float = mtn[j * span + k] - BURY_DEPTH
			if field.heights[i * nc + j] > cap:
				field.heights[i * nc + j] = cap
				lowered += 1
	field.heights_merged = field.heights
	field.mountain_zone = zone if not field.mountain_zone.size() == zone.size() else _or_zone(field.mountain_zone, zone)
	return {"lowered": lowered, "contact_cells": smoothed}


## 北と南の山の範囲を重ねる(両方の端の範囲を、1 枚の表に)。
func _or_zone(a: PackedByteArray, b: PackedByteArray) -> PackedByteArray:
	var out := a.duplicate()
	for q in out.size():
		if b[q] != 0:
			out[q] = 1
	return out


## 端からの距離のセル k(d = (k + 0.5)·cell)の、陸の軸方向のセル番号。南(inward = +1)は端 = 軸方向 0 から増え、北は末端から減る。
func _axial_index(k: int, _span: int, ac: int, inward: float) -> int:
	return k if inward > 0.0 else ac - 1 - k


func _color_at(altitude: float) -> Color:
	if altitude < FOREST_LINE_ALTITUDE:
		return FOREST_COLOR
	if altitude < STRUCTURE_ALTITUDE:
		return ROCK_COLOR
	return STRUCTURE_COLOR


## 山のメッシュ。端の x(= ±LENGTH/2)と、端から内側へ向かう向き(南 = +1、北 = −1)。内側(空間)から見て表。
## 床と重なる升(4 頂点とも高度 0)は作らない。
func build_mesh(end_x: float, inward: float) -> ArrayMesh:
	var cols := (n_d - 1) / MESH_STEP_D + 1
	var rows := n_phi / MESH_STEP_PHI          # 最後の行は、最初の行に戻る(閉じる)ので、頂点は rows + 1 行
	var vertices := PackedVector3Array()
	var colors := PackedColorArray()
	var uvs := PackedVector2Array()
	var alt := PackedFloat32Array()
	for ri in rows + 1:
		var i := (ri * MESH_STEP_PHI) % n_phi
		var theta := deg_to_rad(float(i) * 360.0 / float(n_phi))
		for cj in cols:
			var j := cj * MESH_STEP_D
			var a := heights[i * n_d + j]
			var d := float(j) * d_step
			var phi := theta + deg_to_rad(phi0_deg)
			var r := RADIUS - a
			vertices.append(Vector3(end_x + inward * d, -sin(phi) * r, -cos(phi) * r))
			alt.append(a)
			colors.append(_color_at(a))
			var rho := d / k
			uvs.append(Vector2(0.5 + rho * sin(theta) / (2.0 * tex_half), 0.5 - rho * cos(theta) / (2.0 * tex_half)))
	var indices := PackedInt32Array()
	for ri in rows:
		for cj in cols - 1:
			var v0 := ri * cols + cj
			var v1 := v0 + 1
			var v2 := v0 + cols
			var v3 := v2 + 1
			if alt[v0] < FLOOR_EPS and alt[v1] < FLOOR_EPS and alt[v2] < FLOOR_EPS and alt[v3] < FLOOR_EPS:
				continue
			indices.append_array(PackedInt32Array([v0, v1, v2, v1, v3, v2]))
	var normals := _normals(vertices, indices)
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


## 面の法線を頂点に平均する。向きは、軸(中心)側へ向ける(内側から見て表になる。両面描画なので、逆でも見える)。
func _normals(vertices: PackedVector3Array, indices: PackedInt32Array) -> PackedVector3Array:
	var normals := PackedVector3Array()
	normals.resize(vertices.size())
	for t in range(0, indices.size(), 3):
		var a := vertices[indices[t]]
		var b := vertices[indices[t + 1]]
		var c := vertices[indices[t + 2]]
		var n := (b - a).cross(c - a)
		for q in 3:
			normals[indices[t + q]] += n
	for v in normals.size():
		var n := normals[v]
		if n.length_squared() < 1e-12:
			var r := Vector3(0.0, vertices[v].y, vertices[v].z)
			normals[v] = -r.normalized() if r.length_squared() > 0.0 else Vector3.UP
			continue
		n = n.normalized()
		# 軸側(山の外 = 空間)を向ける: 位置の径方向(軸からの向き)と逆なら、そのまま。同じ向きなら反転
		var radial := Vector3(0.0, vertices[v].y, vertices[v].z).normalized()
		normals[v] = -n if n.dot(radial) > 0.0 else n
	return normals


func load_photo() -> Image:
	var p := dir.path_join("photo.webp")
	if not FileAccess.file_exists(p):
		return null
	var img := Image.load_from_file(p)
	if img == null or img.is_empty():
		push_warning("エンドの山の写真が読めない: %s" % p)
		return null
	return preload("res://scripts/terrain_field.gd").shrink_photo(img)
