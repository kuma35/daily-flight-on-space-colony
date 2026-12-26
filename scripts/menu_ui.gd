extends CanvasLayer
## 画面左上のハンバーガーメニュー。
##
## JP: 屋内・屋外の両シーンに同じものを置く。表示設定は UiState が持っているので、
## シーンをまたいでもチェックの状態が保たれる。
##
## 開いている間はマウスカーソルを出す。閉じたらまたキャプチャに戻す。
## その間ゲーム側の操作は UiState.accepts_input() で止まる。

const AircraftVisual = preload("res://scripts/aircraft_visual.gd")

## 枠の番号(`_panels()` の並び)と、機体の番号(機体の枠のトグルの並び)。
const PANEL_MAIN := 0
const PANEL_AIRCRAFT := 1
const PANEL_EDIT := 2
const PANEL_SOUND := 3
const VEHICLE_INDOOR := 0
const VEHICLE_ROBOT := 1
const VEHICLE_VEHICLE := 2
const VEHICLE_F16 := 3
## 追加の機種(`AircraftSpec.EXTRA` の順)は、VEHICLE_EXTRA0 から。F-16 の右に並ぶ(Alt+5〜)。
const VEHICLE_EXTRA0 := 4
const AircraftSpec = preload("res://scripts/aircraft_spec.gd")

@onready var hamburger: Button = $HamburgerButton
@onready var panel: PanelContainer = $Panel
@onready var aircraft_panel: PanelContainer = $AircraftPanel
@onready var edit_panel: PanelContainer = $EditPanel
@onready var aircraft_button: Button = $AircraftButton
@onready var edit_button: Button = $EditButton
@onready var aircraft_jump_button: Button = $Panel/Margin/Items/AircraftJumpButton
@onready var edit_jump_button: Button = $Panel/Margin/Items/EditJumpButton
var _extra_enabled: Array[bool] = []          # 追加の機種ごとの、データが揃っているか(起動時に決める)
@onready var vehicle_toggles: Array[Button] = [
	$AircraftPanel/Margin/Items/Selector/IndoorToggle, $AircraftPanel/Margin/Items/Selector/RobotToggle,
	$AircraftPanel/Margin/Items/Selector/VehicleToggle, $AircraftPanel/Margin/Items/Selector/F16Toggle]
@onready var page_note: Label = $AircraftPanel/Margin/Items/PageNote
## ゲームモード(通常飛行・エアレース・射撃練習・対戦)の行。飛行機とロボット・ビークルで共通(屋内では隠す。user 指示 2026-12-03。前は F-16 のページの「F-16 のモード」)
@onready var game_mode_row: Control = $AircraftPanel/Margin/Items/GameModeRow
@onready var f16_page: VBoxContainer = $AircraftPanel/Margin/Items/F16Page
@onready var edit_note: Label = $EditPanel/Margin/Items/EditNote
@onready var help_check: CheckBox = $Panel/Margin/Items/HelpCheck
@onready var message_check: CheckBox = $Panel/Margin/Items/MessageCheck
@onready var lights_check: CheckBox = $Panel/Margin/Items/LightsCheck
@onready var detail_check: CheckBox = $Panel/Margin/Items/DetailCheck
@onready var mountain_check: CheckBox = $Panel/Margin/Items/MountainCheck
@onready var game_mode_option: OptionButton = $AircraftPanel/Margin/Items/GameModeRow/GameModeOption
@onready var aircraft_row: HBoxContainer = $AircraftPanel/Margin/Items/F16Page/AircraftRow
@onready var ils_range_option: OptionButton = $AircraftPanel/Margin/Items/F16Page/IlsRangeRow/IlsRangeOption
@onready var rings_check: CheckBox = $AircraftPanel/Margin/Items/F16Page/RingsCheck
@onready var tail_check: CheckBox = $AircraftPanel/Margin/Items/F16Page/TailCheck
@onready var sink_check: CheckBox = $AircraftPanel/Margin/Items/F16Page/SinkCheck
@onready var start_option: OptionButton = $AircraftPanel/Margin/Items/F16Page/StartRow/StartOption
@onready var aircraft_option: OptionButton = $AircraftPanel/Margin/Items/F16Page/AircraftRow/AircraftOption
@onready var stick_feel_option: OptionButton = $AircraftPanel/Margin/Items/F16Page/StickFeelRow/StickFeelOption
@onready var hud_color_option: OptionButton = $AircraftPanel/Margin/Items/F16Page/HudColorRow/HudColorOption
@onready var hud_units_option: OptionButton = $AircraftPanel/Margin/Items/F16Page/HudUnitsRow/HudUnitsOption
@onready var airbrake_spin: SpinBox = $AircraftPanel/Margin/Items/F16Page/AirbrakeRow/AirbrakeSpin
@onready var target_spin: SpinBox = $AircraftPanel/Margin/Items/F16Page/TargetRow/TargetSpin
@onready var credits_button: Button = $Panel/Margin/Items/CreditsButton
@onready var home_select_button: Button = $EditPanel/Margin/Items/HomeSelectButton
@onready var home_reset_button: Button = $EditPanel/Margin/Items/HomeResetButton
@onready var hide_select_button: Button = $EditPanel/Margin/Items/HideSelectButton
@onready var sink_select_button: Button = $EditPanel/Margin/Items/SinkSelectButton
@onready var hide_reset_button: Button = $EditPanel/Margin/Items/HideResetButton
@onready var course_make_button: Button = $EditPanel/Margin/Items/CourseMakeButton
@onready var balloon_make_button: Button = $EditPanel/Margin/Items/BalloonMakeButton
@onready var course_clear_button: Button = $EditPanel/Margin/Items/CourseClearButton
@onready var collider_select_button: Button = $EditPanel/Margin/Items/ColliderSelectButton
@onready var collider_clear_button: Button = $EditPanel/Margin/Items/ColliderClearButton
@onready var reset_button: Button = $Panel/Margin/Items/ResetButton
@onready var quit_button: Button = $Panel/Margin/Items/QuitButton

var credits     # クレジット画面 credits_ui.gd(最初に開くときに作る)
## 効果音のメニュー(F4。2026-12-05 user 指示)。ボタン(スピーカーを横から見た絵)と枠は、コードで作る(`_build_sound_menu`)。
var sound_button: Button
var sound_panel: PanelContainer
var _sound_all_check: CheckBox
var _sound_kind_checks := {}        # 種類 → CheckBox


