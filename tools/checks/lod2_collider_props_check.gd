extends SceneTree
## JP: LOD2 の建物の衝突判定の分割(`ColonyProps.split_collider` など。`lod2_colliders.gd` の保存)の検査(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/lod2_collider_props_check.gd
##
##  1. `lod2_colliders.gd`: 箱の文字列の往復・壊れた箱を飛ばす・保存・読み込みの往復・建物の数が違えば無視・空なら節を消す・書式の誤りは上書きしない
##  2. 屋外の場面で、LOD2 の建物に分割(合成した 基壇 + 塔 の箱)を適用すると: 元の ci(LOD1 の箱)は無効、分割の枠(末尾に足した ci)が有効 /
##     **基壇の上空は、飛行の判定に当たらず、塔・基壇には当たる** / 屋根の地面は、基壇と塔で別の高さ /
##     「建物の詳細(LOD2)」OFF で、LOD1 の箱 ⇔ 分割の箱が入れ替わる / 非表示で全部無効 / 底の高さの調節が分割の箱にもかかる
##  3. 保存して場面を作り直すと、同じ分割になる。元に戻すと、LOD1 の箱だけが有効で、記録も空
##  4. 実際の LOD2 のメッシュから、自動で分割できる(箱が 1 つ以上できる)
## 保存先は一時ファイルに差し替える(利用者の `lod2_colliders.cfg`・`ui.cfg` は触らない)。LOD2 の建物が無いときは、2〜4 を飛ばす。

const Cfg = preload("res://scripts/lod2_colliders.gd")
const Hidden = preload("res://scripts/hidden_buildings.gd")
const Collision = preload("res://scripts/colony_collision.gd")

const TMP := "user://__lod2_collider_check.cfg"
const TMP_HIDDEN := "user://__lod2_collider_check_hidden.cfg"

var _failed := 0


func _expect(label: String, got, want) -> void:
	var ok: bool = got == want
	if not ok:
		_failed += 1
	print("%s %s%s" % ["OK " if ok else "NG ", label, "" if ok else "  (got %s, want %s)" % [str(got), str(want)]])


func _initialize() -> void:
	_run.call_deferred()


func _clean() -> void:
	for f in [TMP, TMP_HIDDEN, "user://__lod2_collider_check_ui.cfg"]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(f))


func _run() -> void:
	Cfg.path = TMP
	Hidden.path = TMP_HIDDEN
	root.get_node("UiState").cfg_path = "user://__lod2_collider_check_ui.cfg"
	_clean()
	_check_file()
	await _check_scene()
	_clean()
	print("LOD2 衝突判定の分割(ColonyProps)チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)


func _check_file() -> void:
	print("\n[1] lod2_colliders.cfg")
	var boxes := [[0.0, 40.0, 0.0, 6.0, 13.0], [10.0, 20.0, 6.0, 16.0, 100.5]]
	_expect("箱の文字列の往復", Cfg.parse_boxes(Cfg.format_boxes(boxes)), boxes)
	_expect("壊れた箱(数でない・x1 ≤ x0・高さ 0)は飛ばす", Cfg.parse_boxes("a,1,2,3,4;5,3,0,1,2;0,1,0,1,0;0,1,0,1,5;1,2,3").size(), 1)
	_expect("記録が無ければ空", Cfg.load_land("a", 10).size(), 0)
	_expect("保存できる", Cfg.save_land("a", {5: {"boxes": boxes, "inset": 1.5, "preset": 2}}, 10), true)
	var got := Cfg.load_land("a", 10)
	_expect("読める(行 5・箱 2 つ・寄せる量 1.5・細かさ 2)", got.size() == 1 and got[5].boxes.size() == 2 and is_equal_approx(got[5].inset, 1.5) and int(got[5].preset) == 2, true)
	_expect("建物の数が違えば、無視(空)", Cfg.load_land("a", 11).size(), 0)
	_expect("別の地形の節は、残る", Cfg.save_land("b", {1: {"boxes": boxes, "inset": 0.0, "preset": 1}}, 4) and Cfg.load_land("a", 10).size() == 1, true)
	_expect("空にすると、その地形の節だけ消える", Cfg.save_land("a", {}, 10) and Cfg.load_land("a", 10).size() == 0 and Cfg.load_land("b", 4).size() == 1, true)
	var f := FileAccess.open(TMP, FileAccess.WRITE)
	f.store_string("[broken\nx=")
	f.close()
	_expect("書式の誤りのあるファイルは、上書きしない", Cfg.save_land("a", {1: {"boxes": boxes}}, 4), false)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP))
	# 建物の数が違う(地形を作り直した)記録は、上書きで消さずに、別の節へ退避する
	_expect("(準備)10 棟の記録を保存", Cfg.save_land("m", {5: {"boxes": boxes, "inset": 1.5, "preset": 0}}, 10), true)
	_expect("12 棟の記録を保存すると、10 棟のときの記録は、節 m@10 に退避される", Cfg.save_land("m", {6: {"boxes": boxes, "inset": 1.0, "preset": 1}}, 12) and Cfg.load_land("m@10", 10).has(5), true)
	_expect("(今の記録は、新しい 12 棟のもの)", Cfg.load_land("m", 12).has(6) and not Cfg.load_land("m", 12).has(5), true)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP))


