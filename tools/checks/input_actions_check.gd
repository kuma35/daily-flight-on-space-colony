extends SceneTree
## JP: InputActions の割り当て表を確かめる(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/input_actions_check.gd
##
## 表のすべてのアクションが InputMap にあり、表のキーを実際に押したとき
## アクションとして反応すること、メニューを開いている間は pressed() が false になることを見る。
## 同じ物理キーを2つのアクションへ割り当てていないかも見る(意図せぬ衝突を防ぐ)。
## ただし、場面・モードが別で同時に使わない組は許す(2026-11-06 ユーザー判断)。Shift = ゲームの MSL と、編集モードの 5 倍の刻み(2026-12-03。編集中は撃たない)。
const SHARED_ACROSS_SCENES := [[&"bldg_raise", &"home_floor_up"], [&"bldg_lower", &"home_floor_down"], [&"move_forward", &"stick_push"], [&"move_back", &"stick_pull"], [&"turn_left", &"stick_left"], [&"turn_right", &"stick_right"], [&"toggle_flight_mode", &"gear_toggle"], [&"home_yaw_right", &"ils_select"], [&"home_yaw_left", &"autoland"], [&"target_next", &"replay_cam_auto"], [&"ils_select", &"replay_mark_in"], [&"home_yaw_right", &"replay_mark_in"], [&"fire_gun", &"replay_play"], [&"stick_left", &"replay_back"], [&"stick_right", &"replay_fwd"], [&"home_confirm", &"replay_fly_fwd"], [&"look_left", &"replay_fly_back"], [&"ascend", &"replay_fly_left"], [&"look_right", &"replay_fly_right"], [&"look_up", &"replay_fly_up"], [&"home_cancel", &"replay_fly_down"], [&"fire_missile", &"replay_fly_fast"]]   # 飛行カメラ(F5。リプレイ中だけ)の W A S D E Q Shift は、ほかのアクションと同じキー(再生中は操縦しない。モードが別。2026-12-10)。 G: 屋外のビークルの走行 ⇔ 飛行(旧 F。2026-11-28)= F-16 の脚(場面が別。2026-11-25)。F-16 の操縦桿 = 屋外の前進・旋回と同じ矢印キー(場面が別。2026-11-21)。リプレイの再生中(R2)は、操縦桿・ゲームの GUN と同じキー(再生中は操縦しない。モードが別。2026-12-06)

var _failed := 0