## スピーカーを横から見た絵(箱 = 磁石、台形 = コーン)。字のフォントに頼らず、多角形で描く。全体が OFF のときは斜線を重ねる。
class SpeakerIcon extends Control:
	var off := false:
		set(v):
			off = v
			queue_redraw()

	func _draw() -> void:
		var c := Color(0.92, 0.92, 0.92)
		var s := size
		var cy := s.y * 0.5
		var h := s.y
		# 磁石(左の小さな箱)
		draw_rect(Rect2(Vector2(s.x * 0.22, cy - h * 0.13), Vector2(s.x * 0.16, h * 0.26)), c)
		# コーン(右へ開く台形。縁を少し厚く)
		var cone := PackedVector2Array([
			Vector2(s.x * 0.38, cy - h * 0.10), Vector2(s.x * 0.70, cy - h * 0.34),
			Vector2(s.x * 0.76, cy - h * 0.34), Vector2(s.x * 0.76, cy + h * 0.34),
			Vector2(s.x * 0.70, cy + h * 0.34), Vector2(s.x * 0.38, cy + h * 0.10)])
		draw_colored_polygon(cone, c)
		if off:
			draw_line(Vector2(s.x * 0.18, s.y * 0.82), Vector2(s.x * 0.84, s.y * 0.18), Color(1.0, 0.35, 0.3), 3.0)


const HudF16 = preload("res://scripts/hud_f16.gd")

## Android(画面が物理的に約 15×7cm)で、メニュー全体を何倍に拡大するか(アイコン・パネル・文字。2026-12-03 user 指示: 小さすぎてタッチできない)。
const ANDROID_SCALE := 2.2


func _ready() -> void:
	if OS.has_feature("android"):
		scale = Vector2.ONE * ANDROID_SCALE        # CanvasLayer の拡大。位置・大きさ・タッチの判定が、まとめて拡大される
		# JP: Android では使わない項目を消す(user 指示 2026-12-03):
		# 操作説明 = PC のキーボードの説明、メッセージ = 見ていない(どちらも表示しない。`_apply`)、
		# エディット(✎ とメニューの「エディットへ」)= 使わない、「機体選択・機体の設定へ」= ✈ で足りる
		for c: Control in [help_check, message_check, edit_button, aircraft_jump_button, edit_jump_button]:
			c.visible = false
		# JP: 出発の選択肢の「U で自動着陸」は、PC のキーの説明。Android は ILS-AUTO のボタンがあるので消す。
		# 最終進入には、着陸後の止め方を足す(自動 WB は高速では効かないので、先に A-BRK で減速する。user 指示 2026-12-03)
		for i in start_option.item_count:
			var t := start_option.get_item_text(i).replace("、U で自動着陸", "").replace("・U で自動着陸", "")
			if t.begins_with("最終進入") and t.ends_with(")"):
				t = t.trim_suffix(")") + "・A-BRK で減速後、自動 WB)"
			start_option.set_item_text(i, t)
	# JP: (以前の、ゲーム全体の一時停止(P)中も、メニューが操作できるように。いまの P は静止だが、念のため残す)
	process_mode = Node.PROCESS_MODE_ALWAYS
	hamburger.pressed.connect(_toggle)
	help_check.toggled.connect(UiState.set_help_shown)
	message_check.toggled.connect(UiState.set_messages_visible)
	lights_check.toggled.connect(UiState.set_building_lights)
	detail_check.toggled.connect(UiState.set_building_detail)
	mountain_check.toggled.connect(UiState.set_end_mountain)
	game_mode_option.item_selected.connect(UiState.set_game_mode)
	start_option.item_selected.connect(UiState.set_start_mode)
	ils_range_option.item_selected.connect(UiState.set_ils_range_circ)
	rings_check.toggled.connect(UiState.set_approach_rings)
	tail_check.toggled.connect(UiState.set_relaxed_tail)
	sink_check.toggled.connect(UiState.set_relaxed_sink)
	for name in UiState.STICK_FEEL_NAMES:
		stick_feel_option.add_item(name)
	stick_feel_option.item_selected.connect(UiState.set_stick_feel)
	aircraft_option.item_selected.connect(_on_aircraft_selected)
	hud_color_option.item_selected.connect(UiState.set_hud_color_preset)
	hud_units_option.item_selected.connect(UiState.set_hud_units)
	airbrake_spin.tooltip_text = "0 はガン、1 はミサイル、2 は標的の選択のボタン。0〜2 にすると、同時にエアブレーキも開く"
	airbrake_spin.value_changed.connect(func(v: float) -> void: UiState.set_airbrake_button(int(v)))
	target_spin.tooltip_text = "標的を次へ送るボタン(キー R と同じ)。Cyborg V.1 の既定は 2(刻印3)。0 はガン、1 はミサイルのボタンと重なる(重なると、撃つたびに標的も変わる)"
	target_spin.value_changed.connect(func(v: float) -> void: UiState.set_target_button(int(v)))
	credits_button.pressed.connect(_on_credits)
	aircraft_button.pressed.connect(func() -> void: _toggle_panel(PANEL_AIRCRAFT))
	edit_button.pressed.connect(func() -> void: _toggle_panel(PANEL_EDIT))
	aircraft_jump_button.pressed.connect(func() -> void: _show_panel(PANEL_AIRCRAFT))
	edit_jump_button.pressed.connect(func() -> void: _show_panel(PANEL_EDIT))
	_build_extra_toggles()
	_build_heli_check()
	_build_replay_enabled_check()
	_build_replay_bar_check()
	_build_replay_min_row()
	_build_outdoor_weapons_check()
	_build_vehicle_kind_rows()
	_build_msl_load_row()
	_build_sound_menu()
	if OS.has_feature("android"):
		_android_check_buttons()
		# JP: 機体の選択の「(Alt+1)」などは、キーボードの説明。Android ではキーで選べないので消す(user 指示 2026-12-03)
		var alt := RegEx.create_from_string(" ?\\(Alt\\+\\d+\\)$")
		for b in vehicle_toggles[VEHICLE_F16].get_parent().get_children():
			if b is Button:
				b.text = alt.sub(b.text, "")
	for i in vehicle_toggles.size():
		vehicle_toggles[i].pressed.connect(_on_vehicle_toggle.bind(i))
	reset_button.pressed.connect(_on_reset)
	hide_select_button.pressed.connect(_on_hide_select)
	hide_reset_button.pressed.connect(_on_hide_reset)
	sink_select_button.pressed.connect(_on_sink_select)
	course_make_button.pressed.connect(_on_course_make.bind(true))
	balloon_make_button.pressed.connect(_on_course_make.bind(false))
	course_clear_button.pressed.connect(_on_course_clear)
	collider_select_button.pressed.connect(_on_collider_select)
	collider_clear_button.pressed.connect(_on_collider_clear)
	home_select_button.pressed.connect(_on_home_select)
	home_reset_button.pressed.connect(_on_home_reset)
	quit_button.pressed.connect(_on_quit)
	UiState.changed.connect(_apply)
	UiScale.changed.connect(_apply)               # 窓の大きさで、操作説明の出し方が変わる

	help_check.set_pressed_no_signal(UiState.help_shown())
	message_check.set_pressed_no_signal(UiState.messages_visible)
	lights_check.set_pressed_no_signal(UiState.building_lights)
	detail_check.set_pressed_no_signal(UiState.building_detail)
	mountain_check.set_pressed_no_signal(UiState.end_mountain)
	game_mode_option.select(UiState.game_mode)
	start_option.select(UiState.start_mode)
	ils_range_option.select(UiState.ils_range_circ)
	rings_check.set_pressed_no_signal(UiState.approach_rings)
	tail_check.set_pressed_no_signal(UiState.relaxed_tail)
	sink_check.set_pressed_no_signal(UiState.relaxed_sink)
	stick_feel_option.select(UiState.stick_feel)
	hud_color_option.select(UiState.hud_color_preset)
	hud_units_option.select(UiState.hud_units)
	airbrake_spin.set_value_no_signal(UiState.airbrake_button)
	target_spin.set_value_no_signal(UiState.target_button)
	_apply()
	_set_open(false)
	# JP: 機体の切り替えで移った場面は、✈ の機体の枠を開いた(一時停止の)状態から始める。場面の準備(出現位置の設定)が済んだ `travelled` で枠を開く。
	#     それまでも、メニューを開いた扱いにして、飛行・操作が先に動かないようにする
	if SceneRouter.reopen_aircraft_menu:
		SceneRouter.reopen_aircraft_menu = false
		UiState.set_menu_open(true)
		SceneRouter.travelled.connect(_reopen_after_travel, CONNECT_ONE_SHOT)


