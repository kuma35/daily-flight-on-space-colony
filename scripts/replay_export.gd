extends Node
## Replay export (R6): render a replay + camera track to a video through a separate Godot instance (Movie Maker), then encode with ffmpeg.
##
## JP: リプレイの書き出し(SPECS/replay.md R6)。Autoload。親と子の 2 役を、同じスクリプトで持つ。
##   親(ふだんのゲーム): `start(リプレイ, トラック)` で、別インスタンスを起動する。Godot の Movie Maker(`--write-movie`・`--fixed-fps`)は、
##     実行中に切り替えられないので、起動の引数で指定した別インスタンスで描く。終わったら、ffmpeg で、区間だけを mp4 にする(無ければ avi のまま)。
##   子(`--dfosc-export=` つきで起動したとき): メニューを飛ばして F-16 の場面へ入り、リプレイを開き、トラックのイン点から再生して、
##     アウト点で終わる(`quit`)。動画の先頭には読み込み中の画面が入るので、再生を始めたフレームの番号を info(JSON)に書き、親が ffmpeg で切り落とす。
## 区間 = トラックのイン点・アウト点(`replay_camera_track.gd`。9 / 0 キー。未指定なら全体)。書き出しの速さは、編集用 = 1 倍、演出 = トラックのとおり。
## 音は無い(R5 まで)。Android は不可(PC のみ)。親が先に閉じられたら、ffmpeg は走らない(avi が `user://export/` に残る)。

const ReplayFile = preload("res://scripts/replay_file.gd")
const ReplayCameraTrack = preload("res://scripts/replay_camera_track.gd")

const FPS := 30
const SIZE := Vector2i(1920, 1080)
const FOLDER := "user://export"
## 別インスタンスだけに効かせる、プロジェクト設定の上書き(`project.godot` の `application/config/project_settings_override`)。
## JP: Movie Maker の動画の大きさは、プロジェクトの viewport の大きさ(既定 1152x648)で決まり、`--resolution` では変わらない(実測 2026-12-08)。
## 親が、起動の直前に書き、子が起動してすぐ(と親が終わりに)消す。ふだんの起動には、このファイルは無い。
const OVERRIDE_PATH := "user://export_override.cfg"
const ARG_REPLAY := "--dfosc-export="
const ARG_TRACK := "--dfosc-track="
const ARG_INFO := "--dfosc-info="
## 区間の最短(s)
const MIN_RANGE_S := 0.2
## 子: 再生を始める前に待つフレーム数(表示を消す・描き直しのため)
const SETTLE_FRAMES := 4
## 親: 子の進みがこの秒数、変わらなければ止める(読み込み・起動を含む)
const STALL_S := 180

## 動画の保存先を差し替える(検査用。空 = Videos フォルダの下のゲーム専用のフォルダ)
var dir_override := ""

# --- 親 ---
var _job := {}                 # {pid, phase("render" / "convert"), avi, info, mp4}
var _status: Label = null       # 書き出し中の表示(画面の下。終わるまで消さない)
var _quit_dialog: ConfirmationDialog = null

# --- 子 ---
var is_child := false
var _replay_path := ""
var _track_path := ""
var _info_path := ""
var _scene: Node = null
var _player = null
var _range := Vector2.ZERO
var _start_frame := 0
var _running := false
var _failed := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for a in OS.get_cmdline_user_args():
		if a.begins_with(ARG_REPLAY):
			_replay_path = a.trim_prefix(ARG_REPLAY)
		elif a.begins_with(ARG_TRACK):
			_track_path = a.trim_prefix(ARG_TRACK)
		elif a.begins_with(ARG_INFO):
			_info_path = a.trim_prefix(ARG_INFO)
	is_child = _replay_path != ""
	if is_child:
		_remove_override()                               # 設定は、起動のときに読み終えている。ふだんの起動へ残さない
		_child_boot.call_deferred()
	else:
		get_tree().set_auto_accept_quit(false)           # 閉じる要求は、書き出し中なら確認する(`request_quit`)
		_remove_stale_override()
		if _job.is_empty():
			set_process(false)                               # 親は、書き出し中だけ見張る(検査が `_initialize` で start するときは、_ready より前なので、止めない)


# =============================================================================
# 親
# =============================================================================

## 書き出し中か。
func busy() -> bool:
	return not _job.is_empty()


