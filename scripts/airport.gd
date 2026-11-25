extends RefCounted
## Airport: a fixed layout with two crossing runways (axial + circumferential), taxiway, apron, hangars, tower, grass.
##
## JP: 空港(SPECS/airport.md)。**1 つの空港に、軸方向の滑走路と円周方向の滑走路が十字に交差する**(2026-11-25 user 指示)。
## 固定のレイアウトを、陸の地形の「高度 0 の所」に置く。
## データは `<地形のフォルダ>/airport.json`(位置・反転だけ。形は固定でここに持つ)。
## 空港の局所座標: s = 軸方向(+x)、t = 円周方向(+角度 = スピンワード向き)。
##   軸方向の滑走路: t = 0 の線(長さ 3000 m)。**番号は、HUD の方位(F-16 の `heading_deg`: 000 = +x、090 = スピンワード向き)に合わせる**(2026-11-25。critic の指摘: 北 = −x の鏡像にすると、HUD と 180° 食い違う)。+x 向き = 36(HUD 000)、−x 向き = 18。
##   円周方向の滑走路: s = CROSS_S の線(長さ 2500 m の円弧)。スピンワード向き = 09(HUD 090)、アンチスピンワード向き = 27(HUD 270)。
##   平行誘導路・エプロン・格納庫・管制塔は、t > 0 の側(`reverse` = true なら、空港全体を 180° 回すので、t < 0 の側へ)。
## 敷地は十字(軸方向の帯 + 円周方向の帯。`arms()`)。床(高度 0)の上に、薄く重ねて描く(草 < 舗装 < 標示)。
## `class_name` は付けない(`--script` の検査で認識されないため)。コロニーの寸法は自前の定数(`ColonyPhysics` を解決できない検査があるため)。

const RADIUS := 3000.0
const SECTOR_DEGREES := 60.0
const LENGTH := 30000.0

## 滑走路の長さ(m)。円周方向は短い(アンチスピンワードは軽くなり、短くて離陸できる)。
const RUNWAY_LENGTH_AXIAL := 3000.0
const RUNWAY_LENGTH_CIRC := 2500.0
const RUNWAY_WIDTH := 45.0
## 円周方向の滑走路の、s の位置(m)。軸方向の滑走路の中心から、北へ寄せる(エプロン・管制塔に触れない)。
const CROSS_S := -800.0
## 敷地(footprint)も十字(2026-11-25 user 指示): 軸方向の帯(滑走路・誘導路・エプロン・格納庫・管制塔を含む)と、円周方向の帯(円周方向の滑走路の周り)の和。
## 軸方向の帯: s は滑走路の両端 + END_MARGIN、t は ARM_AXIAL_T0〜T1(t > 0 の側に、誘導路・エプロン・格納庫)。円周方向の帯: s は CROSS_S ± ARM_CIRC_HALF_S、t は円周方向の滑走路の両端 + END_MARGIN。
const END_MARGIN := 100.0
const ARM_AXIAL_T0 := -100.0
const ARM_AXIAL_T1 := 330.0
const ARM_CIRC_HALF_S := 100.0
## 管制塔の位置(局所の s・t。m)。円周方向の滑走路の中心線から 150 m(着陸帯の半幅)以上離す。
const TOWER_S := -560.0
const TOWER_T := 215.0
## 置けるかの判定は、敷地の外へ、この幅(m)だけ広げて調べる。地形の描画メッシュは 30 m 間隔(`terrain_step` 3)で補間するので、敷地の縁の外の崖・丘が、縁の内側へ突き抜けて見える。
const TAXIWAY_WIDTH := 23.0
## 平行誘導路の中心線の、軸方向の滑走路の中心線からの距離(m)。
const TAXIWAY_OFFSET := 180.0
const APRON_DEPTH := 58.5
## 軸方向の端(±LENGTH/2)から、空港の範囲を離す距離(m。端の壁・山から)。
const END_CLEARANCE := 600.0
## セクタの縁から、空港の範囲を離す角度(度)。
const SECTOR_CLEARANCE_DEG := 0.5
## 範囲の判定で、建物を隠す余裕(m)。
const ZONE_MARGIN := 40.0
## 置けるかの判定の、標本の間隔(m。地形のセル 10 m 以下。これより粗いと、幅 10 m の川・堤防を見落とす)・許す地面の高さ(m。重ねて描く高さ LIFT_GRASS 0.15 より低くする。超えると、地形が芝を突き抜けて見える)。
const CHECK_MARGIN := 30.0
const SAMPLE_STEP := 10.0
const MAX_GROUND := 0.1

