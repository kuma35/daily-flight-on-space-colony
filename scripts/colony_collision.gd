extends RefCounted
## Simplified collision for flight: shrunken boxes for buildings, a lowered ground.
##
## JP: 飛行の衝突判定は、シミュレーションでなくアクション寄り(SPEC.md 開発原則)。
## - 実物より小さめにして、かすったくらいでは墜落としない(接触付近は衝突とみなさない)。
## - 形は簡略化する。建物は鉛直な箱 1 つ(屋根の張り出しは無視)。地面は、見えている地面に GROUND_MARGIN だけ下げる(0 m = 触れたら墜落)。
## - 判定用のデータは、建物を作るときに 1 回だけ作ってセットする(ColonyProps が append_building で積む)。実行時には作らない。
##
## データは PackedFloat32Array に平らに並べる: 1 棟 STRIDE 個(中身は下の STRIDE の説明)。
## 判定は、前のステップから今のステップへの線分で行う(高速で、1 ステップが建物より長く進んでもすり抜けない)。

## 地面の判定を、見えている地面より下げる距離(m)。この深さまで潜ったら墜落。0 = 触れたら墜落(2026-11-03 に 2 → 0。尾根すれすれのフライパスの感覚を優先)。
const GROUND_MARGIN := 0.0
## 建物の判定を、実物より小さくする割合。半幅・半奥行き = 実物の半分 × WIDTH_SCALE、高さ = 屋根までの高さ × HEIGHT_SCALE。
const WIDTH_SCALE := 0.9
const HEIGHT_SCALE := 0.9
## 屋上側の余裕(m)の上限。高さの縮小は割合だと高いビルで大きくなりすぎる(120 m で 12 m)ので、この値で頭打ちにする。
const ROOF_MARGIN_MAX := 3.0

## 1 棟の数値の個数: [底の中心 x y z, 上向き x y z, 幅の向き x y z, 半幅, 半奥行き, 高さ]。
const STRIDE := 12


## 建物 1 棟を積む(箱形)。base は地面に接する底面の中心、up は建物の上向き、right は幅の向き(単位ベクトルで up に直交)、
## width / depth は平面の大きさ(幅は right の向き、奥行きは right × up の向き)、height は屋根までの高さ。
static func append_building(colliders: PackedFloat32Array, base: Vector3, up: Vector3, right: Vector3, width: float, depth: float, height: float) -> void:
	colliders.append_array(PackedFloat32Array([
		base.x, base.y, base.z, up.x, up.y, up.z, right.x, right.y, right.z,
		0.5 * width * WIDTH_SCALE, 0.5 * depth * WIDTH_SCALE, height - minf(height * (1.0 - HEIGHT_SCALE), ROOF_MARGIN_MAX),
	]))


## 箱 1 つを、水平の縮小(WIDTH_SCALE)を掛けずに積む(LOD2 の建物を複数の箱に分けたもの。`colony_props.gd`)。縮小は、分けるときに、外に面した壁だけ寄せる(`lod2_collider.gd`)。
## 箱ごとに縮めると、隣り合う箱の間に隙間ができる。屋根の下げは、append_building と同じ規則(`roof_height`)。
static func append_exact(colliders: PackedFloat32Array, base: Vector3, up: Vector3, right: Vector3, width: float, depth: float, height: float) -> void:
	colliders.append_array(PackedFloat32Array([
		base.x, base.y, base.z, up.x, up.y, up.z, right.x, right.y, right.z,
		0.5 * width, 0.5 * depth, roof_height(height),
	]))


## 屋根までの高さ → 判定の高さ(屋根側に余裕を持たせる。割合 HEIGHT_SCALE、上限 ROOF_MARGIN_MAX)。
static func roof_height(height: float) -> float:
	return height - minf(height * (1.0 - HEIGHT_SCALE), ROOF_MARGIN_MAX)


## 建物 i の、水平方向の判定の外接円の半径(半幅と半奥行きの対角線)。
static func reach_radius(colliders: PackedFloat32Array, i: int) -> float:
	var o := i * STRIDE
	return Vector2(colliders[o + 9], colliders[o + 10]).length()


## 点 p を、建物 i の見えている箱(判定を 1/WIDTH_SCALE 倍した水平の大きさ。屋上は判定の高さ + ROOF_MARGIN_MAX)の外へ、
## 一番近い面から押し出して 1 m 外へ置く。墜落したときに、建物の中から見ないようにする。地面の下へは押し出さない。
static func push_out(colliders: PackedFloat32Array, i: int, p: Vector3) -> Vector3:
	var o := i * STRIDE
	var base := Vector3(colliders[o], colliders[o + 1], colliders[o + 2])
	var up := Vector3(colliders[o + 3], colliders[o + 4], colliders[o + 5])
	var ax := Vector3(colliders[o + 6], colliders[o + 7], colliders[o + 8])
	var az := ax.cross(up)
	var hw := colliders[o + 9] / WIDTH_SCALE
	var hd := colliders[o + 10] / WIDTH_SCALE
	var hh := colliders[o + 11] + ROOF_MARGIN_MAX
	var d := p - base
	var x := d.dot(ax)
	var y := d.dot(up)
	var z := d.dot(az)
	if absf(x) >= hw or absf(z) >= hd or y >= hh:
		return p                       # すでに外
	# 各面までの深さ(小さいほど近い)
	var best := hh - y                 # 屋上
	var out := up * (hh - y + 1.0)
	var c := hw - absf(x)
	if c < best:
		best = c
		out = ax * signf(x if x != 0.0 else 1.0) * (c + 1.0)
	c = hd - absf(z)
	if c < best:
		best = c
		out = az * signf(z if z != 0.0 else 1.0) * (c + 1.0)
	return p + out