## ゲームを終了する(メニューの「終了」・窓を閉じる)。書き出し中は、確認を出す(終了すると mp4 にならない。avi が残る)。
func request_quit() -> void:
	if is_child or _job.is_empty():
		get_tree().quit()
		return
	if _quit_dialog == null:
		_quit_dialog = ConfirmationDialog.new()
		_quit_dialog.title = "書き出し中"
		_quit_dialog.ok_button_text = "終了する"
		_quit_dialog.cancel_button_text = "続ける"
		_quit_dialog.confirmed.connect(func() -> void: get_tree().quit())
		add_child(_quit_dialog)
	_quit_dialog.dialog_text = "動画を書き出し中です(%s)。\nいま終了すると、mp4 は作られません(途中の avi が %s に残ります)。\n終了しますか?" % [_status_text(), ProjectSettings.globalize_path(FOLDER)]
	_quit_dialog.popup_centered()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and not is_child:
		request_quit()


## 書き出し中の表示の文(進捗つき)。
func _status_text() -> String:
	if _job.is_empty():
		return ""
	if _job["phase"] == "render":
		var p: float = float(_job.get("progress", 0.0))
		return "動画を描画中 %d%%" % int(clampf(p, 0.0, 1.0) * 100.0)
	return "mp4 に変換中"


## 書き出し中は、画面の下に、終わるまで表示を出す(消えない通知)。
func _update_status() -> void:
	if _job.is_empty():
		if _status != null:
			_status.get_parent().visible = false
		return
	if _status == null:
		var layer := CanvasLayer.new()
		layer.layer = 95
		layer.add_to_group(&"replay_bar")                  # スクリーンショット・録画には写さない
		_status = Label.new()
		_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_status.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
		_status.grow_horizontal = Control.GROW_DIRECTION_BOTH
		_status.grow_vertical = Control.GROW_DIRECTION_BEGIN
		_status.offset_bottom = -12.0
		_status.add_theme_font_size_override("font_size", 16)
		_status.add_theme_color_override("font_color", Color(1.0, 0.9, 0.4))
		_status.add_theme_color_override("font_outline_color", Color.BLACK)
		_status.add_theme_constant_override("outline_size", 6)
		layer.add_child(_status)
		add_child(layer)
	_status.get_parent().visible = true
	_status.text = "書き出し中: %s(終了しないでください)" % _status_text()


## 書き出し中のリプレイのファイル(user:// のパス。書き出し中でなければ "")。短い記録を消す処理が、読まれている最中の元を消さないために見る。
func source_path() -> String:
	return str(_job.get("replay", ""))


## 動画の保存先のフォルダ。Videos フォルダの下の、ゲーム名のフォルダ(分からなければ `user://export`)。
func video_dir() -> String:
	if dir_override != "":
		return dir_override
	var movies := OS.get_system_dir(OS.SYSTEM_DIR_MOVIES)
	if movies == "" or movies == OS.get_environment("HOME"):
		return ProjectSettings.globalize_path(FOLDER)
	return movies.path_join(str(ProjectSettings.get_setting("application/config/name", "Daily Flight on Space Colony")))


## 次の動画のファイル名(拡張子なし・フォルダの下)。同じ日付の最大の連番 + 1(`dfosc-<yyyymmdd>-<n>`)。
func next_base(dir: String, date: Dictionary) -> String:
	var prefix := "dfosc-%04d%02d%02d-" % [int(date["year"]), int(date["month"]), int(date["day"])]
	var biggest := 0
	for f in DirAccess.get_files_at(dir):
		if f.begins_with(prefix) and (f.ends_with(".mp4") or f.ends_with(".avi")):
			var n := f.get_basename().trim_prefix(prefix)
			if n.is_valid_int():
				biggest = maxi(biggest, n.to_int())
	return dir.path_join("%s%d" % [prefix, biggest + 1])


