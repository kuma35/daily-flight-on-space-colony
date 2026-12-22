extends CanvasLayer
## Replay browser (F7): pick a replay and a camera track, read keys, edit one-line comments.
##
## JP: リプレイの選択画面(F7。SPECS/replay.md R7 の最小版。2026-12-07 user 指示)。
##   左: リプレイの一覧(新しい順)と、そのコメント(1 行)。
##   中: 選んだリプレイのカメラ・トラックの一覧(新しい順)と、そのコメント(1 行)。
##   下: 選んだトラックのキーの一覧(時刻・カメラ・距離・ブレンド)。
## 「再生」で、選んだ記録を、選んだトラックのコピーで始める(`play_requested`)。
## コメントは、Enter か、欄を離れたときに保存する(リプレイは `.dfrp.txt`、トラックは `.cam` の中)。
## 開いている間の時間の停止・マウスの表示は、呼び出し側(f16_scene.gd)が行う。

const ReplayFile = preload("res://scripts/replay_file.gd")
const ReplayCamera = preload("res://scripts/replay_camera.gd")
const ReplayCameraTrack = preload("res://scripts/replay_camera_track.gd")
const ReplayTimeline = preload("res://scripts/replay_timeline.gd")

signal play_requested(path: String, track_path: String)
signal track_deleted(path: String)
signal export_requested(path: String, track_path: String)
signal closed

## 一覧の最初に選ぶ記録(いま再生中のファイル。"" なら、いちばん新しい)
var current_path := ""
## 読むフォルダ(検査は、一時フォルダを指す)
var folder := ReplayFile.DIR
## 削除できないファイル(いま記録中・再生中・動画の書き出し中。呼び出し側が入れる)
var protected_paths: Array = []

var _files: Array = []
var _tracks: Array = []
var _file_list: ItemList
var _track_list: ItemList
var _key_list: ItemList
var _file_comment: LineEdit
var _track_comment: LineEdit
var _play_btn: Button
var _del_btn: Button
var _del_replay_btn: Button
var _key_bar: ReplayTimeline
var _chip_icons := {}                 # カメラの種類 → 色の四角のアイコン(キーの一覧の行頭)
var _confirm_kind := "track"          # 確認が、トラックの削除か、リプレイの削除か("track" / "replay")
var _export_btn: Button
var _status: Label
var _confirm: Control = null          # 削除の確認(はい Y / いいえ N)。出ている間は、Y・N・Esc だけ受ける
var _confirm_label: Label
var _confirm_path := ""
## コメント欄が、いま対象にしているファイルと、読み込んだときの文(選択が替わったあとでも、元の持ち主へ保存するため)
var _file_edit_path := ""
var _file_edit_orig := ""
var _track_edit_path := ""
var _track_edit_orig := ""
var _closing := false


