extends RefCounted
## The buildings the user chose to hide (user://hidden_buildings.cfg).
##
## JP: 非表示にした建物(地形の建物。LOD1 の箱・LOD2)の記録。個人の設定なのでリポジトリの外(`user://`)。
## 形式: 地形のフォルダ名ごとの節。`count` = その地形の建物の数(buildings.f32 の行数)、`rows` = 非表示の行番号(カンマ区切り)、
## `offsets` = 底の高さの調節(「行:調節量 m:基準の番号」のカンマ区切り。調節量 > 0 は上げる。基準の番号は `ColonyProps.REF_NAMES`)。
##
##   [kurashiki2]
##   count=2100
##   rows="12,34"
##   offsets="56:3.5:5,78:-1.0:6"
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


## 地形 land の、底の高さの調節。行番号 → Vector2(調節量 m, 基準の番号)。count が合わない・記録が無いときは空。
static func load_offsets(land: String, count: int) -> Dictionary:
	var out := {}
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK or not cfg.has_section(land) or int(cfg.get_value(land, "count", -1)) != count:
		return out
	for token in str(cfg.get_value(land, "offsets", "")).split(",", false):
		var parts := token.split(":")
		if parts.size() < 2:
			continue
		var row := int(parts[0])
		if row >= 0 and row < count and str(parts[1]).is_valid_float():
			out[row] = Vector2(float(parts[1]), clampi(int(parts[2]) if parts.size() > 2 else 0, 0, 6))       # 基準の番号は 0〜6(`ColonyProps.REF_NAMES`)
	return out


## 地形 land の、非表示の行番号を保存する(底の高さの調節は、そのまま残す)。`save_land` を見よ。
static func save_rows(land: String, rows: PackedInt32Array, count: int) -> bool:
	return save_land(land, rows, load_offsets(land, count), count)


## 地形 land の、非表示の行番号 rows と、底の高さの調節 offsets(行番号 → Vector2(m, 基準の番号))を保存する。両方が空なら、その地形の節を消す。
## 他の地形・書式の誤りのあるファイルは、上書きしない(false を返す)。
static func save_land(land: String, rows: PackedInt32Array, offsets: Dictionary, count: int) -> bool:
	var cfg := ConfigFile.new()
	if FileAccess.file_exists(path) and cfg.load(path) != OK:
		push_warning("%s を読めない(書式の誤り?)。上書きしない" % path)
		return false
	if rows.is_empty() and offsets.is_empty():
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
		var keys := offsets.keys()
		keys.sort()
		var offs: PackedStringArray = []
		for r in keys:
			var v: Vector2 = offsets[r]
			offs.append("%d:%.2f:%d" % [int(r), v.x, int(v.y)])
		cfg.set_value(land, "offsets", ",".join(offs))
	return cfg.save(path) == OK
