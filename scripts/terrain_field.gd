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


## ディレクトリから読む。無い・壊れているときは false(壊れているときは、理由を警告に出す)。
## JP: 使い方: `var f = preload("res://scripts/terrain_field.gd").new(); if f.load(dir): ...`
## (`class_name` を付けず、静的な生成関数も持たない。`--script` の検査で `class_name` が認識されないため)
func load(dir: String) -> bool:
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
	return true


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


## 位置 pos(ワールド座標)の真下の地面の高さ(m。床から)。
func ground_at(pos: Vector3) -> float:
	return ground_altitude(rad_to_deg(atan2(-pos.y, -pos.z)), pos.x)


## 角度・軸方向のセルの flags(最も近いセル)。範囲外は 0。
func flags_at(angle_deg: float, axial: float) -> int:
	var rel := relative_deg(angle_deg)
	var half := sector_degrees * 0.5
	if absf(rel) >= half or absf(axial) >= length_m * 0.5:
		return 0
	var i := clampi(int((axial + length_m * 0.5) / (length_m / float(axial_cells))), 0, axial_cells - 1)
	var j := clampi(int((rel + half) / (sector_degrees / float(angle_cells))), 0, angle_cells - 1)
	return flags[i * angle_cells + j]
