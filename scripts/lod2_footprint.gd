extends RefCounted
## Fits a LOD2 building's footprint with a few oriented boxes (pure functions).
##
## JP: LOD2 の建物の衝突判定を、**フットプリント(底面)の形で**当てる、別の自動フィッティング(2026-11-21。ユーザー指示)。
## 屋根の高さの段で分ける方式(`lod2_collider.gd`)は、底面が斜めの四角形・台形など、長方形から大きく外れる建物では、箱の隅が空へはみ出す
## (kurashiki2 の No.8: 底面は、向きつきの最小面積の長方形の約 58 %)。ここでは、底面を、**向きが自由な少数の長方形**で近似し、
## 高さは建物の高さ 1 つ(段は分けない)の直方体にする。長方形は、底面に**内接**する(実物より小さめ)最大のものを、大きい順に k 個。
## (平行四辺形の底面は、1 つの内接する長方形で約 6 割。残りは、斜めの縁の三角形で、小さな長方形しか入らない)
##
## 箱 = [cx, cz, hw, hd, θ, h](メッシュの座標系。中心の x・z、半幅、半奥行き、向き θ(ラジアン。幅の向き = (cos θ, 0, sin θ))、高さ。底は 0)。
## `class_name` は付けない(`--script` の検査で認識されないため)。使う側は preload する。

const Lod2Collider = preload("res://scripts/lod2_collider.gd")
const Collision = preload("res://scripts/colony_collision.gd")

## 既定の設定。cell = 格子の大きさ(m)、k = 取る長方形の数の上限、angle_step = 向きを試す刻み(度。0〜90° を探す)、smooth = 底面の小さな隙間を埋める格子の数、
## min_area = これ未満の長方形は取らない(m²)。min_ratio = 2 つ目以降は、1 つ目の面積のこの割合以上のものだけ。
const DEFAULTS := {"cell": 1.0, "k": 2, "angle_step": 5.0, "smooth": 1, "min_area": 6.0, "min_ratio": 0.08}
## 格子の数の上限(これを超える大きな建物は、格子を粗くする)。
const MAX_CELLS := 60000


## メッシュの三角形(メッシュの座標系)から、底面を近似する向きつきの箱を作る。
## 戻り値: {boxes: Array([cx, cz, hw, hd, θ, h]), coverage: 箱の面積の和 ÷ 底面(0〜1)、footprint_area: 底面の面積(m²)、height: 建物の高さ H}。屋根が無い・取れないときは、空の辞書。
static func fit(tris: PackedVector3Array, params := {}) -> Dictionary:
	var p := DEFAULTS.duplicate()
	p.merge(params, true)
	var cell := float(p["cell"])
	var map := Lod2Collider.roof_map(tris, cell)
	while int(map["nx"]) * int(map["nz"]) > MAX_CELLS:
		cell *= 1.5
		map = Lod2Collider.roof_map(tris, cell)
	var nx: int = map["nx"]
	var nz: int = map["nz"]
	if nx == 0:
		return {}
	var h: PackedFloat32Array = map["h"]
	var work := PackedByteArray()
	work.resize(nx * nz)
	for k in h.size():
		work[k] = 1 if h[k] >= Lod2Collider.MIN_ROOF_H else 0
	work = Lod2Collider._close(work, nx, nz, int(p["smooth"]))
	var cells := 0
	for v in work:
		cells += v
	if cells == 0:
		return {}
	var area0 := float(cells) * cell * cell
	var height := Lod2Collider._roof_top(map)
	var boxes: Array = []
	var first_area := 0
	var covered := 0.0
	for n in int(p["k"]):
		var best := {"area": 0}
		var deg := 0.0
		while deg < 90.0:
			var g := _rotated(work, map, nx, nz, cell, deg_to_rad(deg))
			var r: Array = Lod2Collider._max_rect(g["grid"], g["nu"], g["nv"])
			var area: int = int(r[2]) * int(r[3])
			if area > int(best["area"]):
				best = {"area": area, "r": r, "g": g, "theta": deg_to_rad(deg)}
			deg += float(p["angle_step"])
		var cells_area := float(int(best["area"])) * cell * cell
		if int(best["area"]) == 0 or cells_area < float(p["min_area"]) or (n > 0 and float(int(best["area"])) < float(p["min_ratio"]) * float(first_area)):
			break
		if n == 0:
			first_area = int(best["area"])
		var r: Array = best["r"]
		var g: Dictionary = best["g"]
		var theta: float = best["theta"]
		var c := cos(theta)
		var s := sin(theta)
		var u0: float = float(g["u0"]) + int(r[0]) * cell
		var v0: float = float(g["v0"]) + int(r[1]) * cell
		var hw := int(r[2]) * cell * 0.5
		var hd := int(r[3]) * cell * 0.5
		var cu := u0 + hw
		var cv := v0 + hd
		boxes.append([c * cu - s * cv, s * cu + c * cv, hw, hd, theta, height])
		covered += cells_area
		_clear_rect(work, map, nx, nz, cell, theta, u0, v0, u0 + hw * 2.0, v0 + hd * 2.0)
	if boxes.is_empty():
		return {}
	return {"boxes": boxes, "coverage": minf(covered / area0, 1.0), "footprint_area": area0, "height": height}


