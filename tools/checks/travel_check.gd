extends SceneTree
## JP: 部屋 ⇄ 屋外の行き来を確かめる使い捨てスクリプト。
## 時刻が保たれるか、出現位置が正しいか、重力ソースが切り替わるかを見る。

var _router
var _ts
var _gs
var _cp
var _frames := 0
var _stage := 0
var _time_before := 0.0


func _initialize() -> void:
	_router = root.get_node("SceneRouter")
	_ts = root.get_node("TimeState")
	_gs = root.get_node("GravityState")
	_cp = root.get_node("ColonyPhysics")


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames == 10:
		_report("[1] 起動直後(屋内)")
		_time_before = _ts.time_sec
		_ts.time_scale = 16.0
		print("\n  E 相当: 屋外へ")
		_router.go_outdoor()
	elif _frames == 120:
		_report("[2] 屋外へ出た")
		print("     時刻が進んでいる: %s (%.0f 秒 → %.0f 秒)" % [
			_ts.time_sec > _time_before, _time_before, _ts.time_sec])
		print("\n  E 相当: 屋内へ")
		_router.go_indoor()
	elif _frames == 240:
		_report("[3] 屋内へ戻った")
		quit()
	return false


func _report(label: String) -> void:
	var scene: Node = current_scene
	if scene == null:
		# JP: --script 起動では main_scene が読まれないので、最初の1回はまだ何もない。
		print("%s  シーン未ロード(--script 起動のため)" % label)
		return
	# JP: 屋外ではビークルに乗った状態で出るので、そちらを見る。
	var riding: bool = scene.get("riding") == true
	var player: Node3D = scene.get_node_or_null("Vehicle" if riding else "Player")
	var source_name := "COLONY" if _gs.source == 1 else "FIXED"
	print("%s  シーン=%s  重力=%s  搭乗中=%s" % [
		label, scene.scene_file_path.get_file(), source_name, riding])
	if player == null:
		print("     操縦対象が見つからない")
		return
	var pos: Vector3 = player.global_position
	print("     位置 %s  上方向 %s" % [pos, _gs.get_up(pos)])
	if _gs.source == 1:
		print("     θ=%.2f 度  x=%.1f  高度=%.2f m" % [
			_cp.angle_deg_at(pos), pos.x, _cp.altitude_at(pos)])