func _new_scene() -> Node:
	var scene: Node = load("res://scenes/colony.tscn").instantiate()
	root.add_child(scene)
	for i in 4:
		await process_frame
	return scene


## 建物 ci の、LOD2 のメッシュの座標系の点(x, y, z)のワールドの位置。
func _world(props: Node, ci: int, x: float, y: float, z: float) -> Vector3:
	var xf: Transform3D = props._lod2_xf0[ci]          # 箱の座標系 = LOD2 のホルダーの座標系(LOD1 の箱とは yaw が違う)
	return xf * Vector3(x, y, z)


## 点 a → b の線分が、飛行の判定に当たった建物の ci(元の番号に直す)。当たらなければ -1。
func _hit(props: Node, a: Vector3, b: Vector3) -> int:
	var i: int = Collision.segment_hit(props.colliders, a, b)
	return -1 if i < 0 else props.primary_of(i)


func _active(props: Node, ci: int) -> bool:
	return props.colliders[ci * Collision.STRIDE] < 1.0e8


func _check_scene() -> void:
	print("\n[2] 屋外の場面で、分割を適用する")
	var scene: Node = await _new_scene()
	var props: Node = scene.get_node("ColonyProps")
	var ci := -1
	for k in props._lod2_holder.keys():
		if not props.can_split(k):
			continue
		var g: Dictionary = props._geo[k]
		if float(g.h) >= 45.0 and minf(float(g.width), float(g.depth)) >= 30.0:      # 合成した箱(±10 m・高さ 60 m)が、LOD1 の箱の中に収まる建物(基壇の上空が、LOD1 の箱に当たるように)
			ci = k
			break
		if ci < 0:
			ci = k                                       # 無ければ、最初の LOD2 の建物
	if ci < 0:
		print("LOD2 の建物が無いので、飛ばす")
		scene.queue_free()
		return
	var phys: Node = root.get_node("ColonyPhysics")
	var ui: Node = root.get_node("UiState")
	var n0: int = props.colliders.size() / Collision.STRIDE
	_expect("(前提)詳細(LOD2)は ON", ui.building_detail, true)
	_expect("(前提)分割していない建物は、primary_of が同じ", props.primary_of(ci), ci)
	# 合成した箱: 基壇(±10 × ±10、高さ 12 m)+ 塔(±3 × ±3、高さ 60 m)。箱の座標系で、建物の中心付近
	var e := {"boxes": [[-10.0, 10.0, -10.0, 10.0, 12.0], [-3.0, 3.0, -3.0, 3.0, 60.0]], "inset": 1.5, "preset": 1}
	_expect("分割を適用して保存できる", props._set_split(ci, e), true)
	_expect("分割した建物", props.is_split(ci) and props.split_count() == 1, true)
	var n1: int = props.colliders.size() / Collision.STRIDE
	_expect("分割の枠は、配列の末尾に足される(%d → %d)。元の ci の番号は変わらない" % [n0, n1], n1 > n0, true)
	_expect("pick_colliders も同じ数", props.pick_colliders.size() / Collision.STRIDE, n1)
	_expect("collider_rows も同じ数", props.collider_rows.size(), n1)
	_expect("分割の枠から、元の ci に戻せる", props.primary_of(n1 - 1), ci)
	_expect("LOD1 の箱(元の ci)は、無効(遠くへ動いている)", _active(props, ci), false)
	_expect("照準の原本(pick_colliders)の、LOD1 の箱は有効", props.pick_colliders[ci * Collision.STRIDE] < 1.0e8, true)
	var active := 0
	for i in range(n0, n1):
		if _active(props, i):
			active += 1
	_expect("分割の枠が有効(%d 個。箱 2 つ + 裾の箱)" % active, active >= 2, true)
	# 飛行の判定: 基壇の上空(x = 7、塔の外)は通れる。塔(x = 0)・基壇の中(高さ 5 m)には当たる
	_expect("基壇の上空(高さ 40 → 25 m。塔の外)は、当たらない", _hit(props, _world(props, ci, 7.0, 40.0, 0.0), _world(props, ci, 7.0, 25.0, 0.0)), -1)
	_expect("塔の上空から塔の中へ(x = 0。高さ 70 → 40 m)は、当たる(元の建物の番号)", _hit(props, _world(props, ci, 0.0, 70.0, 0.0), _world(props, ci, 0.0, 40.0, 0.0)), ci)
	_expect("基壇の横から基壇の中へ(高さ 5 m)は、当たる", _hit(props, _world(props, ci, 30.0, 5.0, 0.0), _world(props, ci, 5.0, 5.0, 0.0)), ci)
	# 屋根の地面(ロボット・ビークル): 基壇と塔で別の高さ
	var r_podium: float = phys.buildings.roof_altitude_at(_world(props, ci, 7.0, 1.0, 0.0))
	var r_tower: float = phys.buildings.roof_altitude_at(_world(props, ci, 0.0, 1.0, 0.0))
	_expect("屋根の地面: 塔は、基壇より約 48 m 高い(%.1f と %.1f)" % [r_tower, r_podium], absf((r_tower - r_podium) - 48.0) < 1.5, true)
	_expect("屋根の地面: 基壇の高さは約 12 m(sink の分の差は許す)", absf(r_podium - 12.0) < 3.0, true)

	print("\n[2b] 詳細(LOD2)の ON / OFF")
	ui.set_building_detail(false)
	_expect("OFF: LOD1 の箱が有効", _active(props, ci), true)
	var active_off := 0
	for i in range(n0, n1):
		if _active(props, i):
			active_off += 1
	_expect("OFF: 分割の枠は、全部無効", active_off, 0)
	_expect("OFF: 基壇の上空(塔の外)は、LOD1 の箱に当たる", _hit(props, _world(props, ci, 7.0, 40.0, 0.0), _world(props, ci, 7.0, 25.0, 0.0)), ci)
	_expect("OFF: 屋根の地面は、LOD1 の箱(1 つの高さ)", absf(phys.buildings.roof_altitude_at(_world(props, ci, 7.0, 1.0, 0.0)) - phys.buildings.roof_altitude_at(_world(props, ci, 0.0, 1.0, 0.0))) < 0.5, true)
	ui.set_building_detail(true)
	_expect("ON に戻すと、LOD1 の箱が無効・分割の箱が有効", not _active(props, ci) and _active(props, n0), true)

	print("\n[2c] 非表示・底の高さの調節")
	_expect("非表示にできる", props.toggle_hidden(ci), true)
	var active_hidden := 0
	for i in range(n0, n1):
		if _active(props, i):
			active_hidden += 1
	_expect("非表示: 分割の枠も、全部無効", active_hidden, 0)
	_expect("非表示: 基壇・塔とも当たらない", _hit(props, _world(props, ci, 0.0, 70.0, 0.0), _world(props, ci, 0.0, 40.0, 0.0)), -1)
	_expect("非表示を戻す", props.toggle_hidden(ci), false)
	_expect("戻すと、塔に当たる", _hit(props, _world(props, ci, 0.0, 70.0, 0.0), _world(props, ci, 0.0, 40.0, 0.0)), ci)
	var slot := n0
	for i in range(n0, n1):
		if _active(props, i):
			slot = i
			break
	var h0: float = props.pick_colliders[slot * Collision.STRIDE + 11]
	var r0: float = phys.buildings.roof_altitude_at(_world(props, ci, 0.0, 1.0, 0.0))
	props.set_building_offset(ci, 3.0, 6)
	_expect("底を 3 m 上げると、分割の箱の屋根も 3 m 上がる(%.1f → %.1f)" % [h0, props.pick_colliders[slot * Collision.STRIDE + 11]], absf(props.pick_colliders[slot * Collision.STRIDE + 11] - (h0 + 3.0)) < 0.01, true)
	_expect("屋根の地面(塔)も約 3 m 上がる", absf(phys.buildings.roof_altitude_at(_world(props, ci, 0.0, 1.0, 0.0)) - (r0 + 3.0)) < 0.2, true)
	_expect("上げても、有効な枠は有効のまま", _active(props, slot), true)
	props.set_building_offset(ci, 0.0, 0)
	_expect("0 に戻すと、元の高さ", absf(props.pick_colliders[slot * Collision.STRIDE + 11] - h0) < 0.01, true)

	print("\n[3] 保存・場面の作り直し・元に戻す")
	var land := str(props.collider_rows[ci][0])
	var row := int(props.collider_rows[ci][1])
	_expect("記録に、その行がある", Cfg.load_land(land, int(props._land_counts[land])).has(row), true)
	var boxes_saved: Array = props.split_info(ci).boxes
	scene.queue_free()
	await process_frame
	var scene2: Node = await _new_scene()
	var props2: Node = scene2.get_node("ColonyProps")
	_expect("場面を作り直しても、分割のまま", props2.is_split(ci), true)
	_expect("箱が同じ", props2.split_info(ci).boxes, boxes_saved)
	_expect("LOD1 の箱は無効・分割の枠が有効", not _active(props2, ci) and _active(props2, n0), true)
	_expect("塔に当たる・基壇の上空は通れる", _hit(props2, _world(props2, ci, 0.0, 70.0, 0.0), _world(props2, ci, 0.0, 40.0, 0.0)) == ci and _hit(props2, _world(props2, ci, 7.0, 40.0, 0.0), _world(props2, ci, 7.0, 25.0, 0.0)) == -1, true)
	# 反映できなかった記録(その行は LOD2 の建物でない)も、保存のとき、消さずに残す
	var cfg_now := Cfg.load_land(land, int(props2._land_counts[land]))
	var fake_row := -1
	for r in int(props2._land_counts[land]):
		if not props2._lod2_holder.has(props2._row_ci.get("%s:%d" % [land, r], -1)):
			fake_row = r
			break
	cfg_now[fake_row] = {"boxes": [[0.0, 5.0, 0.0, 5.0, 8.0]], "inset": 1.0, "preset": 1, "yaw": 0.0}
	_expect("(準備)LOD2 でない行の記録を足す", Cfg.save_land(land, cfg_now, int(props2._land_counts[land])), true)
	scene2.queue_free()
	await process_frame
	scene2 = await _new_scene()
	props2 = scene2.get_node("ColonyProps")
	_expect("寄せる量を変えられる(0 m)", props2.set_split_inset(ci, 0.0) and is_equal_approx(float(props2.split_info(ci).inset), 0.0), true)
	_expect("反映できなかった記録(LOD2 でない行 %d)も、保存で消えない" % fake_row, Cfg.load_land(land, int(props2._land_counts[land])).has(fake_row), true)
	_expect("分割をやり直しても、枠を増やさない(再利用。%d → %d)" % [n1, props2.colliders.size() / Collision.STRIDE], props2.colliders.size() / Collision.STRIDE <= n1, true)
	_expect("元に戻せる", props2.reset_split(ci), true)
	_expect("元に戻すと、LOD1 の箱が有効・分割の枠が全部無効", _active(props2, ci) and not _active(props2, n0) and not _active(props2, n1 - 1), true)
	_expect("元に戻すと、基壇の上空は LOD1 の箱に当たる", _hit(props2, _world(props2, ci, 7.0, 40.0, 0.0), _world(props2, ci, 7.0, 25.0, 0.0)), ci)
	_expect("元に戻すと、分割だった枠は照準の原本からも外れる(別の建物の照準を遮らない)", props2.pick_colliders[n0 * Collision.STRIDE] > 1.0e8 and props2.pick_colliders[(n1 - 1) * Collision.STRIDE] > 1.0e8, true)
	_expect("記録から、その建物は消える(反映できなかった別の記録は残る)", not Cfg.load_land(land, int(props2._land_counts[land])).has(row), true)
	scene2.queue_free()
	await process_frame

	print("\n[4] 実際の LOD2 のメッシュから、自動で分割する")
	var scene3: Node = await _new_scene()
	var props3: Node = scene3.get_node("ColonyProps")
	_expect("自動で分割できる", props3.split_collider(ci), true)
	var info: Dictionary = props3.split_info(ci)
	print("  箱 %d 個(細かさ %d、寄せる量 %.1f m): %s" % [info.boxes.size(), int(info.preset), float(info.inset), str(info.boxes)])
	_expect("箱が 1 つ以上できる", info.boxes.size() >= 1, true)
	for p in props3.COLLIDER_PRESETS.size():
		_expect("細かさ %d でも分割できる(箱が作れなければ、次の細かさへ進む)" % p, props3.split_collider(ci, p), true)
	_expect("全部元に戻す(1 棟)", props3.reset_all_splits(), 1)
	scene3.queue_free()
	await process_frame
	await _check_footprint(ci)
	await _check_outline(ci)
	await _check_picker(ci)


