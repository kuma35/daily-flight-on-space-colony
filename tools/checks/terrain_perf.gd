extends SceneTree
## JP: 地形(奥多摩の帯)の上を飛ぶときのフレーム時間を、メッシュの間引き(terrain_step)ごとに測る。
## 描画するので headless では動かない。画面のあるセッションで実行する。
##
##   DISPLAY=:0 godot4 --path . --script res://tools/checks/terrain_perf.gd --resolution 1280x720
##
## 目標は約 24fps(約 41.7 ms)。専用の user://dev_terrain_check.cfg を書き、終わったら消す(f16_perf.gd と同じ作法で、垂直同期オフ)。
## step = 0 は「地形なし」(平らな床。家と住宅地が残る)の比較用。step ≠ 0 は奥多摩だけを読む(`terrain_names`)。

const WARMUP_FRAMES := 60
const MEASURE_FRAMES := 240
const TARGET_MS := 1000.0 / 24.0
const DEV_CFG := "user://dev_terrain_check.cfg"    # 利用者の dev.cfg は触らない専用のファイル
const STEPS := [0, 3, 2, 1]

var _scene: Node
var _index := 0
var _frame := 0
var _last_usec := 0
var _times := PackedFloat64Array()
var _results := []


func _initialize() -> void:
	root.get_node("UiState").start_mode = 0                      # 利用者の ui.cfg の「出発」(滑走路)に依らない(空中の出発で検査する)
	if not FileAccess.file_exists("user://terrain/okutama/meta.json"):
		print("地形のデータが無いので、飛ばす")
		quit()
		return
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	var cfg := ConfigFile.new()
	cfg.set_value("f16_start", "angle_deg", 120.0)
	cfg.set_value("f16_start", "axial_m", -1500.0)
	cfg.set_value("f16_start", "altitude_m", 1000.0)
	cfg.set_value("f16_start", "heading", 1)
	cfg.save(DEV_CFG)
	_start_case()


func _start_case() -> void:
	var step: int = STEPS[_index]
	_scene = load("res://scenes/f16.tscn").instantiate()
	_scene.dev_cfg_path = DEV_CFG
	var shell: Node = _scene.get_node("ColonyShell")
	if step == 0:
		shell.terrain_dir = "user://terrain/__none__"
	else:
		shell.terrain_step = step
		shell.terrain_names = PackedStringArray(["okutama"])      # 奥多摩だけ(記録済みの基準値と比べるため。倉敷・豊橋は読まない)
	var t0 := Time.get_ticks_usec()
	root.add_child(_scene)
	print("  (step %d: 場面の生成 %.0f ms)" % [step, (Time.get_ticks_usec() - t0) / 1000.0])
	_frame = 0
	_times.clear()
	_last_usec = Time.get_ticks_usec()


func _process(_delta: float) -> bool:
	var now := Time.get_ticks_usec()
	_frame += 1
	if _frame > WARMUP_FRAMES:
		_times.append((now - _last_usec) / 1000.0)
	_last_usec = now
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
	var step: int = STEPS[_index]
	var label := "地形なし(平らな床)" if step == 0 else "地形 step %d" % step
	var verdict := "OK" if p95 <= TARGET_MS else "NG"
	print("%s %s: 平均 %.1f ms(%.0f fps)、p95 %.1f ms、最悪 %.1f ms(目標 %.1f ms)" % [verdict, label, mean, 1000.0 / mean, p95, worst, TARGET_MS])
	_scene.queue_free()
	_index += 1
	if _index >= STEPS.size():
		_restore()
		quit()
	else:
		_start_case()


func _restore() -> void:
	DirAccess.remove_absolute(ProjectSettings.globalize_path(DEV_CFG))
