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
	# 上昇・下降(無重力の浮遊、ドローン飛行、徒歩のジャンプ)。A = 上昇・Z = 下降(user 指示 2026-12-03。Space・Shift はゲームの GUN・MSL に統一し、Ctrl は外した)。
	# ブーストのキーは無い: 前後のキーを押し続けると加速する(`forward_hold_gain`)
	&"ascend": [KEY_A],
	&"descend": [KEY_Z],
	# F-16 の操縦(飛行の場面)。操縦桿は矢印キー(↑ 押す・↓ 引く・← →)、ペダルは , .、スロットルは [ ](2026-11-21 ユーザー指示。
	# 矢印は歩行・ビークルの前進・旋回と同じキーだが、場面が別。PageUp/PageDown は 89 キー配列で Fn+カーソルのため、スロットルは [ ] にした。
	# 物理キーで、KEY_BRACKETLEFT = JIS の @、KEY_BRACKETRIGHT = JIS の [。凡例は SPECS/input.md)
	&"stick_push": [KEY_UP],
	&"stick_pull": [KEY_DOWN],
	&"stick_left": [KEY_LEFT],
	&"stick_right": [KEY_RIGHT],
	&"pedal_left": [KEY_COMMA],
	&"pedal_right": [KEY_PERIOD],
	&"throttle_up": [KEY_BRACKETLEFT],
	&"throttle_down": [KEY_BRACKETRIGHT],
	# 武器(F-16・屋外のロボット・ビークル。屋外は F2 で ON のとき)。ガン = Space(トリガー)、ミサイル = Shift(刻印2)
	&"fire_gun": [KEY_SPACE],
	&"fire_missile": [KEY_SHIFT],
	# 撃つゲームの MSL の種類の切り替え(赤外線 ⇔ レーダー。2026-12-04 user 指示。F は全場面で空いていた。ジョイスティックには割り当てない)
	&"msl_select": [KEY_F],
	# 標的を近い順に 1 つずつ送って選ぶ(F-16 のターゲット選択。TD ボックスが移る)
	&"target_next": [KEY_R],
	# エアブレーキ: 押している間だけ ON(開度は固定)(ジョイスティックのボタンは既定 JOY_BUTTON_AIRBRAKE、メニューで変更)
	&"airbrake": [KEY_H],
	# 脚の上げ下げ = G、フラップの手動の切り替え(実機の ALT FLAPS)= L(F-16 の場面。G は屋外のビークルの走行⇔飛行、L は他の場面では未使用。場面が別。空港 段階 2。SPECS/airport.md)
	&"gear_toggle": [KEY_G],
	# ホイールブレーキ = B(押している間。F-16 の場面。旧「F-16 に乗る」の B は、2026-11-28 に Alt+4 へ移した)(空港 段階 3)
	&"wheel_brake": [KEY_B],
	# ILS の進入の選択 = I(自動 → 近い順に手動 → 自動。脚を出しているときの HUD。屋外の I = ホームの窓の向き、とは場面が別)(空港 段階 3)
	&"ils_select": [KEY_I],
	# ILS 自動着陸のデモ = U(押すと開始、もう一度で解除。操縦入力(スティック・ペダル・スロットル・ブレーキ)があると、その場で解除。空港 段階 3。屋外の U = ホームの窓の向き、とは場面が別)
	&"autoland": [KEY_U],
	&"flaps_toggle": [KEY_L],
	# 視点を動かす(機体は動かさない)。ワードスター風のダイヤモンド配置(2026-11-21 ユーザー指示): E = 仰ぎ見る(上)、X = 見下ろす(下)、S = 左、D = 右
	&"look_down": [KEY_X],
	&"look_up": [KEY_E],
	&"look_left": [KEY_S],
	&"look_right": [KEY_D],
	&"toggle_view": [KEY_V],
	# F-16 の場面: 視点を 一人称 ⇔ 追尾(三人称。機体の外観が見える)に切り替える = V(toggle_view。歩行・ビークルでは別の意味)、HUD の表示・非表示 = Y
	&"toggle_hud": [KEY_Y],
	&"center_view": [KEY_C],
	# ビークルとシーン。走行 ⇔ 飛行 = G(2026-11-28 ユーザー指示。F-16 の脚と意味を合わせた。F は廃止)。
	# ロボット ⇔ ビークルのキー(旧 G)は廃止(Alt+2 / Alt+3。ジョイスティックのボタンは残す)。出入り(旧 O)・F-16 に乗る(旧 B)も廃止(Alt+1〜4 = ALT_BINDINGS)
	&"toggle_flight_mode": [KEY_G],
	&"swap_vehicle": [],
	&"menu_escape": [KEY_ESCAPE],
	# メニュー(左上のアイコンと同じ): F1 = ☰ メニュー、F2 = ✈ 機体選択・機体の設定、F3 = ✎ エディット、F4 = 効果音(スピーカーの絵)(押すたびに開閉)
	&"menu_main": [KEY_F1],
	&"menu_aircraft": [KEY_F2],
	&"menu_edit": [KEY_F3],
	&"menu_sound": [KEY_F4],
	# 屋内の重力切替(通常 / 低 / 無重力)のキーは、2026-11-21 に削除(ユーザー指示)。✈ メニューの「室内」にある
	# ホームの選択(メニューの「ホームを選ぶ」から入る。開始のキーは無い)。屋外の選択モード: 照準の建物を選ぶ = 右クリックか Enter、やめる = Q。
	# 屋内の試行: 窓の向き = U/I(15°)、床の高さ = N/M(3 m)、決定 = Enter、取消 = Q。右クリックの割り当ては、下の MOUSE_BINDINGS
	&"home_pick": [KEY_ENTER, KEY_KP_ENTER],
	&"home_confirm": [KEY_W],                 # 保存して終了(エディットの各機能・屋内のホームの試行。2026-12-03 user 指示で Enter から W へ)
	&"home_cancel": [KEY_Q],
	&"home_yaw_left": [KEY_U],
	&"home_yaw_right": [KEY_I],
	&"home_floor_down": [KEY_N],
	&"home_floor_up": [KEY_M],
	# 建物の表示・非表示の選択モード(屋外。メニューの「建物の表示・非表示を選ぶ」から入る)の、底の高さの調節。
	# 基準の切り替え = J(中心 → フットプリントの最低・平均・最高 → 周囲の平均・最高)、上げ下げ = M/N(1 m。押し続けると繰り返す。Shift の 5 m は 2026-12-03 に廃止)、戻す = K。屋内の試行(N/M)・F-16 の操縦(J/K)とは場面が別
	&"bldg_align": [KEY_J],
	&"bldg_raise": [KEY_M],
	&"bldg_lower": [KEY_N],
	&"bldg_reset": [KEY_K],
	# コース作成モード(屋外。メニューの「エアレースコース作成」「バルーンコース作成」から入る)。置く・印を選ぶ = home_pick(右クリック・Enter)、高さ = M/N(bldg_raise/lower。10 m。押し続けると繰り返す)、
	# 方位 = U/I(home_yaw_left/right。15°)、最後に置いた 1 つを取り消す(選択・編集では削除)= K(bldg_reset)、W = 保存して終了、Q = 取りやめ。置く ⇔ 選択・編集 = Tab(course_kind。2026-12-03 にリング・バルーンをメニューで分けたので、種類は切り替えない)、
	# リングのピッチ = PageUp/PageDown(5°。PageUp/PageDown のまま。スロットルは @ [ に移した(2026-11-21)ので、F-16 の場面とも重ならない)
	&"course_kind": [KEY_TAB],
	&"course_pitch_up": [KEY_PAGEUP],
	&"course_pitch_down": [KEY_PAGEDOWN],
	# スクリーンショット(scripts/screenshot.gd): F12 = そのまま、Alt+F12 = 画面の表示を消して(物理キーのアクションは修飾キーを無視するので、Alt は押されたイベントで見る)
	&"screenshot": [KEY_F12],
	# リプレイ(SPECS/replay.md): 飛行は自動で記録・保存される(scripts/replay_recorder.gd・replay_file.gd)。F5 は空き(保存キーは不要になった。2026-12-06 user 指示)
	# リプレイの再生(R2。F-16 の場面): F6 = いまの記録(メモリ)を再生 / 再生をやめて操縦へ戻る、F7 = リプレイの選択画面(記録・カメラ・トラックを選んで再生。コメント・キーの一覧)。
	# 再生中だけ: Space = 再生 / 停止、← → = 5 秒 戻る / 進む、Home / End = 先頭 / 末尾。矢印・Space は操縦桿・ゲームの GUN と同じキー(再生中は操縦しないので、場面のモードが別)
	&"replay_toggle": [KEY_F6],
	&"replay_load": [KEY_F7],
	&"replay_play": [KEY_SPACE],
	&"replay_back": [KEY_LEFT],
	&"replay_fwd": [KEY_RIGHT],
	&"replay_home": [KEY_HOME],
	&"replay_end": [KEY_END],
	# リプレイのカメラワーク(R3): O = 自動でカメラ・トラックを作る、F11 = 編集停止中(カメラ操作を記録しない)⇔ 編集中(既定。操作はトラックに記録される)、
	# Delete = いまより後のキーを消す。ホイール = ズーム(カメラごと)、マウス・E X S D = 見回し(トラックが空か、編集停止中のとき)
	# 1〜7 = カメラを直接選ぶ(Cockpit・Chase・Broad・Lead・Oval・Orbit・Fly-by。再生中だけ。Alt + 数字は機体選択なので、Alt つきは無視する)
	&"replay_cam_1": [KEY_1],
	&"replay_cam_2": [KEY_2],
	&"replay_cam_3": [KEY_3],
	&"replay_cam_4": [KEY_4],
	&"replay_cam_5": [KEY_5],
	&"replay_cam_6": [KEY_6],
	&"replay_cam_7": [KEY_7],
	&"replay_cam_from_target": [KEY_9],      # 9 = 標的から自機を見る、0 = 自機から標的を見る(再生中。2026-12-11 user 指示。Alt つきは無視)
	&"replay_cam_to_target": [KEY_0],
	&"replay_look": [KEY_SEMICOLON],       # 見回し ON / OFF(再生中。マウス・E X S D。Free は機体のまわりを回る。トラックに記録する。2026-12-10 user 指示)
	# 地面に固定したカメラ(2026-12-10 user 指示): F8 = 固定点を巡回(Shift = いまの位置を登録、Ctrl = 管制塔を登録)、F5 = 飛行カメラ(位置を決めるために、どこへでも飛ぶ。再生は止まる)
	&"replay_cam_fixed": [KEY_F8],
	&"replay_fly": [KEY_F5],
	&"replay_fly_fwd": [KEY_W],
	&"replay_fly_back": [KEY_S],
	&"replay_fly_left": [KEY_A],
	&"replay_fly_right": [KEY_D],
	&"replay_fly_up": [KEY_E],
	&"replay_fly_down": [KEY_Q],
	&"replay_fly_fast": [KEY_SHIFT],
	&"replay_cam_pause": [KEY_F11],
	&"replay_cam_auto": [KEY_R],               # R = Round(自動でカメラを作る。2026-12-10 user 指示。旧 O)
	&"replay_cam_clear": [KEY_DELETE],
	# 書き出し(R6)の区間: I = イン点、O = アウト点(旧 9・0。2026-12-10 user 指示)をいまの時刻に置く(トラックに保存)、Backspace = 区間を消す。F7 の「書き出し」で、この区間を動画にする(Alt + 数字は機体選択なので、Alt つきは無視する)
	&"replay_mark_in": [KEY_I],
	&"replay_mark_out": [KEY_O],
	&"replay_mark_clear": [KEY_BACKSPACE],
	&"replay_debrief": [KEY_8],              # リプレイの帯(地面から見た経路と慣性系の経路。旧称デブリーフィング。2026-12-09 user 指示。2026-12-10 に名称を「帯」に変更)
	# F-16 の追尾視点のズーム(寄る / 引く)。マウスのホイール(MOUSE_BINDINGS)だけ。キーは無い
	&"zoom_in": [],
	&"zoom_out": [],
	# 時間: P = その場に静止、T = 次の時間帯。(時間の速さ - ^ は 2026-12-10 に削除。user 指示。SPECS/removed-features.md)
	&"time_pause": [KEY_P],
	&"time_next_phase": [KEY_T],
}