## 書き出しを始める。成功 = ""、失敗 = 理由の文。track_path = "" ならトラックなし(全体を、手動のカメラで)。
func start(replay_path: String, track_path: String) -> String:
	if is_child:
		return "書き出しの別インスタンスからは始められない"
	if OS.has_feature("android"):
		return "Android では書き出せない(PC のみ)"
	if not _job.is_empty():
		return "書き出し中(終わってから)"
	if not FileAccess.file_exists(replay_path):
		return "リプレイのファイルが無い"
	var gdir := ProjectSettings.globalize_path(FOLDER)
	if DirAccess.make_dir_recursive_absolute(gdir) != OK:
		return "作業フォルダを作れない(%s)" % gdir
	_prune_old(gdir)
	var stamp := "%d" % Time.get_unix_time_from_system()
	var avi := gdir.path_join("export-%s.avi" % stamp)
	var info := gdir.path_join("export-%s.json" % stamp)
	var args := child_args(ProjectSettings.globalize_path(replay_path), ProjectSettings.globalize_path(track_path) if track_path != "" else "", avi, info)
	if not _write_override():
		return "設定の上書きファイルを書けない(%s)" % OVERRIDE_PATH
	var pid := OS.create_process(OS.get_executable_path(), args)
	if pid <= 0:
		_remove_override()
		return "別インスタンスを起動できない"
	_job = {"pid": pid, "phase": "render", "avi": avi, "info": info, "mp4": "", "started_ms": Time.get_ticks_msec(), "replay": replay_path}
	set_process(true)
	return ""


## 作業フォルダの、1 日より古い書き出しの残り(途中で終わったもの)を消す。
func _prune_old(gdir: String) -> void:
	var now := Time.get_unix_time_from_system()
	for f in DirAccess.get_files_at(gdir):
		if f.begins_with("export-") and now - FileAccess.get_modified_time(gdir.path_join(f)) > 86400.0:
			DirAccess.remove_absolute(gdir.path_join(f))


## 別インスタンスの起動引数(検査のため分けてある)。
func child_args(replay: String, track: String, avi: String, info: String) -> PackedStringArray:
	var args := PackedStringArray()
	if FileAccess.file_exists("res://project.godot"):       # プロジェクトのフォルダから動かしているとき(書き出し済みの実行ファイルでは付けない)
		args.append_array(["--path", ProjectSettings.globalize_path("res://")])
	var mine := OS.get_cmdline_args()                      # 描画まわりの起動引数は、子へ引き継ぐ(遊ぶ用の zip の起動スクリプトが付けることがある)
	for i in mine.size():
		if mine[i] == "--":
			break
		if mine[i] in ["--rendering-driver", "--rendering-method", "--gpu-index"] and i + 1 < mine.size():
			args.append_array([mine[i], mine[i + 1]])
	args.append_array(["--fixed-fps", str(FPS), "--write-movie", avi, "--"])
	args.append(ARG_REPLAY + replay)
	if track != "":
		args.append(ARG_TRACK + track)
	args.append(ARG_INFO + info)
	return args


func _process(_delta: float) -> void:
	if is_child:
		_child_tick()
		return
	_update_status()
	if _job.is_empty():
		set_process(false)
		return
	if OS.is_process_running(int(_job["pid"])):
		_watchdog()
		return
	if _job["phase"] == "render":
		_render_finished()
	else:
		_convert_finished()


## 子が止まっていないか見張る: 子は進捗(info の progress)を 1 秒ごとに書く。STALL_S 秒、変わらなければ、止めて失敗にする。
func _watchdog() -> void:
	var now := Time.get_ticks_msec()
	if now - int(_job.get("checked_ms", 0)) < 2000:
		return
	_job["checked_ms"] = now
	var cur: float = float(_read_info(str(_job["info"])).get("progress", -1.0))
	if cur >= 0.0 and _job["phase"] == "render":
		_job["progress"] = cur
	if _job["phase"] == "render" and (not _job.has("last_progress") or float(cur) != float(_job["last_progress"])):
		_job["last_progress"] = float(cur)
		_job["changed_ms"] = now
	var changed := int(_job.get("changed_ms", _job.get("started_ms", now)))
	if _job["phase"] == "render" and now - changed > STALL_S * 1000:
		OS.kill(int(_job["pid"]))
		_notify("書き出しが止まったので、中止した(別インスタンスの進みが %d 秒無かった)" % STALL_S)
		_cleanup(true)


