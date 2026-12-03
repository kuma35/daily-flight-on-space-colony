extends Control
## Touch overlay for the F-16 scene and for the robot / vehicle: virtual stick, rudder, throttle slider and buttons.
##
## JP: F-16 の飛行の場面と、ロボット・ビークル(屋外・部屋)のタッチ操作(仮想スティック・ラダー・スロットル・ボタン)。
## 配置は、操縦の対象で切り替える(`_layout`。user 指示 2026-12-03):
## - F-16: スティック = 操縦桿、ラダー、スロットル、ボタン(ゲームの GUN・ゲームの MSL・A-BRK・GEAR・VIEW・CENTER・ILS-AUTO)。
## - ロボット・ビークル: スティック = 前後(上下)と向きを変える(左右)、スロットル = ブースト(つまみが 55% を超えると。
##   `InputActions.boost_pressed`)、ラダーなし、ボタンは UP(上昇)・DOWN(下降)・CENTER(見回しを正面へ。PC の C)と、
##   VIEW(一人称 ⇔ 三人称。PC の V)と、ビークルだけ GEAR(走行 ⇔ 飛行。PC の G。表記は F-16 に合わせて GEAR。user 指示 2026-12-03)。
##   ビークルの走行のときは、UP・DOWN が効かないので暗く描く(押しても送らない)。
## 入力は、既存のジョイスティックのアクション(joy_push など)の強さと、キーと同じアクション名に、
## `Input.parse_input_event()` で流し込む(`input_actions.gd` の冒頭の方針)。飛行側のコードは変えない。
## 画面を持つ端末の物理サイズは約 15×7cm(1080px で約 7cm)。部品は指で押せる大きさにしてある。
## 表示するだけの Control なので、場面をまたいで残るよう、`root` の子にする(`tools/android/flight_main.gd`)。

const HudF16 = preload("res://scripts/hud_f16.gd")

## スティックの半径(px)
const STICK_R := 220.0
## ラダーの横幅の半分(px)
const PEDAL_HALF := 230.0
## スロットルのつまみの移動範囲(px。上が全開)
const THROTTLE_LEN := 460.0     # 520 から縮めた(上端を下げ、左上のゲームの武装のボタンとの間を空ける。user 指示 2026-12-03)
## 左端の余白(カットアウト・角丸を避ける)
const MARGIN_X := 110.0
const BTN_SIZE := Vector2(150.0, 100.0)

## ボタン: [表示, アクション, 種類]。種類: "hold" = 押している間だけ、"tap" = 1 回押すだけ、
## "toggle" = 押すたびに ON / OFF(ON の間、アクションを押し続ける。A-BRK。user 指示 2026-12-03)
## JP: 画面が小さいので、自動にできる操作のボタンは置かない(user 指示 2026-12-03):
## ホイールブレーキ = 接地中に THR 0% で自動(`f16_scene.gd` の AUTO_WHEEL_BRAKE)、
## フラップ = 脚を出すと自動(`F16Flight.flap_deflection`)、標的 = 自動の捕捉だけ(`F16Missile.update_seeker`)、
## HUD = 常に表示。
## 先頭の WEAPON_COUNT 個(ゲームの MSL・ゲームの GUN)は、左上(☰ とスロットルの間)に横並びで置く(`_button_rect`。user 指示 2026-12-03)。
## JP: 初めの指示は「スロットルの左に、上 = GUN・下 = MSL」。スロットルの左は幅が約 130px しかなく、画面の端の
## 「戻る」ジェスチャーと、スロットルのタッチの範囲に挟まれるので、指示の代わりの案(☰ とスロットルの間に横並び。
## 左 = MSL、右 = GUN)にした。
const BUTTONS_FLIGHT := [
	["MSL", &"fire_missile", "hold"], ["GUN", &"fire_gun", "hold"],
	["GEAR", &"gear_toggle", "tap"], ["VIEW", &"toggle_view", "tap"],
	["CENTER", &"center_view", "tap"],
	["ILS-AUTO", &"autoland", "tap"],     # 自動着陸(PC の U)。押すたびに入 / 切(場面の側がトグルする)。入の間は色を変える(`_button_lit`)。
	                                      # 36 / 18 の最終進入だけ。条件に合わなければ HUD に断りが出る(f16_scene.gd の _toggle_autoland)
	["A-BRK", &"airbrake", "toggle"],     # 右上の枠の、一番右の 3 段目(AIRBRAKE_SLOT)。右の親指で押しやすく(user 指示 2026-12-03)
]
## F-16 の A-BRK を置く、右上の枠の位置(3 列 × 3 行の 8 番 = 一番右の 3 段目)。ほかは 0 番から順に詰める
const AIRBRAKE_SLOT := 8