## 曲がる方向(t)のメッシュの刻み(m)。弦と弧の差(3000 m の円筒で、20 m なら約 0.017 m)が、重ねる高さより十分小さくなるように。
const CURVED_STEP := 20.0
const STRAIGHT_STEP := 400.0
## 重ねる高さ(m)。滑走路は、誘導路より少し上(交わる所で z ファイティングを避ける)。
const LIFT_GRASS := 0.15
const LIFT_PAVED := 0.25
const LIFT_RUNWAY := 0.27
const LIFT_MARK := 0.35

const COLOR_GRASS := Color(0.24, 0.42, 0.22)
const COLOR_RUNWAY := Color(0.22, 0.22, 0.24)
const COLOR_TAXIWAY := Color(0.30, 0.30, 0.32)
const COLOR_APRON := Color(0.42, 0.42, 0.44)
const COLOR_WHITE := Color(0.92, 0.92, 0.90)
const COLOR_YELLOW := Color(0.90, 0.75, 0.15)
const COLOR_HANGAR := Color(0.72, 0.74, 0.76)
const COLOR_TOWER := Color(0.80, 0.80, 0.78)
const COLOR_CAB := Color(0.35, 0.50, 0.60)

var sector := 0
## 空港の中心の、コロニーの絶対の角度(度。足元が 0、スピンワードが正)と、軸方向の位置(m)。
var angle_deg := 0.0
var axial_m := 0.0
var reverse := false


## `<dir>/airport.json` を読む。無い・壊れているとき・「置かない」(none)のときは null。`sector` = その陸のセクタ。
## JP: `angle_deg` は、セクタの中心からの値(-30〜30)。ここで絶対の角度に直す。値は範囲に収める(壊れたファイルでゲームが止まらないように)。
## 旧い形式の `kind`(axial / circ)は、読み飛ばす(今は、どの空港も 2 本が交差する)。
static func load_file(dir: String, sector: int):
	var path := dir.path_join("airport.json")
	if not FileAccess.file_exists(path):
		return null
	var data = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(data) != TYPE_DICTIONARY:
		push_warning("空港の airport.json が読めない: %s" % path)
		return null
	var none = data.get("none", false)
	if typeof(none) == TYPE_BOOL and none:
		return null                         # 編集ページの「空港を置かない」(city.py が airport.json を消すので、ふつうは来ない)
	var a = load("res://scripts/airport.gd").new()
	a.sector = sector
	a.angle_deg = float(sector) * SECTOR_DEGREES + _num(data.get("angle_deg"), -30.0, 30.0, 0.0)
	a.axial_m = _num(data.get("axial_m"), -LENGTH * 0.5, LENGTH * 0.5, 0.0)
	var rv = data.get("reverse", false)
	a.reverse = typeof(rv) == TYPE_BOOL and rv
	return a


static func _num(v, lo: float, hi: float, default: float) -> float:
	if typeof(v) != TYPE_INT and typeof(v) != TYPE_FLOAT:
		return default
	var x := float(v)
	if is_nan(x) or is_inf(x):
		return default
	return clampf(x, lo, hi)


## airport.json に書く辞書(角度はセクタの中心からの値)。ツール・検査が使う。
func to_dict() -> Dictionary:
	return {"version": 2, "angle_deg": angle_deg - float(sector) * SECTOR_DEGREES, "axial_m": axial_m, "reverse": reverse}


## 軸方向の帯の、s の半分(m)。
func half_s() -> float:
	return RUNWAY_LENGTH_AXIAL * 0.5 + END_MARGIN


## 円周方向の帯の、t の半分(m)。
func half_t() -> float:
	return RUNWAY_LENGTH_CIRC * 0.5 + END_MARGIN