func _ready() -> void:
	layer = 100
	var dim := ColorRect.new()
	dim.color = Color(0.0, 0.0, 0.0, 0.55)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)
	var panel := PanelContainer.new()
	panel.anchor_left = 0.5
	panel.anchor_right = 0.5
	panel.anchor_top = 0.5
	panel.anchor_bottom = 0.5
	panel.offset_left = -470.0
	panel.offset_right = 470.0
	panel.offset_top = -310.0
	panel.offset_bottom = 310.0
	add_child(panel)
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 6)
	panel.add_child(root)
	var title := Label.new()
	title.text = "リプレイ(F7)   Esc / F7 で閉じる   F6 / ダブルクリック = 再生"
	root.add_child(title)

	var cols := HBoxContainer.new()
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	cols.add_theme_constant_override("separation", 10)
	root.add_child(cols)

	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.add_child(left)
	left.add_child(_label("リプレイ(新しい順)"))
	_file_list = _make_list()
	left.add_child(_file_list)
	left.add_child(_label("リプレイのコメント(1 行)"))
	_file_comment = _make_edit("どういう飛行か")
	left.add_child(_file_comment)

	var mid := VBoxContainer.new()
	mid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.add_child(mid)
	mid.add_child(_label("カメラ・トラック(新しい順)"))
	_track_list = _make_list()
	mid.add_child(_track_list)
	mid.add_child(_label("トラックのコメント(1 行)"))
	_track_comment = _make_edit("どういう場面のカメラ割りか")
	mid.add_child(_track_comment)

	root.add_child(_label("キー(選んだトラックの中身。色は再生中の時間軸と同じ)"))
	_key_bar = ReplayTimeline.new()                          # 再生中と同じ色の帯(再生ヘッドは先頭。読むだけ)
	root.add_child(_key_bar)
	_key_list = ItemList.new()
	_key_list.custom_minimum_size = Vector2(0.0, 130.0)
	_key_list.select_mode = ItemList.SELECT_SINGLE
	root.add_child(_key_list)

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 8)
	root.add_child(buttons)
	_play_btn = Button.new()
	_play_btn.text = "再生(F6)"
	_play_btn.pressed.connect(_on_play)
	buttons.add_child(_play_btn)
	_del_btn = Button.new()
	_del_btn.text = "トラックを削除"
	_del_btn.pressed.connect(_on_delete)
	buttons.add_child(_del_btn)
	_del_replay_btn = Button.new()
	_del_replay_btn.text = "リプレイを削除"
	_del_replay_btn.pressed.connect(_on_delete_replay)
	buttons.add_child(_del_replay_btn)
	_export_btn = Button.new()
	_export_btn.text = "書き出し(動画)"
	_export_btn.tooltip_text = "選んだトラックの区間(I / O キーで指定。無ければ全体)を、別のゲームの窓で描いて、mp4 にする(ffmpeg が無ければ avi)"
	_export_btn.pressed.connect(_on_export)
	buttons.add_child(_export_btn)
	var close_btn := Button.new()
	close_btn.text = "閉じる"
	close_btn.pressed.connect(close)
	buttons.add_child(close_btn)
	_style_button(_play_btn, Color(0.16, 0.42, 0.24))              # 再生 = 緑
	_style_button(_del_btn, Color(0.5, 0.2, 0.2))                  # 削除 = 赤
	_style_button(_del_replay_btn, Color(0.5, 0.2, 0.2))
	_style_button(_export_btn, Color(0.2, 0.3, 0.5))               # 書き出し = 青
	_style_button(close_btn, Color(0.3, 0.3, 0.34))                # 閉じる = 灰
	_status = Label.new()
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART        # 長い文で、パネルが画面より広がらないように
	buttons.add_child(_status)

	_file_list.item_selected.connect(_on_file_selected)
	_file_list.item_activated.connect(func(_i): _on_play())
	_track_list.item_selected.connect(_on_track_selected)
	_track_list.item_activated.connect(func(_i): _on_play())
	_file_comment.text_submitted.connect(func(_t): _commit_file_comment())
	_file_comment.focus_exited.connect(_commit_file_comment)
	_track_comment.text_submitted.connect(func(_t): _commit_track_comment())
	_track_comment.focus_exited.connect(_commit_track_comment)
	_build_confirm()
	_reload()
	_file_list.grab_focus()


## ボタンを、はっきりボタンに見せる(背景色・明るい枠・押す / 触れる / 無効のときの色の違い・余白)。
func _style_button(b: Button, base: Color) -> void:
	b.custom_minimum_size = Vector2(120.0, 34.0)
	var states := {
		"normal": base,
		"hover": base.lightened(0.25),
		"pressed": base.darkened(0.25),
		"focus": base,
		"disabled": Color(0.18, 0.18, 0.2),
	}
	for st in states:
		var sb := StyleBoxFlat.new()
		sb.bg_color = states[st]
		sb.set_corner_radius_all(5)
		sb.set_border_width_all(2)
		sb.border_color = Color(0.32, 0.32, 0.34) if st == "disabled" else Color(0.85, 0.88, 0.95, 0.9)
		if st == "focus":
			sb.bg_color = Color(0, 0, 0, 0)
			sb.border_color = Color(1.0, 0.9, 0.4)
			sb.set_border_width_all(3)
		sb.content_margin_left = 14.0
		sb.content_margin_right = 14.0
		sb.content_margin_top = 6.0
		sb.content_margin_bottom = 6.0
		b.add_theme_stylebox_override(st, sb)
	b.add_theme_color_override("font_disabled_color", Color(0.5, 0.5, 0.52))
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND


func _label(text: String) -> Label:
	var l := Label.new()
	l.text = text
	return l


func _make_list() -> ItemList:
	var l := ItemList.new()
	l.size_flags_vertical = Control.SIZE_EXPAND_FILL
	l.custom_minimum_size = Vector2(0.0, 180.0)
	l.select_mode = ItemList.SELECT_SINGLE
	return l


func _make_edit(hint: String) -> LineEdit:
	var e := LineEdit.new()
	e.placeholder_text = hint
	e.max_length = 200
	e.editable = false
	return e