## 機体の選択(Alt + 数字。物理キー。2026-11-28 ユーザー指示)。メニュー(✈)が閉じていれば、メニューを開かず即座に切り替える。開いていれば、トグルを押したのと同じ。
## 1 = 室内、2 = ロボット(室外)、3 = ビークル、4 = F-16、5〜 = 追加の機種(F-4EJ・零戦・SPAD XIII・UH-1J。`menu_ui.gd` の VEHICLE_*。データが揃った機種だけ有効)。
const ALT_BINDINGS := {
	&"select_indoor": KEY_1,
	&"select_robot": KEY_2,
	&"select_vehicle": KEY_3,
	&"select_f16": KEY_4,
	# 追加の機種(`AircraftSpec.EXTRA` の順。データが揃っていなければ、メニューが無視する)
	&"select_f4ej": KEY_5,
	&"select_a6m": KEY_6,
	&"select_spad13": KEY_7,
	&"select_uh1j": KEY_8,
}

## アクション名 -> 追加で割り当てるマウスのボタン(BINDINGS のキーに足す)。
const MOUSE_BINDINGS := {
	&"home_pick": [MOUSE_BUTTON_RIGHT],
	&"zoom_in": [MOUSE_BUTTON_WHEEL_UP],
	&"zoom_out": [MOUSE_BUTTON_WHEEL_DOWN],
}