func _action(name: StringName) -> InputEventAction:
	var e := InputEventAction.new()
	e.action = name
	e.pressed = true
	return e


## COLLIDER モード(`home_picker.gd`)と、メニューの項目の入口(`colony_scene.gd`)。
func _check_picker(ci: int) -> void:
	print("\n[5] 選択モード・メニューの入口")
	var scene: Node = await _new_scene()
	var props: Node = scene.get_node("ColonyProps")
	var picker: Node = scene.home_picker
	_expect("メニューの入口がある", scene.has_method("toggle_collider_select") and scene.has_method("reset_colliders"), true)
	scene.toggle_collider_select()
	_expect("COLLIDER モードに入る", picker.active and picker.mode == picker.Mode.COLLIDER, true)
	picker._hit = ci
	picker._pick()
	_expect("右クリック(選ぶ)で、分割される", props.is_split(ci), true)
	_expect("緑の目印が出る", props.get_node_or_null("ColliderMarkers") != null, true)
	var preset0: int = int(props.split_info(ci).preset)
	picker._adjust_collider(_action(&"bldg_align"))
	_expect("J で、細かさが変わる(%d → %d)" % [preset0, int(props.split_info(ci).preset)], int(props.split_info(ci).preset) != preset0, true)
	var ins0: float = float(props.split_info(ci).inset)
	picker._adjust_collider(_action(&"bldg_raise"))
	_expect("M で、外周の寄せが 0.5 m 増える", is_equal_approx(float(props.split_info(ci).inset), ins0 + 0.5), true)
	picker._adjust_collider(_action(&"bldg_lower"))
	picker._adjust_collider(_action(&"bldg_lower"))
	_expect("N で、0.5 m ずつ減る(下限 0 m)", float(props.split_info(ci).inset) >= 0.0 and is_equal_approx(float(props.split_info(ci).inset), maxf(ins0 - 0.5, 0.0)), true)
	picker._adjust_collider(_action(&"home_yaw_right"))
	_expect("U / I で、方式がフットプリントへ(向きつきの箱)", int(props.split_info(ci).method) == 1 and (props.split_info(ci).boxes[0] as Array).size() == 6, true)
	picker._adjust_collider(_action(&"bldg_align"))
	_expect("フットプリントの J は、箱の数の細かさ(1 箱 → 2 箱 → 4 箱 → 1 箱)で巡る", int(props.split_info(ci).preset) >= 0 and int(props.split_info(ci).preset) < props.FOOTPRINT_PRESETS.size(), true)
	picker._adjust_collider(_action(&"home_yaw_right"))
	_expect("もう一度 U / I で、輪郭(凸多角柱)へ", int(props.split_info(ci).method), 2)
	picker._adjust_collider(_action(&"bldg_align"))
	_expect("輪郭の J は、許容の細かさで巡る", int(props.split_info(ci).preset) < props.OUTLINE_PRESETS.size(), true)
	picker._adjust_collider(_action(&"home_yaw_right"))
	_expect("もう一度 U / I で、段で分割へ戻る", int(props.split_info(ci).method), 0)
	picker._adjust_collider(_action(&"bldg_reset"))
	_expect("K で、元に戻る", props.is_split(ci), false)
	picker._pick()
	_expect("もう一度選ぶと、また分割", props.is_split(ci), true)
	picker._pick()
	_expect("さらに選ぶと、元に戻る(切り替え)", props.is_split(ci), false)
	# 終わり方(2026-12-03): Q = 取りやめ(入った時点へ戻す)
	scene.toggle_collider_select()
	scene.toggle_collider_select()                                # 入り直す(分割していない状態が、入った時点)
	picker._hit = ci
	picker._pick()
	picker._adjust_collider(_action(&"bldg_raise"))
	picker._input(_action(&"home_cancel"))
	_expect("Q で、入った時点(分割なし)へ戻して終える", [props.is_split(ci), picker.active], [false, false])
	scene.toggle_collider_select()
	picker._hit = ci
	picker._pick()
	scene.reset_colliders()
	_expect("全て元に戻す: 1 回目は確認だけ", props.is_split(ci), true)
	scene.reset_colliders()
	_expect("5 秒以内の 2 回目で、実行", props.is_split(ci), false)
	scene.toggle_collider_select()
	_expect("もう一度で、モードを終える", picker.active, false)
	scene.queue_free()
	await process_frame


