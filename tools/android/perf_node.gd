extends Node
## JP: Android 実機で、屋外シーンのフレーム時間を測る(`tools/checks/perf_baseline.gd` の Node 版)。
##
## SceneTree 用のスクリプトは APK では動かないので、シーン(`perf_main.tscn`)に載せて動かす。
## 使い方は `tools/android/build_perf_apk.sh`(APK を作り、入れ、起動し、結果を表示する)。
## 設定項目の上書きは、端末の `user://perf_args.txt`(1 行に 1 つ。例: `--render-scale=0.5`)。
## Android は垂直同期を切れないので、fps は画面の更新率(90Hz 機なら約 90)で頭打ちになる。
## 余裕は GPU 中央値(ms)で見る。目標は約 24fps = 1フレーム 41.7ms。値は print(logcat のタグ godot)に出る。

## 視点ごとに捨てるフレーム数(照明や SpringArm が落ち着くのを待つ)。
const WARMUP_FRAMES := 60
## 視点ごとに測るフレーム数。
const MEASURE_FRAMES := 240
## 目標のフレーム時間(ms)。24fps。
const TARGET_MS := 1000.0 / 24.0

## 5 視点とも円周角 0・軸方向 0 から。プレイヤーとビークルは置かれたまま(地上の視点は近くに映る)。
## 時刻は正午で止める(太陽の向きはカメラでなく、置かれたままのプレイヤーの位置を基準に決まる)。
## 飛行中に測る値とは条件が揃わない。
## 視点: [名前, 円周方向の角度(度), 軸方向(m), 高度(m), 見る先の角度(度), 見る先の高度(m), 軸方向を向くか]
const VIEWPOINTS := [
	["地上 陸地Aを眺める", 0.0, 0.0, 2.0, 0.0, 2.0, true],
	["高度 100m 軸方向", 0.0, 0.0, 100.0, 0.0, 100.0, true],
	["高度 500m 河(採光窓)側", 0.0, 0.0, 500.0, 55.0, 0.0, false],
	["高度 1500m 見上げ(陸地B)", 0.0, 0.0, 1500.0, 120.0, 0.0, false],
	["中心軸付近 軸方向", 0.0, 0.0, 2900.0, 0.0, 2900.0, true],
]

var _physics
var _camera: Camera3D
var _started := false
var _index := -1
var _frame := 0
var _last_usec := 0
var _times: PackedFloat64Array
var _gpu: PackedFloat64Array
var _cpu: PackedFloat64Array
var _calls := 0
var _objects := 0
var _prims := 0
var _results := []


func _ready() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	get_tree().root.add_child.call_deferred(load("res://scenes/colony.tscn").instantiate())
	_physics = get_tree().root.get_node("ColonyPhysics")
	await get_tree().process_frame
	_started = true
	_camera = Camera3D.new()
	_camera.far = 40000.0
	_camera.near = 0.1
	get_tree().root.add_child(_camera)
	RenderingServer.viewport_set_measure_render_time(get_tree().root.get_viewport_rid(), true)


func _process(_delta: float) -> void:
	if not _started:
		return
	# JP: _initialize の間はまだ木に入っていないので、カメラの向きは最初のフレームで設定する。
	if _index < 0:
		# JP: `-- --render-scale=0.5` のように、設定項目を上書きして測れる。
		var args: Array[String] = []
		args.assign(OS.get_cmdline_user_args())
		if FileAccess.file_exists("user://perf_args.txt"):
			for line in FileAccess.get_file_as_string("user://perf_args.txt").split("\n", false):
				args.append(line.strip_edges())
		for arg in args:
			if arg.begins_with("--render-scale="):
				var text: String = arg.split("=")[1]
				if not text.is_valid_float():
					push_error("--render-scale の値が数値ではない: %s" % arg)
					get_tree().quit(1)
					return
				get_tree().root.get_node("GameSettings").set_value("render_scale", float(text))
		# JP: 時刻が進むと太陽の傾きと採光窓の発光が変わるので、正午で止める。
		var time_state = get_tree().root.get_node("TimeState")
		time_state.set_hour(12.0)
		time_state.paused = true
		_next_view()
	var now := Time.get_ticks_usec()
	_frame += 1
	if _frame > WARMUP_FRAMES:
		_times.append((now - _last_usec) / 1000.0)
		var rid := get_tree().root.get_viewport_rid()
		_gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
		_cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(rid))
		_calls += int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
		_objects += int(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME))
		_prims += int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))
		if _times.size() >= MEASURE_FRAMES:
			_finish_view()
			if not _next_view():
				_report()
				get_tree().quit()
	_last_usec = now