## 機体の切り替えで移った場面で、✈ の機体の枠を開く(`SceneRouter.travelled` で。出現位置の設定のあと)。
func _reopen_after_travel(_path: String) -> void:
	_show_panel(PANEL_AIRCRAFT)


func _unhandled_input(event: InputEvent) -> void:
	# JP: Esc は開いているメニューを閉じる。開いていなければ各コントローラのマウス解放に流す。
	# F1 = メニュー、F2 = 機体選択・機体の設定、F3 = エディット(開いていれば閉じる。別のを開いていれば切り替える)。
	if event.is_action_pressed(&"menu_escape") and _open_index() >= 0:
		_show_panel(-1)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed(&"menu_main"):
		_toggle_panel(PANEL_MAIN)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed(&"menu_aircraft"):
		_toggle_panel(PANEL_AIRCRAFT)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed(&"menu_edit"):
		_toggle_panel(PANEL_EDIT)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed(&"menu_sound"):
		_toggle_panel(PANEL_SOUND)
		get_viewport().set_input_as_handled()
	else:
		var index := _select_action_index(event)
		if index >= 0:
			_on_select_key(index)
			get_viewport().set_input_as_handled()


## 機体選択のキー(Alt+1〜4。`InputActions.ALT_BINDINGS`)なら、機体の番号(VEHICLE_*)。違えば -1。
func _select_action_index(event: InputEvent) -> int:
	var names := [&"select_indoor", &"select_robot", &"select_vehicle", &"select_f16"]
	for id in AircraftSpec.extra_ids():
		names.append(StringName("select_" + id))
	for i in names.size():
		if event.is_action_pressed(names[i]):
			return i if _vehicle_enabled(i) else -1               # データが揃っていない機種のキーは、無効
	return -1


## ヘリ(UH-1J)の操縦補助のチェック(UH-1J を選んでいるときだけ出す。コードで足す = 場面の .tscn は変えない)。
var heli_check: CheckBox
var heli_speed_check: CheckBox


## リプレイの操作バーを、スクリーンショット・録画に写すか(F1 のメニュー。既定は写さない)。
var replay_bar_check: CheckBox
var replay_enabled_check: CheckBox
## 記録がこの秒数より短いとき、閉じるときにファイルを消す(0 = 全部残す)。
var replay_min_row: HBoxContainer
var replay_min_spin: SpinBox


## リプレイ機能(飛行の自動記録)を使うか(F1 のメニュー。既定は使う。切ると、記録もファイルへの書き込みもしない)。
func _build_replay_enabled_check() -> void:
	replay_enabled_check = CheckBox.new()
	replay_enabled_check.text = "リプレイ機能を使う(飛行を自動で記録する。F6・F7 で再生。切ると記録も保存もしない)"
	replay_enabled_check.set_pressed_no_signal(UiState.replay_enabled)
	replay_enabled_check.toggled.connect(UiState.set_replay_enabled)
	_add_main_check(replay_enabled_check)


## F1(ハンバーガー)のメニューの、「端の山を表示」の次に足す(コードで足す = 場面の .tscn は変えない)。
func _add_main_check(check: Control) -> void:
	var items: Node = mountain_check.get_parent()
	items.add_child(check)
	var at := mountain_check.get_index() + 1
	for c in [replay_enabled_check, replay_bar_check, replay_min_row]:      # 先に足したものの後ろへ(順に並べる)
		if c != null and c != check and c.get_parent() == items and c.get_index() >= at:
			at = c.get_index() + 1
	items.move_child(check, at)


