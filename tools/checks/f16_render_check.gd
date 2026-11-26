extends SceneTree
## JP: 飛行の場面(scenes/f16.tscn)を描いて、PNG に保存する。HUD とカメラの向き(上下・左右・ロールの向き)を目で確かめる。
##
##   DISPLAY=:0 godot4 --path . --script res://tools/checks/f16_render_check.gd --resolution 1000x600
##
## 描画するので headless では動かない。保存先: user://f16_render_1_level.png(開始の水平飛行)、
## user://f16_render_2_bank.png(J で左へロールして K で引いている最中)。

const SHOTS := ["user://f16_render_1_level.png", "user://f16_render_2_bank.png"]

var _frames := 0


func _initialize() -> void:
	root.get_node("UiState").start_mode = 0                      # 利用者の ui.cfg の「出発」(滑走路)に依らない(空中の出発で検査する)
	var scene: Node = load("res://scenes/f16.tscn").instantiate()
	scene.use_dev_cfg = false                                                       # 利用者の dev.cfg に左右されない
	scene.get_node("ColonyShell").terrain_dir = "user://terrain/__none__"           # 地形なし(これまでと同じ画)
	root.add_child(scene)


func _physics_process(_delta: float) -> bool:
	_frames += 1
	if _frames == 40:
		_grab(0)
		_key(KEY_LEFT, true)
		_key(KEY_DOWN, true)
	elif _frames == 100:
		_grab(1)
		_key(KEY_LEFT, false)
		_key(KEY_DOWN, false)
		quit()
	return false


func _grab(i: int) -> void:
	var image: Image = root.get_texture().get_image()
	image.save_png(SHOTS[i])
	print("保存: ", ProjectSettings.globalize_path(SHOTS[i]))


func _key(keycode: Key, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = keycode
	event.pressed = pressed
	Input.parse_input_event(event)
	Input.flush_buffered_events()
