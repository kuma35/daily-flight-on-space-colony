extends Node
## UI の表示設定を持つ Autoload シングルトン。
##
## JP: 操作説明とメッセージの表示ON/OFFは、シーンを行き来しても保たれてほしいので
## ここに置く。gravity_state.gd / time_state.gd と同じく状態管理だけを担当し、
## 見た目の処理(実際にノードを隠す)は menu_ui.gd が受け持つ。

const AircraftVisual = preload("res://scripts/aircraft_visual.gd")

signal changed

## 操作説明UI(画面上部)を表示するか。user://ui.cfg に保存する。
var help_visible := not OS.has_feature("android")
## 案内役のメッセージ(画面下部)を表示するか。user://ui.cfg に保存する。
var messages_visible := true

## 夜の建物の灯り(地形の建物の自己発光)をつけるか。OFF のときは灯りなし(昼と同じ見た目)。user://ui.cfg に保存する。
var building_lights := true

## 指定した建物を、詳細版(LOD2)で描くか。OFF のときは箱(重いときに戻す用)。user://ui.cfg に保存する。
var building_detail := true

## 端の山(南の富士山。`SPECS/end-mountain.md`)を表示するか。OFF のときは、山を描かず・衝突せず、陸の地形・山の範囲の建物は、山が無いときのまま。user://ui.cfg に保存する。
var end_mountain := true

