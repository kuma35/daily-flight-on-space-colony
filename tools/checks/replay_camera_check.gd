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
	_test_json()
	_test_looks()
	_test_spots()
	_test_generate()
	print("カメラワークのチェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)


## 直線飛行する記録(x 方向 100 m/s。コロニーの地面の上 50 m)。events: 関数 (t, フレーム) → フレームのフラグ・角速度を書き換える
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
	_ok(Cam.next_chase(Cam.CHASE) == Cam.CHASE_L and Cam.next_chase(Cam.CHASE_L) == Cam.CHASE_R and Cam.next_chase(Cam.CHASE_R) == Cam.FREE and Cam.next_chase(Cam.FREE) == Cam.CHASE and Cam.next_chase(Cam.BROAD) == Cam.CHASE, "2 のキーの巡回: Chase → L → R → Free → Chase。ほかからは Chase")
	_ok(Cam.COUNT == 14 and Cam.KEY_COUNT == 7 and Cam.NAMES.size() == Cam.COUNT, "種類の数")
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
	_ok(at.auto_ordinal(0) == 1 and at.auto_ordinal(1) == 2 and at.auto_ordinal(99) == 0, "R 由来の通し番号は 1 始まり")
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
	_ok(az.auto_count() == az.keys.size() and az.keys.size() > 2, "R のカットの途中のズームは、R 由来のまま(キー %d 個)" % az.keys.size())
	at3.set_zoom(0.0, 1, 2.0)
	_ok(at3.auto_count() == 0 and not Track.new().evaluate(1.0)["auto"] and int(Track.new().evaluate(1.0)["index"]) == -1, "空のトラックの評価は手動・番号 -1")
	var tl_script := preload("res://scripts/replay_timeline.gd")
	var fw := func(text: String) -> float: return float(text.length()) * 7.0
	_ok(tl_script.pick_label(1, true, 200.0, fw) == "R Chase" and tl_script.pick_label(3, false, 200.0, fw) == "4 Lead", "ラベル: 広い帯は、由来 + 番号 + 名前")
	_ok(tl_script.pick_label(1, true, 55.0, fw) == "R 2" and tl_script.pick_label(3, false, 40.0, fw) == "4", "ラベル: 狭くなると、番号だけ(R は「R 番号」)に省略(番号は 1 始まり)")
	_ok(tl_script.pick_label(1, true, 20.0, fw) == "R" and tl_script.pick_label(1, true, 10.0, fw) == "", "ラベル: さらに狭いと「R」だけ、入らなければ無し")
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


## 見回しの系列(トラックの `looks`)と、Free(機体のまわりを回る)
func _test_looks() -> void:
	var t := Track.new()
	_ok(t.look_at(5.0) == Vector2.ZERO, "見回しの無いトラックは 0")
	t.set_look(2.0, 10.0, 5.0)
	t.set_look(2.1, 20.0, 6.0)
	t.set_look(2.2, 30.0, 7.0)
	_ok(t.look_at(1.0) == Vector2.ZERO, "最初の記録より前は 0")
	_ok(absf(t.look_at(2.15).x - 25.0) < 1e-3 and absf(t.look_at(2.15).y - 6.5) < 1e-3, "間は線形(%s)" % str(t.look_at(2.15)))
	_ok(t.look_at(9.0) == Vector2(30.0, 7.0), "最後の記録より後は、最後の値")
	# 上書き: 先の古い記録を消して置く
	t.set_look(2.1, -40.0, 0.0)
	_ok(t.looks.size() == 2 and t.look_at(9.0) == Vector2(-40.0, 0.0), "先 LOOK_AHEAD 秒の古い記録を消して上書きする(%d)" % t.looks.size())
	# yaw は短い方の向きへ(±180° をまたぐ)
	var w := Track.new()
	w.set_look(0.0, 170.0, 0.0)
	w.set_look(1.0, -170.0, 0.0)
	_ok(absf(absf(w.look_at(0.5).x) - 180.0) < 1e-3, "±180° をまたぐ補間は、短い方(%.1f)" % w.look_at(0.5).x)
	# 終わり: いまの向きから、LOOK_EASE_S 秒で正面へ
	var e := Track.new()
	e.set_look(3.0, 60.0, 20.0)
	e.end_look(3.2, 60.0, 20.0)
	_ok(e.look_at(3.2) == Vector2(60.0, 20.0) and e.look_at(3.2 + Track.LOOK_EASE_S) == Vector2.ZERO and e.look_at(10.0) == Vector2.ZERO, "終わりは、正面へ戻して保つ")
	_ok(absf(e.look_at(3.2 + Track.LOOK_EASE_S * 0.5).x - 30.0) < 1e-3, "戻る途中は線形")
	# JSON の往復・古いファイル・壊れた項目
	var u := Track.new()
	_ok(u.from_json(e.to_json()) == 0 and u.looks.size() == e.looks.size() and u.look_at(3.2).is_equal_approx(Vector2(60.0, 20.0)), "見回しは JSON の往復で残る")
	var oldfmt := Track.new()
	oldfmt.from_json("{\"format\": 1, \"keys\": [{\"t\": 0, \"kind\": 1}]}")
	_ok(oldfmt.looks.is_empty() and not oldfmt.to_json().contains("looks"), "見回しの無い古いファイルは空。空は書かない")
	var bad := Track.new()
	bad.from_json("{\"format\": 1, \"keys\": [], \"looks\": [[1, 2, 3], [\"x\", 1, 1], [2], 5, [-1, 0, 0], [0.5, 400, 200]]}")
	_ok(bad.looks.size() == 2 and bad.look_at(0.5) == Vector2(40.0, 90.0), "壊れた項目は捨て、角度は範囲に収める(%d)" % bad.looks.size())
	# Delete(take_after)は、見回しも消す。clear も
	var d := Track.new()
	d.set_key(0.0, Cam.CHASE, 1.0, 0.0)
	d.set_look(1.0, 10.0, 0.0)
	d.set_look(5.0, 20.0, 0.0)
	d.take_after(3.0)
	_ok(d.looks.size() == 2 and d.look_at(100.0) == Vector2.ZERO and d.look_at(1.0) == Vector2(10.0, 0.0), "take_after は、後ろの見回しも消し、向いたまま残さず正面へ戻す")
	d.clear()
	_ok(d.looks.is_empty(), "clear は見回しも消す")
	# Free: 通常の追尾と同じ式で、見回しの向きに合わせて機体のまわりを回る
	var pos := Vector3(500.0, 2950.0, 0.0)
	var b := _basis_x()
	var f0 := Cam.compute(Cam.FREE, pos, b, 0.0, 1.0, null, 5.0, 26.0)
	var c0 := Cam.compute(Cam.CHASE, pos, b, 0.0, 1.0, null, 5.0, 26.0)
	_ok(f0.origin.is_equal_approx(c0.origin), "Free の見回し 0 は Chase と同じ位置")
	var f90 := Cam.compute(Cam.FREE, pos, b, 0.0, 1.0, null, 5.0, 26.0, 90.0, 0.0)
	_ok(absf((f90.origin - pos).length() - (c0.origin - pos).length()) < 1e-3 and (f90.origin - pos).dot(c0.origin - pos) < 0.1 * (c0.origin - pos).length_squared(), "見回し 90° で、機体のまわりを同じ距離で回る(真後ろから横へ)")
	_ok((-f90.basis.z).dot((pos - f90.origin).normalized()) > 0.9, "回っても、機体の方を向く")
	_ok(Cam.is_chase_like(Cam.FREE) and Cam.in_chase_group(Cam.FREE), "Free は距離を Chase と共有し、2 のキーの巡回に入る")
	_ok(Cam.key_text(Cam.FREE) == "2" and Cam.chip_of(Cam.FREE) == 1 and Cam.chip_of(Cam.CHASE_R) == 1 and Cam.chip_of(Cam.FLYBY) == 6, "凡例のチップの番号")


func _test_spots() -> void:
	var d = Track.new()
	var s0: int = d.add_spot(Vector3(100.0, -2500.0, 5.0))
	var s1: int = d.add_spot(Vector3(2000.0, 0.0, -2900.0))
	_ok(s0 == 0 and s1 == 1 and d.add_spot(Vector3(100.3, -2500.0, 5.0)) == 0 and d.spots.size() == 2, "固定点を足す(1 m 以内は同じ点)")
	d.set_key(0.0, Cam.CHASE, 1.0, 0.0)
	d.set_key(10.0, Cam.FIXED, 1.0, 0.0, 1.0, 1)
	d.set_key(20.0, Cam.FIXED, 1.0, 0.0, 1.0, 0)
	d.set_key(30.0, Cam.BROAD, 1.0, 0.0)
	_ok(int(d.evaluate(12.0)["spot"]) == 1 and int(d.evaluate(25.0)["spot"]) == 0 and not d.keys[0].has("spot") and not d.keys[3].has("spot"), "固定カメラのキーだけ、置き場所の番号を持つ")
	d.set_zoom(10.1, Cam.FIXED, 0.5)
	_ok(is_equal_approx(float(d.evaluate(10.5)["dist"]), 0.5) and int(d.evaluate(10.5)["spot"]) == 1, "ズームしても、置き場所を保つ")
	d.set_zoom(15.0, Cam.FIXED, 0.7)
	_ok(int(d.evaluate(15.5)["spot"]) == 1, "ズームのために足したキーも、置き場所を引き継ぐ")
	d.set_key(22.0, Cam.FIXED, 1.0, 1.0, 1.0, 1)
	var ev: Dictionary = d.evaluate(22.5)
	_ok(int(ev["from_spot"]) == 0 and int(ev["spot"]) == 1, "切り替えの最中は、前の置き場所も返す")
	var e = Track.new()
	_ok(e.from_json(d.to_json()) == d.keys.size() and e.spots.size() == 2 and e.spot_pos(1).is_equal_approx(Vector3(2000.0, 0.0, -2900.0)) and int(e.evaluate(12.0)["spot"]) == 1, "JSON の往復(spots と、キーの spot)")
	var bad = Track.new()
	_ok(bad.from_json('{"format":1,"keys":[{"t":0,"kind":10,"spot":3},{"t":5,"kind":1}],"spots":[[1,2,3]]}') == 1, "置き場所が無い固定カメラのキーは捨てる")
	_ok(bad.from_json('{"format":1,"keys":[{"t":0,"kind":10,"spot":1}],"spots":[[1,2,"x"],[4,5,6]]}') == 1 and bad.spot_pos(0) == Vector3.ZERO and bad.spot_pos(1) == Vector3(4, 5, 6), "壊れた固定点は原点にし、番号を保つ")
	var old = Track.new()
	_ok(old.from_json('{"format":1,"keys":[{"t":0,"kind":1}]}') == 1 and old.spots.is_empty(), "spots の無い古いファイルも読める")
	d.clear()
	_ok(d.spots.is_empty(), "clear は固定点も消す")
	# compute
	var pos := Vector3(500.0, 2950.0, 0.0)
	var fp := Vector3(0.0, 0.0, -2990.0)
	var fx := Cam.compute(Cam.FIXED, pos, _basis_x(), 0.0, 1.0, null, 5.0, 26.0, 0.0, 0.0, fp)
	_ok(fx.origin.is_equal_approx(fp) and (-fx.basis.z).dot((pos - fp).normalized()) > 0.999, "Fixed: 固定点から、機体を見る")
	_ok(Cam.cuts_instead_of_blending(Cam.CHASE, Cam.FIXED) and Cam.cuts_instead_of_blending(Cam.BROAD, Cam.FIXED) and not Cam.cuts_instead_of_blending(Cam.CHASE, Cam.BROAD), "固定点との切り替えはカット")
	_ok(Cam.zooms_by_fov(Cam.FIXED) and not Cam.is_chase_like(Cam.FIXED), "Fixed は画角でズーム")
	_ok(Cam.chip_of(Cam.FIXED) == 7 and Cam.key_text(Cam.FIXED) == "F8", "凡例のチップと、キーの表示")
	# 標的を使うカメラ(9 = 標的から自機を見る、0 = 自機から標的を見る。2026-12-11 user 指示)
	var tp := pos + Vector3(300.0, 40.0, -500.0)
	var ft := Cam.compute(Cam.FROM_TARGET, pos, _basis_x(), 0.0, 1.0, null, 5.0, 26.0, 0.0, 0.0, Vector3.ZERO, tp)
	var beyond := ft.origin - tp
	_ok(absf(beyond.length() - 26.0) < 0.01 and beyond.normalized().dot((tp - pos).normalized()) > 0.9999 and (-ft.basis.z).dot((pos - ft.origin).normalized()) > 0.999, "From target: 自機と標的を結ぶ線の、標的の向こう側 26 m から、自機を見る(%s)" % str(beyond))
	var ft2 := Cam.compute(Cam.FROM_TARGET, pos, _basis_x(), 0.0, 1.0, null, 5.0, 26.0, 0.0, 0.0, Vector3.ZERO, tp, Vector3(0.0, 0.0, -200.0))
	_ok(ft2.origin.is_equal_approx(ft.origin), "From target: 標的の向き(速度)は使わない")
	var tt := Cam.compute(Cam.TO_TARGET, pos, _basis_x(), 0.0, 1.0, null, 5.0, 26.0, 0.0, 0.0, Vector3.ZERO, tp)
	_ok(tt.origin.is_equal_approx(pos) and (-tt.basis.z).dot((tp - pos).normalized()) > 0.999, "To target: 自機の位置から、標的を見る")
	_ok(Cam.compute(Cam.FROM_TARGET, pos, _basis_x(), 0.0, 1.0).is_equal_approx(Cam.compute(Cam.CHASE, pos, _basis_x(), 0.0, 1.0)), "標的が無いとき、From target は Chase と同じ")
	_ok(Cam.compute(Cam.TO_TARGET, pos, _basis_x(), 0.0, 1.0).is_equal_approx(Cam.compute(Cam.COCKPIT, pos, _basis_x(), 0.0, 1.0)), "標的が無いとき、To target は Cockpit と同じ")
	_ok(Cam.chip_of(Cam.FROM_TARGET) == 8 and Cam.chip_of(Cam.TO_TARGET) == 9 and Cam.key_text(Cam.FROM_TARGET) == "9" and Cam.key_text(Cam.TO_TARGET) == "0", "標的のカメラの、チップと、キーの表示")
	_ok(Cam.cuts_instead_of_blending(Cam.CHASE, Cam.FROM_TARGET) and Cam.cuts_instead_of_blending(Cam.TO_TARGET, Cam.BROAD) and Cam.at_own_eye(Cam.TO_TARGET) and not Cam.at_own_eye(Cam.FROM_TARGET), "標的のカメラの切り替えはカット。自機の目の位置は、To target と Cockpit")
	_ok(Cam.zooms_by_fov(Cam.FROM_TARGET) and Cam.zooms_by_fov(Cam.TO_TARGET) and Cam.name_of(Cam.TO_TARGET) == "To Tgt", "標的のカメラは画角でズーム。名前")
	# ワイヤーフレーム
	var W = preload("res://scripts/colony_wireframe.gd")
	var ln: Dictionary = W.lines(3000.0, 30000.0)
	var nv: int = ln["verts"].size()
	_ok(nv == (21 * W.SEGMENTS + 24) * 2 and ln["colors"].size() == nv, "ワイヤーフレームの線の数(リング 21 本 + 縦線 24 本)")
	var on_cyl := true
	for v in ln["verts"]:
		if absf(Vector2(v.y, v.z).length() - 3000.0) > 0.01 or absf(v.x) > 15000.001:
			on_cyl = false
	_ok(on_cyl, "線は、円筒の面の上にある")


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
