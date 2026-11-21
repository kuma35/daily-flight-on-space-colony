extends RefCounted
## Building roofs as walkable ground for the robot and the vehicle.
##
## JP: 地形の建物(`ColonyProps` の MultiMesh の箱)の**屋根を、ロボット・ビークルの地面**にする。建物の足跡の中では、地面の高さが屋根の高さになる
## (`ColonyPhysics.ground_height_at` が、地形の高さと、これの高いほうを返す)。結果:
##   - 建物の壁にぶつかると、地面が急に屋根の高さまで上がる = 崖(`constrain_to_shell` の、傾き約 60° 超で止まる処理)なので、突き抜けない。墜落はしない
##   - 屋根の上に着陸・移動できる(ビークルの飛行で、屋根の上に降りる。ロボットは、屋根の上を歩く)。縁から出れば、落ちる
## F-16 の建物の判定(`colony_collision.gd`。実物より小さい箱に当たると墜落)とは別。見えている箱そのもの(実物の大きさ)を使う
## (小さくすると、見える箱にめり込む)。
##
## 箱 1 つ: [底の中心 x y z, 上向き x y z, 幅の向き x y z, 半幅, 半奥行き, 高さ]のあとに、凸多角柱の半平面(`colony_collision.gd` の STRIDE と同じ並び。k = 0 はただの箱)。
## 探索は、軸方向・円周方向を CELL(m)の格子に分けて、その格子の候補だけを調べる(数千棟でも、1 回 数 µs)。
## `class_name` は付けない(`--script` の検査で認識されないため)。

const Collision = preload("res://scripts/colony_collision.gd")
const RADIUS := 3000.0
const CELL := 64.0

var boxes := PackedFloat32Array()
var _grid := {}
## 無効にした箱の、元の底の中心の x(軸方向)。番号 → x。
var _disabled := {}


## 箱の数。
func count() -> int:
	return boxes.size() / Collision.STRIDE


## 建物 1 棟を足す。base = 底の中心(ワールド)、up = 上向き、right = 幅の向き(単位ベクトルで up に直交)、width / depth / height = 見える箱の大きさ(m)。
## 戻り値 = 箱の番号。
func add(base: Vector3, up: Vector3, right: Vector3, width: float, depth: float, height: float) -> int:
	var index := count()
	boxes.append_array(PackedFloat32Array([
		base.x, base.y, base.z, up.x, up.y, up.z, right.x, right.y, right.z,
		0.5 * width, 0.5 * depth, height,
	]))
	var pad := PackedFloat32Array()
	pad.resize(Collision.STRIDE - 12)
	boxes.append_array(pad)
	_register(index, base, width, depth)
	return index


## 凸多角柱を足す(`Collision.append_prism` と同じ意味。base = 外接する箱の底の中心、hw・hd = その半幅・半奥行き、planes = [a, b, c] の配列)。戻り値 = 箱の番号。
func add_prism(base: Vector3, up: Vector3, right: Vector3, hw: float, hd: float, height: float, planes: Array) -> int:
	var index := count()
	Collision.append_prism(boxes, base, up, right, hw, hd, height, planes)
	_register(index, base, hw * 2.0, hd * 2.0)
	return index


## 箱 index を、凸多角柱(または箱。planes が空)に置き換える(`update_box` の凸多角柱版)。
func update_prism(index: int, base: Vector3, up: Vector3, right: Vector3, hw: float, hd: float, height: float, planes: Array) -> void:
	update_box(index, base, up, right, hw * 2.0, hd * 2.0, height)
	var o := index * Collision.STRIDE
	boxes[o + 12] = float(mini(planes.size(), Collision.PRISM_MAX))
	for j in Collision.PRISM_MAX:
		var has := j < planes.size()
		boxes[o + Collision.PLANE0 + j * 3] = planes[j][0] if has else 0.0
		boxes[o + Collision.PLANE0 + j * 3 + 1] = planes[j][1] if has else 0.0
		boxes[o + Collision.PLANE0 + j * 3 + 2] = planes[j][2] if has else 0.0