## F-16 の HUD の色(HudF16.ColorPreset の値。0 緑 / 1 アンバー / 2 赤。既定は 2 = 赤)。user://ui.cfg に保存する。
var hud_color_preset := 2
## F-16 の HUD の速度・高度の単位(HudF16.Units の値。0 = ノット(kt)・フィート(ft)、1 = km/h・メートル(m))。
## 既定は実機と同じ 0。user://ui.cfg に保存する。
var hud_units := 0
## F-16 の操縦桿・ペダルの感度(STICK_FEEL の番号。0 標準 / 1 やや低 / 2 低 / 3 最低)。user://ui.cfg に保存する。
## 既定は 1(やや低)。ジョイスティックの中央付近が敏感すぎて操縦しにくい、というユーザーの指摘(2026-11-06)で、標準(0)から変えた。
const DEFAULT_STICK_FEEL := 1
var stick_feel := DEFAULT_STICK_FEEL
## 感度の種類ごとの [中央付近の緩さ(expo。0〜1)、最大の舵の大きさ(0〜1)]。
## 出力 = 最大 × ((1 − expo) × x + expo × x³)。expo が大きいほど、中央付近の動きが小さい(精密)。
## 最大は全部 1(全開の舵は変えない)。下げると全開でも G・ロールレートが足りず、旋回で輪を抜けられなくなる(critic の指摘 2026-11-06)。
const STICK_FEEL := [[0.0, 1.0], [0.5, 1.0], [0.7, 1.0], [0.85, 1.0]]
const STICK_FEEL_NAMES := ["標準", "やや低", "低", "最低"]
## エアブレーキのジョイスティックのボタン番号(0〜6)。user://ui.cfg に保存する。
var airbrake_button := 4
## 標的の選択(F-16。TD ボックスの対象を次へ送る)のジョイスティックのボタン番号(0〜6)。user://ui.cfg に保存する。
var target_button := 2
## 遊び方(ゲームモード。GameMode の値)。F-16 などの飛行機と、屋外のロボット・ビークルで共通(2026-12-03)。メニューで選ぶ。保存しない(起動のたびに通常飛行。ユーザー指示 2026-11-21。同日に一度保存にしたが、取りやめた)。
enum GameMode { NORMAL, AIR_RACE, GUNNERY, VERSUS }
var game_mode := GameMode.NORMAL
## F-16 の出発(空港 段階 3): 0 = 空中(今までどおり)、1 = 滑走路 36、2 = 18、3 = 27、4 = 09、5〜7 = 最終進入 36F / 18F / 27F(空港がある陸のとき)。メニューで選ぶ。user://ui.cfg に保存する。
## 5〜7 は「最終進入」(F): 36 / 18 / 27 の進入パス(3°)の上、接地点の手前から、脚・フラップを出し、進入速度で出る(手動の練習・36 / 18 は U の自動着陸)。
const START_NAMES := ["", "36", "18", "27", "09", "36F", "18F", "27F"]
var start_mode := 0
## 着陸の練習の補助(F-16。メニュー。user://ui.cfg に保存。既定は、進入パスのリングだけ on(2026-11-29)。ほかは off = 通常の条件)。
## approach_rings = 進入パスの連続リングを出す。relaxed_tail = 尻もちを緩める(約 14° → 約 18.7°)。relaxed_sink = 接地の沈下の上限を 4.5 → 6 m/s に。
var approach_rings := true
var relaxed_tail := false
var relaxed_sink := false
## ヘリ(UH-1J)の操縦補助(メニュー。user://ui.cfg に保存。既定 on)。on = スティックが姿勢の指令・ペダルが回頭レートの指令・反トルクは自動。off = 実機寄り(サイクリック・テールロータを直接)。
var heli_assist := true
## ロボット・ビークルで、ゲームの GUN・MSL を使う(メニュー。user://ui.cfg に保存。既定 off。user 指示 2026-12-03)。
var outdoor_weapons := false
## ビークルの種類(`vehicle_kinds.gd` の id)と、走りをその種類に合ったものにするか(false = 以前の謎ビークル並み。F2 のメニュー。2026-12-23 user 指示)。
var vehicle_kind := "mystery"
var vehicle_tuned := true
## リプレイの操作バーを、スクリーンショット・録画に写すか(既定は写さない。2026-12-06 user 指示)。Alt+F12 は、これに関わらず全部消す
var replay_bar_in_capture := false
## リプレイ機能を使う(飛行を自動で記録する)。既定は ON(PC。2026-12-06 user 指示)。OFF なら、記録もファイル書き込みもしない
const REPLAY_MIN_SECONDS_MAX := 3600
## 記録がこの秒数より短いとき、閉じるときにファイルを消す(F1 のメニュー。user 指示 2026-12-08。0 = 全部残す)。トラック・コメントのあるものは消さない。
var replay_min_seconds := 120
var replay_enabled := not OS.has_feature("android")      # Android は、F6・F7 の操作がまだ無いので、既定 OFF(記憶域を使わない)
## ゲームの MSL・GUN の満載の数(機体ごと。F2 で決める。user://ui.cfg の [weapons_load] に保存。user 指示 2026-12-04・12-05)。
## キー = 機体の id(f16・f4ej・a6m・spad13・uh1j・robot・vehicle)、値 = Vector3i(赤外線, レーダー, GUN の弾)。
## MSL は各 0〜MSL_LOAD_MAX、GUN は 0〜GUN_LOAD_MAX。
## 既定: MSL は F-16・F-4EJ が 赤外線 4・レーダー 2、ほかは 0(MSL 無し)。GUN は F-16 511・F-4EJ 640・零戦 700・SPAD XIII 400、
## ほか(UH-1J・ロボット・ビークル。user の指定なし)は F-16 と同じ 511。
const WEAPONS_LOAD_DEFAULT := {"f16": Vector3i(4, 2, 511), "f4ej": Vector3i(4, 2, 640), "a6m": Vector3i(0, 0, 700), "spad13": Vector3i(0, 0, 400)}
const WEAPONS_LOAD_OTHER := Vector3i(0, 0, 511)
const MSL_LOAD_MAX := 8
const GUN_LOAD_MAX := 2000
var weapons_load := {}
## ヘリの速度テープを、機首方向の符号つきの値(後進は負)+ 横方向 `LAT` で出す。切ると、全体の速さ(大きさ)
var heli_signed_speed := true
## 円周方向(27)の ILS の範囲(接地点の手前の距離 m)。メニュー。6 km(既定)か 9 km。9 km を超えると、コロニーの半周(約 9.4 km)を超える。軸方向(36 / 18)は 12 km のまま。
const ILS_RANGE_CIRC_OPTIONS := [6000.0, 9000.0]
var ils_range_circ := 0
## 自機の外観のフォルダ名(`user://models/<名前>/`。AircraftVisual.create_rigged)。空 = 自作のジェット機。user://ui.cfg に保存する。
## JP: 既定は `k_f16`(ユーザー指示 2026-11-20。ui.cfg にこの項目が無いときだけ。メニューで「自作」を選ぶと、空が保存されて空のまま)。
## モデルはリポジトリに入れない。**フォルダが無ければ(新しく clone した環境など)、名前が残っていても自作のジェット機に戻る**ので、既定を名前にしても安全。
const DEFAULT_AIRCRAFT_VISUAL := "k_f16"
var aircraft_visual := DEFAULT_AIRCRAFT_VISUAL
## 効果音(F4 のメニュー。user://ui.cfg の [sound] に保存。2026-12-05 user 指示)。sound_on = 全体、sound_kinds = 種類(`SoundManager.KINDS`)ごと。
## 種類の既定は ON(辞書に無い種類は ON)。全体を OFF にしても、種類ごとの値は保つ。
## 全体の既定は OFF(2026-12-05 user 指示。自作の音の多くが NG で、素材を別途検討中のため。ui.cfg に保存した値があれば、そちら)。
const SOUND_ON_DEFAULT := false
var sound_on := SOUND_ON_DEFAULT
var sound_kinds := {}
## 保存先。検査で差し替えられるよう変数にしてある。
var cfg_path := "user://ui.cfg"