## F-16 の配置で、左上に置くボタンの数(BUTTONS_FLIGHT の先頭。ゲームの武装)
const WEAPON_COUNT := 2
## 左上のボタンの上端(px)・高さ・2 つの間(px)。左の親指(太い)で押すので、まわりを広めに空ける(user 指示 2026-12-03):
## 間はボタン 1 つ分、上端はボタンの高さの半分だけ下げて ☰ ✈ から離す。下は、スロットルのタッチの範囲(上端の 80px 上から)まで約 55px 空く
const WEAPON_TOP := 195.0
const WEAPON_H := 90.0
const WEAPON_GAP := 150.0

## 「入」のボタン(ILS-AUTO の自動着陸中)の塗り。HUD の色(赤・緑・琥珀)のどれとも区別できる水色
const LIT_COLOR := Color(0.25, 0.75, 1.0, 0.55)

## ロボット・ビークル用のボタン(GEAR = 走行 ⇔ 飛行は、ビークルだけ。`_buttons`)。CENTER = 見回しを正面へ戻す(PC の C)。
## VIEW = 一人称 ⇔ 三人称(PC の V。user 指示 2026-12-03)
const BUTTONS_GROUND := [
	["UP", &"ascend", "hold"], ["DOWN", &"descend", "hold"], ["CENTER", &"center_view", "tap"],
	["VIEW", &"toggle_view", "tap"],
	["GEAR", &"toggle_flight_mode", "tap"],
]
## ロボット・ビークルのグループ(player_controller.gd・vehicle_controller.gd が入る。apply_touch_look を持つ)
const LOOK_GROUP := &"touch_look"

## 指の番号 -> 何を触っているか("stick" / "pedal" / "throttle" / "look" / ボタンの添字)
var _touches := {}
var _stick := Vector2.ZERO          # -1〜1(右・下が +)
var _pedal := 0.0                   # -1〜1(右が +)
var _throttle := 0.0                # 0〜1(1 = 全開)。つまみの位置。最初は下端(user 指示 2026-12-03)
var _sent := {}                     # アクション名 -> 最後に送った強さ
var _down := {}                     # ボタンの添字 -> 押している(toggle は ON)
var _look_pos := {}                 # 見回しの指の番号 -> 今の位置(2 本ならピンチでズーム)
var _layout := "flight"             # "flight"(F-16)/ "robot" / "vehicle"
var _vs := Vector2(2432.0, 1080.0)   # 画面(ビューポート)の大きさ。CanvasLayer の下の Control は size が 0 になるので、ビューポートから取る


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	UiState.changed.connect(queue_redraw)     # HUD の色を変えたら、描き直す
	add_to_group(&"touch_controls")         # 場面の再スタートで、トグルを OFF に戻す(f16_scene.gd の reset_to_start)
	# JP: レバーは、つまみに触れるまで送らない(軸は 0 のまま)。場面は、入ったときのレバーの位置を基準にし、
	# そこから動くまで飛行側の値(空中スタートの推力など)を使う。最初に下端を送ると、送った時刻によっては
	# 空中スタートでいきなり推力 0 になる。触れた瞬間に、つまみの位置へ合う。


func _process(_delta: float) -> void:
	var v := get_viewport().get_visible_rect().size
	if v != _vs:
		_vs = v
		queue_redraw()
	var layout := _current_layout()
	if layout != _layout:
		_switch_layout(layout)
	else:
		queue_redraw()                       # 走行 ⇔ 飛行・重力の有無で、UP・DOWN・BOOST の明るさが変わる。F-16 は、自動着陸の入 / 切で ILS-AUTO の色が変わる


