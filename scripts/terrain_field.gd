extends RefCounted
## Height table of one land sector (terrain above the colony floor).
##
## JP: 陸 1 枚ぶんの「床からの高さの表」。`tools/plateau/strip_cut.py` が作る(地理データから、コロニーの内壁に
## 写した地形)。位置から地面の高さを引く(飛行の衝突判定・メッシュ作りに使う)。
##
## 表の形: heights[軸方向の番号 * angle_cells + 角度の番号](m。床からの高さ。内壁から中心軸へ向かう向きが正)。
##   軸方向の番号 0 = x = -length/2(-15 km)、角度の番号 0 = セクタの中心から -30°(スピンワードが正)。
##   セルの中心の値(セルの大きさ cell_m = 10 m)。flags は同じ並び: ビット 1 = 地形がある、2 = 床より下で切り抜いた、4 = 湖、8 = 川。
## 地形がある範囲の外は、高さ 0・flags = 0(今の床のまま)。
##
## データは `user://terrain/<名前>/`(meta.json・height.f32・flags.u8)に置く。リポジトリには入れない
## (PLATEAU 由来のデータで、再配布の条件を問い合わせ中のため。`INQUIRY-LICENSE.md` §6.5)。ファイルが無ければ、地形なし(null)。

const FLAG_COVERED := 1
const FLAG_CUT := 2
const FLAG_LAKE := 4
const FLAG_RIVER := 8
## コースのリング・バルーンの、地面からの最低の高さ(m)。リングの半径(10 m)+ 余裕。地面に触れると墜落するので、埋まらないようにする。
const COURSE_MIN_AGL := 15.0

var sector := 0                          ## どの陸のセクタ(0, 2, 4)に置くか。中心の角度 = sector * sector_degrees
var sector_degrees := 60.0
var radius_m := 3000.0
var length_m := 30000.0
var cell_m := 10.0
var axial_cells := 0
var angle_cells := 0
var heights := PackedFloat32Array()
var flags := PackedByteArray()
var meta := {}
var course := {}                         ## エアレースのリング・バルーンの設定(`course.json`。無ければ空)。`load_course()` を見る
var airport = null                       ## 空港(`airport.gd`。`airport.json`。無ければ null)。置けない場所なら、`ColonyShell` が null に戻す(SPECS/airport.md)
## 端の山の範囲(`end_mountain.gd` の `merge_into_field` が作る。接点から端まで)のセルは 1、それ以外は 0。山が無ければ空。
var mountain_zone := PackedByteArray()
## 端の山で沈める前の高さ(原本)と、沈めた後の高さ。`use_mountain(false)` で原本へ戻す(メニューの「端の山を表示」)。山が無ければ空。
var heights_original := PackedFloat32Array()
var heights_merged := PackedFloat32Array()
var dir := ""                            ## 読み込んだフォルダ(`load()` が入れる。建物のデータ `buildings.f32` もここ)


## ディレクトリから読む。無い・壊れているときは false(壊れているときは、理由を警告に出す)。
## JP: 使い方: `var f = preload("res://scripts/terrain_field.gd").new(); if f.load(dir): ...`
## (`class_name` を付けず、静的な生成関数も持たない。`--script` の検査で `class_name` が認識されないため)
func load(dir: String) -> bool:
	self.dir = dir
	var meta_path := dir.path_join("meta.json")
	if not FileAccess.file_exists(meta_path):
		return false
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(meta_path))
	if typeof(parsed) != TYPE_DICTIONARY:
		push_warning("地形の meta.json が読めない: %s" % meta_path)
		return false
	meta = parsed
	sector = int(parsed.get("sector", 0))
	sector_degrees = float(parsed.get("sector_degrees", 60.0))
	radius_m = float(parsed.get("radius_m", 3000.0))
	length_m = float(parsed.get("length_m", 30000.0))
	cell_m = float(parsed.get("cell_m", 10.0))
	axial_cells = int(parsed.get("axial_cells", 0))
	angle_cells = int(parsed.get("angle_cells", 0))
	# JP: 位置を決める値の検証。陸でないセクタや、コロニーと違う寸法だと、見える地形と衝突がずれる
	if not sector in [0, 2, 4] or absf(radius_m - 3000.0) > 0.5 or absf(length_m - 30000.0) > 0.5 or absf(sector_degrees - 60.0) > 1e-6:
		push_warning("地形の meta.json の sector / 寸法がコロニーと合わない(sector %d, radius %.1f, length %.1f, sector_degrees %.2f): %s" % [sector, radius_m, length_m, sector_degrees, dir])
		return false
	var n := axial_cells * angle_cells
	var hb := FileAccess.get_file_as_bytes(dir.path_join("height.f32"))
	var fb := FileAccess.get_file_as_bytes(dir.path_join("flags.u8"))
	if n <= 0 or hb.size() != n * 4 or fb.size() != n:
		push_warning("地形のデータの大きさが、meta.json と合わない: %s(期待 %d セル、高さ %d バイト、flags %d バイト)" % [dir, n, hb.size(), fb.size()])
		return false
	heights = hb.to_float32_array()
	flags = fb
	course = load_course(dir)
	airport = load("res://scripts/airport.gd").load_file(dir, sector)
	return true