## ジョイスティックの軸(F-16 の操縦)。アクション名 -> [軸の番号, 向き(+1 / −1)]。
## JP: 軸の番号と向きは機種で違う。手元の機種に合わせて、ここだけ直す(軸の確認は tools/joystick_probe.gd)。
## 既定は、Saitek Cyborg V.1 で確認した割り当て(X = 0、Y = 1、スロットルのレバー = 2、ひねり = 3。2026-10-30。他の機種は軸の番号が違う)。
## Godot の Y 軸は、手前(引く)が +。ひねりは右が +。スロットルのレバーは、押し込む(出力を上げる)側が −。
const JOY_AXIS_ROLL := 0
const JOY_AXIS_PITCH := 1
const JOY_AXIS_YAW := 3
const JOY_AXIS_THROTTLE := 2
const JOY_BINDINGS := {
	&"joy_right": [JOY_AXIS_ROLL, 1.0],
	&"joy_left": [JOY_AXIS_ROLL, -1.0],
	&"joy_pull": [JOY_AXIS_PITCH, 1.0],
	&"joy_push": [JOY_AXIS_PITCH, -1.0],
	&"joy_yaw_right": [JOY_AXIS_YAW, 1.0],
	&"joy_yaw_left": [JOY_AXIS_YAW, -1.0],
	&"joy_slider_down": [JOY_AXIS_THROTTLE, 1.0],
	&"joy_slider_up": [JOY_AXIS_THROTTLE, -1.0],
}
## ジョイスティックのボタン(ロボット・ビークルの操作と、F-16 の武器)。アクション名 -> ボタン番号。**機種で番号が違う**ので、手元の機種に合わせて、ここだけ直す
## (確認は tools/joystick_probe.gd)。既定は Saitek Cyborg V.1(3 = 刻印4、4 = 刻印5、5 = 刻印6。0 = トリガー(ガン)、1 = 刻印2(ミサイル))。エアブレーキ(F-16 専用)は別(UiState、既定 4)。
## 歩行・ドローンの前後・旋回は、ボタンでなく軸(下の `forward_axis` / `turn_axis`。JOY_AXIS_PITCH / JOY_AXIS_ROLL)で行う。
const JOY_BUTTONS := {
	&"fire_gun": 0,
	&"fire_missile": 1,
	&"target_next": 2,
	&"swap_vehicle": 3,
	&"ascend": 4,
	&"descend": 5,
}
## 見回しの HAT スイッチ。Godot が SDL の割り当てで HAT を十字キーのボタンにする(Saitek Cyborg V.1 で確認:
## ボタン 11 = 上、12 = 下、13 = 左、14 = 右。2026-11-01 に joystick_probe.gd で確認、実機の向きも確認済み)。
## 軸(4・5 など)には割り当てない: 他の機器の軸(トーブレーキ・トリガー)に反応して視線が張り付くため。軸で届く機種が出たら、そのとき足す。
## アクションは、軸の表(JOY_BINDINGS)でなく、下の登録で作る。
const JOY_LOOK_BUTTONS := {
	&"joy_look_left": JOY_BUTTON_DPAD_LEFT,
	&"joy_look_right": JOY_BUTTON_DPAD_RIGHT,
	&"joy_look_up": JOY_BUTTON_DPAD_DOWN,      # HAT を下に倒す = 首を後ろに引く = 上を見る
	&"joy_look_down": JOY_BUTTON_DPAD_UP,
}
## 操縦桿の遊び(中央のこの範囲は 0 として扱う。0〜1)。スロットルのレバーは遊びなし。
const JOY_DEADZONE := 0.12
## エアブレーキを切り替えるジョイスティックのボタン番号の既定(メニューで 0〜6 から変えられる。UiState が保存する)。機種で違う。
const JOY_BUTTON_AIRBRAKE := 4
## 使うジョイスティックのデバイス番号。-1 は全デバイス。スティックとスロットルが別のデバイス(HOTAS)で、
## スロットル側の軸が操縦桿として読まれてしまうときは、スティックのデバイス番号を指定する(番号は tools/joystick_probe.gd で分かる)。
const JOY_DEVICE := -1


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
	for action in ALT_BINDINGS:
		if InputMap.has_action(action):
			InputMap.erase_action(action)
		InputMap.add_action(action)
		var alt_event := InputEventKey.new()
		alt_event.physical_keycode = ALT_BINDINGS[action]
		alt_event.alt_pressed = true
		InputMap.action_add_event(action, alt_event)
	for action in MOUSE_BINDINGS:
		for button in MOUSE_BINDINGS[action]:
			var click := InputEventMouseButton.new()
			click.button_index = button
			InputMap.action_add_event(action, click)
	for action in JOY_BUTTONS:
		var pad := InputEventJoypadButton.new()
		pad.device = JOY_DEVICE
		pad.button_index = JOY_BUTTONS[action] as JoyButton
		InputMap.action_add_event(action, pad)
	for action in JOY_LOOK_BUTTONS:
		if InputMap.has_action(action):
			InputMap.erase_action(action)
		InputMap.add_action(action)
		var hat := InputEventJoypadButton.new()
		hat.device = JOY_DEVICE
		hat.button_index = JOY_LOOK_BUTTONS[action]
		InputMap.action_add_event(action, hat)
	# JP: メニューの項目選択(ui_*)はキーボード専用にする。Godot 既定では、HAT・左スティック・トリガー(ボタン 0)が ui_* に入っていて、
	# メニュー中にジョイスティックへ触れるとフォーカスが動き、トリガーで項目が押される(2026-11-28 critic)
	for ui_action in InputMap.get_actions():
		if ui_action.begins_with("ui_"):
			for ui_event in InputMap.action_get_events(ui_action):
				if ui_event is InputEventJoypadButton or ui_event is InputEventJoypadMotion:
					InputMap.action_erase_event(ui_action, ui_event)
	set_airbrake_button(airbrake_button)
	set_target_button(target_button)
	for action in JOY_BINDINGS:
		if InputMap.has_action(action):
			InputMap.erase_action(action)
		InputMap.add_action(action, 0.0 if action.begins_with("joy_slider") else JOY_DEADZONE)
		var motion := InputEventJoypadMotion.new()
		motion.device = JOY_DEVICE
		motion.axis = JOY_BINDINGS[action][0]
		motion.axis_value = JOY_BINDINGS[action][1]
		InputMap.action_add_event(action, motion)