func _build_replay_min_row() -> void:
	replay_min_row = HBoxContainer.new()
	var label := Label.new()
	label.text = "リプレイを残す最短の長さ(秒。これより短い記録は、トラック・コメントごと、閉じるとき消す。0 = 全部残す)"
	replay_min_row.add_child(label)
	replay_min_spin = SpinBox.new()
	replay_min_spin.min_value = 0
	replay_min_spin.max_value = UiState.REPLAY_MIN_SECONDS_MAX
	replay_min_spin.step = 1
	replay_min_spin.set_value_no_signal(UiState.replay_min_seconds)
	replay_min_spin.value_changed.connect(UiState.set_replay_min_seconds)
	replay_min_row.add_child(replay_min_spin)
	_add_main_check(replay_min_row)


func _build_replay_bar_check() -> void:
	replay_bar_check = CheckBox.new()
	replay_bar_check.text = "リプレイの操作バーを、スクリーンショット・録画に写す(既定は写さない。Alt+F12 は全部消す)"
	replay_bar_check.set_pressed_no_signal(UiState.replay_bar_in_capture)
	replay_bar_check.toggled.connect(UiState.set_replay_bar_in_capture)
	_add_main_check(replay_bar_check)


func _build_heli_check() -> void:
	heli_check = CheckBox.new()
	heli_check.text = "ヘリの操縦補助(スティック = 姿勢の指令・ペダル = 回頭レート・反トルクは自動。切ると、サイクリック・テールロータを直接)"
	heli_check.set_pressed_no_signal(UiState.heli_assist)
	heli_check.toggled.connect(UiState.set_heli_assist)
	heli_check.visible = false
	f16_page.add_child(heli_check)
	heli_speed_check = CheckBox.new()
	heli_speed_check.text = "ヘリの速度表示を符号つきにする(速度テープ = 機首方向の成分で、後進は負・横方向は LAT。切ると、全体の速さ)"
	heli_speed_check.set_pressed_no_signal(UiState.heli_signed_speed)
	heli_speed_check.toggled.connect(UiState.set_heli_signed_speed)
	heli_speed_check.visible = false
	f16_page.add_child(heli_speed_check)


## ロボット・ビークルで、ゲームの GUN・MSL を使うかのチェック(ロボット・ビークルを選んでいるときだけ出す。user 指示 2026-12-03。既定 OFF)。
var outdoor_weapons_check: CheckBox


func _build_outdoor_weapons_check() -> void:
	outdoor_weapons_check = CheckBox.new()
	outdoor_weapons_check.text = "ゲームの GUN・MSL を使う(マウスの見回しの向きで狙う。Space = GUN・Shift = MSL・R = 標的の選択)"
	if OS.has_feature("android"):                  # タッチ: 中央をなぞった見回しの向きで狙う(キー・マウスの説明は出さない。2026-12-04 実機で気づいた)
		outdoor_weapons_check.text = "ゲームの GUN・MSL を使う(見回しの向きで狙う。左上の MSL・GUN のボタン)"
	outdoor_weapons_check.set_pressed_no_signal(UiState.outdoor_weapons)
	outdoor_weapons_check.toggled.connect(UiState.set_outdoor_weapons)
	outdoor_weapons_check.visible = false
	page_note.add_sibling(outdoor_weapons_check)


## ビークルの「種類」と「車体に応じた挙動にする」(ビークルのページだけ。案内の 1 行の下。2026-12-23)。
const VehicleKinds = preload("res://scripts/vehicle_kinds.gd")
var vehicle_kind_row: HBoxContainer
var vehicle_kind_option: OptionButton
var vehicle_tuned_check: CheckBox


func _build_vehicle_kind_rows() -> void:
	vehicle_kind_row = HBoxContainer.new()
	var label := Label.new()
	label.text = "種類"
	vehicle_kind_row.add_child(label)
	vehicle_kind_option = OptionButton.new()
	vehicle_kind_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for kind in VehicleKinds.KINDS:
		vehicle_kind_option.add_item(kind["name"])
		var i := vehicle_kind_option.item_count - 1
		if not VehicleKinds.available(i):                    # 外観モデルが置かれていない種類は、選べない
			vehicle_kind_option.set_item_text(i, kind["name"] + "(モデルなし)")
			vehicle_kind_option.set_item_disabled(i, true)
	vehicle_kind_option.item_selected.connect(func(i: int) -> void: UiState.set_vehicle_kind(VehicleKinds.KINDS[i]["id"]))
	vehicle_kind_row.add_child(vehicle_kind_option)
	vehicle_kind_row.visible = false
	page_note.add_sibling(vehicle_kind_row)
	vehicle_tuned_check = CheckBox.new()
	vehicle_tuned_check.text = "車体に応じた挙動にする(外すと謎ビークルと同じ)"
	vehicle_tuned_check.tooltip_text = "走行モードの挙動。ON は車体に応じた実車寄りの挙動。OFF は以前の謎ビークル並みの挙動(加速と摩擦が大きく、横転しない。謎ビークル自身にも効く)。AE86 などが屋根の端から落ちて回転するのが嫌なときは OFF"
	vehicle_tuned_check.toggled.connect(UiState.set_vehicle_tuned)
	vehicle_tuned_check.visible = false
	vehicle_kind_row.add_sibling(vehicle_tuned_check)


## ゲームの MSL・GUN の満載の数(機体ごと。屋内以外のページに出す。user 指示 2026-12-04・12-05)。値は、表示中のページの機体のもの。
var msl_load_row: HBoxContainer
var msl_ir_spin: SpinBox
var msl_rdr_spin: SpinBox
var gun_spin: SpinBox
var _msl_page_id := ""


func _build_msl_load_row() -> void:
	msl_load_row = HBoxContainer.new()
	msl_load_row.name = "MslLoadRow"
	var label := Label.new()
	label.text = "搭載数(この機体)"
	label.tooltip_text = "空港での補給・やり直しで、この数に戻る。0 = 積まない。"
	msl_load_row.add_child(label)
	msl_ir_spin = _make_msl_spin(msl_load_row, "IR")
	msl_rdr_spin = _make_msl_spin(msl_load_row, "RDR")
	gun_spin = _make_msl_spin(msl_load_row, "GUN")
	gun_spin.max_value = UiState.GUN_LOAD_MAX
	msl_load_row.visible = false
	game_mode_row.add_sibling(msl_load_row)


