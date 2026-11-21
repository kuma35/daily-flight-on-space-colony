extends SceneTree
## JP: LOD2 の建物のフットプリント・フィッティング(scripts/lod2_footprint.gd。純粋な関数)の検査(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/lod2_footprint_check.gd
##
## 合成した底面(斜めの長方形・平行四辺形・台形・L 字)で、次を確かめる:
##  1. 向きの探索: 45° 回した長方形が、ほぼ 1 つの箱で覆われる(被覆率 ≧ 90 %)
##  2. 平行四辺形(kurashiki2 の No.8 のような、斜めの底面): 1 箱・2 箱・4 箱の被覆率が、箱を増やすほど上がる
##  3. 内接: 箱の中の点が、底面の外へ出ない(実物より小さめ。空へはみ出さない)
##  4. 外周を寄せる(shrink_oriented): 外に面した面だけ寄る。他の箱に接する面は、そのまま
##  5. 屋根の無いメッシュ・小さすぎる底面は、空の辞書

const Footprint = preload("res://scripts/lod2_footprint.gd")

var _failed := 0


func _initialize() -> void:
	_run()
	print("フットプリント・フィッティングのチェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)


## 凸な多角形(点の並びは、どちら回りでもよい)の屋根(高さ h)を、扇状の三角形で足す。外向き(上向き)の巻き順にそろえる。
func _poly_tris(tris: PackedVector3Array, pts: Array, h: float) -> void:
	for i in range(1, pts.size() - 1):
		var a := Vector3(pts[0][0], h, pts[0][1])
		var b := Vector3(pts[i][0], h, pts[i][1])
		var c := Vector3(pts[i + 1][0], h, pts[i + 1][1])
		if (c - a).cross(b - a).y < 0.0:
			var t := b
			b = c
			c = t
		tris.append_array(PackedVector3Array([a, b, c]))


## 点が、凸な多角形の中か(どちら回りでも)。
func _in_poly(pts: Array, x: float, z: float) -> bool:
	var sign_seen := 0
	for i in pts.size():
		var a: Array = pts[i]
		var b: Array = pts[(i + 1) % pts.size()]
		var cr: float = (b[0] - a[0]) * (z - a[1]) - (b[1] - a[1]) * (x - a[0])
		var sg := 1 if cr > 0.0 else (-1 if cr < 0.0 else 0)
		if sg != 0:
			if sign_seen != 0 and sg != sign_seen:
				return false
			sign_seen = sg
	return true


## 箱の中の点(縁から 1 m 内側)のうち、多角形の外にあるものの割合。
func _outside_ratio(box: Array, poly: Array) -> float:
	var c := cos(float(box[4]))
	var s := sin(float(box[4]))
	var out := 0
	var total := 0
	var lu := -float(box[2]) + 1.0
	while lu <= float(box[2]) - 1.0:
		var lv := -float(box[3]) + 1.0
		while lv <= float(box[3]) - 1.0:
			var x := float(box[0]) + c * lu - s * lv
			var z := float(box[1]) + s * lu + c * lv
			total += 1
			if not _in_poly(poly, x, z):
				out += 1
			lv += 1.0
		lu += 1.0
	return float(out) / float(maxi(total, 1))


func _run() -> void:
	print("[45° 回した長方形(40 × 10 m)]")
	var rect := []
	for corner in [[-20.0, -5.0], [20.0, -5.0], [20.0, 5.0], [-20.0, 5.0]]:
		var a := deg_to_rad(45.0)
		rect.append([corner[0] * cos(a) - corner[1] * sin(a) + 100.0, corner[0] * sin(a) + corner[1] * cos(a) + 50.0])
	var tris := PackedVector3Array()
	_poly_tris(tris, rect, 20.0)
	var r := Footprint.fit(tris, {"k": 1})
	_expect("1 箱で、被覆率 ≧ 90 %%(%.0f %%)" % (float(r.get("coverage", 0.0)) * 100.0), float(r.get("coverage", 0.0)) >= 0.9, true)
	var th := rad_to_deg(float(r["boxes"][0][4]))
	_expect("向きは、45° か 135° に近い(%.0f°)" % th, absf(th - 45.0) < 8.0 or absf(th - 135.0) < 8.0 or absf(th - 45.0 - 90.0) < 8.0, true)
	_expect("箱の高さは、屋根の高さ(20 m)", absf(float(r["height"]) - 20.0) < 0.5, true)
	_expect("内接: 箱の中の点が、底面の外へ出ない(外の割合 %.1f %%)" % (_outside_ratio(r["boxes"][0], rect) * 100.0), _outside_ratio(r["boxes"][0], rect) < 0.05, true)

	print("[平行四辺形(No.8 のような斜めの底面)]")
	var para := [[0.0, 0.0], [30.0, 0.0], [42.0, 14.0], [12.0, 14.0]]
	tris = PackedVector3Array()
	_poly_tris(tris, para, 18.0)
	var cov: Array = []
	for k in [1, 2, 4]:
		var rr := Footprint.fit(tris, {"k": k})
		cov.append(float(rr.get("coverage", 0.0)))
		var worst := 0.0
		for b in rr.get("boxes", []):
			worst = maxf(worst, _outside_ratio(b, para))
		print("  k=%d: 箱 %d 個、被覆率 %.0f %%、底面の外へ出る割合(最大)%.1f %%" % [k, rr.get("boxes", []).size(), cov[-1] * 100.0, worst * 100.0])
		_expect("内接: k=%d の箱は、底面の外へ出ない(外の割合 < 5 %%)" % k, worst < 0.05, true)
	_expect("1 箱の被覆率 ≧ 60 %", cov[0] >= 0.6, true)
	_expect("箱を増やすほど、被覆率が上がる(%.2f ≦ %.2f ≦ %.2f)" % [cov[0], cov[1], cov[2]], cov[0] <= cov[1] and cov[1] <= cov[2], true)
	_expect("4 箱の被覆率 ≧ 70 %", cov[2] >= 0.7, true)

	print("[L 字(2 つの長方形)]")
	tris = PackedVector3Array()
	_poly_tris(tris, [[0.0, 0.0], [40.0, 0.0], [40.0, 10.0], [0.0, 10.0]], 15.0)
	_poly_tris(tris, [[0.0, 10.0], [10.0, 10.0], [10.0, 30.0], [0.0, 30.0]], 15.0)
	r = Footprint.fit(tris, {"k": 2})
	_expect("L 字を 2 箱で、被覆率 ≧ 90 %%(%.0f %%)" % (float(r.get("coverage", 0.0)) * 100.0), float(r.get("coverage", 0.0)) >= 0.9, true)

	print("[外周を寄せる(shrink_oriented)]")
	var iso := [[0.0, 0.0, 10.0, 5.0, 0.0, 20.0]]
	var sh := Footprint.shrink_oriented(iso, 2.0)
	_expect("孤立した箱は、全部の面が 2 m ずつ寄る(半幅 10 → 8、半奥行き 5 → 3)", absf(sh[0][2] - 8.0) < 0.01 and absf(sh[0][3] - 3.0) < 0.01, true)
	var adj := [[0.0, 0.0, 10.0, 5.0, 0.0, 20.0], [20.0, 0.0, 10.0, 5.0, 0.0, 20.0]]      # x = 10 で接する(右の箱の左端 = 10)
	sh = Footprint.shrink_oriented(adj, 2.0)
	_expect("接する面(左の箱の +幅、右の箱の −幅)は、寄らない。半幅は 10 → 9(外側の面だけ 2 m)", absf(sh[0][2] - 9.0) < 0.01 and absf(sh[1][2] - 9.0) < 0.01, true)
	_expect("寄せても、箱の数・順番は変わらない", sh.size() == 2 and absf(sh[0][0] - 1.0) < 0.01 and absf(sh[1][0] - 19.0) < 0.01, true)
	_expect("0 m なら、そのまま", Footprint.shrink_oriented(adj, 0.0) == adj, true)
	_expect("contains: 回した箱の中・外", Footprint.contains([0.0, 0.0, 10.0, 2.0, deg_to_rad(90.0), 5.0], 0.0, 8.0) and not Footprint.contains([0.0, 0.0, 10.0, 2.0, deg_to_rad(90.0), 5.0], 8.0, 0.0), true)

	print("[輪郭の凸な部品(方式 1。凸多角柱)]")
	tris = PackedVector3Array()
	_poly_tris(tris, para, 18.0)
	var o := Footprint.outline(tris)
	_expect("平行四辺形(凸)は、1 つの部品で、被覆率 ≧ 90 %%(部品 %d 個、%.0f %%)" % [o.get("pieces", []).size(), float(o.get("coverage", 0.0)) * 100.0], o.get("pieces", []).size() == 1 and float(o.get("coverage", 0.0)) >= 0.9, true)
	_expect("部品の高さ = 屋根の高さ(18 m)", absf(float(o["height"]) - 18.0) < 0.5, true)
	var pr := Footprint.piece_prism(o["pieces"][0], 0.0)
	_expect("平行四辺形の凸多角柱: 半平面は 4 つ", pr["planes"].size() == 4, true)
	var cover_in := 0
	var cover_out := 0
	for pt in [[20.0, 7.0], [26.0, 10.0], [8.0, 3.0], [34.0, 11.0]]:           # 内側(平行四辺形の中)
		if _in_prism(pr, pt[0], pt[1]):
			cover_in += 1
	for pt in [[2.0, 12.0], [38.0, 2.0], [0.0, 13.0], [41.0, 0.5]]:            # 外接する箱の隅(平行四辺形の外)
		if _in_prism(pr, pt[0], pt[1]):
			cover_out += 1
	_expect("凸多角柱の中: 内側の 4 点が入る(%d)・箱の隅の 4 点は入らない(%d)" % [cover_in, cover_out], cover_in == 4 and cover_out == 0, true)
	var lshape := PackedVector3Array()
	_poly_tris(lshape, [[0.0, 0.0], [40.0, 0.0], [40.0, 10.0], [0.0, 10.0]], 15.0)
	_poly_tris(lshape, [[0.0, 10.0], [10.0, 10.0], [10.0, 30.0], [0.0, 30.0]], 15.0)
	o = Footprint.outline(lshape)
	var parea := 0.0
	var all_convex := true
	for pc in o["pieces"]:
		parea += absf(Footprint._signed_area(PackedVector2Array(pc["verts"])))
		var vv: Array = pc["verts"]
		for i in vv.size():
			if (vv[(i + 1) % vv.size()] - vv[i]).cross(vv[(i + 2) % vv.size()] - vv[(i + 1) % vv.size()]) < -1e-4:
				all_convex = false
	_expect("L 字(凹): 凸な 2〜3 個の部品(%d 個)" % o["pieces"].size(), o["pieces"].size() >= 2 and o["pieces"].size() <= 3, true)
	_expect("L 字: 部品の面積の和 ≒ L 字の面積 600 m²(%.0f)" % parea, absf(parea - 600.0) < 40.0, true)
	_expect("L 字: どの部品も、凸", all_convex, true)
	var has_diag := false
	for pc in o["pieces"]:
		for f in pc["outer"]:
			if not f:
				has_diag = true
	_expect("L 字: 分割の対角線(外周でない辺)がある", has_diag, true)
	# 寄せて、部品の間に溝が無い: 対角線をまたぐ点が、寄せた部品のどれかに入る
	var prisms: Array = []
	for pc in o["pieces"]:
		prisms.append(Footprint.piece_prism(pc, 1.5))
	var gaps := 0
	for pt in [[5.0, 6.0], [5.0, 8.0], [5.0, 12.0], [5.0, 15.0], [8.0, 5.0], [20.0, 5.0], [12.0, 5.0]]:      # 腕の中(外周から 1.5 m より内側)
		var inside := false
		for pz in prisms:
			if _in_prism(pz, pt[0], pt[1]):
				inside = true
		if not inside:
			gaps += 1
	_expect("L 字: 寄せても、部品の間に溝が無い(内側の点で、どの部品にも入らない点 %d)" % gaps, gaps, 0)
	var rough := Footprint.outline(tris, {"tolerance": 3.0})
	var fine := Footprint.outline(tris, {"tolerance": 0.3})
	_expect("簡略化の許容を上げると、頂点が減る(許容 3 m ≦ 0.3 m)", rough["pieces"][0]["verts"].size() <= fine["pieces"][0]["verts"].size(), true)
	var courtyard := PackedVector3Array()
	_poly_tris(courtyard, [[0.0, 0.0], [40.0, 0.0], [40.0, 10.0], [0.0, 10.0]], 12.0)
	_poly_tris(courtyard, [[0.0, 30.0], [40.0, 30.0], [40.0, 40.0], [0.0, 40.0]], 12.0)
	_poly_tris(courtyard, [[0.0, 10.0], [10.0, 10.0], [10.0, 30.0], [0.0, 30.0]], 12.0)
	_poly_tris(courtyard, [[30.0, 10.0], [40.0, 10.0], [40.0, 30.0], [30.0, 30.0]], 12.0)
	o = Footprint.outline(courtyard)
	var carea := 0.0
	for pc in o["pieces"]:
		carea += absf(Footprint._signed_area(PackedVector2Array(pc["verts"])))
	_expect("中庭(外とつながらない穴)は、埋める: 面積の和 ≒ 40 × 40 = 1600 m²(%.0f)" % carea, absf(carea - 1600.0) < 60.0, true)

	print("[H 字・角で接する・時計回り(critic の指摘 2026-11-21)]")
	var hs := PackedVector3Array()
	_poly_tris(hs, [[0.0, 0.0], [8.0, 0.0], [8.0, 30.0], [0.0, 30.0]], 20.0)
	_poly_tris(hs, [[22.0, 0.0], [30.0, 0.0], [30.0, 30.0], [22.0, 30.0]], 20.0)
	_poly_tris(hs, [[8.0, 11.0], [22.0, 11.0], [22.0, 19.0], [8.0, 19.0]], 20.0)
	var oh := Footprint.outline(hs)
	var harea := 0.0
	var cw := 0
	for pc in oh["pieces"]:
		var ar := Footprint._signed_area(PackedVector2Array(pc["verts"]))
		harea += absf(ar)
		if ar < 0.0:
			cw += 1
	_expect("H 字: 時計回りの部品が無い(%d)" % cw, cw, 0)
	_expect("H 字: 部品の面積の和 ≒ H 字の面積 2 × 240 + 112 = 592 m²(%.0f)" % harea, absf(harea - 592.0) < 25.0, true)
	_expect("H 字: 被覆率 ≦ 1", float(oh["coverage"]) <= 1.0, true)
	var h_in_notch := 0
	for pc in oh["pieces"]:
		var pz := Footprint.piece_prism(pc, 0.0)
		for pt in [[15.0, 5.0], [15.0, 25.0]]:                         # 切り欠きの中(底面の外)
			if _in_prism(pz, pt[0], pt[1]):
				h_in_notch += 1
	_expect("H 字: 切り欠きの中の点は、どの部品にも入らない(%d)" % h_in_notch, h_in_notch, 0)
	var gaps2 := 0
	var hp: Array = []
	for pc in oh["pieces"]:
		hp.append(Footprint.piece_prism(pc, 1.5))
	for pt in [[4.0, 14.0], [4.0, 16.0], [4.0, 10.0], [4.0, 20.0], [26.0, 15.0], [15.0, 15.0]]:      # 腕・横棒の中(外周から 1.5 m より内側)
		var ins := false
		for pz in hp:
			if not pz.is_empty() and _in_prism(pz, pt[0], pt[1]):
				ins = true
		if not ins:
			gaps2 += 1
	_expect("H 字: 寄せても、対角線の上に溝が無い(%d)" % gaps2, gaps2, 0)
	var pin := PackedVector3Array()
	_poly_tris(pin, [[0.0, 0.0], [10.0, 0.0], [10.0, 10.0], [0.0, 10.0]], 15.0)
	_poly_tris(pin, [[10.0, 10.0], [20.0, 10.0], [20.0, 20.0], [10.0, 20.0]], 15.0)
	var op := Footprint.outline(pin)
	var pa := 0.0
	var pcw := 0
	for pc in op.get("pieces", []):
		var ar2 := Footprint._signed_area(PackedVector2Array(pc["verts"]))
		pa += absf(ar2)
		if ar2 < 0.0:
			pcw += 1
	_expect("角で接する 2 棟: 時計回りが無く、面積は 200 m² を大きく超えない(%.0f)" % pa, pcw == 0 and pa < 260.0, true)
	var Cfg = load("res://scripts/lod2_colliders.gd")
	var cwp: Array = Cfg.parse_pieces("10:0,0,1;0,10,0;10,10,0;10,0,1")
	_expect("parse_pieces: 時計回りを反時計回りにし、外周の印も合わせて回す([F,F,T,T] → 辺 2・3 が外周)", cwp.size() == 1 and cwp[0].outer == [false, false, true, true], true)
	var rt: Array = Cfg.parse_pieces(Cfg.format_pieces(cwp))
	_expect("format → parse の往復で、同じ", rt.size() == 1 and rt[0].outer == cwp[0].outer and rt[0].verts == cwp[0].verts, true)

	print("[空・小さすぎる底面]")
	_expect("三角形が無ければ、空の辞書", Footprint.fit(PackedVector3Array()).is_empty(), true)
	_expect("壁だけなら、空の辞書", Footprint.fit(PackedVector3Array([Vector3(0, 0, 0), Vector3(0, 0, 5), Vector3(0, 5, 0)])).is_empty(), true)
	tris = PackedVector3Array()
	_poly_tris(tris, [[0.0, 0.0], [2.0, 0.0], [2.0, 2.0], [0.0, 2.0]], 10.0)
	_expect("小さすぎる底面(2 × 2 m)は、空の辞書", Footprint.fit(tris).is_empty(), true)


func _expect(label: String, got, want) -> void:
	var ok: bool = got == want
	if not ok:
		_failed += 1
	print("%s %s%s" % ["OK " if ok else "NG ", label, "" if ok else "  (got %s, want %s)" % [str(got), str(want)]])


## 凸多角柱 pr(`piece_prism` の結果)に、メッシュの座標系の点(x, z)が入るか。
func _in_prism(pr: Dictionary, x: float, z: float) -> bool:
	var lx: float = x - float(pr["cx"])
	var lz: float = z - float(pr["cz"])
	if absf(lx) > float(pr["hw"]) or absf(lz) > float(pr["hd"]):
		return false
	for pl: Array in pr["planes"]:
		if float(pl[0]) * lx + float(pl[1]) * lz > float(pl[2]):
			return false
	return true