## 今のエアブレーキのボタン番号。
var airbrake_button := JOY_BUTTON_AIRBRAKE
## 今の標的選択(target_next)のボタン番号。既定は JOY_BUTTONS の値(Cyborg V.1 では 2 = 刻印3)。
var target_button: int = JOY_BUTTONS[&"target_next"]


## エアブレーキ(押している間だけ ON)のジョイスティックのボタンを付け替える(キーの割り当ては変えない)。
func set_airbrake_button(index: int) -> void:
	airbrake_button = index
	var action := &"airbrake"
	if not InputMap.has_action(action):
		return
	for event in InputMap.action_get_events(action):
		if event is InputEventJoypadButton:
			InputMap.action_erase_event(action, event)
	var button := InputEventJoypadButton.new()
	button.device = JOY_DEVICE
	button.button_index = index as JoyButton
	InputMap.action_add_event(action, button)


## 標的選択(target_next)のジョイスティックのボタンを付け替える(キー R の割り当ては変えない)。
func set_target_button(index: int) -> void:
	target_button = index
	var action := &"target_next"
	if not InputMap.has_action(action):
		return
	for event in InputMap.action_get_events(action):
		if event is InputEventJoypadButton:
			InputMap.action_erase_event(action, event)
	var button := InputEventJoypadButton.new()
	button.device = JOY_DEVICE
	button.button_index = index as JoyButton
	InputMap.action_add_event(action, button)


