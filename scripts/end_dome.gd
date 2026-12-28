extends RefCounted
## Hemispherical end of the colony cylinder, with an optional mountain laid on its inner side.
##
## JP: 円筒の端(x = ±15000)から先の半球(中心 (±15000, 0, 0)、半径 3000 m。一番奥は ±18000)。陸・河の長さは変えない。
## 面は「半球から内側への盛り上がり h」を、角度(列)× 奥からの球面上の距離 s(行)の表で持ち、**描画(`build_mesh`)と
## 衝突・歩行(`ground_altitude`)で同じ表を使う**。h は次の和:
##   - 陸の端の高さ E(角度)× w2(陸の端で 1、`EDGE_FADE` 奥で 0)。段差を作らずに、陸の地形から球面へつなぐ。
##   - 山の凹凸 k'·(標高 − 同じ ρ の全方位の平均)× w1(陸の端で 0、`RELIEF_FADE` 奥で 1)。平均の斜面は、球面が受け持つ。
## 山の水平距離 ρ は、球面に沿った距離に割り当てる: s = S_CAP + k'·ρ(山頂 = 高度 2500 m の灰色の縁、麓 = 陸の端)。
## 灰色(構造体。軸から 500 m 以内)は、凹凸の無い球面。
## `class_name` は付けない(`--script` の検査で認識されないため)。仕様の章: SPECS/end-mountain.md

## `ColonyPhysics.RADIUS`・`LENGTH` / 2 と同じ値(Autoload は静的には引けないので、ここにも置く)。
const RADIUS := 3000.0
const HALF := 15000.0
## 奥(軸上)から、陸の端までの、球面に沿った距離(m)。
const S_RIM := RADIUS * PI * 0.5
const STRUCTURE_ALTITUDE := 2500.0
const ROCK_ALTITUDE := 1300.0
## 列の数(角度の刻み = 360 / COLS 度)。
const COLS := 360
## 行の刻み(球面に沿った m)。山がある端は、細かくする。
const ROW_STEP_MOUNTAIN := 50.0
const ROW_STEP_PLAIN := 150.0
## 陸の端の高さを 0 へ下げる帯・凹凸を 0 から増やす帯(球面に沿った m)。
const EDGE_FADE := 1500.0
const RELIEF_FADE := 500.0
## 陸との境の縁(外側へ下ろす面)を、端の面からずらす距離(m)。地形のスカートと同じ面に重ねない。
const SKIRT_OFFSET := 0.5
const FOREST_COLOR := Color(0.17, 0.35, 0.19)
const ROCK_COLOR := Color(0.44, 0.34, 0.25)
const STRUCTURE_COLOR := Color(0.55, 0.56, 0.58)

## 端の向き(+1 = x が正の端、−1 = 負の端)。
var side_sign := 1.0
## 貼った山(`end_mountain.gd`)。無ければ null。
var mountain = null
## 行の「奥からの球面上の距離」s(昇順。色の境目は、同じ s を 2 行置く)。
var row_s := PackedFloat32Array()
var _rows := 0
## 添字 = 列 * _rows + 行。dx = 端の面(x = ±HALF)から奥への距離、r = 軸からの距離。
var _dx := PackedFloat32Array()
var _r := PackedFloat32Array()
## dx の、行の順の累積最小と、後ろからの累積最大(面が dx を横切る行の範囲を絞る)。
var _cmin := PackedFloat32Array()
var _smax := PackedFloat32Array()


## 灰色(構造体)の縁の s。
static func cap_s() -> float:
	return RADIUS * asin((RADIUS - STRUCTURE_ALTITUDE) / RADIUS)


## 凹凸の無い半球の、軸方向 axial の地面の高さ(m。床 = 半径 3000 m の円筒から)。円筒の範囲は 0。
static func smooth_altitude(axial: float) -> float:
	var dx := absf(axial) - HALF
	if dx <= 0.0:
		return 0.0
	return RADIUS - sqrt(maxf(RADIUS * RADIUS - dx * dx, 0.0))