## 敷地を作る 2 本の帯(局所座標の長方形): [{"s0","s1","t0","t1"}]。軸方向の帯・円周方向の帯。
func arms() -> Array:
	return [
		{"s0": -half_s(), "s1": half_s(), "t0": ARM_AXIAL_T0, "t1": ARM_AXIAL_T1},
		{"s0": CROSS_S - ARM_CIRC_HALF_S, "s1": CROSS_S + ARM_CIRC_HALF_S, "t0": -half_t(), "t1": half_t()},
	]


## 滑走路の番号: {"axial": [局所の s が負の向きへ進む番号, 正の向きへ進む番号], "circ": [同]}。HUD の方位に合わせる: +x 向き = 36、−x 向き = 18、スピンワード向き = 09、アンチスピンワード向き = 27。
## reverse なら、局所の s・t が世界の向きと逆になる(= 入れ替わる)。
func runway_names() -> Dictionary:
	var axial := ["36", "18"] if reverse else ["18", "36"]
	var circ := ["09", "27"] if reverse else ["27", "09"]
	return {"axial": axial, "circ": circ}


# --- 局所座標 ↔ コロニーの座標 ---------------------------------------------------

## 局所座標 (s, t) → (絶対の角度(度), 軸方向(m))。
func to_world(s: float, t: float) -> Vector2:
	if reverse:
		s = -s
		t = -t
	return Vector2(angle_deg + rad_to_deg(t / RADIUS), axial_m + s)


## コロニーの座標 → 局所座標 (s, t)。
func to_local(angle: float, axial: float) -> Vector2:
	var t := deg_to_rad(wrapf(angle - angle_deg, -180.0, 180.0)) * RADIUS
	var s := axial - axial_m
	return Vector2(-s, -t) if reverse else Vector2(s, t)


## 局所座標 (s, t)・床からの高さ alt の、ワールドの位置。
func to_pos(s: float, t: float, alt := 0.0) -> Vector3:
	var w := to_world(s, t)
	var r := RADIUS - alt
	var a := deg_to_rad(w.x)
	return Vector3(w.y, -sin(a) * r, -cos(a) * r)


## 敷地(十字の 2 本の帯の和)に、(角度, 軸方向)が入るか。margin(m)だけ広げる。
func contains(angle: float, axial: float, margin := 0.0) -> bool:
	var st := to_local(angle, axial)
	for a in arms():
		if st.x >= float(a["s0"]) - margin and st.x <= float(a["s1"]) + margin and st.y >= float(a["t0"]) - margin and st.y <= float(a["t1"]) + margin:
			return true
	return false


## 建物を隠す範囲か(`contains` に余裕を付けたもの)。extra = 建物の大きさの半分(底の中心だけで決めると、大きな建物が縁にはみ出して残る)。
func in_zone(angle: float, axial: float, extra := 0.0) -> bool:
	return contains(angle, axial, ZONE_MARGIN + extra)


# --- 置けるかの判定 -----------------------------------------------------------

## 地形 field(`TerrainField`)の上に置けるか。置ければ ""、置けなければ理由。
## 敷地(十字の 2 本の帯。CHECK_MARGIN だけ広げる)を SAMPLE_STEP おきに調べる: セクタの中・軸方向の端から離れている・地面の高さが MAX_GROUND 以下・湖と川でない・端の山の範囲でない。
func check_site(field) -> String:
	var half_sector: float = float(field.sector_degrees) * 0.5 - SECTOR_CLEARANCE_DEG
	var limit := LENGTH * 0.5 - END_CLEARANCE
	for arm in arms():
		var s0: float = float(arm["s0"]) - CHECK_MARGIN
		var s1: float = float(arm["s1"]) + CHECK_MARGIN
		var t0: float = float(arm["t0"]) - CHECK_MARGIN
		var t1: float = float(arm["t1"]) + CHECK_MARGIN
		var ns := int(ceil((s1 - s0) / SAMPLE_STEP))
		var nt := int(ceil((t1 - t0) / SAMPLE_STEP))
		for i in ns + 1:
			var s := lerpf(s0, s1, float(i) / float(ns))
			for j in nt + 1:
				var t := lerpf(t0, t1, float(j) / float(nt))
				var w := to_world(s, t)
				if absf(field.relative_deg(w.x)) > half_sector:
					return "セクタの縁に近い(角度 %.1f°)" % field.relative_deg(w.x)
				if absf(w.y) > limit:
					return "軸方向の端に近い(x = %.0f m)" % w.y
				if field.ground_altitude(w.x, w.y) > MAX_GROUND:
					return "地面が高い(%.1f m。s = %.0f, t = %.0f)" % [field.ground_altitude(w.x, w.y), s, t]
				if (field.flags_at(w.x, w.y) & (field.FLAG_LAKE | field.FLAG_RIVER)) != 0:
					return "湖か川にかかる(s = %.0f, t = %.0f)" % [s, t]
				if field.in_mountain_zone(w.x, w.y):
					return "端の山の範囲にかかる(s = %.0f, t = %.0f)" % [s, t]
	return ""


