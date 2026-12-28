extends SceneTree
## JP: 建物の表示・非表示(メニューの「建物の表示・非表示を選ぶ」。`home_picker.gd` の HIDE モード、`ColonyProps.toggle_hidden`)の検査(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/hide_building_check.gd
##
##  1. `hidden_buildings.gd`: 保存・読み込みの往復、建物の数が違えば無視、空なら節を消す、書式の誤りのあるファイルは上書きしない
##  2. 屋外の場面で、建物を非表示にすると: 判定(`colliders`)に当たらない / 屋根の地面(`BuildingGround`)が拾わない / MultiMesh の instance が見えない /
##     LOD2 のホルダーが非表示。照準の原本(`pick_colliders`)は変わらない。もう一度切り替えると、全部元に戻る
##  4. 底の高さの調節(`ColonyProps.change_offset` など): 判定・照準の原本・屋根の地面・MultiMesh の変換・LOD2 のホルダーが動く、保存して場面を作り直しても同じ、
##     非表示との組み合わせ、基準の切り替え(J)・M/N は地形の高さの範囲の中、K で元へ戻る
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
	_expect("調節の記録: 無ければ空", Hidden.load_offsets("c", 10).size(), 0)
	_expect("調節だけでも保存できる", Hidden.save_land("c", PackedInt32Array(), {7: Vector2(2.5, 6), 3: Vector2(-1.0, 1)}, 10), true)
	var offs := Hidden.load_offsets("c", 10)
	_expect("調節を読める(行 7 = +2.5 m・基準 6、行 3 = −1.0 m・基準 1)", offs.size() == 2 and is_equal_approx(offs[7].x, 2.5) and int(offs[7].y) == 6 and is_equal_approx(offs[3].x, -1.0) and int(offs[3].y) == 1, true)
	_expect("建物の数が違えば、調節も無視", Hidden.load_offsets("c", 11).size(), 0)
	_expect("save_rows は、調節を残す", Hidden.save_rows("c", PackedInt32Array([1]), 10) and Hidden.load_offsets("c", 10).size() == 2, true)
	_expect("非表示だけが空でも、調節があれば節は残る", Hidden.save_rows("c", PackedInt32Array(), 10) and Hidden.load_offsets("c", 10).size() == 2, true)
	_expect("両方が空なら、節が消える", Hidden.save_land("c", PackedInt32Array(), {}, 10) and Hidden.load_offsets("c", 10).size() == 0, true)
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
		elif box_ci < 0 and props.offset_range(ci).y >= 4.0:        # 底の高さの調節の検査に、4 m 以上の幅が要る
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
	await _check_offset(box_ci, lod2_ci)


