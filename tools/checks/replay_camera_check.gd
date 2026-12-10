extends SceneTree
## JP: リプレイのカメラワーク(scripts/replay_camera.gd・replay_camera_track.gd。SPECS/replay.md R3)の検査(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/replay_camera_check.gd
##
## 確かめること:
##  1. リグの幾何: Cockpit・Chase・Broad(真横)・Lead(前)・Oval(周期)・Orbit(軸のまわり)・Fly-by(区間ごとに固定・左右が替わる)。どれも機体を見る
##  2. ズームの種類(Cockpit・Fly-by は画角、ほかは距離)と範囲、blend の端
##  3. カメラ・トラック: キーの置き換え・ブレンド(mix)・Delete(take_after)・ズームだけの変更
##  4. JSON の往復と、壊れた入力に落ちない
##  5. 自動生成: 強いロール = Orbit、接地 = Fly-by、離陸 = Broad、墜落 = Fly-by。カットの最短・昇順

const Cam = preload("res://scripts/replay_camera.gd")
const Track = preload("res://scripts/replay_camera_track.gd")
const Recorder = preload("res://scripts/replay_recorder.gd")
const Player = preload("res://scripts/replay_player.gd")

var _failed := 0


func _initialize() -> void:
	_main()


func _phys() -> Node:
	return root.get_node("ColonyPhysics")        # --script の検査では、自動で読み込まれるノードを、名前では呼べない


func _ok(cond: bool, msg: String) -> void:
	if not cond:
		_failed += 1
		print("NG: ", msg)


