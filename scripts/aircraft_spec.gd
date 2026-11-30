extends RefCounted
## Aircraft type specs: data/aircraft/<name>.json (mass, wing area, thrust, control limits ...).
##
## JP: 機種ごとの諸元(2026-11-30)。キーは `F16Flight` の変数名の小文字(`mass`・`wing_area` など)。
## `F16Flight.apply_spec()` が、同じ名前の変数へ入れる。`name`・`label`・`length_m`・`aero`・`thrust` は、他の層(外観・空力・推力)が読む。
## F-16 の既定値は `F16Flight` に残してあり、`f16.json` は、その値と同じ(`tools/checks/aircraft_spec_check.gd` が照合する)。
## `class_name` は付けない(`--script` の検査で認識されないため)。使う側は preload する。

## 諸元の置き場。検査が、別の場所に差し替える。
static var dir := "res://data/aircraft/"
const DEFAULT_NAME := "f16"
## F-16 の右に並ぶ、追加の機種(メニューのトグル・Alt+5 以降。2026-11-30 user 指示)。[id, 表示名]。順がそのまま、トグルとキーの順。
## 機体を足すときは、ここと `data/aircraft/<id>.json`(諸元)と、外観の取り込み(`tools/models/`)を足す。
const EXTRA := [["f4ej", "F-4EJ"], ["a6m", "零戦"], ["spad13", "SPAD XIII"], ["uh1j", "UH-1J"]]
const AircraftVisual := preload("res://scripts/aircraft_visual.gd")


## 諸元を読む。無い・壊れているときは、空の Dictionary(警告)。
static func load_spec(spec_name: String) -> Dictionary:
	if spec_name.is_empty() or "/" in spec_name or "." in spec_name or ":" in spec_name:
		push_warning("機種の名前が不正: %s" % spec_name)
		return {}
	var path := dir + spec_name + ".json"
	if not FileAccess.file_exists(path):
		push_warning("機種の諸元が無い: %s" % path)
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(parsed) != TYPE_DICTIONARY:
		push_warning("機種の諸元を読めない: %s" % path)
		return {}
	return parsed


## 同梱の機種の名前の一覧(並びは名前順)。
static func list_names() -> PackedStringArray:
	var out := PackedStringArray()
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".json"):
			out.append(f.get_basename())
	out.sort()
	return out


## 追加の機種の id の一覧(EXTRA の順)。
static func extra_ids() -> PackedStringArray:
	var out := PackedStringArray()
	for e in EXTRA:
		out.append(e[0])
	return out


## 追加の機種の表示名。知らない id は id のまま。
static func label(id: String) -> String:
	for e in EXTRA:
		if e[0] == id:
			return e[1]
	return id


## 起動後の最初の判定を覚える(メニューは場面ごとに作り直されるが、判定は起動時に 1 度だけ。user 決定 2026-11-30)。
static var _startup_cache := {}


static func is_available_at_startup(id: String) -> bool:
	if not _startup_cache.has(id):
		_startup_cache[id] = is_available(id)
	return _startup_cache[id]


## 追加の機種が選べるか: **飛行データ(諸元の json)と外観(`visual` のフォルダにモデル)の両方が揃っているとき**(2026-11-30 user 決定)。
## 揃っていなければ、メニューのトグルを薄くし、Alt+数字のキーも効かせない。起動時に 1 度だけ調べる(実行中にフォルダを足しても、次の起動から)。
static func is_available(id: String) -> bool:
	if not FileAccess.file_exists(dir + id + ".json"):
		return false
	var spec := load_spec(id)
	var visual := String(spec.get("visual", ""))
	return not spec.is_empty() and visual != "" and AircraftVisual.list_models().has(visual)