func _make_msl_spin(row: HBoxContainer, kind_label: String) -> SpinBox:
	var l := Label.new()
	l.text = "  " + kind_label
	row.add_child(l)
	var spin := SpinBox.new()
	spin.min_value = 0
	spin.max_value = UiState.MSL_LOAD_MAX
	spin.step = 1
	spin.value_changed.connect(func(_v: float) -> void: _on_msl_load_changed())
	row.add_child(spin)
	return spin


func _on_msl_load_changed() -> void:
	if _msl_page_id != "":
		UiState.set_weapons_load(_msl_page_id, Vector3i(int(msl_ir_spin.value), int(msl_rdr_spin.value), int(gun_spin.value)))


## ページの番号 → 機体の id(UiState.weapons_load_of のキー)。屋内は ""。
func _vehicle_page_id(index: int) -> String:
	match index:
		VEHICLE_ROBOT: return "robot"
		VEHICLE_VEHICLE: return "vehicle"
		VEHICLE_F16: return "f16"
	if index >= VEHICLE_EXTRA0 and index - VEHICLE_EXTRA0 < AircraftSpec.extra_ids().size():
		return AircraftSpec.extra_ids()[index - VEHICLE_EXTRA0]
	return ""


## 追加の機種のトグルを、F-16 の右に足す(起動時に 1 度)。飛行データと外観が揃っていない機種は、薄くして(disabled)、押せない。
func _build_extra_toggles() -> void:
	var selector := vehicle_toggles[VEHICLE_F16].get_parent()
	var ids := AircraftSpec.extra_ids()
	_extra_enabled.clear()
	for i in ids.size():
		var ok := AircraftSpec.is_available_at_startup(ids[i])
		_extra_enabled.append(ok)
		var b := Button.new()
		b.toggle_mode = true
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.text = "%s (Alt+%d)" % [AircraftSpec.label(ids[i]), VEHICLE_EXTRA0 + i + 1]
		b.disabled = not ok
		if not ok:
			b.tooltip_text = "飛行データか外観モデルが無いので、選べない"
		selector.add_child(b)
		vehicle_toggles.append(b)


## 機体 index が選べるか(追加の機種は、データが揃っているとき。それ以外は常に)。
func _vehicle_enabled(index: int) -> bool:
	var k := index - VEHICLE_EXTRA0
	return k < 0 or (k < _extra_enabled.size() and _extra_enabled[k])


## 飛行の場面の機体(F-16 か、追加の機種)か。
func _is_flight(index: int) -> bool:
	return index == VEHICLE_F16 or index >= VEHICLE_EXTRA0


## 機体選択のキー(2026-11-28)。✈ の枠が開いていれば、トグルを押したのと同じ(開いたまま・場面が変わるときは移った先で開き直す)。
## 閉じていれば、メニューを開かず、すぐ切り替える(出発・設定は、前に決めたまま。移った先もそのまま始まる)。メイン・エディットの枠・クレジットを開いている間は、何もしない。
func _on_select_key(index: int) -> void:
	if credits != null and credits.visible:
		return
	var open := _open_index()
	if open == PANEL_AIRCRAFT:
		_on_vehicle_toggle(index)
	elif open < 0:
		_switch_now(index)


## ✈ の枠を開かずに、機体 index へ切り替える。いまの機体なら何もしない。ホームの試行中なら、試行は取り消す(`_on_vehicle_toggle` と同じ)。
func _switch_now(index: int) -> void:
	var current := _current_vehicle()
	if index == current or SceneRouter.busy:
		return
	if SceneRouter.previewing:
		SceneRouter.cancel_preview()
		SceneRouter.home_select_return = {}
	SceneRouter.reopen_aircraft_menu = false
	_switch_vehicle(current, index)


## 開いている枠の番号(PANEL_*)。どれも開いていなければ -1。
func _open_index() -> int:
	for i in _panels().size():
		if _panels()[i].visible:
			return i
	return -1


func _panels() -> Array[PanelContainer]:
	return [panel, aircraft_panel, edit_panel, sound_panel]


func _toggle() -> void:
	_toggle_panel(PANEL_MAIN)


## 指定の枠を開く(開いていれば閉じる)。クレジットを開いている間は、状態を変えない。
func _toggle_panel(index: int) -> void:
	if credits != null and credits.visible:
		return
	_show_panel(-1 if _open_index() == index else index)


## 全部閉じる(false)か、メインの枠を開く(true)。
func _set_open(open: bool) -> void:
	_show_panel(PANEL_MAIN if open else -1)


## index の枠だけを開く(-1 で全部閉じる)。開いている間はマウスを出し、ゲーム側の操作を止める。
func _show_panel(index: int) -> void:
	var panels := _panels()
	if index != _open_index():
		SoundManager.play("ui_click", "ui", -8.0)                # 枠の開け閉め・切り替えのクリック
	for i in panels.size():
		panels[i].visible = (i == index)
	if index == PANEL_AIRCRAFT:
		_refresh_aircraft_panel()
	elif index == PANEL_EDIT:
		_refresh_edit_panel()
	if index >= 0:
		_focus_first(panels[index])                          # キーボード操作: Tab・矢印で項目を選び、Enter で決定(Godot のフォーカス)
	UiState.set_menu_open(index >= 0)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if index >= 0 else Input.MOUSE_MODE_CAPTURED       # P の静止中も、メニューが無ければキャプチャ(見回しを続ける。ユーザー指示 2026-11-21)


## 枠の中の、キーボードで操作できる最初の項目にフォーカスを置く。機体の枠は、いまの機体のトグルから(押されている = いまの機体)。
func _focus_first(root: Control) -> void:
	var first: Control = null
	for c in _focusables(root):
		if c in vehicle_toggles and (c as BaseButton).button_pressed:        # 機体の枠: いまの機体(押されているトグル)から
			c.grab_focus()
			return
		if first == null:
			first = c
	if first != null:
		first.grab_focus()


## node の下で、見えていて、フォーカスを受ける操作項目(画面の上から下の順)。
func _focusables(node: Node) -> Array[Control]:
	var out: Array[Control] = []
	for child in node.get_children():
		if child is Control:
			var ctrl := child as Control
			if not ctrl.visible:
				continue
			if ctrl.focus_mode == Control.FOCUS_ALL and not (ctrl is BaseButton and (ctrl as BaseButton).disabled):
				out.append(ctrl)
		out.append_array(_focusables(child))
	return out