func _main() -> void:
	await process_frame
	Cam.physics = _phys()
	_test_rigs()
	_test_flyby()
	_test_flyby_cut()
	_test_zoom_blend()
	_test_track()
	_test_fx_speed()
	_test_json()
	_test_generate()
	print("カメラワークのチェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)


## 直線飛行する記録(x 方向 100 m/s。コロニーの床の上 50 m)。events: 関数 (t, フレーム) → フレームのフラグ・角速度を書き換える
func _straight_player(duration: float, events := Callable()) -> Player:
	var f := PackedFloat64Array()
	var n := int(duration * 30.0) + 1
	for i in n:
		var t := float(i) / 30.0
		var fr := PackedFloat64Array()
		fr.resize(Recorder.STRIDE)
		fr[Recorder.F_T] = t
		fr[Recorder.F_POS] = 100.0 * t
		fr[Recorder.F_POS + 1] = 2950.0
		fr[Recorder.F_VEL] = 100.0
		fr[Recorder.F_QUAT + 3] = 1.0
		if i == 0:
			fr[Recorder.F_FLAGS] = float(Recorder.FLAG_CUT)
		if events.is_valid():
			events.call(t, fr)
		f.append_array(fr)
	var p := Player.new()
	p.load_frames(f, {})
	return p


func _basis_x() -> Basis:
	return Basis.looking_at(Vector3.RIGHT, _phys().up_at(Vector3(0.0, 2950.0, 0.0)))     # 機首 = +x、上 = コロニーの上(軸の向き)


func _test_rigs() -> void:
	var pos := Vector3(500.0, 2950.0, 0.0)
	var up: Vector3 = _phys().up_at(pos)
	var b := _basis_x()
	var nose := -b.z
	var f := Cam.heading(nose, up, b.y)
	var r := f.cross(up).normalized()
	_ok((f - Vector3.RIGHT).length() < 1e-4, "水平の向き = +x(%s)" % str(f))
	var xc := Cam.compute(Cam.COCKPIT, pos, b, 0.0, 1.0)
	_ok(xc.origin.is_equal_approx(pos) and xc.basis.is_equal_approx(b), "Cockpit は機体そのまま")
	var ch := Cam.compute(Cam.CHASE, pos, b, 0.0, 1.0, null, 5.0, 26.0)
	_ok((ch.origin - pos).dot(nose) < -25.0 and (ch.origin - pos).dot(up) > 4.0, "Chase は後ろ・上")
	var chz := Cam.compute(Cam.CHASE, pos, b, 0.0, 0.5, null, 5.0, 26.0)
	_ok(absf((chz.origin - pos).length() - 0.5 * (ch.origin - pos).length()) < 1e-3, "Chase の距離は倍率に比例")
	# Chase の左斜め後ろ・右斜め後ろ: 距離は Chase と同じ、機体の上向きの軸のまわりに ±CHASE_SIDE_DEG 振れる
	var cl := Cam.compute(Cam.CHASE_L, pos, b, 0.0, 1.0, null, 5.0, 26.0)
	var cr := Cam.compute(Cam.CHASE_R, pos, b, 0.0, 1.0, null, 5.0, 26.0)
	_ok(absf((cl.origin - pos).length() - (ch.origin - pos).length()) < 1e-3 and absf((cr.origin - pos).length() - (ch.origin - pos).length()) < 1e-3, "Chase L / R は、Chase と同じ距離")
	var side_l := (cl.origin - pos).dot(basis_right(b))
	var side_r := (cr.origin - pos).dot(basis_right(b))
	_ok(side_l < -5.0 and side_r > 5.0 and absf(side_l + side_r) < 1e-3, "Chase L は機体の左、R は右(%.1f / %.1f m)" % [side_l, side_r])
	_ok((cl.origin - pos).dot(nose) < -20.0 and (cr.origin - pos).dot(nose) < -20.0 and (cl.origin - pos).dot(up) > 4.0, "どちらも後ろ・上")
	for cx in [cl, cr]:
		_ok(((pos - cx.origin).normalized()).dot(-cx.basis.z) > 0.95, "Chase L / R は機体の方を向く")
	_ok(Cam.key_of(Cam.CHASE_L) == 2 and Cam.key_of(Cam.CHASE_R) == 2 and Cam.key_of(Cam.FLYBY) == 7 and Cam.key_of(Cam.COCKPIT) == 1, "数字キーの番号(Chase L / R は 2)")
	_ok(Cam.next_chase(Cam.CHASE) == Cam.CHASE_L and Cam.next_chase(Cam.CHASE_L) == Cam.CHASE_R and Cam.next_chase(Cam.CHASE_R) == Cam.CHASE and Cam.next_chase(Cam.BROAD) == Cam.CHASE, "2 のキーの巡回: Chase → L → R → Chase。ほかからは Chase")
	_ok(Cam.COUNT == 9 and Cam.KEY_COUNT == 7 and Cam.NAMES.size() == Cam.COUNT, "種類の数")
	for kind in [Cam.BROAD, Cam.LEAD, Cam.OVAL, Cam.ORBIT]:
		var x := Cam.compute(kind, pos, b, 3.0, 1.0)
		var to_ac := (pos - x.origin).normalized()
		_ok((-x.basis.z).dot(to_ac) > 0.999, "%s は機体を見る" % Cam.name_of(kind))
	var br := Cam.compute(Cam.BROAD, pos, b, 0.0, 1.0)
	var o := br.origin - pos
	_ok(absf(o.dot(f)) < 1e-3 and absf(o.dot(r) - Cam.BROAD_SIDE) < 1e-3, "Broad は真横(右)に BROAD_SIDE")
	var br2 := Cam.compute(Cam.BROAD, pos, b, 0.0, 2.0)
	_ok(absf((br2.origin - pos).dot(r) - 2.0 * Cam.BROAD_SIDE) < 1e-3, "Broad の距離は scale に比例")
	var ld := Cam.compute(Cam.LEAD, pos, b, 0.0, 1.0)
	_ok((ld.origin - pos).dot(f) > Cam.LEAD_FRONT - 0.01, "Lead は前")
	var o0 := Cam.compute(Cam.OVAL, pos, b, 0.0, 1.0).origin - pos
	var o1 := Cam.compute(Cam.OVAL, pos, b, Cam.OVAL_PERIOD * 0.25, 1.0).origin - pos
	var o2 := Cam.compute(Cam.OVAL, pos, b, Cam.OVAL_PERIOD * 0.5, 1.0).origin - pos
	var o3 := Cam.compute(Cam.OVAL, pos, b, Cam.OVAL_PERIOD * 0.75, 1.0).origin - pos
	var o4 := Cam.compute(Cam.OVAL, pos, b, Cam.OVAL_PERIOD, 1.0).origin - pos
	_ok(o0.dot(f) < -Cam.OVAL_A + 0.01, "Oval: 0 = 後ろ")
	_ok(o1.dot(r) > Cam.OVAL_B - 0.01 and absf(o1.dot(f)) < 0.1, "Oval: 1/4 = 右")
	_ok(o2.dot(f) > Cam.OVAL_A - 0.01, "Oval: 1/2 = 前")
	_ok(o3.dot(r) < -Cam.OVAL_B + 0.01, "Oval: 3/4 = 左")
	_ok(o0.is_equal_approx(o4), "Oval は周期で戻る")
	var ob0 := Cam.compute(Cam.ORBIT, pos, b, 0.0, 1.0)
	var ob1 := Cam.compute(Cam.ORBIT, pos, b, Cam.ORBIT_PERIOD * 0.25, 1.0)
	_ok((ob0.origin - pos).dot(b.y) > Cam.ORBIT_RADIUS - 0.01 and ob0.basis.y.dot(b.y) > 0.8, "Orbit: 0 = 機体の上側・画面の上 = 機体の上寄り")
	_ok((ob1.origin - pos).dot(b.x) > Cam.ORBIT_RADIUS - 0.01 and ob1.basis.y.dot(b.x) > 0.8, "Orbit: 1/4 = 機体の右側・画面の上 = 機体の右寄り(水平線が回る)")
	_ok(absf((ob0.origin - pos).dot(nose) + Cam.ORBIT_BACK) < 1e-3, "Orbit は後方 ORBIT_BACK")


func _test_flyby() -> void:
	var pl := _straight_player(40.0)
	var pos := Vector3(1000.0, 2950.0, 0.0)
	var up: Vector3 = _phys().up_at(pos)
	var b := _basis_x()
	var seg := Cam.FLYBY_SHOT_S
	var a1 := Cam.compute(Cam.FLYBY, Vector3(100.0 * 1.0, 2950.0, 0.0), b, 1.0, 1.0, pl).origin
	var a2 := Cam.compute(Cam.FLYBY, Vector3(100.0 * 4.0, 2950.0, 0.0), b, 4.0, 1.0, pl).origin
	_ok(a1.is_equal_approx(a2), "同じ区間のアンカーは動かない(%s / %s)" % [str(a1), str(a2)])
	var a3 := Cam.compute(Cam.FLYBY, Vector3(100.0 * (seg + 1.0), 2950.0, 0.0), b, seg + 1.0, 1.0, pl).origin
	_ok(not a1.is_equal_approx(a3) and a3.x > a1.x + 300.0, "次の区間では、先へ置き直す")
	# アンカーは、その区間の FLYBY_PASS の時刻の機体の脇(左右は区間ごとに替わる)
	var pass_x := 100.0 * Cam.FLYBY_PASS * seg
	_ok(absf(a1.x - pass_x) < 1.0, "アンカーは、機体が通る位置(x=%.1f / %.1f)" % [a1.x, pass_x])
	var r := Vector3.RIGHT.cross(up).normalized()
	_ok(absf((a1 - Vector3(pass_x, 2950.0, 0.0)).dot(r) - Cam.FLYBY_SIDE) < 1.0, "区間 0 は右側")
	_ok((a3 - Vector3(100.0 * (1.0 + Cam.FLYBY_PASS) * seg, 2950.0, 0.0)).dot(r) < -Cam.FLYBY_SIDE + 1.0, "区間 1 は左側")
	var x := Cam.compute(Cam.FLYBY, Vector3(100.0 * 4.0, 2950.0, 0.0), b, 4.0, 1.0, pl)
	_ok((-x.basis.z).dot((Vector3(400.0, 2950.0, 0.0) - x.origin).normalized()) > 0.999, "Fly-by は機体を見る")
	# 時刻だけで決まる(巻き戻しても同じ)
	var again := Cam.compute(Cam.FLYBY, Vector3(100.0 * 4.0, 2950.0, 0.0), b, 4.0, 1.0, pl).origin
	_ok(again.is_equal_approx(a2), "同じ時刻なら同じ結果(シーク・巻き戻しで崩れない)")


## 不連続(墜落 → 再スタート)をまたぐと、Fly-by の通過点が、離れた別の場所にならない
func _test_flyby_cut() -> void:
	var ev := func(t: float, fr: PackedFloat64Array) -> void:
		if t >= 8.0:
			fr[Recorder.F_POS] = 100000.0 + 100.0 * (t - 8.0)       # 8 秒で、10 万 m 先へ飛ぶ(再スタート)
			if absf(t - 8.0) < 1e-6:
				fr[Recorder.F_FLAGS] = float(int(fr[Recorder.F_FLAGS]) | Recorder.FLAG_CUT)
	var pl := _straight_player(20.0, ev)
	_ok(absf(pl.segment_start(3.0) - 0.0) < 1e-6 and absf(pl.segment_start(12.0) - 8.0) < 0.04, "連続した区間の始まり(%.2f / %.2f)" % [pl.segment_start(3.0), pl.segment_start(12.0)])
	var b := _basis_x()
	var a_before := Cam.compute(Cam.FLYBY, Vector3(700.0, 2950.0, 0.0), b, 7.0, 1.0, pl).origin       # 区間 1(6〜12 秒)の前半
	var a_after := Cam.compute(Cam.FLYBY, Vector3(100100.0, 2950.0, 0.0), b, 9.0, 1.0, pl).origin
	_ok(absf(a_before.x - 700.0) < 400.0, "切れる前のアンカーは、手前の側(%.0f)" % a_before.x)
	_ok(absf(a_after.x - 100000.0) < 600.0, "切れた後のアンカーは、後ろの側(%.0f)。km 単位で離れた場所に置かない" % a_after.x)


func _test_zoom_blend() -> void:
	_ok(Cam.zooms_by_fov(Cam.COCKPIT) and Cam.zooms_by_fov(Cam.FLYBY) and not Cam.zooms_by_fov(Cam.BROAD), "画角でズームする種類")
	_ok(Cam.zoom_limits(Cam.BROAD) == Vector2(Cam.ZOOM_DIST_MIN, Cam.ZOOM_DIST_MAX) and Cam.zoom_limits(Cam.COCKPIT) == Vector2(Cam.ZOOM_FOV_MIN, Cam.ZOOM_FOV_MAX), "ズームの範囲")
	var a := Transform3D(Basis.IDENTITY, Vector3.ZERO)
	var b := Transform3D(Basis(Vector3.UP, 1.0), Vector3(10.0, 0.0, 0.0))
	_ok(Cam.blend(a, b, 0.0).origin.is_equal_approx(a.origin) and Cam.blend(a, b, 1.0).origin.is_equal_approx(b.origin), "blend の端")
	_ok(absf(Cam.blend(a, b, 0.5).origin.x - 5.0) < 1e-4, "blend の中間(smoothstep の 0.5 = 0.5)")
	_ok(Cam.name_of(99) == "?" and Cam.name_of(Cam.OVAL) == "Oval", "名前")


func _test_track() -> void:
	var t := Track.new()
	_ok(t.is_empty(), "最初は空")
	_ok(t.evaluate(5.0)["kind"] == Cam.CHASE, "空のトラックは Chase")
	t.set_key(0.0, Cam.CHASE, 1.0, 0.0)
	t.set_key(10.0, Cam.BROAD, 1.5, 2.0)
	t.set_key(20.0, Cam.OVAL, 1.0, 0.0)
	_ok(t.keys.size() == 3, "3 キー")
	var e := t.evaluate(5.0)
	_ok(e["kind"] == Cam.CHASE and e["mix"] == 1.0, "5 秒は Chase")
	e = t.evaluate(11.0)
	_ok(e["kind"] == Cam.BROAD and e["from_kind"] == Cam.CHASE and absf(float(e["mix"]) - 0.5) < 1e-6, "11 秒は Chase → Broad の途中(mix 0.5)")
	e = t.evaluate(12.5)
	_ok(e["kind"] == Cam.BROAD and e["mix"] == 1.0 and absf(float(e["dist"]) - 1.5) < 1e-9, "ブレンドが終われば mix 1")
	e = t.evaluate(20.0)
	_ok(e["kind"] == Cam.OVAL and e["mix"] == 1.0, "ブレンド 0 はカット")
	e = t.evaluate(-3.0)
	_ok(e["kind"] == Cam.CHASE, "先頭より前は先頭のキー")
	# 置き換え
	t.set_key(10.1, Cam.LEAD, 1.0, 1.0)
	_ok(t.keys.size() == 3 and t.evaluate(10.5)["kind"] == Cam.LEAD, "近いキーは置き換わる")
	# Delete: いまの時刻より後のキーを取り除く
	var saved := t.take_after(5.0)
	_ok(t.keys.size() == 1 and saved.size() == 2, "5 秒より後のキーを取り除く")
	t.set_key(8.0, Cam.ORBIT, 1.0, 1.0)
	_ok(t.keys.size() == 2 and float(t.keys[1]["t"]) == 8.0, "取り除いたあと、新しいキーを足せる")
	# ズームだけの変更
	var z := Track.new()
	z.set_key(0.0, Cam.BROAD, 1.0, 0.5)
	z.set_zoom(0.1, Cam.BROAD, 2.0)
	_ok(z.keys.size() == 1 and absf(float(z.keys[0]["dist"]) - 2.0) < 1e-9 and float(z.keys[0]["blend"]) == 0.5, "近いキーの dist だけ変わる(ブレンドは保つ)")
	z.set_zoom(5.0, Cam.BROAD, 1.2)
	_ok(z.keys.size() == 2 and float(z.keys[1]["blend"]) < 1.0, "離れていれば新しいキー(短いブレンド)")


## 演出の速さ(スロー・早送り)。キーの speed。編集用の速さとは別(トラックにだけ入る)
func _test_fx_speed() -> void:
	var t := Track.new()
	_ok(float(t.evaluate(1.0)["speed"]) == 1.0, "空のトラックは 1 倍")
	t.set_key(0.0, Cam.CHASE, 1.0, 0.0)
	t.set_speed(5.0, Cam.CHASE, 1.0, 0.5)
	_ok(t.keys.size() == 2 and float(t.keys[1]["speed"]) == 0.5 and float(t.keys[1]["blend"]) > 0.0, "離れた時刻には、速さだけ違う新しいキー")
	_ok(float(t.evaluate(4.0)["speed"]) == 1.0 and float(t.evaluate(8.0)["speed"]) == 0.5, "速さは、キーの時刻から変わる")
	var mid := float(t.evaluate(5.2)["speed"])
	_ok(mid < 1.0 and mid > 0.5, "速さは、ブレンドの間に移る(%.2f)" % mid)
	t.set_speed(5.1, Cam.CHASE, 1.0, 2.0)
	_ok(t.keys.size() == 2 and float(t.keys[1]["speed"]) == 2.0, "近いキーは、速さだけ変わる")
	t.set_speed(9.0, Cam.CHASE, 1.0, 100.0)
	_ok(float(t.keys[2]["speed"]) == Track.FX_MAX, "範囲(FX_MAX)に収める")
	var u := Track.new()
	_ok(u.from_json(t.to_json()) == 3 and u.keys == t.keys, "速さも JSON の往復で残る")
	var old := Track.new()
	old.from_json("{\"format\": 1, \"keys\": [{\"t\": 0, \"kind\": 1}]}")
	_ok(float(old.keys[0]["speed"]) == 1.0, "speed の無い古いキーは 1 倍")
	var z := Track.new()
	z.set_key(0.0, Cam.BROAD, 1.0, 0.0, 0.5)
	z.set_zoom(6.0, Cam.BROAD, 1.5)
	_ok(float(z.keys[1]["speed"]) == 0.5, "ズームで足したキーは、その時の速さを引き継ぐ")


func _test_json() -> void:
	var t := Track.new()
	t.set_key(1.0, Cam.BROAD, 1.5, 1.0)
	t.set_key(4.0, Cam.FLYBY, 0.5, 0.0)
	var u := Track.new()
	_ok(u.from_json(t.to_json()) == 2 and u.keys == t.keys, "JSON の往復")
	# コメント(1 行)
	t.comment = "離陸\nから着陸"
	_ok(u.from_json(t.to_json()) == 2 and u.comment == "離陸 から着陸", "コメントは JSON の往復で残る(改行は空白に)")
	var nc := Track.new()
	nc.from_json("{\"format\": 1, \"keys\": [{\"t\": 0, \"kind\": 1}]}")
	_ok(nc.comment == "" and not nc.to_json().contains("comment"), "コメントの無い古いファイルは空。空のコメントは書かない")
	nc.comment = "x"
	nc.clear()
	_ok(nc.comment == "" and nc.is_empty(), "clear はコメントも消す")
	t.comment = ""
	# 書き出しの区間(R6): 往復・未指定・clear・範囲の収め方・壊れた値
	var rg := Track.new()
	rg.set_key(0.0, 1, 1.0)
	_ok(rg.in_t < 0.0 and rg.out_t < 0.0 and not rg.to_json().contains("\"in\"") and rg.export_range(60.0) == Vector2(0.0, 60.0), "区間の既定は未指定(全体)。JSON に書かない")
	rg.in_t = 10.0
	rg.out_t = 25.5
	var rg2 := Track.new()
	_ok(rg2.from_json(rg.to_json()) == 1 and rg2.in_t == 10.0 and rg2.out_t == 25.5, "区間は JSON の往復で残る")
	_ok(rg2.export_range(60.0) == Vector2(10.0, 25.5) and rg2.export_range(20.0) == Vector2(10.0, 20.0), "区間は記録の長さへ収める")
	rg2.in_t = 30.0
	rg2.out_t = 5.0
	_ok(rg2.export_range(60.0) == Vector2(30.0, 30.0), "アウトがイン以前なら空の区間")
	var rpath := "user://replay_camera_check_range.cam"
	rg.save(rpath)
	var ri: Dictionary = preload("res://scripts/replay_file.gd").track_info(rpath)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(rpath))
	_ok(float(ri["in"]) == 10.0 and float(ri["out"]) == 25.5, "track_info が区間を読む")
	_ok(rg2.from_json("{\"format\": 1, \"keys\": [], \"in\": -5, \"out\": \"x\"}") == 0 and rg2.in_t < 0.0 and rg2.out_t < 0.0, "壊れた区間は未指定")
	rg.clear()
	_ok(rg.in_t < 0.0 and rg.out_t < 0.0, "clear は区間も消す")
	# O 由来の印(auto。user のメモ 2026-12-08): generate が付ける・往復で残る・set_key で外れる・古いファイル(印なし)は手動・表示用の評価
	var at := Track.new()
	at.keys = Track.generate(_straight_player(30.0))
	_ok(at.keys.size() >= 2 and at.auto_count() == at.keys.size(), "generate のキーは全部 O 由来(%d 個)" % at.keys.size())
	_ok(at.auto_ordinal(0) == 1 and at.auto_ordinal(1) == 2 and at.auto_ordinal(99) == 0, "O 由来の通し番号は 1 始まり")
	var at2 := Track.new()
	_ok(at2.from_json(at.to_json()) == at.keys.size() and at2.auto_count() == at.keys.size(), "auto は JSON の往復で残る")
	_ok(bool(at2.evaluate(0.1)["auto"]) and int(at2.evaluate(0.1)["index"]) == 0, "evaluate が、いまのキーの由来と番号を返す")
	var t_mid := float(at2.keys[1]["t"]) + 0.01
	at2.set_key(t_mid, 3, 1.0)
	_ok(not bool(at2.evaluate(t_mid + 0.1)["auto"]) and at2.auto_count() == at.keys.size() - 1, "set_key で置き換えたキーは、手動になる")
	var at3 := Track.new()
	_ok(at3.from_json("{\"format\": 1, \"keys\": [{\"t\": 0, \"kind\": 1}, {\"t\": 3, \"kind\": 2, \"auto\": \"yes\"}]}") == 2 and at3.auto_count() == 0, "印の無い(または bool でない)キーは手動")
	var az := Track.new()
	az.keys = Track.generate(_straight_player(30.0))
	var mid_t := float(az.keys[0]["t"]) + 1.0
	var mid_kind := int(az.evaluate(mid_t)["kind"])
	az.set_zoom(mid_t, mid_kind, 2.0)
	az.set_speed(mid_t + 0.5, mid_kind, 2.0, 0.5)
	_ok(az.auto_count() == az.keys.size() and az.keys.size() > 2, "O のカットの途中のズーム・演出の速さは、O 由来のまま(キー %d 個)" % az.keys.size())
	at3.set_zoom(0.0, 1, 2.0)
	_ok(at3.auto_count() == 0 and not Track.new().evaluate(1.0)["auto"] and int(Track.new().evaluate(1.0)["index"]) == -1, "空のトラックの評価は手動・番号 -1")
	var tl_script := preload("res://scripts/replay_timeline.gd")
	var fw := func(text: String) -> float: return float(text.length()) * 7.0
	_ok(tl_script.pick_label(1, true, 200.0, fw) == "O Chase" and tl_script.pick_label(3, false, 200.0, fw) == "4 Lead", "ラベル: 広い帯は、由来 + 番号 + 名前")
	_ok(tl_script.pick_label(1, true, 55.0, fw) == "O 2" and tl_script.pick_label(3, false, 40.0, fw) == "4", "ラベル: 狭くなると、番号だけ(O は「O 番号」)に省略(番号は 1 始まり)")
	_ok(tl_script.pick_label(1, true, 20.0, fw) == "O" and tl_script.pick_label(1, true, 10.0, fw) == "", "ラベル: さらに狭いと「O」だけ、入らなければ無し")
	_ok(Cam.cuts_instead_of_blending(Cam.COCKPIT, Cam.CHASE) and Cam.cuts_instead_of_blending(Cam.BROAD, Cam.COCKPIT) and not Cam.cuts_instead_of_blending(Cam.CHASE, Cam.BROAD), "一人称との切り替えはカット(機体の内部を通らない)。それ以外は、なめらかに混ぜる")
	# 時刻のずらし(2026-12-09): 往復・互換・clear・範囲
	var ck := Track.new()
	_ok(ck.clock_offset == 0.0 and not ck.to_json().contains("clock_offset"), "ずらしの既定は 0(JSON に書かない)")
	ck.shift_clock(3600.0)
	ck.shift_clock(86400.0 - 1800.0)
	_ok(is_equal_approx(ck.clock_offset, 1800.0), "shift_clock は足して 1 日の中に収める(3600 + 84600 → 1800)")
	ck.clock_offset = 7200.0
	var ck2 := Track.new()
	_ok(ck2.from_json(ck.to_json()) == 0 and is_equal_approx(ck2.clock_offset, 7200.0), "ずらしは JSON の往復で残る")
	ck2.shift_clock(86400.0)
	_ok(is_equal_approx(ck2.clock_offset, 7200.0), "ずらしは 1 日の中に収める(86400 秒足しても同じ)")
	_ok(ck2.from_json("{\"format\": 1, \"keys\": [], \"clock_offset\": \"x\"}") == 0 and ck2.clock_offset == 0.0, "壊れたずらしは 0")
	ck2.clock_offset = 100.0
	ck2.clear()
	_ok(ck2.clock_offset == 0.0, "clear はずらしも消す")
	var junk := Track.new()
	_ok(junk.from_json("これは JSON でない") == -1, "壊れた JSON は -1")
	_ok(junk.from_json("{\"format\": 99, \"keys\": []}") == -1, "形式の版違いは -1")
	_ok(junk.from_json("{\"format\": 1, \"keys\": \"x\"}") == -1, "keys が配列でない")
	var mixed := "{\"format\": 1, \"keys\": [5, {\"t\": \"a\", \"kind\": 1}, {\"t\": -3, \"kind\": 1}, {\"t\": 1, \"kind\": 99}, {\"t\": 2, \"kind\": 2, \"dist\": 99, \"blend\": -5}, {\"t\": 1, \"kind\": 3}]}"
	var n := junk.from_json(mixed)
	_ok(n == 2, "壊れたキーは捨てる(読めたのは %d)" % n)
	_ok(junk.keys.size() == 2 and float(junk.keys[0]["t"]) == 1.0 and float(junk.keys[1]["dist"]) == 6.0 and float(junk.keys[1]["blend"]) == 0.0, "昇順・dist と blend は範囲へ収める")
	var path := "user://replay_camera_check.cam"
	_ok(t.save(path) == OK and not FileAccess.file_exists(path + ".tmp"), "保存(一時ファイルが残らない)")
	var w := Track.new()
	_ok(w.load_file(path) and w.keys == t.keys, "ファイルの往復")
	_ok(not Track.new().load_file("user://no_such.cam"), "無いファイルは false")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _test_generate() -> void:
	# 0〜2 秒 接地 / 2 秒に離陸 / 10〜13 秒に強いロール / 20 秒に接地 / 30 秒に墜落
	var ev := func(t: float, fr: PackedFloat64Array) -> void:
		var flags := int(fr[Recorder.F_FLAGS])
		if t < 2.0 or (t >= 20.0 and t < 25.0):
			flags |= Recorder.FLAG_WOW
		if t >= 30.0:
			flags |= Recorder.FLAG_CRASHED
		fr[Recorder.F_FLAGS] = float(flags)
		if t >= 10.0 and t <= 13.0:
			fr[Recorder.F_OMEGA] = 3.0
	var pl := _straight_player(40.0, ev)
	var keys := Track.generate(pl)
	_ok(not keys.is_empty() and float(keys[0]["t"]) == 0.0 and int(keys[0]["kind"]) == Cam.CHASE, "最初は t=0 の Chase")
	var sorted := true
	var min_gap := 1e9
	for i in range(1, keys.size()):
		if float(keys[i]["t"]) <= float(keys[i - 1]["t"]):
			sorted = false
		min_gap = minf(min_gap, float(keys[i]["t"]) - float(keys[i - 1]["t"]))
	_ok(sorted, "昇順")
	_ok(min_gap >= Track.MIN_SHOT_S - 1e-6, "どのカットも MIN_SHOT_S 以上(最短 %.1f)" % min_gap)
	_ok(_has_kind_in(keys, Cam.BROAD, 2.0, 7.0), "離陸(2 秒)の後に Broad")
	_ok(_has_kind_in(keys, Cam.ORBIT, 10.0, 14.0), "強いロール(10〜13 秒)に Orbit")
	_ok(_has_kind_in(keys, Cam.FLYBY, 18.0, 24.0), "接地(20 秒)の前後に Fly-by")
	_ok(_has_kind_in(keys, Cam.FLYBY, 27.0, 34.0), "墜落(30 秒)の前後に Fly-by")
	var cut_flyby := true
	for k in keys:
		if int(k["kind"]) == Cam.FLYBY and float(k["blend"]) != 0.0:
			cut_flyby = false
	_ok(cut_flyby, "Fly-by へは、カットで入る")
	_ok(Track.generate(null).is_empty(), "プレーヤーが無ければ空")
	# 事件が無ければ、CYCLE の順に、MAX_SHOT_S ごとに替わる
	var calm := Track.generate(_straight_player(30.0))
	_ok(calm.size() >= 3, "穏やかな飛行でも、カットが替わる(%d)" % calm.size())
	for i in range(1, calm.size()):
		_ok(int(calm[i]["kind"]) != int(calm[i - 1]["kind"]), "続けて同じ種類にならない(%d)" % i)


func _has_kind_in(keys: Array, kind: int, a: float, b: float) -> bool:
	for k in keys:
		if int(k["kind"]) == kind and float(k["t"]) >= a and float(k["t"]) <= b:
			return true
	return false


func basis_right(b: Basis) -> Vector3:
	return b.x
