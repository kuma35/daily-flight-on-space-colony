extends RefCounted
## The terrain fields of all land sectors (up to three: sectors 0, 2, 4).
##
## JP: 陸のセクタごとの地形(`terrain_field.gd`)をまとめたもの。倉敷(セクタ 0)・奥多摩(2)・豊橋(4)など、最大 3 枚。
## `ColonyShell.terrain` はこれ(地形が 1 枚も無ければ null)。飛行の衝突判定は `ground_at(pos)` を呼ぶだけでよい
## (角度から、そのセクタの地形を選ぶ。どの地形にも入らない所は 0 = 平らな床)。
##
## 置き場所: `<base_dir>/<名前>/` の中に meta.json があるフォルダを、すべて読む(名前の順。メッシュ・建物のデータもそこ)。
## `meta.json` の `sector` で、どのセクタに置くかが決まる。同じセクタを 2 つが主張したら、後のものは警告を出して読まない。
## `class_name` は付けない(`--script` の検査で認識されないため)。

const FieldScript = preload("res://scripts/terrain_field.gd")

var fields: Array = []                   ## 読み込んだ TerrainField(`dir` にフォルダ)。
## 端の山(`end_mountain.gd`)。{"em": EndMountain, "end_x": 端の x, "inward": 端から内側へ向かう向き(南 = +1、北 = −1)}。
## 陸の地形と、**高い方**を地面とする。陸は、山の範囲で山の下へ沈めてある(`end_mountain.gd` の `merge_into_field`。SPECS/end-mountain.md)。
var end_mountains: Array = []
## 端の山を使うか(メニューの「端の山を表示」)。false なら、山の高度は 0・山の範囲は無い・陸は原本の高さ。
var mountain_active := true


## base_dir の下の地形をすべて読む(only_names が空でなければ、そのフォルダ名だけ)。1 枚以上読めたら true。
func load_base(base_dir: String, only_names := PackedStringArray()) -> bool:
	if not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(base_dir)):
		return false
	var names := DirAccess.get_directories_at(base_dir)
	names.sort()
	for n in names:
		if not only_names.is_empty() and not (n in only_names):
			continue
		var d := base_dir.path_join(n)
		if not FileAccess.file_exists(d.path_join("meta.json")):
			continue
		var field = FieldScript.new()
		if not field.load(d):
			continue
		if field_for_sector(field.sector) != null:
			push_warning("地形のセクタ %d が重複している(後のものは読まない): %s" % [field.sector, d])
			continue
		fields.append(field)
	return not fields.is_empty()


## 配列から設定する(検査用)。
func add_field(field) -> void:
	fields.append(field)


## セクタ index の地形。無ければ null。
func field_for_sector(index: int):
	for f in fields:
		if f.sector == index:
			return f
	return null


## 各セクタの地形の course.json(リング・バルーンのどちらかがあるもの)。セクタの小さい順。
func courses() -> Array:
	var out: Array = []
	for f in fields:
		if not f.course.is_empty() and (not f.course["rings"].is_empty() or not f.course["balloons"].is_empty()):
			out.append(f.course)
	out.sort_custom(func(a, b): return a["sector"] < b["sector"])
	return out


func has_sector(index: int) -> bool:
	return field_for_sector(index) != null


## 角度 angle_deg(度)の位置が属するセクタ(0〜5)。
static func sector_at(angle_deg: float) -> int:
	return int(floor(wrapf(angle_deg + 30.0, 0.0, 360.0) / 60.0)) % 6


## 置かれている空港(`TerrainField.airport`。置けない場所のものは null に戻してある)。セクタの小さい順。
func airports() -> Array:
	var out: Array = []
	for f in fields:
		if f.airport != null:
			out.append(f.airport)
	out.sort_custom(func(a, b): return a.sector < b.sector)
	return out


## 角度・軸方向が、空港の範囲(建物を隠す余裕つき)か。
func in_airport_zone(angle_deg: float, axial: float, extra := 0.0) -> bool:
	for f in fields:
		if f.airport != null and f.airport.in_zone(angle_deg, axial, extra):
			return true
	return false