## 山の水平距離 ρ(m)を、球面に沿った距離へ縮める率 k'。
static func mountain_scale(mtn) -> float:
	return (S_RIM - cap_s()) / float(mtn.foot_radius)


## 面の表を作る。edge = 陸の端の高さ(m)を角度(度)から返す Callable(無効なら 0)。mtn = 貼る山(null なら凹凸なし)。
func build(sign_x: float, edge := Callable(), mtn = null) -> void:
	side_sign = sign_x
	mountain = mtn
	_build_row_s()
	_rows = row_s.size()
	_dx.resize(COLS * _rows)
	_r.resize(COLS * _rows)
	_cmin.resize(COLS * _rows)
	_smax.resize(COLS * _rows)
	var k := mountain_scale(mtn) if mtn != null else 1.0
	var s0 := cap_s()
	for i in COLS:
		var angle := float(i) * 360.0 / float(COLS)
		var e: float = edge.call(angle) if edge.is_valid() else 0.0
		var lowest := INF
		for j in _rows:
			var s := float(row_s[j])
			var tail := S_RIM - s
			var h := e * clampf(1.0 - tail / EDGE_FADE, 0.0, 1.0)
			if mtn != null and s > s0:
				h += k * mtn.relief(angle, (s - s0) / k) * clampf(tail / RELIEF_FADE, 0.0, 1.0)
			var beta := s / RADIUS
			var dx := 0.0 if j == _rows - 1 else (RADIUS - h) * cos(beta)
			var q := i * _rows + j
			_dx[q] = dx
			_r[q] = (RADIUS - h) * sin(beta)
			lowest = minf(lowest, dx)
			_cmin[q] = lowest
		var highest := -INF
		for j in range(_rows - 1, -1, -1):
			var q := i * _rows + j
			highest = maxf(highest, _dx[q])
			_smax[q] = highest


func _build_row_s() -> void:
	var step := ROW_STEP_MOUNTAIN if mountain != null else ROW_STEP_PLAIN
	var n := int(ceil(S_RIM / step))
	var list: Array[float] = []
	for j in n + 1:
		list.append(S_RIM * float(j) / float(n))
	# 色の境目(灰色の縁。凹凸の無い端は、岩肌と森の境も)は、同じ s の行を 2 本置く
	var breaks: Array[float] = [cap_s()]
	if mountain == null:
		breaks.append(RADIUS * asin((RADIUS - ROCK_ALTITUDE) / RADIUS))
	for b in breaks:
		list.append(b)
		list.append(b)
	list.sort()
	row_s = PackedFloat32Array(list)


## 列 i で、面が dx を横切りうる最初の行(この行の手前は、すべて dx より奥)。
func _first_row(i: int, dx: float) -> int:
	var base := i * _rows
	var lo := 0
	var hi := _rows - 1
	while hi - lo > 1:
		var mid := (lo + hi) / 2
		if _cmin[base + mid] <= dx:
			hi = mid
		else:
			lo = mid
	return lo


## 列 i で、面が dx を横切りうる最後の行(この行より後ろは、すべて dx より手前)。
func _last_row(i: int, dx: float) -> int:
	var base := i * _rows
	var lo := 0
	var hi := _rows - 1
	while hi - lo > 1:
		var mid := (lo + hi) / 2
		if _smax[base + mid] >= dx:
			lo = mid
		else:
			hi = mid
	return hi


