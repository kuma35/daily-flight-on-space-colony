extends SceneTree
## JP: スクリーンショット(scripts/screenshot.gd)の、描画して実際の画像を撮る検査。**描画が要る(headless では動かない)**。
##
##   DISPLAY=:0 godot4 --path . --script res://tools/checks/screenshot_render_check.gd --resolution 800x500
##
## 屋内の場面(操作説明・メッセージの枠が出る)を、F12(そのまま)と Alt+F12(表示を消して)で撮り、次を確かめる:
##  1. PNG ができ、画面と同じ大きさ。連番が 1・2
##  2. 消した画像は、そのままの画像と、上部(操作説明の枠のある所)が違う。表示は元に戻る
## 保存先は、検査用に、user:// の下へ差し替える(利用者の Pictures フォルダには書かない)。

var _failed := 0
var _frames := 0
var _tmp := ""


func _initialize() -> void:
	_tmp = ProjectSettings.globalize_path("user://screenshot_render_check")
	if DirAccess.dir_exists_absolute(_tmp):
		for f in DirAccess.get_files_at(_tmp):
			DirAccess.remove_absolute(_tmp.path_join(f))
	root.get_node("UiState").cfg_path = "user://ui_check.cfg"       # 利用者の ui.cfg を書き換えない
	change_scene_to_file("res://scenes/main.tscn")


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames == 60:
		_run()
	return false


func _run() -> void:
	var shot = root.get_node("Screenshot")
	shot.dir_override = _tmp
	shot.clipboard_enabled = false
	var plain: String = await shot.take(false)
	var clean: String = await shot.take(true)
	_expect("そのままの画像が保存された", plain != "" and FileAccess.file_exists(plain), true)
	_expect("消した画像が保存された", clean != "" and FileAccess.file_exists(clean), true)
	_expect("連番は 1 と 2", plain.get_file().ends_with("-1.png") and clean.get_file().ends_with("-2.png"), true)
	if plain != "" and clean != "":
		var a := Image.load_from_file(plain)
		var b := Image.load_from_file(clean)
		var size := root.get_visible_rect().size
		_expect("画面と同じ大きさ(%s)" % str(size), Vector2(a.get_size()) == size and Vector2(b.get_size()) == size, true)
		var diff := 0
		for y in mini(120, a.get_height()):
			for x in a.get_width():
				if a.get_pixel(x, y) != b.get_pixel(x, y):
					diff += 1
		_expect("上部(操作説明の枠)が、消した画像では違う(違う画素 %d)" % diff, diff > 200, true)
	var help := get_nodes_in_group("help_ui")
	_expect("撮ったあと、操作説明は元どおり表示される", help.size() > 0 and help[0].visible, true)
	print("スクリーンショットの描画チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)


func _expect(label: String, got, want) -> void:
	var ok: bool = got == want
	if not ok:
		_failed += 1
	print("%s %s%s" % ["OK " if ok else "NG ", label, "" if ok else "  (got %s, want %s)" % [str(got), str(want)]])
