extends SceneTree
## JP: リプレイの選択画面(scripts/replay_browser.gd。F7。SPECS/replay.md)の検査(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/replay_browser_check.gd
##
## 確かめること: 一覧(新しい順・トラック数・コメント)・既定の選択・トラックのキーの一覧・
## コメント(リプレイ・トラック)の保存・再生の合図・トラックの削除(確認つき)・閉じる。
## 利用者の本物の user://replays には触らない(一時フォルダ user://replay_browser_check)。

const Browser = preload("res://scripts/replay_browser.gd")
const RFile = preload("res://scripts/replay_file.gd")

var _tmp := "user://replay_browser_check"
var _failed := 0
var _played: Array = []
var _deleted: Array = []
var _closed := false


func _initialize() -> void:
	_main()


func _ok(cond: bool, msg: String) -> void:
	if not cond:
		_failed += 1
		print("NG: ", msg)


func _write(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()


func _clean() -> void:
	var d := ProjectSettings.globalize_path(_tmp)
	if DirAccess.dir_exists_absolute(d):
		for fn in DirAccess.get_files_at(d):
			DirAccess.remove_absolute(d.path_join(fn))


func _main() -> void:
	await process_frame
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_tmp))
	_clean()
	var a := _tmp.path_join("replay-20261206-100000.dfrp")
	var b := _tmp.path_join("replay-20261206-110000.dfrp")
	_write(a, "DFRP")
	_write(b, "DFRP")
	# b のほうを新しくする(更新時刻の順)
	OS.delay_msec(1100)
	_write(b, "DFRP")
	_write(b + ".20261207-090000.cam", '{"format":1,"keys":[{"t":0,"kind":1},{"t":5,"kind":4,"dist":1.5,"blend":1.0}],"comment":"離陸"}')
	_write(b + ".20261207-100000.cam", '{"format":1,"keys":[{"t":0,"kind":2}]}')
	_write(b + ".txt", "最初の飛行\n")

	var br = Browser.new()
	br.folder = _tmp
	br.play_requested.connect(func(p, t): _played.append([p, t]))
	br.track_deleted.connect(func(p): _deleted.append(p))
	br.closed.connect(func(): _closed = true)
	root.add_child(br)
	await process_frame
	_ok(br._files.size() == 2 and str(br._files[0]["path"]) == b, "一覧は、新しい順(%d 件)" % br._files.size())
	_ok(br._file_list.get_selected_items() == PackedInt32Array([0]) and br._tracks.size() == 2, "既定は、最新のリプレイ・そのトラック一覧")
	_ok(br._track_list.get_selected_items() == PackedInt32Array([0]) and str(br._tracks[0]["path"]).contains("100000"), "既定は、最新のトラック")
	_ok(br._file_comment.text == "最初の飛行" and br._file_comment.editable, "リプレイのコメントが入る")
	_ok(br._file_list.get_item_text(0).contains("トラック 2") and br._file_list.get_item_text(0).contains("最初の飛行"), "一覧の行に、トラック数とコメント(%s)" % br._file_list.get_item_text(0))
	_ok(br._key_list.item_count == 1 and br._key_list.get_item_text(0).contains("Broad"), "キーの一覧(1 行 Broad: %s)" % br._key_list.get_item_text(0))
	# 古いトラックを選ぶ → キーの一覧・コメントが替わる
	br._track_list.select(1)
	br._on_track_selected(1)
	_ok(br._key_list.item_count == 2 and br._key_list.get_item_text(1).contains("Oval") and br._track_comment.text == "離陸", "古いトラック: キー 2 個・コメント「離陸」")
	# コメントを書く(トラック)
	br._track_comment.text = "着陸の寄り"
	br._commit_track_comment()
	_ok(RFile.track_info(str(br._tracks[1]["path"]))["comment"] == "着陸の寄り" and br._track_list.get_item_text(1).contains("着陸の寄り"), "トラックのコメントを保存し、行にも出る")
	# コメントを書く(リプレイ)
	br._file_comment.text = "二回目の飛行"
	br._commit_file_comment()
	_ok(RFile.read_comment(b) == "二回目の飛行" and br._file_list.get_item_text(0).contains("二回目の飛行"), "リプレイのコメントを保存し、行にも出る")
	# 別のリプレイを選ぶ → トラック無し
	br._file_list.select(1)
	br._on_file_selected(1)
	_ok(br._tracks.is_empty() and not br._track_comment.editable and br._del_btn.disabled and br._key_list.item_count == 0, "トラックの無いリプレイ: 一覧・コメント欄・削除が空になる")
	# 再生の合図
	br._on_play()
	_ok(_played.size() == 1 and _played[0][0] == a and _played[0][1] == "", "再生: そのリプレイ・トラックなし")
	br._file_list.select(0)
	br._on_file_selected(0)
	br._track_list.select(1)
	br._on_track_selected(1)
	br._on_play()
	_ok(_played.size() == 2 and _played[1][0] == b and str(_played[1][1]).contains("090000"), "再生: 選んだトラック(古い方)を渡す")
	# 削除は、確認(はい Y / いいえ N)を出す
	var victim: String = str(br._tracks[1]["path"])
	br._on_delete()
	_ok(br._confirm.visible and FileAccess.file_exists(victim) and br._confirm_label.text.contains("削除しますか"), "削除を押すと、確認が出る(まだ消えない)")
	br._confirm_no()
	_ok(not br._confirm.visible and FileAccess.file_exists(victim) and _deleted.is_empty(), "「いいえ」なら、消えない")
	br._on_delete()
	br._confirm_yes()
	_ok(not br._confirm.visible and not FileAccess.file_exists(victim) and _deleted == [victim] and br._tracks.size() == 1, "「はい」で消え、合図が出る")
	# F6 = 選んだリプレイを再生(F7 の「再生」と同じ。2026-12-11)
	br._file_list.select(0)
	br._on_file_selected(0)
	var n_played := _played.size()
	var f6 := InputEventKey.new()
	f6.keycode = KEY_F6
	f6.physical_keycode = KEY_F6
	f6.pressed = true
	br._input(f6)
	_ok(_played.size() == n_played + 1 and _played[n_played][0] == b, "F6 で、選んだリプレイが再生される(F7 の再生と同じ合図)")
	# リプレイの削除(トラック・コメントごと。確認つき。使用中は消せない)
	br.protected_paths = [b]
	br._file_list.select(0)
	br._on_file_selected(0)
	_ok(br._del_replay_btn.disabled, "記録中・書き出し中(protected_paths)のリプレイは、削除ボタンが無効")
	br._on_delete_replay()
	_ok(not br._confirm.visible, "使用中のリプレイは、確認も出さない")
	br._file_list.select(1)
	br._on_file_selected(1)
	_write(a + ".txt", "消すほう\n")
	_ok(not br._del_replay_btn.disabled, "使っていないリプレイは、削除ボタンが有効")
	br._on_delete_replay()
	_ok(br._confirm.visible and br._confirm_kind == "replay" and br._confirm_label.text.contains("リプレイ") and FileAccess.file_exists(a), "リプレイの削除は、確認が出る(まだ消えない)")
	br._confirm_no()
	_ok(not br._confirm.visible and FileAccess.file_exists(a), "「いいえ」なら、消えない")
	br._on_delete_replay()
	br._confirm_yes()
	_ok(not FileAccess.file_exists(a) and not FileAccess.file_exists(a + ".txt") and FileAccess.file_exists(b) and br._files.size() == 1, "「はい」で、リプレイとコメントが消え、一覧が 1 件になる")
	br.close()
	await process_frame
	_ok(_closed and not is_instance_valid(br), "閉じる")
	_clean()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(_tmp))
	print("リプレイ選択画面のチェック: ", "OK" if _failed == 0 else "NG %d 件" % _failed)
	quit(1 if _failed > 0 else 0)