func _input(event: InputEvent) -> void:
	if _confirm != null and _confirm.visible:                # 確認が出ている間は、Y / N / Esc だけ(F7 は、閉じる)
		if event is InputEventKey and event.pressed and not event.echo:
			if event.keycode == KEY_Y:
				_confirm_yes()
				get_viewport().set_input_as_handled()
				return
			elif event.keycode == KEY_N or event.is_action_pressed(&"menu_escape"):
				_confirm_no()
				get_viewport().set_input_as_handled()
				return
	if event.is_action_pressed(&"menu_escape") or event.is_action_pressed(&"replay_load"):
		close()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed(&"replay_toggle"):          # F6 = 選んだリプレイを再生(F7 の「再生」と同じ。2026-12-11 user 指示)
		if _confirm == null or not _confirm.visible:
			_on_play()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed(&"menu_main") or event.is_action_pressed(&"menu_aircraft") or event.is_action_pressed(&"menu_edit") or event.is_action_pressed(&"menu_sound"):
		get_viewport().set_input_as_handled()                # 開いている間は、F1〜F4 のメニューを開かせない(開閉が menu_open を共有していて、食い違うため)


## 閉じる(書きかけのコメントは、先に保存する)。
func close() -> void:
	if _closing:
		return
	_closing = true
	_commit_file_comment()
	_commit_track_comment()
	closed.emit()
	queue_free()


## 一覧を読み直す。いま選んでいるもの(なければ current_path、それも無ければ先頭)を選び直す。
func _reload() -> void:
	var keep_file := _selected_file_path() if _file_list.get_selected_items().size() > 0 else current_path
	_files = ReplayFile.list_files(folder)
	_file_list.clear()
	var sel := 0
	for n in _files.size():
		var e: Dictionary = _files[n]
		_file_list.add_item(_file_text(e))
		if str(e["path"]) == keep_file:
			sel = n
	if _files.is_empty():
		_set_status("保存したリプレイが無い")
		_fill_tracks()
		return
	_file_list.select(sel)
	_file_list.ensure_current_is_visible()
	_on_file_selected(sel)


## 一覧に出すゲームモードの名前(UiState.GameMode の順。メニューの表記を短くしたもの)。-1・範囲外 = 出さない。
const MODE_NAMES := ["通常", "エアレース", "射撃練習", "対戦"]


func _file_text(e: Dictionary) -> String:
	var s := "%s  %d KB  トラック %d" % [_stamp_of(str(e["path"]).get_file()), roundi(float(e["size"]) / 1024.0), int(e["tracks"])]
	var mode := int(e.get("game_mode", -1))
	if mode >= 0 and mode < MODE_NAMES.size():
		s += "  " + MODE_NAMES[mode]
	if str(e["comment"]) != "":
		s += "  " + str(e["comment"])
	return s


func _track_text(e: Dictionary) -> String:
	var s := "%s  %d キー" % [_track_stamp(str(e["path"])), int(e["keys"])]
	if float(e.get("in", -1.0)) >= 0.0 or float(e.get("out", -1.0)) >= 0.0:
		s += "  区間 %s–%s" % ["先頭" if float(e["in"]) < 0.0 else "%.1fs" % float(e["in"]), "末尾" if float(e["out"]) < 0.0 else "%.1fs" % float(e["out"])]
	if str(e["comment"]) != "":
		s += "  " + str(e["comment"])
	return s


## `replay-20261206-195601.dfrp` → `2026-12-06 19:56:01`(読めなければ、ファイル名そのまま)
static func _stamp_of(file_name: String) -> String:
	var re := RegEx.new()
	re.compile("(\\d{4})(\\d\\d)(\\d\\d)-(\\d\\d)(\\d\\d)(\\d\\d)")
	var m := re.search(file_name)
	if m == null:
		return file_name
	return "%s-%s-%s %s:%s:%s" % [m.get_string(1), m.get_string(2), m.get_string(3), m.get_string(4), m.get_string(5), m.get_string(6)]


## トラックのファイル名 `….dfrp.20261207-101500.cam` の日時。旧 `….dfrp.cam` は「(旧)」。
static func _track_stamp(path: String) -> String:
	var f := path.get_file()
	if f.ends_with(".dfrp.cam"):
		return "(旧)"
	var re := RegEx.new()
	re.compile("\\.dfrp\\.(\\d{4})(\\d\\d)(\\d\\d)-(\\d\\d)(\\d\\d)(\\d\\d)")
	var m := re.search(f)
	if m == null:
		return f
	return "%s-%s-%s %s:%s:%s" % [m.get_string(1), m.get_string(2), m.get_string(3), m.get_string(4), m.get_string(5), m.get_string(6)]


func _selected_file_path() -> String:
	var sel := _file_list.get_selected_items()
	return "" if sel.is_empty() else str(_files[sel[0]]["path"])


