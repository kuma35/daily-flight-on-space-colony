extends SceneTree
## JP: ホームの選択モード(メニューの「ホームを選ぶ」。屋外で建物を選び、屋内で試して、決定・取消・初期値に戻す)の検査(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/home_select_check.gd
##
##  1. `segment_hit_nearest`: 重なった 2 つの箱のうち、線分の始点に近いほうを返す。当たらなければ -1
##  2. `home.cfg` の読み書き: 書いて読むと同じ値。level の床の高さ・部屋の高さの計算とクランプ。空の値は「ホーム無し」
##  3. `SceneRouter` の流れ(`home.cfg` は一時ファイルに差し替える): 試行 → 向き・床の変更 → 取消(ファイルは変わらない)→ 再度試行 → 決定(ファイルが変わる)
##     → 起動時の値へ戻す(ファイルが戻る)
##  4. `ColonyProps.collider_rows` が `colliders` と同じ数で、地形の建物の位置が、表の行と合っている。真上から線分を落とすと、その建物が選べる
## 地形のデータ(`user://terrain/<名前>`)と `home.cfg` が無いときは、3・4 の地形が要る部分を飛ばす。

const HomeLocation = preload("res://scripts/home_location.gd")
const Collision = preload("res://scripts/colony_collision.gd")
const BuildingsScript = preload("res://scripts/terrain_buildings.gd")

const TMP_CFG := "user://__home_select_check.cfg"

var _failed := 0


func _expect(label: String, got, want) -> void:
	var ok: bool = got == want
	if not ok:
		_failed += 1
	print("%s %s%s" % ["OK " if ok else "NG ", label, "" if ok else "  (got %s, want %s)" % [str(got), str(want)]])


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var phys: Node = root.get_node("ColonyPhysics")
	var router: Node = root.get_node("SceneRouter")
	_check_nearest()
	var saved_cfg: String = HomeLocation.cfg_path
	var startup: Dictionary = router.home_startup_values()                  # 利用者の home.cfg(ファイルが無ければ空)
	_check_cfg_roundtrip()
	if startup.is_empty() or str(startup.get("terrain", "")) == "" or router.home().is_empty():
		print("[設定あり] 利用者の home.cfg(または地形のデータ)が無いので、地形が要る検査は飛ばす")
		_finish(saved_cfg)
		return
	_check_level(phys, startup)
	_check_router_flow(router, startup)
	await _check_collider_rows(phys, startup)
	await _check_indoor_preview(router, startup)
	_finish(saved_cfg)


func _finish(saved_cfg: String) -> void:
	HomeLocation.cfg_path = saved_cfg
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP_CFG))
	print("ホーム選択チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)


func _check_nearest() -> void:
	print("\n[1] segment_hit_nearest")
	var c := PackedFloat32Array()
	var up := Vector3.UP
	var right := Vector3.RIGHT
	Collision.append_building(c, Vector3(0, 0, 0), up, right, 20.0, 20.0, 50.0)       # 0 番: 手前(原点)
	Collision.append_building(c, Vector3(0, 0, 100), up, right, 20.0, 20.0, 50.0)     # 1 番: 奥(z = 100)
	var r: Array = Collision.segment_hit_nearest(c, Vector3(0, 10, -200), Vector3(0, 10, 300))
	_expect("手前から見ると、手前の箱(0 番)", r[0], 0)
	r = Collision.segment_hit_nearest(c, Vector3(0, 10, 300), Vector3(0, 10, -200))
	_expect("奥から見ると、奥の箱(1 番)", r[0], 1)
	r = Collision.segment_hit_nearest(c, Vector3(0, 10, -200), Vector3(0, 10, -100))
	_expect("届かなければ -1", r[0], -1)
	_expect("segment_hit(従来)も同じ箱に当たる", Collision.segment_hit(c, Vector3(0, 10, -200), Vector3(0, 10, 300)), 0)


func _check_cfg_roundtrip() -> void:
	print("\n[2] home.cfg の読み書き")
	HomeLocation.cfg_path = TMP_CFG
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP_CFG))
	var v := {"terrain": "x", "building": 7, "window_yaw_deg": 30.0, "floor_mode": "level", "window_below_roof_m": 2.0, "floor_m": 12.0}
	_expect("書ける", HomeLocation.save_values(v), true)
	_expect("読むと、同じ値", HomeLocation.read_values(), v)
	HomeLocation.save_values({"terrain": "x", "building": 7, "floor_mode": "top"})
	_expect("level 以外は floor_m を書かない(読むと 0)", HomeLocation.read_values().floor_m, 0.0)
	HomeLocation.save_values({})
	_expect("空の値は、ホーム無し(home_from_values が空)", HomeLocation.home_from_values(root.get_node("ColonyPhysics"), HomeLocation.read_values()).is_empty(), true)
	_expect("max_floor_m: 高さ 50 m なら 46.9 m(部屋の高さ 2.9 m 以上が残る)", snappedf(HomeLocation.max_floor_m(50.0), 0.01), 46.9)
	_expect("max_floor_m: 低い建物(3 m)は負(部屋が作れない)", HomeLocation.max_floor_m(3.0) < 0.0, true)