## `<dir>/course.json`(エアレースのリング・バルーン。`tools/plateau/course_editor.py` が作る)を読む。無い・壊れているときは空。
## JP: 角度は、セクタの中心からの値(`angle_deg`)。ここで、コロニーの絶対の角度(`angle`)に直す。高さ `agl` は、地面からの高さ(m)。
## 値は、ここで、範囲に収める(壊れたファイルでゲームが止まらないように)。
func load_course(d: String) -> Dictionary:
	var p := d.path_join("course.json")
	if not FileAccess.file_exists(p):
		return {}
	var data = JSON.parse_string(FileAccess.get_file_as_string(p))
	if typeof(data) != TYPE_DICTIONARY:
		push_warning("コースの course.json が読めない: %s" % p)
		return {}
	var out := {"sector": sector, "ring_radius": _num(data.get("ring_radius_m"), 3.0, 100.0, 10.0), "rings": [], "balloons": []}
	var half := sector_degrees * 0.5
	for kind in ["rings", "balloons"]:
		var src = data.get(kind, [])
		if typeof(src) != TYPE_ARRAY:
			continue
		for e in src:
			if typeof(e) != TYPE_DICTIONARY:
				continue
			var item := {
				"angle": float(sector) * sector_degrees + _num(e.get("angle_deg"), -half + 0.01, half - 0.01, 0.0),
				"axial": _num(e.get("axial_m"), -14500.0, 14500.0, 0.0),
				"agl": _num(e.get("agl_m"), COURSE_MIN_AGL, 2000.0, 100.0),
			}
			if kind == "rings":
				item["heading"] = wrapf(_num(e.get("heading_deg"), -1.0e6, 1.0e6, 0.0), -180.0, 180.0)
				item["pitch"] = _num(e.get("pitch_deg"), -80.0, 80.0, 0.0)
			out[kind].append(item)
	return out


## 航空写真のテクスチャ(`<dir>/photo.webp`。`tools/gsi/photo_bake.py` が作る。RGBA。横 = 軸方向、縦 = 角度。α = 0 は写真なし)。
## 無い・読めないときは null(その地形は、今までどおり頂点色)。
func load_photo() -> Image:
	var p := dir.path_join("photo.webp")
	if dir == "" or not FileAccess.file_exists(p):
		return null
	var img := Image.load_from_file(p)
	if img == null or img.is_empty():
		push_warning("航空写真のテクスチャが読めない: %s" % p)
		return null
	# 縦横比 = 軸方向の長さ : 角度の弧長(60°)。古い photo.webp(別の帯のもの)が残っていると、ずれて貼られるので、はねる
	var want := length_m / (deg_to_rad(sector_degrees) * radius_m)
	var got := float(img.get_width()) / float(img.get_height())
	if absf(got / want - 1.0) > 0.02:
		push_warning("航空写真のテクスチャの縦横比 %.2f が、地形(%.2f)と合わない。photo_bake.py で焼き直す: %s" % [got, want, p])
		return null
	return shrink_photo(img)

## 設定 photo_scale(GameSettings。無ければ 1)に従って、読み込んだ写真を縮める(メモリを減らす。Android 向け)。
static func shrink_photo(img: Image) -> Image:
	var loop := Engine.get_main_loop()
	var settings: Node = (loop as SceneTree).root.get_node_or_null("GameSettings") if loop is SceneTree else null
	if settings == null:
		return img
	var k: float = settings.get_value("photo_scale")
	if k < 0.999:
		img.resize(maxi(int(img.get_width() * k), 1), maxi(int(img.get_height() * k), 1), Image.INTERPOLATE_BILINEAR)
	return img


## 配列から設定する(検査用)。
func set_arrays(p_sector: int, p_axial_cells: int, p_angle_cells: int, p_heights: PackedFloat32Array, p_flags: PackedByteArray) -> void:
	sector = p_sector
	axial_cells = p_axial_cells
	angle_cells = p_angle_cells
	cell_m = length_m / float(p_axial_cells)
	heights = p_heights
	flags = p_flags


## セクタの中心の角度(度)。
func center_deg() -> float:
	return float(sector) * sector_degrees


