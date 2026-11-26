extends SceneTree
## JP: 飛行の場面(scenes/f16.tscn)のフレーム時間と、物理 1 ステップの CPU 時間を測る(SPEC.md 開発原則。段階 C)。
## 描画するので headless では動かない。画面のあるセッションで実行する。
##
##   DISPLAY=:0 godot4 --path . --script res://tools/checks/f16_perf.gd --resolution 1280x720
##
## perf_baseline.gd(屋外シーン、飛行なし)と同じ作法: 垂直同期オフ、時刻は正午で止める、平均・p95・最悪を出す。
## 場面ごとに、飛び方が違う: 水平飛行 / 引ききってロール(機動中。制御則が全開) / 住宅地の低空(建物の判定が近い)。
## 物理 1 ステップの時間は、描画と別に、_physics_process を直接 1000 回呼んで測る(制御則 + 運動方程式 + 衝突判定)。

const WARMUP_FRAMES := 60
const MEASURE_FRAMES := 240
const TARGET_MS := 1000.0 / 24.0

## 場面: [名前, 開始の高度, 軸方向, 押しているキー]
const CASES := [
	["水平飛行(高度 200 m)", 200.0, 0.0, []],
	["引ききってロール(機動中)", 600.0, 0.0, [KEY_DOWN, KEY_RIGHT]],
	["住宅地の低空(高度 25 m)", 25.0, 400.0, []],
]

var _scene: Node3D
var _index := -1
var _frame := 0
var _last_usec := 0
var _times := PackedFloat64Array()
var _gpu := PackedFloat64Array()
var _results := []
var _step_us := 0.0
var _started := false


func _initialize() -> void:
	root.get_node("UiState").start_mode = 0                      # 利用者の ui.cfg の「出発」(滑走路)に依らない(空中の出発で検査する)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	_scene = load("res://scenes/f16.tscn").instantiate()
	_scene.use_dev_cfg = false                                              # 利用者の dev.cfg に左右されない
	_scene.get_node("ColonyShell").terrain_dir = "user://terrain/__none__"  # 地形なし(地形の負荷は terrain_perf.gd)
	root.add_child(_scene)
	RenderingServer.viewport_set_measure_render_time(root.get_viewport_rid(), true)


func _process(_delta: float) -> bool:
	if not _started:
		_started = true
		var time_state = root.get_node("TimeState")
		time_state.set_hour(12.0)
		time_state.paused = true
		_step_us = _measure_step()
		_next_case()
	var now := Time.get_ticks_usec()
	_frame += 1
	if _frame > WARMUP_FRAMES:
		_times.append((now - _last_usec) / 1000.0)
		_gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(root.get_viewport_rid()))
		if _times.size() >= MEASURE_FRAMES:
			_finish_case()
			if not _next_case():
				_report()
				quit()
	_last_usec = now
	return false


## 物理 1 ステップ(制御則 + 運動 + 衝突)の CPU 時間(µs)。機動中の状態で測る。
func _measure_step() -> float:
	_place(600.0, 0.0)
	_key(KEY_DOWN, true)
	_key(KEY_RIGHT, true)
	for k in 60:
		_scene._physics_process(1.0 / 60.0)
	var t0 := Time.get_ticks_usec()
	var steps := 600
	for k in steps:
		_scene._physics_process(1.0 / 60.0)
	var us := (Time.get_ticks_usec() - t0) / float(steps)
	_key(KEY_DOWN, false)
	_key(KEY_RIGHT, false)
	return us


func _next_case() -> bool:
	_index += 1
	if _index >= CASES.size():
		return false
	var c: Array = CASES[_index]
	_place(c[1], c[2])
	for code in c[3]:
		_key(code, true)
	_frame = 0
	_times = PackedFloat64Array()
	_gpu = PackedFloat64Array()
	return true


func _finish_case() -> void:
	for code in CASES[_index][3]:
		_key(code, false)
	var sorted := _times.duplicate()
	sorted.sort()
	var n := sorted.size()
	var sum := 0.0
	for x in _times:
		sum += x
	var g := _gpu.duplicate()
	g.sort()
	_results.append({"name": CASES[_index][0], "mean": sum / n, "p95": sorted[int(n * 0.95)], "worst": sorted[n - 1],
		"gpu": g[g.size() / 2], "crashed": _scene.flight.crashed})


## 開始の状態にして、高度と軸方向の位置を置く(釣り合いの速度のまま)。
func _place(altitude: float, axial: float) -> void:
	_scene.reset_to_start()
	var physics = root.get_node("ColonyPhysics")
	var delta: Vector3 = physics.surface_position(0.0, axial, altitude) - _scene.flight.pos
	_scene.flight.pos += delta
	_scene._prev_pos = _scene.flight.pos


func _report() -> void:
	var size := root.get_visible_rect().size
	print("F-16 の場面  解像度 %dx%d  垂直同期オフを指定  GPU: %s" % [size.x, size.y, RenderingServer.get_video_adapter_name()])
	print("物理 1 ステップ(制御則 + 運動 + 衝突、機動中)の CPU 時間 = %.0f µs(1 フレームの目標 %.1f ms の %.1f%%)" % [
		_step_us, TARGET_MS, _step_us / 10.0 / TARGET_MS])
	print("目標 %.1f ms(24fps)  各場面 %d フレーム(ウォームアップ %d 除く)" % [TARGET_MS, MEASURE_FRAMES, WARMUP_FRAMES])
	print("%-28s %7s %7s %7s %6s %7s" % ["場面", "平均ms", "p95ms", "最悪ms", "fps", "GPU中央"])
	for r in _results:
		print("%-28s %7.1f %7.1f %7.1f %6.1f %7.1f %s%s" % [r["name"], r["mean"], r["p95"], r["worst"], 1000.0 / r["mean"], r["gpu"],
			"" if r["p95"] <= TARGET_MS else "<-- p95 が目標超え ", "(測定中に墜落した)" if r["crashed"] else ""])


func _key(keycode: Key, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = keycode
	event.pressed = pressed
	Input.parse_input_event(event)
	Input.flush_buffered_events()