func _selected_track_path() -> String:
	var sel := _track_list.get_selected_items()
	return "" if sel.is_empty() else str(_tracks[sel[0]]["path"])


func _on_file_selected(_i: int) -> void:
	_commit_file_comment()
	_commit_track_comment()
	var sel := _file_list.get_selected_items()
	if sel.is_empty():
		return
	_file_comment.text = str(_files[sel[0]]["comment"])
	_file_comment.editable = true
	_file_edit_path = str(_files[sel[0]]["path"])
	_file_edit_orig = _file_comment.text
	_fill_tracks()


func _fill_tracks() -> void:
	_tracks = ReplayFile.list_tracks(_selected_file_path()) if _file_list.get_selected_items().size() > 0 else []
	_track_list.clear()
	for e in _tracks:
		_track_list.add_item(_track_text(e))
	_play_btn.disabled = _file_list.get_selected_items().is_empty()
	_export_btn.disabled = _play_btn.disabled
	_update_del_replay_btn()
	if _tracks.is_empty():
		_track_comment.text = ""
		_track_comment.editable = false
		_track_edit_path = ""
		_del_btn.disabled = true
		_fill_keys()
		if _file_list.get_selected_items().size() > 0:
			_set_status("トラックは無い(再生すると、操作で作られる)")
		return
	_track_list.select(0)
	_on_track_selected(0)


func _on_track_selected(_i: int) -> void:
	_commit_track_comment()
	_del_btn.disabled = false
	var sel := _track_list.get_selected_items()
	if sel.is_empty():
		return
	_track_comment.text = str(_tracks[sel[0]]["comment"])
	_track_comment.editable = true
	_track_edit_path = str(_tracks[sel[0]]["path"])
	_track_edit_orig = _track_comment.text
	_fill_keys()


func _fill_keys() -> void:
	_key_list.clear()
	var path := _selected_track_path()
	var dur := ReplayFile.duration_sec(_selected_file_path()) if _selected_file_path() != "" else 0.0
	if path == "":
		_key_bar.set_state(dur, 0.0, [], -1.0, -1.0, false, ReplayCamera.CHASE)
		return
	var t := ReplayCameraTrack.new()
	if not t.load_file(path):
		_key_list.add_item("(読めない)")
		_key_bar.set_state(dur, 0.0, [], -1.0, -1.0, false, ReplayCamera.CHASE)
		return
	var sel := _track_list.get_selected_items()
	var info: Dictionary = _tracks[sel[0]] if not sel.is_empty() else {}
	_key_bar.set_state(dur, 0.0, t.keys, float(info.get("in", -1.0)), float(info.get("out", -1.0)), false, ReplayCamera.CHASE)
	for k in t.keys:
		_key_list.add_item("%6.1f s   %-8s  距離 x%.2f   ブレンド %.1f s" % [float(k["t"]), ReplayCamera.name_of(int(k["kind"])), float(k["dist"]), float(k["blend"])], _chip(int(k["kind"])))
	if t.keys.is_empty():
		_key_list.add_item("(キーは無い)")


## カメラの種類の色の四角(キーの一覧の行頭。時間軸の帯と同じ色)。
func _chip(kind: int) -> Texture2D:
	var k := clampi(kind, 0, ReplayTimeline.COLORS.size() - 1)
	if not _chip_icons.has(k):
		var img := Image.create(14, 14, false, Image.FORMAT_RGBA8)
		img.fill(ReplayTimeline.COLORS[k])
		_chip_icons[k] = ImageTexture.create_from_image(img)
	return _chip_icons[k]


func _commit_file_comment() -> void:
	if _file_edit_path == "":
		return
	var text := _file_comment.text.strip_edges()
	if text == _file_edit_orig:
		return
	if ReplayFile.write_comment(_file_edit_path, text):
		_file_edit_orig = text
		for n in _files.size():
			if str(_files[n]["path"]) == _file_edit_path:
				_files[n]["comment"] = text
				_file_list.set_item_text(n, _file_text(_files[n]))
		_set_status("リプレイのコメントを保存した")
	else:
		_set_status("コメントを保存できなかった")


func _commit_track_comment() -> void:
	if _track_edit_path == "":
		return
	var text := _track_comment.text.strip_edges()
	if text == _track_edit_orig:
		return
	if ReplayFile.write_track_comment(_track_edit_path, text):
		_track_edit_orig = text
		for n in _tracks.size():
			if str(_tracks[n]["path"]) == _track_edit_path:
				_tracks[n]["comment"] = text
				_track_list.set_item_text(n, _track_text(_tracks[n]))
		_set_status("トラックのコメントを保存した")
	else:
		_set_status("コメントを保存できなかった")