## 全空港の ILS の進入(`Airport.ils_approaches`)。空港の名前(陸のフォルダ名を大文字に)を "airport" に足す。セクタの小さい順。
func ils_approaches() -> Array:
	var out: Array = []
	for a in airports():
		var f = field_for_sector(a.sector)
		var airport_name: String = f.dir.get_file().to_upper() if f != null else ""
		for ap in a.ils_approaches():
			ap["airport"] = airport_name
			out.append(ap)
	return out


## 角度・軸方向の接地面(車輪の接地・墜落の判定。`f16_gear.gd`): {"kind": "paved" / "grass" / "ground"、"lift": 見えている面の、地面からの重ね高さ(m)}。
## 空港の敷地の中は、舗装・芝(重ね高さ 0.27 / 0.25 / 0.15 m)。それ以外は、"ground"(重ね 0)。
func surface_info(angle_deg: float, axial: float) -> Dictionary:
	for f in fields:
		if f.airport != null:
			var s: Dictionary = f.airport.surface_at(angle_deg, axial)
			if s["kind"] != "":
				return s
	return {"kind": "ground", "lift": 0.0}


## 端の山を足す(`ColonyShell` が、読み込んだら呼ぶ)。
func add_end_mountain(em, end_x: float, inward: float) -> void:
	end_mountains.append({"em": em, "end_x": end_x, "inward": inward})


## 端の山を使う・使わないにする(陸の高さを、沈めた高さ・原本に切り替える)。メッシュの作り直しは、呼ぶ側(`ColonyShell`)。
func set_mountain_active(on: bool) -> void:
	mountain_active = on
	for f in fields:
		f.use_mountain(on)


## 端の山の高度(m。床から)。どの山にも入らない(端から d < 0 か、山の範囲の外)なら 0。
func mountain_altitude(angle_deg: float, axial: float) -> float:
	var h := 0.0
	if not mountain_active:
		return 0.0
	for m in end_mountains:
		var d: float = (axial - float(m["end_x"])) * float(m["inward"])
		if d >= 0.0:
			h = maxf(h, m["em"].altitude_at(angle_deg, d))
	return h


## 端の山の、見えている面の高さ(`EndMountain.surface_altitude_at`)。どの山にも入らなければ 0。
func mountain_surface_altitude(angle_deg: float, axial: float) -> float:
	var h := 0.0
	if not mountain_active:
		return 0.0
	for m in end_mountains:
		var d: float = (axial - float(m["end_x"])) * float(m["inward"])
		if d >= 0.0:
			h = maxf(h, m["em"].surface_altitude_at(angle_deg, d))
	return h


## 角度・軸方向が、端の山の範囲(陸を山の下へ沈めた所)か。窓のセクタ(陸の地形が無い)は、山の麓までを範囲とする(山の高度 > 0)。
func in_mountain_zone(angle_deg: float, axial: float) -> bool:
	if not mountain_active:
		return false
	var f = field_for_sector(sector_at(angle_deg))
	if f != null:
		return f.in_mountain_zone(angle_deg, axial)
	return mountain_altitude(angle_deg, axial) > 0.5


## 角度・軸方向の地面の高さ(m。床から)。地形のあるセクタと、端の山の高い方。どちらも無ければ 0。
func ground_altitude(angle_deg: float, axial: float) -> float:
	var f = field_for_sector(sector_at(angle_deg))
	var h: float = f.ground_altitude(angle_deg, axial) if f != null else 0.0
	return maxf(h, mountain_altitude(angle_deg, axial)) if not end_mountains.is_empty() else h


## 角度・軸方向の、見えている地面の高さ(`TerrainField.surface_altitude`)と、端の山の高い方。どちらも無ければ 0。
func surface_altitude(angle_deg: float, axial: float) -> float:
	var f = field_for_sector(sector_at(angle_deg))
	var h: float = f.surface_altitude(angle_deg, axial) if f != null else 0.0
	return maxf(h, mountain_surface_altitude(angle_deg, axial)) if not end_mountains.is_empty() else h


## 位置 pos(ワールド座標)の真下の、見えている地面の高さ(m。床から)。
func surface_at(pos: Vector3) -> float:
	return surface_altitude(rad_to_deg(atan2(-pos.y, -pos.z)), pos.x)


## 位置 pos(ワールド座標)の真下の地面の高さ(m。床から)。
func ground_at(pos: Vector3) -> float:
	return ground_altitude(rad_to_deg(atan2(-pos.y, -pos.z)), pos.x)