## セクタの中心からの角度(度。-180〜180)。
func relative_deg(angle_deg: float) -> float:
	return wrapf(angle_deg - center_deg(), -180.0, 180.0)


## 角度 angle_deg(度。足元が 0、スピンワードが正)・軸方向 axial(m)の地面の高さ(m。床から)。
## セクタの外・地形のない範囲は 0。セルの中心の値を、双一次補間する。
func ground_altitude(angle_deg: float, axial: float) -> float:
	var rel := relative_deg(angle_deg)
	var half := sector_degrees * 0.5
	if absf(rel) >= half or absf(axial) >= length_m * 0.5:
		return 0.0
	var fi := (axial + length_m * 0.5) / (length_m / float(axial_cells)) - 0.5
	var fj := (rel + half) / (sector_degrees / float(angle_cells)) - 0.5
	var i0 := clampi(int(floor(fi)), 0, axial_cells - 1)
	var j0 := clampi(int(floor(fj)), 0, angle_cells - 1)
	var i1 := mini(i0 + 1, axial_cells - 1)
	var j1 := mini(j0 + 1, angle_cells - 1)
	var ti := clampf(fi - float(i0), 0.0, 1.0)
	var tj := clampf(fj - float(j0), 0.0, 1.0)
	var h00 := heights[i0 * angle_cells + j0]
	var h01 := heights[i0 * angle_cells + j1]
	var h10 := heights[i1 * angle_cells + j0]
	var h11 := heights[i1 * angle_cells + j1]
	return lerpf(lerpf(h00, h01, tj), lerpf(h10, h11, tj), ti)


## 描画メッシュの節(頂点を置くセル)。`set_mesh_nodes()` で、メッシュを作ったときの間引き・つなぎ目と同じものを渡す。
var _mesh_ax_idx := PackedInt32Array()
var _mesh_ax_pos := PackedFloat32Array()
var _mesh_an_idx := PackedInt32Array()
var _mesh_an_pos := PackedFloat32Array()


## 描画メッシュの節を覚える(`terrain_mesh.gd` の `_nodes` の戻り値)。歩行・走行の地面の判定(`surface_altitude`)が、
## 見えているメッシュの面より下へ潜らないために使う。
func set_mesh_nodes(ax: Array, an: Array) -> void:
	_mesh_ax_idx = ax[0]
	_mesh_ax_pos = ax[1]
	_mesh_an_idx = an[0]
	_mesh_an_pos = an[1]


func _segment(pos_arr: PackedFloat32Array, pos: float) -> int:
	var lo := 0
	var hi := pos_arr.size() - 1
	while hi - lo > 1:
		var mid := (lo + hi) / 2
		if pos_arr[mid] <= pos:
			lo = mid
		else:
			hi = mid
	return lo


