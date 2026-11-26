extends SceneTree
## JP: 倉敷の LOD2(user://terrain/kurashiki/lod2/)の負荷を測る。描画するので headless では動かない。
##
##   DISPLAY=:0 godot4 --path . --script res://tools/checks/lod2_perf.gd --resolution 1280x720
##   LOD2_LAND=toyohashi DISPLAY=:0 godot4 ...(地形の名前。既定は kurashiki。その地形の lod2/ の、中ほどの建物の手前の上空から飛ぶ)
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
var _mem := []                        # 位相ごとの [テクスチャのメモリ MB、ビデオメモリ MB、描画の呼び出し回数、物体数]
var _start_ms := 0


func _initialize() -> void:
	root.get_node("UiState").start_mode = 0                      # 利用者の ui.cfg の「出発」(滑走路)に依らない(空中の出発で検査する)
	var land := OS.get_environment("LOD2_LAND") if OS.get_environment("LOD2_LAND") != "" else "kurashiki"
	var jp := "user://terrain/%s/lod2/lod2.json" % land
	if not FileAccess.file_exists(jp):
		print("LOD2 のデータが無いので、飛ばす: ", jp)
		quit()
		return
	# JP: 開始位置 = その地形の LOD2 の建物を軸方向に並べた、中ほどの建物の 400 m 手前、高度 250 m(角度 = セクタの中心 + θ)
	var lod = JSON.parse_string(FileAccess.get_file_as_string(jp))
	var meta = JSON.parse_string(FileAccess.get_file_as_string("user://terrain/%s/meta.json" % land))
	var bl: Array = lod["buildings"]
	bl.sort_custom(func(x, y): return float(x["a"]) < float(y["a"]))
	var mid: Dictionary = bl[bl.size() / 2]
	var parts_n := 0
	var tris := 0
	for b in bl:
		parts_n += b["parts"].size()
		for p in b["parts"]:
			tris += p["indices"].size() / 3
	print("LOD2: 建物 %d 棟、部品 %d、三角形 %d" % [bl.size(), parts_n, tris])
	_start_ms = Time.get_ticks_msec()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	root.get_node("UiState").cfg_path = "user://ui_check.cfg"
	root.get_node("TimeState").set_hour(12.0)
	root.get_node("TimeState").time_scale = 0.0
	var cfg := ConfigFile.new()
	cfg.set_value("f16_start", "angle_deg", float(meta["sector"]) * 60.0 + float(mid["theta"]))
	cfg.set_value("f16_start", "axial_m", float(mid["a"]) - 400.0)
	cfg.set_value("f16_start", "altitude_m", 250.0)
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
		_mem.append([Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0, Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0,
			Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME), Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)])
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
	for i in _results.size():
		var m: Array = _mem[i]
		print(_results[i], " | テクスチャ %.0f MB、ビデオ %.0f MB、描画呼び出し %d、物体 %d" % [m[0], m[1], int(m[2]), int(m[3])])
	print("目標 %.1f ms(24 fps)" % TARGET_MS)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(DEV_CFG))
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://ui_check.cfg"))
	quit()