func _check_level(phys: Node, startup: Dictionary) -> void:
	print("\n[2b] level の床・部屋の高さ(建物 %s の %d 番)" % [startup.terrain, startup.building])
	HomeLocation.cfg_path = TMP_CFG
	var base := startup.duplicate()
	base["floor_mode"] = "level"
	base["floor_m"] = 0.0
	var h0: Dictionary = HomeLocation.home_from_values(phys, base)
	_expect("level 0 m: 作れる", h0.is_empty(), false)
	var height: float = h0.height
	_expect("level 0 m: 床は建物の底(floor_offset = 0)", h0.floor_offset, 0.0)
	_expect("level 0 m: 部屋の高さ = min(建物の高さ − 0.2, 10)", snappedf(h0.room_height, 0.001), snappedf(minf(height - 0.2, 10.0), 0.001))
	base["floor_m"] = 1000.0
	var h1: Dictionary = HomeLocation.home_from_values(phys, base)
	_expect("level 1000 m: 上限(max_floor_m)にクランプ", snappedf(h1.floor_offset, 0.001), snappedf(HomeLocation.max_floor_m(height), 0.001))
	_expect("level 1000 m: 部屋の高さは、窓の上端 + 余裕(2.9 m)以上", h1.room_height >= 2.9 - 0.001, true)
	base["floor_m"] = -5.0
	_expect("level -5 m: 0 にクランプ", HomeLocation.home_from_values(phys, base).floor_offset, 0.0)