func _process(_delta: float) -> bool:
	var actions = root.get_node("InputActions")

	# JP: F12(スクリーンショット)を送っても、利用者の Pictures フォルダ・クリップボードに触らない(画面つきで回すと撮ってしまう)
	var shot_node = root.get_node("Screenshot")
	shot_node.dir_override = ProjectSettings.globalize_path("user://input_actions_check_shots")
	shot_node.clipboard_enabled = false
	var seen := {}
	for action in actions.BINDINGS:
		_expect("アクション %s が登録されている" % action, InputMap.has_action(action), true)
		for keycode in actions.BINDINGS[action]:
			var shared := seen.has(keycode) and ([seen[keycode], action] in SHARED_ACROSS_SCENES or [action, seen[keycode]] in SHARED_ACROSS_SCENES)
			if not shared:
				_expect("キー %s は %s だけに割り当て" % [OS.get_keycode_string(keycode), action],
					seen.has(keycode), false)
			seen[keycode] = action

	# JP: 表のキーを押したら、そのアクションが押された扱いになる(実機と同じ経路)。
	var ui = root.get_node("UiState")
	for action in actions.BINDINGS:
		if actions.BINDINGS[action].is_empty():
			continue                         # キーの無いアクション(マウスのホイール専用の zoom_in / zoom_out)
		var keycode: Key = actions.BINDINGS[action][0]
		_send(keycode, true)
		_expect("%s: キーを押すと pressed()" % action, actions.pressed(action), true)
		ui.set_menu_open(true)
		_expect("%s: メニュー中は pressed() が false" % action, actions.pressed(action), false)
		ui.set_menu_open(false)
		_send(keycode, false)
		_expect("%s: 離すと false" % action, actions.pressed(action), false)

	# JP: 機体選択(Alt + 1〜4。2026-11-28): Alt つきで押したときだけ反応する。1〜4 だけでは反応しない
	for action in actions.ALT_BINDINGS:
		_expect("アクション %s が登録されている" % action, InputMap.has_action(action), true)
		var number: Key = actions.ALT_BINDINGS[action]
		_send(number, true)
		_expect("%s: Alt なしでは反応しない" % action, Input.is_action_pressed(action), false)
		_send(number, false)
		_send(number, true, true)
		_expect("%s: Alt+数字で反応する" % action, Input.is_action_pressed(action), true)
		_send(number, false, true)
		_expect("%s: 離すと false" % action, Input.is_action_pressed(action), false)
	_expect("旧キー O / B / F の割り当ては無い(O = 出入り、B = F-16 に乗る、F = 走行⇔飛行)",
		[actions.BINDINGS.has(&"enter_exit"), actions.BINDINGS.has(&"board_f16"), actions.BINDINGS[&"toggle_flight_mode"]], [false, false, [KEY_G]])

	# JP: ジョイスティックの軸のアクション。軸の値を送ると、向きに合ったアクションだけが反応する(F-16 の操縦)
	for action in actions.JOY_BINDINGS:
		_expect("ジョイスティックのアクション %s が登録されている" % action, InputMap.has_action(action), true)
	_send_axis(actions.JOY_AXIS_PITCH, 0.8)
	_expect("ピッチ軸 +0.8: joy_pull が反応する", Input.get_action_strength(&"joy_pull") > 0.5, true)
	_expect("ピッチ軸 +0.8: joy_push は反応しない", Input.get_action_strength(&"joy_push"), 0.0)
	_expect("joy_axis(joy_push, joy_pull) が正", actions.joy_axis(&"joy_push", &"joy_pull") > 0.5, true)
	ui.set_menu_open(true)
	_expect("メニュー中は joy_axis が 0", actions.joy_axis(&"joy_push", &"joy_pull"), 0.0)
	ui.set_menu_open(false)
	_send_axis(actions.JOY_AXIS_PITCH, 0.05)        # 遊びの内側
	_expect("遊び(0.12)の内側は 0", actions.joy_axis(&"joy_push", &"joy_pull"), 0.0)
	_send_axis(actions.JOY_AXIS_PITCH, 0.0)

	# JP: マウスのホイールは、zoom_in / zoom_out(F-16 の追尾視点のズーム。2026-11-21)
	for pair in [[MOUSE_BUTTON_WHEEL_UP, &"zoom_in"], [MOUSE_BUTTON_WHEEL_DOWN, &"zoom_out"]]:
		var wheel := InputEventMouseButton.new()
		wheel.button_index = pair[0]
		wheel.pressed = true
		_expect("ホイール %d で %s が押される" % [pair[0], pair[1]], wheel.is_action(pair[1]), true)
	# JP: ロボット・ビークルのジョイスティック: 前後・旋回はアナログ(軸の倒し具合)、ボタンはアクションに届く
	_send_axis(actions.JOY_AXIS_PITCH, -0.6)              # 前に倒す = 前進
	_expect("スティックを前へ 0.6: forward_axis が約 0.55(遊びを除いた分)", absf(actions.forward_axis() - 0.545) < 0.05, true)
	_send_axis(actions.JOY_AXIS_PITCH, 0.9)               # 手前に引く = 後退
	_expect("スティックを手前へ 0.9: forward_axis が負", actions.forward_axis() < -0.8, true)
	_send_axis(actions.JOY_AXIS_PITCH, 0.0)
	_send_axis(actions.JOY_AXIS_ROLL, -0.5)               # 左に倒す = 左旋回(+)
	_expect("スティックを左へ 0.5: turn_axis が正", actions.turn_axis() > 0.4, true)
	_send_axis(actions.JOY_AXIS_ROLL, 0.7)
	_expect("スティックを右へ 0.7: turn_axis が負", actions.turn_axis() < -0.6, true)
	_send_axis(actions.JOY_AXIS_ROLL, 0.0)
	_send(KEY_UP, true)
	_expect("矢印キー(前)は forward_axis = 1", actions.forward_axis(), 1.0)
	_send(KEY_UP, false)
	_expect("何も押さなければ forward_axis / turn_axis は 0", actions.forward_axis() == 0.0 and actions.turn_axis() == 0.0, true)
	for action in actions.JOY_BUTTONS:
		var has_button := false
		for event in InputMap.action_get_events(action):
			if event is InputEventJoypadButton and event.button_index == actions.JOY_BUTTONS[action]:
				has_button = true
		_expect("%s にジョイスティックのボタン %d がある" % [action, actions.JOY_BUTTONS[action]], has_button, true)
	var pad := InputEventJoypadButton.new()
	pad.button_index = actions.JOY_BUTTONS[&"ascend"] as JoyButton
	pad.pressed = true
	Input.parse_input_event(pad)
	Input.flush_buffered_events()
	_expect("ボタン(ascend)を押すと pressed()", actions.pressed(&"ascend"), true)
	var release := InputEventJoypadButton.new()
	release.button_index = pad.button_index
	release.pressed = false
	Input.parse_input_event(release)
	Input.flush_buffered_events()

	# JP: 物理キーだけで登録したアクションは修飾キーを無視する(旧コードの physical_keycode 判定と同じ)。
	# Ctrl+X でも look_down が押された扱いになる。意図した挙動なので、変わったら気づけるよう固定しておく。
	var ctrl_x := InputEventKey.new()
	ctrl_x.physical_keycode = KEY_X
	ctrl_x.ctrl_pressed = true
	ctrl_x.pressed = true
	Input.parse_input_event(ctrl_x)
	Input.flush_buffered_events()
	_expect("Ctrl+X でも look_down", actions.pressed(&"look_down"), true)
	var released := ctrl_x.duplicate()
	released.pressed = false
	Input.parse_input_event(released)
	Input.flush_buffered_events()

	# JP: スクリプトが参照するアクション名が表にあるか(綴り違いは実行時に false が返るだけで気づけない)。
	var regex := RegEx.create_from_string("(?:is_action_pressed|pressed)\\(&\"([a-z_]+)\"")
	var dir := DirAccess.open("res://scripts")
	for file_name in dir.get_files():
		if not file_name.ends_with(".gd"):
			continue
		var text := FileAccess.get_file_as_string("res://scripts/" + file_name)
		for m in regex.search_all(text):
			var name := StringName(m.get_string(1))
			_expect("%s が参照する %s は表にある" % [file_name, name], actions.BINDINGS.has(name), true)

	# エアブレーキのボタン: 既定は 4、付け替えると古い割り当てが消えて 1 つだけになる
	# JP: UiState の保存先を検査用に差し替える(利用者の user://ui.cfg を触らない)
	var real_path: String = ui.cfg_path
	ui.cfg_path = "user://ui_check.cfg"
	var btn_events := func() -> Array:
		return InputMap.action_get_events(&"airbrake").filter(func(e): return e is InputEventJoypadButton)
	var ui_button_before: int = ui.airbrake_button
	var ev: Array = btn_events.call()
	_expect("エアブレーキのボタンが 1 つ", ev.size(), 1)
	_expect("保存済みの番号になっている", int(ev[0].button_index), ui_button_before)
	ui.set_airbrake_button(6)
	ev = btn_events.call()
	_expect("6 へ付け替えると 1 つだけ", ev.size(), 1)
	_expect("番号 6", int(ev[0].button_index), 6)
	ui.set_airbrake_button(99)
	_expect("範囲外は 6 に丸める", ui.airbrake_button, 6)
	ui.set_airbrake_button(ui_button_before)
	# 標的選択のボタン: 既定は 2、付け替えると 1 つだけ(キー R は残る)
	var tgt_events := func() -> Array:
		return InputMap.action_get_events(&"target_next").filter(func(e): return e is InputEventJoypadButton)
	var tgt_before: int = ui.target_button
	var tev: Array = tgt_events.call()
	_expect("標的選択のボタンが 1 つ、既定(または保存値)の番号", [tev.size(), int(tev[0].button_index)], [1, tgt_before])
	ui.set_target_button(5)
	tev = tgt_events.call()
	_expect("標的選択を 5 へ付け替えると 1 つだけ", [tev.size(), int(tev[0].button_index)], [1, 5])
	ui.set_target_button(99)
	_expect("範囲外は 6 に丸める", ui.target_button, 6)
	_expect("キー R は残る", InputMap.action_get_events(&"target_next").any(func(e): return e is InputEventKey), true)
	ui.set_target_button(tgt_before)

	# HUD の単位: 既定は kt・ft、メニューで km/h・m に切り替え。範囲外は丸める。ラベルは主単位+括弧の中に別の単位
	var units_before: int = ui.hud_units
	var hud = load("res://scripts/hud_f16.gd").new()      # preload だとオートロード(UiState)を解決できない
	hud.airspeed = 100.0         # 100 m/s = 194 kt = 360 km/h
	hud.altitude = 500.0         # 絶対高度 500 m = 1640 ft(テープ下の単位の文字はこちら)
	hud.radar_altitude = 300.0   # 電波高度(AR の枠)。単位の文字には使わない
	# 保存ファイルからの読み込み: ファイルが無い・キーが無いときは既定(0)、範囲外は丸める(UiState._ready を呼び直して読ませる)
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://ui_check.cfg"))
	ui._ready()
	_expect("保存ファイルが無いときの単位の既定は kt・ft(0)", ui.hud_units, 0)
	var cfg := ConfigFile.new()
	cfg.set_value("ui", "hud_color_preset", 0)
	cfg.save("user://ui_check.cfg")
	ui._ready()
	_expect("キーが無いときの単位の既定は 0", ui.hud_units, 0)
	cfg.set_value("ui", "hud_units", 99)
	cfg.save("user://ui_check.cfg")
	ui._ready()
	_expect("保存された範囲外(99)は 1 に丸める", ui.hud_units, 1)
	cfg.set_value("ui", "hud_units", -3)
	cfg.save("user://ui_check.cfg")
	ui._ready()
	_expect("保存された範囲外(-3)は 0 に丸める", ui.hud_units, 0)
	# 建物の灯り: 既定 ON、保存して読み直せる、OFF の保存も読める
	_expect("建物の灯りの既定は ON", ui.building_lights, true)
	cfg.set_value("ui", "building_lights", false)
	cfg.save("user://ui_check.cfg")
	ui._ready()
	_expect("保存された OFF を読む", ui.building_lights, false)
	ui.set_building_lights(true)
	var saved := ConfigFile.new()
	saved.load("user://ui_check.cfg")
	_expect("ON に戻すと保存される", saved.get_value("ui", "building_lights", false), true)
	# 建物の詳細(LOD2): 既定 ON(箱へ戻せる)、OFF の保存を読める、ON に戻すと保存される
	_expect("建物の詳細(LOD2)の既定は ON", ui.building_detail, true)
	cfg.set_value("ui", "building_detail", false)
	cfg.save("user://ui_check.cfg")
	ui._ready()
	_expect("保存された OFF を読む(建物の詳細)", ui.building_detail, false)
	ui.set_building_detail(true)
	saved.load("user://ui_check.cfg")
	_expect("ON に戻すと保存される(建物の詳細)", saved.get_value("ui", "building_detail", false), true)
	# ラベルの文字列
	hud.units = hud.Units.IMPERIAL
	_expect("速度のラベル(kt)", hud.speed_unit_text(), "kt(360km/h)")
	_expect("高度のラベル(ft)", hud.altitude_unit_text(), "ft(500m)")
	hud.units = hud.Units.METRIC
	_expect("速度のラベル(km/h)", hud.speed_unit_text(), "km/h(194kt)")
	_expect("高度のラベル(m)", hud.altitude_unit_text(), "m(1640ft)")
	# UiState → HUD の連動(HUD をツリーに入れて _ready を走らせる)。メニューの別の項目を触っても、外から入れた units は戻らない
	hud.free()
	hud = load("res://scripts/hud_f16.gd").new()
	root.add_child(hud)
	_expect("HUD の単位は、起動時にメニューの値(0)", int(hud.units), 0)
	ui.set_hud_units(1)
	_expect("メニューで km/h・m に切り替え", ui.hud_units, 1)
	_expect("HUD に反映される(METRIC)", int(hud.units), 1)
	hud.units = hud.Units.IMPERIAL
	ui.set_help_visible(false)
	_expect("別の項目(操作説明)を触っても、外から入れた単位は戻らない", int(hud.units), 0)
	ui.set_help_visible(true)
	ui.set_hud_units(99)
	_expect("範囲外(99)は 1 に丸める", ui.hud_units, 1)
	ui.set_hud_units(-5)
	_expect("負の値は 0 に丸める", ui.hud_units, 0)
	_expect("HUD に反映される(IMPERIAL)", int(hud.units), 0)
	hud.queue_free()
	# メニューの OptionButton: 2 項目で、選ぶと UiState が変わる。表示の選択は UiState の値に合う
	var menu = load("res://scenes/menu_ui.tscn").instantiate()
	root.add_child(menu)
	var option: OptionButton = menu.get_node("AircraftPanel/Margin/Items/F16Page/HudUnitsRow/HudUnitsOption")
	_expect("単位の選択肢は 2 つ(kt・ft / km/h・m)", option.item_count, 2)
	_expect("起動時の選択は UiState の値(0)", option.selected, 0)
	option.item_selected.emit(1)
	_expect("メニューで 2 番目を選ぶと UiState が 1", ui.hud_units, 1)
	menu.queue_free()
	ui.hud_units = units_before
	ui.set_airbrake_button(ui_button_before)
	ui.cfg_path = real_path
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://ui_check.cfg"))

	print("入力アクションのチェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)
	return true


func _send_axis(axis: int, value: float) -> void:
	var event := InputEventJoypadMotion.new()
	event.axis = axis
	event.axis_value = value
	Input.parse_input_event(event)
	Input.flush_buffered_events()


func _send(keycode: Key, pressed: bool, alt := false) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = keycode
	event.alt_pressed = alt
	event.pressed = pressed
	Input.parse_input_event(event)
	# JP: parse_input_event() の結果は即時に is_action_pressed() へ反映される。
	Input.flush_buffered_events()


func _expect(label: String, actual: Variant, expected: Variant) -> void:
	if actual != expected:
		_failed += 1
		print("  NG %s  (実際 %s / 期待 %s)" % [label, actual, expected])