## 底面 work(nx × nz。屋根の地図 map の格子)を、角度 θ だけ回した格子に写す(最近傍)。座標: u = x cos θ + z sin θ、v = −x sin θ + z cos θ。
## 戻り値: {grid, nu, nv, u0, v0}(u0・v0 = 回した格子の左上の角の u・v)。
static func _rotated(work: PackedByteArray, map: Dictionary, nx: int, nz: int, cell: float, theta: float) -> Dictionary:
	var c := cos(theta)
	var s := sin(theta)
	var x0: float = map["x0"]
	var z0: float = map["z0"]
	var umin := INF
	var umax := -INF
	var vmin := INF
	var vmax := -INF
	for iz in nz:
		for ix in nx:
			if work[iz * nx + ix] == 0:
				continue
			var x := x0 + (ix + 0.5) * cell
			var z := z0 + (iz + 0.5) * cell
			var u := c * x + s * z
			var v := -s * x + c * z
			umin = minf(umin, u)
			umax = maxf(umax, u)
			vmin = minf(vmin, v)
			vmax = maxf(vmax, v)
	var nu := maxi(int(ceil((umax - umin) / cell)) + 1, 1)
	var nv := maxi(int(ceil((vmax - vmin) / cell)) + 1, 1)
	var ou := umin - cell * 0.5
	var ov := vmin - cell * 0.5
	var grid := PackedByteArray()
	grid.resize(nu * nv)
	for iv in nv:
		for iu in nu:
			var u := ou + (iu + 0.5) * cell
			var v := ov + (iv + 0.5) * cell
			var x := c * u - s * v
			var z := s * u + c * v
			var ix := int(floor((x - x0) / cell))
			var iz := int(floor((z - z0) / cell))
			if ix >= 0 and iz >= 0 and ix < nx and iz < nz and work[iz * nx + ix] == 1:
				grid[iv * nu + iu] = 1
	return {"grid": grid, "nu": nu, "nv": nv, "u0": ou, "v0": ov}


## 向きつきの長方形(u の範囲 [u0, u1]、v の範囲 [v0, v1])の中に、中心がある格子を、底面から取り除く。
static func _clear_rect(work: PackedByteArray, map: Dictionary, nx: int, nz: int, cell: float, theta: float, u0: float, v0: float, u1: float, v1: float) -> void:
	var c := cos(theta)
	var s := sin(theta)
	var x0: float = map["x0"]
	var z0: float = map["z0"]
	for iz in nz:
		for ix in nx:
			var k := iz * nx + ix
			if work[k] == 0:
				continue
			var x := x0 + (ix + 0.5) * cell
			var z := z0 + (iz + 0.5) * cell
			var u := c * x + s * z
			var v := -s * x + c * z
			if u >= u0 and u <= u1 and v >= v0 and v <= v1:
				work[k] = 0