func _render_finished() -> void:
	var info := _read_info(str(_job["info"]))
	if not bool(info.get("ok", false)):
		_notify("書き出しに失敗: %s" % str(info.get("error", "別インスタンスが途中で終わった")))
		_cleanup(true)
		return
	var base := _final_base()
	if base == "":
		_notify("書き出し: 保存先を作れない。動画は %s にある" % _job["avi"])
		_cleanup(false)
		return
	_job["mp4"] = base + ".mp4"
	_job["tmp"] = base + ".part.mp4"                       # 変換中の名前。確かめてから、mp4 へ改名する(途中で失敗した mp4 を残さない)
	_job["base"] = base
	_job["expect_s"] = float(int(info["end_frame"]) - int(info["start_frame"])) / float(FPS)
	if not _ffmpeg_ok():
		_keep_avi("ffmpeg が無いので、avi のまま")
		return
	var start_s := float(info["start_frame"]) / float(FPS)
	var length_s := float(int(info["end_frame"]) - int(info["start_frame"])) / float(FPS)
	var pid := OS.create_process("ffmpeg", ["-y", "-loglevel", "error", "-i", str(_job["avi"]), "-ss", "%.4f" % start_s, "-t", "%.4f" % length_s,
		"-c:v", "libx264", "-crf", "18", "-pix_fmt", "yuv420p", "-c:a", "aac", str(_job["tmp"])])
	if pid <= 0:
		_keep_avi("ffmpeg を起動できないので、avi のまま")
		return
	_job["pid"] = pid
	_job["phase"] = "convert"
	_notify("書き出し: mp4 に変換中…")


func _convert_finished() -> void:
	var dur := _duration_of(str(_job["tmp"]))
	var good := _file_size(str(_job["tmp"])) > 0 and (dur < 0.0 or dur >= float(_job["expect_s"]) * 0.9)     # dur < 0 = ffprobe が無い(大きさだけで判断)
	if good and DirAccess.rename_absolute(str(_job["tmp"]), str(_job["mp4"])) == OK:
		_notify("書き出し完了: %s" % _job["mp4"])
		_cleanup(true)
	else:
		DirAccess.remove_absolute(str(_job["tmp"]))
		_keep_avi("mp4 を作れなかったので、avi のまま")


## avi を、保存先(mp4 と同じ名前)へ移して残す。
func _keep_avi(reason: String) -> void:
	var dest := str(_job["base"]) + ".avi"
	var err := DirAccess.rename_absolute(str(_job["avi"]), dest)
	if err != OK:                                         # フォルダをまたぐ改名が失敗したら、コピーして消す
		err = DirAccess.copy_absolute(str(_job["avi"]), dest)
		if err == OK:
			DirAccess.remove_absolute(str(_job["avi"]))
	_notify("書き出し完了(%s): %s" % [reason, dest if err == OK else _job["avi"]])
	_cleanup(false)