## メニューを開いているか。
## JP: 開いている間はマウスカーソルを出すので、ゲーム側の操作を止める必要がある。
## 各コントローラはこれを見て入力を無視する。
var menu_open := false


## 小さい画面(UiScale.is_small)では、操作説明は初め出さない(2026-12-23)。そのときの ON は保存しない。
var help_visible_small := false


## いま操作説明を出すか。
func help_shown() -> bool:
	return help_visible_small if UiScale.is_small() else help_visible


## メニューのチェックから。小さい画面では、保存済みの help_visible を書き換えない。
func set_help_shown(value: bool) -> void:
	if UiScale.is_small():
		help_visible_small = value
		changed.emit()
	else:
		set_help_visible(value)


func set_help_visible(value: bool) -> void:
	help_visible = value
	_save()
	changed.emit()


func set_messages_visible(value: bool) -> void:
	messages_visible = value
	_save()
	changed.emit()


## 日本語の字形のフォント(既定のフォントに無い漢字・かなの代わり)。上から順に、その OS にあるものを使う。
## JP: 既定のフォント(英字)に無い字は、OS のフォントで補われるが、Linux では中国語の字形(「直」「骨」など)が選ばれた
## (2026-12-05 user 報告)。日本語のフォントを、名前で先に指定する。
const JP_FONT_NAMES := ["Noto Sans CJK JP", "Noto Sans JP", "Source Han Sans JP", "IPAexGothic", "IPAGothic",
	"Yu Gothic UI", "Yu Gothic", "Meiryo", "Hiragino Sans"]


func _apply_jp_font() -> void:
	var jp := SystemFont.new()
	jp.font_names = PackedStringArray(JP_FONT_NAMES)
	var base: Font = ThemeDB.fallback_font
	if base != null:
		base.fallbacks = [jp] + base.fallbacks