func _on_play() -> void:
	var path := _selected_file_path()
	if path == "":
		return
	var tp := _selected_track_path()
	_commit_file_comment()
	_commit_track_comment()
	play_requested.emit(path, tp)


## 書き出し: 選んだリプレイ・トラックで、動画の書き出しを頼む(閉じるのは呼び出し側)。
func _on_export() -> void:
	var path := _selected_file_path()
	if path == "":
		return
	var tp := _selected_track_path()
	_commit_file_comment()
	_commit_track_comment()
	export_requested.emit(path, tp)


## リプレイの削除ボタンの有効・無効(使っているファイル = 記録中・再生中・書き出し中は、消せない)。
func _update_del_replay_btn() -> void:
	var path := _selected_file_path()
	var busy := path != "" and (protected_paths.has(path) or path == current_path)
	_del_replay_btn.disabled = path == "" or busy
	_del_replay_btn.tooltip_text = "いま記録中・再生中・書き出し中のリプレイは、削除できない" if busy else "選んだリプレイを、トラック・コメントごと削除する"


## リプレイの削除: 確認のダイアログ(はい Y / いいえ N)を出す。
func _on_delete_replay() -> void:
	var path := _selected_file_path()
	if path == "" or protected_paths.has(path) or path == current_path:
		return
	_confirm_kind = "replay"
	_confirm_path = path
	var sel := _file_list.get_selected_items()
	_confirm_label.text = "このリプレイを、トラック・コメントごと削除しますか?\n%s\n(元には戻せない)" % _file_text(_files[sel[0]])
	_confirm.visible = true
	(_confirm.get_meta(&"no_button") as Button).grab_focus()           # 既定は「いいえ」


## 削除: 確認のダイアログ(はい Y / いいえ N)を出す。
func _on_delete() -> void:
	var tp := _selected_track_path()
	if tp == "":
		return
	_confirm_kind = "track"
	_confirm_path = tp
	var sel := _track_list.get_selected_items()
	_confirm_label.text = "このトラックを削除しますか?\n%s\n(元には戻せない)" % _track_text(_tracks[sel[0]])
	_confirm.visible = true
	(_confirm.get_meta(&"no_button") as Button).grab_focus()           # 既定は「いいえ」


func _confirm_yes() -> void:
	var tp := _confirm_path
	_confirm.visible = false
	_confirm_path = ""
	if tp == "":
		return
	if _confirm_kind == "replay":
		if protected_paths.has(tp) or tp == current_path:
			_set_status("使っているリプレイは削除できない")
		elif ReplayFile.delete_set(tp):
			_set_status("リプレイを削除した")
		else:
			_set_status("削除できなかった")
		_file_edit_path = ""                                  # 消えたファイルへ、コメントを書き戻さない
		_file_edit_orig = ""
		_track_edit_path = ""
		_track_edit_orig = ""
		_file_list.clear()                                    # 選択を空にして、読み直す(消した行を、keep にしない。再生中のファイル、無ければ先頭を選ぶ)
		_reload()
		return
	if DirAccess.remove_absolute(ProjectSettings.globalize_path(tp)) == OK:
		track_deleted.emit(tp)
		_set_status("トラックを削除した")
	else:
		_set_status("削除できなかった")
	_reload()


func _confirm_no() -> void:
	_confirm.visible = false
	_confirm_path = ""
	(_file_list if _confirm_kind == "replay" else _track_list).grab_focus()


func _build_confirm() -> void:
	var dim := ColorRect.new()
	dim.color = Color(0.0, 0.0, 0.0, 0.5)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.visible = false
	add_child(dim)
	_confirm = dim
	var panel := PanelContainer.new()
	panel.anchor_left = 0.5
	panel.anchor_right = 0.5
	panel.anchor_top = 0.5
	panel.anchor_bottom = 0.5
	panel.offset_left = -220.0
	panel.offset_right = 220.0
	panel.offset_top = -70.0
	panel.offset_bottom = 70.0
	dim.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	panel.add_child(box)
	_confirm_label = Label.new()
	_confirm_label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	box.add_child(_confirm_label)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 16)
	box.add_child(row)
	var yes := Button.new()
	yes.text = "はい (Y)"
	yes.pressed.connect(_confirm_yes)
	row.add_child(yes)
	var no := Button.new()
	no.text = "いいえ (N)"
	no.pressed.connect(_confirm_no)
	row.add_child(no)
	dim.set_meta(&"no_button", no)


func _set_status(text: String) -> void:
	if _status != null:
		_status.text = text
