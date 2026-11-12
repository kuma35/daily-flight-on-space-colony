extends SceneTree
## JP: 対戦モード(敵機。f16_scene.gd の接続と、外観の差し替え)を確かめる(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/versus_check.gd
##
## 確かめること:
##  1. 対戦モードで、陸のセクタごとに敵機が 1 機。HUD に ENEMY 0/3。通常飛行では敵機は無い
##  2. 外観: ファイルが無ければ自作のジェット機(読めなかったことが分かる)。ファイルがあれば読み、全長 15.06 m に合う
##  3. 敵機は標的(自機のガンで当たる)で、動いていて、壊れた敵機は消えて ENEMY(撃墜数)が増える
##  4. 敵機の弾で、自機のダメージが増える
##  5. 差し替え: 別のファイルを指定すると、そのモデルが使われる(コードは変えない)

const Visual = preload("res://scripts/aircraft_visual.gd")
const DT := 1.0 / 60.0
const TEST_GLB := "user://models/__swap_test.glb"     # 差し替えの検査用に、その場で作って消す .glb

var _failed := 0
var physics: Node
var ui: Node


func _process(_delta: float) -> bool:
	physics = root.get_node("ColonyPhysics")
	ui = root.get_node("UiState")
	ui.cfg_path = "user://ui_check.cfg"
	_test_visual()
	_test_scene()
	print("\n対戦モードのチェック: %s" % ("OK" if _failed == 0 else "NG(%d)" % _failed))
	quit(_failed)
	return true


func _expect(label: String, got, want) -> void:
	var ok: bool = got == want
	print("  %s %s  (%s)" % ["OK" if ok else "NG", label, str(got)])
	if not ok:
		_failed += 1


func _make_scene(model_path: String) -> Node3D:
	var scene: Node3D = load("res://scenes/f16.tscn").instantiate()
	scene.use_dev_cfg = false
	scene.get_node("ColonyShell").terrain_dir = "user://terrain/__none__"
	scene.enemy_model_path = model_path
	root.add_child(scene)
	return scene


func _free_scene(scene: Node3D) -> void:
	root.remove_child(scene)
	scene.free()


func _test_visual() -> void:
	print("-- 外観(差し替え)--")
	var made: Dictionary = Visual.create("user://models/__none__.glb")
	_expect("ファイルが無ければ自作のジェット機", made["loaded"], false)
	_expect("自作のモデルも、子のメッシュを持つ", made["node"].get_child_count() > 0, true)
	var jb: AABB = Visual._bounds(made["node"], Transform3D.IDENTITY)
	_expect("自作: 全長(Z)を 15.06 m に合わせる", absf(jb.size.z - Visual.TARGET_LENGTH) < 0.05, true)
	_expect("自作: 中心が原点", jb.get_center().length() < 0.2, true)
	_expect("自作: 翼幅が F-16 程度(8〜11 m)", jb.size.x > 8.0 and jb.size.x < 11.0, true)
	_expect("自作: 脚を外してある(高さ 5.5 m 未満。脚つきは約 6.4 m)", jb.size.y < 5.5, true)
	_expect("自作: 部品は 10 個(脚 6 個と目印 2 個を外した)", made["node"].get_child(0).get_child_count(), 10)
	var dup: Node3D = made["node"].duplicate()
	_expect("自作: 複製しても形が残る", dup.get_child(0).get_child_count(), made["node"].get_child(0).get_child_count())
	dup.free()
	made["node"].free()
	# JP: 差し替えの経路(.glb を読んで大きさを合わせる)。モデルのファイルは同梱しないので、検査用の .glb をここで作る
	var test_glb := _write_test_glb()
	var m: Dictionary = Visual.create(test_glb)
	_expect("ファイルがあれば読める", m["loaded"], true)
	var box: AABB = Visual._bounds(m["node"], Transform3D.IDENTITY)
	_expect("全長(Z)を 15.06 m に合わせる(元は 4 m)", absf(box.size.z - Visual.TARGET_LENGTH) < 0.05, true)
	_expect("中心が原点(元は外れた位置)", box.get_center().length() < 0.2, true)
	m["node"].free()


## 検査用の .glb(全長 4 m の箱。原点から外した位置)を user://models/ に書いて、パスを返す。
func _write_test_glb() -> String:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://models"))
	var holder := Node3D.new()
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(2.0, 1.0, 4.0)
	mi.mesh = bm
	mi.position = Vector3(3.0, 1.0, -5.0)
	holder.add_child(mi)
	mi.owner = holder
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	doc.append_from_scene(holder, state)
	doc.write_to_filesystem(state, TEST_GLB)
	holder.free()
	return TEST_GLB


