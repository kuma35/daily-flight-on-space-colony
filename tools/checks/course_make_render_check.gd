extends SceneTree
## JP: コース作成モードの描画の確認(画面つきで動かす。headless では描画できない)。
##
##   DISPLAY=:0 godot4 --path . --script res://tools/checks/course_make_render_check.gd --resolution 960x540
##
## user:// に PNG を出す: course_make_1.png(モードの中。照準・狙った地点の円盤と柱・置く予定のリング・すでにあるコースの青い印と番号)。
## 利用者の course.json は触らない(印は、メモリ上のコースを注入して出す。ファイルは書かない)。地形(`user://terrain`)が無ければ何もしない。


func _initialize() -> void:
	_run.call_deferred()


func _save(name: String) -> void:
	await process_frame
	await process_frame
	await process_frame
	root.get_texture().get_image().save_png("user://" + name)
	print("保存: user://%s" % name)


func _run() -> void:
	var scene: Node = load("res://scenes/colony.tscn").instantiate()
	root.add_child(scene)
	for i in 8:
		await process_frame
	var phys: Node = root.get_node("ColonyPhysics")
	var terrain = phys.terrain
	if terrain == null or terrain.fields.is_empty():
		print("地形が無いので何もしない")
		quit(0)
		return
	var f = terrain.fields[0]
	var maker: Node = scene.course_maker
	maker.library_base = "user://__course_render_no_library"                  # ライブラリは無い扱い(書かない)
	maker.set_active(true)
	var d: Dictionary = maker.data()[f.dir]
	for i in 4:                                                                  # メモリ上のコース(ファイルには書かない)
		d["rings"].append({"angle_deg": -3.0 + i * 1.0, "axial_m": -400.0 + i * 450.0, "agl_m": 140.0 + 20.0 * i, "heading_deg": 20.0 * i, "pitch_deg": 5.0 * i})
	d["balloons"].append({"angle_deg": 1.5, "axial_m": 600.0, "agl_m": 100.0})
	d["balloons"].append({"angle_deg": -1.0, "axial_m": 900.0, "agl_m": 160.0})
	maker._rebuild_markers()
	# 視点: セクタの中心の上空 380 m。やや下向きに +x を見る
	var angle: float = f.center_deg()
	var pos: Vector3 = phys.surface_position(angle, -900.0, phys.altitude_at(phys.surface_position(angle, -900.0, 0.0)) + 380.0 + terrain.surface_altitude(angle, -900.0))
	var up: Vector3 = phys.up_at(pos)
	var cam := Camera3D.new()
	scene.add_child(cam)
	cam.global_transform = Transform3D(Basis.looking_at((Vector3.RIGHT * 1.0 - up * 0.18).normalized(), up), pos)
	cam.far = 6000.0
	cam.current = true
	maker._body_fn = func() -> Node: return cam                                  # ビークルの高度 = 視点の高度(380 m)
	maker._update_hit()
	maker._show_info()
	await _save("course_make_1.png")
	maker.set_kind(maker.KIND_BALLOON)
	await _save("course_make_2.png")
	# 選ぶ: 2 番のリングを狙って選ぶ(黄 = 狙い、赤 = 選択、矢印 = くぐる向き)
	maker.set_kind(maker.KIND_RING)
	maker.set_edit(true)
	var target: Vector3 = maker._refs[1]["pos"]
	cam.global_transform = Transform3D(Basis.looking_at((target - pos).normalized(), up), pos)
	maker._update_hit()
	maker.place()
	await _save("course_make_3.png")
	maker.set_active(false)
	quit(0)