## 箱 index の中身を、新しい箱に置き換える(LOD2 の建物の分割をやり直すとき。`ColonyProps`)。無効にしている箱は、無効のまま(x は、元の値だけ新しくする)。
## 格子には、新しい位置の格子を足す(古い格子は残る。候補に挙がっても、足跡の判定で外れる)。
func update_box(index: int, base: Vector3, up: Vector3, right: Vector3, width: float, depth: float, height: float) -> void:
	var o := index * Collision.STRIDE
	var x := base.x
	if _disabled.has(index):
		_disabled[index] = base.x
		x = 1.0e9
	boxes[o] = x
	boxes[o + 1] = base.y
	boxes[o + 2] = base.z
	boxes[o + 3] = up.x
	boxes[o + 4] = up.y
	boxes[o + 5] = up.z
	boxes[o + 6] = right.x
	boxes[o + 7] = right.y
	boxes[o + 8] = right.z
	boxes[o + 9] = 0.5 * width
	boxes[o + 10] = 0.5 * depth
	boxes[o + 11] = height
	boxes[o + 12] = 0.0                      # ただの箱(凸多角柱の半平面は、update_prism が書く)
	_register(index, base, width, depth)


## 箱 index を、足跡の格子に登録する(すでにある格子は、重ねて足さない)。
func _register(index: int, base: Vector3, width: float, depth: float) -> void:
	var reach := 0.5 * Vector2(width, depth).length()
	var c := _cell_xy(base)
	var span := int(ceil(reach / CELL))
	for dx in range(-span, span + 1):
		for dy in range(-span, span + 1):
			var key := _key(c.x + dx, c.y + dy)
			if not _grid.has(key):
				_grid[key] = PackedInt32Array()
			var list: PackedInt32Array = _grid[key]
			if not list.has(index):
				list.append(index)
				_grid[key] = list


## 箱 index を、屋根の地面として使う・使わない(非表示にした建物。`ColonyProps.set_building_hidden`)。無効にした箱は、遠くへ動かして、足跡に入らないようにする
## (格子 `_grid` は変えない。候補に挙がっても、足跡の判定で外れる)。
func set_enabled(index: int, on: bool) -> void:
	var o := index * Collision.STRIDE
	if on:
		if _disabled.has(index):
			boxes[o] = _disabled[index]
			_disabled.erase(index)
	elif not _disabled.has(index):
		_disabled[index] = boxes[o]
		boxes[o] = 1.0e9


## 箱 index の底の中心を base(ワールド)へ動かす(底の高さの調節。`ColonyProps.set_building_offset`)。動かすのは上向きだけ(格子の位置は変わらない)。
## 無効にしている箱は、x(遠くへ動かした値)を保ったまま、元の x だけ新しい値にしておく。
func set_base(index: int, base: Vector3) -> void:
	var o := index * Collision.STRIDE
	if _disabled.has(index):
		_disabled[index] = base.x
	else:
		boxes[o] = base.x
	boxes[o + 1] = base.y
	boxes[o + 2] = base.z


## 位置 pos(ワールド)の真下の建物の屋根の高さ(m。床から)。足跡の外なら 0。複数あれば最も高いもの。
func roof_altitude_at(pos: Vector3) -> float:
	var c := _cell_xy(pos)
	var key := _key(c.x, c.y)
	if not _grid.has(key):
		return 0.0
	var best := 0.0
	var list: PackedInt32Array = _grid[key]
	for i in list:
		var o := i * Collision.STRIDE
		var base := Vector3(boxes[o], boxes[o + 1], boxes[o + 2])
		var up := Vector3(boxes[o + 3], boxes[o + 4], boxes[o + 5])
		var right := Vector3(boxes[o + 6], boxes[o + 7], boxes[o + 8])
		var d := pos - base
		var x := d.dot(right)
		var z := d.dot(right.cross(up))
		if absf(x) <= boxes[o + 9] and absf(z) <= boxes[o + 10] and _in_planes(o, x, z):
			var top := base + up * boxes[o + 11]
			best = maxf(best, RADIUS - Vector2(top.y, top.z).length())
	return best


## 凸多角柱の半平面に、箱の局所の点(x = 幅の向き、z = 奥行きの向き)が入っているか。k = 0(ただの箱)なら true。
func _in_planes(o: int, x: float, z: float) -> bool:
	for j in int(boxes[o + 12]):
		if boxes[o + Collision.PLANE0 + j * 3] * x + boxes[o + Collision.PLANE0 + j * 3 + 1] * z > boxes[o + Collision.PLANE0 + j * 3 + 2]:
			return false
	return true


## 位置の格子の番号(軸方向 x と、円周方向の弧長 3000 m × 角度)。
func _cell_xy(pos: Vector3) -> Vector2i:
	var arc := atan2(-pos.y, -pos.z) * RADIUS
	return Vector2i(int(floor(pos.x / CELL)), int(floor(arc / CELL)))


func _key(ix: int, iy: int) -> int:
	return (ix + 4096) * 65536 + (iy + 4096)
