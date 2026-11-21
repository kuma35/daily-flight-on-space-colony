extends RefCounted
## Splits a LOD2 building's mesh into a few boxes for collision (pure functions).
##
## JP: LOD2 の建物のメッシュから、衝突判定用の**複数の直方体**を作る(2026-11-21。ユーザー指示)。低層階(基壇)が広く、一部だけ超高層の建物は、
## LOD1 の「1 棟 = 1 つの箱」だと、基壇の上空まで衝突する。屋根の高さの地図 → 段(高さのまとまり) → 長方形、の順に分ける。
## 座標は、建物の箱の座標系(x = 幅の向き、y = 上(底 = 0)、z = 奥行きの向き)。Godot のシーンを使わない純粋な関数なので、検査できる。
## `class_name` は付けない(`--script` の検査で認識されないため)。使う側は preload する。
##
## 箱 = [x0, x1, z0, z1, h](底は 0 から h まで)。

## 既定の設定。cell = 格子の大きさ(m)、max_tiers = 屋根の高さの段の数の上限、tier_penalty = 段を 1 つ増やすときの減点(m × 格子。段を増やして減る「箱の高さの余り」がこれ未満なら、増やさない)、
## smooth = 各段の領域の細い隙間・出入りを埋める(閉じる)格子の数(0 = 埋めない。曲線の多い建物で、長方形が増えすぎるのを防ぐ)、
## min_unit = **分割の最低単位**(m。0 = 無し)。各段の領域から、この大きさの正方形が入らない所(細い出っ張り・小さな突起・塔の細い部分)を取り除く(開く = 縮めてから戻す)。
## それより細かいものは、衝突判定にしない(スルー)。呼ぶ側(`ColonyProps`)が、LOD1 のフットプリントの短辺 × 係数で渡す。
## rects_per_tier = 各段の領域に**内接する最大の長方形**を、大きい順に最大いくつ取るか(0 = 内接ではなく、領域を長方形に隙間なく分ける)。
## 内接する長方形は、実物より小さめになる(領域からはみ出さない)ので、「高層階は、建物よりちょっと小さめ」(ユーザー指示 2026-11-21)にあたる。
## 外周は、さらに inset だけ寄せる(`shrink_exposed`)。2 つ目以降の長方形は、1 つ目の 1/4 の面積以上のものだけ。
## fit = 長方形の取り方。0 = 内接(領域の中だけでできた最大の長方形)、1 = **外接**(領域の、つながった塊を囲む長方形。内接でなくてよい。ユーザー指示 2026-11-21。
## 凹んだ形では、実物より大きくなるが、外周を寄せて小さめにする)。fit = 1 は、塊の大きい順に rects_per_tier 個。
## min_area = これ未満の長方形は捨てる(m²)、max_boxes = 箱の数の上限(超えたら、段・格子を粗くしてやり直す)、
## inset = 外に面した壁を内側へ寄せる量(m。`shrink_exposed`)。
const DEFAULTS := {"cell": 2.0, "max_tiers": 5, "tier_penalty": 60.0, "min_area": 6.0, "max_boxes": 16, "smooth": 1, "min_unit": 0.0, "rects_per_tier": 0, "fit": 0, "inset": 1.5}
## 屋根とみなす面の、法線の上向きの成分(これより上向き)。
const ROOF_NY := 0.3
## 屋根の高さがこれ未満の格子は、空き(m)。
const MIN_ROOF_H := 0.5


## メッシュ(ArrayMesh)の三角形を、頂点 3 つずつの配列にする。xf = 頂点の変換(建物の箱の座標系へ)。
static func triangles_of(mesh: Mesh, xf := Transform3D.IDENTITY) -> PackedVector3Array:
	var out := PackedVector3Array()
	if mesh == null:
		return out
	for s in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var idx = arrays[Mesh.ARRAY_INDEX]
		if idx == null or (idx as PackedInt32Array).is_empty():
			for i in verts.size():
				out.append(xf * verts[i])
		else:
			for i in (idx as PackedInt32Array):
				out.append(xf * verts[i])
	return out


