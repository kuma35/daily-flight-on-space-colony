extends SceneTree
## JP: 建物の表示・非表示(メニューの「建物の表示・非表示を選ぶ」。`home_picker.gd` の HIDE モード、`ColonyProps.toggle_hidden`)の検査(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/hide_building_check.gd
##
##  1. `hidden_buildings.gd`: 保存・読み込みの往復、建物の数が違えば無視、空なら節を消す、書式の誤りのあるファイルは上書きしない
##  2. 屋外の場面で、建物を非表示にすると: 判定(`colliders`)に当たらない / 屋根の地面(`BuildingGround`)が拾わない / MultiMesh の instance が見えない /
##     LOD2 のホルダーが非表示。照準の原本(`pick_colliders`)は変わらない。もう一度切り替えると、全部元に戻る
##  3. 記録が保存され、場面を作り直すと、非表示のまま(`colliders` が無効)。全再表示で、記録も空になる。青い目印が出る・消える
## 保存先は一時ファイルに差し替える(利用者の `hidden_buildings.cfg` は触らない)。地形のデータが無いときは、2・3 を飛ばす。

const Hidden = preload("res://scripts/hidden_buildings.gd")
const Collision = preload("res://scripts/colony_collision.gd")

const TMP := "user://__hide_check.cfg"

var _failed := 0


func _expect(label: String, got, want) -> void:
	var ok: bool = got == want
	if not ok:
		_failed += 1
	print("%s %s%s" % ["OK " if ok else "NG ", label, "" if ok else "  (got %s, want %s)" % [str(got), str(want)]])


func _initialize() -> void:
	_run.call_deferred()


func _clean() -> void:
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP))


