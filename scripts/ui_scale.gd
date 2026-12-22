extends Node
## JP: 小さい窓で、UI・HUD の文字が縮まないようにする(2026-12-23 user 指示。仕様は SPECS/ui-scale.md)。
## project.godot のストレッチ(1920x1080 基準・canvas_items・expand)は、窓が小さいと文字も縮める。
## ここで content_scale_factor を掛けて、打ち消す。
##   - 1920x1080 以上の窓: 何もしない(大きい画面の拡大は、ストレッチのまま)
##   - 小さい窓: 文字を 1920x1080 のときと同じ px にする。推奨最小(1024x768)より小さい窓は、そこから縮める
## Android(専用の拡大がある)と、動画の書き出し用の子プロセス(1920x1080 固定)では、何もしない。
## 参考にする側は `is_small()` と `changed`。

## 小さい画面の配置にするか(is_small)が変わったかもしれないときに出す。
signal changed

const BASE := Vector2(1920.0, 1080.0)
## 推奨最小の窓。これより小さい窓は、全体を縮める。
const MIN_SIZE := Vector2(1024.0, 768.0)
## 論理画面が、これより狭い・低いと「小さい画面」(HUD の配置・操作説明の既定が変わる)。
## JP: 最大化した fullHD は、タスクバーの分だけ低いので、1080 ではなく余裕を持たせる。
const SMALL_BELOW := Vector2(1600.0, 900.0)
const ARG_WINDOW := "--window="


func _ready() -> void:
	if OS.has_feature("android") or ReplayExport.is_child:
		return
	get_tree().root.size_changed.connect(_update)
	_update()
	for a in OS.get_cmdline_user_args():
		if a.begins_with(ARG_WINDOW):
			_open_window(a.trim_prefix(ARG_WINDOW))


## 確認用: `godot4 --path . -- --window=1024x768` で、その大きさの窓にする。
## JP: project.godot が最大化で起動するので、`--windowed --resolution` は効かない。起動直後は最大化が戻るので、少し待つ。
func _open_window(text: String) -> void:
	var p := text.split("x")
	if p.size() != 2 or int(p[0]) <= 0 or int(p[1]) <= 0:
		push_warning("%s は 幅x高さ で指定する: %s" % [ARG_WINDOW, text])
		return
	for i in 5:
		await get_tree().process_frame
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_size(Vector2i(int(p[0]), int(p[1])))


## 窓の大きさから、content_scale_factor の値を返す(JP: 純粋な計算。検査からも使う)。
static func factor_for(window: Vector2) -> float:
	var base := minf(window.x / BASE.x, window.y / BASE.y)
	if base >= 1.0 or base <= 0.0:
		return 1.0
	var want := minf(1.0, minf(window.x / MIN_SIZE.x, window.y / MIN_SIZE.y))     # 画面の 1 px = 論理の何倍で出すか
	return maxf(1.0, want / base)


## 小さい画面(HUD の配置などを替える)か。Android は、いつも false。
func is_small() -> bool:
	if OS.has_feature("android"):
		return false
	var size := get_tree().root.get_visible_rect().size
	return size.x < SMALL_BELOW.x or size.y < SMALL_BELOW.y


## 画面の中央に置く長い説明文を、小さい画面でだけ画面の幅で折り返す(大きい画面は、今のまま)。
func fit_label(label: Label) -> void:
	label.add_to_group(&"ui_fit")                # 窓の大きさが変わったら、_update で合わせ直す
	var small := is_small()
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if small else TextServer.AUTOWRAP_OFF
	label.custom_minimum_size.x = label.get_viewport_rect().size.x - 40.0 if small else 0.0


func _update() -> void:
	var root := get_tree().root
	var f := factor_for(Vector2(root.size))
	if not is_equal_approx(root.content_scale_factor, f):
		root.content_scale_factor = f            # JP: 変わったときだけ(設定すると size_changed がまた出ることがある)
	for label in get_tree().get_nodes_in_group(&"ui_fit"):
		fit_label(label)
	changed.emit()