## 屋根の高さの地図。上向きの面(法線の y が ROOF_NY より上向き)の、格子の中心の高さ(最大)。
## 戻り値: {x0, z0, cell, nx, nz, h: PackedFloat32Array(nx × nz。空き = -1)}。屋根が無ければ nx = 0。
## JP: 三角形は、外向きが時計回り(Godot の表。`terrain_lod2.gd` の法線と同じ)なので、外向きの法線 = (c − a) × (b − a)。
static func roof_map(tris: PackedVector3Array, cell: float) -> Dictionary:
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	var roofs: Array = []
	for i in range(0, tris.size() - 2, 3):
		var a := tris[i]
		var b := tris[i + 1]
		var c := tris[i + 2]
		var n := (c - a).cross(b - a)
		if n.length_squared() < 1e-12 or n.y / n.length() <= ROOF_NY:
			continue
		roofs.append([a, b, c])
		for v: Vector3 in [a, b, c]:
			lo = Vector2(minf(lo.x, v.x), minf(lo.y, v.z))
			hi = Vector2(maxf(hi.x, v.x), maxf(hi.y, v.z))
	if roofs.is_empty():
		return {"x0": 0.0, "z0": 0.0, "x1": 0.0, "z1": 0.0, "cell": cell, "nx": 0, "nz": 0, "h": PackedFloat32Array()}
	var nx := maxi(int(ceil((hi.x - lo.x) / cell)), 1)
	var nz := maxi(int(ceil((hi.y - lo.y) / cell)), 1)
	var h := PackedFloat32Array()
	h.resize(nx * nz)
	h.fill(-1.0)
	for t: Array in roofs:
		var a: Vector3 = t[0]
		var b: Vector3 = t[1]
		var c: Vector3 = t[2]
		var min_x := minf(a.x, minf(b.x, c.x))
		var max_x := maxf(a.x, maxf(b.x, c.x))
		var min_z := minf(a.z, minf(b.z, c.z))
		var max_z := maxf(a.z, maxf(b.z, c.z))
		var ix0 := clampi(int(floor((min_x - lo.x) / cell)), 0, nx - 1)
		var ix1 := clampi(int(floor((max_x - lo.x) / cell)), 0, nx - 1)
		var iz0 := clampi(int(floor((min_z - lo.y) / cell)), 0, nz - 1)
		var iz1 := clampi(int(floor((max_z - lo.y) / cell)), 0, nz - 1)
		var det := (b.z - c.z) * (a.x - c.x) + (c.x - b.x) * (a.z - c.z)
		if absf(det) < 1e-9:
			continue
		for iz in range(iz0, iz1 + 1):
			for ix in range(ix0, ix1 + 1):
				var px := lo.x + (ix + 0.5) * cell
				var pz := lo.y + (iz + 0.5) * cell
				var w0 := ((b.z - c.z) * (px - c.x) + (c.x - b.x) * (pz - c.z)) / det
				var w1 := ((c.z - a.z) * (px - c.x) + (a.x - c.x) * (pz - c.z)) / det
				var w2 := 1.0 - w0 - w1
				if w0 < -1e-6 or w1 < -1e-6 or w2 < -1e-6:
					continue
				var y := w0 * a.y + w1 * b.y + w2 * c.y
				var k := iz * nx + ix
				if y > h[k]:
					h[k] = y
	return {"x0": lo.x, "z0": lo.y, "x1": hi.x, "z1": hi.y, "cell": cell, "nx": nx, "nz": nz, "h": h}


## メッシュの三角形から、箱の配列を作る(外周を寄せる前の、格子にそろった箱)。params は DEFAULTS を上書きする。
## 屋根が無い・小さすぎるときは、空の配列(呼ぶ側は、LOD1 の箱のままにする)。箱が上限を超えたら、段の数を減らし、格子を粗くして、やり直す。
static func split(tris: PackedVector3Array, params := {}) -> Array:
	var p := DEFAULTS.duplicate()
	p.merge(params, true)
	var cell := float(p["cell"])
	var tiers := int(p["max_tiers"])
	var boxes: Array = []
	for attempt in 6:
		var map := roof_map(tris, cell)
		if int(map["nx"]) == 0:
			return []
		boxes = _boxes_from_map(map, tiers, float(p["tier_penalty"]), float(p["min_area"]), int(p["smooth"]), float(p["min_unit"]), int(p["rects_per_tier"]), int(p["fit"]))
		if boxes.size() <= int(p["max_boxes"]):
			return boxes if _tall_ok(boxes, map) else []
		tiers = maxi(tiers - 1, 1)
		cell *= 1.25
	# 上限を超えたままのときは、体積(面積 × 高さ)の大きい順に残す(小さくても高い塔を、先に捨てない)
	boxes.sort_custom(func(a: Array, b: Array) -> bool: return _area(a) * float(a[4]) > _area(b) * float(b[4]))
	boxes.resize(int(p["max_boxes"]))
	return boxes