## 操縦の対象(操作しているロボット・ビークル。無ければ F-16 の場面)。
func _active_body() -> Node:
	for node in get_tree().get_nodes_in_group(LOOK_GROUP):
		if node.get(&"active"):
			return node
	return null


func _current_layout() -> String:
	var body := _active_body()
	if body == null:
		return "flight"
	return "vehicle" if body.has_method(&"toggle_mode") else "robot"


## 配置を替える: 持っている指・ボタンを、すべて離す。ロボット・ビークルへ移ったら、スロットル(ブースト)を下端へ。
func _switch_layout(layout: String) -> void:
	for index in _touches.keys():
		_touch_up(index)
	release_toggles()
	_down.clear()                          # ボタンの添字は配置ごとに違う
	_layout = layout
	if layout != "flight":
		_throttle = 0.0
		_send_lever()
	queue_redraw()


func _buttons() -> Array:
	if _layout == "flight":
		return BUTTONS_FLIGHT
	if _layout == "vehicle":
		return BUTTONS_GROUND
	return BUTTONS_GROUND.slice(0, 4)       # ロボットは、走行 ⇔ 飛行(GEAR)が無い


## ボタンが効かない(暗く描き、押しても送らない)か。
## ビークルが走行のときの UP・DOWN。ロボットが重力下のときの DOWN(下降は無重力のときだけ。player_controller.gd)。
func _button_disabled(i: int) -> bool:
	if _layout == "flight":
		return false
	var action: StringName = _buttons()[i][1]
	if action != &"ascend" and action != &"descend":
		return false
	var body := _active_body()
	if body == null:
		return false
	if body.has_method(&"toggle_mode"):                            # ビークル(配置の切り替えの前のフレームでも、型で見分ける)
		return body.get(&"mode") == 0                              # vehicle_controller.gd の Mode.GROUND
	return action == &"descend" and not GravityState.is_weightless_at(body.global_position)


## ボタンを「入」の色で描くか(場面の側の状態。いまは ILS-AUTO = 自動着陸の最中だけ。f16_scene.gd の autoland_active)。
func _button_lit(i: int) -> bool:
	if _layout != "flight" or _buttons()[i][1] != &"autoland":
		return false
	var scene := get_tree().current_scene
	return scene != null and scene.has_method(&"autoland_active") and scene.autoland_active()


## ブースト(スロットル)が効かないか(暗く描くだけ。送るのは止めない)。ブーストは、ビークルの飛行のときだけ効く。
func _boost_disabled() -> bool:
	var body := _active_body()
	return body == null or not body.has_method(&"toggle_mode") or body.get(&"mode") == 0


## 画面の下の、スロットル(左)とスティック(右)にかからない範囲の、左端からと右端からの余白(px)。
## JP: ロボット・ビークルの状態表示(`colony_hud.gd`)の置き場所に使う(Android ではメッセージの帯を出さない)。
## 左 = スロットルのつまみの右端 + 余白、右 = スティックの円の左端 + 余白。画面の大きさに依らない。
static func free_bottom_margins() -> Vector2:
	return Vector2(MARGIN_X + 130.0 + 64.0 + 50.0, 170.0 + STICK_R * 2.0 + 50.0)


func _stick_center() -> Vector2:
	return Vector2(_vs.x - STICK_R - 170.0, _vs.y - STICK_R - 70.0)      # 画面の端のジェスチャー(戻る)に掛からないよう、右端から 170px 離す


func _pedal_center() -> Vector2:
	return Vector2(MARGIN_X + 140.0 + PEDAL_HALF, _vs.y - 90.0)


func _throttle_x() -> float:
	return MARGIN_X + 130.0


func _throttle_top() -> float:
	return _vs.y - 200.0 - THROTTLE_LEN


func _button_rect(i: int) -> Rect2:
	if _layout == "flight":
		if i < WEAPON_COUNT:                 # ゲームの武装: 左上に横並び(左 = MSL、右 = GUN)
			return Rect2(Vector2(MARGIN_X + i * (BTN_SIZE.x + WEAPON_GAP), WEAPON_TOP), Vector2(BTN_SIZE.x, WEAPON_H))
		if _buttons()[i][1] == &"airbrake":
			return _grid_rect(AIRBRAKE_SLOT)
		return _grid_rect(i - WEAPON_COUNT)
	return _grid_rect(i)