## 向きつきの箱のうち、外に面した壁だけ、内側へ inset(m)寄せる(他の箱に接している面は、そのまま = 隙間・溝を作らない)。
## 箱ごとの局所座標で、面の外側 0.25 m の点が、別の箱に入っているかを調べる(一部でも入っていれば、その面は寄せない)。箱の数・順番は変えない。
## 寄せて幅・奥行きが 0.5 m 未満になる向きは、寄せない。
static func shrink_oriented(boxes: Array, inset: float) -> Array:
	var out: Array = []
	for i in boxes.size():
		var b: Array = (boxes[i] as Array).duplicate()
		if inset > 0.0:
			var c := cos(float(b[4]))
			var s := sin(float(b[4]))
			var hw: float = b[2]
			var hd: float = b[3]
			var shift_u := 0.0
			var shift_v := 0.0
			# 面: 0 = −幅、1 = +幅、2 = −奥行き、3 = +奥行き
			for side in 4:
				if _touches_other(boxes, i, side):
					continue
				if side < 2:
					if hw * 2.0 - inset < 0.5:
						continue
					hw -= inset * 0.5
					shift_u += inset * 0.5 * (1.0 if side == 0 else -1.0)
				else:
					if hd * 2.0 - inset < 0.5:
						continue
					hd -= inset * 0.5
					shift_v += inset * 0.5 * (1.0 if side == 2 else -1.0)
			b[0] = float(b[0]) + c * shift_u - s * shift_v
			b[1] = float(b[1]) + s * shift_u + c * shift_v
			b[2] = hw
			b[3] = hd
		out.append(b)
	return out


## 箱 i の面 side の外側の、面に沿った点の、どれかが、別の箱に入っているか。
static func _touches_other(boxes: Array, i: int, side: int) -> bool:
	var b: Array = boxes[i]
	var c := cos(float(b[4]))
	var s := sin(float(b[4]))
	var hw: float = b[2]
	var hd: float = b[3]
	var along := (hd if side < 2 else hw)                     # 面の長さの半分
	var steps := maxi(int(ceil(along * 2.0)), 1)
	for n in steps:
		var t := -along + (n + 0.5) * (along * 2.0) / steps
		var lu: float
		var lv: float
		match side:
			0:
				lu = -hw - 0.25
				lv = t
			1:
				lu = hw + 0.25
				lv = t
			2:
				lu = t
				lv = -hd - 0.25
			_:
				lu = t
				lv = hd + 0.25
		var x := float(b[0]) + c * lu - s * lv
		var z := float(b[1]) + s * lu + c * lv
		for j in boxes.size():
			if j != i and contains(boxes[j], x, z):
				return true
	return false


## 向きつきの箱 b に、点(x, z)が入るか。
static func contains(b: Array, x: float, z: float) -> bool:
	var c := cos(float(b[4]))
	var s := sin(float(b[4]))
	var dx := x - float(b[0])
	var dz := z - float(b[1])
	var lu := c * dx + s * dz
	var lv := -s * dx + c * dz
	return absf(lu) <= float(b[2]) and absf(lv) <= float(b[3])


# --- 底面の輪郭そのままの、凸多角柱(方式 1。2026-11-21。ユーザー指示) ------------------------------------------------------------------
# 底面(屋根の投影)の外周をたどって多角形にし(簡略化)、三角形に分け、隣り合う三角形を、凸のまま辺の数が PRISM_MAX 以下の間、統合して、凸な部品にする。
# 部品の判定は、凸多角柱(外接する箱 + 水平の半平面。`colony_collision.gd`)。底面が長方形でなくても、ほぼそのまま当たる。

## 輪郭方式の既定。cell = 底面の格子(m)、tolerance = 外周の簡略化の許容(m)、max_edges = 部品の辺の数の上限、min_area = これ未満の部品は捨てる(m²)。
const OUTLINE_DEFAULTS := {"cell": 0.5, "tolerance": 1.0, "max_edges": 8, "min_area": 2.0, "max_pieces": 8}