## 別インスタンスの動画の大きさ(SIZE)・窓(ふつうの窓)・拡大の方式(viewport = 窓の大きさによらず、描く大きさが SIZE)を、上書きの設定に書く。
func _write_override() -> bool:
	var f := FileAccess.open(OVERRIDE_PATH, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string('[display]\n\nwindow/size/viewport_width=%d\nwindow/size/viewport_height=%d\nwindow/size/mode=0\nwindow/stretch/mode="viewport"\nwindow/stretch/aspect="keep"\n' % [SIZE.x, SIZE.y])
	f.close()
	return true


## 親の起動で、古い上書きの残り(親が起動の直後に落ちた・子が設定を読む前に落ちたとき)を消す。起動中の子と競わないよう、60 秒より古いものだけ。
func _remove_stale_override() -> void:
	if FileAccess.file_exists(OVERRIDE_PATH) and Time.get_unix_time_from_system() - FileAccess.get_modified_time(OVERRIDE_PATH) > 60.0:
		_remove_override()


func _remove_override() -> void:
	if FileAccess.file_exists(OVERRIDE_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(OVERRIDE_PATH))


func _cleanup(remove_avi: bool) -> void:
	_remove_override()
	if remove_avi:
		DirAccess.remove_absolute(str(_job.get("avi", "")))
	DirAccess.remove_absolute(str(_job.get("info", "")))
	_job = {}


func _final_base() -> String:
	var dir := video_dir()
	if DirAccess.make_dir_recursive_absolute(dir) != OK:
		return ""
	return next_base(dir, Time.get_date_dict_from_system())


func _file_size(path: String) -> int:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return -1
	var n := f.get_length()
	f.close()
	return n


func _ffmpeg_ok() -> bool:
	return OS.execute("ffmpeg", ["-version"], []) == 0


## 動画の長さ(s)。ffprobe が無い・読めないときは -1。
func _duration_of(path: String) -> float:
	var o := []
	if OS.execute("ffprobe", ["-v", "error", "-show_entries", "format=duration", "-of", "default=nw=1:nk=1", path], o) != 0 or o.is_empty():
		return -1.0
	var t := str(o[0]).strip_edges()
	return t.to_float() if t.is_valid_float() else -1.0


func _read_info(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parser := JSON.new()
	if parser.parse(FileAccess.get_file_as_string(path)) != OK or not (parser.data is Dictionary):
		return {}
	return parser.data


func _notify(text: String) -> void:
	Screenshot.notify(text)


# =============================================================================
# 子(別インスタンス)
# =============================================================================

func _child_boot() -> void:
	DisplayServer.window_set_title("書き出し準備中…")
	Screenshot.suppress_toast = true
	var r: Dictionary = ReplayFile.load_file(_replay_path)
	if not bool(r["ok"]):
		_child_fail("リプレイを読めない(%s)" % str(r["error"]))
		return
	var header: Dictionary = r["header"]
	SceneRouter.aircraft_type = str(header.get("aircraft", "f16"))
	UiState.replay_enabled = false                       # この別インスタンスの飛行を、リプレイとして記録しない(設定ファイルは書き換えない)
	while SceneRouter.busy or get_tree().current_scene == null:
		await get_tree().process_frame
	SceneRouter.go_f16()
	await SceneRouter.travelled
	while SceneRouter.busy:
		await get_tree().process_frame
	_scene = get_tree().current_scene
	if _scene == null or not _scene.has_method("replay_open_file"):
		_child_fail("飛行の場面へ入れない")
		return
	if not _scene.replay_open_file(_replay_path, "", _track_path):
		_child_fail("リプレイを開けない(機体・形式)")
		return
	_player = _scene.replay_player()
	_lock_child_input()
	var track := ReplayCameraTrack.new()
	if _track_path != "":
		track.load_file(_track_path)
	_range = track.export_range(_player.duration)
	if _range.y - _range.x < MIN_RANGE_S:
		_child_fail("区間が短すぎる(%.1f〜%.1f s)" % [_range.x, _range.y])
		return
	_scene.replay_export_prepare(_range.x)
	for i in SETTLE_FRAMES:
		await get_tree().process_frame
	Screenshot._clear_toast()
	_start_frame = Engine.get_process_frames()          # Movie Maker は、描けなくても 1 反復に 1 フレーム書くので、描画数(get_frames_drawn)ではなく反復数で数える
	_scene.replay_export_play()
	_running = true


## 子の窓は、キー・マウスを受けない(フォーカスを取らない・マウスは出す)。F6・F1・Space などで、再生が止まる・抜けるのを防ぐ。
func _lock_child_input() -> void:
	DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_NO_FOCUS, true)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	get_tree().root.gui_disable_input = true
	TimeState.set_process_unhandled_input(false)         # T で、書き出し中にトラックが作られないように
	for n in [_scene]:
		n.set_process_input(false)
		n.set_process_unhandled_input(false)
		n.set_process_unhandled_key_input(false)


func _child_tick() -> void:
	if not _running or _failed:
		return
	var p = _player
	if _scene == null or not is_instance_valid(_scene) or _scene.replay_player() != p or not bool(_scene.replay_mode):
		_running = false
		_child_fail("再生が途中で抜けた(窓への操作など)")
		return
	var frac: float = clampf((p.time - _range.x) / (_range.y - _range.x), 0.0, 1.0)
	if Engine.get_process_frames() % FPS == 0:
		DisplayServer.window_set_title("書き出し中 %d%%" % int(frac * 100.0))
		_write_info({"progress": frac})                  # 親が見張る(止まっていないか)
	if not p.playing and p.time < _range.y - 0.0001:
		p.playing = true                                 # 途中で止められても、続ける
	if p.time >= _range.y - 0.0001:
		_running = false
		_child_finish()


func _child_finish() -> void:
	await get_tree().process_frame
	var end_frame := Engine.get_process_frames()
	_write_info({"ok": true, "start_frame": _start_frame, "end_frame": end_frame, "fps": FPS})
	await get_tree().process_frame
	get_tree().quit()


func _child_fail(reason: String) -> void:
	_failed = true
	push_error("書き出し: " + reason)
	_write_info({"ok": false, "error": reason})
	get_tree().quit(1)


func _write_info(d: Dictionary) -> void:
	if _info_path == "":
		return
	var f := FileAccess.open(_info_path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(d))
		f.close()