## 角度・軸方向の、**見えている地面**の高さ(m。床から)。描画メッシュの三角形の面(節の高さの補間)と、10 m の表の補間の高いほう。
## ロボット・ビークルが、見える地面にも、判定の表にも潜らないための高さ(`ColonyPhysics.ground_height_at`)。メッシュの節が未設定なら表だけ。
## セクタの外・地形のない範囲は 0。
func surface_altitude(angle_deg: float, axial: float) -> float:
	var table := ground_altitude(angle_deg, axial)
	if _mesh_ax_idx.is_empty():
		return table
	var rel := relative_deg(angle_deg)
	var half := sector_degrees * 0.5
	if absf(rel) >= half or absf(axial) >= length_m * 0.5:
		return table
	var u := axial + length_m * 0.5
	var v := rel + half
	var b := _segment(_mesh_ax_pos, u)
	var a := _segment(_mesh_an_pos, v)
	var u0 := _mesh_ax_pos[b]
	var u1 := _mesh_ax_pos[b + 1]
	var v0 := _mesh_an_pos[a]
	var v1 := _mesh_an_pos[a + 1]
	var tu := clampf((u - u0) / maxf(u1 - u0, 1e-6), 0.0, 1.0)
	var tv := clampf((v - v0) / maxf(v1 - v0, 1e-6), 0.0, 1.0)
	var h00 := heights[_mesh_ax_idx[b] * angle_cells + _mesh_an_idx[a]]            # 角度 a・軸方向 b
	var h01 := heights[_mesh_ax_idx[b + 1] * angle_cells + _mesh_an_idx[a]]        # 軸方向 +1
	var h10 := heights[_mesh_ax_idx[b] * angle_cells + _mesh_an_idx[a + 1]]        # 角度 +1
	var h11 := heights[_mesh_ax_idx[b + 1] * angle_cells + _mesh_an_idx[a + 1]]
	# メッシュの三角形は (v0, v1, v2) と (v1, v3, v2)。v0 = (a, b)、v1 = (a, b + 1)、v2 = (a + 1, b)、v3 = (a + 1, b + 1)。
	# まず節の高さの補間(軸方向・角度とも線形)で見積もる。急斜面では、内壁の円(半径が違う節をつなぐ弦)と放射方向の光線の交点が、
	# この補間より 0.3 m ほどずれる(斜面 50 m / 30 m の節で)ので、実際の三角形と放射方向の線の交点で、置き換える(外れたら見積もりのまま)。
	var mesh_h: float
	if tu + tv <= 1.0:
		mesh_h = h00 + (h01 - h00) * tu + (h10 - h00) * tv
	else:
		mesh_h = h11 + (h10 - h11) * (1.0 - tu) + (h01 - h11) * (1.0 - tv)
	var center := center_deg()
	var x0 := _mesh_ax_pos[b] - length_m * 0.5
	var x1 := _mesh_ax_pos[b + 1] - length_m * 0.5
	var th0 := deg_to_rad(center - half + v0)
	var th1 := deg_to_rad(center - half + v1)
	var r00 := radius_m - h00
	var r01 := radius_m - h01
	var r10 := radius_m - h10
	var r11 := radius_m - h11
	var p00 := Vector3(x0, -sin(th0) * r00, -cos(th0) * r00)
	var p01 := Vector3(x1, -sin(th0) * r01, -cos(th0) * r01)
	var p10 := Vector3(x0, -sin(th1) * r10, -cos(th1) * r10)
	var p11 := Vector3(x1, -sin(th1) * r11, -cos(th1) * r11)
	var th := deg_to_rad(angle_deg)
	var origin := Vector3(axial, 0.0, 0.0)
	var dir := Vector3(0.0, -sin(th), -cos(th))
	var hit = Geometry3D.ray_intersects_triangle(origin, dir, p00, p01, p10)
	if hit == null:
		hit = Geometry3D.ray_intersects_triangle(origin, dir, p01, p11, p10)
	if hit == null:
		hit = Geometry3D.ray_intersects_triangle(origin, dir, p00, p10, p01)        # 裏向き(辺の上で、表向きだけが外れた場合)
	if hit == null:
		hit = Geometry3D.ray_intersects_triangle(origin, dir, p01, p10, p11)
	if hit != null:
		mesh_h = radius_m - (hit as Vector3 - origin).length()
	return maxf(table, mesh_h)


## 位置 pos(ワールド座標)の真下の地面の高さ(m。床から)。
func ground_at(pos: Vector3) -> float:
	return ground_altitude(rad_to_deg(atan2(-pos.y, -pos.z)), pos.x)


## 端の山を使うか(true = 沈めた高さ、false = 原本)。山と接合していなければ何もしない。
func use_mountain(on: bool) -> void:
	if heights_original.is_empty():
		return
	heights = heights_merged if on else heights_original


## 角度・軸方向が、端の山の範囲(陸を山の下へ沈めた所)か。建物・街灯などを置かない・隠すかの判定に使う。山が無ければ false。
func in_mountain_zone(angle_deg: float, axial: float) -> bool:
	if mountain_zone.is_empty():
		return false
	var rel := relative_deg(angle_deg)
	var half := sector_degrees * 0.5
	if absf(rel) >= half or absf(axial) >= length_m * 0.5:
		return false
	var i := clampi(int((axial + length_m * 0.5) / (length_m / float(axial_cells))), 0, axial_cells - 1)
	var j := clampi(int((rel + half) / (sector_degrees / float(angle_cells))), 0, angle_cells - 1)
	return mountain_zone[i * angle_cells + j] != 0


## 角度・軸方向のセルの flags(最も近いセル)。範囲外は 0。
func flags_at(angle_deg: float, axial: float) -> int:
	var rel := relative_deg(angle_deg)
	var half := sector_degrees * 0.5
	if absf(rel) >= half or absf(axial) >= length_m * 0.5:
		return 0
	var i := clampi(int((axial + length_m * 0.5) / (length_m / float(axial_cells))), 0, axial_cells - 1)
	var j := clampi(int((rel + half) / (sector_degrees / float(angle_cells))), 0, angle_cells - 1)
	return flags[i * angle_cells + j]


## 数(整数・小数)なら範囲に収めて返す。それ以外(null・文字列・配列・NaN・無限大)は default。
static func _num(v, lo: float, hi: float, default: float) -> float:
	if typeof(v) != TYPE_INT and typeof(v) != TYPE_FLOAT:
		return default
	var x := float(v)
	if is_nan(x) or is_inf(x):
		return default
	return clampf(x, lo, hi)
