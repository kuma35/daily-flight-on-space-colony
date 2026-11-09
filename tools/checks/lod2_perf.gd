extends SceneTree
## JP: 倉敷の LOD2(user://terrain/kurashiki/lod2/)の負荷を測る。描画するので headless では動かない。
##
##   DISPLAY=:0 godot4 --path . --script res://tools/checks/lod2_perf.gd --resolution 1280x720
##
## 場面の読み込み時間(LOD2 のデータ・テクスチャの読み込みを含む)と、フレーム時間(詳細版 ON と OFF(箱))を測る。
## 美観地区の上空(高度 150 m)から軸方向へ飛ぶ(自機は動く)。目標は約 24fps(約 41.7 ms)。垂直同期オフ、正午。
## 専用の user://dev_lod2_perf.cfg と user://ui_check.cfg を使い、利用者の dev.cfg・ui.cfg は触らない。

const DEV_CFG := "user://dev_lod2_perf.cfg"
const WARMUP := 60
const MEASURE := 180
const TARGET_MS := 1000.0 / 24.0

var _scene: Node
var _frame := 0
var _phase := 0                       # 0 = 詳細版 ON、1 = OFF
var _last_usec := 0
var _times := PackedFloat64Array()
var _load_ms := 0.0
var _results := []


func _initialize() -> void:
	if not FileAccess.file_exists("user://terrain/kurashiki/lod2/lod2.json"):
		print("LOD2 のデータが無いので、飛ばす")
		quit()
		return
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	root.get_node("UiState").cfg_path = "user://ui_check.cfg"
	root.get_node("TimeState").set_hour(12.0)
	root.get_node("TimeState").time_scale = 0.0
	var cfg := ConfigFile.new()
	cfg.set_value("f16_start", "angle_deg", -10.7)
	cfg.set_value("f16_start", "axial_m", 6200.0)
	cfg.set_value("f16_start", "altitude_m", 150.0)
	cfg.set_value("f16_start", "speed_ms", 150.0)
	cfg.set_value("f16_start", "heading", 1)
	cfg.save(DEV_CFG)
	var t0 := Time.get_ticks_usec()
	_scene = load("res://scenes/f16.tscn").instantiate()
	_scene.dev_cfg_path = DEV_CFG
	root.add_child(_scene)
	_load_ms = (Time.get_ticks_usec() - t0) / 1000.0
	root.get_node("UiState").set_building_detail(true)


func _process(_delta: float) -> bool:
	_frame += 1
	var now := Time.get_ticks_usec()
	if _frame > WARMUP:
		_times.append((now - _last_usec) / 1000.0)
	_last_usec = now
	if _frame == WARMUP + MEASURE:
		_results.append(_summary(_phase))
		_times.clear()
		_frame = 0
		_phase += 1
		if _phase == 1:
			root.get_node("UiState").set_building_detail(false)
		else:
			_finish()
	return false


func _summary(phase: int) -> String:
	var sorted := _times.duplicate()
	sorted.sort()
	var sum := 0.0
	for t in _times:
		sum += t
	return "%s: 平均 %.1f ms(%.0f fps)、p95 %.1f ms、最悪 %.1f ms" % [
		"詳細版 ON " if phase == 0 else "OFF(箱)  ", sum / _times.size(), 1000.0 / (sum / _times.size()), sorted[int(sorted.size() * 0.95)], sorted[sorted.size() - 1]]


func _finish() -> void:
	print("場面の読み込み(LOD2 のデータ・テクスチャを含む): %.0f ms" % _load_ms)
	for r in _results:
		print(r)
	print("目標 %.1f ms(24 fps)" % TARGET_MS)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(DEV_CFG))
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://ui_check.cfg"))
	quit()
