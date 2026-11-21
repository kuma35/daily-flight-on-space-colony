extends SceneTree
## JP: LOD2 の建物の衝突判定の分割(scripts/lod2_collider.gd。純粋な関数)の検査(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/lod2_collider_check.gd
##
## 合成した屋根の三角形(基壇 + 塔・L 字・中庭・アンテナなど)で、次を確かめる:
##  1. 基壇 + 塔: 2 つ以上の箱になり、塔の箱は塔の高さ、基壇の箱は基壇の高さ。**基壇の上空(塔の外)は、どの箱にも入らない**
##  2. 中庭・吹き抜け(屋根の無い所)は、箱に入らない
##  3. 外周を寄せる(shrink_exposed): 外に面した壁だけ内側へ。箱どうしが接する面は、そのまま(**隙間を作らない**)
##  4. L 字は、長方形に分かれて、面積が合う。細かい出っ張り(アンテナ)は、面積の下限で捨てる。箱の数の上限
##  5. 屋根の無いメッシュは、空の配列

const Lod2Collider = preload("res://scripts/lod2_collider.gd")

var _failed := 0


func _initialize() -> void:
	_run()
	print("LOD2 衝突判定の分割チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)


## 屋根(上向きの 2 枚の三角形)と、壁(屋根とみなされない)を足す。
func _box_tris(tris: PackedVector3Array, x0: float, x1: float, z0: float, z1: float, h: float) -> void:
	tris.append_array(PackedVector3Array([
		Vector3(x0, h, z0), Vector3(x1, h, z0), Vector3(x0, h, z1),
		Vector3(x1, h, z1), Vector3(x0, h, z1), Vector3(x1, h, z0),
	]))
	# 壁(x0 側): 外向きの法線 = (c − a) × (b − a) が −x を向く三角形
	tris.append_array(PackedVector3Array([
		Vector3(x0, 0.0, z0), Vector3(x0, 0.0, z1), Vector3(x0, h, z0),
	]))


func _inside_any(boxes: Array, x: float, y: float, z: float) -> bool:
	for b: Array in boxes:
		if x >= b[0] and x <= b[1] and z >= b[2] and z <= b[3] and y >= 0.0 and y <= b[4]:
			return true
	return false


func _run() -> void:
	print("[基壇 + 塔]")
	var tris := PackedVector3Array()
	_box_tris(tris, 0.0, 40.0, 0.0, 30.0, 13.0)          # 基壇
	_box_tris(tris, 10.0, 20.0, 6.0, 16.0, 100.0)        # 塔(基壇の上)
	var boxes := Lod2Collider.split(tris)
	_expect("2 つ以上の箱になる(%d)" % boxes.size(), boxes.size() >= 2, true)
	_expect("塔の中(高さ 60 m)は、箱に入る", _inside_any(boxes, 15.0, 60.0, 11.0), true)
	_expect("塔の箱の高さは、塔の高さ(約 100 m)", _tallest(boxes) > 98.0 and _tallest(boxes) < 102.0, true)
	_expect("基壇の中(高さ 8 m)は、箱に入る", _inside_any(boxes, 32.0, 8.0, 22.0), true)
	_expect("**基壇の上空(塔の外。高さ 30 m)は、箱に入らない**", _inside_any(boxes, 32.0, 30.0, 22.0), false)
	_expect("基壇の上空(別の角。高さ 50 m)も、箱に入らない", _inside_any(boxes, 3.0, 50.0, 3.0), false)
	_expect("箱の外(平面の外)は入らない", _inside_any(boxes, -5.0, 5.0, 10.0), false)

	print("[外周を寄せる(隙間を作らない)]")
	var shrunk := Lod2Collider.shrink_exposed(boxes, 1.5)
	_expect("寄せた箱は、元と同じ数・順番(裾の箱は、そのあとに足される)", shrunk.size() >= boxes.size() and shrunk[0][4] == boxes[0][4], true)
	_expect("塔の外に面した壁は、内側へ寄る(塔の左端 x=10 → 11.5 付近)", not _inside_any(shrunk, 10.5, 60.0, 11.0) and _inside_any(shrunk, 12.0, 60.0, 11.0), true)
	_expect("基壇の外周も、内側へ寄る(x=0.5 は入らない)", _inside_any(shrunk, 0.5, 5.0, 15.0), false)
	var holes := 0
	var z := 2.5
	while z < 28.0:                                       # 基壇の内側(外周から 2 m 以上)で、塔の外にも中にも、隙間が無い
		var x := 2.5
		while x < 38.0:
			if not _inside_any(shrunk, x, 5.0, z):
				holes += 1
			x += 1.0
		z += 1.0
	_expect("基壇の内側に、隙間(箱に入らない点)が無い(%d 点)" % holes, holes, 0)
	_expect("寄せない(0 m)なら、元のまま", Lod2Collider.shrink_exposed(boxes, 0.0)[0] == boxes[0], true)

	print("[中庭・吹き抜け]")
	tris = PackedVector3Array()
	_box_tris(tris, 0.0, 40.0, 0.0, 10.0, 20.0)
	_box_tris(tris, 0.0, 40.0, 20.0, 30.0, 20.0)          # 間の z = 10〜20 は、屋根が無い(中庭)
	boxes = Lod2Collider.split(tris)
	_expect("中庭の上(z=15)は、箱に入らない", _inside_any(boxes, 20.0, 10.0, 15.0), false)
	_expect("両側(z=5, 25)は、箱に入る", _inside_any(boxes, 20.0, 10.0, 5.0) and _inside_any(boxes, 20.0, 10.0, 25.0), true)

	print("[L 字・小さな出っ張り・上限]")
	tris = PackedVector3Array()
	_box_tris(tris, 0.0, 30.0, 0.0, 10.0, 15.0)
	_box_tris(tris, 0.0, 10.0, 10.0, 30.0, 15.0)          # L 字(同じ高さ)
	_box_tris(tris, 14.0, 16.0, 4.0, 6.0, 40.0)           # アンテナ(2 × 2 m。面積 4 < 6)
	boxes = Lod2Collider.split(tris)
	var area := 0.0
	for b: Array in boxes:
		area += (b[1] - b[0]) * (b[3] - b[2])
	_expect("L 字の面積が合う(%.0f m² ≒ 500)" % area, absf(area - 500.0) < 30.0, true)
	_expect("L 字は 2 つ以上の長方形", boxes.size() >= 2, true)
	_expect("アンテナ(面積の下限未満)は、捨てる", _tallest(boxes) < 20.0, true)
	tris = PackedVector3Array()
	for i in 30:
		_box_tris(tris, i * 6.0, i * 6.0 + 4.0, 0.0, 4.0, 10.0 + i * 7.0)       # 高さの違う 30 棟
	boxes = Lod2Collider.split(tris, {"max_boxes": 8})
	_expect("箱の数は、上限(8)以内(%d)" % boxes.size(), boxes.size() <= 8 and boxes.size() >= 1, true)

	print("[分割の最低単位(それより細かい突起はスルー)]")
	tris = PackedVector3Array()
	_box_tris(tris, 0.0, 96.0, 0.0, 56.0, 15.0)           # 低層階(LOD1 の短辺 56 m)
	_box_tris(tris, 30.0, 60.0, 10.0, 40.0, 100.0)        # 高層階(30 × 30 m)
	_box_tris(tris, 80.0, 84.0, 4.0, 10.0, 27.0)          # 細かい突起(4 × 6 m)
	boxes = Lod2Collider.split(tris, {"min_unit": 0.0})
	_expect("最低単位なし: 突起も箱になる(%d 個)" % boxes.size(), boxes.size() >= 3, true)
	boxes = Lod2Collider.split(tris, {"min_unit": 20.0, "max_tiers": 3, "cell": 2.0})
	_expect("最低単位 20 m: 低層階と高層階の 2 つ(%d 個)" % boxes.size(), boxes.size() == 2, true)
	_expect("最低単位 20 m: 突起(x = 82)は箱に入らない", _inside_any(boxes, 82.0, 20.0, 7.0), false)
	_expect("最低単位 20 m: 高層階(100 m)は箱に入る", _inside_any(boxes, 45.0, 90.0, 25.0), true)
	_expect("最低単位 20 m: 低層階の箱の高さは約 15 m(突起の 27 m を持ち込まない)", absf(float(boxes[0][4]) - 15.0) < 1.0 or absf(float(boxes[1][4]) - 15.0) < 1.0, true)
	boxes = Lod2Collider.split(tris, {"min_unit": 56.0})
	_expect("最低単位 56 m(短辺): 高層階は、段 1 の最低単位が半分(28 m)なので、30 × 30 m は残る(%d 個)" % boxes.size(), boxes.size() == 2, true)
	boxes = Lod2Collider.split(tris, {"min_unit": 100.0})
	_expect("最低単位 100 m: 高層階(30 × 30 m)が消えて、低層階の高さだけになるときは、空(次の細かさへ進む合図)", boxes.is_empty(), true)
	var flat := PackedVector3Array()
	_box_tris(flat, 0.0, 96.0, 0.0, 56.0, 15.0)                 # 低層階だけ
	boxes = Lod2Collider.split(flat, {"min_unit": 200.0})
	_expect("最低単位が広がりより大きい(200 m)と、広がりいっぱいの窓になる(全体を覆う箱 1 つ。空でない)", boxes.size() == 1, true)

	print("[内接する最大の長方形(rects_per_tier)。実物より小さめ]")
	tris = PackedVector3Array()
	_box_tris(tris, 0.0, 96.0, 0.0, 56.0, 15.0)           # 低層階
	_box_tris(tris, 30.0, 60.0, 10.0, 40.0, 100.0)        # 高層階
	boxes = Lod2Collider.split(tris, {"rects_per_tier": 1, "max_tiers": 2, "cell": 2.0})
	_expect("段ごとに 1 つ: 低層階の箱 1 つ + 高層階の箱 1 つ(%d 個)" % boxes.size(), boxes.size(), 2)
	_expect("高層階の箱は、高層階の内側(外へはみ出さない)", _inside_any(boxes, 45.0, 90.0, 25.0) and not _inside_any(boxes, 28.0, 90.0, 25.0) and not _inside_any(boxes, 62.0, 90.0, 25.0), true)
	_expect("高層階の箱の高さは約 100 m、低層階は約 15 m", absf(_tallest(boxes) - 100.0) < 2.0 and (absf(float(boxes[0][4]) - 15.0) < 2.0 or absf(float(boxes[1][4]) - 15.0) < 2.0), true)
	_expect("低層階の上空(高層階の外。高さ 50 m)は、箱に入らない", _inside_any(boxes, 80.0, 50.0, 30.0), false)
	var tower_shrunk := Lod2Collider.shrink_exposed(boxes, 1.5)
	_expect("高層階の外周は、さらに内側へ寄る(実物より小さめ)", not _inside_any(tower_shrunk, 31.0, 90.0, 25.0) and _inside_any(tower_shrunk, 45.0, 90.0, 25.0), true)
	tris = PackedVector3Array()
	_box_tris(tris, 0.0, 30.0, 0.0, 10.0, 15.0)
	_box_tris(tris, 0.0, 10.0, 10.0, 30.0, 15.0)          # L 字
	boxes = Lod2Collider.split(tris, {"rects_per_tier": 1})
	_expect("L 字で 1 つなら、内接する最大の長方形 1 つ(面積 ≦ L 字の半分強)", boxes.size() == 1 and (boxes[0][1] - boxes[0][0]) * (boxes[0][3] - boxes[0][2]) <= 300.0, true)
	boxes = Lod2Collider.split(tris, {"rects_per_tier": 2})
	_expect("L 字で 2 つなら、2 つの長方形", boxes.size() == 2, true)

	print("[外接する長方形(fit = 1)。内接でなくてよい]")
	boxes = Lod2Collider.split(tris, {"rects_per_tier": 1, "fit": 1})
	_expect("L 字を囲む 1 つの長方形(30 × 30 m = 900 m²。凹みの角も含む)", boxes.size() == 1 and absf((boxes[0][1] - boxes[0][0]) * (boxes[0][3] - boxes[0][2]) - 900.0) < 40.0, true)
	tris = PackedVector3Array()
	_box_tris(tris, 0.0, 96.0, 0.0, 56.0, 15.0)
	_box_tris(tris, 30.0, 60.0, 10.0, 40.0, 100.0)
	boxes = Lod2Collider.split(tris, {"rects_per_tier": 1, "fit": 1, "max_tiers": 2})
	_expect("段ごとに 1 つ: 低層階 1 + 高層階 1(%d 個)" % boxes.size(), boxes.size(), 2)
	_expect("高層階の箱は、高層階を囲む(30 m の辺が入る)", _inside_any(boxes, 31.0, 90.0, 11.0) and _inside_any(boxes, 59.0, 90.0, 39.0), true)
	var sh := Lod2Collider.shrink_exposed(boxes, 1.5)
	_expect("外周を寄せて、小さめにする(高層階の端 x = 30.5 は入らない)", _inside_any(sh, 30.5, 90.0, 25.0), false)

	print("[critic の指摘(2026-11-21)の再発防止]")
	# 同じ段の、隣り合う箱の間に、溝を作らない(L 字の塔)。基壇の箱が先にあっても、同じ
	for with_podium in [false, true]:
		var bx: Array = [[10.0, 20.0, 10.0, 30.0, 100.0], [20.0, 30.0, 10.0, 20.0, 100.0]]
		if with_podium:
			bx = [[0.0, 40.0, 0.0, 40.0, 15.0]] + bx
		var shr := Lod2Collider.shrink_exposed(bx, 1.5)
		var slot := 0
		for xs in [18.0, 19.0, 19.5, 20.0, 20.5, 21.0]:           # 隣り合う箱の境(x = 20)のまわり
			if not _inside_any(shr, xs, 50.0, 15.0):
				slot += 1
		_expect("隣り合う箱の境に、溝が無い(基壇%s。溝の点 %d)" % ["あり" if with_podium else "なし", slot], slot, 0)
	# 3 段の建物(基壇 15 m・中層 60 m・塔 150 m)で、塔が落ちない(落ちるときは、空 = 次の細かさへ)
	tris = PackedVector3Array()
	_box_tris(tris, 0.0, 100.0, 0.0, 100.0, 15.0)
	_box_tris(tris, 20.0, 80.0, 20.0, 80.0, 60.0)
	_box_tris(tris, 40.0, 60.0, 40.0, 60.0, 150.0)
	boxes = Lod2Collider.split(tris, {"rects_per_tier": 1, "fit": 1, "max_tiers": 2, "cell": 2.0})
	_expect("3 段で、段が 2 つだけだと、塔(150 m)が落ちる → 空(%d 個)" % boxes.size(), boxes.is_empty() or _tallest(boxes) > 120.0, true)
	boxes = Lod2Collider.split(tris, {"rects_per_tier": 1, "fit": 1, "max_tiers": 3, "cell": 2.0})
	_expect("段が 3 つなら、塔(150 m)も箱になる(%d 個)" % boxes.size(), _tallest(boxes) > 120.0, true)
	# 箱の数の上限を超えたとき、高い塔を捨てない(体積の大きい順)
	tris = PackedVector3Array()
	for i in 30:
		_box_tris(tris, i * 6.0, i * 6.0 + 4.0, 0.0, 4.0, 10.0 + i * 7.0)
	boxes = Lod2Collider.split(tris, {"max_boxes": 8})
	_expect("上限(8)を超えても、いちばん高い塔(約 213 m)は残る", _tallest(boxes) > 200.0, true)
	# 格子の端が、実際の縁より外へ出ない(200 m は、3 m の格子で割り切れない)
	tris = PackedVector3Array()
	_box_tris(tris, 0.0, 200.0, 0.0, 100.0, 20.0)
	boxes = Lod2Collider.split(tris, {"cell": 3.0})
	var max_x := 0.0
	var max_z := 0.0
	for b: Array in boxes:
		max_x = maxf(max_x, b[1])
		max_z = maxf(max_z, b[3])
	_expect("箱は、実際の縁(x = 200、z = 100)より外へ出ない(%.1f, %.1f)" % [max_x, max_z], max_x <= 200.001 and max_z <= 100.001, true)
	# 速さ(大きな建物。以前は 1 秒以上かかった)
	tris = PackedVector3Array()
	_box_tris(tris, 0.0, 200.0, 0.0, 150.0, 30.0)
	_box_tris(tris, 60.0, 140.0, 40.0, 110.0, 120.0)
	var t0 := Time.get_ticks_msec()
	Lod2Collider.split(tris, {"cell": 3.0, "min_unit": 75.0, "max_tiers": 2, "rects_per_tier": 1, "fit": 1, "smooth": 2})
	var ms := Time.get_ticks_msec() - t0
	_expect("大きな建物(200 × 150 m)の分割が、0.4 秒以内(%d ms)" % ms, ms < 400, true)

	print("[屋根の無いメッシュ]")
	tris = PackedVector3Array([Vector3(0, 0, 0), Vector3(0, 0, 5), Vector3(0, 5, 0)])       # 壁だけ
	_expect("壁だけなら、空の配列", Lod2Collider.split(tris).is_empty(), true)
	_expect("三角形が無くても、空の配列", Lod2Collider.split(PackedVector3Array()).is_empty(), true)


func _tallest(boxes: Array) -> float:
	var m := 0.0
	for b: Array in boxes:
		m = maxf(m, b[4])
	return m


func _expect(label: String, got, want) -> void:
	var ok: bool = got == want
	if not ok:
		_failed += 1
	print("%s %s%s" % ["OK " if ok else "NG ", label, "" if ok else "  (got %s, want %s)" % [str(got), str(want)]])
