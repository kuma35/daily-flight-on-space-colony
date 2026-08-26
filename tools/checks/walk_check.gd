extends SceneTree
## JP: 屋外を実際に歩かせて、内壁の上に留まり続けるか長時間見る使い捨てスクリプト。
## キー入力を Input.parse_input_event() で流し込むので、実機と同じ経路を通る。
## godot4 --headless --script res://tools/checks/walk_check.gd --path .

var _scene: Node3D
var _player: CharacterBody3D
var _cp
var _gs
var _frames := 0
var _held: Array[Key] = []


func _initialize() -> void:
	_scene = load("res://scenes/colony.tscn").instantiate()
	root.add_child(_scene)
	_player = _scene.get_node("Player")
	_cp = root.get_node("ColonyPhysics")
	_gs = root.get_node("GravityState")


func _physics_process(_delta: float) -> bool:
	_frames += 1
	match _frames:
		5:
			_player.global_transform = _cp.surface_transform(0.0, 9.0)
			_player.velocity = Vector3.ZERO
			print("出現位置に配置。基底の行列式 = %.3f (1.000 なら正しい向き)" % (
				_player.global_transform.basis.determinant()))
			_report("静止直後")
		10:
			print("\n-- ↑ を押しっぱなしで 10 秒歩く --")
			_press(KEY_UP)
		70, 130, 250, 370, 490, 610:
			_report("  %4.1f 秒" % ((_frames - 10) / 60.0))
		611:
			_release(KEY_UP)
			print("\n-- ← で90度旋回してから、さらに 10 秒歩く --")
			_press(KEY_LEFT)
		650:
			_release(KEY_LEFT)
			_press(KEY_UP)
		710, 890, 1070, 1250:
			_report("  %4.1f 秒" % ((_frames - 650) / 60.0))
		1251:
			_release(KEY_UP)
			print("\n-- Space で 2 秒上昇してから落とす --")
			_press(KEY_SPACE)
		1371:
			_release(KEY_SPACE)
		1380, 1440, 1560, 1700:
			_report("  %4.1f 秒" % ((_frames - 1371) / 60.0))
		1701:
			quit()
	return false


func _press(key: Key) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = key
	event.keycode = key
	event.pressed = true
	Input.parse_input_event(event)
	_held.append(key)


func _release(key: Key) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = key
	event.keycode = key
	event.pressed = false
	Input.parse_input_event(event)
	_held.erase(key)


func _report(label: String) -> void:
	var pos: Vector3 = _player.global_position
	var up: Vector3 = _cp.up_at(pos)
	var body_up: Vector3 = _player.global_transform.basis.y
	print("%s r=%9.3f 高度=%8.3f θ=%7.3f度 x=%8.1f 上とのずれ=%.4f度 接地=%s 速度=%.2f" % [
		label, _cp.radius_at(pos), _cp.altitude_at(pos), _cp.angle_deg_at(pos), pos.x,
		rad_to_deg(body_up.angle_to(up)), _player.on_ground, _player.velocity.length()])