## アクションが押されているか。メニューを開いている間は常に false。
## JP: 各コントローラが同じ判定を持たずに済むよう、ここに置く。
func pressed(action: StringName) -> bool:
	return UiState.accepts_input() and Input.is_action_pressed(action)


## ジョイスティックの 1 軸の値(−1〜+1。遊びは除いてある)。メニューを開いている間は 0。
## JP: 負の向きと正の向きのアクション名を渡す(例: joy_push, joy_pull)。接続していなければ 0。
func joy_axis(negative: StringName, positive: StringName) -> float:
	if not UiState.accepts_input():
		return 0.0
	return Input.get_action_strength(positive) - Input.get_action_strength(negative)


## 前後のキーを押し続けると加速する(ブーストの代わり。user 指示 2026-12-03)。ロボット・ビークルの全モード。
## JP: 前後の入力(`forward_axis`)の絶対値が HOLD_MIN 以上のまま押し続けた時間で、0 → 1 へ HOLD_RAMP_SEC 秒で上がる。離す(下回る)と 0 に戻る。
## 各コントローラは、最高速度を「通常 → 上限」の間で、この値で補間する。キーは ±1、ジョイスティック・タッチのスティックは 9 割以上倒したとき。
const HOLD_MIN := 0.9
const HOLD_RAMP_SEC := 3.0
var _hold_time := 0.0


