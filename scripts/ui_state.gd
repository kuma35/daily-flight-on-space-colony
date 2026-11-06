extends Node
## UI の表示設定を持つ Autoload シングルトン。
##
## JP: 操作説明とメッセージの表示ON/OFFは、シーンを行き来しても保たれてほしいので
## ここに置く。gravity_state.gd / time_state.gd と同じく状態管理だけを担当し、
## 見た目の処理(実際にノードを隠す)は menu_ui.gd が受け持つ。

signal changed

## 操作説明UI(画面上部)を表示するか。
var help_visible := true
## 案内役のメッセージ(画面下部)を表示するか。
var messages_visible := true

## 夜の建物の灯り(地形の建物の自己発光)をつけるか。OFF のときは灯りなし(昼と同じ見た目)。user://ui.cfg に保存する。
var building_lights := true

## F-16 の HUD の色(HudF16.ColorPreset の値。0 緑 / 1 アンバー / 2 赤)。user://ui.cfg に保存する。
var hud_color_preset := 0
## F-16 の HUD の速度・高度の単位(HudF16.Units の値。0 = ノット(kt)・フィート(ft)、1 = km/h・メートル(m))。
## 既定は実機と同じ 0。user://ui.cfg に保存する。
var hud_units := 0
## エアブレーキのジョイスティックのボタン番号(0〜6)。user://ui.cfg に保存する。
var airbrake_button := 4
## F-16 の遊び方(GameMode の値)。メニューで選ぶ。保存しない(起動のたびに通常飛行)。
enum GameMode { NORMAL, AIR_RACE, GUNNERY }
var game_mode := GameMode.NORMAL
## 保存先。検査で差し替えられるよう変数にしてある。
var cfg_path := "user://ui.cfg"

## メニューを開いているか。
## JP: 開いている間はマウスカーソルを出すので、ゲーム側の操作を止める必要がある。
## 各コントローラはこれを見て入力を無視する。
var menu_open := false


func set_help_visible(value: bool) -> void:
	help_visible = value
	changed.emit()


func set_messages_visible(value: bool) -> void:
	messages_visible = value
	changed.emit()


func _ready() -> void:
	var file := ConfigFile.new()
	if file.load(cfg_path) == OK:
		hud_color_preset = clampi(int(file.get_value("ui", "hud_color_preset", 0)), 0, 2)
		hud_units = clampi(int(file.get_value("ui", "hud_units", 0)), 0, 1)
		airbrake_button = clampi(int(file.get_value("ui", "airbrake_button", 4)), 0, 6)
		building_lights = bool(file.get_value("ui", "building_lights", true))
	InputActions.set_airbrake_button(airbrake_button)


func set_game_mode(value: int) -> void:
	game_mode = clampi(value, 0, GameMode.size() - 1) as GameMode
	changed.emit()


func set_building_lights(value: bool) -> void:
	building_lights = value
	_save()
	changed.emit()


func set_hud_color_preset(value: int) -> void:
	hud_color_preset = clampi(value, 0, 2)
	_save()
	changed.emit()


func set_hud_units(value: int) -> void:
	hud_units = clampi(value, 0, 1)
	_save()
	changed.emit()


func set_airbrake_button(value: int) -> void:
	airbrake_button = clampi(value, 0, 6)
	InputActions.set_airbrake_button(airbrake_button)
	_save()
	changed.emit()


## 保存する値は全部メモリにあるので、読み直さず全項目を書く(壊れたファイルでも、もう片方の項目が消えない)。
func _save() -> void:
	var file := ConfigFile.new()
	file.set_value("ui", "hud_color_preset", hud_color_preset)
	file.set_value("ui", "hud_units", hud_units)
	file.set_value("ui", "airbrake_button", airbrake_button)
	file.set_value("ui", "building_lights", building_lights)
	var err := file.save(cfg_path)
	if err != OK:
		push_warning("UI 設定を保存できない: %s (%d)" % [cfg_path, err])


func set_menu_open(value: bool) -> void:
	menu_open = value


## 操作入力を受け付けてよいか。メニューを開いている間は false。
func accepts_input() -> bool:
	return not menu_open