# --- レイアウト(固定) ---------------------------------------------------------

## 舗装・草・標示の長方形(局所座標): {"s0","s1","t0","t1","lift","color"}。
func rects() -> Array:
	var out: Array = []
	var hw := RUNWAY_WIDTH * 0.5
	var ty := TAXIWAY_OFFSET
	var tw := TAXIWAY_WIDTH * 0.5
	var half_axial := RUNWAY_LENGTH_AXIAL * 0.5
	for arm in arms():                                                                         # 芝 = 敷地(十字)
		out.append(_r(float(arm["s0"]), float(arm["s1"]), float(arm["t0"]), float(arm["t1"]), LIFT_GRASS, COLOR_GRASS))
	out.append(_r(-half_axial, half_axial, ty - tw, ty + tw, LIFT_PAVED, COLOR_TAXIWAY))       # 平行誘導路
	for sc in [-half_axial + 100.0, 0.0, half_axial - 100.0]:                                  # 取り付けの誘導路
		out.append(_r(sc - tw, sc + tw, hw, ty - tw, LIFT_PAVED, COLOR_TAXIWAY))
	out.append(_r(-500.0, 500.0, ty + tw, ty + tw + APRON_DEPTH, LIFT_PAVED, COLOR_APRON))     # エプロン
	_runway(out, false, 0.0, RUNWAY_LENGTH_AXIAL * 0.5, CROSS_S - hw, CROSS_S + hw)            # 軸方向の滑走路(t = 0 の線。円周方向の滑走路との交差部の標示は省く)
	_runway(out, true, CROSS_S, RUNWAY_LENGTH_CIRC * 0.5, -hw, hw)                              # 円周方向の滑走路(s = CROSS_S の線。同)
	# 誘導路の中心線(黄)。円周方向の滑走路の上は描かない(滑走路の標示が優先)
	out.append(_r(-half_axial, CROSS_S - hw, ty - 0.15, ty + 0.15, LIFT_MARK, COLOR_YELLOW))
	out.append(_r(CROSS_S + hw, half_axial, ty - 0.15, ty + 0.15, LIFT_MARK, COLOR_YELLOW))
	for sc in [-half_axial + 100.0, 0.0, half_axial - 100.0]:
		out.append(_r(sc - 0.15, sc + 0.15, hw, ty - 0.15, LIFT_MARK, COLOR_YELLOW))
	return out