## 高い所が落ちていないか: 最も高い箱の高さが、屋根の高さ(上位 2 % の突起を除く)の 8 割以上。足りなければ、false(呼ぶ側は、次の細かさへ進む)。
## 最低単位より細い所はスルーする約束(突起)だが、段が多い建物で、塔の段ごと消えて、基壇の高さの箱だけが残る、ということは避ける。
static func _tall_ok(boxes: Array, map: Dictionary) -> bool:
	if boxes.is_empty():
		return true
	var top := 0.0
	for b: Array in boxes:
		top = maxf(top, float(b[4]))
	return top >= 0.8 * _roof_top(map)


## 箱の +x・+z 側の端を、屋根の実際の広がり(map.x1・z1)までに収める(格子の数を切り上げるので、最後の格子が、実際の縁より外へ出る)。
static func _clamped(box: Array, map: Dictionary) -> Array:
	box[1] = minf(float(box[1]), float(map["x1"]))
	box[3] = minf(float(box[3]), float(map["z1"]))
	return box


## 屋根の高さの、上位 2 % を除いた最大(2 % 未満の面積の、細い突起・アンテナを除く)。
static func _roof_top(map: Dictionary) -> float:
	var hs := PackedFloat32Array()
	for v in (map["h"] as PackedFloat32Array):
		if v >= MIN_ROOF_H:
			hs.append(v)
	return _percentile(hs, 0.98) if not hs.is_empty() else 0.0


static func _area(b: Array) -> float:
	return (float(b[1]) - float(b[0])) * (float(b[3]) - float(b[2]))


## 屋根の高さの地図から、段(高さのまとまり)ごとの長方形を作る。
## 段は、屋根の高さの分布を、`max_tiers` 以下の区間に分ける(1 次元の動的計画法)。区間の高さ = その区間の最大。
## 「区間の最大より低い格子の高さの差(箱の高さの余り)」の合計が最小になる分け方。段を 1 つ増やす減点が tier_penalty。
static func _boxes_from_map(map: Dictionary, max_tiers: int, tier_penalty: float, min_area: float, smooth: int, min_unit: float, rects_per_tier: int, fit: int) -> Array:
	var nx: int = map["nx"]
	var nz: int = map["nz"]
	var cell: float = map["cell"]
	var h: PackedFloat32Array = map["h"]
	var occupied := false
	for v in h:
		if v >= MIN_ROOF_H:
			occupied = true
			break
	if not occupied:
		return []
	var cuts := _tier_cuts(h, max_tiers, tier_penalty)            # 段が 1 つなら、境は空
	var tier := PackedInt32Array()
	tier.resize(h.size())
	tier.fill(-1)
	for k in h.size():
		if h[k] >= MIN_ROOF_H:
			var t := 0
			while t < cuts.size() and h[k] > cuts[t]:
				t += 1
			tier[k] = t
	# 段の境のばらつき(1 格子だけ段が違う、など)を、周囲の多数決でならす(2 回)。占有した格子の、段だけを変える
	for pass_i in 2:
		tier = _majority(tier, nx, nz)
	# 段 t の長方形は、「段が t 以上の格子」全体を覆う(上の段の格子も含める。上の段の格子は、より高い箱が覆うので、和集合は正しい)。
	# 段ごとに「その段だけ」を覆うより、形が単純(入れ子)で、長方形の数が少なくなる。箱の高さ = その箱が覆う、段 t の格子の屋根の最大
	var boxes: Array = []
	var tier_count := 0
	for k in tier.size():
		tier_count = maxi(tier_count, tier[k] + 1)
	for t in tier_count:
		# 段 t 以上の領域(閉じる = 細い隙間・出入りを埋める)。used = まだ長方形で覆っていない格子
		var region := PackedByteArray()
		region.resize(h.size())
		for k in h.size():
			region[k] = 1 if tier[k] >= t else 0
		# 最低単位 min_unit(m)があれば、まず、それより小さい隙間(中庭・窓・凹み)を埋め(閉じる)、そのあと、それより細かい出っ張り・突起を取り除く(開く。スルー)。
		# 屋根は、完全な長方形になっていない(中庭・凹みがある)ので、先に隙間を埋めないと、最低単位の正方形が入らず、何も残らない
		var unit_cells := int(round(min_unit / cell))
		region = _close(region, nx, nz, maxi(smooth, unit_cells / 2))
		# 上の段(高層階)ほど、細くてよい(塔は、建物の短辺より細いのがふつう。細い塔を、突起として捨てると、塔に衝突しなくなる)。段 t の最低単位 = min_unit / (1 + t)
		region = _open(region, nx, nz, int(round(float(unit_cells) / float(1 + t))))
		if rects_per_tier > 0:
			if fit == 1:
				_bounding_boxes(boxes, region, tier, h, cuts, t, map, rects_per_tier, min_area)
			else:
				_inscribed_boxes(boxes, region, tier, h, cuts, t, map, rects_per_tier, min_area)
			continue
		var used := PackedByteArray()
		used.resize(h.size())
		for iz in nz:
			for ix in nx:
				var k := iz * nx + ix
				if region[k] == 0 or used[k] == 1:
					continue
				var w := 1
				while ix + w < nx and region[k + w] == 1 and used[k + w] == 0:
					w += 1
				var d := 1
				while iz + d < nz:
					var ok := true
					for dx in w:
						var kk := (iz + d) * nx + ix + dx
						if region[kk] == 0 or used[kk] == 1:
							ok = false
							break
					if not ok:
						break
					d += 1
				var top := 0.0
				var heights := PackedFloat32Array()
				for dz in d:
					for dx in w:
						var kk2 := (iz + dz) * nx + ix + dx
						used[kk2] = 1
						if tier[kk2] == t:
							# 多数決で段が下がった格子は、その段の上限(cuts[t])までの高さにする(上の段の高さを、低い段の箱に持ち込まない)
							var hh: float = h[kk2] if t >= cuts.size() else minf(h[kk2], cuts[t])
							heights.append(hh)
				top = _percentile(heights, 0.95) if not heights.is_empty() else 0.0       # 高さは、上位 5 % の細い突起を除く(スルー)
				if top <= 0.0:
					continue                          # 上の段の格子・閉じて足した格子だけの長方形(より高い箱が覆うか、覆う必要が無い)
				var x0 := float(map["x0"]) + ix * cell
				var z0 := float(map["z0"]) + iz * cell
				var box := _clamped([x0, x0 + w * cell, z0, z0 + d * cell, top], map)
				if _area(box) >= min_area:
					boxes.append(box)
	return boxes


