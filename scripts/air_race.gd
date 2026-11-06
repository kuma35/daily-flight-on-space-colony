class_name AirRace
extends RefCounted
## エアレースのリングのコースと、通過の判定(描画をしない。headless の検査で確かめられる)。
##
## JP: リングは、機体がすり抜けてよい(衝突しない)。リングの面を線分(前ステップ → 今ステップの機体の位置)が
## 横切り、その交点がリングの内側(中心から半径未満)なら、通過。速くても飛ばさない。通過したリングは消す。
## 判定の面は、そのリングから次のリングへの向きに垂直(最後のリングは、一つ前からの向き)。
## ポイント制はまだ無く、通過数だけ数える(SPECS/weapons.md)。
##
## コースのファイル `user://courses/<名前>.json`(利用者のデータ。リポジトリには入れない。PLATEAU 由来の値を含みうるため):
##   {"name": "...", "ring_radius_m": 10.0, "rings": [[角度(度), 軸方向(m), 床からの高度(m)], ...]}
## 角度・軸方向・高度は ColonyPhysics.surface_position と同じ。リングの並び順がコースの順。

## リングの半径(m)。F-16 の翼幅(F16Aero.WING_SPAN = 9.144 m)の 2 倍を直径にして、キリのいい値に切り上げた(20 m)。
const RING_RADIUS := 10.0
## 川に沿ったコースの間隔(ft。2026-11-06 に 1000 から 2 倍へ)と、川面からの高さ(ft)。コースを作るときの値(SPECS/weapons.md)。
const SPACING_FT := 2000.0
const HEIGHT_FT := 1000.0
const COURSE_DIR := "user://courses"
## 出発は、最初のリングのこの距離(m)手前(軸方向)から、軸方向(±x)でリングのほうを向く。
## JP: F-16 の出発の向きは ±x だけなので、コースの最初の区間が軸方向に走ることを前提にする(奥多摩の帯は、川の向きに
## 沿って軸方向に伸びている)。周方向に走るコースの出発は未対応。
const START_BEFORE := 600.0

var radius := RING_RADIUS
var course_name := ""
## リングごとの Dictionary: pos(Vector3)、normal(Vector3。進む向き)、alive(bool)。コースの順。
var rings: Array = []
var passed := 0
## 通過したリングのうち、コースの順で一番後ろの番号(-1 = まだ無い)。「次のリング」の目印に使う。
var last_index := -1
## 出発の位置。angle・axial・altitude・heading(1 = +x 向き、-1 = -x 向き)。リングが無ければ空。
var start := {}


func total() -> int:
	return rings.size()


## リングが残っているか。
func remaining() -> int:
	return rings.size() - passed


## 次に通るべきリングの番号: 最後に通過したリングより後ろで、まだ残っている最初のもの。無ければ(取り逃したリングが
## 手前に残っているときは)残っている最初のもの。全部通ったら -1。
## JP: 通過の判定はコースの順を見ない(順を飛ばしても数える)。目印は、取り逃したリングに引き止められないようにする。
func next_index() -> int:
	for i in range(last_index + 1, rings.size()):
		if rings[i]["alive"]:
			return i
	for i in rings.size():
		if rings[i]["alive"]:
			return i
	return -1


## 点列 [[角度, 軸方向, 高度], ...] からコースを作る。physics は ColonyPhysics(Autoload)。
func build(points: Array, physics: Node, p_name := "", p_radius := RING_RADIUS) -> void:
	rings.clear()
	passed = 0
	last_index = -1
	course_name = p_name
	radius = p_radius
	start = {}
	var pos: Array[Vector3] = []
	for p in points:
		pos.append(physics.surface_position(float(p[0]), float(p[1]), float(p[2])))
	for i in pos.size():
		# 判定の面の法線: 前後の進む向きの二等分(急に曲がるコースでも、前のリングが面の向こう側に入らない)
		var dir := Vector3.ZERO
		if i > 0:
			dir += (pos[i] - pos[i - 1]).normalized()
		if i + 1 < pos.size():
			dir += (pos[i + 1] - pos[i]).normalized()
		if dir.length() < 0.001:
			dir = Vector3.RIGHT
		rings.append({"pos": pos[i], "normal": dir.normalized(), "alive": true})
	if not points.is_empty():
		var first: Array = points[0]
		var heading := 1.0
		if points.size() >= 2:
			heading = 1.0 if float(points[1][1]) >= float(first[1]) else -1.0
		start = {
			"angle": float(first[0]),
			"axial": clampf(float(first[1]) - heading * START_BEFORE, -14000.0, 14000.0),
			"altitude": float(first[2]),
			"heading": heading,
		}


## ファイルからコースを読む。成功したら true。
func load_file(path: String, physics: Node) -> bool:
	if not FileAccess.file_exists(path):
		return false
	var text := FileAccess.get_file_as_string(path)
	var data = JSON.parse_string(text)
	if typeof(data) != TYPE_DICTIONARY or typeof(data.get("rings")) != TYPE_ARRAY:
		return false
	var pts: Array = data["rings"]
	for p in pts:
		if typeof(p) != TYPE_ARRAY or p.size() < 3:
			return false
		p[2] = clampf(float(p[2]), 1.0, physics.RADIUS - 100.0)        # 高度は、床の上〜中心軸の手前
		p[1] = clampf(float(p[1]), -14500.0, 14500.0)                  # 軸方向は、端の壁(±15000 m)の手前
	build(pts, physics, String(data.get("name", path.get_file())), clampf(float(data.get("ring_radius_m", RING_RADIUS)), 3.0, 100.0))
	return not rings.is_empty()


## 仮のコース: 奥多摩のセクタ(角度 120°)の上を、軸方向へ直線で、間隔 SPACING_FT(2000 ft)。高度は地形の最高(約 708 m)より上。
## JP: 多摩川に沿ったコースは、川の中心線を決めてから作る(帰宅後。SPECS/weapons.md)。それまでの代わり。
static func sample_points() -> Array:
	var pts: Array = []
	var step := SPACING_FT * 0.3048
	var a := -1000.0
	while a <= 7000.0:
		pts.append([120.0, a, 760.0])
		a += step
	return pts


## 既定のコース: user://courses/tamagawa.json があればそれ、無ければ仮のコース。
func load_default(physics: Node) -> void:
	if not load_file(COURSE_DIR + "/tamagawa.json", physics):
		build(sample_points(), physics, "sample_line")


## 線分 p0 → p1 が通過したリングを数える(通過したリングは消す)。今回通過した数を返す。
func update(p0: Vector3, p1: Vector3) -> int:
	var count := 0
	for ring in rings:
		if not ring["alive"]:
			continue
		var c: Vector3 = ring["pos"]
		var n: Vector3 = ring["normal"]
		var d0 := (p0 - c).dot(n)
		var d1 := (p1 - c).dot(n)
		# 面を、手前(d0 < 0)から向こう(d1 >= 0)へ横切ったときだけ数える(逆向きに通ったときは数えない)
		if d0 >= 0.0 or d1 < 0.0:
			continue
		var t := d0 / (d0 - d1)
		var hit := p0.lerp(p1, t)
		if hit.distance_to(c) < radius:
			ring["alive"] = false
			passed += 1
			last_index = maxi(last_index, rings.find(ring))
			count += 1
	return count