## 滑走路 1 本(舗装 + 白の標示)を out に足す。along_t = true なら t の向きに延びる(円周方向。s = center が中心線)、false なら s の向き(軸方向。t = center が中心線)。half_len = 長さの半分。
## skip0〜skip1 = 別の滑走路との交差部(滑走路に沿う座標)。この範囲にかかる標示は描かない(舗装は描く)。
func _runway(out: Array, along_t: bool, center: float, half_len: float, skip0: float, skip1: float) -> void:
	var hw := RUNWAY_WIDTH * 0.5
	out.append(_m(along_t, center, -half_len, half_len, -hw, hw, LIFT_RUNWAY, COLOR_RUNWAY))
	for e in [-1.0, 1.0]:
		for k in 4:                                                                           # しきいの縞(両側に 4 本ずつ)
			for sg in [-1.0, 1.0]:
				var tc: float = sg * (5.0 + 4.5 * float(k))
				_mark(out, along_t, center, minf(e * (half_len - 6.0), e * (half_len - 36.0)), maxf(e * (half_len - 6.0), e * (half_len - 36.0)), tc - 1.0, tc + 1.0, skip0, skip1)
		for dist in [300.0, 600.0]:                                                           # 接地帯の標示
			for sg in [-1.0, 1.0]:
				var sc2: float = e * (half_len - dist)
				_mark(out, along_t, center, sc2 - 11.0, sc2 + 11.0, sg * 9.0 - 1.5, sg * 9.0 + 1.5, skip0, skip1)
	var sc3 := -half_len + 60.0
	while sc3 + 30.0 <= half_len - 60.0:                                                      # 中心線(破線)
		_mark(out, along_t, center, sc3, sc3 + 30.0, -0.45, 0.45, skip0, skip1)
		sc3 += 50.0
	for sg in [-1.0, 1.0]:                                                                    # 縁の線
		_mark_edge(out, along_t, center, -half_len + 6.0, half_len - 6.0, sg * (hw - 1.0) - 0.25, sg * (hw - 1.0) + 0.25, skip0, skip1)


## 白の標示 1 つ(滑走路に沿う範囲 a0〜a1)。交差部(skip0〜skip1)にかかるなら描かない。
static func _mark(out: Array, along_t: bool, center: float, a0: float, a1: float, c0: float, c1: float, skip0: float, skip1: float) -> void:
	if a1 > skip0 and a0 < skip1:
		return
	out.append(_m(along_t, center, a0, a1, c0, c1, LIFT_MARK, COLOR_WHITE))


## 縁の線: 交差部で 2 つに分ける。
static func _mark_edge(out: Array, along_t: bool, center: float, a0: float, a1: float, c0: float, c1: float, skip0: float, skip1: float) -> void:
	out.append(_m(along_t, center, a0, minf(a1, skip0), c0, c1, LIFT_MARK, COLOR_WHITE))
	out.append(_m(along_t, center, maxf(a0, skip1), a1, c0, c1, LIFT_MARK, COLOR_WHITE))


static func _r(s0: float, s1: float, t0: float, t1: float, lift: float, color: Color) -> Dictionary:
	return {"s0": s0, "s1": s1, "t0": t0, "t1": t1, "lift": lift, "color": color}


## 滑走路の座標(a = 滑走路に沿う向き、c = 中心線からの横)の長方形を、局所座標の長方形にする。
static func _m(along_t: bool, center: float, a0: float, a1: float, c0: float, c1: float, lift: float, color: Color) -> Dictionary:
	if along_t:
		return _r(center + c0, center + c1, a0, a1, lift, color)
	return _r(a0, a1, center + c0, center + c1, lift, color)


## 建物(箱): {"s","t"(中心)、"ds","dt"(s・t 方向の大きさ)、"h"(高さ)、"y0"(底の床からの高さ)、"color"、"solid"(F-16 の衝突判定に入れるか)}。
func boxes() -> Array:
	var out: Array = []
	var apron_far := TAXIWAY_OFFSET + TAXIWAY_WIDTH * 0.5 + APRON_DEPTH
	for sc in [-300.0, -100.0, 100.0, 300.0]:                                                  # 格納庫
		out.append({"s": sc, "t": apron_far + 20.0, "ds": 80.0, "dt": 40.0, "h": 18.0, "y0": 0.0, "color": COLOR_HANGAR, "solid": true})
	out.append({"s": TOWER_S, "t": TOWER_T, "ds": 10.0, "dt": 10.0, "h": 27.0, "y0": 0.0, "color": COLOR_TOWER, "solid": true})       # 管制塔(柱)
	out.append({"s": TOWER_S, "t": TOWER_T, "ds": 14.0, "dt": 14.0, "h": 5.0, "y0": 22.0, "color": COLOR_CAB, "solid": false})       # 管制塔(管制室)
	return out


# --- メッシュ・ノード -----------------------------------------------------------