func _check_router_flow(router: Node, startup: Dictionary) -> void:
	print("\n[3] 試行・決定・取消・起動時に戻す")
	HomeLocation.cfg_path = TMP_CFG
	HomeLocation.save_values(startup)                        # 一時ファイルに、起動時の値を書く
	var before := FileAccess.get_file_as_string(TMP_CFG)
	router._home_loaded = false                              # (検査用)一時ファイルから読み直す
	var home0: Dictionary = router.home()
	var row := int(startup.building) + 1                     # 別の建物(隣の行)を試す。地形の外に出ないよう、無ければ 1 つ前
	var table = BuildingsScript.new()
	var terrain_dir: String = HomeLocation.terrain_base.path_join(str(startup.terrain))
	var field = HomeLocation.FieldScript.new()
	field.load(terrain_dir)
	table.load(terrain_dir, field.meta)
	if row >= table.count():
		row = int(startup.building) - 1
	_expect("試行を始められる", router.begin_preview(str(startup.terrain), row), true)
	_expect("試行中は home() が試行の建物", router.home().index, row)
	_expect("試行の初期値は、最上階か level", router.home().floor_mode in ["top", "level"], true)
	var h1: Dictionary = router.preview_adjust(15.0, 0.0)
	_expect("向き +15°", h1.yaw_offset_deg, 15.0)
	var f0: float = h1.floor_offset
	var h2: Dictionary = router.preview_adjust(0.0, -3.0)
	_expect("床 −3 m(level へ)", h2.floor_mode, "level")
	_expect("床が下がる(0 にクランプされることがある)", snappedf(h2.floor_offset, 0.001), snappedf(maxf(f0 - 3.0, 0.0), 0.001))
	var h3: Dictionary = router.preview_adjust(0.0, 3.0)
	_expect("床 +3 m", snappedf(h3.floor_offset, 0.001) >= snappedf(h2.floor_offset, 0.001), true)
	router.cancel_preview()
	_expect("取消: 試行は終わる", router.previewing, false)
	_expect("取消: ファイルは変わらない", FileAccess.get_file_as_string(TMP_CFG), before)
	_expect("取消: 元のホームに戻る", router.home().index, home0.index)
	router.begin_preview(str(startup.terrain), row)
	router.preview_adjust(-30.0, 0.0)
	_expect("決定できる", router.commit_preview(), true)
	_expect("決定: ファイルが変わる", FileAccess.get_file_as_string(TMP_CFG) != before, true)
	_expect("決定: 建物の番号が保存される", HomeLocation.read_values().building, row)
	_expect("決定: 向きが保存される", HomeLocation.read_values().window_yaw_deg, -30.0)
	_expect("決定: home() が新しい建物", router.home().index, row)
	_expect("起動時の値は変わらない", router.home_startup_values().building, startup.building)
	_expect("起動時の値へ戻せる", router.reset_home_to_startup(), true)
	_expect("戻す: ファイルの建物の番号が、起動時と同じ", HomeLocation.read_values().building, startup.building)
	_expect("戻す: home() が起動時の建物", router.home().index, startup.building)