## メッシュの三角形(メッシュの座標系)から、底面の輪郭を、凸な部品にして返す。
## 戻り値: {pieces: [{verts: Array(Vector2。反時計回り。x, z)、outer: Array(bool。辺 i = verts[i] → verts[i + 1] が、底面の外周か(false = 分割の境の対角線)), h: 高さ}], height: 建物の高さ H,
## coverage: 部品の面積の和 ÷ 底面(格子)の面積(0〜1+)、footprint_area: 底面の面積(m²)}。底面が取れないときは、空の辞書。
static func outline(tris: PackedVector3Array, params := {}) -> Dictionary:
	var p := OUTLINE_DEFAULTS.duplicate()
	p.merge(params, true)
	# 部品が多すぎる(細かい輪郭)ときは、簡略化の許容を 1.5 倍ずつ粗くして、max_pieces 以下にする(大胆に、大雑把に)
	var res := _outline_once(tris, p)
	var tol := float(p["tolerance"])
	while not res.is_empty() and res["pieces"].size() > int(p["max_pieces"]) and tol * 1.5 <= 6.0:
		tol *= 1.5
		p["tolerance"] = tol
		var coarser := _outline_once(tris, p)
		if coarser.is_empty():
			break
		res = coarser
	if not res.is_empty():
		res["tolerance"] = tol
	return res


static func _outline_once(tris: PackedVector3Array, p: Dictionary) -> Dictionary:
	var cell := float(p["cell"])
	var map := Lod2Collider.roof_map(tris, cell)
	while int(map["nx"]) * int(map["nz"]) > MAX_CELLS:
		cell *= 1.5
		map = Lod2Collider.roof_map(tris, cell)
	var nx: int = map["nx"]
	var nz: int = map["nz"]
	if nx == 0:
		return {}
	var h: PackedFloat32Array = map["h"]
	var mask := PackedByteArray()
	mask.resize(nx * nz)
	for k in h.size():
		mask[k] = 1 if h[k] >= Lod2Collider.MIN_ROOF_H else 0
	mask = Lod2Collider._close(mask, nx, nz, maxi(int(round(1.0 / cell)), 1))      # 1 m までの隙間は埋める
	mask = _fill_pinches(mask, nx, nz)                                            # 角だけで接する 2 つの塊(8 の字)は、隙間の格子を 1 つ埋めてつなぐ
	mask = _fill_holes(mask, nx, nz)                                              # 中庭・吹き抜け(外とつながらない空き)は、埋める
	var cells := 0
	for v in mask:
		cells += v
	if cells == 0:
		return {}
	var area0 := float(cells) * cell * cell
	var height := Lod2Collider._roof_top(map)
	var pieces: Array = []
	var covered := 0.0
	for loop in _trace_loops(mask, nx, nz):
		var poly := PackedVector2Array()
		for pt: Vector2i in loop:
			poly.append(Vector2(float(map["x0"]) + pt.x * cell, float(map["z0"]) + pt.y * cell))
		poly = _remove_collinear(poly)
		if _signed_area(poly) < 0.0:
			poly.reverse()                                                        # 反時計回り(x, z を、通常の数学の向きで見て)にそろえる
		poly = _simplify_closed(poly, float(p["tolerance"]))
		poly = _remove_collinear(poly)
		if poly.size() < 3 or absf(_signed_area(poly)) < float(p["min_area"]):
			continue
		for piece in _convex_pieces(poly, int(p["max_edges"])):
			var a := absf(_signed_area(PackedVector2Array(piece["verts"])))
			if a >= float(p["min_area"]):
				piece["h"] = height
				pieces.append(piece)
				covered += a
	if pieces.is_empty():
		return {}
	return {"pieces": pieces, "height": height, "coverage": minf(covered / area0, 1.0), "footprint_area": area0}