## いまの場面の機体の番号(VEHICLE_*)。屋内 = 0、屋外 = ロボット 1 / ビークル 2、F-16 = 3。
func _current_vehicle() -> int:
	var scene := get_tree().current_scene
	if scene == null:
		return VEHICLE_INDOOR
	if scene.has_method("toggle_third_person"):
		var k := AircraftSpec.extra_ids().find(String(scene.get("aircraft_type")))
		return VEHICLE_F16 if k < 0 else VEHICLE_EXTRA0 + k
	if scene.has_method("toggle_hide_select"):
		return VEHICLE_VEHICLE if bool(scene.get("riding")) else VEHICLE_ROBOT
	return VEHICLE_INDOOR


## 機体の枠を開くとき: 選択を、いまの機体に合わせ、その機体の項目を出す。
## JP: トグルは、機体の切り替えそのもの(`_on_vehicle_toggle`)。ここでは、いまの機体を選んだ状態にするだけ。
func _refresh_aircraft_panel() -> void:
	_select_vehicle(_current_vehicle())
	_fill_aircraft_options()


## 機体のトグルを押した: いまの機体と違えば、その機体へ切り替える(場面の読み込みが入ることがある)。
func _on_vehicle_toggle(index: int) -> void:
	var current := _current_vehicle()
	if index == current or SceneRouter.busy or not _vehicle_enabled(index):
		_select_vehicle(current)
		return
	# JP: 場面が変わる切り替えは、メニューを閉じ、移った先で ✈ の機体の枠を開き直す(`reopen_aircraft_menu`)。同じ場面の中(ロボット ⇔ ビークル)は、枠を開いたまま
	var same_scene := (current == VEHICLE_ROBOT or current == VEHICLE_VEHICLE) and (index == VEHICLE_ROBOT or index == VEHICLE_VEHICLE)
	if not same_scene:
		_show_panel(-1)
	# JP: ホームの試行中(屋内)に切り替えたら、試行は取り消す(仮のホームを残さない)
	if SceneRouter.previewing:
		SceneRouter.cancel_preview()
		SceneRouter.home_select_return = {}
	SceneRouter.reopen_aircraft_menu = not same_scene
	_switch_vehicle(current, index)
	if same_scene:
		_refresh_aircraft_panel()                      # 乗り降りの結果(降りられない場合もある)に、選択を合わせる
	elif not SceneRouter.busy:
		SceneRouter.reopen_aircraft_menu = false      # 場面の移動が始まらなかった(条件で断られた)。次の移動に持ち越さない


## 機体 from から to へ切り替える。位置は、いまいる場所を引き継ぐ(屋内からは、屋外の出現位置)。
## JP: ロボット ⇔ ビークルは、旧 G と同じ(制限なし。空中でも降り、遠くてもビークルのいる所で乗る)。
func _switch_vehicle(from: int, to: int) -> void:
	var scene := get_tree().current_scene
	if scene == null:
		return
	var outdoor := from == VEHICLE_ROBOT or from == VEHICLE_VEHICLE
	if _is_flight(to):                                    # F-16 か追加の機種: 同じ飛行の場面を、機種を決めて開く
		var k := to - VEHICLE_EXTRA0
		var prev_type: String = SceneRouter.aircraft_type
		SceneRouter.aircraft_type = AircraftSpec.extra_ids()[k] if k >= 0 else AircraftSpec.DEFAULT_NAME
		if outdoor:
			scene.board_f16()
		else:
			SceneRouter.go_f16()                          # 屋内・飛行の場面から: 飛行の場面の既定の出発(機種を変えるときは、場面を開き直す)
		if not SceneRouter.busy:
			SceneRouter.aircraft_type = prev_type         # 場面の移動が始まらなかった: 機種だけ変わらないよう、戻す
		return
	match to:
		VEHICLE_INDOOR:
			SceneRouter.go_indoor()
		VEHICLE_ROBOT:
			if outdoor:
				scene.request_riding(false)
			elif _is_flight(from):
				scene.leave_to_outdoor(true)
			else:
				SceneRouter.go_outdoor_robot_from_indoor()
		VEHICLE_VEHICLE:
			if outdoor:
				scene.request_riding(true)
			elif _is_flight(from):
				scene.leave_to_outdoor(false)
			else:
				SceneRouter.go_outdoor()


func _select_vehicle(index: int) -> void:
	for i in vehicle_toggles.size():
		vehicle_toggles[i].set_pressed_no_signal(i == index)
	var f16 := _is_flight(index)
	f16_page.visible = f16
	if heli_check != null:
		heli_check.visible = index >= VEHICLE_EXTRA0 and AircraftSpec.extra_ids()[index - VEHICLE_EXTRA0] == "uh1j"
		heli_check.set_pressed_no_signal(UiState.heli_assist)
		heli_speed_check.visible = heli_check.visible
		heli_speed_check.set_pressed_no_signal(UiState.heli_signed_speed)
	aircraft_row.visible = index == VEHICLE_F16           # 外観の選択は F-16 用(追加の機種は、機種ごとの外観)
	var indoor := index == VEHICLE_INDOOR
	game_mode_row.visible = not indoor
	if msl_load_row != null:
		_msl_page_id = _vehicle_page_id(index)
		msl_load_row.visible = _msl_page_id != ""
		var load: Vector3i = UiState.weapons_load_of(_msl_page_id)
		msl_ir_spin.set_value_no_signal(load.x)
		msl_rdr_spin.set_value_no_signal(load.y)
		gun_spin.set_value_no_signal(load.z)
	# JP: ロボットとビークルは、トグルは別だが出す項目は共通(屋外の項目: ゲームモードと、ゲームの GUN・MSL)
	var outdoor_page := not f16 and not indoor
	page_note.visible = not f16                       # 室内は、項目が無いので、案内の 1 行だけ出す(パネルが空にならないように)
	if indoor:
		page_note.text = "室内には、設定する項目がありません。機体(ロボット・ビークル・飛行機)を選ぶと、その設定が出ます。"
	else:
		page_note.text = "屋外(ロボット・ビークル共通)の設定。対戦の敵機は、ロボット・ビークルを狙わない。"
	if vehicle_kind_row != null:
		vehicle_kind_row.visible = index == VEHICLE_VEHICLE
		vehicle_tuned_check.visible = index == VEHICLE_VEHICLE
		vehicle_kind_option.select(VehicleKinds.index_of(VehicleKinds.usable(UiState.vehicle_kind)["id"]))
		vehicle_tuned_check.set_pressed_no_signal(UiState.vehicle_tuned)
	if outdoor_weapons_check != null:
		outdoor_weapons_check.visible = outdoor_page
		outdoor_weapons_check.set_pressed_no_signal(UiState.outdoor_weapons)