func _check_offset(box_ci: int, lod2_ci: int) -> void:
	print("\n[4] 底の高さの調節")
	var scene: Node = await _new_scene()
	var props: Node = scene.get_node("ColonyProps")
	var phys: Node = root.get_node("ColonyPhysics")
	var ci := box_ci
	var o := ci * Collision.STRIDE
	var up := Vector3(props.colliders[o + 3], props.colliders[o + 4], props.colliders[o + 5])
	var base0 := Vector3(props.colliders[o], props.colliders[o + 1], props.colliders[o + 2])
	var h: float = props.colliders[o + 11]
	var center := base0 + up * 1.0
	var roof0: float = phys.buildings.roof_altitude_at(center)
	_expect("調節の前: 調節量 0", props.offset_of(ci), 0.0)
	_expect("調節できる(+3 m・手動)", props.change_offset(ci, 3.0, props.REF_MANUAL), true)
	_expect("調節量 +3", props.offset_of(ci), 3.0)
	var nb := Vector3(props.colliders[o], props.colliders[o + 1], props.colliders[o + 2])
	_expect("F-16 の判定: 上げたとき、底は元の位置のまま(下に穴を作らない)", (nb - base0).length() < 0.01, true)
	_expect("F-16 の判定: 屋根の高さが 3 m 高い", absf(props.colliders[o + 11] - (h + 3.0)) < 0.01, true)
	_expect("照準の原本も、同じ", absf(props.pick_colliders[o + 1] - props.colliders[o + 1]) < 1e-4, true)
	_expect("屋根の地面が 3 m 高くなる", absf(phys.buildings.roof_altitude_at(center + up * 3.0) - (roof0 + 3.0)) < 0.05, true)
	var xf: Transform3D = props._box_ref[ci][2]
	var top: Vector3 = xf.origin + xf.basis.y * 0.5
	_expect("箱の屋根が、元より 3 m 高い", absf((top - (base0 + up * (h + 3.0 + (props._geo[ci].h - h)))).length()) < 0.5 + 0.0, true)
	_expect("上げたとき、箱の底は元の位置のまま(浮かない)", absf(((xf.origin - xf.basis.y * 0.5) - (props._geo[ci].base - up * props._geo[ci].sink)).length()) < 0.01, true)
	_expect("下げると、箱の底も下がる", props.change_offset(ci, -2.0, props.REF_MANUAL) and absf(((props._box_ref[ci][2].origin - props._box_ref[ci][2].basis.y * 0.5) - (props._geo[ci].base - up * (props._geo[ci].sink + 2.0))).length()) < 0.01, true)
	props.change_offset(ci, 3.0, props.REF_MANUAL)
	var land := str(props.collider_rows[ci][0])
	var row := int(props.collider_rows[ci][1])
	_expect("記録に、調節がある", Hidden.load_offsets(land, int(props._land_counts[land])).has(row), true)
	_expect("非表示にしても、調節は残る・判定は無効", props.toggle_hidden(ci) and props.colliders[o] > 1.0e8 and props.offset_of(ci) == 3.0, true)
	_expect("非表示の建物は、調節できない", props.change_offset(ci, 1.0, props.REF_MANUAL), false)
	_expect("表示に戻すと、調節した判定に戻る", props.toggle_hidden(ci) == false and absf(props.colliders[o + 11] - (h + 3.0)) < 1e-4 and absf(props.colliders[o] - nb.x) < 1e-4, true)
	_expect("下げると、判定の底ごと下がる(高さは同じ)", props.change_offset(ci, -2.0, props.REF_MANUAL) and absf(props.colliders[o + 11] - h) < 1e-4 and absf((Vector3(props.colliders[o], props.colliders[o + 1], props.colliders[o + 2]) - base0 + up * 2.0).length()) < 0.01, true)
	props.change_offset(ci, 3.0, props.REF_MANUAL)
	# 選択モード: 底の高さの調節は「建物を地形にめり込ませる」(SINK)だけ。「表示・非表示」(HIDE)では M でも変わらない(2026-12-03 に独立)
	var picker: Node = scene.home_picker
	var m_key := InputEventAction.new()
	m_key.action = &"bldg_raise"
	m_key.pressed = true
	scene.toggle_hide_select()
	picker._hit = ci
	picker._input(m_key)
	_expect("表示・非表示のモードでは、M で底は変わらない", props.offset_of(ci), 3.0)
	scene.toggle_sink_select()
	_expect("めり込みのモードに切り替わる", picker.active and picker.mode == picker.Mode.SINK, true)
	picker._hit = ci
	picker._input(m_key)
	_expect("めり込みのモードでは、M で 1 m 上がる(Shift の 5 m 刻みは無い)", props.offset_of(ci), minf(4.0, props.offset_range(ci).y))
	scene.toggle_sink_select()                                    # いったん終える(次は、新しく入った時点が基準)
	# 終わり方(2026-12-03): Q = 取りやめ(入った時点へ戻す)、W = 保存して終了
	var q_key := InputEventAction.new()
	q_key.action = &"home_cancel"
	q_key.pressed = true
	var w_key := InputEventAction.new()
	w_key.action = &"home_confirm"
	w_key.pressed = true
	scene.toggle_sink_select()
	var off_in: float = props.offset_of(ci)
	picker._hit = ci
	picker._input(m_key)
	picker._hit = ci
	picker._input(m_key)
	picker._input(q_key)
	_expect("めり込み: Q で、入った時点の底へ戻して終える", [props.offset_of(ci), picker.active], [off_in, false])
	scene.toggle_sink_select()
	picker._hit = ci
	picker._input(m_key)
	var off_w: float = props.offset_of(ci)
	picker._input(w_key)
	_expect("めり込み: W で、変えたまま終える", [props.offset_of(ci), picker.active], [off_w, false])
	scene.toggle_hide_select()
	picker._hit = ci
	picker._pick()
	_expect("表示・非表示: 右クリックで非表示", props.is_hidden(ci), true)
	var k_key := InputEventAction.new()
	k_key.action = &"bldg_reset"
	k_key.pressed = true
	picker._input(k_key)
	_expect("表示・非表示: K で直前の切り替えを戻す", props.is_hidden(ci), false)
	picker._hit = ci
	picker._pick()
	picker._input(q_key)
	_expect("表示・非表示: Q で、入った時点(表示)へ戻して終える", [props.is_hidden(ci), picker.active], [false, false])
	props.change_offset(ci, 3.0, props.REF_MANUAL)
	if lod2_ci >= 0:
		var holder: Node3D = props._lod2_holder[lod2_ci]
		var xf0: Transform3D = props._lod2_xf0[lod2_ci]
		var lu: Vector3 = props._geo[lod2_ci].up
		props.change_offset(lod2_ci, 2.0, props.REF_MANUAL)
		_expect("LOD2: ホルダーが 2 m 上がる", (holder.transform.origin - xf0.origin - lu * 2.0).length() < 0.01, true)
		props.reset_offset(lod2_ci)
		_expect("LOD2: 戻すと元の位置", (holder.transform.origin - xf0.origin).length() < 0.01, true)
	scene.queue_free()
	await process_frame
	var scene2: Node = await _new_scene()
	var props2: Node = scene2.get_node("ColonyProps")
	_expect("場面を作り直しても、調節 +3 m のまま", props2.offset_of(ci), 3.0)
	_expect("(判定の屋根も +3 m)", absf(props2.colliders[o + 11] - (h + 3.0)) < 1e-4, true)
	_expect("K 相当(reset)で、元の判定・記録も消える", props2.reset_offset(ci) and absf(props2.colliders[o + 11] - h) < 1e-4 and absf(props2.colliders[o + 1] - base0.y) < 1e-4 and Hidden.load_offsets(land, int(props2._land_counts[land])).is_empty(), true)
	var span: Vector2 = props2.offset_range(ci)
	print("   (この建物の地形の高さの範囲 %+.2f 〜 %+.2f m)" % [span.x, span.y])
	_expect("範囲は 0 を含む", span.x <= 0.0 and span.y >= 0.0, true)
	for i in 7:
		_expect("基準の切り替え %d 回目が成功" % (i + 1), props2.cycle_reference(ci), true)
		var d: float = props2.offset_of(ci)
		_expect("  基準 %d(%s)・調節量は範囲の中(%+.2f m)" % [props2.offset_ref(ci), props2.REF_NAMES[props2.offset_ref(ci)], d], d >= span.x - 0.01 and d <= span.y + 0.01 and props2.offset_ref(ci) == (i + 1) % 6, true)
	_expect("基準は 6 回で一巡して、7 回目は基準 1(0 m の基準も飛ばさず順に進む)", props2.offset_ref(ci), 1)
	props2.reset_offset(ci)
	props2.nudge_offset(ci, 1000.0)
	_expect("M で上げすぎても、範囲の上限で止まる", absf(props2.offset_of(ci) - span.y) < 0.01, true)
	props2.nudge_offset(ci, -1000.0)
	_expect("N で下げすぎても、範囲の下限で止まる", absf(props2.offset_of(ci) - span.x) < 0.01, true)
	props2.reset_offset(ci)
	_expect("最後に K で 0 に戻す", props2.offset_of(ci), 0.0)
	scene2.queue_free()
	await process_frame