## 段 t の領域 region に内接する最大の長方形を、大きい順に最大 count 個、boxes に足す(`rects_per_tier`)。
## 箱の高さ = 長方形の中の、段 t 以上の格子の屋根の高さ(段の上限 cuts[t] で頭打ち)の、上位 5 % を除いた最大。段 t 以上の格子が無い長方形は、足さない。
static func _inscribed_boxes(boxes: Array, region: PackedByteArray, tier: PackedInt32Array, h: PackedFloat32Array, cuts: PackedFloat32Array, t: int, map: Dictionary, count: int, min_area: float) -> void:
	var nx: int = map["nx"]
	var nz: int = map["nz"]
	var cell: float = map["cell"]
	var work := region.duplicate()
	var first_area := 0
	for i in count:
		var r := _max_rect(work, nx, nz)                       # [ix, iz, w, d]。無ければ、面積 0
		var area: int = r[2] * r[3]
		if area == 0 or (i > 0 and area * 4 < first_area):
			return
		if i == 0:
			first_area = area
		var heights := PackedFloat32Array()
		for dz in int(r[3]):
			for dx in int(r[2]):
				var kk: int = (int(r[1]) + dz) * nx + int(r[0]) + dx
				work[kk] = 0                                    # 次の長方形は、この外から取る
				if tier[kk] >= t:
					heights.append(h[kk] if t >= cuts.size() else minf(h[kk], cuts[t]))
		if heights.is_empty():
			continue
		var x0 := float(map["x0"]) + int(r[0]) * cell
		var z0 := float(map["z0"]) + int(r[1]) * cell
		var box := _clamped([x0, x0 + int(r[2]) * cell, z0, z0 + int(r[3]) * cell, _percentile(heights, 0.95)], map)
		if _area(box) >= min_area:
			boxes.append(box)