## 部品(凸な多角形)を、判定の凸多角柱の形にする。inset(m)> 0 なら、外周の辺の半平面を inset だけ内側へ寄せる(分割の対角線は、寄せない = 部品の間に溝を作らない)。
## 戻り値: {cx, cz: 外接する箱の中心(メッシュの座標系)、hw, hd: その半幅・半奥行き、planes: [[a, b, c], …](箱の中心が原点の局所座標。a u + b v ≦ c)、poly: 寄せたあとの頂点(箱の中心が原点)}。
## 寄せて、潰れる(面積 0.5 m² 未満)ときは、寄せない。
static func piece_prism(piece: Dictionary, inset: float) -> Dictionary:
	var verts: Array = piece["verts"]
	var outer: Array = piece["outer"]
	var planes := _edge_planes(verts, outer, inset)
	var poly := _clip_by_planes(verts, planes)
	if inset > 0.0 and (poly.size() < 3 or absf(_signed_area(poly)) < 0.5):
		planes = _edge_planes(verts, outer, 0.0)
		poly = _clip_by_planes(verts, planes)
	if poly.size() < 3:
		return {}
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for v in poly:
		lo = Vector2(minf(lo.x, v.x), minf(lo.y, v.y))
		hi = Vector2(maxf(hi.x, v.x), maxf(hi.y, v.y))
	var center := (lo + hi) * 0.5
	var local_planes: Array = []
	for pl: Array in planes:
		local_planes.append([pl[0], pl[1], float(pl[2]) - (float(pl[0]) * center.x + float(pl[1]) * center.y)])
	var local_poly := PackedVector2Array()
	for v in poly:
		local_poly.append(v - center)
	return {"cx": center.x, "cz": center.y, "hw": (hi.x - lo.x) * 0.5, "hd": (hi.y - lo.y) * 0.5, "planes": local_planes, "poly": local_poly}


## 部品の辺ごとの半平面 [a, b, c](外向きの単位法線 (a, b)、a x + b z ≦ c)。外周の辺は、inset だけ内側へ(c を減らす)。
static func _edge_planes(verts: Array, outer: Array, inset: float) -> Array:
	var planes: Array = []
	var n := verts.size()
	for i in n:
		var a: Vector2 = verts[i]
		var b: Vector2 = verts[(i + 1) % n]
		var d := b - a
		if d.length() < 1e-6:
			continue
		var nrm := Vector2(d.y, -d.x).normalized()                       # 反時計回りの多角形の、外向きの法線
		var shrink := inset if bool(outer[i]) else 0.0
		if shrink > 0.0:
			for j in n:                                                  # 同じ直線上に、分割の対角線(寄せない辺)があれば、寄せない(半平面は直線全体に効き、隣の部品との間に溝ができる)
				if j == i or bool(outer[j]):
					continue
				var dj: Vector2 = (verts[(j + 1) % n] as Vector2) - (verts[j] as Vector2)
				if dj.length() < 1e-6:
					continue
				var nj := Vector2(dj.y, -dj.x).normalized()
				if nj.dot(nrm) > 0.9999 and absf(nj.dot(verts[j]) - nrm.dot(a)) < 0.01:
					shrink = 0.0
					break
		var c := nrm.dot(a) - shrink
		var dup := false
		for pl: Array in planes:                                         # 同じ向き・同じ位置の半平面は、1 つにする(枠の数を食わない)
			if absf(float(pl[0]) - nrm.x) < 1e-4 and absf(float(pl[1]) - nrm.y) < 1e-4:
				pl[2] = minf(float(pl[2]), c)
				dup = true
				break
		if not dup:
			planes.append([nrm.x, nrm.y, c])
	return planes


## 部品の頂点の囲み(少し広げた長方形)を、半平面で切って、残る多角形(凸)を返す。
static func _clip_by_planes(verts: Array, planes: Array) -> PackedVector2Array:
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for v: Vector2 in verts:
		lo = Vector2(minf(lo.x, v.x), minf(lo.y, v.y))
		hi = Vector2(maxf(hi.x, v.x), maxf(hi.y, v.y))
	lo -= Vector2(1.0, 1.0)
	hi += Vector2(1.0, 1.0)
	var poly := PackedVector2Array([Vector2(lo.x, lo.y), Vector2(hi.x, lo.y), Vector2(hi.x, hi.y), Vector2(lo.x, hi.y)])
	for pl: Array in planes:
		poly = Collision.clip_polygon(poly, float(pl[0]), float(pl[1]), float(pl[2]))
		if poly.size() < 3:
			break
	return poly


