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


## 角度・軸方向の地面の高さ(m。床から)。地形のあるセクタだけ。それ以外は 0。
func ground_altitude(angle_deg: float, axial: float) -> float:
	var f = field_for_sector(sector_at(angle_deg))
	return f.ground_altitude(angle_deg, axial) if f != null else 0.0


## 角度・軸方向の、見えている地面の高さ(`TerrainField.surface_altitude`)。地形のないセクタは 0。
func surface_altitude(angle_deg: float, axial: float) -> float:
	var f = field_for_sector(sector_at(angle_deg))
	return f.surface_altitude(angle_deg, axial) if f != null else 0.0


## 位置 pos(ワールド座標)の真下の、見えている地面の高さ(m。床から)。
func surface_at(pos: Vector3) -> float:
	return surface_altitude(rad_to_deg(atan2(-pos.y, -pos.z)), pos.x)


## 位置 pos(ワールド座標)の真下の地面の高さ(m。床から)。
func ground_at(pos: Vector3) -> float:
	return ground_altitude(rad_to_deg(atan2(-pos.y, -pos.z)), pos.x)