## 段 t の領域 region の、つながった塊(上下左右。大きい順に最大 count 個)を、それぞれ囲む長方形(外接)を、boxes に足す(`fit` = 1)。
## 箱の高さは、`_inscribed_boxes` と同じ(塊の中の、段 t 以上の格子の屋根の、上位 5 % を除いた最大。段の上限で頭打ち)。
static func _bounding_boxes(boxes: Array, region: PackedByteArray, tier: PackedInt32Array, h: PackedFloat32Array, cuts: PackedFloat32Array, t: int, map: Dictionary, count: int, min_area: float) -> void:
	var nx: int = map["nx"]
	var nz: int = map["nz"]
	var cell: float = map["cell"]
	var label := PackedInt32Array()
	label.resize(nx * nz)
	var comps: Array = []                                  # 塊: [格子の数, x0, z0, x1, z1(両端を含む)]
	for iz in nz:
		for ix in nx:
			var k := iz * nx + ix
			if region[k] == 0 or label[k] != 0:
				continue
			var id := comps.size() + 1
			var stack: Array = [k]
			label[k] = id
			var c := [0, ix, iz, ix, iz]
			while not stack.is_empty():
				var cur: int = stack.pop_back()
				var cx := cur % nx
				var cz := cur / nx
				c[0] += 1
				c[1] = mini(c[1], cx)
				c[2] = mini(c[2], cz)
				c[3] = maxi(c[3], cx)
				c[4] = maxi(c[4], cz)
				for d in [[1, 0], [-1, 0], [0, 1], [0, -1]]:
					var x: int = cx + d[0]
					var z: int = cz + d[1]
					if x < 0 or z < 0 or x >= nx or z >= nz:
						continue
					var kk := z * nx + x
					if region[kk] == 1 and label[kk] == 0:
						label[kk] = id
						stack.append(kk)
			comps.append(c)
	var order := range(comps.size())
	order.sort_custom(func(a: int, b: int) -> bool: return comps[a][0] > comps[b][0])
	var first := 0
	for n in mini(count, order.size()):
		var c: Array = comps[order[n]]
		if n > 0 and c[0] * 4 < first:
			break
		if n == 0:
			first = c[0]
		var heights := PackedFloat32Array()
		for iz in range(c[2], c[4] + 1):
			for ix in range(c[1], c[3] + 1):
				var kk := iz * nx + ix
				if label[kk] == order[n] + 1 and tier[kk] >= t:
					heights.append(h[kk] if t >= cuts.size() else minf(h[kk], cuts[t]))
		if heights.is_empty():
			continue
		var x0 := float(map["x0"]) + int(c[1]) * cell
		var z0 := float(map["z0"]) + int(c[2]) * cell
		var box := _clamped([x0, x0 + (int(c[3]) - int(c[1]) + 1) * cell, z0, z0 + (int(c[4]) - int(c[2]) + 1) * cell, _percentile(heights, 0.95)], map)
		if _area(box) >= min_area:
			boxes.append(box)


## 2 値の格子(1 = 中)の、中だけでできた最大の長方形。[ix, iz, w, d](格子の単位)。中が無ければ [0, 0, 0, 0]。
## 行ごとにヒストグラム(その列の、上へ続く中の格子の数)を作り、最大の長方形を、スタックで O(格子の数) で探す。
static func _max_rect(grid: PackedByteArray, nx: int, nz: int) -> Array:
	var best := [0, 0, 0, 0]
	var best_area := 0
	var hist := PackedInt32Array()
	hist.resize(nx)
	for iz in nz:
		for ix in nx:
			hist[ix] = hist[ix] + 1 if grid[iz * nx + ix] == 1 else 0
		var stack: Array = []                                   # 列の番号(高さが単調に増える)
		for ix in nx + 1:
			var cur := hist[ix] if ix < nx else 0
			while not stack.is_empty() and hist[stack.back()] >= cur:
				var top_i: int = stack.pop_back()
				var hh := hist[top_i]
				var left: int = stack.back() + 1 if not stack.is_empty() else 0
				var w := ix - left
				if hh * w > best_area:
					best_area = hh * w
					best = [left, iz - hh + 1, w, hh]
			stack.append(ix)
	return best


## 昇順に並べ替えた p 分位(0〜1)の値。
static func _percentile(values: PackedFloat32Array, p: float) -> float:
	var sorted := values.duplicate()
	sorted.sort()
	return sorted[clampi(int(floor(p * (sorted.size() - 1) + 0.5)), 0, sorted.size() - 1)]