## 多角形(頂点の並び)の符号つき面積(x, z を通常の数学の向きで見て、反時計回りが正)。
static func _signed_area(poly: PackedVector2Array) -> float:
	var a := 0.0
	var n := poly.size()
	for i in n:
		var p := poly[i]
		var q := poly[(i + 1) % n]
		a += p.x * q.y - q.x * p.y
	return a * 0.5


## 同じ直線上の頂点(前後の頂点と一直線)を除く。
static func _remove_collinear(poly: PackedVector2Array) -> PackedVector2Array:
	var cur := poly
	var changed := true
	while changed and cur.size() > 3:
		changed = false
		var out := PackedVector2Array()
		var n := cur.size()
		for i in n:
			var a := cur[(i + n - 1) % n]
			var b := cur[i]
			var c := cur[(i + 1) % n]
			if absf((b - a).cross(c - b)) < 1e-6:
				changed = true
				continue
			out.append(b)
		cur = out
	return cur


## 閉じた多角形の簡略化(Douglas–Peucker)。最も離れた 2 点で、2 つの鎖に分けて、それぞれ簡略化する。
static func _simplify_closed(poly: PackedVector2Array, tol: float) -> PackedVector2Array:
	var n := poly.size()
	if n <= 4 or tol <= 0.0:
		return poly
	var i0 := 0
	var i1 := 0
	var best := -1.0
	for i in n:                                                       # 最も離れた 2 点(総当たり。頂点は、せいぜい数百)
		for j in range(i + 1, n):
			var d := poly[i].distance_squared_to(poly[j])
			if d > best:
				best = d
				i0 = i
				i1 = j
	var chain_a := PackedVector2Array()
	var chain_b := PackedVector2Array()
	for k in range(i0, i1 + 1):
		chain_a.append(poly[k])
	for k in range(i1, i0 + n + 1):
		chain_b.append(poly[k % n])
	var out := _simplify_chain(chain_a, tol)
	var tail := _simplify_chain(chain_b, tol)
	out.resize(out.size() - 1)                                         # つなぎ目の点の重複を除く
	for k in range(0, tail.size() - 1):
		out.append(tail[k])
	return out


## 開いた鎖の簡略化(Douglas–Peucker。再帰を、スタックで)。両端は残す。
static func _simplify_chain(chain: PackedVector2Array, tol: float) -> PackedVector2Array:
	var n := chain.size()
	if n <= 2:
		return chain
	var keep := PackedByteArray()
	keep.resize(n)
	keep[0] = 1
	keep[n - 1] = 1
	var stack: Array = [[0, n - 1]]
	while not stack.is_empty():
		var seg: Array = stack.pop_back()
		var a := chain[seg[0]]
		var b := chain[seg[1]]
		var far := -1
		var far_d := tol
		for k in range(seg[0] + 1, seg[1]):
			var d := _point_segment_distance(chain[k], a, b)
			if d > far_d:
				far_d = d
				far = k
		if far >= 0:
			keep[far] = 1
			stack.append([seg[0], far])
			stack.append([far, seg[1]])
	var out := PackedVector2Array()
	for k in n:
		if keep[k] == 1:
			out.append(chain[k])
	return out


