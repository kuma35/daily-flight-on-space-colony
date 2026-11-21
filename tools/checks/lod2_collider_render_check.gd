extends SceneTree
## JP: LOD2 の衝突判定の分割の、描画の確認(画面つきで動かす。headless では描画できない)。
##
##   DISPLAY=:0 godot4 --path . --script res://tools/checks/lod2_collider_render_check.gd --resolution 800x500
##
## user:// に PNG を出す: lod2_collider_1.png(分割の前。LOD2 の建物)、lod2_collider_2.png(衝突判定を選ぶモードで分割したあと(段で分割)。緑の箱 = 判定の箱)、lod2_collider_3.png(内接長方形)、lod2_collider_4.png(輪郭の凸多角柱)。
## 屋根の高さのばらつきが最も大きい LOD2 の建物(基壇 + 塔に近いもの)を、自動で選ぶ。保存先は一時ファイル(利用者の lod2_colliders.cfg は触らない)。

const Cfg = preload("res://scripts/lod2_colliders.gd")
const Collision = preload("res://scripts/colony_collision.gd")
const Lod2Collider = preload("res://scripts/lod2_collider.gd")
const TMP := "user://__lod2_collider_render.cfg"


func _initialize() -> void:
	_run.call_deferred()


func _input_action(name: StringName) -> InputEventAction:
	var e := InputEventAction.new()
	e.action = name
	e.pressed = true
	return e


func _save(name: String) -> void:
	await process_frame
	await process_frame
	root.get_texture().get_image().save_png("user://" + name)
	print("保存: user://%s" % name)


func _run() -> void:
	Cfg.path = TMP
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP))
	root.get_node("UiState").cfg_path = "user://ui_check.cfg"
	var scene: Node = load("res://scenes/colony.tscn").instantiate()
	root.add_child(scene)
	for i in 8:
		await process_frame
	var props: Node = scene.get_node("ColonyProps")
	var ci := -1
	var best := 0.0
	for k in props._lod2_holder.keys():
		if not props.can_split(k):
			continue
		var boxes: Array = Lod2Collider.split(props._lod2_triangles(k))
		var lo := INF
		var hi := 0.0
		for b: Array in boxes:
			lo = minf(lo, b[4])
			hi = maxf(hi, b[4])
		if boxes.size() > 0 and hi - lo > best:
			best = hi - lo
			ci = k
	if ci < 0:
		print("LOD2 の建物が無いので何もしない")
		quit(0)
		return
	print("選んだ建物: %s の %d 番(屋根の高さの差 %.1f m)" % [props.collider_rows[ci][0], int(props.collider_rows[ci][1]), best])
	var c: PackedFloat32Array = props.pick_colliders
	var o := ci * Collision.STRIDE
	var base := Vector3(c[o], c[o + 1], c[o + 2])
	var up := Vector3(c[o + 3], c[o + 4], c[o + 5])
	var ax := Vector3(c[o + 6], c[o + 7], c[o + 8])
	var cam := Camera3D.new()
	scene.add_child(cam)
	var target := base + up * (c[o + 11] * 0.4)
	cam.global_position = target + up * 60.0 + ax.cross(up) * 140.0 + ax * 60.0
	cam.look_at(target, up)
	cam.current = true
	await _save("lod2_collider_1.png")
	scene.toggle_collider_select()
	scene.home_picker._hit = ci
	scene.home_picker._pick()
	var info: Dictionary = props.split_info(ci)
	print("分割(段): 箱 %d 個" % info.boxes.size())
	await _save("lod2_collider_2.png")
	# フットプリント方式(U / I)。底面が斜めの建物で、緑・橙の箱が底面に合うことを見る
	scene.home_picker._adjust_collider(_input_action(&"home_yaw_right"))
	var fp: Dictionary = props.split_info(ci)
	print("分割(フットプリント): 箱 %d 個、被覆率 %.0f %%" % [fp.boxes.size(), float(fp.get("coverage", 0.0)) * 100.0])
	await _save("lod2_collider_3.png")
	# 輪郭方式(凸多角柱)。押し出した形が、底面に合うことを見る
	scene.home_picker._adjust_collider(_input_action(&"home_yaw_right"))
	var ol: Dictionary = props.split_info(ci)
	print("分割(輪郭): 部品 %d 個、被覆率 %.0f %%" % [ol.boxes.size(), float(ol.get("coverage", 0.0)) * 100.0])
	await _save("lod2_collider_4.png")
	scene.toggle_collider_select()
	props.reset_all_splits()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP))
	quit(0)
