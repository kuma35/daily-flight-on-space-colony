extends SceneTree
## JP: スクリーンショット(scripts/screenshot.gd。F12 / Alt+F12)の検査(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/screenshot_check.gd
##
## 次を確かめる:
##  1. ファイル名: dfosc-<yyyymmdd>-<連番>.png。空のフォルダは 1、同じ日付の最大 + 1、欠番は埋めない、別の日付・形式の違うファイルは数えない
##  2. 画像の保存(フォルダが無ければ作る。次の連番で PNG ができ、読み戻せる)
##  3. 画面の表示を消す(Alt+F12): 全 CanvasLayer を隠し、元に戻す(元から隠れていたものは隠れたまま)。SceneRouter の下は触らない
##  4. クリップボードの命令(wl-copy・xclip)の組み立て
##  5. 撮影(take): 画面を取れない環境(headless)でも、落ちずに、後始末(表示の復元)をして戻る
## 描画して実際の画像を撮る検査は、screenshot_render_check.gd(DISPLAY が要る)。

var _failed := 0
var _tmp := ""


func _initialize() -> void:
	_tmp = ProjectSettings.globalize_path("user://screenshot_check")
	_clean(_tmp)
	_main()


func _main() -> void:
	await process_frame                      # 自動で読み込まれるノード(Screenshot)が、木に入るのを待つ
	_run()
	await _test_take()
	_clean(_tmp)
	print("スクリーンショットのチェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)


## take(): 画面を取れない環境(headless)でも、落ちず、表示を復元し、続けて撮れる。取れる環境なら、ファイルができる。
func _test_take() -> void:
	print("[撮影(take)]")
	var shot = root.get_node("Screenshot")
	shot.dir_override = _tmp
	shot.clipboard_enabled = false
	var layer := CanvasLayer.new()
	root.add_child(layer)
	var path: String = await shot.take(true)
	_expect("Alt+F12 のあと、表示は元に戻る", layer.visible, true)
	_expect("画面が取れたなら、ファイルがある / 取れない環境では空", path == "" or FileAccess.file_exists(path), true)
	var again: String = await shot.take(false)
	_expect("続けて撮れる(撮影中の状態が残らない)", again == "" or FileAccess.file_exists(again), true)
	# リプレイの操作バー(グループ replay_bar): F12 では既定で隠して撮り、写す設定なら隠さない。撮ったあとは元に戻る
	var ui = root.get_node("UiState")
	var cfg_saved: String = ui.cfg_path
	ui.cfg_path = "user://ui_check.cfg"                # 利用者の ui.cfg を書き換えない
	var bar := CanvasLayer.new()
	bar.add_to_group(&"replay_bar")
	root.add_child(bar)
	var hid: Array = shot._hide_group(&"replay_bar")
	_expect("操作バーは、既定の撮影で隠される", [bar.visible, hid.size()], [false, 1])
	shot._restore_overlays(hid)
	_expect("撮ったあと、操作バーは元に戻る", bar.visible, true)
	var fresh = load("res://scripts/ui_state.gd").new()
	_expect("設定の既定は、写さない(利用者の保存でなく、宣言の既定)", fresh.replay_bar_in_capture, false)
	fresh.free()
	ui.set_replay_bar_in_capture(true)
	_expect("設定で写す", ui.replay_bar_in_capture, true)
	ui.set_replay_bar_in_capture(false)
	var path3: String = await shot.take(false)
	_expect("操作バーがあっても、撮ったあとは表示が戻る", bar.visible, true)
	var path4: String = await shot.take(true)
	_expect("Alt+F12 のあとも、操作バーは元に戻る", bar.visible, true)
	bar.queue_free()
	ui.cfg_path = cfg_saved
	layer.queue_free()


func _run() -> void:
	var shot = root.get_node("Screenshot")
	shot.dir_override = _tmp
	shot.clipboard_enabled = false
	var date := {"year": 2026, "month": 11, "day": 21}

	print("[ファイル名]")
	DirAccess.make_dir_recursive_absolute(_tmp)
	_expect("空のフォルダは 1 から", shot.next_path(_tmp, date).get_file(), "dfosc-20261121-1.png")
	for n in ["dfosc-20261121-1.png", "dfosc-20261121-2.png", "dfosc-20261121-5.png",
			"dfosc-20261120-9.png", "dfosc-20261121-x.png", "other-20261121-7.png", "dfosc-20261121-8.jpg"]:
		var f := FileAccess.open(_tmp.path_join(n), FileAccess.WRITE)
		f.store_string("x")
	_expect("同じ日付の最大(5)+ 1。欠番は埋めない。別の日付・形式の違うものは数えない", shot.next_path(_tmp, date).get_file(), "dfosc-20261121-6.png")
	_expect("別の日付は 1 から", shot.next_path(_tmp, {"year": 2027, "month": 1, "day": 5}).get_file(), "dfosc-20270105-1.png")
	_expect("10 以上も、数として比べる(文字順でない)", _with_files(shot, date, ["dfosc-20261122-9.png", "dfosc-20261122-10.png"]), "dfosc-20261122-11.png")

	print("[画像の保存]")
	var sub := _tmp.path_join("sub/dir")
	shot.dir_override = sub
	var image := Image.create(8, 6, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.2, 0.4, 0.6))
	var path: String = shot.save_image(image)
	_expect("フォルダが無くても作って保存する", path != "" and FileAccess.file_exists(path), true)
	_expect("日付は今日、連番は 1", path.get_file().begins_with("dfosc-%s-1" % _today()), true)
	var back := Image.load_from_file(path)
	_expect("読み戻すと、同じ大きさ", back != null and back.get_size() == Vector2i(8, 6), true)
	_expect("2 枚目は連番 2", str(shot.save_image(image)).get_file().ends_with("-2.png"), true)
	shot.dir_override = _tmp

	print("[画面の表示を消す(Alt+F12)]")
	var visible_layer := CanvasLayer.new()
	var hidden_layer := CanvasLayer.new()
	hidden_layer.visible = false
	root.add_child(visible_layer)
	root.add_child(hidden_layer)
	var router_layers: Array = []
	for c in root.get_node("SceneRouter").get_children():
		if c is CanvasLayer:
			router_layers.append([c, c.visible])
	var saved: Array = shot._hide_overlays()
	_expect("表示中の CanvasLayer は隠れる", visible_layer.visible, false)
	_expect("SceneRouter の下(暗転・読み込み)は触らない", router_layers.all(func(e: Array) -> bool: return e[0].visible == e[1]), true)
	shot._restore_overlays(saved)
	_expect("元に戻る", visible_layer.visible, true)
	_expect("元から隠れていたものは、隠れたまま", hidden_layer.visible, false)
	visible_layer.queue_free()
	hidden_layer.queue_free()

	print("[クリップボードの命令]")
	_expect("wl-copy は PNG の画像として入れる", shot.clipboard_script("wl-copy").contains("wl-copy --type image/png"), true)
	_expect("xclip は PNG の画像として入れる", shot.clipboard_script("xclip").contains("-t image/png"), true)
	_expect("出力を閉じる(戻らなくならない)", shot.clipboard_script("wl-copy").contains(">/dev/null 2>&1"), true)
	_expect("ファイルは $SHOT で受ける(引用符・位置引数に頼らない)", shot.clipboard_script("wl-copy").contains("$SHOT") and not shot.clipboard_script("wl-copy").contains("$1"), true)
	_expect("知らない道具は空", shot.clipboard_script("nothing"), "")

	print("[パスの受け渡し(特殊文字)。実際にシェルを通す]")
	var weird := _tmp.path_join("sp ecial")
	DirAccess.make_dir_recursive_absolute(weird)
	var marker := ProjectSettings.globalize_path("res://dfosc_injected_marker")      # 命令が実行されたら、ここ(作業フォルダ)にできる
	DirAccess.remove_absolute(marker)
	for n in ["a b.png", "a$HOME.png", "b`touch dfosc_injected_marker`.png", "it's.png", "q\"uote.png", "it's \"x\" `y` $z.png"]:
		var f := FileAccess.open(weird.path_join(n), FileAccess.WRITE)
		if f == null:
			_expect("特殊文字のファイルを作れる(%s)" % n, false, true)
			continue
		f.store_string("x")
		f.close()
		_expect("存在するファイルは見つかる(%s)" % n, shot.run_with_path("test -f $SHOT", weird.path_join(n)), 0)
	_expect("存在しないファイルは見つからない", shot.run_with_path("test -f $SHOT", weird.path_join("nothing.png")) != 0, true)
	_expect("パスの中の `…` は、実行されない", FileAccess.file_exists(marker), false)
	# JP: 文字列そのものが、そのまま渡る(ファイルに作れない、バックスラッシュ・複数の特殊文字も)
	var tricky := "/x y/a\\b `c` $d \"e\" 'f'.png"
	var out := "/tmp/dfosc_screenshot_check_out.txt"
	shot.run_with_path("printf %s $SHOT > " + out, tricky)
	_expect("パスの文字列が、そのまま渡る(バックスラッシュ・`・$・\"・' ・スペース)", FileAccess.get_file_as_string(out), tricky)
	DirAccess.remove_absolute(out)

	print("[保存先の既定]")
	shot.dir_override = ""
	var dir: String = shot.screenshot_dir()
	_expect("既定の保存先に、ゲーム名のフォルダが付く", dir.ends_with(str(ProjectSettings.get_setting("application/config/name"))) or dir.ends_with("screenshots"), true)
	shot.dir_override = _tmp


func _with_files(shot, date: Dictionary, names: Array) -> String:
	for n in names:
		var f := FileAccess.open(_tmp.path_join(n), FileAccess.WRITE)
		f.store_string("x")
	return shot.next_path(_tmp, {"year": 2026, "month": 11, "day": 22}).get_file()


func _today() -> String:
	var d := Time.get_date_dict_from_system()
	return "%04d%02d%02d" % [int(d["year"]), int(d["month"]), int(d["day"])]


func _clean(dir: String) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		_clean(dir.path_join(d))
		DirAccess.remove_absolute(dir.path_join(d))
	DirAccess.remove_absolute(dir)


func _expect(label: String, got, want) -> void:
	var ok: bool = got == want
	if not ok:
		_failed += 1
	print("%s %s%s" % ["OK " if ok else "NG ", label, "" if ok else "  (got %s, want %s)" % [str(got), str(want)]])