## 領域(1 = 中)を、s × s 格子の正方形で「開く」(縮めてから戻す)。正方形が入らない所(細い出っ張り・小さな突起)が消える。s ≤ 1 なら、そのまま。
## 縮める = s × s の窓が全部「中」の格子だけ残す。戻す = 残った格子から s × s ぶん広げる。累積和で行う(窓が大きくても、格子の数に比例)。
static func _open(region: PackedByteArray, nx: int, nz: int, s: int) -> PackedByteArray:
	if s <= 1:
		return region
	s = mini(s, mini(nx, nz))                              # 最低単位が屋根の広がりより大きい(LOD1 の短辺は、屋根の実際の幅より少し大きい)ときは、広がりいっぱいまで
	# 累積和: P[(z + 1) * (nx + 1) + x + 1] = region[0..x][0..z] の和
	var stride := nx + 1
	var pre := PackedInt32Array()
	pre.resize((nz + 1) * stride)
	for z in nz:
		var row := 0
		for x in nx:
			row += region[z * nx + x]
			pre[(z + 1) * stride + x + 1] = pre[z * stride + x + 1] + row
	# 縮めた結果: 窓の左上が (x, z) の窓が、全部 1 なら、その位置に印を付ける
	var seed := PackedByteArray()
	seed.resize(nx * nz)
	for z in range(0, nz - s + 1):
		for x in range(0, nx - s + 1):
			var sum := pre[(z + s) * stride + x + s] - pre[z * stride + x + s] - pre[(z + s) * stride + x] + pre[z * stride + x]
			if sum == s * s:
				seed[z * nx + x] = 1
	# 戻す: 印の位置から、右下へ s × s ぶん広げる(差分の累積で、重なりを数える)
	var diff := PackedInt32Array()
	diff.resize((nz + 1) * (nx + 1))
	for z in range(0, nz - s + 1):
		for x in range(0, nx - s + 1):
			if seed[z * nx + x] == 1:
				diff[z * stride + x] += 1
				diff[z * stride + x + s] -= 1
				diff[(z + s) * stride + x] -= 1
				diff[(z + s) * stride + x + s] += 1
	var out := PackedByteArray()
	out.resize(nx * nz)
	var col := PackedInt32Array()
	col.resize(nx)
	for z in nz:
		var run := 0
		for x in nx:
			col[x] += diff[z * stride + x]
			run += col[x]
			out[z * nx + x] = 1 if run > 0 else 0
	return out


## 領域(1 = 中)を、r 格子ぶん「閉じる」(膨らませてから縮める)。細い隙間・小さな出入りが埋まる。縮めるとき、範囲の外は「中」とみなさない(縁を削らない)ため、
## 領域の外側に r 格子の余白を足して処理する。r = 0 なら、そのまま。膨らます・縮めるは、行と列に分けて、累積和で行う(窓が大きくても、格子の数に比例)。
static func _close(region: PackedByteArray, nx: int, nz: int, r: int) -> PackedByteArray:
	if r <= 0:
		return region
	var w := nx + 2 * r
	var d := nz + 2 * r
	var big := PackedByteArray()
	big.resize(w * d)
	for iz in nz:
		for ix in nx:
			big[(iz + r) * w + ix + r] = region[iz * nx + ix]
	big = _window(big, w, d, r, true)             # 膨らます(窓に 1 が 1 つでもあれば 1)
	big = _window(big, w, d, r, false)            # 縮める(窓が全部 1 のときだけ 1。範囲の外は 0)
	var out := PackedByteArray()
	out.resize(nx * nz)
	for iz in nz:
		for ix in nx:
			out[iz * nx + ix] = big[(iz + r) * w + ix + r]
	return out


## 2 値の格子 g(w × d)に、半径 r の正方形の窓を掛ける(行 → 列の順に、1 次元の窓を 2 回)。any = true: 窓の中に 1 が 1 つでもあれば 1(膨らます)、
## false: 窓が全部 1(窓は範囲の外にはみ出せない。はみ出す位置は 0)のとき 1(縮める)。
static func _window(g: PackedByteArray, w: int, d: int, r: int, any: bool) -> PackedByteArray:
	var tmp := PackedByteArray()
	tmp.resize(w * d)
	var line := PackedInt32Array()
	var size := maxi(w, d)
	line.resize(size + 1)
	for z in d:                                                    # 行(x 方向)
		for x in w:
			line[x + 1] = line[x] + g[z * w + x]
		for x in w:
			tmp[z * w + x] = _window_hit(line, x, w, r, any)
	var out := PackedByteArray()
	out.resize(w * d)
	for x in w:                                                    # 列(z 方向)
		for z in d:
			line[z + 1] = line[z] + tmp[z * w + x]
		for z in d:
			out[z * w + x] = _window_hit(line, z, d, r, any)
	return out


