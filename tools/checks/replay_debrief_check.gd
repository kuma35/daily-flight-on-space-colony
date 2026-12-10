extends SceneTree
## JP: リプレイの帯(旧称デブリーフィング。scripts/replay_debrief.gd・f16_scene.gd。SPECS/replay.md の「帯」)の検査(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/replay_debrief_check.gd
##
## 確かめること(合成のフレーム):
##  1. 地面に静止した点は、慣性系では、半径 r・角速度 OMEGA の円を描く(向きは SPIN の向き)
##  2. いまの時刻 t_ref で、地面の帯と慣性系の帯の先頭が同じ点
##  3. 不連続の印で、帯が分かれる。帯は、いまの時刻まで(それより先の点が無い)
##  4. ロールした記録で、帯の幅の向き = 翼の向き。矢じりが先頭の機首の向きにある
##  5. まとめ(速度 kt・高度 ft・距離・墜落の回数)
##  6. 場面: 再生中に 8 で ON / OFF、抜けると消える

const Recorder = preload("res://scripts/replay_recorder.gd")
const Debrief = preload("res://scripts/replay_debrief.gd")
const ReplayCamera = preload("res://scripts/replay_camera.gd")
const DT := 1.0 / 60.0

var _failed := 0
var _started := false


func _ok(cond: bool, msg: String) -> void:
	if not cond:
		_failed += 1
		print("NG: ", msg)


## 合成のフレーム: 時刻 t・位置 p・速度 v・姿勢 q・フラグ。
func _frame(t: float, p: Vector3, v := Vector3.ZERO, q := Quaternion.IDENTITY, flags := 0) -> PackedFloat64Array:
	var f := PackedFloat64Array()
	f.resize(Recorder.STRIDE)
	f[Recorder.F_T] = t
	f[Recorder.F_POS] = p.x
	f[Recorder.F_POS + 1] = p.y
	f[Recorder.F_POS + 2] = p.z
	f[Recorder.F_QUAT] = q.x
	f[Recorder.F_QUAT + 1] = q.y
	f[Recorder.F_QUAT + 2] = q.z
	f[Recorder.F_QUAT + 3] = q.w
	f[Recorder.F_VEL] = v.x
	f[Recorder.F_VEL + 1] = v.y
	f[Recorder.F_VEL + 2] = v.z
	f[Recorder.F_FLAGS] = flags
	return f