static func _point_segment_distance(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var l2 := ab.length_squared()
	if l2 < 1e-12:
		return p.distance_to(a)
	return p.distance_to(a + ab * clampf((p - a).dot(ab) / l2, 0.0, 1.0))


## 角だけで接する(斜めに並ぶ)占有の格子の組で、隙間の格子を埋める。輪郭が同じ頂点を 2 回通らないように。
static func _fill_pinches(mask: PackedByteArray, nx: int, nz: int) -> PackedByteArray:
	var out := mask.duplicate()
	for iz in range(nz - 1):
		for ix in range(nx - 1):
			var a := out[iz * nx + ix]
			var b := out[iz * nx + ix + 1]
			var c := out[(iz + 1) * nx + ix]
			var d := out[(iz + 1) * nx + ix + 1]
			if a == 1 and d == 1 and b == 0 and c == 0:
				out[iz * nx + ix + 1] = 1
			elif b == 1 and c == 1 and a == 0 and d == 0:
				out[iz * nx + ix] = 1
	return out


## 底面(格子)で、外とつながらない空き(中庭・吹き抜け)を、埋める(外の境から、空きをたどって、たどれなかった空きを埋める)。
static func _fill_holes(mask: PackedByteArray, nx: int, nz: int) -> PackedByteArray:
	var outside := PackedByteArray()
	outside.resize(nx * nz)
	var stack: Array = []
	for ix in nx:
		for iz in [0, nz - 1]:
			if mask[iz * nx + ix] == 0 and outside[iz * nx + ix] == 0:
				outside[iz * nx + ix] = 1
				stack.append(iz * nx + ix)
	for iz in nz:
		for ix in [0, nx - 1]:
			if mask[iz * nx + ix] == 0 and outside[iz * nx + ix] == 0:
				outside[iz * nx + ix] = 1
				stack.append(iz * nx + ix)
	while not stack.is_empty():
		var k: int = stack.pop_back()
		var cx := k % nx
		var cz := k / nx
		for d in [[1, 0], [-1, 0], [0, 1], [0, -1]]:
			var x: int = cx + d[0]
			var z: int = cz + d[1]
			if x < 0 or z < 0 or x >= nx or z >= nz:
				continue
			var kk := z * nx + x
			if mask[kk] == 0 and outside[kk] == 0:
				outside[kk] = 1
				stack.append(kk)
	var out := mask.duplicate()
	for k in out.size():
		if outside[k] == 0:
			out[k] = 1
	return out


## 底面(格子。穴なし)の外周の輪。格子の角(整数の座標)の並び。つながった塊ごとに 1 つ。各辺は、占有した格子を、時計回り(x 右、z 下)に回る向き。
static func _trace_loops(mask: PackedByteArray, nx: int, nz: int) -> Array:
	var next := {}                                                    # 始点(角) → 辺の終点の配列
	var edge_count := 0
	for iz in nz:
		for ix in nx:
			if mask[iz * nx + ix] == 0:
				continue
			if iz == 0 or mask[(iz - 1) * nx + ix] == 0:               # 上が空き
				_add_edge(next, Vector2i(ix, iz), Vector2i(ix + 1, iz))
				edge_count += 1
			if ix == nx - 1 or mask[iz * nx + ix + 1] == 0:            # 右が空き
				_add_edge(next, Vector2i(ix + 1, iz), Vector2i(ix + 1, iz + 1))
				edge_count += 1
			if iz == nz - 1 or mask[(iz + 1) * nx + ix] == 0:          # 下が空き
				_add_edge(next, Vector2i(ix + 1, iz + 1), Vector2i(ix, iz + 1))
				edge_count += 1
			if ix == 0 or mask[iz * nx + ix - 1] == 0:                 # 左が空き
				_add_edge(next, Vector2i(ix, iz + 1), Vector2i(ix, iz))
				edge_count += 1
	var loops: Array = []
	while not next.is_empty():
		var start: Vector2i = next.keys()[0]
		var loop: Array = []
		var cur := start
		var guard := edge_count + 4
		while guard > 0:
			guard -= 1
			var outs: Array = next.get(cur, [])
			if outs.is_empty():
				break
			var to: Vector2i = outs.pop_back()
			if outs.is_empty():
				next.erase(cur)
			else:
				next[cur] = outs
			loop.append(cur)
			cur = to
			if cur == start:
				break
		if loop.size() >= 4:
			loops.append(loop)
	return loops


static func _add_edge(next: Dictionary, from: Vector2i, to: Vector2i) -> void:
	if not next.has(from):
		next[from] = []
	(next[from] as Array).append(to)


## 凸な多角形に分ける: 簡略化した多角形(反時計回り。穴なし)を、耳切りで三角形にして、隣り合う三角形を、凸のまま辺の数が max_edges 以下の間、統合する(Hertel–Mehlhorn)。
## 戻り値: [{verts: Array(Vector2。反時計回り)、outer: Array(bool。辺 i = verts[i] → verts[i + 1] が、元の多角形の辺か)}]。
static func _convex_pieces(poly: PackedVector2Array, max_edges: int) -> Array:
	var n := poly.size()
	var tris := _ear_clip(poly)
	var pieces: Array = []                                           # 各部品 = 頂点の番号(poly の添字)の並び
	for t in tris:
		pieces.append(t)
	var merged := true
	while merged:
		merged = false
		for ia in pieces.size():
			for ib in range(ia + 1, pieces.size()):
				var m := _try_merge(pieces[ia], pieces[ib], poly, max_edges)
				if not m.is_empty():
					pieces[ia] = m
					pieces.remove_at(ib)
					merged = true
					break
			if merged:
				break
	var out: Array = []
	for pc: Array in pieces:
		var verts: Array = []
		var outer: Array = []
		for i in pc.size():
			verts.append(poly[pc[i]])
			outer.append((int(pc[i]) + 1) % n == int(pc[(i + 1) % pc.size()]))
		out.append({"verts": verts, "outer": outer})
	return out


## 耳切り。反時計回りの多角形を、三角形(頂点の番号 3 つ)に分ける。
static func _ear_clip(poly: PackedVector2Array) -> Array:
	var idx: Array = []
	for i in poly.size():
		idx.append(i)
	var tris: Array = []
	var guard := poly.size() * poly.size() + 10
	while idx.size() > 3 and guard > 0:
		guard -= 1
		var found := false
		for k in idx.size():
			var ia: int = idx[(k + idx.size() - 1) % idx.size()]
			var ib: int = idx[k]
			var ic: int = idx[(k + 1) % idx.size()]
			var a := poly[ia]
			var b := poly[ib]
			var c := poly[ic]
			if (b - a).cross(c - b) <= 1e-9:
				continue                                              # 凹(または一直線)の頂点は、耳でない
			var ear := true
			for j in idx:
				if j == ia or j == ib or j == ic:
					continue
				if _in_triangle(poly[j], a, b, c):
					ear = false
					break
			if ear:
				tris.append([ia, ib, ic])
				idx.remove_at(k)
				found = true
				break
		if not found:                                                 # 退化した形(一直線の並び)。先頭を切って、先へ進む
			tris.append([idx[0], idx[1], idx[2]])
			idx.remove_at(1)
	if idx.size() == 3 and (poly[idx[1]] - poly[idx[0]]).cross(poly[idx[2]] - poly[idx[1]]) > 1e-9:
		tris.append([idx[0], idx[1], idx[2]])                         # 向きが逆(時計回り)・一直線の三角形は、捨てる
	return tris


static func _in_triangle(p: Vector2, a: Vector2, b: Vector2, c: Vector2) -> bool:
	var d1 := (b - a).cross(p - a)
	var d2 := (c - b).cross(p - b)
	var d3 := (a - c).cross(p - c)
	return d1 >= -1e-9 and d2 >= -1e-9 and d3 >= -1e-9          # 辺の上の頂点も「中」(対角線の上に凹の頂点が乗る形で、切り欠きを覆わない)


## 2 つの部品(頂点の番号の並び。反時計回り)が、辺を共有していれば、統合する。統合したものが凸で、辺の数が max_edges 以下なら、その並びを返す。だめなら、空の配列。
static func _try_merge(pa: Array, pb: Array, poly: PackedVector2Array, max_edges: int) -> Array:
	var na := pa.size()
	var nb := pb.size()
	if na + nb - 2 > max_edges:
		return []
	for a in na:
		var i: int = pa[a]
		var j: int = pa[(a + 1) % na]
		for b in nb:
			if pb[b] == j and pb[(b + 1) % nb] == i:
				# 統合: j から A を回って i まで、続けて B の i の次から j の前まで
				var merged: Array = []
				for k in na:
					merged.append(pa[(a + 1 + k) % na])                # j, …, i
				for k in range(2, nb):
					merged.append(pb[(b + k) % nb])                    # B の、i の次 … j の前
				if _is_convex(merged, poly):
					return merged
				return []
	return []


static func _is_convex(idx: Array, poly: PackedVector2Array) -> bool:
	var n := idx.size()
	for k in n:
		var a := poly[idx[(k + n - 1) % n]]
		var b := poly[idx[k]]
		var c := poly[idx[(k + 1) % n]]
		if (b - a).cross(c - b) < -1e-6:
			return false
	return true
