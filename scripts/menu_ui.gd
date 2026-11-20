extends CanvasLayer
## 画面左上のハンバーガーメニュー。
##
## JP: 屋内・屋外の両シーンに同じものを置く。表示設定は UiState が持っているので、
## シーンをまたいでもチェックの状態が保たれる。
##
## 開いている間はマウスカーソルを出す。閉じたらまたキャプチャに戻す。
## その間ゲーム側の操作は UiState.accepts_input() で止まる。

const AircraftVisual = preload("res://scripts/aircraft_visual.gd")

@onready var hamburger: Button = $HamburgerButton
@onready var panel: PanelContainer = $Panel
@onready var help_check: CheckBox = $Panel/Margin/Items/HelpCheck
@onready var message_check: CheckBox = $Panel/Margin/Items/MessageCheck
@onready var lights_check: CheckBox = $Panel/Margin/Items/LightsCheck
@onready var detail_check: CheckBox = $Panel/Margin/Items/DetailCheck
@onready var game_mode_option: OptionButton = $Panel/Margin/Items/GameModeRow/GameModeOption
@onready var aircraft_row: HBoxContainer = $Panel/Margin/Items/AircraftRow
@onready var aircraft_option: OptionButton = $Panel/Margin/Items/AircraftRow/AircraftOption
@onready var stick_feel_option: OptionButton = $Panel/Margin/Items/StickFeelRow/StickFeelOption
@onready var hud_color_option: OptionButton = $Panel/Margin/Items/HudColorRow/HudColorOption
@onready var hud_units_option: OptionButton = $Panel/Margin/Items/HudUnitsRow/HudUnitsOption
@onready var airbrake_spin: SpinBox = $Panel/Margin/Items/AirbrakeRow/AirbrakeSpin
@onready var target_spin: SpinBox = $Panel/Margin/Items/TargetRow/TargetSpin
@onready var credits_button: Button = $Panel/Margin/Items/CreditsButton
@onready var home_select_button: Button = $Panel/Margin/Items/HomeSelectButton
@onready var home_reset_button: Button = $Panel/Margin/Items/HomeResetButton
@onready var hide_select_button: Button = $Panel/Margin/Items/HideSelectButton
@onready var hide_reset_button: Button = $Panel/Margin/Items/HideResetButton
@onready var course_make_button: Button = $Panel/Margin/Items/CourseMakeButton
@onready var course_clear_button: Button = $Panel/Margin/Items/CourseClearButton
@onready var reset_button: Button = $Panel/Margin/Items/ResetButton
@onready var quit_button: Button = $Panel/Margin/Items/QuitButton

var credits     # クレジット画面 credits_ui.gd(最初に開くときに作る)


func _ready() -> void:
	# JP: ゲーム全体の一時停止(P)中も、メニューは操作できる(初期位置に戻す・終了)。
	process_mode = Node.PROCESS_MODE_ALWAYS
	hamburger.pressed.connect(_toggle)
	help_check.toggled.connect(UiState.set_help_visible)
	message_check.toggled.connect(UiState.set_messages_visible)
	lights_check.toggled.connect(UiState.set_building_lights)
	detail_check.toggled.connect(UiState.set_building_detail)
	game_mode_option.item_selected.connect(UiState.set_game_mode)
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
	reset_button.pressed.connect(_on_reset)
	hide_select_button.pressed.connect(_on_hide_select)
	hide_reset_button.pressed.connect(_on_hide_reset)
	course_make_button.pressed.connect(_on_course_make)
	course_clear_button.pressed.connect(_on_course_clear)
	home_select_button.pressed.connect(_on_home_select)
	home_reset_button.pressed.connect(_on_home_reset)
	quit_button.pressed.connect(_on_quit)
	UiState.changed.connect(_apply)

	help_check.button_pressed = UiState.help_visible
	message_check.button_pressed = UiState.messages_visible
	lights_check.set_pressed_no_signal(UiState.building_lights)
	detail_check.set_pressed_no_signal(UiState.building_detail)
	game_mode_option.select(UiState.game_mode)
	stick_feel_option.select(UiState.stick_feel)
	hud_color_option.select(UiState.hud_color_preset)
	hud_units_option.select(UiState.hud_units)
	airbrake_spin.set_value_no_signal(UiState.airbrake_button)
	target_spin.set_value_no_signal(UiState.target_button)
	_apply()
	_set_open(false)


func _unhandled_input(event: InputEvent) -> void:
	# JP: Esc はメニューを閉じる。開いていなければ各コントローラのマウス解放に流す。
	if event.is_action_pressed(&"menu_escape") and panel.visible:
		_set_open(false)
		get_viewport().set_input_as_handled()


func _toggle() -> void:
	if credits != null and credits.visible:        # クレジットを開いている間は、☰ で状態を変えない
		return
	_set_open(not panel.visible)