## エディットは、屋外のビークルに乗っているときだけ使える。それ以外では項目を薄くして、案内を出す。
func _edit_allowed() -> bool:
	return _current_vehicle() == VEHICLE_VEHICLE


func _refresh_edit_panel() -> void:
	var allowed := _edit_allowed()
	for button in _edit_buttons():
		button.modulate = Color.WHITE if allowed else Color(1, 1, 1, 0.4)
	edit_note.visible = not allowed
	edit_note.text = "エディットは、屋外のビークルに乗っているときに使う。部屋・F-16 からは Alt+3 で屋外のビークルに乗ってから開く。"


func _edit_buttons() -> Array[Button]:
	return [home_select_button, home_reset_button, hide_select_button, hide_reset_button, sink_select_button,
		course_make_button, balloon_make_button, course_clear_button, collider_select_button, collider_clear_button]


## エディットの項目を押したとき、使えない場面なら案内を出して false(何もしない)。
func _edit_gate() -> bool:
	if _edit_allowed():
		return true
	_refresh_edit_panel()
	return false


## 自機の外観の選択肢を、いまの `user://models/` の中身で作り直す(開くたび。フォルダを足した・消したのが反映される)。
## 先頭は「自作」(名前が空)。選んでいる名前のフォルダが無いときは、「自作」を選んだ状態で出す。
func _fill_aircraft_options() -> void:
	aircraft_option.clear()
	aircraft_option.add_item("自作(粗いジェット機)")
	aircraft_option.set_item_metadata(0, "")
	var names := AircraftVisual.list_models()
	for n in names:
		if VehicleKinds.KINDS.any(func(kind: Dictionary) -> bool: return kind.get("model", "") == n):
			continue                                           # ビークルの種類の外観(自動車)は、機体の外観に出さない
		aircraft_option.add_item(n)
		aircraft_option.set_item_metadata(aircraft_option.item_count - 1, n)
	var selected := 0
	for i in aircraft_option.item_count:
		if str(aircraft_option.get_item_metadata(i)) == UiState.aircraft_visual:
			selected = i
	aircraft_option.select(selected)


func _on_aircraft_selected(index: int) -> void:
	UiState.set_aircraft_visual(str(aircraft_option.get_item_metadata(index)))


## Android: チェックボックスを、行全体が枠つきのボタンに見えるようにする(user 指示 2026-12-03)。
## JP: 小さい画面では、上下の行と区別できず、押したい行を押せなかった。CheckBox は、もともと行全体で
## トグルするので、見た目だけを変える: 枠を描き、ON は明るく塗る、行を高く・間を空ける。
func _android_check_buttons() -> void:
	var off := StyleBoxFlat.new()
	off.bg_color = Color(0.14, 0.15, 0.18, 1.0)
	off.border_color = Color(0.45, 0.50, 0.58, 1.0)
	off.set_border_width_all(1)
	off.set_corner_radius_all(4)
	off.set_content_margin_all(6)
	var on := off.duplicate() as StyleBoxFlat
	on.bg_color = Color(0.22, 0.38, 0.62, 1.0)
	on.border_color = Color(0.70, 0.80, 0.95, 1.0)
	for c in find_children("*", "CheckBox", true, false):
		var cb := c as CheckBox
		cb.custom_minimum_size.y = maxf(cb.custom_minimum_size.y, 40.0)
		for st in [&"normal", &"hover", &"focus"]:
			cb.add_theme_stylebox_override(st, off)
		for st in [&"pressed", &"hover_pressed"]:
			cb.add_theme_stylebox_override(st, on)
		cb.add_theme_stylebox_override(&"focus", StyleBoxEmpty.new())
		var box := cb.get_parent() as BoxContainer
		if box != null and box.vertical:
			box.add_theme_constant_override(&"separation", 12)


## 表示設定を実際のノードに反映する。
## JP: 対象はシーンごとに名前が違う(HelpUI / HelpUIColony)ので、
## ノード名ではなくグループで拾う。
func _apply() -> void:
	if OS.has_feature("android"):
		# JP: 左上のアイコン(☰ ✈ ✎)を、HUD の色に合わせる。白は、明るい空の上で見えない(user 指示 2026-12-03)。PC は変えない
		var hud: Color = HudF16.PRESET_COLORS.get(UiState.hud_color_preset, HudF16.PRESET_COLORS[HudF16.ColorPreset.RED])
		for b in [hamburger, aircraft_button, edit_button, sound_button]:
			b.modulate = Color(hud, 1.0)
	_refresh_sound_panel()
	help_check.set_pressed_no_signal(UiState.help_shown())
	var android := OS.has_feature("android")      # Android では、操作説明・メッセージを出さない(`_ready`)
	for node in get_tree().get_nodes_in_group("help_ui"):
		node.visible = UiState.help_shown() and not android
	for node in get_tree().get_nodes_in_group("guide_ui"):
		node.visible = UiState.messages_visible and not android


## 初期位置に戻す。何が初期位置かはシーンごとに違うのでシーンのルートに任せる。
func _on_reset() -> void:
	_set_open(false)
	var scene := get_tree().current_scene
	if scene != null and scene.has_method("reset_to_start"):
		scene.reset_to_start()


## ホームの選択モードを入れる・終える(場面に任せる)。
func _on_home_select() -> void:
	if not _edit_gate():
		return
	_set_open(false)
	var scene := get_tree().current_scene
	if scene != null and scene.has_method("toggle_home_select"):
		scene.toggle_home_select()


## 建物の表示・非表示の選択モードを入れる・終える(屋外の場面)。
func _on_hide_select() -> void:
	if not _edit_gate():
		return
	_set_open(false)
	var scene := get_tree().current_scene
	if scene != null and scene.has_method("toggle_hide_select"):
		scene.toggle_hide_select()