## 累積和 line(長さ n + 1)で、位置 i の半径 r の窓の判定。any = true: 1 が 1 つでもある、false: 窓が範囲の中に収まり、全部 1。
static func _window_hit(line: PackedInt32Array, i: int, n: int, r: int, any: bool) -> int:
	var lo := maxi(i - r, 0)
	var hi := mini(i + r + 1, n)
	var count := line[hi] - line[lo]
	if any:
		return 1 if count > 0 else 0
	return 1 if (i - r >= 0 and i + r + 1 <= n and count == 2 * r + 1) else 0


## 段の地図を、3 × 3 の多数決でならす(占有した格子の段だけを変える。空き(-1)はそのまま)。
static func _majority(tier: PackedInt32Array, nx: int, nz: int) -> PackedInt32Array:
	var out := tier.duplicate()
	for iz in nz:
		for ix in nx:
			var k := iz * nx + ix
			if tier[k] < 0:
				continue
			var votes := {}
			for dz in range(-1, 2):
				for dx in range(-1, 2):
					var x := ix + dx
					var z := iz + dz
					if x < 0 or z < 0 or x >= nx or z >= nz:
						continue
					var v := tier[z * nx + x]
					if v >= 0:
						votes[v] = int(votes.get(v, 0)) + 1
			var best := tier[k]
			var best_n := 5                                # 過半数(9 のうち 6 以上)が別の段のときだけ、変える(角・細い部分を削らない)
			for v: int in votes:
				if v != tier[k] and int(votes[v]) > best_n:
					best = v
					best_n = int(votes[v])
			out[k] = best
	return out


## 屋根の高さの分布を区間に分ける境(各区間の最大の高さ。最後の区間の最大は含めない)。占有した格子が無ければ空。
static func _tier_cuts(h: PackedFloat32Array, max_tiers: int, penalty: float) -> PackedFloat32Array:
	# 1 m の階級ごとの、格子の数・高さの合計・最大
	var count := {}
	var total := {}
	var top := {}
	for v in h:
		if v >= MIN_ROOF_H:
			var b := int(floor(v))
			count[b] = int(count.get(b, 0)) + 1
			total[b] = float(total.get(b, 0.0)) + v
			top[b] = maxf(float(top.get(b, 0.0)), v)
	if count.is_empty():
		return PackedFloat32Array()
	var bins := count.keys()
	bins.sort()
	var n := bins.size()
	var cc := PackedFloat64Array()
	var ss := PackedFloat64Array()
	var mx := PackedFloat64Array()
	cc.resize(n + 1)
	ss.resize(n + 1)
	mx.resize(n)
	for i in n:
		cc[i + 1] = cc[i] + float(count[bins[i]])
		ss[i + 1] = ss[i] + float(total[bins[i]])
		mx[i] = float(top[bins[i]])
	var tiers := clampi(max_tiers, 1, n)
	# dp[t * n + j] = 階級 0..j を t 個の区間に分けたときの、余りの最小。cost(i, j) = mx[j] × 格子の数 − 高さの合計
	# (入れ子の Packed 配列への代入は、書き戻されないので、平らな 1 本の配列にする)
	var inf := 1.0e30
	var dp := PackedFloat64Array()
	var from := PackedInt32Array()
	dp.resize((tiers + 1) * n)
	dp.fill(inf)
	from.resize((tiers + 1) * n)
	for j in n:
		dp[n + j] = mx[j] * (cc[j + 1] - cc[0]) - (ss[j + 1] - ss[0])
	for t in range(2, tiers + 1):
		for j in range(t - 1, n):
			for i in range(t - 1, j + 1):
				var c := dp[(t - 1) * n + i - 1] + mx[j] * (cc[j + 1] - cc[i]) - (ss[j + 1] - ss[i])
				if c < dp[t * n + j]:
					dp[t * n + j] = c
					from[t * n + j] = i
	var best_t := 1
	var best := dp[n + n - 1] + penalty
	for t in range(2, tiers + 1):
		var c := dp[t * n + n - 1] + penalty * t
		if c < best:
			best = c
			best_t = t
	var cuts := PackedFloat32Array()
	var j := n - 1
	for t in range(best_t, 1, -1):
		var i: int = from[t * n + j]
		cuts.append(float(mx[i - 1]))                  # 区間 t の始め i の 1 つ前の階級の最大 = 区間 t − 1 の最大
		j = i - 1
	cuts.reverse()
	return cuts