func _set_open(open: bool) -> void:
	panel.visible = open
	if open:
		# JP: ホームの選択は、屋内・屋外の場面だけ(F-16 の場面は、対応するメソッドが無いので隠す)
		var scene := get_tree().current_scene
		var has_home: bool = scene != null and scene.has_method("toggle_home_select")
		home_select_button.visible = has_home
		home_reset_button.visible = has_home
		var has_view: bool = scene != null and scene.has_method("toggle_third_person")                # 自機の外観は、F-16 の場面だけ
		aircraft_row.visible = has_view
		if has_view:
			_fill_aircraft_options()
		var has_hide: bool = scene != null and scene.has_method("toggle_hide_select")
		hide_select_button.visible = has_hide
		hide_reset_button.visible = has_hide
		var has_course: bool = scene != null and scene.has_method("toggle_course_make")           # コース作成は、屋外の場面だけ
		course_make_button.visible = has_course
		course_clear_button.visible = has_course
	UiState.set_menu_open(open)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if open else Input.MOUSE_MODE_CAPTURED


## 自機の外観の選択肢を、いまの `user://models/` の中身で作り直す(開くたび。フォルダを足した・消したのが反映される)。
## 先頭は「自作」(名前が空)。選んでいる名前のフォルダが無いときは、「自作」を選んだ状態で出す。
func _fill_aircraft_options() -> void:
	aircraft_option.clear()
	aircraft_option.add_item("自作(粗いジェット機)")
	aircraft_option.set_item_metadata(0, "")
	var names := AircraftVisual.list_models()
	for n in names:
		aircraft_option.add_item(n)
		aircraft_option.set_item_metadata(aircraft_option.item_count - 1, n)
	var selected := 0
	for i in aircraft_option.item_count:
		if str(aircraft_option.get_item_metadata(i)) == UiState.aircraft_visual:
			selected = i
	aircraft_option.select(selected)


func _on_aircraft_selected(index: int) -> void:
	UiState.set_aircraft_visual(str(aircraft_option.get_item_metadata(index)))


## 表示設定を実際のノードに反映する。
## JP: 対象はシーンごとに名前が違う(HelpUI / HelpUIColony)ので、
## ノード名ではなくグループで拾う。
func _apply() -> void:
	for node in get_tree().get_nodes_in_group("help_ui"):
		node.visible = UiState.help_visible
	for node in get_tree().get_nodes_in_group("guide_ui"):
		node.visible = UiState.messages_visible


## 初期位置に戻す。何が初期位置かはシーンごとに違うのでシーンのルートに任せる。
func _on_reset() -> void:
	_set_open(false)
	var scene := get_tree().current_scene
	if scene != null and scene.has_method("reset_to_start"):
		scene.reset_to_start()


## ホームの選択モードを入れる・終える(場面に任せる)。
func _on_home_select() -> void:
	_set_open(false)
	var scene := get_tree().current_scene
	if scene != null and scene.has_method("toggle_home_select"):
		scene.toggle_home_select()


## 建物の表示・非表示の選択モードを入れる・終える(屋外の場面)。
func _on_hide_select() -> void:
	_set_open(false)
	var scene := get_tree().current_scene
	if scene != null and scene.has_method("toggle_hide_select"):
		scene.toggle_hide_select()


## コース作成モードを入れる・終える(屋外の場面)。
func _on_course_make() -> void:
	_set_open(false)
	var scene := get_tree().current_scene
	if scene != null and scene.has_method("toggle_course_make"):
		scene.toggle_course_make()


## いまいるセクタのコースを消す(確認のため、5 秒以内に 2 回押す。場面に任せる)。メニューは開いたままにして、2 回目を押せるようにする。
func _on_course_clear() -> void:
	var scene := get_tree().current_scene
	if scene != null and scene.has_method("reset_course"):
		scene.reset_course()


## 非表示の建物を、全て表示に戻す。
func _on_hide_reset() -> void:
	_set_open(false)
	var scene := get_tree().current_scene
	if scene != null and scene.has_method("reset_hidden"):
		scene.reset_hidden()


## ホームを、起動時に読んだ設定へ戻す(`home.cfg` も書き戻す)。
func _on_home_reset() -> void:
	_set_open(false)
	var scene := get_tree().current_scene
	if scene != null and scene.has_method("reset_home"):
		scene.reset_home()


## クレジット画面を開く。開いている間はメニューの枠を隠し、閉じたら戻す(マウスは出したまま)。
func _on_credits() -> void:
	if credits == null:
		credits = preload("res://scenes/credits_ui.tscn").instantiate()
		add_child(credits)
		credits.closed.connect(func() -> void: panel.visible = true)
	panel.visible = false
	credits.open()


func _on_quit() -> void:
	get_tree().quit()