## F-16 のレーダーの中心(px)。右上の枠の 3 段目の、左の 2 つ(空き)の中央(`f16_scene.gd` の _android_view_setup。user 指示 2026-12-03)。
## JP: レーダーの円(半径は画面の高さの 0.11)は、空きより大きいので、上の段のボタンに少し重なる。レーダーは表示だけで、タッチは受けない。
static func radar_center(vs: Vector2) -> Vector2:
	var x0 := _grid_x0(vs)
	return Vector2(x0 + BTN_SIZE.x + 7.0, 128.0 + 2.0 * (BTN_SIZE.y + 12.0) + BTN_SIZE.y * 0.5)


## 右上のボタンの枠の左端(px)。
static func _grid_x0(vs: Vector2) -> float:
	return vs.x - 140.0 - 3.0 * (BTN_SIZE.x + 14.0)


## 右上のボタンの枠(j 番目)。
func _grid_rect(j: int) -> Rect2:
	var i := j
	# 3 列 × 3 行。HUD(画面中央)と重ならないよう、右上(スティックの上、時計の下)に置く。
	# 時計を最上部へ寄せ(`clock_ui.gd`)、1 段上げて、ボタンをスティックから離した(user 指示 2026-12-03)。
	# 3 段目は、左 2 つがレーダー(`radar_center`)、右端が A-BRK(`AIRBRAKE_SLOT`)
	var col := i % 3
	var row := i / 3
	var x0 := _grid_x0(_vs)
	return Rect2(Vector2(x0 + col * (BTN_SIZE.x + 14.0), 128.0 + row * (BTN_SIZE.y + 12.0)), BTN_SIZE)


## 見回し(追尾視点)を受け付ける範囲。画面の中央の HUD のあたりだけ(user 指示 2026-12-03)。
## JP: スロットル・ラダー(左)とスティック・ボタン(右)のまわりは、余白を取って外す(操作と見回しが同時に効かないように)。
## 上端のメニュー(☰ ✈ ✎)の帯も外す。
func _look_rect() -> Rect2:
	var left := _pedal_center().x + PEDAL_HALF + 120.0
	var right := minf(_stick_center().x - STICK_R * 1.5 - 120.0, _grid_rect(0).position.x - 120.0)
	return Rect2(Vector2(left, 200.0), Vector2(maxf(right - left, 0.0), _vs.y - 200.0))


func _input(event: InputEvent) -> void:
	# メニューが開いているときは、メニューのタッチ(マウスへの変換で届く)に任せる。持っていた操作は離す
	if not UiState.accepts_input():
		if not _touches.is_empty():
			for index in _touches.keys():
				_touch_up(index)
		return
	if event is InputEventScreenTouch:
		if event.pressed:
			_touch_down(event.index, event.position)
			if _touches.has(event.index):
				get_viewport().set_input_as_handled()
		elif _touches.has(event.index):
			_touch_up(event.index)
			get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag and _touches.has(event.index):
		if typeof(_touches[event.index]) == TYPE_STRING and _touches[event.index] == "look":     # ボタンの指は添字(int)。int と文字列の == はエラーになる
			_drag_look(event.index, event.position, event.relative)
		else:
			_touch_move(event.index, event.position)
		get_viewport().set_input_as_handled()


func _touch_down(index: int, p: Vector2) -> void:
	var c := _stick_center()
	if p.distance_to(c) < STICK_R * 1.5 and p.x > _vs.x * 0.55:
		_touches[index] = "stick"
	elif absf(p.x - _throttle_x()) < 110.0 and p.y > _throttle_top() - 80.0 and p.y < _throttle_top() + THROTTLE_LEN + 80.0:
		_touches[index] = "throttle"
	elif _layout == "flight" and absf(p.x - _pedal_center().x) < PEDAL_HALF + 80.0 and absf(p.y - _pedal_center().y) < 110.0:
		_touches[index] = "pedal"
	else:
		for i in _buttons().size():
			if _button_rect(i).grow(10.0).has_point(p):
				_touches[index] = i
				_press_button(i, true)
				break
		if not _touches.has(index) and _look_rect().has_point(p) and _look_pos.size() < 2:     # 3 本目以降の指は使わない(ピンチは 2 本)
			_touches[index] = "look"
			_look_pos[index] = p
			return
	if _touches.has(index):
		_touch_move(index, p)


