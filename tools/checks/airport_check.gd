extends SceneTree
## JP: 空港(scripts/airport.gd。SPECS/airport.md)の検査(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/airport_check.gd
##
## 1. 局所座標 ↔ コロニーの座標(反転つき。往復で戻る。2 本の滑走路の長さ・位置・交差)
## 2. 滑走路の番号(36/18、27/09。反転で入れ替わる)
## 3. 置けるかの判定(平らな所は OK。丘・湖・セクタの縁・軸方向の端は理由が出る。細い川・低い堤防を見落とさない)
## 4. メッシュ(頂点が床の上。三角形が壊れていない)・衝突の箱(向きが直交・数)
## 5. airport.json の読み込み(正しい値・壊れた値・旧い形式・置かない・無いとき)・建物を隠す範囲
## `class_name` は、`--script` では認識されないので、preload を使う。

const AirportScript = preload("res://scripts/airport.gd")
const FieldScript = preload("res://scripts/terrain_field.gd")
const CROSS_S_TEST := AirportScript.CROSS_S

var _failed := 0


func _initialize() -> void:
	_check_mapping()
	_check_layout()
	_check_names()
	_check_taxi()
	_check_site()
	_check_thin()
	_check_geometry()
	_check_file()
	print("空港チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)


func _make(sector := 2, rel_deg := 0.0, axial := 0.0, rev := false):
	var a = AirportScript.new()
	a.sector = sector
	a.angle_deg = float(sector) * 60.0 + rel_deg
	a.axial_m = axial
	a.reverse = rev
	return a


func _check_mapping() -> void:
	print("[座標の対応]")
	for rev in [false, true]:
		var a = _make(2, 3.0, 1200.0, rev)
		var ok := true
		for st in [Vector2(0, 0), Vector2(500, 100), Vector2(-700, -250), Vector2(1200, 1290), Vector2(-1500, 1300)]:
			var w: Vector2 = a.to_world(st.x, st.y)
			var back: Vector2 = a.to_local(w.x, w.y)
			if back.distance_to(st) > 0.01:
				ok = false
		_expect("%s: to_local(to_world(s, t)) が戻る" % ("反転" if rev else "通常"), ok, true)
	var ax = _make(2, 0.0, 0.0)
	_expect("s = +1000 m で、軸方向 +1000 m・角度は同じ", [ax.to_world(1000.0, 0.0).y, ax.to_world(1000.0, 0.0).x], [1000.0, 120.0])
	_expect("t = +500 m で、角度が増える(スピンワード)・軸方向は同じ", ax.to_world(0.0, 500.0).x > 120.0 and ax.to_world(0.0, 500.0).y == 0.0, true)
	_expect("反転: s = + のとき軸方向が減る", _make(2, 0.0, 0.0, true).to_world(100.0, 0.0).y, -100.0)
	_expect("反転: t = + のとき角度が減る", _make(2, 0.0, 0.0, true).to_world(0.0, 100.0).x < 120.0, true)


func _check_layout() -> void:
	print("\n[2 本の滑走路(十字)]")
	var a = _make(2, 0.0, 6000.0)
	var d_axial: float = a.to_pos(-1500.0, 0.0).distance_to(a.to_pos(1500.0, 0.0))
	_expect("軸方向の滑走路(3000 m)の両端の距離 = 3000 m", absf(d_axial - 3000.0) < 0.01, true)
	var half := AirportScript.RUNWAY_LENGTH_CIRC * 0.5
	var chord: float = a.to_pos(AirportScript.CROSS_S, -half).distance_to(a.to_pos(AirportScript.CROSS_S, half))
	var want_chord := 2.0 * 3000.0 * sin(half / 3000.0)
	_expect("円周方向の滑走路(2500 m の円弧)の両端の距離 = 弦の長さ", absf(chord - want_chord) < 0.01, true)
	var ang: float = a.to_world(AirportScript.CROSS_S, half).x - a.to_world(AirportScript.CROSS_S, -half).x
	_expect("円周方向の滑走路は、角度で約 47.7°(2500 m ÷ 3000 m)", absf(ang - rad_to_deg(2500.0 / 3000.0)) < 1e-3, true)
	var rects: Array = a.rects()
	var axial_body = null
	var circ_body = null
	for r in rects:
		if r["lift"] == AirportScript.LIFT_RUNWAY and r["color"] == AirportScript.COLOR_RUNWAY:
			if absf(float(r["t1"]) - float(r["t0"]) - 45.0) < 1e-6:
				axial_body = r
			if absf(float(r["s1"]) - float(r["s0"]) - 45.0) < 1e-6:
				circ_body = r
	_expect("軸方向の滑走路の舗装がある(s ±1500、t ±22.5)", axial_body != null and absf(axial_body["s0"] + 1500.0) < 1e-6 and absf(axial_body["t0"] + 22.5) < 1e-6, true)
	_expect("円周方向の滑走路の舗装がある(s = CROSS_S ± 22.5、t ±1250)", circ_body != null and absf(circ_body["t0"] + 1250.0) < 1e-6 and absf((circ_body["s0"] + circ_body["s1"]) * 0.5 - AirportScript.CROSS_S) < 1e-6, true)
	_expect("2 本は交差する(円周の滑走路の s の範囲に、軸方向の滑走路の s の範囲が重なり、t の範囲も重なる)", circ_body != null and axial_body != null and circ_body["s0"] > axial_body["s0"] and circ_body["s1"] < axial_body["s1"] and circ_body["t0"] < axial_body["t0"] and circ_body["t1"] > axial_body["t1"], true)
	var in_footprint := true
	for r in rects:
		var inside := false
		for arm in a.arms():
			if float(r["s0"]) >= float(arm["s0"]) - 1e-6 and float(r["s1"]) <= float(arm["s1"]) + 1e-6 and float(r["t0"]) >= float(arm["t0"]) - 1e-6 and float(r["t1"]) <= float(arm["t1"]) + 1e-6:
				inside = true
		if not inside:
			in_footprint = false
	_expect("すべての長方形が、敷地(十字の 2 本の帯のどちらか)の中", in_footprint, true)
	var inside_boxes := true
	for b in a.boxes():
		var st := Vector2(float(b["s"]), float(b["t"]))
		if not a.contains(a.to_world(st.x, st.y).x, a.to_world(st.x, st.y).y):
			inside_boxes = false
	_expect("建物の中心が、敷地の中", inside_boxes, true)
	_expect("敷地は十字(帯の交差する所は中。帯の間の角 s = +1000, t = +1000 は外)", a.contains(a.to_world(CROSS_S_TEST, 0.0).x, a.to_world(CROSS_S_TEST, 0.0).y) and not a.contains(a.to_world(1000.0, 1000.0).x, a.to_world(1000.0, 1000.0).y), true)
	var clear := true                                    # 建物が、円周方向の滑走路の着陸帯(中心線から 150 m。管制塔・格納庫の接近を避ける)に入らない
	for b in a.boxes():
		if absf(float(b["s"]) - AirportScript.CROSS_S) < float(b["ds"]) * 0.5 + 150.0:
			clear = false
	_expect("建物は、円周方向の滑走路の中心線から、半幅 150 m(着陸帯)以上離れる", clear, true)
	var marks_clean := true                              # 標示(LIFT_MARK)が、交差部(両方の滑走路の舗装が重なる四角)と、円周方向の滑走路の上の黄線にかからない
	var hw := AirportScript.RUNWAY_WIDTH * 0.5
	for r in rects:
		if r["lift"] != AirportScript.LIFT_MARK:
			continue
		var cs0: float = AirportScript.CROSS_S - hw
		var cs1: float = AirportScript.CROSS_S + hw
		if r["color"] == AirportScript.COLOR_YELLOW and float(r["t1"]) - float(r["t0"]) < 1.0 and absf(float(r["t0"])) < 1250.0 and float(r["s1"]) > cs0 and float(r["s0"]) < cs1:
			marks_clean = false                         # 平行誘導路の黄線(細長く t が細い)が、円周方向の滑走路を横切る
		if r["color"] == AirportScript.COLOR_WHITE and float(r["s1"]) > cs0 and float(r["s0"]) < cs1 and float(r["t1"]) > -hw and float(r["t0"]) < hw:
			marks_clean = false                         # 交差部の四角の上に、白い標示
	_expect("交差部に標示を描かない・誘導路の黄線は円周方向の滑走路の上を通らない", marks_clean, true)
	var reversed_ok := true                              # 反転でも、長方形・建物が敷地(十字)の中に入る(敷地は局所座標で決まるので、反転しても同じ)
	var ar = _make(2, 0.0, 6000.0, true)
	for b in ar.boxes():
		var w: Vector2 = ar.to_world(float(b["s"]), float(b["t"]))
		if not ar.contains(w.x, w.y):
			reversed_ok = false
	_expect("反転: 建物の中心が、敷地の中", reversed_ok, true)


func _check_taxi() -> void:
	print("\n[誘導路網(端への回り込み・高速離脱誘導路・円周方向)]")
	for rev in [false, true]:
		var a = _make(2, 0.0, 6000.0, rev)
		var label := "反転" if rev else "通常"
		var kind := func(s: float, t: float) -> String:
			var w: Vector2 = a.to_world(s, t)
			return str(a.surface_at(w.x, w.y)["kind"])
		_expect("%s: 軸方向の滑走路の両端の外(転回パッド)が舗装" % label, [kind.call(1530.0, 0.0), kind.call(-1530.0, 0.0)], ["paved", "paved"])
		_expect("%s: 端の連絡路が舗装(平行誘導路の端から、滑走路の端へ回り込める)" % label, [kind.call(1550.0, 100.0), kind.call(-1550.0, 100.0)], ["paved", "paved"])
		_expect("%s: 平行誘導路は、滑走路の端の外まで続く(±1560 m)" % label, [kind.call(1555.0, 180.0), kind.call(-1555.0, 180.0)], ["paved", "paved"])
		_expect("%s: 円周方向の滑走路の両端の外(転回パッド)・端の連絡路・平行誘導路が舗装" % label, [kind.call(-800.0, 1280.0), kind.call(-800.0, -1280.0), kind.call(-710.0, 1298.0), kind.call(-710.0, -1298.0), kind.call(-620.0, 1000.0), kind.call(-620.0, -1000.0)], ["paved", "paved", "paved", "paved", "paved", "paved"])
		_expect("%s: 円周方向の平行誘導路が、エプロン側(+s)にある(滑走路の反対側 −s は、舗装でない)" % label, kind.call(-980.0, 1000.0) != "paved", true)
		# 高速離脱誘導路: 始点が滑走路の中心線、終点が平行誘導路の中心線。曲線の上が舗装
		var paved_paths := 0
		var ok_ends := true
		var ok_surface := true
		for pa in a.paths():
			if not pa["paved"]:
				continue
			paved_paths += 1
			var pts: PackedVector2Array = pa["pts"]
			var first: Vector2 = pts[0]
			var last: Vector2 = pts[pts.size() - 1]
			var on_axial: bool = absf(first.y) < 0.01 and absf(last.y - 180.0) < 0.01          # 軸方向: 滑走路(t = 0)から、平行誘導路(t = 180)へ
			var on_circ: bool = absf(first.x - (-800.0)) < 0.01 and absf(last.x - (-620.0)) < 0.01   # 円周方向: s = −800 から s = −620 へ
			if not (on_axial or on_circ):
				ok_ends = false
			for q in pts:
				var w: Vector2 = a.to_world(q.x, q.y)
				if a.surface_at(w.x, w.y)["kind"] != "paved":
					ok_surface = false
		_expect("%s: 高速離脱誘導路は 4 本(軸方向の 2 方向 + 円周方向の 2 方向)" % label, paved_paths, 4)
		_expect("%s: 高速離脱誘導路の始点は滑走路の中心線、終点は平行誘導路の中心線" % label, ok_ends, true)
		_expect("%s: 高速離脱誘導路の上は舗装" % label, ok_surface, true)
		# 着陸して端まで行かなくても、エプロン(s ±500)へ向かえる: 軸方向の離脱の終点が、エプロンの範囲(±500 m)の中
		var reach := true
		for pa in a.paths():
			if pa["paved"] and absf((pa["pts"] as PackedVector2Array)[0].y) < 0.01:
				var e: Vector2 = (pa["pts"] as PackedVector2Array)[(pa["pts"] as PackedVector2Array).size() - 1]
				reach = reach and absf(e.x) <= 500.0
		_expect("%s: 軸方向の高速離脱誘導路の終点が、エプロンの範囲(±500 m)の中" % label, reach, true)
		# 敷地(十字の帯)の中に、誘導路網が収まる
		var inside := true
		for rc in a.rects():
			if rc["color"] in [AirportScript.COLOR_TAXIWAY, AirportScript.COLOR_YELLOW, AirportScript.COLOR_RUNWAY, AirportScript.COLOR_APRON]:
				for st in [Vector2(rc["s0"], rc["t0"]), Vector2(rc["s1"], rc["t1"])]:
					if not a.contains(a.to_world(st.x, st.y).x, a.to_world(st.x, st.y).y):
						inside = false
		for pa in a.paths():
			for q in (pa["pts"] as PackedVector2Array):
				if not a.contains(a.to_world(q.x, q.y).x, a.to_world(q.x, q.y).y):
					inside = false
		_expect("%s: 舗装・誘導路・標示がすべて敷地の中(芝の外にはみ出さない)" % label, inside, true)


func _check_names() -> void:
	print("\n[滑走路の番号]")
	_expect("HUD の方位に合わせる: 軸方向 [s- = 18(−x 向き)、s+ = 36(+x 向き = HUD 000)]、円周 [s- = 27、s+ = 09]", _make().runway_names(), {"axial": ["18", "36"], "circ": ["27", "09"]})
	_expect("反転: 入れ替わる", _make(2, 0.0, 0.0, true).runway_names(), {"axial": ["36", "18"], "circ": ["09", "27"]})


func _check_site() -> void:
	print("\n[置けるかの判定]")
	var field = _field(2, 0.0, 0)
	_expect("平らな所(高さ 0)は置ける", _make(2, 0.0, 5000.0).check_site(field), "")
	var hill = _field(2, 0.0, 0)
	for i in range(30, 34):                          # 軸方向の 1 帯(約 20 m の高さの丘)
		for j in 12:
			hill.heights[i * 12 + j] = 20.0
	_expect("丘にかかると置けない(理由に「地面が高い」)", _make(2, 0.0, 0.0).check_site(hill).contains("地面が高い"), true)
	var lake = _field(2, 0.0, FieldScript.FLAG_LAKE)
	_expect("湖にかかると置けない", _make(2, 0.0, 5000.0).check_site(lake).contains("湖か川"), true)
	_expect("セクタの縁に近いと置けない(円周方向の滑走路 ±1350 m = ±25.8°。中心が 5° ずれる)", _make(2, 5.0, 5000.0).check_site(field).contains("セクタの縁"), true)
	_expect("軸方向の端に近いと置けない", _make(2, 0.0, 14000.0).check_site(field).contains("軸方向の端"), true)
	_expect("中心が 3° ずれていても、セクタの幅に収まる", _make(2, 3.0, 5000.0).check_site(field), "")
	_expect("反転でも、平らな所は置ける", _make(2, 0.0, 5000.0, true).check_site(field), "")
	var hill2 = _field(2, 0.0, 0)
	for i in range(30, 34):
		for j in 12:
			hill2.heights[i * 12 + j] = 20.0
	_expect("反転でも、丘にかかると置けない", _make(2, 0.0, 0.0, true).check_site(hill2).contains("地面が高い"), true)
	_expect("反転: 軸方向の端に近いと置けない", _make(2, 0.0, 14000.0, true).check_site(field).contains("軸方向の端"), true)


func _check_thin() -> void:
	print("\n[細いものの見落とし(セル 10 m の細かい地形)]")
	var n := 3000 * 314
	var heights := PackedFloat32Array()
	var flags := PackedByteArray()
	heights.resize(n)
	flags.resize(n)
	var f = FieldScript.new()
	f.set_arrays(2, 3000, 314, heights, flags)
	_expect("(前提)何も無い地形には置ける", _make(2, 0.0, 5000.0).check_site(f), "")
	var t0 := Time.get_ticks_msec()
	_make(2, 0.0, 5000.0).check_site(f)
	print("  (置けるかの判定: %d ms)" % (Time.get_ticks_msec() - t0))
	for j in 314:                                  # 幅 10 m の川(軸方向のセル 2005 = x 5050〜5060。全角度)
		flags[2005 * 314 + j] = FieldScript.FLAG_RIVER
	var seen := 0
	for off in [0.0, 1.0, 3.0, 5.0, 7.0, 9.0, 13.0]:
		if _make(2, 0.0, 5000.0 + off).check_site(f).contains("湖か川"):
			seen += 1
	_expect("幅 10 m の川を、置く位置を 7 通りにずらしても見落とさない", seen, 7)
	for j in 314:
		flags[2005 * 314 + j] = 0
		heights[2005 * 314 + j] = 0.3             # 0.3 m の低い堤防(MAX_GROUND 0.1 m 超。重ねて描く 0.15 m より高い)
	seen = 0
	for off in [0.0, 2.0, 4.0, 6.0, 8.0]:
		if _make(2, 0.0, 5000.0 + off).check_site(f).contains("地面が高い"):
			seen += 1
	_expect("幅 10 m・高さ 0.3 m の堤防を、見落とさない", seen, 5)
	for j in 314:                                  # 帯のすぐ外(10〜30 m)の堤防も見落とさない(地形の描画メッシュが 30 m 間隔で補間し、縁の内側へ突き抜けるため)
		heights[2005 * 314 + j] = 0.0
	var edge_s: float = 1600.0 + 20.0               # 軸方向の帯の端(s = +1600)の外 20 m
	var cellx: int = int((5000.0 + edge_s + 15000.0) / 10.0)
	for j in 314:
		heights[cellx * 314 + j] = 5.0
	_expect("敷地の縁の外 20 m にある高さ 5 m の堤防も、置けない(CHECK_MARGIN)", _make(2, 0.0, 5000.0).check_site(f).contains("地面が高い"), true)
	var a = _make(2, 0.0, 5000.0)
	_expect("建物の大きさの半分(extra)を足すと、範囲のすぐ外の大きな建物も、範囲に入る", not a.in_zone(120.0, 5000.0 + 1600.0 + 45.0) and a.in_zone(120.0, 5000.0 + 1600.0 + 45.0, 30.0), true)


func _check_geometry() -> void:
	print("\n[メッシュ・衝突の箱]")
	for rev in [false, true]:
		var a = _make(2, 0.0, 6000.0, rev)
		var label := "反転" if rev else "通常"
		var mesh: ArrayMesh = a.build_mesh()
		var arrays := mesh.surface_get_arrays(0)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var ok_r := true
		var max_dr := 0.0
		for v in verts:
			var dr := 3000.0 - Vector2(v.y, v.z).length()
			max_dr = maxf(max_dr, dr)
			if dr < 0.1 or dr > 0.4:
				ok_r = false
		_expect("%s: 頂点が床の上 0.1〜0.4 m(最大 %.2f m)" % [label, max_dr], ok_r, true)
		var ok_i: bool = idx.size() % 3 == 0 and idx.size() > 0
		for i in idx:
			if i < 0 or i >= verts.size():
				ok_i = false
		_expect("%s: 三角形の添字が頂点の範囲内(頂点 %d・三角形 %d)" % [label, verts.size(), idx.size() / 3], ok_i, true)
		var boxes: Array = a.collider_boxes()
		_expect("%s: 衝突の箱は 5 つ(格納庫 4 + 管制塔)" % label, boxes.size(), 5)
		var ok_o := true
		for b in boxes:
			var up: Vector3 = b["up"]
			var right: Vector3 = b["right"]
			var base: Vector3 = b["base"]
			if absf(up.dot(right)) > 1e-4 or absf(up.length() - 1.0) > 1e-4 or absf(right.length() - 1.0) > 1e-4:
				ok_o = false
			if up.dot(-Vector3(0.0, base.y, base.z).normalized()) < 0.9999 or absf(up.x) > 1e-6:
				ok_o = false
		_expect("%s: 箱の up は軸向き、right は up に直交" % label, ok_o, true)
		var f: Dictionary = a.box_frame(a.boxes()[0])
		var ds: Vector3 = f["right"]
		_expect("%s: 箱の right は s の向き(±x)" % label, absf(Vector3(1.0, 0.0, 0.0).dot(ds)) > 0.99, true)


func _check_file() -> void:
	print("\n[airport.json]")
	var dir := "user://airport_check"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	_expect("ファイルが無ければ null", AirportScript.load_file(dir, 2), null)
	_write(dir, '{"version":2,"angle_deg":-5.5,"axial_m":7000,"reverse":true}')
	var a = AirportScript.load_file(dir, 2)
	_expect("値が読める(角度は絶対値・軸方向・反転)", a != null and absf(a.angle_deg - 114.5) < 1e-6 and a.axial_m == 7000.0 and a.reverse, true)
	_expect("to_dict で書き戻せる(セクタの中心からの角度)", a.to_dict(), {"version": 2, "angle_deg": -5.5, "axial_m": 7000.0, "reverse": true})
	_write(dir, '{"version":1,"kind":"circ","angle_deg":1,"axial_m":2,"reverse":false}')
	var old = AirportScript.load_file(dir, 2)
	_expect("旧い形式(kind つき)も読める(kind は無視)", old != null and old.axial_m == 2.0, true)
	_write(dir, '{"version":1,"none":true}')
	_expect("「置かない」(none)なら null", AirportScript.load_file(dir, 2), null)
	_write(dir, "[1, 2]")
	_expect("辞書でなければ null(警告)", AirportScript.load_file(dir, 2), null)
	_write(dir, '{"angle_deg":"x","axial_m":1e30,"reverse":"yes"}')
	var b = AirportScript.load_file(dir, 4)
	_expect("壊れた値は範囲に収める・既定に戻す", b != null and b.angle_deg == 240.0 and b.axial_m == 15000.0 and b.reverse == false, true)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(dir).path_join("airport.json"))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(dir))
	print("\n[建物を隠す範囲]")
	var z = _make(2, 0.0, 6000.0)
	_expect("中心は範囲内", z.in_zone(120.0, 6000.0), true)
	_expect("範囲の外(軸方向に 2 km 離れる)は範囲外", z.in_zone(120.0, 8000.0), false)
	_expect("範囲のすぐ外(余裕 40 m 以内)は範囲内", z.in_zone(120.0, 6000.0 + 1600.0 + 30.0), true)
	_expect("範囲の外(余裕を超える)は範囲外", z.in_zone(120.0, 6000.0 + 1600.0 + 60.0), false)
	_expect("円周方向の滑走路の端の外側(s = CROSS_S、t = 1300 m)も範囲内", z.in_zone(120.0 + rad_to_deg(1300.0 / 3000.0), 6000.0 + CROSS_S_TEST), true)
	_expect("十字の帯の間の角(s = +1000 m、t = +1000 m)は範囲外", z.in_zone(120.0 + rad_to_deg(1000.0 / 3000.0), 6000.0 + 1000.0), false)


func _write(dir: String, text: String) -> void:
	var f := FileAccess.open(dir.path_join("airport.json"), FileAccess.WRITE)
	f.store_string(text)
	f.close()


## 軸方向 60 セル・角度 12 セルで、一様な高さ h・flags = flag のセクタ sector の地形。
func _field(sector: int, h: float, flag: int):
	var n := 60 * 12
	var heights := PackedFloat32Array()
	var flags := PackedByteArray()
	heights.resize(n)
	flags.resize(n)
	for i in n:
		heights[i] = h
		flags[i] = flag
	var f = FieldScript.new()
	f.set_arrays(sector, 60, 12, heights, flags)
	return f


func _expect(label: String, got, want) -> void:
	var ok: bool = got == want
	if not ok:
		_failed += 1
	print("%s %s%s" % ["OK " if ok else "NG ", label, "" if ok else "  (got %s, want %s)" % [str(got), str(want)]])
