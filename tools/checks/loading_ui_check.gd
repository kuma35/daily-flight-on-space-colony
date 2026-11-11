extends SceneTree
## JP: 読み込み中の表示(`scene_router.gd` の loading_begin / loading_progress / loading_end)を描いて PNG にする(目で確かめる用)。
## 画面のあるセッションで実行する: `DISPLAY=:0 godot4 --path . --script res://tools/checks/loading_ui_check.gd --resolution 1280x720`
## 保存先: user://loading_ui.png。表示の ON/OFF(3D の描画を止める・戻す)も確かめる。

var _frames := 0


func _initialize() -> void:
	pass


func _process(_delta: float) -> bool:
	_frames += 1
	var router: Node = root.get_node("SceneRouter")
	if _frames == 5:
		router.loading_end()                                  # 起動時の表示が残っていれば消す
		print("3D の描画(表示を消したあと): disable_3d = ", root.disable_3d, "(false が期待)")
		router.loading_begin("読み込み中…")
		print("3D の描画(表示中): disable_3d = ", root.disable_3d, "(true が期待)")
	elif _frames == 8:
		OS.delay_msec(150)
		router.loading_progress("地形の建物(toyohashi): LOD2 の画像を読み込み中 140/234", 0.62)
	elif _frames == 10:
		root.get_texture().get_image().save_png("user://loading_ui.png")
		print("保存: ", ProjectSettings.globalize_path("user://loading_ui.png"))
	elif _frames == 11:
		router.loading_end()
		print("3D の描画(終了後): disable_3d = ", root.disable_3d, "(false が期待)")
		quit()
	return false