## フットプリント方式(方式 1。向きつきの箱)。
func _check_footprint(ci: int) -> void:
	print("\n[6] フットプリント方式(向きつきの箱)")
	var Footprint = load("res://scripts/lod2_footprint.gd")
	var scene: Node = await _new_scene()
	var props: Node = scene.get_node("ColonyProps")
	var phys: Node = root.get_node("ColonyPhysics")
	var n0: int = props.colliders.size() / Collision.STRIDE
	_expect("方式 1(フットプリント)で分割できる", props.split_collider(ci, 0, -1.0, 1), true)
	var info: Dictionary = props.split_info(ci)
	_expect("記録の方式は 1、箱は向きつき(6 値)", int(info.method) == 1 and info.boxes.size() >= 1 and (info.boxes[0] as Array).size() == 6, true)
	_expect("被覆率が出る(0〜1)", info.has("coverage") and float(info.coverage) > 0.0 and float(info.coverage) <= 1.0, true)
	var xf: Transform3D = props._lod2_xf0[ci]
	var b0: Array = info.boxes[0]
	var hh := float(b0[5])
	var center := Vector3(float(b0[0]), 0.0, float(b0[1]))
	_expect("箱の中心の真上から、箱の中へ(高さの半分)は、当たる", _hit(props, xf * (center + Vector3(0, hh * 0.5 + 3.0, 0)), xf * (center + Vector3(0, hh * 0.5 - 1.0, 0))), ci)
	_expect("LOD1 の箱は、無効(分割の箱が有効)", not _active(props, ci) and _active(props, n0), true)
	var roof: float = phys.buildings.roof_altitude_at(xf * (center + Vector3(0, 1.0, 0)))
	_expect("屋根の地面は、箱の高さ(約 %.1f m。sink の分の差は許す)" % hh, absf(roof - hh) < 4.0, true)
	# LOD1 の箱の隅のうち、どの箱にも入らない点は、通れる(空の隅が、衝突しない)
	var g: Dictionary = props._geo[ci]
	var free_tested := 0
	var free_hit := 0
	for sx in [-0.95, 0.95]:
		for sz in [-0.95, 0.95]:
			var corner: Vector3 = (g.col_base as Vector3) + (g.right as Vector3) * (float(g.width) * 0.5 * sx) + (g.depth_dir as Vector3) * (float(g.depth) * 0.5 * sz)
			var local := xf.affine_inverse() * corner
			var inside := false
			for b in info.boxes:
				if Footprint.contains(b, local.x, local.z):
					inside = true
			if not inside:
				free_tested += 1
				if _hit(props, corner + (g.up as Vector3) * 4.0, corner + (g.up as Vector3) * 1.0) == ci:          # 隣の建物の判定は、数えない(密集地)
					free_hit += 1
	_expect("LOD1 の箱の、空の隅(%d 点を調べた)は、衝突しない" % free_tested, free_hit, 0)
	# 保存して、場面を作り直しても、同じ
	var boxes_saved: Array = info.boxes
	scene.queue_free()
	await process_frame
	var scene2: Node = await _new_scene()
	var props2: Node = scene2.get_node("ColonyProps")
	var info2: Dictionary = props2.split_info(ci)
	_expect("場面を作り直しても、方式 1・同じ箱", int(info2.get("method", -1)) == 1 and info2.boxes.size() == boxes_saved.size() and absf(float(info2.boxes[0][4]) - float(boxes_saved[0][4])) < 0.01 and absf(float(info2.boxes[0][2]) - float(boxes_saved[0][2])) < 0.01, true)
	_expect("方式を替えられる(U / I。段で分割へ)", props2.split_collider(ci, -1, -1.0, 0) and int(props2.split_info(ci).method) == 0, true)
	_expect("(方式 1 の枠を、再利用する。余った枠は無効)", props2.colliders.size() / Collision.STRIDE >= n0, true)
	_expect("もう一度、フットプリントへ", props2.split_collider(ci, -1, -1.0, 1) and int(props2.split_info(ci).method) == 1, true)
	_expect("元に戻せる", props2.reset_all_splits() >= 1 and not props2.is_split(ci), true)
	scene2.queue_free()
	await process_frame


