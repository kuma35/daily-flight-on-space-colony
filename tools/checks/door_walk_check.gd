extends SceneTree
## JP: 実機と同じ経路 —— 部屋で E を押して屋外へ出て、そのまま飛ぶ —— を再現する。
## 屋外へはビークルに乗って部屋の上空に出る。
## godot4 --headless --script res://tools/checks/door_walk_check.gd --path .

var _router
var _cp
var _gs
var _frames := 0
var _walking := false


func _initialize() -> void:
	_router = root.get_node("SceneRouter")
	_cp = root.get_node("ColonyPhysics")
	_gs = root.get_node("GravityState")
	# JP: --script 起動では main_scene が読まれないので、屋内から自分で始める。
	change_scene_to_file("res://scenes/main.tscn")


func _physics_process(_delta: float) -> bool:
	_frames += 1
	match _frames:
		30:
			_report("[1] 屋内")
			print("\n  E 相当: 屋外へ")
			_router.go_outdoor()
		150:
			_report("[2] 屋外に出た直後")
			print("\n  ↑ を押しっぱなしにする(ドローンで前進)")
			_press(KEY_UP, true)
		210, 270, 390, 510, 630, 750, 900:
			_report("  %4.1f 秒" % ((_frames - 150) / 60.0))
		901:
			_press(KEY_UP, false)
			print("\n  Ctrl で降下して着陸させる")
			_press(KEY_CTRL, true)
		1500, 2100:
			_report("  降下 %4.1f 秒" % ((_frames - 901) / 60.0))
		2101:
			_press(KEY_CTRL, false)
			_report("[3] 着陸後")
			quit()
	return false


func _press(key: Key, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = key
	event.keycode = key
	event.pressed = pressed
	Input.parse_input_event(event)


func _report(label: String) -> void:
	var scene: Node = current_scene
	if scene == null:
		print("%s  シーン未ロード" % label)
		return
	# JP: 屋外ではビークルを操縦しているので、そちらを見る。
	var riding: bool = scene.get("riding") == true
	var player: CharacterBody3D = scene.get_node_or_null(
		"Vehicle" if riding else "Player")
	var source_name := "COLONY" if _gs.source == 1 else "FIXED"
	if player == null:
		print("%s  シーン=%s 重力=%s  Player なし" % [
			label, scene.scene_file_path.get_file(), source_name])
		return
	var pos: Vector3 = player.global_position
	if _gs.source != 1:
		print("%s  重力=%s  位置 %s  接地=%s" % [label, source_name, pos, player.on_ground])
		return
	print("%s  重力=%s %s r=%9.3f 高度=%9.3f x=%8.1f 接地=%s 速度=%5.2f 体感%.2fG" % [
		label, source_name, player.mode_name(),
		_cp.radius_at(pos), _cp.altitude_at(pos), pos.x,
		player.on_ground, player.velocity.length(),
		_cp.felt_gravity(pos, player.velocity)])