func _physics_process(delta: float) -> void:
	if absf(forward_axis()) >= HOLD_MIN:
		_hold_time = minf(_hold_time + delta, HOLD_RAMP_SEC)
	else:
		_hold_time = 0.0


## 押し続けの加速の割合(0〜1)。
func forward_hold_gain() -> float:
	return _hold_time / HOLD_RAMP_SEC


## ロボット・ビークルの前後の入力(−1〜+1。+ が前進)。キー(矢印)は ±1、ジョイスティックは軸の倒し具合(アナログ)。
## JP: 操縦桿を前に倒す(joy_push)= 前進、手前に引く(joy_pull)= 後退。両方あるときは、絶対値の大きいほう。
func forward_axis() -> float:
	return _merge(float(pressed(&"move_forward")) - float(pressed(&"move_back")), joy_axis(&"joy_pull", &"joy_push"))


## ロボット・ビークルの旋回の入力(−1〜+1。+ が左)。キー(矢印)は ±1、ジョイスティックは軸の倒し具合(アナログ)。
func turn_axis() -> float:
	return _merge(float(pressed(&"turn_left")) - float(pressed(&"turn_right")), joy_axis(&"joy_right", &"joy_left"))


func _merge(key: float, stick: float) -> float:
	return key if absf(key) >= absf(stick) else stick
