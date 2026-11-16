extends SceneTree
## JP: 建物の表示・非表示の描画の確認(画面つきで動かす。headless では描画できない)。
##
##   DISPLAY=:0 godot4 --path . --script res://tools/checks/hide_building_render_check.gd --resolution 800x500
##
## user:// に PNG を出す: hide_1.png(非表示の前)、hide_2.png(非表示にしたあと。通常の表示)、hide_3.png(非表示の選択モード。青い箱・照準・枠)。
## 利用者の home.cfg の建物(地形の建物)を対象にする。保存先は一時ファイル(利用者の hidden_buildings.cfg は触らない)。

const Hidden = preload("res://scripts/hidden_buildings.gd")
const Collision = preload("res://scripts/colony_collision.gd")
const TMP := "user://__hide_render.cfg"


func _initialize() -> void:
	_run.call_deferred()


func _save(name: String) -> void:
	await process_frame
	await process_frame
	root.get_texture().get_image().save_png("user://" + name)
	print("保存: user://%s" % name)


func _run() -> void:
	Hidden.path = TMP
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP))
	var router: Node = root.get_node("SceneRouter")
	var startup: Dictionary = router.home_startup_values()
	if router.home().is_empty():
		print("home.cfg が無いので何もしない")
		quit(0)
		return
	var scene: Node = load("res://scenes/colony.tscn").instantiate()
	root.add_child(scene)
	for i in 8:
		await process_frame
	var props: Node = scene.get_node("ColonyProps")
	var ci := -1
	for i in props.collider_rows.size():
		var r: Array = props.collider_rows[i]
		if str(r[0]) == str(startup.terrain) and int(r[1]) == int(startup.building):
			ci = i
	var c: PackedFloat32Array = props.pick_colliders
	var o := ci * Collision.STRIDE
	var base := Vector3(c[o], c[o + 1], c[o + 2])
	var up := Vector3(c[o + 3], c[o + 4], c[o + 5])
	var ax := Vector3(c[o + 6], c[o + 7], c[o + 8])
	var cam := Camera3D.new()
	scene.add_child(cam)
	var target := base + up * (c[o + 11] * 0.5)
	cam.global_position = target + up * 80.0 + ax.cross(up) * 120.0
	cam.look_at(target, up)
	cam.current = true
	await _save("hide_1.png")
	props.toggle_hidden(ci)
	await _save("hide_2.png")
	scene.toggle_hide_select()
	await _save("hide_3.png")
	scene.toggle_hide_select()
	props.show_all_hidden()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP))
	quit(0)
