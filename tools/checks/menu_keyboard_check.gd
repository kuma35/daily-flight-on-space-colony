extends SceneTree
## JP: メニューのキーボード操作(2026-11-28)を確かめる(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/menu_keyboard_check.gd
##
## F2 で ✈ の枠を開くと、いまの機体のトグルにフォーカスが乗る → Tab / 矢印で隣の項目へ移る →
## Enter でチェックが切り替わる(☰ の枠)。枠を閉じると、項目はフォーカスを失う。
## 機体選択の Alt+1〜4 が(追加の機種の Alt+5〜 は、データが無ければ効かない・トグルが薄い)、✈ が閉じているときはメニューを開かない(切り替え自体は f16_travel_check.gd)。

var _frames := 0
var _failed := 0


func _initialize() -> void:
	root.get_node("UiState").cfg_path = "user://menu_keyboard_check_ui.cfg"       # 利用者の ui.cfg を書き換えない
	change_scene_to_file("res://scenes/main.tscn")


func _physics_process(_delta: float) -> bool:
	_frames += 1
	match _frames:
		30:
			_menu()._show_panel(_menu().PANEL_AIRCRAFT)
		32:
			_check_aircraft_focus()
			_key(KEY_RIGHT)
		34:
			var focus := _focus()
			_expect("→ で、隣のトグル(ロボット)へ移る", focus.name if focus != null else "(なし)", "RobotToggle")
			_menu()._show_panel(-1)
		36:
			_expect("枠を閉じると、フォーカスは外れる", _focus(), null)
			_menu()._show_panel(_menu().PANEL_MAIN)
		38:
			var focus := _focus()
			_expect("☰ の枠: 最初の項目にフォーカス", focus.name if focus != null else "(なし)", "HelpCheck")
			var before: bool = _menu().help_check.button_pressed if "help_check" in _menu() else (focus as CheckBox).button_pressed
			_state["help_before"] = before
			_key(KEY_ENTER)
		40:
			var focus := _focus()
			_expect("Enter でチェックが切り替わる", (focus as CheckBox).button_pressed, not _state["help_before"])
			_key(KEY_TAB)
		42:
			var focus := _focus()
			_expect("Tab で次の項目(MessageCheck)へ", focus.name if focus != null else "(なし)", "MessageCheck")
			_key(KEY_ENTER)               # もとへ戻す
		44:
			_key(KEY_TAB, true)           # Shift+Tab で戻る
		46:
			var focus := _focus()
			_expect("Shift+Tab で前の項目(HelpCheck)へ", focus.name if focus != null else "(なし)", "HelpCheck")
			_key(KEY_ENTER)
		47:
			_menu()._show_panel(-1)
			var toggles: Array = _menu().vehicle_toggles
			var spec = load("res://scripts/aircraft_spec.gd")
			var ids: PackedStringArray = spec.extra_ids()
			_expect("F-16 の右に、追加の機種のトグルが並ぶ", toggles.size(), 4 + ids.size())
			var dim_ok := true
			for i in ids.size():
				dim_ok = dim_ok and (toggles[4 + i] as Button).disabled == (not spec.is_available(ids[i]))
			_expect("データ(諸元 + 外観)の無い機種のトグルだけが、薄い(disabled)", dim_ok, true)
			_state["alt5_off"] = not spec.is_available(ids[0])
			_key(KEY_5, false, true)      # データが無ければ、Alt+5 は効かない
		48:
			if _state["alt5_off"]:
				_expect("データの無い機種の Alt+5 では、場面の切り替えが始まらない", root.get_node("SceneRouter").busy, false)
			_expect("Alt+5 は ✈ の枠も開かない", _menu_node_open(), false)
			_key(KEY_4, false, true)      # Alt+4(✈ が閉じている)→ すぐ F-16 へ(場面の読み込みが入る)
		50:
			_expect("Alt+4 で、場面の切り替えが始まった", root.get_node("SceneRouter").busy or current_scene.name == "F16Scene", true)
			_expect("Alt+4 は ✈ の枠を開かない", _menu_node_open(), false)
			_state["joy_ui"] = _ui_joy_events()
			_expect("ui_* にジョイスティックの入力は無い(メニュー中に触れてもフォーカスが動かない)", _state["joy_ui"], 0)
			print("メニューのキーボード操作チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
			quit(0 if _failed == 0 else 1)
			return true
	return false


var _state := {}


func _ui_joy_events() -> int:
	var n := 0
	for action in InputMap.get_actions():
		if action.begins_with("ui_"):
			for e in InputMap.action_get_events(action):
				if e is InputEventJoypadButton or e is InputEventJoypadMotion:
					n += 1
	return n


func _check_aircraft_focus() -> void:
	var focus := _focus()
	_expect("✈ の枠: いまの機体(室内)のトグルにフォーカス", focus.name if focus != null else "(なし)", "IndoorToggle")


func _menu() -> CanvasLayer:
	return current_scene.get_node("MenuUI")


func _menu_node_open() -> bool:
	return root.get_node("UiState").menu_open


func _focus() -> Control:
	return root.gui_get_focus_owner() if root.has_method("gui_get_focus_owner") else null


func _key(keycode: Key, shift := false, alt := false) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.physical_keycode = keycode
		event.keycode = keycode
		event.shift_pressed = shift
		event.alt_pressed = alt
		event.pressed = pressed
		Input.parse_input_event(event)
		Input.flush_buffered_events()


func _expect(label: String, actual: Variant, expected: Variant) -> void:
	if actual != expected:
		_failed += 1
		print("  NG %s  (実際 %s / 期待 %s)" % [label, actual, expected])
	else:
		print("  OK %s" % label)
