extends SceneTree
## JP: ホームの選択モードの描画の確認(画面つきで動かす。headless では描画できない)。
##
##   DISPLAY=:0 godot4 --path . --script res://tools/checks/home_select_render_check.gd --resolution 800x500
##
## user:// に PNG を出す: home_select_1.png(屋外。照準の建物が枠で強調され、文字が出る)、home_select_2.png(屋内。試行中。窓の向き +90°)。
## 利用者の home.cfg の建物を使う(無ければ何もしない)。home.cfg は書き換えない(試行を決定しない)。

const HomeLocation = preload("res://scripts/home_location.gd")
const Collision = preload("res://scripts/colony_collision.gd")


func _initialize() -> void:
	_run.call_deferred()


func _save(name: String) -> void:
	await process_frame
	await process_frame
	var img := root.get_texture().get_image()
	img.save_png("user://" + name)
	print("保存: user://%s" % name)


func _run() -> void:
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
	var want := -1
	for i in props.collider_rows.size():
		var r: Array = props.collider_rows[i]
		if str(r[0]) == str(startup.terrain) and int(r[1]) == int(startup.building):
			want = i
	var o := want * Collision.STRIDE
	var c: PackedFloat32Array = props.colliders
	var base := Vector3(c[o], c[o + 1], c[o + 2])
	var up := Vector3(c[o + 3], c[o + 4], c[o + 5])
	var ax := Vector3(c[o + 6], c[o + 7], c[o + 8])
	var cam := Camera3D.new()
	scene.add_child(cam)
	var target := base + up * (c[o + 11] * 0.5)
	cam.global_position = target + up * 80.0 + ax.cross(up) * 120.0
	cam.look_at(target, up)
	cam.current = true
	scene.toggle_home_select()
	await _save("home_select_1.png")
	scene.queue_free()
	await process_frame
	router.begin_preview(str(startup.terrain), int(startup.building))
	router.preview_adjust(90.0, 0.0)
	var indoor: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(indoor)
	for i in 10:
		await process_frame
	await _save("home_select_2.png")
	router.cancel_preview()
	quit(0)