## 建物を地形にめり込ませる(底の高さの調節)モードを入れる・終える(屋外の場面)。
func _on_sink_select() -> void:
	if not _edit_gate():
		return
	_set_open(false)
	var scene := get_tree().current_scene
	if scene != null and scene.has_method("toggle_sink_select"):
		scene.toggle_sink_select()


## コース作成モード(ring = true: エアレースのリング、false: バルーン)を入れる・終える(屋外の場面)。
func _on_course_make(ring: bool) -> void:
	if not _edit_gate():
		return
	_set_open(false)
	var scene := get_tree().current_scene
	if scene != null and scene.has_method("toggle_course_make"):
		scene.toggle_course_make(ring)


## いまいるセクタのコースを消す(確認のため、5 秒以内に 2 回押す。場面に任せる)。メニューは開いたままにして、2 回目を押せるようにする。
func _on_course_clear() -> void:
	if not _edit_gate():
		return
	var scene := get_tree().current_scene
	if scene != null and scene.has_method("reset_course"):
		scene.reset_course()


## LOD2 の衝突判定の分割の選択モードを入れる・終える(屋外の場面)。
func _on_collider_select() -> void:
	if not _edit_gate():
		return
	_set_open(false)
	var scene := get_tree().current_scene
	if scene != null and scene.has_method("toggle_collider_select"):
		scene.toggle_collider_select()


## 分割した衝突判定を、全て元に戻す(確認のため、5 秒以内に 2 回押す。場面に任せる)。メニューは開いたままにして、2 回目を押せるようにする。
func _on_collider_clear() -> void:
	if not _edit_gate():
		return
	var scene := get_tree().current_scene
	if scene != null and scene.has_method("reset_colliders"):
		scene.reset_colliders()


## 非表示の建物を、全て表示に戻す。
func _on_hide_reset() -> void:
	if not _edit_gate():
		return
	_set_open(false)
	var scene := get_tree().current_scene
	if scene != null and scene.has_method("reset_hidden"):
		scene.reset_hidden()


## ホームを、起動時に読んだ設定へ戻す(`home.cfg` も書き戻す)。
func _on_home_reset() -> void:
	if not _edit_gate():
		return
	_set_open(false)
	var scene := get_tree().current_scene
	if scene != null and scene.has_method("reset_home"):
		scene.reset_home()


## クレジット画面を開く。開いている間はメニューの枠を隠し、閉じたら戻す(マウスは出したまま)。
func _on_credits() -> void:
	if credits == null:
		credits = preload("res://scenes/credits_ui.tscn").instantiate()
		add_child(credits)
		credits.closed.connect(func() -> void:
			panel.visible = true
			_focus_first(panel))
	panel.visible = false
	credits.open()


func _on_quit() -> void:
	ReplayExport.request_quit()                  # 動画の書き出し中は、確認を出す


## 効果音のメニュー(F4)を作る: 左上のアイコン列の右のボタンと、全体・種類ごとの ON/OFF の枠。
## JP: ボタンの位置は ✎ の右(Android は ✎ を出さないので、✎ の位置)。枠は、ほかの枠と同じ位置・形。
func _build_sound_menu() -> void:
	sound_button = Button.new()
	sound_button.name = "SoundButton"
	sound_button.focus_mode = Control.FOCUS_NONE
	var x := 120.0 if OS.has_feature("android") else 170.0
	sound_button.position = Vector2(x, 20.0)
	sound_button.size = Vector2(44.0, 38.0)
	sound_button.tooltip_text = "効果音(F4)"
	var icon := SpeakerIcon.new()
	icon.name = "Speaker"
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.set_anchors_preset(Control.PRESET_FULL_RECT)
	sound_button.add_child(icon)
	add_child(sound_button)
	sound_button.pressed.connect(func() -> void: _toggle_panel(PANEL_SOUND))

	sound_panel = PanelContainer.new()
	sound_panel.name = "SoundPanel"
	sound_panel.visible = false
	sound_panel.position = Vector2(20.0, 64.0)
	var margin := MarginContainer.new()
	for side in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + side, 12)
	for side in ["top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 10)
	sound_panel.add_child(margin)
	var items := VBoxContainer.new()
	items.add_theme_constant_override(&"separation", 6)
	if OS.has_feature("android"):
		# JP: Android は項目が大きく(高さ 40・間隔 12)、拡大(ANDROID_SCALE)もするので、12 項目が画面の高さに収まらない。
		# 画面の高さに合わせた縦のスクロールに入れる
		var scroll := ScrollContainer.new()
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		var vh: float = get_viewport().get_visible_rect().size.y / ANDROID_SCALE
		scroll.custom_minimum_size = Vector2(0.0, maxf(vh - 64.0 - 40.0, 120.0))
		margin.add_child(scroll)
		scroll.add_child(items)
	else:
		margin.add_child(items)
	_sound_all_check = CheckBox.new()
	_sound_all_check.text = "効果音(全体)"
	_sound_all_check.toggled.connect(func(on: bool) -> void:
		UiState.set_sound_on(on)
		SoundManager.play("ui_click", "ui", -8.0))
	items.add_child(_sound_all_check)
	items.add_child(HSeparator.new())
	for kind in SoundManager.KINDS:
		var cb := CheckBox.new()
		cb.text = SoundManager.KIND_NAMES[kind]
		cb.toggled.connect(func(on: bool) -> void:
			UiState.set_sound_kind(kind, on)
			SoundManager.play("ui_click", "ui", -8.0))
		items.add_child(cb)
		_sound_kind_checks[kind] = cb
	add_child(sound_panel)
	_refresh_sound_panel()


## 効果音の枠とボタンの絵を、UiState に合わせる。全体が OFF のときは、種類ごとの項目を薄く(押せなく)する(値は保つ)。
func _refresh_sound_panel() -> void:
	if sound_panel == null:
		return
	_sound_all_check.set_pressed_no_signal(UiState.sound_on)
	for kind in _sound_kind_checks:
		var cb: CheckBox = _sound_kind_checks[kind]
		cb.set_pressed_no_signal(UiState.sound_kind_on(kind))
		cb.disabled = not UiState.sound_on
	(sound_button.get_node("Speaker") as SpeakerIcon).off = not UiState.sound_on
