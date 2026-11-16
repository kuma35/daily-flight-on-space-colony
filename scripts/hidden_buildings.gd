extends RefCounted
## The buildings the user chose to hide (user://hidden_buildings.cfg).
##
## JP: 非表示にした建物(地形の建物。LOD1 の箱・LOD2)の記録。個人の設定なのでリポジトリの外(`user://`)。
## 形式: 地形のフォルダ名ごとの節。`count` = その地形の建物の数(buildings.f32 の行数)、`rows` = 非表示の行番号(カンマ区切り)。
##
##   [kurashiki2]
##   count=2100
##   rows="12,34"
##
## 地形を作り直して建物の数が変わると、行番号が合わなくなるので、その地形の記録は無視する(警告)。
## `class_name` は付けない(`--script` の検査で認識されないため)。使う側は preload する。

## 保存先。検査が差し替えられるよう、変数にしてある。
static var path := "user://hidden_buildings.cfg"


## 地形 land の、非表示の行番号。count = 今の建物の数。記録が無い・数が合わないときは空。
static func load_rows(land: String, count: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK or not cfg.has_section(land):
		return out
	var saved := int(cfg.get_value(land, "count", -1))
	if saved != count:
		push_warning("非表示の建物の記録(%s。建物 %d 棟のとき)は、今の地形(%d 棟)と合わないので、使わない" % [land, saved, count])
		return out
	for token in str(cfg.get_value(land, "rows", "")).split(",", false):
		var row := int(token)
		if row >= 0 and row < count:
			out.append(row)
	return out


## 地形 land の、非表示の行番号を保存する(空なら、その地形の節を消す)。他の地形・書式の誤りのあるファイルは、上書きしない(false を返す)。
static func save_rows(land: String, rows: PackedInt32Array, count: int) -> bool:
	var cfg := ConfigFile.new()
	if FileAccess.file_exists(path) and cfg.load(path) != OK:
		push_warning("%s を読めない(書式の誤り?)。上書きしない" % path)
		return false
	if rows.is_empty():
		if cfg.has_section(land):
			cfg.erase_section(land)
	else:
		var sorted := rows.duplicate()
		sorted.sort()
		var parts: PackedStringArray = []
		for r in sorted:
			parts.append(str(r))
		cfg.set_value(land, "count", count)
		cfg.set_value(land, "rows", ",".join(parts))
	return cfg.save(path) == OK