## 角度 angle_deg(度)・軸方向 axial の地面の高さ(m。半径 3000 m の円筒から内側へ)。隣の列との間は、描画の面(弦)に合わせる。
## 奥の急な所は、尾根があると、軸から外向きの線が面を何度も横切る。from_altitude(問い合わせる点の高さ)が空中なら、
## そこから外向きに最初の面、地中なら、すぐ内向きの面を返す。省略すると、軸から見て最初の面(置く高さを決める用)。
## 陸の端より手前(円筒の範囲)は、端の値。面より奥は RADIUS(軸まで中身)。
func ground_altitude(angle_deg: float, axial: float, from_altitude := INF) -> float:
	var dx := maxf(absf(axial) - HALF, 0.0)
	var width := 360.0 / float(COLS)
	var f := fposmod(angle_deg, 360.0) / width
	var i0 := int(floorf(f)) % COLS
	var i1 := (i0 + 1) % COLS
	if dx >= _smax[i0 * _rows] and dx >= _smax[i1 * _rows]:
		return RADIUS
	var da := deg_to_rad(width)
	var a := (f - floorf(f)) * da
	var s0 := sin(da - a)
	var s1 := sin(a)
	var sd := sin(da)
	var first := mini(_first_row(i0, dx), _first_row(i1, dx))
	var last := maxi(_last_row(i0, dx), _last_row(i1, dx))
	var query := 0.0 if from_altitude == INF else RADIUS - from_altitude
	# 行の順(奥 → 陸の端)にたどり、面が dx を横切る所の軸からの距離を集める
	var below := -INF            # 問い合わせ点より軸に近い交点のうち、一番遠いもの
	var above := INF             # 問い合わせ点より遠い交点のうち、一番近いもの
	var crossed := 0             # 問い合わせ点より軸に近い交点の数(奇数 = 地中)
	var prev_dx := 0.0
	var prev_r := 0.0
	for j in range(first, last + 1):
		var q0 := i0 * _rows + j
		var q1 := i1 * _rows + j
		var r0 := _r[q0]
		var r1 := _r[q1]
		var den := r0 * s1 + r1 * s0
		var r := 0.0
		var w := a / da
		if den > 1e-9:
			r = r0 * r1 * sd / den
			w = r0 * s1 / den
		var x := lerpf(_dx[q0], _dx[q1], w)
		if j > first and (prev_dx > dx) != (x > dx):
			var c := lerpf(prev_r, r, clampf((prev_dx - dx) / (prev_dx - x), 0.0, 1.0))
			if c < query:
				crossed += 1
				below = maxf(below, c)
			else:
				above = minf(above, c)
		prev_dx = x
		prev_r = r
	if crossed % 2 == 1:
		return RADIUS - below
	if above < INF:
		return RADIUS - above
	return RADIUS - below if below > -INF else RADIUS


func _vertex(i: int, j: int) -> Vector3:
	var q := (i % COLS) * _rows + j
	var phi := deg_to_rad(float(i) * 360.0 / float(COLS))
	return Vector3(side_sign * (HALF + _dx[q]), -sin(phi) * _r[q], -cos(phi) * _r[q])


## 内側(空間)を向く法線。行・列の隣から求める。
func _normal(i: int, j: int) -> Vector3:
	var p := _vertex(i, j)
	var inward := Vector3(side_sign * HALF, 0.0, 0.0) - p
	var up := j - 1
	while up > 0 and row_s[up] == row_s[j]:
		up -= 1
	var down := j + 1
	while down < _rows - 1 and row_s[down] == row_s[j]:
		down += 1
	var along := _vertex(i, mini(down, _rows - 1)) - _vertex(i, maxi(up, 0))
	var around := _vertex(i + 1, j) - _vertex(i + COLS - 1, j)
	var n := along.cross(around)
	if n.length_squared() < 1e-6:
		return inward.normalized()                  # 軸上(列が 1 点に集まる)
	n = n.normalized()
	return n if n.dot(inward) > 0.0 else -n


