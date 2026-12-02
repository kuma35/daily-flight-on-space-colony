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
	"shadows": {
		"default": 1.0,
		"min": 0.0,
		"max": 1.0,
		"label": "影(太陽の影)",
		"effect": "0.5 以上で太陽の影を描く。0 で影を描かない(機体や建物の影が出ない)。GPU とメモリを節約する。Android の実機では、機体の影が真っ黒な四角に化けた。場面に入る前の値が使われる。",
	},
	"photo_scale": {
		"default": 1.0,
		"min": 0.125,
		"max": 1.0,
		"label": "航空写真の解像度",
		"effect": "地形の航空写真(各都市 15000×1571)を、読み込むときに縮める。0.5 でメモリが約 1/4。小さくするとメモリが減るが、地上の写真が粗くなる。場面に入る前の値が使われる(入ったあとに変えても、次に入るまで反映されない)。",
	},
	"missile_scale": {
		"default": 8.0,
		"min": 1.0,
		"max": 40.0,
		"label": "ミサイルの見た目の大きさ(倍率)",
		"effect": "飛んでいるミサイルの絵を実物(全長 3 m)の何倍で描くか。当たり判定は変わらない。大きいほど遠くから見えるが、形は粗い。",
	},
	"enemy_gun_damage": {
		"default": 3.0,
		"min": 0.1,
		"max": 100.0,
		"label": "敵機のガン 1 発の命中ダメージ(%)",
		"effect": "敵機のガンが自機に当たったとき、1 発あたりに増える自機のダメージ(100 % で墜落)。大きいほど死にやすい。",
	},
	"enemy_missile_damage": {
		"default": 30.0,
		"min": 0.1,
		"max": 100.0,
		"label": "敵機のミサイル 1 発の命中ダメージ(%)",
		"effect": "敵機のミサイルが自機に当たったときのダメージ(100 % で墜落)。敵機のミサイルは未実装で、今は開発用キー F10 だけが使う。",
	},
	"explosion_scale": {
		"default": 2.0,
		"min": 0.5,
		"max": 10.0,
		"label": "爆発の大きさ(倍率)",
		"effect": "敵機を撃墜したときの爆発の絵の大きさ(基準の半径 30 m に掛ける)。見た目だけ。",
	},
	"smoke_scale": {
		"default": 8.0,
		"min": 1.0,
		"max": 40.0,
		"label": "ミサイルの煙の太さ(倍率)",
		"effect": "ミサイルの軌跡の煙の太さの倍率。見た目だけで、当たり判定は変わらない。",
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
