extends SceneTree
## JP: 地形の航空写真の解像度(photo.webp の画素数)による、負荷の違いを測る(倉敷。2026-11-14)。
## 場面の生成時間、フレーム時間、テクスチャのメモリを、6 m 版と 2 m 版で比べる。描画するので headless では動かない。
##
##   DISPLAY=:0 godot4 --path . --script res://tools/checks/terrain_photo_perf.gd --resolution 1280x720
##
## 事前に、比較用の地形フォルダを作っておく(実データの `user://terrain/` は触らない):
##   user://terrain_photo_6m/kurashiki/  = user://terrain/kurashiki/ のコピー(写真は 6 m)
##   user://terrain_photo_2m/kurashiki/  = 同じコピーで、photo.webp だけ 2 m 版に差し替えたもの
##     2 m 版: python3 -I tools/gsi/photo_bake.py <帯のコピー> <地域格子> --name kurashiki_cyl_2m --cell 2 --zoom 16 --db <DB のコピー>
## 各ケースの描画を user://terrain_photo_perf_<名前>.png に保存する(同じ位置・向きで、見え方を比べる)。
## 専用の user://dev_terrain_photo_perf.cfg を書き、終わったら消す(利用者の dev.cfg は触らない)。

const WARMUP_FRAMES := 60
const MEASURE_FRAMES := 240
const SHOT_FRAME := 100             # 読み込み中ダイアログが消えてから撮る
const TARGET_MS := 1000.0 / 24.0
const DEV_CFG := "user://dev_terrain_photo_perf.cfg"
const LoadTimer = preload("res://scripts/load_timer.gd")
const ALL_CASES := [["6m", "user://terrain_photo_6m"], ["2m", "user://terrain_photo_2m"]]
const ALTITUDE_M := 100.0           # 低空(写真の粗さが見える高さ)

var CASES := ALL_CASES              # 環境変数 PHOTO_CASE(0 / 1)があれば、そのケースだけ(ケースごとに別の起動 = メモリを混ぜない)
var _scene: Node
var _t0 := 0
var _first_ms := 0
var _index := 0
var _frame := 0
var _last_usec := 0
var _times := PackedFloat64Array()
var _build_ms := 0.0
var _mem0 := {}


func _initialize() -> void:
	root.get_node("UiState").start_mode = 0                      # 利用者の ui.cfg の「出発」(滑走路)に依らない(空中の出発で検査する)
	if OS.get_environment("PHOTO_CASE") != "":
		CASES = [ALL_CASES[int(OS.get_environment("PHOTO_CASE"))]]
	for c in CASES:
		if not FileAccess.file_exists("%s/kurashiki/meta.json" % c[1]):
			print("比較用の地形フォルダが無いので、飛ばす: %s" % c[1])
			quit()
			return
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	var cfg := ConfigFile.new()
	cfg.set_value("f16_start", "angle_deg", 0.0)          # 倉敷(セクタ 0 の中心)
	cfg.set_value("f16_start", "axial_m", -2000.0)
	cfg.set_value("f16_start", "altitude_m", ALTITUDE_M)
	cfg.set_value("f16_start", "heading", 1)
	cfg.save(DEV_CFG)
	_start_case()


func _mem() -> Dictionary:
	return {
		"static_mb": OS.get_static_memory_usage() / 1048576.0,
		"tex_mb": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED) / 1048576.0,
		"vid_mb": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED) / 1048576.0,
	}


func _start_case() -> void:
	_scene = load("res://scenes/f16.tscn").instantiate()
	_scene.dev_cfg_path = DEV_CFG
	var shell: Node = _scene.get_node("ColonyShell")
	shell.terrain_dir = CASES[_index][1]
	shell.terrain_names = PackedStringArray(["kurashiki"])
	_mem0 = _mem()
	OS.set_environment("LOAD_TIMING", "1")
	LoadTimer._on = true
	LoadTimer.start("terrain_photo_perf %s" % CASES[_index][0])
	_t0 = Time.get_ticks_msec()
	root.add_child(_scene)                  # 場面の生成(_ready。地形・写真・建物)
	_build_ms = Time.get_ticks_msec() - _t0
	_frame = 0
	_times.clear()
	_last_usec = Time.get_ticks_usec()


func _process(_delta: float) -> bool:
	var now := Time.get_ticks_usec()
	_frame += 1
	if _frame > WARMUP_FRAMES:
		_times.append((now - _last_usec) / 1000.0)
	_last_usec = now
	if _frame == 3:
		_first_ms = Time.get_ticks_msec() - _t0          # 場面を足してから 3 フレーム後(GPU へのアップロードを含む)
	if _frame == SHOT_FRAME:
		root.get_texture().get_image().save_png("user://terrain_photo_perf_%s.png" % CASES[_index][0])
	if _frame >= WARMUP_FRAMES + MEASURE_FRAMES:
		_finish_case()
	return false


func _finish_case() -> void:
	var sorted := _times.duplicate()
	sorted.sort()
	var sum := 0.0
	for t in _times:
		sum += t
	var mean := sum / _times.size()
	var p95: float = sorted[int(sorted.size() * 0.95)]
	var worst: float = sorted[sorted.size() - 1]
	var m := _mem()
	var verdict := "OK" if p95 <= TARGET_MS else "NG"
	print("%s 写真 %s: 場面の生成(_ready)%.0f ms、3 フレーム後まで %d ms、平均 %.1f ms(%.0f fps)、p95 %.1f ms、最悪 %.1f ms(目標 %.1f ms)" % [verdict, CASES[_index][0], _build_ms, _first_ms, mean, 1000.0 / mean, p95, worst, TARGET_MS])
	print("    メモリ(増分): 静的 %+.0f MB、テクスチャ %+.0f MB、ビデオ %+.0f MB(合計 テクスチャ %.0f MB)" % [m["static_mb"] - _mem0["static_mb"], m["tex_mb"] - _mem0["tex_mb"], m["vid_mb"] - _mem0["vid_mb"], m["tex_mb"]])
	_scene.queue_free()
	_index += 1
	if _index >= CASES.size():
		DirAccess.remove_absolute(ProjectSettings.globalize_path(DEV_CFG))
		quit()
	else:
		_start_case()