## 次の視点へ進む。もう無ければ false。
func _next_view() -> bool:
	_index += 1
	if _index >= VIEWPOINTS.size():
		return false
	var v: Array = VIEWPOINTS[_index]
	var pos = _physics.surface_position(v[1], v[2], v[3])
	_camera.global_position = pos
	var up = _physics.up_at(pos)
	var target
	if v[6]:
		target = pos + Vector3(1.0, 0.0, 0.0) * 1000.0
	else:
		target = _physics.surface_position(v[4], v[2], v[5])
	# JP: 真上や真下を見るときは視線と上方向が平行になるので、スピンワードを上にして避ける。
	if absf((target - pos).normalized().dot(up)) > 0.99:
		up = _physics.spinward_at(pos)
	_camera.look_at(target, up)
	_camera.current = true
	assert(get_tree().root.get_camera_3d() == _camera, "計測用カメラが有効になっていない")
	_frame = 0
	_times = PackedFloat64Array()
	_gpu = PackedFloat64Array()
	_cpu = PackedFloat64Array()
	_calls = 0
	_objects = 0
	_prims = 0
	return true


func _finish_view() -> void:
	var sorted := _times.duplicate()
	sorted.sort()
	var n := sorted.size()
	_results.append({
		"name": VIEWPOINTS[_index][0],
		"mean": _mean(_times),
		"p95": sorted[int(n * 0.95)],
		"worst": sorted[n - 1],
		"gpu": _median(_gpu),
		"cpu": _median(_cpu),
		"calls": _calls / n,
		"objects": _objects / n,
		"prims": _prims / n,
	})


func _mean(values: PackedFloat64Array) -> float:
	var sum := 0.0
	for x in values:
		sum += x
	return sum / maxf(values.size(), 1)


## 中央値。GPU の測定値に、まれに桁違いの外れ値が出ることがあるので、GPU/CPU 時間は平均でなくこちらで出す。
func _median(values: PackedFloat64Array) -> float:
	var sorted := values.duplicate()
	sorted.sort()
	return sorted[sorted.size() / 2] if sorted.size() > 0 else 0.0


func _report() -> void:
	var size := get_tree().root.get_visible_rect().size
	print("コロニー屋外シーンのベースライン  解像度 %dx%d  垂直同期オフを指定" % [size.x, size.y])
	print("GPU: %s" % RenderingServer.get_video_adapter_name())
	print("3D描画の解像度スケール: %.2f  垂直同期モード: %d(0=オフ)" % [
		get_tree().root.scaling_3d_scale, DisplayServer.window_get_vsync_mode()])
	print("メモリ(静的) %.0f MB  ピーク %.0f MB" % [
		OS.get_static_memory_usage() / 1048576.0, OS.get_static_memory_peak_usage() / 1048576.0])
	print("目標 %.1f ms(24fps)  各視点 %d フレーム(ウォームアップ %d 除く)" % [
		TARGET_MS, MEASURE_FRAMES, WARMUP_FRAMES])
	print("%-26s %7s %7s %7s %6s %7s %7s %6s %7s %9s" % [
		"視点", "平均ms", "p95ms", "最悪ms", "fps", "GPU中央", "CPU中央", "呼出", "物体", "三角形"])
	for r in _results:
		print("%-26s %7.1f %7.1f %7.1f %6.1f %7.1f %7.1f %6d %7d %9d %s" % [
			r["name"], r["mean"], r["p95"], r["worst"], 1000.0 / r["mean"],
			r["gpu"], r["cpu"], r["calls"], r["objects"], r["prims"],
			"" if r["p95"] <= TARGET_MS else "<-- p95 が目標超え"])