## 行 j0..j1 の帯のメッシュの配列。color_of(列の角度(度), 行) が頂点色。
func _strip_arrays(j0: int, j1: int, color_of: Callable) -> Array:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var uvs := PackedVector2Array()
	var s0 := cap_s()
	var k := mountain_scale(mountain) if mountain != null else 1.0
	var height := j1 - j0 + 1
	for i in COLS + 1:
		var angle := float(i % COLS) * 360.0 / float(COLS)
		for j in range(j0, j1 + 1):
			vertices.append(_vertex(i, j))
			normals.append(_normal(i, j))
			colors.append(color_of.call(angle, j))
			var uv := Vector2.ZERO
			if mountain != null:
				var rho := maxf(float(row_s[j]) - s0, 0.0) / k
				var theta := deg_to_rad(angle - float(mountain.phi0_deg))
				var half: float = mountain.tex_half
				uv = Vector2(0.5 + rho * sin(theta) / (2.0 * half), 0.5 - rho * cos(theta) / (2.0 * half))
			uvs.append(uv)
	var indices := PackedInt32Array()
	for i in COLS:
		for j in height - 1:
			var v0 := i * height + j
			var v1 := v0 + 1
			var v2 := v0 + height
			var v3 := v2 + 1
			indices.append_array(PackedInt32Array([v0, v1, v2, v1, v3, v2]))
	return _arrays(vertices, normals, colors, uvs, indices)


func _arrays(vertices: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray, uvs: PackedVector2Array, indices: PackedInt32Array) -> Array:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	return arrays


## 高度 altitude の帯の色(凹凸の無い面・写真の無い山)。
static func band_color(altitude: float) -> Color:
	if altitude < ROCK_ALTITUDE:
		return FOREST_COLOR
	if altitude < STRUCTURE_ALTITUDE:
		return ROCK_COLOR
	return STRUCTURE_COLOR


## 山がある端の、灰色の帯の最後の行(この行から先が、山の帯)。
func _cap_row() -> int:
	var s0 := cap_s()
	for j in _rows:
		if row_s[j] >= s0 - 0.01:
			return j
	return 0


## 凹凸の無い面の、行の色。同じ s の 2 行は、前の行が奥側の色・後の行が手前側の色。
func _plain_row_color(j: int) -> Color:
	var s := float(row_s[j])
	if j + 1 < _rows and row_s[j + 1] == row_s[j]:
		s -= 1.0
	elif j > 0 and row_s[j - 1] == row_s[j]:
		s += 1.0
	return band_color(RADIUS - RADIUS * sin(s / RADIUS))


## 半球のメッシュ。面(surface)は、山があれば [山の帯, 灰色の奥, 縁]、無ければ [全体, 縁]。山の写真を貼るのは面 0。
func build_mesh() -> ArrayMesh:
	var mesh := ArrayMesh.new()
	if mountain != null:
		var cap := _cap_row()
		var mtn_color := func(angle: float, j: int) -> Color:
			var k := mountain_scale(mountain)
			return band_color(mountain.altitude_at(angle, maxf(float(row_s[j]) - cap_s(), 0.0) / k * float(mountain.k)))
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _strip_arrays(cap, _rows - 1, mtn_color))
		var gray := func(_angle: float, _j: int) -> Color: return STRUCTURE_COLOR
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _strip_arrays(0, cap, gray))
	else:
		var plain := func(_angle: float, j: int) -> Color: return _plain_row_color(j)
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _strip_arrays(0, _rows - 1, plain))
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _skirt_arrays())
	return mesh


## 陸との境の縁: 端の列の点から、外側(床の少し下)まで下ろす。陸の端との高さの差・弦の差のすき間をふさぐ。
func _skirt_arrays() -> Array:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var uvs := PackedVector2Array()
	var x := side_sign * (HALF + SKIRT_OFFSET)
	for i in COLS + 1:
		var top := _vertex(i, _rows - 1)
		top.x = x
		var phi := deg_to_rad(float(i) * 360.0 / float(COLS))
		for p in [top, Vector3(x, -sin(phi) * (RADIUS + 0.5), -cos(phi) * (RADIUS + 0.5))]:
			vertices.append(p)
			normals.append(Vector3(-side_sign, 0.0, 0.0))
			colors.append(FOREST_COLOR)
			uvs.append(Vector2.ZERO)
	var indices := PackedInt32Array()
	for i in COLS:
		var v0 := i * 2
		indices.append_array(PackedInt32Array([v0, v0 + 1, v0 + 2, v0 + 1, v0 + 3, v0 + 2]))
	return _arrays(vertices, normals, colors, uvs, indices)
