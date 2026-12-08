extends SceneTree
## JP: リプレイの書き出し(R6)を、実際に別インスタンスを起動して確かめる(画面が要る。headless は不可。数十秒かかる)。
##
##   DISPLAY=:0 godot4 --path . --script res://tools/checks/replay_export_check.gd -- <リプレイの .dfrp の絶対パス> <出力フォルダの絶対パス>
##
## 区間 [2, 5] 秒のトラックを一時に作り、書き出しを頼む。終わったら、動画ができ、長さがおよそ 3 秒(演出の速さ 1 倍)であることを見る(ffprobe が要る)。
## 自動で起動した別インスタンスは、利用者の user://replays に何も書かない(UiState.replay_enabled を切る)。

const Track = preload("res://scripts/replay_camera_track.gd")

var _failed := 0
var _started := false
var _t0 := 0
var _out := ""


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2:
		print("使い方: -- <.dfrp> <出力フォルダ>")
		quit(2)
		return
	_out = args[1]
	DirAccess.make_dir_recursive_absolute(_out)
	var track := Track.new()
	track.set_key(0.0, 1, 1.0, 0.0, 1.0)
	track.set_key(3.0, 2, 1.0, 1.0, 1.0)
	track.in_t = 2.0
	track.out_t = 5.0
	var tpath := _out.path_join("check.cam")
	track.save(tpath)
	var exporter = root.get_node("ReplayExport")
	exporter.dir_override = _out
	var err: String = exporter.start(args[0], tpath)
	_expect("書き出しを始められる(%s)" % err, err, "")
	if err != "":
		quit(1)
		return
	_started = true
	_t0 = Time.get_ticks_msec()


func _process(_delta: float) -> bool:
	if not _started:
		return false
	var exporter = root.get_node("ReplayExport")
	if exporter.busy():
		if Time.get_ticks_msec() - _t0 > 240000:
			print("NG: 4 分たっても終わらない(別インスタンスを止める)")
			OS.kill(int(exporter._job.get("pid", 0)))
			exporter._cleanup(true)
			quit(1)
		return false
	var mp4 := ""
	var avi := ""
	for f in DirAccess.get_files_at(_out):
		if f.ends_with(".mp4"):
			mp4 = _out.path_join(f)
		elif f.ends_with(".avi"):
			avi = _out.path_join(f)
	var video := mp4 if mp4 != "" else avi
	_expect("動画ができた(mp4 か avi)", video != "", true)
	if video != "":
		var o := []
		OS.execute("ffprobe", ["-v", "error", "-show_entries", "format=duration", "-of", "default=nw=1:nk=1", video], o)
		var dur := float(str(o[0]).strip_edges()) if o.size() > 0 else -1.0
		print("動画: %s  長さ %.2f s" % [video, dur])
		_expect("長さがおよそ 3 秒(2.7〜3.4)", dur > 2.7 and dur < 3.4, true)
	_expect("上書きの設定(user://export_override.cfg)が残っていない", FileAccess.file_exists(exporter.OVERRIDE_PATH), false)
	_expect("作業の avi・info が残っていない", DirAccess.get_files_at(ProjectSettings.globalize_path(exporter.FOLDER)).size(), 0)
	print("リプレイ書き出しのチェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(1 if _failed > 0 else 0)
	return true


func _expect(label: String, got, want) -> void:
	if got == want:
		print("OK  ", label)
	else:
		_failed += 1
		print("NG  ", label, "  期待=", want, " 実際=", got)
