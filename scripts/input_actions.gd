extends Node
## Input actions, registered in code from a single table.
##
## JP: 操作入力はキー名ではなくアクション名で読む(Android 対応を見据えたため。SPEC.md 開発原則)。
## キーの割り当てはこの表だけにある。タッチボタンやゲームパッドを足すときは、表に InputEvent を足すか、
## 同じアクション名の InputEventAction を Input.parse_input_event() で流し込む(TouchScreenButton の action 指定もこの経路)。
## Input.action_press() は押下状態だけを変えてイベントを発生させず、_unhandled_input で受けるアクションに届かないので使わない。
## キーは物理キー(キーボード配列に依存しない位置)で割り当てる。
##
## 将来、他の Autoload が起動時に InputMap を読んでも間に合うよう、project.godot では先頭に置く。

## アクション名 -> 割り当てる物理キーの配列。
## 画面に出す操作説明(scenes/help_ui*.tscn)は手で書いてあるので、ここを変えたら合わせる。
const BINDINGS := {
	# 移動・旋回
	&"move_forward": [KEY_UP],
	&"move_back": [KEY_DOWN],
	&"turn_left": [KEY_LEFT],
	&"turn_right": [KEY_RIGHT],
	# 上昇・下降(無重力の浮遊、ドローン飛行、徒歩のジャンプ)とブースト
	&"ascend": [KEY_SPACE],
	&"descend": [KEY_CTRL],
	&"boost": [KEY_SHIFT],
	# F-16 の操縦(飛行の場面)。操縦桿は I/K(押す/引く)と J/L(左/右)、ペダルは Z/X、スロットルは PageUp/PageDown。
	# 矢印キーは歩行・ビークルの操作に使っているので、別のキーにした。
	&"stick_push": [KEY_I],
	&"stick_pull": [KEY_K],
	&"stick_left": [KEY_J],
	&"stick_right": [KEY_L],
	&"pedal_left": [KEY_Z],
	&"pedal_right": [KEY_X],
	&"throttle_up": [KEY_PAGEUP],
	&"throttle_down": [KEY_PAGEDOWN],
	# 視点を動かす(機体は動かさない)。W は見下ろし、S は仰ぎ見る
	&"look_down": [KEY_W],
	&"look_up": [KEY_S],
	&"look_left": [KEY_A],
	&"look_right": [KEY_D],
	&"toggle_view": [KEY_V],
	&"center_view": [KEY_C],
	# ビークルとシーン
	&"toggle_flight_mode": [KEY_F],
	&"swap_vehicle": [KEY_G],
	&"enter_exit": [KEY_E],
	&"menu_escape": [KEY_ESCAPE],
	# 屋内の重力切替(開発者向けデバッグ機能)
	&"gravity_normal": [KEY_1],
	&"gravity_low": [KEY_2],
	&"gravity_zero": [KEY_3],
	# 時間
	&"time_pause": [KEY_P],
	&"time_slower": [KEY_COMMA],
	&"time_faster": [KEY_PERIOD],
	&"time_next_phase": [KEY_T],
}


func _init() -> void:
	register()


## 表のアクションを InputMap に登録する。すでにあるアクションは作り直す。
func register() -> void:
	for action in BINDINGS:
		if InputMap.has_action(action):
			InputMap.erase_action(action)
		InputMap.add_action(action)
		for keycode in BINDINGS[action]:
			var event := InputEventKey.new()
			event.physical_keycode = keycode
			InputMap.action_add_event(action, event)


## アクションが押されているか。メニューを開いている間は常に false。
## JP: 各コントローラが同じ判定を持たずに済むよう、ここに置く。
func pressed(action: StringName) -> bool:
	return UiState.accepts_input() and Input.is_action_pressed(action)
