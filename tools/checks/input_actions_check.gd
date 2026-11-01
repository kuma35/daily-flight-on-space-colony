extends SceneTree
## JP: InputActions の割り当て表を確かめる(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/input_actions_check.gd
##
## 表のすべてのアクションが InputMap にあり、表のキーを実際に押したとき
## アクションとして反応すること、メニューを開いている間は pressed() が false になることを見る。
## 同じ物理キーを2つのアクションへ割り当てていないかも見る(意図せぬ衝突を防ぐ)。

var _failed := 0


func _process(_delta: float) -> bool:
	var actions = root.get_node("InputActions")

	var seen := {}
	for action in actions.BINDINGS:
		_expect("アクション %s が登録されている" % action, InputMap.has_action(action), true)
		for keycode in actions.BINDINGS[action]:
			_expect("キー %s は %s だけに割り当て" % [OS.get_keycode_string(keycode), action],
				seen.has(keycode), false)
			seen[keycode] = action

	# JP: 表のキーを押したら、そのアクションが押された扱いになる(実機と同じ経路)。
	var ui = root.get_node("UiState")
	for action in actions.BINDINGS:
		var keycode: Key = actions.BINDINGS[action][0]
		_send(keycode, true)
		_expect("%s: キーを押すと pressed()" % action, actions.pressed(action), true)
		ui.set_menu_open(true)
		_expect("%s: メニュー中は pressed() が false" % action, actions.pressed(action), false)
		ui.set_menu_open(false)
		_send(keycode, false)
		_expect("%s: 離すと false" % action, actions.pressed(action), false)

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

	# JP: 物理キーだけで登録したアクションは修飾キーを無視する(旧コードの physical_keycode 判定と同じ)。
	# Ctrl+W でも look_down が押された扱いになる。意図した挙動なので、変わったら気づけるよう固定しておく。
	var ctrl_w := InputEventKey.new()
	ctrl_w.physical_keycode = KEY_W
	ctrl_w.ctrl_pressed = true
	ctrl_w.pressed = true
	Input.parse_input_event(ctrl_w)
	Input.flush_buffered_events()
	_expect("Ctrl+W でも look_down", actions.pressed(&"look_down"), true)
	var released := ctrl_w.duplicate()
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


func _send(keycode: Key, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = keycode
	event.pressed = pressed
	Input.parse_input_event(event)
	# JP: parse_input_event() の結果は即時に is_action_pressed() へ反映される。
	Input.flush_buffered_events()


func _expect(label: String, actual: Variant, expected: Variant) -> void:
	if actual != expected:
		_failed += 1
		print("  NG %s  (実際 %s / 期待 %s)" % [label, actual, expected])