## 箱のうち、外に面した壁を、内側へ inset(m)寄せる(他の箱に接している面は、そのまま = 隙間を作らない)。
## 面の外側 0.25 m の点を、面に沿って 1 m おきに調べ、**どの点も、同じ高さ以上の別の箱に入っていない**面を、外に面しているとする(一部でも接していれば、寄せない)。
## 外に面した面の外側に、**低い別の箱**(基壇)がある場合(塔の、基壇より上の壁)は、そのまま寄せると、塔と基壇の間に、建物の中の隙間ができる。
## そこで、**裾の箱**(その面だけ寄せない元の位置のまま、低い箱の屋根の高さまで)を、最後に足す。戻り値 = 寄せた箱(元と同じ数・順番)+ 裾の箱。
## 寄せて幅・奥行きが 0.5 m 未満になる向きは、寄せない。
static func shrink_exposed(boxes: Array, inset: float) -> Array:
	var out: Array = []
	var skirts: Array = []
	for i in boxes.size():
		var b: Array = boxes[i]
		var nb: Array = b.duplicate()
		var restore := {}                          # 裾の箱で元の位置に戻す面 → その面の外側の、低い箱の高さ
		if inset > 0.0:
			for side in 4:
				var e := _exposure(boxes, i, side)
				if e["exposed"] and _shrink_side(nb, side, inset) and float(e["lower_h"]) > 0.0:
					restore[side] = float(e["lower_h"])
		out.append(nb)
		if not restore.is_empty():
			var sk: Array = nb.duplicate()
			var h := INF
			for side: int in restore:
				sk[side] = b[side]
				h = minf(h, float(restore[side]))
			sk[4] = minf(h, float(b[4]))
			skirts.append(sk)
	return out + skirts


## 箱 nb の面 side(0 = x0 側、1 = x1 側、2 = z0 側、3 = z1 側)を、inset だけ内側へ寄せる。寄せられたら true。
static func _shrink_side(nb: Array, side: int, inset: float) -> bool:
	match side:
		0:
			if nb[1] - (nb[0] + inset) >= 0.5:
				nb[0] += inset
				return true
		1:
			if (nb[1] - inset) - nb[0] >= 0.5:
				nb[1] -= inset
				return true
		2:
			if nb[3] - (nb[2] + inset) >= 0.5:
				nb[2] += inset
				return true
		_:
			if (nb[3] - inset) - nb[2] >= 0.5:
				nb[3] -= inset
				return true
	return false


## 箱 i の面 side の外側の様子。{exposed: 面の外側の点の、どれも、同じ高さ以上の別の箱に入っていない、lower_h: 外側にある低い箱の高さの最大(無ければ 0)}。
## 一部でも、同じ高さ以上の別の箱に接していれば、その面は寄せない(寄せると、接している部分が、箱の間の隙間になる。同じ段の隣り合う箱の間に、細い溝ができる)。
## 点ごとに、全部の箱を調べる(最初に見つけた箱で止めない。基壇の箱が先にあると、隣の高い箱を見落とす)。
static func _exposure(boxes: Array, i: int, side: int) -> Dictionary:
	var b: Array = boxes[i]
	var along_x := side >= 2                          # z 側の面は、x に沿って調べる
	var lo: float = b[0] if along_x else b[2]
	var hi: float = b[1] if along_x else b[3]
	var steps := maxi(int(ceil((hi - lo) / 1.0)), 1)
	var high := 0
	var lower_h := 0.0
	for s in steps:
		var u := lo + (s + 0.5) * (hi - lo) / steps
		var x: float
		var z: float
		match side:
			0:
				x = b[0] - 0.25
				z = u
			1:
				x = b[1] + 0.25
				z = u
			2:
				x = u
				z = b[2] - 0.25
			_:
				x = u
				z = b[3] + 0.25
		var covered_high := false
		var lower_here := 0.0
		for j in boxes.size():
			if j == i:
				continue
			var o: Array = boxes[j]
			if x >= o[0] and x <= o[1] and z >= o[2] and z <= o[3]:
				if float(o[4]) >= float(b[4]) - 0.01:
					covered_high = true
				else:
					lower_here = maxf(lower_here, float(o[4]))
		if covered_high:
			high += 1
		lower_h = maxf(lower_h, lower_here)
	return {"exposed": high == 0, "lower_h": lower_h}
