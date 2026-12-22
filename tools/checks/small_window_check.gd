extends SceneTree
## JP: 小さい窓で、UI・HUD がはみ出さないかを見る(SPECS/ui-scale.md)。F-16 の場面で、各画面を順に出して、PNG と報告を出す。
##
##   DISPLAY=:0 godot4 --path . --script res://tools/checks/small_window_check.gd -- 1024x768 [出力フォルダ] [colony]
## 3 番目に colony を付けると、屋外の場面(コース作成・ホーム選択の説明文)を見る。
##
## 出力フォルダ(省略は user://)に small_<大きさ>_<画面>.png。画面の外に出た部品・HUD の文字があれば NG で、終了コード 1。
## 描画するので headless では動かない。ユーザーの設定(ui.cfg)は書き換えない。

const STATES := ["flight", "f1", "f2", "f2_heli", "popup", "f3", "f4", "replay_bar", "browser", "hud_max"]
const STATES_COLONY := ["flight", "f1", "f3", "course", "picker"]
const SETTLE := 20

var _size := Vector2i(1024, 768)
var _out := "user://"
var _scene: Node
var _menu: Node
var _extra: Node
var _frames := 0
var _state := 0
var _bad := 0
var _states: Array = STATES
var _colony := false


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() >= 1:
		var p := args[0].split("x")
		_size = Vector2i(int(p[0]), int(p[1]))
	if args.size() >= 2:
		_out = args[1].rstrip("/") + "/"
		DirAccess.make_dir_recursive_absolute(_out)
	_colony = args.size() >= 3 and args[2] == "colony"
	if _colony:
		_states = STATES_COLONY
	var ui := root.get_node("UiState")
	ui.start_mode = 0
	ui.replay_enabled = false                  # この検査の飛行を、記録に残さない
	ui.help_visible = true
	ui.messages_visible = true
	_scene = load("res://scenes/colony.tscn" if _colony else "res://scenes/f16.tscn").instantiate()
	if not _colony:
		_scene.use_dev_cfg = false
		_scene.get_node("ColonyShell").terrain_dir = "user://terrain/__none__"
	root.add_child(_scene)


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames == 5:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		DisplayServer.window_set_size(_size)
	if _frames == SETTLE:
		root.get_node("UiState").replay_enabled = false
		current_scene = _scene                # F2 が、この場面の機体(F-16)のページを開くように
		_menu = _scene.find_children("*", "CanvasLayer", true, false).filter(func(n): return n.name == &"MenuUI")[0]
		_enter(_states[0])
	elif _frames > SETTLE and (_frames - SETTLE) % SETTLE == 0:
		_grab(_states[_state])
		_leave(_states[_state])
		_state += 1
		if _state >= _states.size():
			print("結果: ", "OK" if _bad == 0 else "NG %d" % _bad)
			quit(0 if _bad == 0 else 1)
			return true
		_enter(_states[_state])
	return false