func _run() -> void:
	Hidden.path = TMP
	_clean()
	_check_file()
	await _check_scene()
	_clean()
	print("建物の表示・非表示チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)


func _check_file() -> void:
	print("\n[1] hidden_buildings.cfg")
	_expect("記録が無ければ空", Hidden.load_rows("a", 10).size(), 0)
	_expect("保存できる", Hidden.save_rows("a", PackedInt32Array([5, 3]), 10), true)
	_expect("読むと、昇順で同じ行", Array(Hidden.load_rows("a", 10)), [3, 5])
	_expect("建物の数が違えば、無視(空)", Hidden.load_rows("a", 11).size(), 0)
	_expect("別の地形の節は、残る", Hidden.save_rows("b", PackedInt32Array([1]), 4) and Hidden.load_rows("a", 10).size() == 2, true)
	_expect("空にすると、その地形の節だけ消える", Hidden.save_rows("a", PackedInt32Array(), 10) and Hidden.load_rows("a", 10).size() == 0 and Hidden.load_rows("b", 4).size() == 1, true)
	var f := FileAccess.open(TMP, FileAccess.WRITE)
	f.store_string("[broken\nx=")
	f.close()
	_expect("書式の誤りのあるファイルは、上書きしない", Hidden.save_rows("a", PackedInt32Array([1]), 4), false)
	_expect("(上書きされていない)", FileAccess.get_file_as_string(TMP), "[broken\nx=")
	_clean()


func _nearest(props: Node, c: PackedFloat32Array, ci: int) -> int:
	var o := ci * Collision.STRIDE
	var base := Vector3(c[o], c[o + 1], c[o + 2])
	var up := Vector3(c[o + 3], c[o + 4], c[o + 5])
	if base.x > 1.0e8:
		base = Vector3(props.pick_colliders[o], props.pick_colliders[o + 1], props.pick_colliders[o + 2])
	var top: Vector3 = base + up * (props.pick_colliders[o + 11] + 20.0)
	return int(Collision.segment_hit_nearest(c, top, base + up * 1.0)[0])


func _new_scene() -> Node:
	var scene: Node = load("res://scenes/colony.tscn").instantiate()
	root.add_child(scene)
	for i in 4:
		await process_frame
	return scene


func _check_scene() -> void:
	print("\n[2] 屋外の場面で、非表示にする")
	var scene: Node = await _new_scene()
	var props: Node = scene.get_node("ColonyProps")
	if props.collider_rows.is_empty() or props._box_ref.is_empty():
		print("地形の建物が無いので、飛ばす")
		scene.queue_free()
		return
	var phys: Node = root.get_node("ColonyPhysics")
	# 真上からの線が、その建物自身に当たる(重なる建物が無い)ものを選ぶ。LOD1 の箱と、LOD2 の建物を 1 棟ずつ
	var box_ci := -1
	var lod2_ci := -1
	for ci in props._box_ref.keys():
		if _nearest(props, props.colliders, ci) != ci:
			continue
		if props._lod2_holder.has(ci):
			if lod2_ci < 0:
				lod2_ci = ci
		elif box_ci < 0:
			box_ci = ci
		if box_ci >= 0 and (lod2_ci >= 0 or props._lod2_holder.is_empty()):
			break
	_expect("(前提)LOD1 の箱の建物が見つかる", box_ci >= 0, true)
	var o := box_ci * Collision.STRIDE
	var base := Vector3(props.colliders[o], props.colliders[o + 1], props.colliders[o + 2])
	var up := Vector3(props.colliders[o + 3], props.colliders[o + 4], props.colliders[o + 5])
	var center := base + up * 1.0
	var roof0: float = phys.buildings.roof_altitude_at(center)
	var ref: Array = props._box_ref[box_ci]
	_expect("非表示の前: 屋根の地面が拾う(高さ > 1 m)", roof0 > 1.0, true)
	_expect("非表示にできる", props.toggle_hidden(box_ci), true)
	_expect("非表示の数 1", props.hidden_count(), 1)
	_expect("判定: 真上からの線が、その建物に当たらない", _nearest(props, props.colliders, box_ci) != box_ci, true)
	_expect("照準の原本(pick_colliders)は、そのまま当たる", int(Collision.segment_hit_nearest(props.pick_colliders, base + up * (props.pick_colliders[o + 11] + 20.0), center)[0]), box_ci)
	_expect("屋根の地面: 拾わない", phys.buildings.roof_altitude_at(center) < roof0 - 1.0, true)
	# (MultiMesh の instance の見た目は、headless(描画なし)では読み戻せない。描画の確認 `hide_building_render_check.gd` で見る)
	_expect("もう一度で、表示に戻る", props.toggle_hidden(box_ci), false)
	_expect("判定が戻る", _nearest(props, props.colliders, box_ci), box_ci)
	_expect("屋根の地面が戻る", absf(phys.buildings.roof_altitude_at(center) - roof0) < 0.01, true)
	if lod2_ci >= 0:
		var holder: Node3D = props._lod2_holder[lod2_ci]
		props.toggle_hidden(lod2_ci)
		_expect("LOD2: 詳細版のホルダーが非表示", holder.visible, false)
		props.toggle_hidden(lod2_ci)
		_expect("LOD2: 戻すと表示", holder.visible, true)
	else:
		print("(LOD2 の建物が無いので、LOD2 は飛ばす)")
	_expect("地形の建物でない(家・住宅地)は、何もしない", props.toggle_hidden(-5), false)

	print("\n[3] 保存・場面の作り直し・全再表示・青い目印")
	props.toggle_hidden(box_ci)
	var land := str(props.collider_rows[box_ci][0])
	var row := int(props.collider_rows[box_ci][1])
	_expect("記録に、その行がある", Array(Hidden.load_rows(land, int(props._land_counts[land]))).has(row), true)
	props.hidden_markers_visible(true)
	_expect("青い目印が出る", props.get_node_or_null("HiddenMarkers") != null, true)
	props.hidden_markers_visible(false)
	await process_frame
	_expect("青い目印が消える", props.get_node_or_null("HiddenMarkers") == null, true)
	scene.queue_free()
	await process_frame
	var scene2: Node = await _new_scene()
	var props2: Node = scene2.get_node("ColonyProps")
	_expect("場面を作り直しても、非表示のまま", props2.is_hidden(box_ci), true)
	_expect("判定が無効(遠くへ動いている)", props2.colliders[box_ci * Collision.STRIDE] > 1.0e8, true)
	_expect("原本は有効(照準で拾える)", props2.pick_colliders[box_ci * Collision.STRIDE] < 1.0e8, true)
	_expect("全再表示で、戻した数を返す", props2.show_all_hidden(), 1)
	_expect("全再表示: 記録も空", Hidden.load_rows(land, int(props2._land_counts[land])).size(), 0)
	_expect("全再表示: 判定が戻る", props2.colliders[box_ci * Collision.STRIDE] < 1.0e8, true)
	scene2.queue_free()
	await process_frame