func _ready() -> void:
	_apply_jp_font()
	var file := ConfigFile.new()
	if file.load(cfg_path) == OK:
		help_visible = bool(file.get_value("ui", "help_visible", not OS.has_feature("android")))        # Android は、キー操作の説明が役に立たない(既定は非表示)
		messages_visible = bool(file.get_value("ui", "messages_visible", true))
		hud_color_preset = clampi(int(file.get_value("ui", "hud_color_preset", 2)), 0, 2)
		hud_units = clampi(int(file.get_value("ui", "hud_units", 0)), 0, 1)
		airbrake_button = clampi(int(file.get_value("ui", "airbrake_button", 4)), 0, 6)
		target_button = clampi(int(file.get_value("ui", "target_button", 2)), 0, 6)
		stick_feel = clampi(int(file.get_value("ui", "stick_feel", DEFAULT_STICK_FEEL)), 0, STICK_FEEL.size() - 1)
		building_lights = bool(file.get_value("ui", "building_lights", true))
		building_detail = bool(file.get_value("ui", "building_detail", true))
		end_mountain = bool(file.get_value("ui", "end_mountain", true))
		start_mode = clampi(int(file.get_value("ui", "start_mode", 0)), 0, START_NAMES.size() - 1)
		approach_rings = bool(file.get_value("ui", "approach_rings", true))
		relaxed_tail = bool(file.get_value("ui", "relaxed_tail", false))
		relaxed_sink = bool(file.get_value("ui", "relaxed_sink", false))
		heli_assist = bool(file.get_value("ui", "heli_assist", true))
		heli_signed_speed = bool(file.get_value("ui", "heli_signed_speed", true))
		outdoor_weapons = bool(file.get_value("ui", "outdoor_weapons", false))
		vehicle_kind = str(file.get_value("ui", "vehicle_kind", "mystery"))
		vehicle_tuned = bool(file.get_value("ui", "vehicle_tuned", true))
		replay_bar_in_capture = bool(file.get_value("ui", "replay_bar_in_capture", false))
		replay_enabled = bool(file.get_value("ui", "replay_enabled", not OS.has_feature("android")))
		replay_min_seconds = clampi(int(file.get_value("ui", "replay_min_seconds", 120)), 0, REPLAY_MIN_SECONDS_MAX)
		ils_range_circ = clampi(int(file.get_value("ui", "ils_range_circ", 0)), 0, ILS_RANGE_CIRC_OPTIONS.size() - 1)
		weapons_load.clear()
		if file.has_section("msl_load"):              # 2026-12-04 の版(MSL だけ。Vector2i)。GUN は既定で補う
			for id in file.get_section_keys("msl_load"):
				var v: Variant = file.get_value("msl_load", id)
				if typeof(v) == TYPE_VECTOR2I:
					weapons_load[id] = _clamp_load(Vector3i(v.x, v.y, _default_load(id).z))
		if file.has_section("weapons_load"):
			for id in file.get_section_keys("weapons_load"):
				var v: Variant = file.get_value("weapons_load", id)
				if typeof(v) == TYPE_VECTOR3I:
					weapons_load[id] = _clamp_load(v)
		sound_on = bool(file.get_value("sound", "on", SOUND_ON_DEFAULT))
		sound_kinds.clear()
		if file.has_section("sound_kinds"):
			for kind in file.get_section_keys("sound_kinds"):
				sound_kinds[kind] = bool(file.get_value("sound_kinds", kind, true))
		var av := str(file.get_value("ui", "aircraft_visual", DEFAULT_AIRCRAFT_VISUAL))
		aircraft_visual = av if AircraftVisual.is_valid_name(av) else ""
	InputActions.set_airbrake_button(airbrake_button)
	InputActions.set_target_button(target_button)


func set_sound_on(value: bool) -> void:
	sound_on = value
	_save()
	changed.emit()


## 種類 kind の効果音が ON か(全体の ON/OFF は見ない)。
func sound_kind_on(kind: String) -> bool:
	return bool(sound_kinds.get(kind, true))


func set_sound_kind(kind: String, value: bool) -> void:
	sound_kinds[kind] = value
	_save()
	changed.emit()


func set_start_mode(value: int) -> void:
	start_mode = clampi(value, 0, START_NAMES.size() - 1)
	_save()
	changed.emit()


func set_approach_rings(value: bool) -> void:
	approach_rings = value
	_save()
	changed.emit()


func set_relaxed_tail(value: bool) -> void:
	relaxed_tail = value
	_save()
	changed.emit()


func set_ils_range_circ(value: int) -> void:
	ils_range_circ = clampi(value, 0, ILS_RANGE_CIRC_OPTIONS.size() - 1)
	_save()
	changed.emit()


func ils_range_circ_m() -> float:
	return ILS_RANGE_CIRC_OPTIONS[ils_range_circ]


func set_heli_assist(value: bool) -> void:
	heli_assist = value
	_save()
	changed.emit()


func set_replay_enabled(value: bool) -> void:
	replay_enabled = value
	_save()
	changed.emit()


func set_replay_min_seconds(value: float) -> void:
	replay_min_seconds = clampi(int(value), 0, REPLAY_MIN_SECONDS_MAX)
	_save()
	changed.emit()


func set_replay_bar_in_capture(value: bool) -> void:
	replay_bar_in_capture = value
	_save()
	changed.emit()


func set_vehicle_kind(value: String) -> void:
	vehicle_kind = value
	_save()
	changed.emit()


func set_vehicle_tuned(value: bool) -> void:
	vehicle_tuned = value
	_save()
	changed.emit()


func set_outdoor_weapons(value: bool) -> void:
	outdoor_weapons = value
	_save()
	changed.emit()


## 機体 id のゲームの MSL・GUN の満載の数(赤外線, レーダー, GUN の弾)。
func weapons_load_of(id: String) -> Vector3i:
	return weapons_load.get(id, _default_load(id))


func _default_load(id: String) -> Vector3i:
	return WEAPONS_LOAD_DEFAULT.get(id, WEAPONS_LOAD_OTHER)


func set_weapons_load(id: String, value: Vector3i) -> void:
	weapons_load[id] = _clamp_load(value)
	_save()
	changed.emit()