func _enter(state: String) -> void:
	match state:
		"f1": _menu._show_panel(0)
		"f2": _menu._show_panel(1)
		"f2_heli":
			_menu._show_panel(1)
			_menu.heli_check.visible = true
			_menu.heli_speed_check.visible = true
		"popup":                                  # 選択肢のポップアップは、PNG を目で見る(文字の大きさ・位置)
			_menu._show_panel(1)
			_menu.start_option.show_popup()
		"f3": _menu._show_panel(2)
		"course":
			_scene.toggle_course_make(true)
			_scene.course_maker.set_process(false)
			_scene.course_maker._label.text = "エアレースコース作成(リング 12 個)\n高さ 120 m・向き 270°\n右クリック(か Enter)で置く / M・N = 高さ 1 m / K = 直前に戻す / Tab = 選択・編集\n【W = 保存して終了 / Q = 取りやめ(このモードで変えた分を戻して終了)】"
		"picker":
			_scene.toggle_home_select()
			_scene.home_picker.set_process(false)
			_scene.home_picker._label.text = "kurashiki2 の 12345 番  [衝突判定: 段で分割した箱 12 個(細かさ 3、外周の寄せ 1.5 m)]\n右クリック(か Enter)で元の 1 つの箱へ  U・I = 方式(段で分割 → 内接長方形)  (分割した建物 12 棟)"
		"f4": _menu._show_panel(3)
		"replay_bar":
			_scene._ensure_replay_ui()
			_scene._replay_label.text = "REPLAY 2026-12-23_120000  PAUSE  01:23 / 04:56"
			_scene._replay_cam_label.text = "CAM Chase  zoom 1  TRACK 3  区間 00:10-01:00"
			_scene._rec_badge.text = "■ 編集停止中  F11 で解除"
			_scene._rec_badge.visible = true
			_extra = _scene._replay_ui
		"browser":
			_extra = load("res://scripts/replay_browser.gd").new()
			_scene.add_child(_extra)
		"hud_max":
			_scene.set_process(false)
			_scene.set_physics_process(false)
			var hud: Node = _scene.hud
			hud.record_text_rects = true
			hud.mode_text = "ILS RWY36 A/L FLARE"
			hud.gear_down = true
			hud.flap_deg = 20.0
			hud.wheel_brake = true
			hud.airbrake = true
			hud.stall_speed = 70.0
			hud.ils_on = true
			hud.aoa_on = true
			hud.radar_on = true
			hud.race_text = "RING 12/20"
			hud.extra_lines = PackedStringArray(["GUN 511 [IR 4] RDR 2 DMG 100%", "BALLOON 12/12", "MSL LOST 2", "HARD LANDING 6.2 m/s", "AUTOLAND 解除(操縦入力)"])


func _leave(state: String) -> void:
	match state:
		"f1", "f2", "f2_heli", "f3", "f4": _menu._show_panel(-1)
		"popup":
			_menu.start_option.get_popup().hide()
			_menu._show_panel(-1)
		"course": _scene.toggle_course_make(true)
		"replay_bar": _extra.visible = false
		"browser": _extra.queue_free()


func _grab(state: String) -> void:
	var view := Rect2(Vector2.ZERO, root.get_visible_rect().size)
	root.get_texture().get_image().save_png(_out + "small_%dx%d_%s.png" % [_size.x, _size.y, state])
	var out: PackedStringArray = []
	_walk(root, view.grow(1.0), out)
	if state == "hud_max":
		var below: PackedStringArray = []
		for r: Rect2 in _scene.hud.text_rects:
			if not view.grow(1.0).encloses(r):
				below.append("HUD の文字 %s" % r)
		if _scene.hud.small_layout():
			out.append_array(below)
		elif not below.is_empty():               # 通常の配置は、行が多いと下へ出る(以前から)。数えずに知らせる
			print("    参考: 通常の配置で、画面の外の HUD の文字が %d" % below.size())
	print("%s: 窓=%s 論理=%s 拡大率=%.3f はみ出し=%d" % [state, root.size, view.size, root.get_final_transform().get_scale().x, out.size()])
	for line in out.slice(0, 12):
		print("    ", line)
	_bad += out.size()


## 見えている部品のうち、画面の外へ出たものを集める(スクロールの中身は、枠だけを見る)。
func _walk(n: Node, view: Rect2, out: PackedStringArray) -> void:
	if (n is CanvasLayer or n is CanvasItem) and not n.visible:
		return
	if n is Window and n != root:
		return
	if n is Control:
		var r: Rect2 = n.get_global_rect()
		if (n is BaseButton or n is Label or n is PanelContainer or n is ItemList or n is LineEdit or n is ScrollContainer) and r.has_area() and not view.encloses(r):
			out.append("%s %s" % [n.get_path(), r])
		if n is ScrollContainer or n is RichTextLabel:
			return
	for c in n.get_children():
		_walk(c, view, out)