func _test_scene() -> void:
	print("-- 場面 --")
	ui.game_mode = 0
	var scene := _make_scene("user://models/__none__.glb")
	_expect("通常飛行: 敵機は無い", scene._enemies.size(), 0)
	_free_scene(scene)

	ui.game_mode = 3
	scene = _make_scene("user://models/__none__.glb")
	_expect("対戦: 陸のセクタごとに敵機 1 機(3 機)", scene._enemies.size(), 3)
	_expect("標的にも 3 つ", scene.weapons.targets.size(), 3)
	_expect("外観は自作のジェット機(ファイルを指定していないため)", scene.enemy_model_loaded, false)
	scene._update_view()
	_expect("HUD: ENEMY 0/3", scene.hud.extra_lines[1], "ENEMY 0/3")
	scene._physics_process(DT)
	scene._update_view()
	_expect("対戦では、一番近い敵機を自動で選ぶ(TD ボックス)", [scene.weapons.selected >= 0, scene.hud.td_on], [true, true])
	_expect("ほかの敵機は、HUD の目印で場所が分かる(選んだ 1 機を除く 2 つ)", scene.hud.marker_deg.size(), 2)
	var p0: Vector3 = scene._enemies[0].flight.pos
	for k in 120:
		scene._physics_process(DT)
	_expect("敵機は動いている(2 秒で 100 m 以上)", scene._enemies[0].flight.pos.distance_to(p0) > 100.0, true)
	scene._update_enemy_visuals()
	_expect("外観のノードが敵機の位置の近くにある(最後の物理ステップからの外挿ぶん。0.1 s で 100 m 以内)", scene._enemies[0].visual.transform.origin.distance_to(scene._enemies[0].flight.pos) < 100.0, true)
	# 外挿: 最後のステップを 4 物理フレーム前にずらすと、外観は、位置より先(速度 × (3 + fraction)/60 s)にある
	var e0 = scene._enemies[0]
	e0.last_step_frame = Engine.get_physics_frames() - 4
	scene._update_enemy_visuals()
	var ahead: float = e0.visual.transform.origin.distance_to(e0.flight.pos)
	var tau := (3.0 + clampf(Engine.get_physics_interpolation_fraction(), 0.0, 1.0)) / float(Engine.physics_ticks_per_second)
	_expect("外挿で、外観が位置より先にある(速度 × 約 0.05 s)", absf(ahead - e0.flight.vel.length() * tau) < 2.0, true)
	# 自機のガンで壊れる(標的の耐久を 0 にする)
	scene.weapons.targets[1]["health"] = 0.0
	scene.weapons.targets[1]["alive"] = false
	scene._physics_process(DT)
	_expect("壊れた敵機は消える", [scene._enemies[1].alive, scene._enemies[1].visual.visible], [false, false])
	scene._update_view()
	_expect("HUD: ENEMY 1/3", scene.hud.extra_lines[1], "ENEMY 1/3")
	# 敵機の弾: 自機を敵機 0 の前方 600 m に置いて、数秒飛ぶ。ダメージが増える
	scene.reset_to_start()
	var e = scene._enemies[0]
	e.grace = 0.0                                # 出現の猶予なし(猶予は enemy_check で確かめる)
	var nose: Vector3 = e.flight.to_world(Vector3.RIGHT, e.flight.basis)
	scene.flight.pos = e.flight.pos + nose * 700.0
	scene.flight.vel = e.flight.vel
	var dmg0: float = scene.damage
	for k in 60 * 8:
		scene.flight.pos = e.flight.pos + e.flight.to_world(Vector3.RIGHT, e.flight.basis) * 700.0    # 自機を、敵機の前方に保つ
		scene.flight.vel = e.flight.vel
		scene._physics_process(DT)
		if scene.flight.crashed:
			break
	print("    8 秒で自機のダメージ %.1f %%、敵機の状態 %s" % [scene.damage, e.state])
	_expect("敵機の弾で、自機のダメージが増える", scene.damage > dmg0, true)
	_expect("敵機は自機を追っている", e.state, 1)
	_free_scene(scene)

	# 差し替え: 別のファイルを指定すると、そのモデルが使われる
	scene = _make_scene(TEST_GLB)
	_expect("別のファイルを指定すると、そのモデルが使われる", scene.enemy_model_loaded, true)
	_free_scene(scene)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TEST_GLB))
	ui.game_mode = 0