func _process(_delta: float) -> bool:
	if _started:
		return true
	_started = true
	var cp = root.get_node("ColonyPhysics")
	var omega: float = cp.OMEGA
	var axis: Vector3 = cp.AXIS
	# 1. 地面に静止した点(半径 r の地面から 100 m 上)。t_ref = 0 で重ねると、t の点は角度 OMEGA·t だけ回る
	var p0 := Vector3(0.0, -(cp.RADIUS - 100.0), 0.0)
	var frames := PackedFloat64Array()
	for i in 301:
		frames.append_array(_frame(float(i) / 30.0, p0, Vector3.ZERO, Quaternion.IDENTITY, Recorder.FLAG_CUT if i == 0 else 0))
	var segs: Array = Debrief.ribbons(frames, 0.0, 10.0, 0.2)
	_ok(segs.size() == 1, "帯は 1 本(%d)" % segs.size())
	var inert: Array = Debrief.to_inertial(segs[0], 0.0, axis, omega)
	var last: Dictionary = inert[inert.size() - 1]
	var t_last := float(last["t"])
	var expect := Basis(axis, omega * t_last) * p0
	_ok((last["pos"] as Vector3).distance_to(expect) < 0.01, "地面に静止した点の慣性系の位置 = 回転した位置")
	_ok(absf((last["pos"] as Vector3).length() - p0.length()) < 0.01, "半径が変わらない(円)")
	var ang := (last["pos"] as Vector3).angle_to(p0)
	_ok(absf(ang - omega * t_last) < 1e-4, "回った角度 = OMEGA·t(%.4f / %.4f)" % [ang, omega * t_last])
	# 回る向き: 地面の点の速度(慣性系)= SPIN × p と同じ向きに進む
	var step_dir: Vector3 = ((inert[1]["pos"] as Vector3) - (inert[0]["pos"] as Vector3)).normalized()
	_ok(step_dir.dot((cp.SPIN as Vector3).cross(p0).normalized()) > 0.99, "回る向きが SPIN の向き")
	# 2. t_ref で、2 本の先頭が同じ点
	var segs2: Array = Debrief.ribbons(frames, 5.0 - 60.0, 5.0, 0.2)
	var in2: Array = Debrief.to_inertial(segs2[0], 5.0, axis, omega)
	var fl_last: Dictionary = segs2[0][segs2[0].size() - 1]
	_ok(absf(float(fl_last["t"]) - 5.0) < 1e-6, "帯は、いまの時刻まで(先の点が無い。最後 %.3f)" % float(fl_last["t"]))
	_ok((in2[in2.size() - 1]["pos"] as Vector3).distance_to(fl_last["pos"]) < 1e-6, "いまの時刻で、地面と慣性系の帯の先頭が同じ点")
	# 3. 不連続の印で分かれる
	var cut := frames.duplicate()
	cut[150 * Recorder.STRIDE + Recorder.F_FLAGS] = float(Recorder.FLAG_CUT)
	_ok(Debrief.ribbons(cut, 0.0, 10.0, 0.2).size() == 2, "不連続の印で、帯が 2 本に分かれる")
	# 先頭(head)を足す: 補間したいまのフレーム
	var head := _frame(7.05, p0 + Vector3(5.0, 0.0, 0.0))
	var segs3: Array = Debrief.ribbons(frames, 0.0, 7.05, 0.2, head)
	var h3: Dictionary = segs3[segs3.size() - 1][segs3[segs3.size() - 1].size() - 1]
	_ok((h3["pos"] as Vector3).distance_to(p0 + Vector3(5.0, 0.0, 0.0)) < 1e-6 and absf(float(h3["t"]) - 7.05) < 1e-6, "先頭に、いまの補間したフレーム")
	# 3-2. 先頭を機体の後ろへ離す: 経路に沿って dist m 手前の時刻(補間する)
	var line := PackedFloat64Array()
	for i in 301:
		line.append_array(_frame(float(i) / 30.0, Vector3(float(i) * 5.0, -2000.0, 0.0), Vector3(150.0, 0.0, 0.0), Quaternion.IDENTITY, Recorder.FLAG_CUT if i == 0 else 0))
	var cur_p := Vector3(5.0 * 30.0 * 5.02, -2000.0, 0.0)               # t = 5.02 s(フレームの間)
	var te: Dictionary = Debrief.trail_end(line, 5.02, cur_p, 40.0, 20.0)
	_ok(bool(te["ok"]) and absf(float(te["t"]) - (5.02 - 40.0 / 150.0)) < 1e-6, "40 m 手前 = 150 m/s で %.3f 秒前(%.4f)" % [40.0 / 150.0, 5.02 - float(te["t"])])
	_ok(not bool(Debrief.trail_end(line, 0.1, Vector3(15.0, -2000.0, 0.0), 40.0, 20.0)["ok"]), "まだ dist だけ動いていないときは ok = false")
	var line_cut := line.duplicate()
	line_cut[150 * Recorder.STRIDE + Recorder.F_FLAGS] = float(Recorder.FLAG_CUT)
	_ok(not bool(Debrief.trail_end(line_cut, 5.02, cur_p, 40.0, 20.0)["ok"]) or float(Debrief.trail_end(line_cut, 5.02, cur_p, 40.0, 20.0)["t"]) >= 5.0, "不連続の手前へは遡らない")
	# 4. ロール 90°(機首 = −Z のまわり): 翼(+X)が上(+Y)を向く
	var roll := Quaternion(Vector3(0.0, 0.0, -1.0), deg_to_rad(90.0))
	var rf := PackedFloat64Array()
	for i in 10:
		rf.append_array(_frame(float(i) * 0.2, Vector3(0.0, -2000.0, -float(i) * 30.0), Vector3(0.0, 0.0, -150.0), roll, Recorder.FLAG_CUT if i == 0 else 0))
	var rs: Array = Debrief.ribbons(rf, 0.0, 2.0, 0.2)
	var wing: Vector3 = rs[0][0]["wing"]
	var expect_wing := Basis(roll) * Vector3.RIGHT
	_ok(wing.distance_to(expect_wing) < 1e-5, "帯の幅の向き = 翼の向き(ロールで回る)")
	var m: Dictionary = Debrief.ribbon_mesh(rs[0], 10.0, 1.5, Color.WHITE)
	var verts: PackedVector3Array = m["verts"]
	_ok(verts.size() > 0 and verts.size() % 3 == 0 and (m["colors"] as PackedColorArray).size() == verts.size(), "三角形の頂点と色(%d)" % verts.size())
	# 帯の 1 区間目の上の面の角: 中心から翼の向きに ±5 m
	var c0: Vector3 = rs[0][0]["pos"]
	var up0: Vector3 = rs[0][0]["up"]
	_ok(verts[0].distance_to(c0 - expect_wing * 5.0 + up0 * 0.75) < 1e-4, "帯の角 = 中心 ± 翼 × 幅/2 + 上 × 厚み/2")
	# 矢じりの先: 先頭の点 + 機首 × 25 m
	var hl: Dictionary = rs[0][rs[0].size() - 1]
	var tip: Vector3 = (hl["pos"] as Vector3) + (hl["nose"] as Vector3) * 25.0
	var found := false
	for v in verts:
		if v.distance_to(tip + (hl["up"] as Vector3) * 0.75) < 1e-4:
			found = true
	_ok(found, "矢じりの先が、先頭の機首の向き 25 m")
	# 5. まとめ: 150 m/s で 30 秒・2 回目に墜落
	var sf := PackedFloat64Array()
	for i in 901:
		var fl := Recorder.FLAG_CUT if i == 0 else 0
		if i >= 600 and i < 620:
			fl |= Recorder.FLAG_CRASHED
		sf.append_array(_frame(float(i) / 30.0, Vector3(float(i) * 5.0, -(cp.RADIUS - 300.0), 0.0), Vector3(150.0, 0.0, 0.0), Quaternion.IDENTITY, fl))
	var st: Dictionary = Debrief.stats(sf, cp)
	_ok(absf(float(st["time_s"]) - (30.0 - 21.0 / 30.0)) < 0.01, "飛行時間 = 30 秒 − 墜落中の 21 区間(%.2f)" % float(st["time_s"]))
	_ok(absf(float(st["max_speed_kt"]) - 150.0 * Debrief.MS_TO_KT) < 0.5, "最大速度(%.1f kt)" % float(st["max_speed_kt"]))
	_ok(absf(float(st["max_alt_ft"]) - 300.0 * Debrief.M_TO_FT) < 1.0, "高度(%.1f ft)" % float(st["max_alt_ft"]))
	_ok(absf(float(st["dist_floor_km"]) - (4.5 - 21.0 * 0.005)) < 0.001, "地面から見た距離 = 4.5 km − 墜落中(%.3f)" % float(st["dist_floor_km"]))
	_ok(float(st["dist_inertial_km"]) > float(st["dist_floor_km"]), "慣性系の距離は、地面の回転のぶん長い(%.2f km)" % float(st["dist_inertial_km"]))
	_ok(float(st["max_inertial_kt"]) > float(st["max_speed_kt"]), "慣性系の速さは、地面の回転の速さが足される(%.0f kt)" % float(st["max_inertial_kt"]))
	_ok(int(st["crashes"]) == 1, "墜落 1 回")
	_ok(Debrief.stats_text(st).contains("DEBRIEF"), "まとめの文")
	# 6. 場面
	_test_scene()
	print("帯のチェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)
	return true


func _test_scene() -> void:
	var ui = root.get_node("UiState")
	ui.cfg_path = "user://ui_check.cfg"
	ui.weapons_load.clear()
	ui.replay_enabled = true
	var sc = load("res://scenes/f16.tscn").instantiate()
	sc.al_log_path = "user://autoland_log_check.txt"
	sc.use_dev_cfg = false
	sc.get_node("ColonyShell").terrain_dir = "user://terrain/__none__"
	sc.autosave_path_override = "/dev/null"
	root.add_child(sc)
	for i in 240:
		sc._physics_process(DT)
	sc._auto_failed = true                                   # メモリの再生にする(ファイルを使わない)
	sc.debrief_toggle()
	_ok(not sc.debrief_on, "再生していないときは、ON にならない")
	sc.replay_toggle()
	_ok(sc.replay_mode, "再生に入る")
	var ev := InputEventKey.new()
	ev.physical_keycode = KEY_8
	ev.keycode = KEY_8
	ev.pressed = true
	sc._unhandled_input(ev)
	_ok(sc.debrief_on, "8 で ON")
	for i in 60:
		sc._physics_process(DT)
	sc._process(0.016)
	var meshes: Array = sc._debrief_meshes
	_ok(meshes.size() == 2 and meshes[0].visible and (meshes[0].mesh as ArrayMesh).get_surface_count() > 0 and (meshes[1].mesh as ArrayMesh).get_surface_count() > 0, "帯が 2 本描かれる")
	_ok(sc._debrief_label != null and sc._debrief_label.visible and sc._debrief_label.text.contains("DEBRIEF"), "まとめのパネル")
	# 慣性系の帯は、ノードの回転でいまのコロニーに重なる(先頭 = 地面の帯の先頭 = 機体)
	var t_now: float = sc._replay.frames[Recorder.F_T] + sc._replay_render_time()
	_ok(meshes[1].transform.basis.is_equal_approx(Basis(root.get_node("ColonyPhysics").AXIS, -root.get_node("ColonyPhysics").OMEGA * t_now)), "慣性系の帯のノードが、いまの時刻の分だけ回る")
	# 別の記録に替えると、まとめと帯を作り直す
	var old_text: String = sc._debrief_label.text
	var short: PackedFloat64Array = sc.recorder.frames().slice(0, Recorder.STRIDE * 40)
	sc.replay_start(short, {"aircraft": sc.aircraft_type}, "検査")
	_ok(sc.debrief_on and sc._debrief_label.text != old_text and sc._debrief_drawn_t < 0.0, "別の記録に替えると、まとめを作り直す")
	sc._process(0.016)
	var alt := ev.duplicate()
	alt.alt_pressed = true
	sc._unhandled_input(alt)
	_ok(sc.debrief_on, "Alt+8(機体の選択)では切り替えない")
	var heads: Array = sc._debrief_heads
	_ok(sc.debrief_mode == 1 and heads.size() == 2 and heads[0].visible and heads[1].visible, "最初の 8 は「両方」(本体と先頭)")
	sc._unhandled_input(ev)
	_ok(sc.debrief_mode == 2 and meshes[0].visible and heads[0].visible and not meshes[1].visible and not heads[1].visible and sc._debrief_label.visible, "次は「地面から見た帯だけ」")
	sc._unhandled_input(ev)
	_ok(sc.debrief_mode == 3 and not meshes[0].visible and not heads[0].visible and meshes[1].visible and heads[1].visible, "次は「慣性系の帯だけ」")
	sc._unhandled_input(ev)
	_ok(not sc.debrief_on and sc.debrief_mode == 0 and not meshes[0].visible and not meshes[1].visible and not sc._debrief_label.visible, "もう一度で OFF")
	sc._unhandled_input(ev)
	_ok(sc.debrief_mode == 1, "また 8 で「両方」")
	# 先頭は、毎フレーム、補間した位置まで伸びる(本体は間引く)。機体の後ろに離れる。直線の記録(150 m/s)で試す
	var syn := PackedFloat64Array()
	for i in 601:
		syn.append_array(_frame(1000.0 + float(i) / 30.0, Vector3(float(i) * 5.0, -2000.0, 0.0), Vector3(150.0, 0.0, 0.0), Quaternion(Vector3.UP, -PI / 2.0), Recorder.FLAG_CUT if i == 0 else 0))      # 機首 = +X
	sc.replay_start(syn, {"aircraft": sc.aircraft_type}, "検査(直線)")
	sc._cam_select(ReplayCamera.CHASE)                            # 一人称では矢じりを描かないので、追尾にする
	sc._process(0.016)
	_ok(sc.debrief_mode == 1 and sc._debrief_body_t == -INF, "再生の始め(まだ動いていない)は、帯が無い")
	sc._replay.time = 10.0
	sc._debrief_drawn_ms = 0
	sc._process(0.016)
	var head_v: PackedVector3Array = (heads[0].mesh as ArrayMesh).surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	_ok(head_v.size() > 0, "先頭が描かれる(矢じりつき。頂点 %d)" % head_v.size())
	var tip_x := -INF
	for v in head_v:
		tip_x = maxf(tip_x, v.x)
	var plane_x: float = sc._replay_render_time() * 150.0                    # 機体の表示の位置(描画の時刻)
	var expect_gap: float = sc._cam_len_scale * ReplayCamera.BASE_LEN * 0.5 + sc.DEBRIEF_GAP_M
	_ok(absf((plane_x - tip_x) - expect_gap) < 3.0, "矢じりの先は、機体の中心から %.1f m 後ろ(機体の半分 + %.0f m。実測 %.1f)" % [expect_gap, sc.DEBRIEF_GAP_M, plane_x - tip_x])
	var body_t0: float = sc._debrief_body_t
	sc._replay.time += 0.03
	sc._process(0.016)
	var head_v2: PackedVector3Array = (heads[0].mesh as ArrayMesh).surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	_ok(sc._debrief_body_t == body_t0 and head_v2 != head_v, "再生が少し進むと、本体はそのまま、先頭だけ描き直される")
	# 逆再生(少し戻す): 本体を作り直すとき、いまより手前で止めるので、先頭が消えない
	sc._replay.time = 9.6
	sc._debrief_drawn_ms = 0
	sc._process(0.016)
	var head_v4: PackedVector3Array = (heads[0].mesh as ArrayMesh).surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	_ok(head_v4.size() > 0, "戻しても、先頭が消えない")
	# 一人称(Cockpit)では、矢じりを描かない(頂点が減る)
	sc._cam_select(ReplayCamera.COCKPIT)
	sc._process(0.016)
	var hm: ArrayMesh = heads[0].mesh
	var head_v3: PackedVector3Array = hm.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] if hm.get_surface_count() > 0 else PackedVector3Array()      # 面が無い = 1 点だけで、矢じりも無い
	_ok(head_v3.size() < head_v2.size(), "一人称では矢じりが無い(頂点 %d → %d)" % [head_v2.size(), head_v3.size()])
	sc.replay_toggle()
	_ok(not sc.replay_mode and not sc.debrief_on and not meshes[0].visible and not sc._debrief_label.visible, "再生を抜けると消える")
	sc.queue_free()