## 見回しの指の動き。1 本なら見回し(f16_scene.gd・player_controller.gd・vehicle_controller.gd の apply_touch_look)。
## 2 本ならピンチ: 指の間が広がる(ピンチアウト)= 機体に寄る、狭まる(ピンチイン)= 引く(apply_touch_zoom。user 指示 2026-12-03)。
## F-16 では、どちらも追尾視点のときだけ効く。ロボット・ビークルは、見回しだけ(ピンチは無し)。
func _drag_look(index: int, p: Vector2, relative: Vector2) -> void:
	var body := _active_body()
	var scene: Node = body if body != null else get_tree().current_scene
	if _look_pos.size() >= 2:
		var keys := _look_pos.keys()
		var other: int = keys[0] if keys[0] != index else keys[1]
		var before: float = (_look_pos[index] as Vector2).distance_to(_look_pos[other])
		_look_pos[index] = p
		var after: float = p.distance_to(_look_pos[other])
		if before > 1.0 and after > 1.0 and scene != null and scene.has_method(&"apply_touch_zoom"):
			scene.apply_touch_zoom(after / before)
		return
	_look_pos[index] = p
	if scene != null and scene.has_method(&"apply_touch_look"):
		scene.apply_touch_look(relative)


func _touch_move(index: int, p: Vector2) -> void:
	if not _touches.has(index):
		return
	match _touches[index]:
		"stick":
			_stick = ((p - _stick_center()) / STICK_R).limit_length(1.0)
			_send_stick()
		"pedal":
			_pedal = clampf((p.x - _pedal_center().x) / PEDAL_HALF, -1.0, 1.0)
			_send_pedal()
		"throttle":
			_throttle = clampf(1.0 - (p.y - _throttle_top()) / THROTTLE_LEN, 0.0, 1.0)
			_send_lever()


func _touch_up(index: int) -> void:
	if not _touches.has(index):
		return
	var what = _touches[index]
	_touches.erase(index)
	_look_pos.erase(index)
	if what is String:
		if what == "stick":
			_stick = Vector2.ZERO
			_send_stick()
		elif what == "pedal":
			_pedal = 0.0
			_send_pedal()
	else:
		_press_button(what, false)


func _send_stick() -> void:
	# 操縦桿を手前に引く(画面の下へ)= joy_pull。右へ倒す = joy_right
	_set_strength(&"joy_pull", maxf(_stick.y, 0.0))
	_set_strength(&"joy_push", maxf(-_stick.y, 0.0))
	_set_strength(&"joy_right", maxf(_stick.x, 0.0))
	_set_strength(&"joy_left", maxf(-_stick.x, 0.0))


func _send_pedal() -> void:
	_set_strength(&"joy_yaw_right", maxf(_pedal, 0.0))
	_set_strength(&"joy_yaw_left", maxf(-_pedal, 0.0))


## スロットルのレバーは絶対位置の軸(押し込む = −)。つまみを上げる(全開)= joy_slider_up。
## 触れるまでは送らない(軸は 0 = 中央のまま)。触れると、つまみの位置の値になり、飛行側がそれを使い始める。
func _send_lever() -> void:
	var lever := 1.0 - 2.0 * _throttle
	_set_strength(&"joy_slider_down", maxf(lever, 0.0))
	_set_strength(&"joy_slider_up", maxf(-lever, 0.0))


func _press_button(i: int, down: bool) -> void:
	var action: StringName = _buttons()[i][1]
	var kind: String = _buttons()[i][2]
	if down and _button_disabled(i):
		return
	if kind == "toggle":
		# 押したときだけ切り替える。離しても変えない
		if down:
			var on: bool = not _down.get(i, false)
			_set_strength(action, 1.0 if on else 0.0)
			_down[i] = on
			queue_redraw()
		return
	if kind == "hold":
		_set_strength(action, 1.0 if down else 0.0)
	elif down:
		# 1 回押すアクション: 押して、すぐ離す
		_send_action(action, true, 1.0)
		_send_action(action, false, 0.0)
	_down[i] = down
	queue_redraw()


