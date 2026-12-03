extends Node
## JP: フレーム時間の表示(画面の左上に 1 秒ごと、print は 5 秒ごと)。タッチ操作もここで持つ。
## `root` の子にして、場面(`SceneRouter` が差し替える)をまたいで残す。`flight_main.gd` が足す。

const TouchControls := preload("res://scripts/android/touch_controls.gd")
const SpecularOff := preload("res://scripts/android/specular_off.gd")

var _label: Label
var _times: PackedFloat64Array
var _gpu: PackedFloat64Array
var _cpu: PackedFloat64Array
var _last_usec := 0
var _since_show := 0.0
var _since_log := 0.0


func _ready() -> void:
	_use_system_cjk_font()
	DisplayServer.screen_set_keep_on(true)          # 画面の消灯を防ぐ(消灯→復帰のとき、Godot の Vulkan で落ちる(onActivityResumed)ことがある)
	var layer := CanvasLayer.new()
	layer.layer = 100
	add_child(layer)
	layer.add_child(TouchControls.new())
	add_child(SpecularOff.new())                    # 鏡面反射を切る(Adreno で黒・白に化けるため。specular_off.gd)
	_label = Label.new()
	_label.position = Vector2(420.0, 10.0)        # メニューのアイコン(拡大後は幅約 360px)の右
	_label.add_theme_font_size_override("font_size", 40)
	_label.add_theme_color_override("font_color", Color(1, 1, 0.3))
	_label.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	_label.add_theme_constant_override("outline_size", 8)
	layer.add_child(_label)
	RenderingServer.viewport_set_measure_render_time(get_tree().root.get_viewport_rid(), true)
	_last_usec = Time.get_ticks_usec()


func _process(delta: float) -> void:
	var now := Time.get_ticks_usec()
	var ms := (now - _last_usec) / 1000.0
	_last_usec = now
	var rid := get_tree().root.get_viewport_rid()
	_times.append(ms)
	_gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
	_cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(rid))
	_since_show += delta
	_since_log += delta
	if _since_show >= 1.0 and _label != null:
		_label.text = _summary(false)
		_since_show = 0.0
	if _since_log >= 5.0:
		print(_summary(true))
		_since_log = 0.0
		_times.clear()
		_gpu.clear()
		_cpu.clear()


func _summary(full: bool) -> String:
	if _times.is_empty():
		return ""
	var s := _times.duplicate()
	s.sort()
	var mean := 0.0
	for x in _times:
		mean += x
	mean /= _times.size()
	var p95: float = s[int(s.size() * 0.95)]
	var g := _gpu.duplicate()
	g.sort()
	var c := _cpu.duplicate()
	c.sort()
	var text := "%.1fms(%.0ffps) p95 %.1f 最悪 %.1f  GPU %.1f CPU %.1f" % [
		mean, 1000.0 / mean, p95, s[s.size() - 1], g[g.size() / 2], c[c.size() / 2]]
	if full:
		text = "飛行 " + text + "  メモリ %.0fMB" % (OS.get_static_memory_usage() / 1048576.0)
	return text


## Android は、Godot が `/system/etc/fonts.xml` を読めず、日本語の字が出ない(■ になる)。
## 端末のフォントのファイルを直接読んで、既定のフォントにする(日本語 = Noto CJK、記号 ☰ ✈ ✎ = Noto Sans Symbols)。
func _use_system_cjk_font() -> void:
	var base: FontFile = null
	for path in ["/system/fonts/NotoSansCJK-Regular.ttc", "/system/fonts/NotoSerifCJK-Regular.ttc"]:
		if FileAccess.file_exists(path):
			var f := FontFile.new()
			if f.load_dynamic_font(path) == OK:
				base = f
				break
	if base == null:
		return
	var fallbacks: Array[Font] = []
	for path in ["/system/fonts/NotoSansSymbols-Regular-Subsetted.ttf", "/system/fonts/NotoSansSymbols-Regular-Subsetted2.ttf"]:
		if FileAccess.file_exists(path):
			var g := FontFile.new()
			if g.load_dynamic_font(path) == OK:
				fallbacks.append(g)
	base.fallbacks = fallbacks
	ThemeDB.fallback_font = base
	ThemeDB.get_default_theme().default_font = base
