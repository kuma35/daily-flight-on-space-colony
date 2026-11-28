extends SceneTree
## JP: 追尾視点(三人称)の自機の外観を描いて、PNG に保存する。舵面の向きを目で確かめる。
##
##   DISPLAY=:0 godot4 --path . --script res://tools/checks/aircraft_rig_render_check.gd --resolution 1000x600 -- 機体の名前
##
## 描画するので headless では動かない。機体の名前(user://models/<名前>/)は、`--` の後ろに書く。省略すると UiState の既定(k_f16)。
## **モデルが無ければ、自作のジェット機で描く**(モデルはリポジトリに入れない)。保存先: user://aircraft_rig_1_level.png(水平)、
## _2_pull_roll.png(引いて右ロール)、_3_left_rudder.png(左ペダル)、_4_gun.png(ガン。曳光弾が砲口から)、_5_gear.png(G で脚を出す。脚・扉が見える。空港 段階 2)、_6_airbrake.png(脚を出したまま H。尾部の上下の板が 42° 開く)、_7_airbrake_gear_up.png(脚を上げて H。60°)。保存はするが、利用者の ui.cfg は書き換えない。

const SHOTS := ["user://aircraft_rig_1_level.png", "user://aircraft_rig_2_pull_roll.png", "user://aircraft_rig_3_left_rudder.png", "user://aircraft_rig_4_gun.png", "user://aircraft_rig_5_gear.png", "user://aircraft_rig_6_airbrake.png", "user://aircraft_rig_7_airbrake_gear_up.png"]

var _frames := 0
var _scene: Node


func _initialize() -> void:
	root.get_node("UiState").start_mode = 0                      # 利用者の ui.cfg の「出発」(滑走路)に依らない(空中の出発で検査する)
	var args := OS.get_cmdline_user_args()
	root.get_node("UiState").cfg_path = "user://ui_check.cfg"       # 利用者の ui.cfg を書き換えない
	if args.size() > 0:
		root.get_node("UiState").aircraft_visual = args[0]       # 省略すると、UiState の既定(DEFAULT_AIRCRAFT_VISUAL)
	_scene = load("res://scenes/f16.tscn").instantiate()
	_scene.use_dev_cfg = false
	_scene.get_node("ColonyShell").terrain_dir = "user://terrain/__none__"
	root.add_child(_scene)


func _physics_process(_delta: float) -> bool:
	_frames += 1
	if _frames == 5:
		_scene.toggle_third_person()
		_scene.hud_layer.visible = false
	elif _frames == 40:
		_grab(0)
		_key(KEY_DOWN, true)       # 引く(水平尾翼 TE 上げ)
		_key(KEY_RIGHT, true)       # 右ロール(右エルロン TE 上げ、左 TE 下げ)
	elif _frames == 70:
		_grab(1)
		_key(KEY_DOWN, false)
		_key(KEY_RIGHT, false)
		_key(KEY_COMMA, true)       # 左ペダル(ラダーの後縁が左へ)
	elif _frames == 90:
		_grab(2)
		_key(KEY_COMMA, false)
		_key(KEY_SPACE, true)   # ガン(曳光弾が砲口から出る)
	elif _frames == 110:
		_grab(3)
		_key(KEY_SPACE, false)
		_key(KEY_G, true)          # 脚を出す(外観の脚・扉が見える)
		_key(KEY_G, false)
	elif _frames == 240:                # 脚を出して約 2 s(フラップは 8°/s で動く)
		_grab(4)
		_key(KEY_H, true)          # エアブレーキ(尾部の左右の板が開く)
	elif _frames == 300:
		_scene._mouse_yaw = -40.0             # 斜め後ろ(右後ろ)から見る(エアブレーキの形が分かる角度)
		_scene._mouse_pitch = 15.0
		_scene.apply_zoom(8.0)                # 寄る(1 目盛 = 0.9 倍。限界で止まる)
	elif _frames == 450:                # H を押して 3 s(全開まで)
		_grab(5)
		_key(KEY_G, true)          # 脚を上げる(エアブレーキは全開の 60°。脚を出している間は 42°)
		_key(KEY_G, false)
	elif _frames == 540:
		_grab(6)
		_key(KEY_H, false)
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