## 線分 p0 → p1 が、どれかの建物の判定(箱)に入るか。入る建物の番号(0 起点。並びの先に見つかったもの)、入らなければ -1。
## 箱の局所座標に直して、線分と箱の交差(スラブ法)を厳密に調べる。1 ステップが箱より長くても、すり抜けない。
static func segment_hit(colliders: PackedFloat32Array, p0: Vector3, p1: Vector3) -> int:
	var seg := p1 - p0
	var mid := (p0 + p1) * 0.5
	var half_seg := seg.length() * 0.5
	var count := colliders.size() / STRIDE
	for i in count:
		var o := i * STRIDE
		var base := Vector3(colliders[o], colliders[o + 1], colliders[o + 2])
		var height := colliders[o + 11]
		# 先に、建物を包む球で足切りする
		var reach := Vector2(colliders[o + 9], colliders[o + 10]).length() + height + GROUND_MARGIN + half_seg
		if mid.distance_squared_to(base) > reach * reach:
			continue
		var up := Vector3(colliders[o + 3], colliders[o + 4], colliders[o + 5])
		var ax := Vector3(colliders[o + 6], colliders[o + 7], colliders[o + 8])
		var az := ax.cross(up)
		var d0 := p0 - base
		var a := Vector3(d0.dot(ax), d0.dot(up), d0.dot(az))
		var v := Vector3(seg.dot(ax), seg.dot(up), seg.dot(az))
		# 下端は、判定の地面(-GROUND_MARGIN)まで
		var lo := Vector3(-colliders[o + 9], -GROUND_MARGIN, -colliders[o + 10])
		var hi := Vector3(colliders[o + 9], height, colliders[o + 10])
		var t0 := 0.0
		var t1 := 1.0
		var inside := true
		for k in 3:
			if absf(v[k]) < 1e-9:
				if a[k] < lo[k] or a[k] > hi[k]:
					inside = false
					break
			else:
				var ta := (lo[k] - a[k]) / v[k]
				var tb := (hi[k] - a[k]) / v[k]
				t0 = maxf(t0, minf(ta, tb))
				t1 = minf(t1, maxf(ta, tb))
				if t0 > t1:
					inside = false
					break
		if inside:
			return i
	return -1


## 線分 p0 → p1 が最初に当たる建物(p0 に一番近い所で交わる箱)。[建物の番号, 線分の上の位置 t(0〜1)]。当たらなければ [-1, 1.0]。
## 視線で建物を選ぶ(`home_picker.gd`)のに使う。(`segment_hit` は毎物理ステップ呼ばれ、関数呼び出しの分も遅くなるので、判定を共有せず、別に書いてある。2026-11-17)
static func segment_hit_nearest(colliders: PackedFloat32Array, p0: Vector3, p1: Vector3) -> Array:
	var seg := p1 - p0
	var mid := (p0 + p1) * 0.5
	var half_seg := seg.length() * 0.5
	var count := colliders.size() / STRIDE
	var best := -1
	var best_t := 1.0
	for i in count:
		var t := _segment_box_t(colliders, i, p0, seg, mid, half_seg)
		if t >= 0.0 and t < best_t:
			best_t = t
			best = i
	return [best, best_t]


## 線分(p0、方向と長さ seg)が建物 i の箱に入り始める位置 t(0〜1)。交わらなければ -1。
static func _segment_box_t(colliders: PackedFloat32Array, i: int, p0: Vector3, seg: Vector3, mid: Vector3, half_seg: float) -> float:
	var o := i * STRIDE
	var base := Vector3(colliders[o], colliders[o + 1], colliders[o + 2])
	var height := colliders[o + 11]
	# 先に、建物を包む球で足切りする
	var reach := Vector2(colliders[o + 9], colliders[o + 10]).length() + height + GROUND_MARGIN + half_seg
	if mid.distance_squared_to(base) > reach * reach:
		return -1.0
	var up := Vector3(colliders[o + 3], colliders[o + 4], colliders[o + 5])
	var ax := Vector3(colliders[o + 6], colliders[o + 7], colliders[o + 8])
	var az := ax.cross(up)
	var d0 := p0 - base
	var a := Vector3(d0.dot(ax), d0.dot(up), d0.dot(az))
	var v := Vector3(seg.dot(ax), seg.dot(up), seg.dot(az))
	# 下端は、判定の地面(-GROUND_MARGIN)まで
	var lo := Vector3(-colliders[o + 9], -GROUND_MARGIN, -colliders[o + 10])
	var hi := Vector3(colliders[o + 9], height, colliders[o + 10])
	var t0 := 0.0
	var t1 := 1.0
	for k in 3:
		if absf(v[k]) < 1e-9:
			if a[k] < lo[k] or a[k] > hi[k]:
				return -1.0
		else:
			var ta := (lo[k] - a[k]) / v[k]
			var tb := (hi[k] - a[k]) / v[k]
			t0 = maxf(t0, minf(ta, tb))
			t1 = minf(t1, maxf(ta, tb))
			if t0 > t1:
				return -1.0
	return t0