## トグルのボタン(A-BRK)を、すべて OFF に戻す。場面の再スタート(場面に入った時・墜落・出発の選択など)で呼ばれる。
func release_toggles() -> void:
	var buttons := _buttons()
	for i in buttons.size():
		if buttons[i][2] == "toggle" and _down.get(i, false):
			_down[i] = false
			_set_strength(buttons[i][1], 0.0)
	queue_redraw()


func _set_strength(action: StringName, strength: float) -> void:
	if absf(_sent.get(action, 0.0) - strength) < 0.005:
		return
	_sent[action] = strength
	_send_action(action, strength > 0.0, strength)
	queue_redraw()


func _send_action(action: StringName, pressed: bool, strength: float) -> void:
	var e := InputEventAction.new()
	e.action = action
	e.pressed = pressed
	e.strength = strength
	Input.parse_input_event(e)


func _draw() -> void:
	# JP: 色は HUD の色(メニューの HUD 色の選択)に合わせる。白は、明るい空・雲の上で見えない(user 指示 2026-12-03)
	var hud: Color = HudF16.PRESET_COLORS.get(UiState.hud_color_preset, HudF16.PRESET_COLORS[HudF16.ColorPreset.RED])
	var ink := Color(hud, 0.8)
	var fill := Color(hud, 0.12)
	var knob := Color(hud, 0.5)
	# スティック
	var c := _stick_center()
	draw_circle(c, STICK_R, fill)
	draw_arc(c, STICK_R, 0.0, TAU, 64, ink, 4.0)
	draw_circle(c + _stick * STICK_R, 70.0, knob)
	# ラダー(F-16 だけ)
	if _layout == "flight":
		var pc := _pedal_center()
		draw_rect(Rect2(pc.x - PEDAL_HALF, pc.y - 40.0, PEDAL_HALF * 2.0, 80.0), fill)
		draw_rect(Rect2(pc.x - PEDAL_HALF, pc.y - 40.0, PEDAL_HALF * 2.0, 80.0), ink, false, 4.0)
		draw_circle(Vector2(pc.x + _pedal * PEDAL_HALF, pc.y), 56.0, knob)
	# スロットル
	var tx := _throttle_x()
	var top := _throttle_top()
	var ta := 0.3 if _layout != "flight" and _boost_disabled() else 1.0       # ブーストが効かないとき(ロボット・ビークルの走行)は暗く
	draw_rect(Rect2(tx - 30.0, top, 60.0, THROTTLE_LEN), Color(hud, 0.12 * ta))
	draw_rect(Rect2(tx - 30.0, top, 60.0, THROTTLE_LEN), Color(hud, 0.8 * ta), false, 4.0)
	draw_circle(Vector2(tx, top + (1.0 - _throttle) * THROTTLE_LEN), 64.0, Color(hud, 0.65 * ta))
	var font := ThemeDB.fallback_font
	if _layout != "flight":
		draw_string(font, Vector2(tx - 80.0, top - 24.0), "BOOST", HORIZONTAL_ALIGNMENT_CENTER, 160.0, 32, Color(hud, 0.95 * ta))
	# ボタン
	var buttons := _buttons()
	for i in buttons.size():
		var r := _button_rect(i)
		var a := 0.3 if _button_disabled(i) else 1.0       # 効かないボタンは暗く
		if _button_lit(i):
			draw_rect(r, LIT_COLOR)                          # 入(自動着陸の最中)は、HUD の色と別の色で塗る
		else:
			draw_rect(r, Color(hud, 0.4 * a) if _down.get(i, false) else Color(hud, 0.12 * a))
		draw_rect(r, Color(hud, 0.8 * a), false, 4.0)
		var fs := 36
		while fs > 20 and font.get_string_size(buttons[i][0], HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > r.size.x - 12.0:
			fs -= 2                                         # 長い表記(ILS-AUTO)は、枠に収まるまで小さくする
		draw_string(font, r.position + Vector2(0.0, r.size.y * 0.62), buttons[i][0], HORIZONTAL_ALIGNMENT_CENTER, r.size.x, fs, Color(hud, 0.95 * a))