func _check_collider_rows(phys: Node, startup: Dictionary) -> void:
	print("\n[4] collider_rows(建物の出どころ)と、真上からの選択")
	HomeLocation.cfg_path = TMP_CFG
	var scene: Node = load("res://scenes/colony.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	await process_frame
	var props: Node = scene.get_node("ColonyProps")
	var n: int = props.colliders.size() / Collision.STRIDE
	_expect("collider_rows の数 = 建物の数(%d)" % n, props.collider_rows.size(), n)
	var picked := -1
	var mismatched := 0
	var hit_fail := 0
	var tried := 0
	var tables := {}
	for i in n:
		var info: Array = props.collider_rows[i]
		if int(info[1]) < 0 or props._extra_of.has(i):
			continue                                     # 家・住宅地、LOD2 の衝突判定を分割した枠(末尾に足した別の箱。位置は、建物の底の中心でない)は、飛ばす
		var land := str(info[0])
		if not tables.has(land):
			var t = BuildingsScript.new()
			var dir: String = HomeLocation.terrain_base.path_join(land)
			var fld = HomeLocation.FieldScript.new()
			fld.load(dir)
			t.load(dir, fld.meta)
			tables[land] = t
		var tbl = tables[land]
		var o := i * Collision.STRIDE
		if absf(props.pick_colliders[o] - tbl.data[int(info[1]) * BuildingsScript.STRIDE]) > 0.01:    # 底の中心の x(軸方向) = 表の a
			mismatched += 1
		if i % 97 == 0:                                                                          # 全部は重いので間引く
			tried += 1
			var base := Vector3(props.pick_colliders[o], props.pick_colliders[o + 1], props.pick_colliders[o + 2])
			var up := Vector3(props.pick_colliders[o + 3], props.pick_colliders[o + 4], props.pick_colliders[o + 5])
			var top: Vector3 = base + up * (props.pick_colliders[o + 11] + 20.0)
			var r: Array = Collision.segment_hit_nearest(props.pick_colliders, top, base + up * 1.0)
			if int(r[0]) < 0:
				hit_fail += 1
	_expect("collider_rows の行と、表の軸方向の位置が合う(ずれ 0 件)", mismatched, 0)
	_expect("真上から落とした線が、建物に当たる(%d 棟を試した。外れ 0 件)" % tried, hit_fail, 0)
	# 位置の控えと復元(試行の取消で、選ぶ直前の屋外へ戻る)
	var pose: Dictionary = scene.capture_pose()
	var v0: Transform3D = scene.vehicle.global_transform
	scene.vehicle.global_transform = Transform3D(Basis.IDENTITY, Vector3(1.0, 2.0, 3.0))
	scene.vehicle.camera_rig.rotation.y = 1.0
	scene.restore_pose(pose)
	_expect("capture_pose/restore_pose: ビークルの位置が戻る", (scene.vehicle.global_transform.origin - v0.origin).length() < 0.01, true)
	_expect("capture_pose/restore_pose: 視点の向きが戻る", absf(scene.vehicle.camera_rig.rotation.y - pose.vehicle_look[0]) < 1e-4, true)
	_expect("capture_pose/restore_pose: 乗っている状態が戻る", scene.riding, pose.riding)
	scene.queue_free()
	await process_frame


func _action(name: StringName) -> InputEventAction:
	var e := InputEventAction.new()
	e.action = name
	e.pressed = true
	return e


func _check_indoor_preview(router: Node, startup: Dictionary) -> void:
	print("\n[5] 屋内の試行(部屋の作り直しなしで、向き・床を変える)")
	HomeLocation.cfg_path = TMP_CFG
	HomeLocation.save_values(startup)
	var before := FileAccess.get_file_as_string(TMP_CFG)
	router._home_loaded = false
	var row := int(startup.building)
	_expect("試行を始められる(今のホームの建物)", router.begin_preview(str(startup.terrain), row), true)
	var scene: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	for i in 6:
		await process_frame
	var world: Node3D = scene.get_node_or_null("Room/World")
	_expect("窓の外の World がある", world != null, true)
	_expect("試行の案内の文字がある", scene._preview_label != null, true)
	await physics_frame
	await physics_frame
	var q := PhysicsRayQueryParameters3D.create(Vector3(0, 1.8, 2.0), Vector3(0, 1.8, 9.0))
	var hit: Dictionary = (scene as Node3D).get_world_3d().direct_space_state.intersect_ray(q)
	_expect("窓の開口(見えない板)で、ロボット・カメラが窓の外へ出られない", hit.is_empty(), false)
	var yaw0: float = scene.home.yaw_offset_deg                       # 試行の初期値(今のホームと同じ建物なら、今の向き)
	var t0: Transform3D = world.transform
	scene._preview_input(_action(&"home_yaw_right"))
	_expect("U/O: World の変換が変わる", world.transform != t0, true)
	_expect("U/O: 向きが +15°", scene.home.yaw_offset_deg, wrapf(yaw0 + 15.0, -180.0, 180.0))
	var wall: Node3D = scene.get_node("Room/WallNorth")
	var h0: float = wall.position.y
	scene._preview_input(_action(&"home_floor_down"))
	var h1: float = wall.position.y
	scene._preview_input(_action(&"home_floor_up"))
	scene._preview_input(_action(&"home_floor_up"))
	scene._preview_input(_action(&"home_floor_down"))
	var h2: float = wall.position.y
	_expect("N/M を往復すると、部屋の高さが同じに戻る(何度呼んでも壊れない)", snappedf(h2, 0.001), snappedf(scene.home.room_height * 0.5, 0.001))
	_expect("N: 床を下げると、部屋が高くなる(10 m で頭打ち。そのままでもよい)", h1 >= h0 - 0.001, true)
	_expect("試行中、ファイルは変わらない", FileAccess.get_file_as_string(TMP_CFG), before)
	var yaw_k: float = scene.home.yaw_offset_deg
	scene._preview_input(_action(&"home_yaw_right"))
	scene._preview_input(_action(&"bldg_reset"))
	_expect("K: 直前の調節(向き +15°)を戻す", scene.home.yaw_offset_deg, yaw_k)
	scene._preview_input(_action(&"home_confirm"))
	_expect("W: 決定して、試行が終わる", router.previewing, false)
	_expect("W: 向きがファイルに書かれる", HomeLocation.read_values().window_yaw_deg, wrapf(yaw0 + 15.0, -180.0, 180.0))
	scene.queue_free()
	await process_frame
	HomeLocation.save_values(startup)
	router._home_loaded = false