## 輪郭方式(方式 2。底面の外周そのままの凸多角柱)。
func _check_outline(ci: int) -> void:
	print("\n[7] 輪郭方式(凸多角柱)")
	var scene: Node = await _new_scene()
	var props: Node = scene.get_node("ColonyProps")
	var phys: Node = root.get_node("ColonyPhysics")
	var n0: int = props.colliders.size() / Collision.STRIDE
	_expect("方式 2(輪郭)で分割できる", props.split_collider(ci, 0, -1.0, 2), true)
	var info: Dictionary = props.split_info(ci)
	_expect("記録の方式は 2、部品に頂点と高さがある", int(info.method) == 2 and info.boxes.size() >= 1 and (info.boxes[0] as Dictionary).has("verts") and float(info.boxes[0].h) > 0.0, true)
	_expect("被覆率が出る", info.has("coverage") and float(info.coverage) > 0.5, true)
	var xf: Transform3D = props._lod2_xf0[ci]
	var pc: Dictionary = info.boxes[0]
	var cen := Vector2.ZERO
	for v: Vector2 in pc.verts:
		cen += v / float((pc.verts as Array).size())
	var hh := float(pc.h)
	var mid := Vector3(cen.x, 0.0, cen.y)
	_expect("部品の中心の真上から、中へ貫くと当たる", _hit(props, xf * (mid + Vector3(0, hh * 0.5 + 3.0, 0)), xf * (mid + Vector3(0, hh * 0.5 - 1.0, 0))), ci)
	var k_planes := 0
	for slot in props._slots[ci].c:
		k_planes = maxi(k_planes, int(props.colliders[int(slot) * Collision.STRIDE + 12]))
	_expect("判定の枠に、半平面が書かれている(k = %d)" % k_planes, k_planes >= 3, true)
	_expect("LOD1 の箱は無効、分割の箱が有効", not _active(props, ci) and _active(props, n0), true)
	var roof: float = phys.buildings.roof_altitude_at(xf * (mid + Vector3(0, 1.0, 0)))
	_expect("屋根の地面は、部品の高さ(約 %.1f m)" % hh, absf(roof - hh) < 4.0, true)
	var saved_n: int = info.boxes.size()
	var verts0: Array = pc.verts
	scene.queue_free()
	await process_frame
	var scene2: Node = await _new_scene()
	var props2: Node = scene2.get_node("ColonyProps")
	var info2: Dictionary = props2.split_info(ci)
	_expect("場面を作り直しても、方式 2・同じ部品の数・頂点", int(info2.get("method", -1)) == 2 and info2.boxes.size() == saved_n and (info2.boxes[0].verts as Array).size() == verts0.size() and (info2.boxes[0].verts[0] as Vector2).distance_to(verts0[0]) < 0.02, true)
	_expect("方式 0 へ替えて、半平面は残らない(箱に戻る)", props2.split_collider(ci, -1, -1.0, 0), true)
	var stale := 0
	for slot in props2._slots[ci].c:
		if int(props2.colliders[int(slot) * Collision.STRIDE + 12]) != 0 and props2.colliders[int(slot) * Collision.STRIDE] < 1.0e8:
			stale += 1
	_expect("方式 0 の有効な枠に、前の半平面が残らない(%d 件)" % stale, stale, 0)
	_expect("もう一度、輪郭へ", props2.split_collider(ci, -1, -1.0, 2) and int(props2.split_info(ci).method) == 2, true)
	_expect("元に戻せる", props2.reset_all_splits() >= 1 and not props2.is_split(ci), true)
	scene2.queue_free()
	await process_frame
