extends Node
## Per-item quality settings, saved to user://.
##
## JP: 重い処理の簡略化を、個別項目で切り替えるための設定(SPEC.md 開発原則)。
## プリセットは持たない。項目は計測して重いと分かったものだけ ITEMS に足す。
## 保存先は user://settings.cfg(ConfigFile)。無い・壊れている・知らない項目のときは既定値を使う。
## 見た目や挙動への反映は _apply() に集める。設定画面(menu_ui)への組み込みは未実装。
## 今は float の項目だけに対応している(int・bool の項目を足すときは _clamped() も広げる)。

signal changed(key: String, value: Variant)

const PATH := "user://settings.cfg"
const SECTION := "quality"

## 項目の定義。key -> {default, min, max, label, effect}
## effect は設定画面に出す「何を省くか」の一文(開発原則)。
const ITEMS := {
	"render_scale": {
		"default": 1.0,
		"min": 0.25,
		"max": 1.0,
		"label": "3D描画の解像度",
		"effect": "3D の描画解像度を下げる。HUD などの 2D は画面の解像度のまま。小さくすると軽くなるが、遠景が粗くなる。",
	},
}

var _values := {}
## テストで差し替えられるよう、保存先は変数にしてある。
var path := PATH


func _ready() -> void:
	load_settings()


## 既定値に戻したうえで、ファイルがあれば読み込む。
func load_settings() -> void:
	for key in ITEMS:
		_values[key] = ITEMS[key]["default"]
	var file := ConfigFile.new()
	if file.load(path) == OK:
		for key in ITEMS:
			if file.has_section_key(SECTION, key):
				_values[key] = _clamped(key, file.get_value(SECTION, key))
	for key in ITEMS:
		_apply(key)


func save_settings() -> Error:
	var file := ConfigFile.new()
	for key in ITEMS:
		file.set_value(SECTION, key, _values[key])
	return file.save(path)


func get_value(key: String) -> Variant:
	assert(ITEMS.has(key), "unknown setting: %s" % key)
	return _values[key]


## 値を設定して反映する。範囲外は範囲内へ丸める。保存は save_settings() で明示的に行う。
func set_value(key: String, value: Variant) -> void:
	assert(ITEMS.has(key), "unknown setting: %s" % key)
	_values[key] = _clamped(key, value)
	_apply(key)
	changed.emit(key, _values[key])


func _clamped(key: String, value: Variant) -> Variant:
	var item: Dictionary = ITEMS[key]
	# JP: ファイルが手で書き換えられて数値でない・NaN のときは既定値に戻す。
	# int(例: render_scale=0)は float として扱い、範囲内へ丸める(既定値の最高品質に化けさせない)。
	if typeof(value) != TYPE_FLOAT and typeof(value) != TYPE_INT:
		return item["default"]
	if not is_finite(float(value)):
		return item["default"]
	return clampf(float(value), item["min"], item["max"])


func _apply(key: String) -> void:
	match key:
		"render_scale":
			var viewport := get_tree().root if is_inside_tree() else null
			if viewport != null:
				viewport.scaling_3d_scale = _values[key]
