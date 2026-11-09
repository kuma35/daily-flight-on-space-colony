extends SceneTree
## JP: メニューと視点操作を確かめる使い捨てスクリプト。
## チェックの反映、シーンをまたいだ保持、初期位置に戻す、視点だけが動くこと。
## godot4 --headless --script res://tools/checks/menu_check.gd --path .

var _router
var _ui
var _cp
var _frames := 0
var _body_basis: Basis
var _body_pos: Vector3


func _initialize() -> void:
	_router = root.get_node("SceneRouter")
	_ui = root.get_node("UiState")
	_cp = root.get_node("ColonyPhysics")
	change_scene_to_file("res://scenes/main.tscn")


func _physics_process(_delta: float) -> bool:
	_frames += 1
	match _frames:
		20:
			_check_toggles()
		40:
			_check_look_indoor_start()
		100:
			_check_look_indoor_end()
		110:
			print("\n-- 屋外へ出て、初期位置に戻すを試す --")
			_router.go_outdoor()
		230:
			_check_outdoor_reset()
		290:
			print("\n-- メニューを開いている間は操作を受け付けないか --")
			_press(KEY_UP, true)
		295:
			# JP: parse_input_event() は次フレームで反映されるので1フレーム空ける。
			print("  メニューを閉じたまま ↑ を押した: 前進入力 = %.1f (1 が期待)" % _forward())
			_menu()._set_open(true)
		300:
			print("  メニューを開いた: 前進入力 = %.1f (0 が期待)" % _forward())
			_menu()._set_open(false)
		305:
			print("  メニューを閉じた: 前進入力 = %.1f (1 が期待)" % _forward())
			_press(KEY_UP, false)
		350:
			_check_persistence()
			quit()
	return false


func _menu() -> CanvasLayer:
	return current_scene.get_node("MenuUI")


func _check_toggles() -> void:
	var menu := _menu()
	var help: CanvasLayer = get_nodes_in_group("help_ui")[0]
	var guide: CanvasLayer = get_nodes_in_group("guide_ui")[0]
	print("-- チェックの反映 (屋内) --")
	print("  初期: 操作説明=%s メッセージ=%s" % [help.visible, guide.visible])
	menu.help_check.button_pressed = false
	menu.message_check.button_pressed = false
	print("  両方 OFF にした → 操作説明=%s メッセージ=%s (どちらも false が期待)" % [
		help.visible, guide.visible])
	var ui: Node = root.get_node("UiState")
	var saved_lights: bool = ui.building_lights
	var path_before: String = ui.cfg_path
	ui.cfg_path = "user://menu_check_ui.cfg"          # 実際の ui.cfg を書き換えない
	menu.lights_check.button_pressed = false
	print("  建物の灯りを OFF にした → UiState.building_lights=%s (false が期待)" % ui.building_lights)
	menu.lights_check.button_pressed = saved_lights
	var saved_detail: bool = ui.building_detail
	menu.detail_check.button_pressed = false
	print("  建物の詳細(LOD2)を OFF にした → UiState.building_detail=%s (false が期待)" % ui.building_detail)
	menu.detail_check.button_pressed = saved_detail
	ui.cfg_path = path_before
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://menu_check_ui.cfg"))
	menu.message_check.button_pressed = true
	print("  メッセージだけ ON に戻した → 操作説明=%s メッセージ=%s" % [
		help.visible, guide.visible])


func _check_look_indoor_start() -> void:
	print("\n-- 視点操作 (屋内) --")
	var player: CharacterBody3D = current_scene.get_node("Player")
	_body_basis = player.global_transform.basis
	_body_pos = player.global_position
	_press(KEY_W, true)
	_press(KEY_A, true)


func _check_look_indoor_end() -> void:
	var player: CharacterBody3D = current_scene.get_node("Player")
	_press(KEY_W, false)
	_press(KEY_A, false)
	var moved: float = player.global_position.distance_to(_body_pos)
	var turned := rad_to_deg(player.global_transform.basis.z.angle_to(_body_basis.z))
	print("  W と A を1秒 → チルト %+.1f度(正=見上げ)  パン %+.1f度(正=左)" % [
		rad_to_deg(player.pitch_pivot.rotation.x), rad_to_deg(player.camera_rig.rotation.y)])
	print("  その間の体の移動 %.4f m / 体の回転 %.4f 度 (どちらも 0 が期待)" % [moved, turned])
	player.center_view()
	print("  C 相当で正面へ → チルト %.1f度 パン %.1f度" % [
		rad_to_deg(player.pitch_pivot.rotation.x), rad_to_deg(player.camera_rig.rotation.y)])


func _check_outdoor_reset() -> void:
	var scene: Node = current_scene
	var vehicle: CharacterBody3D = scene.get_node("Vehicle")
	vehicle.global_position = _cp.surface_position(45.0, 5000.0, 800.0)
	print("  ビークルを遠く(θ=45度 x=5000 高度800m)へ飛ばした")
	_menu()._on_reset()
	var pos: Vector3 = vehicle.global_position
	print("  初期位置に戻す → θ=%.2f度 x=%.1f 高度=%.1fm 搭乗中=%s モード=%s" % [
		_cp.angle_deg_at(pos), pos.x, _cp.altitude_at(pos), scene.riding, vehicle.mode_name()])


func _forward() -> float:
	return current_scene.get_node("Vehicle")._forward_input()


func _check_persistence() -> void:
	var help := get_nodes_in_group("help_ui")
	var guide := get_nodes_in_group("guide_ui")
	print("\n-- 屋内で切ったチェックが屋外へ引き継がれたか --")
	print("  UiState: 操作説明=%s メッセージ=%s" % [_ui.help_visible, _ui.messages_visible])
	print("  実際の表示: 操作説明=%s メッセージ=%s" % [
		help[0].visible if help else "なし", guide[0].visible if guide else "なし"])


func _press(key: Key, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = key
	event.keycode = key
	event.pressed = pressed
	Input.parse_input_event(event)