func _clamp_load(v: Vector3i) -> Vector3i:
	return Vector3i(clampi(v.x, 0, MSL_LOAD_MAX), clampi(v.y, 0, MSL_LOAD_MAX), clampi(v.z, 0, GUN_LOAD_MAX))


func set_heli_signed_speed(value: bool) -> void:
	heli_signed_speed = value
	_save()
	changed.emit()


func set_relaxed_sink(value: bool) -> void:
	relaxed_sink = value
	_save()
	changed.emit()


func set_game_mode(value: int) -> void:
	game_mode = clampi(value, 0, GameMode.size() - 1) as GameMode
	changed.emit()


func set_building_lights(value: bool) -> void:
	building_lights = value
	_save()
	changed.emit()


func set_building_detail(value: bool) -> void:
	building_detail = value
	_save()
	changed.emit()


func set_end_mountain(value: bool) -> void:
	end_mountain = value
	_save()
	changed.emit()


func set_aircraft_visual(value: String) -> void:
	aircraft_visual = value if AircraftVisual.is_valid_name(value) else ""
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


func set_stick_feel(value: int) -> void:
	stick_feel = clampi(value, 0, STICK_FEEL.size() - 1)
	_save()
	changed.emit()


## ジョイスティックの軸の入力(−1〜+1)に、今の感度を掛ける。中央付近を緩くする(expo)。符号は保つ。キーのランプには掛けない。
func shape_stick(x: float) -> float:
	var feel: Array = STICK_FEEL[stick_feel]
	var e: float = feel[0]
	var v := clampf(x, -1.0, 1.0)
	return float(feel[1]) * ((1.0 - e) * v + e * v * v * v)


func set_airbrake_button(value: int) -> void:
	airbrake_button = clampi(value, 0, 6)
	InputActions.set_airbrake_button(airbrake_button)
	_save()
	changed.emit()


func set_target_button(value: int) -> void:
	target_button = clampi(value, 0, 6)
	InputActions.set_target_button(target_button)
	_save()
	changed.emit()


## 保存する値は全部メモリにあるので、読み直さず全項目を書く(壊れたファイルでも、もう片方の項目が消えない)。
func _save() -> void:
	var file := ConfigFile.new()
	file.set_value("ui", "help_visible", help_visible)
	file.set_value("ui", "messages_visible", messages_visible)
	file.set_value("ui", "hud_color_preset", hud_color_preset)
	file.set_value("ui", "hud_units", hud_units)
	file.set_value("ui", "airbrake_button", airbrake_button)
	file.set_value("ui", "target_button", target_button)
	file.set_value("ui", "stick_feel", stick_feel)
	file.set_value("ui", "building_lights", building_lights)
	file.set_value("ui", "building_detail", building_detail)
	file.set_value("ui", "end_mountain", end_mountain)
	file.set_value("ui", "aircraft_visual", aircraft_visual)
	file.set_value("ui", "start_mode", start_mode)
	file.set_value("ui", "approach_rings", approach_rings)
	file.set_value("ui", "relaxed_tail", relaxed_tail)
	file.set_value("ui", "relaxed_sink", relaxed_sink)
	file.set_value("ui", "heli_assist", heli_assist)
	file.set_value("ui", "heli_signed_speed", heli_signed_speed)
	file.set_value("ui", "outdoor_weapons", outdoor_weapons)
	file.set_value("ui", "vehicle_kind", vehicle_kind)
	file.set_value("ui", "vehicle_tuned", vehicle_tuned)
	file.set_value("ui", "replay_bar_in_capture", replay_bar_in_capture)
	file.set_value("ui", "replay_enabled", replay_enabled)
	file.set_value("ui", "replay_min_seconds", replay_min_seconds)
	file.set_value("ui", "ils_range_circ", ils_range_circ)
	for id in weapons_load:
		file.set_value("weapons_load", id, weapons_load[id])
	file.set_value("sound", "on", sound_on)
	for kind in sound_kinds:
		file.set_value("sound_kinds", kind, sound_kinds[kind])
	var err := file.save(cfg_path)
	if err != OK:
		push_warning("UI 設定を保存できない: %s (%d)" % [cfg_path, err])


func set_menu_open(value: bool) -> void:
	menu_open = value


## 操作入力を受け付けてよいか。メニューを開いている間は false。
func accepts_input() -> bool:
	return not menu_open
