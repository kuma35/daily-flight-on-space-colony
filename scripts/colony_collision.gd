extends RefCounted
## Simplified collision for flight: shrunken vertical cylinders for buildings, a lowered ground.
##
## JP: 飛行の衝突判定は、シミュレーションでなくアクション寄り(SPEC.md 開発原則)。
## - 実物より小さめにして、かすったくらいでは墜落としない(接触付近は衝突とみなさない)。
## - 形は簡略化する。建物は鉛直の円柱 1 本(屋根の張り出しは無視)。地面は、見えている地面より GROUND_MARGIN 下げる。
## - 判定用のデータは、建物を作るときに 1 回だけ作ってセットする(ColonyProps が append_building で積む)。実行時には作らない。
##
## データは PackedFloat32Array に平らに並べる: 1 棟 STRIDE 個 = [底の中心 x y z, 上向き x y z, 半径, 高さ]。
## 判定は、前のステップから今のステップへの線分で行う(高速で、1 ステップが建物より長く進んでもすり抜けない)。

## 地面の判定を、見えている地面より下げる距離(m)。この深さまで潜ったら墜落。
const GROUND_MARGIN := 2.0
## 建物の判定を、実物より小さくする割合。半径 = 平面の平均の半分 × RADIUS_SCALE、高さ = 屋根までの高さ × HEIGHT_SCALE。
const RADIUS_SCALE := 0.7
const HEIGHT_SCALE := 0.8

const STRIDE := 8


## 建物 1 棟を積む。base は地面に接する底面の中心、up は建物の上向き、width / depth は平面の大きさ、height は屋根までの高さ。
static func append_building(colliders: PackedFloat32Array, base: Vector3, up: Vector3, width: float, depth: float, height: float) -> void:
	colliders.append_array(PackedFloat32Array([
		base.x, base.y, base.z, up.x, up.y, up.z,
		0.25 * (width + depth) * RADIUS_SCALE, height * HEIGHT_SCALE,
	]))


## 線分 p0 → p1 が、どれかの建物の判定に入るか。入る建物の番号(0 起点)、入らなければ -1。
static func segment_hit(colliders: PackedFloat32Array, p0: Vector3, p1: Vector3) -> int:
	var seg := p1 - p0
	var seg_len := seg.length()
	var mid := (p0 + p1) * 0.5
	var count := colliders.size() / STRIDE
	for i in count:
		var o := i * STRIDE
		var base := Vector3(colliders[o], colliders[o + 1], colliders[o + 2])
		var radius := colliders[o + 6]
		var height := colliders[o + 7]
		# 先に、建物を包む球で足切りする(判定に入る点は、底の中心から radius + height 以内)
		var reach := radius + height + seg_len * 0.5
		if mid.distance_squared_to(base) > reach * reach:
			continue
		var up := Vector3(colliders[o + 3], colliders[o + 4], colliders[o + 5])
		# 線分を、半径の 0.8 以下の間隔で調べる(間隔が半径より小さければ、円柱をすり抜けない)
		var steps := maxi(1, int(ceil(seg_len / (radius * 0.8))))
		for k in steps + 1:
			var d := p0 + seg * (float(k) / float(steps)) - base
			var h := d.dot(up)
			if h < -GROUND_MARGIN or h > height:      # 下端は、下げた地面まで(地面の下を飛んで、建物の下を素通りさせない)
				continue
			if (d - up * h).length_squared() <= radius * radius:
				return i
	return -1