## 草・舗装・標示のメッシュ(頂点色)。法線は軸(中心)側。
func build_mesh() -> ArrayMesh:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	for rc in rects():
		_add_rect(vertices, normals, colors, indices, rc)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func _add_rect(vertices: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray, indices: PackedInt32Array, rc: Dictionary) -> void:
	var ns := maxi(1, int(ceil((float(rc["s1"]) - float(rc["s0"])) / STRAIGHT_STEP)))        # s は軸方向(直線)
	var nt := maxi(1, int(ceil((float(rc["t1"]) - float(rc["t0"])) / CURVED_STEP)))          # t は円周方向(曲がる)
	var base := vertices.size()
	for i in ns + 1:
		var s := lerpf(float(rc["s0"]), float(rc["s1"]), float(i) / float(ns))
		for j in nt + 1:
			var t := lerpf(float(rc["t0"]), float(rc["t1"]), float(j) / float(nt))
			var p := to_pos(s, t, float(rc["lift"]))
			vertices.append(p)
			normals.append(-Vector3(0.0, p.y, p.z).normalized())
			colors.append(rc["color"])
	for i in ns:
		for j in nt:
			var v0 := base + i * (nt + 1) + j
			var v1 := v0 + 1
			var v2 := v0 + nt + 1
			var v3 := v2 + 1
			indices.append_array(PackedInt32Array([v0, v1, v2, v1, v3, v2]))


## 箱の、ワールドでの向き: {"base"(底の中心), "up", "right"(s の向き), "depth_dir"(t の向き)}。
func box_frame(b: Dictionary) -> Dictionary:
	var s: float = b["s"]
	var t: float = b["t"]
	var base := to_pos(s, t, float(b["y0"]))
	var up := -Vector3(0.0, base.y, base.z).normalized()          # 軸(x 軸)へ向かう向き
	var ds := (to_pos(s + 1.0, t) - to_pos(s - 1.0, t)).normalized()
	var dt := (to_pos(s, t + 1.0) - to_pos(s, t - 1.0)).normalized()
	ds = (ds - up * ds.dot(up)).normalized()
	dt = (dt - up * dt.dot(up)).normalized()
	return {"base": base, "up": up, "right": ds, "depth_dir": dt}


## 衝突に入れる箱(F-16 の判定 `colliders` に積む)。[{"base","up","right","width","depth","height"}]。
func collider_boxes() -> Array:
	var out: Array = []
	for b in boxes():
		if not b["solid"]:
			continue
		var f := box_frame(b)
		out.append({"base": f["base"], "up": f["up"], "right": f["right"], "width": b["ds"], "depth": b["dt"], "height": float(b["h"]) + float(b["y0"])})
	return out


## 見える空港のノード(舗装のメッシュ + 建物の箱)。parent に足して返す。
func build_nodes(parent: Node3D) -> Node3D:
	var root := Node3D.new()
	root.name = "Airport%d" % sector
	var ground := MeshInstance3D.new()
	ground.name = "Ground"
	ground.mesh = build_mesh()
	var gm := StandardMaterial3D.new()
	gm.vertex_color_use_as_albedo = true
	gm.roughness = 1.0
	gm.cull_mode = BaseMaterial3D.CULL_DISABLED
	ground.material_override = gm
	ground.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(ground)
	var n := 0
	for b in boxes():
		var f := box_frame(b)
		var up: Vector3 = f["up"]
		var right: Vector3 = f["right"]
		var z := right.cross(up)                          # 右手系(行列式 > 0)にする
		var basis := Basis(right * float(b["ds"]), up * float(b["h"]), z * float(b["dt"]))
		var mi := MeshInstance3D.new()
		mi.name = "Box%d" % n
		var bm := BoxMesh.new()
		bm.size = Vector3.ONE
		mi.mesh = bm
		mi.transform = Transform3D(basis, f["base"] + up * (float(b["h"]) * 0.5))
		var m := StandardMaterial3D.new()
		m.albedo_color = b["color"]
		m.roughness = 0.9
		mi.material_override = m
		root.add_child(mi)
		n += 1
	parent.add_child(root)
	return root
