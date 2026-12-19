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
## 軸方向の帯: s は滑走路の両端 + END_MARGIN、t は ARM_AXIAL_T0〜T1(t > 0 の側に、誘導路・エプロン・格納庫)。円周方向の帯: s は CROSS_S − ARM_CIRC_S_LO 〜 + ARM_CIRC_S_HI(平行誘導路を含む)、t は円周方向の滑走路の両端 + END_MARGIN。
const END_MARGIN := 100.0
const ARM_AXIAL_T0 := -100.0
const ARM_AXIAL_T1 := 330.0
## 円周方向の帯の s の範囲: 円周方向の滑走路(s = CROSS_S)から、−S_LO 〜 +S_HI(平行誘導路がある +s 側が広い)。
const ARM_CIRC_S_LO := 100.0
const ARM_CIRC_S_HI := 260.0
## 管制塔の位置(局所の s・t。m)。円周方向の滑走路の中心線から 150 m(着陸帯の半幅)以上離す。
const TOWER_S := -560.0
const TOWER_T := 215.0
## 置けるかの判定は、敷地の外へ、この幅(m)だけ広げて調べる。地形の描画メッシュは 30 m 間隔(`terrain_step` 3)で補間するので、敷地の縁の外の崖・丘が、縁の内側へ突き抜けて見える。
const TAXIWAY_WIDTH := 23.0
## 平行誘導路の中心線の、軸方向の滑走路の中心線からの距離(m)。
const TAXIWAY_OFFSET := 180.0
const APRON_DEPTH := 58.5
## 誘導路網(2026-11-26。user 指示): 平行誘導路は、滑走路の両端の外(TAXI_END_EXT)まで延ばして、端へ回り込める(端の連絡路 + 滑走路の延長の舗装 = 転回パッド)。
## 滑走路から平行誘導路へ分岐する高速離脱誘導路(曲線。進行方向ごとに 1 本。接地して止まる前に、エプロンへ向かえる)と、中央の連絡路。
const TAXI_END_EXT := 60.0
## 高速離脱誘導路の始点(滑走路の中心から、進入側へ。m)と、曲線の長さ(m。a 方向)。接地点(端から 300 m)+ 停止の途中で、エプロンの前(エプロンは中心から ±500 m)に着く
const EXIT_START := 450.0
const EXIT_LENGTH := 330.0
## 円周方向の平行誘導路の、円周方向の滑走路の中心線からの距離(m。エプロンのある +s 側)。軸方向の TAXIWAY_OFFSET と同じ
const CIRC_TAXIWAY_OFFSET := 180.0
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
## 滑走路からの出発の位置: 進入側の端から内側へ(m)。
const START_INSET := 80.0

## 曲がる方向(t)のメッシュの刻み(m)。弦と弧の差(3000 m の円筒で、20 m なら約 0.017 m)が、重ねる高さより十分小さくなるように。
const CURVED_STEP := 20.0
const STRAIGHT_STEP := 400.0
## 重ねる高さ(m)。滑走路は、誘導路より少し上(交わる所で z ファイティングを避ける)。
const LIFT_GRASS := 0.15
const LIFT_PAVED := 0.25
const LIFT_RUNWAY := 0.27
const LIFT_MARK := 0.35
## 滑走路の番号の標示(2026-12-05 user 指示)。数字の高さ・幅・線の太さ・2 桁の間(m)と、しきいの縞の端から数字の下端までの距離。
## JP: ICAO の 9 m は、このコロニーの視点(進入の高さ・HUD の視野)では小さく読みにくいので、FAA の 60 ft(約 18 m)に近い大きさにした。
const DIGIT_H := 18.0
const DIGIT_W := 6.0
const DIGIT_STROKE := 1.5
const DIGIT_GAP := 3.0
const DIGIT_FROM_STRIPES := 12.0
## しきいの縞の、端からの奥行き(m。縞は端から 6〜36 m)。番号・中心線の位置の基準。
const STRIPES_END := 36.0
## 7 セグメントの数字(a = 上、b = 右上、c = 右下、d = 下、e = 左下、f = 左上、g = 中)。1 は中央の縦棒(`_digit_rects`)。
const DIGIT_SEGMENTS := {
	"0": "abcdef", "1": "", "2": "abged", "3": "abgcd", "4": "fgbc",
	"5": "afgcd", "6": "afgedc", "7": "abc", "8": "abcdefg", "9": "abcdfg",
}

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
var _paved_cache: Array = []
var _paths_cache: Array = []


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
		{"s0": CROSS_S - ARM_CIRC_S_LO, "s1": CROSS_S + ARM_CIRC_S_HI, "t0": -half_t(), "t1": half_t()},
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


## 管制塔の管制室の高さの位置(固定カメラ用。ワールド)。
func tower_eye() -> Vector3:
	return to_pos(TOWER_S, TOWER_T, 28.0)


## 局所座標 (s, t)・床からの高さ alt の、ワールドの位置。
func to_pos(s: float, t: float, alt := 0.0) -> Vector3:
	var w := to_world(s, t)
	var r := RADIUS - alt
	var a := deg_to_rad(w.x)
	return Vector3(w.y, -sin(a) * r, -cos(a) * r)


## 敷地(十字の 2 本の帯の和)に、(角度, 軸方向)が入るか。margin(m)だけ広げる。
func contains(angle: float, axial: float, margin := 0.0) -> bool:
	var st := to_local(angle, axial)
	# 軸方向の帯(arms()[0])と円周方向の帯(arms()[1])。辞書を作らずに判定する(車輪・硬い点から、毎ステップ呼ばれる)
	var hs := half_s() + margin
	if st.x >= -hs and st.x <= hs and st.y >= ARM_AXIAL_T0 - margin and st.y <= ARM_AXIAL_T1 + margin:
		return true
	var ht := half_t() + margin
	return st.x >= CROSS_S - ARM_CIRC_S_LO - margin and st.x <= CROSS_S + ARM_CIRC_S_HI + margin and st.y >= -ht and st.y <= ht


## 建物を隠す範囲か(`contains` に余裕を付けたもの)。extra = 建物の大きさの半分(底の中心だけで決めると、大きな建物が縁にはみ出して残る)。
func in_zone(angle: float, axial: float, extra := 0.0) -> bool:
	return contains(angle, axial, ZONE_MARGIN + extra)


# --- 滑走路からの出発(空港 段階 3) ---------------------------------------------

## 出発の位置: 滑走路の番号("36" / "18" / "27" / "09")で、進入側の端から START_INSET(m)内側。{"s", "t"(局所の位置)、"ds", "dt"(局所の進む向き。±1 / 0)}。無い番号は {}。
## 円周方向は、27 と 09 のどちらも出発できる(09 = スピンワードは、離陸が難しい。user 決定)。
func start_pose(rwy: String) -> Dictionary:
	var names := runway_names()
	var half_axial := RUNWAY_LENGTH_AXIAL * 0.5
	var half_circ := RUNWAY_LENGTH_CIRC * 0.5
	var axial: Array = names["axial"]                  # [局所の s が負の向きへ進む番号, 正の向きへ進む番号]
	var circ: Array = names["circ"]
	if rwy == axial[0]:
		return {"s": half_axial - START_INSET, "t": 0.0, "ds": -1.0, "dt": 0.0}
	if rwy == axial[1]:
		return {"s": -half_axial + START_INSET, "t": 0.0, "ds": 1.0, "dt": 0.0}
	if rwy == circ[0]:
		return {"s": CROSS_S, "t": half_circ - START_INSET, "ds": 0.0, "dt": -1.0}
	if rwy == circ[1]:
		return {"s": CROSS_S, "t": -half_circ + START_INSET, "ds": 0.0, "dt": 1.0}
	return {}


## 出発の、世界の位置と向き: {"angle", "axial"(コロニーの座標)、"dir"(世界の単位ベクトル。接地面に平行)}。無い番号は {}。
func start_world(rwy: String) -> Dictionary:
	var sp := start_pose(rwy)
	if sp.is_empty():
		return {}
	var s: float = sp["s"]
	var t: float = sp["t"]
	var p0 := to_pos(s, t)
	var p1 := to_pos(s + 20.0 * float(sp["ds"]), t + 20.0 * float(sp["dt"]))
	var up := -Vector3(0.0, p0.y, p0.z).normalized()
	var d := p1 - p0
	d = (d - up * d.dot(up)).normalized()
	var w := to_world(s, t)
	return {"angle": w.x, "axial": w.y, "dir": d}


# --- ILS 風の進入(HUD の中の模擬。地上の設備は無い。空港 段階 3) ---------------------------

## グライドパスの角度(度)・接地点(進入側の端から内側へ。m)・進入の範囲(接地点の手前。m。軸方向・円周方向。円周は 1 周が約 18.8 km なので短い)。
const ILS_GLIDE_DEG := 3.0
const ILS_TOUCHDOWN := 300.0
const ILS_RANGE_AXIAL := 12000.0
const ILS_RANGE_CIRC := 6000.0
const ILS_MIN_ALONG := 500.0
## 自動で選ぶ範囲: 横のずれ角・縦(仰角)・機首の方位とコースの差(度)。
const ILS_CAPTURE_LOC_DEG := 20.0
const ILS_CAPTURE_ELEV_DEG := 10.0
const ILS_CAPTURE_HEADING_DEG := 40.0
## 指示器の満点(度): 横 ±2.5°、縦 ±0.7°。
const ILS_FULL_LOC_DEG := 2.5
const ILS_FULL_GS_DEG := 0.7


## この空港の ILS の進入(HUD の方位に合わせた番号): 軸方向の 36 と 18(両方向)・円周方向の 27(アンチスピンワード向き)だけ。**09(スピンワード向き)は、航法支援なし**(user 決定)。
## 各進入: {"name", "kind"("axial" / "circ")、"td_angle", "td_axial"(接地点。コロニーの座標)、"dir"(Vector2。世界の進む向き (軸方向, スピンワード)。単位)、"heading"(度。HUD の方位)、"range"(m)}。
func ils_approaches() -> Array:
	var names := runway_names()
	var half_axial := RUNWAY_LENGTH_AXIAL * 0.5
	var half_circ := RUNWAY_LENGTH_CIRC * 0.5
	var out: Array = []
	for sigma in [-1.0, 1.0]:                       # 局所の s の進む向き。names["axial"][0] = s が負の向きへ進む番号
		var name: String = names["axial"][1 if sigma > 0.0 else 0]
		var td := to_world(-sigma * (half_axial - ILS_TOUCHDOWN), 0.0)
		# 世界の向き: 局所の +s は、reverse でなければ +x(軸方向)、reverse なら −x
		var dx: float = sigma * (-1.0 if reverse else 1.0)
		out.append({"name": name, "kind": "axial", "td_angle": td.x, "td_axial": td.y, "dir": Vector2(dx, 0.0), "heading": fposmod(float(name) * 10.0, 360.0), "range": ILS_RANGE_AXIAL})
	# 円周方向: アンチスピンワード向きだけ。世界のスピンワードへ進む向きが +、アンチスピンワードは −1
	var tau := 1.0 if reverse else -1.0             # 局所の t の進む向き(アンチスピンワード向き)
	var cname: String = names["circ"][1 if tau > 0.0 else 0]
	var ctd := to_world(CROSS_S, -tau * (half_circ - ILS_TOUCHDOWN))
	out.append({"name": cname, "kind": "circ", "td_angle": ctd.x, "td_axial": ctd.y, "dir": Vector2(0.0, -1.0), "heading": fposmod(float(cname) * 10.0, 360.0), "range": ILS_RANGE_CIRC})
	return out


## 2 本の滑走路の交差点(十字の中央。ヘリの自動着陸の着陸帯。2026-12-19)。コロニーの座標 {"angle"(度)、"axial"(m)}。
func crossing() -> Dictionary:
	var c := to_world(CROSS_S, 0.0)
	return {"angle": c.x, "axial": c.y}


## 進入 ap(`ils_approaches` の要素)に対する、位置(角度・軸方向・床からの高さ alt)の偏差:
## {"along"(接地点までの、進入に沿う距離 m。手前が正)、"lateral"(コースから右へ m)、"loc_deg"(横のずれ角。右が正)、"elev_deg"(仰角)、"gs_deg"(グライドパスからの縦のずれ。上が正)}。
## 床に沿った座標で計算する(軸方向 = x、円周方向 = 半径 3000 m の弧)。
static func ils_deviation(ap: Dictionary, angle: float, axial: float, alt: float) -> Dictionary:
	var dx: float = axial - float(ap["td_axial"])
	var dy: float = deg_to_rad(wrapf(angle - float(ap["td_angle"]), -180.0, 180.0)) * RADIUS
	var d: Vector2 = ap["dir"]
	var along: float = -(dx * d.x + dy * d.y)
	var lateral: float = dx * (-d.y) + dy * d.x
	var a: float = maxf(along, 1.0)
	var elev := rad_to_deg(atan2(maxf(alt, 0.0), a))
	return {"along": along, "lateral": lateral, "loc_deg": rad_to_deg(atan2(lateral, a)), "elev_deg": elev, "gs_deg": elev - ILS_GLIDE_DEG}


## 進入 ap が、自動で選べる範囲か(接地点の手前 ILS_MIN_ALONG〜range、横 ±20°、仰角 ≤ 10°、機首の方位がコースと ±40° 以内)。heading_deg = 機首の HUD の方位。
static func ils_in_capture(ap: Dictionary, dev: Dictionary, heading_deg: float) -> bool:
	if float(dev["along"]) < ILS_MIN_ALONG or float(dev["along"]) > float(ap["range"]):
		return false
	if absf(float(dev["loc_deg"])) > ILS_CAPTURE_LOC_DEG or float(dev["elev_deg"]) > ILS_CAPTURE_ELEV_DEG:
		return false
	return absf(wrapf(heading_deg - float(ap["heading"]), -180.0, 180.0)) <= ILS_CAPTURE_HEADING_DEG


# --- 接地面(車輪・墜落の判定。`f16_gear.gd`) ---------------------------------------

## 舗装(滑走路・誘導路・エプロン)の長方形(局所座標)。{"s0","s1","t0","t1","lift"}。標示・芝は含まない。最初に 1 回だけ作る。
func paved_rects() -> Array:
	if _paved_cache.is_empty():
		for rc in rects():
			if rc["color"] in [COLOR_RUNWAY, COLOR_TAXIWAY, COLOR_APRON]:
				_paved_cache.append(rc)
	return _paved_cache


## 角度・軸方向の接地面: {"kind": "paved" / "grass" / ""(敷地の外)、"lift": 床からの重ね高さ(m。見えている面の高さ)}。
func surface_at(angle: float, axial: float) -> Dictionary:
	if not contains(angle, axial):
		return {"kind": "", "lift": 0.0}
	var st := to_local(angle, axial)
	var lift := -1.0
	for rc in paved_rects():
		if st.x >= float(rc["s0"]) and st.x <= float(rc["s1"]) and st.y >= float(rc["t0"]) and st.y <= float(rc["t1"]):
			lift = maxf(lift, float(rc["lift"]))
	if lift >= 0.0:
		return {"kind": "paved", "lift": lift}
	for path in paths():                                       # 高速離脱誘導路(曲線)の上も舗装
		if not path["paved"]:
			continue
		var pts: PackedVector2Array = path["pts"]
		var half := float(path["width"]) * 0.5
		for i in pts.size() - 1:
			if _dist_to_segment(st, pts[i], pts[i + 1]) <= half:
				return {"kind": "paved", "lift": float(path["lift"])}
	return {"kind": "grass", "lift": LIFT_GRASS}


static func _dist_to_segment(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var u := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 1e-9), 0.0, 1.0)
	return p.distance_to(a + ab * u)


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
				if absf(field.ground_altitude(w.x, w.y)) > MAX_GROUND:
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
	_taxi_system(out, false, 0.0, half_axial, ty, 1.0, true, [[CROSS_S - hw, CROSS_S + hw]])                                   # 軸方向の滑走路の誘導路網(平行・端の連絡路・転回パッド・中央の連絡路)
	_taxi_system(out, true, CROSS_S, RUNWAY_LENGTH_CIRC * 0.5, CIRC_TAXIWAY_OFFSET, 1.0, false, [[-hw, hw]])  # 円周方向の滑走路の誘導路網(+s 側。中央の連絡路は、軸方向の滑走路の上になるので無し)
	out.append(_r(-500.0, 500.0, ty + tw, ty + tw + APRON_DEPTH, LIFT_PAVED, COLOR_APRON))     # エプロン
	var names := runway_names()
	_runway(out, false, 0.0, RUNWAY_LENGTH_AXIAL * 0.5, CROSS_S - hw, CROSS_S + hw, names["axial"])  # 軸方向の滑走路(t = 0 の線。円周方向の滑走路との交差部の標示は省く)
	_runway(out, true, CROSS_S, RUNWAY_LENGTH_CIRC * 0.5, -hw, hw, names["circ"])                   # 円周方向の滑走路(s = CROSS_S の線。同)
	return out


## 滑走路 1 本ぶんの誘導路網(長方形の部分)を out に足す。曲線(高速離脱誘導路)は `paths()`。
## 滑走路に沿う座標 a(along_t = true なら t、false なら s)・横の座標 c(中心線からの距離。誘導路のある側が side × 正)。center = 滑走路の中心線の位置(もう一方の座標)。
## - 平行誘導路: c = off。a は、滑走路の両端の外 TAXI_END_EXT まで。
## - 転回パッド: 滑走路の両端の外 TAXI_END_EXT の舗装(滑走路の幅)。
## - 端の連絡路: 平行誘導路の端から、転回パッドへ(a = ±(H + TAXI_END_EXT − 12))。端へ回り込める。
## - 中央の連絡路(with_center): a = 0 で、滑走路の縁から平行誘導路へ。
## 黄の中心線も足す(路面の標示)。
func _taxi_system(out: Array, along_t: bool, center: float, half_len: float, off: float, side: float, with_center: bool, skips: Array) -> void:
	var hw := RUNWAY_WIDTH * 0.5
	var tw := TAXIWAY_WIDTH * 0.5
	var ext := half_len + TAXI_END_EXT
	var conn := ext - tw                                                                 # 端の連絡路の中心(a)
	var c_lo := minf(side * (-hw), side * (off + tw))
	var c_hi := maxf(side * (-hw), side * (off + tw))
	out.append(_m(along_t, center, -ext, ext, side * (off - tw), side * (off + tw), LIFT_PAVED, COLOR_TAXIWAY) if side > 0.0 else _m(along_t, center, -ext, ext, side * (off + tw), side * (off - tw), LIFT_PAVED, COLOR_TAXIWAY))
	for e in [-1.0, 1.0]:
		var a0: float = minf(e * half_len, e * ext)
		var a1: float = maxf(e * half_len, e * ext)
		out.append(_m(along_t, center, a0, a1, -hw, hw, LIFT_RUNWAY, COLOR_RUNWAY))                                  # 転回パッド
		out.append(_m(along_t, center, e * conn - tw, e * conn + tw, c_lo, c_hi, LIFT_PAVED, COLOR_TAXIWAY))         # 端の連絡路
		out.append(_m(along_t, center, e * conn - 0.15, e * conn + 0.15, minf(0.0, side * (off + 0.15)), maxf(0.0, side * (off + 0.15)), LIFT_MARK, COLOR_YELLOW))
	if with_center:
		out.append(_m(along_t, center, -tw, tw, minf(side * hw, side * (off - tw)), maxf(side * hw, side * (off - tw)), LIFT_PAVED, COLOR_TAXIWAY))
		out.append(_m(along_t, center, -0.15, 0.15, minf(side * hw, side * off), maxf(side * hw, side * off), LIFT_MARK, COLOR_YELLOW))
	# 平行誘導路の中心線(skips = 別の滑走路を横切る範囲(a)は、描かない = 滑走路の標示が優先)
	var a_cur := -conn
	for sk in skips:
		if float(sk[0]) > a_cur:
			out.append(_m(along_t, center, a_cur, minf(float(sk[0]), conn), side * off - 0.15, side * off + 0.15, LIFT_MARK, COLOR_YELLOW))
		a_cur = maxf(a_cur, float(sk[1]))
	if a_cur < conn:
		out.append(_m(along_t, center, a_cur, conn, side * off - 0.15, side * off + 0.15, LIFT_MARK, COLOR_YELLOW))


## 曲線の舗装(高速離脱誘導路): {"pts": PackedVector2Array(局所の (s, t) の折れ線)、"width", "lift", "color"}。最初に 1 回だけ作る。
## 進行方向 σ(+1 = a が増える向き)ごとに、滑走路の中心線(c = 0)から、平行誘導路(c = off)へ、a 方向 EXIT_LENGTH で、なめらかに(3 次ベジェ。両端は a 方向に接する)移る。始点は、進入側へ EXIT_START。
func paths() -> Array:
	if _paths_cache.is_empty():
		_build_paths(_paths_cache, false, 0.0, RUNWAY_LENGTH_AXIAL * 0.5, TAXIWAY_OFFSET, 1.0)
		_build_paths(_paths_cache, true, CROSS_S, RUNWAY_LENGTH_CIRC * 0.5, CIRC_TAXIWAY_OFFSET, 1.0)
	return _paths_cache


func _build_paths(out: Array, along_t: bool, center: float, half_len: float, off: float, side: float) -> void:
	for sigma in [-1.0, 1.0]:
		var a0: float = -sigma * EXIT_START                                  # 進行方向 σ の機が、進入側(−σ 側)の EXIT_START から離脱する
		var a3: float = a0 + sigma * EXIT_LENGTH
		var k := 0.5 * EXIT_LENGTH
		var pts := PackedVector2Array()
		var yel := PackedVector2Array()
		for i in 17:
			var u := float(i) / 16.0
			var p0 := Vector2(a0, 0.0)
			var p1 := Vector2(a0 + sigma * k, 0.0)
			var p2 := Vector2(a3 - sigma * k, side * off)
			var p3 := Vector2(a3, side * off)
			var q := p0 * pow(1.0 - u, 3.0) + p1 * 3.0 * u * pow(1.0 - u, 2.0) + p2 * 3.0 * u * u * (1.0 - u) + p3 * pow(u, 3.0)
			var st := Vector2(center + q.y, q.x) if along_t else Vector2(q.x, center + q.y)       # (a, c) → 局所の (s, t)
			pts.append(st)
		out.append({"pts": pts, "width": TAXIWAY_WIDTH, "lift": LIFT_PAVED + 0.01, "color": COLOR_TAXIWAY, "paved": true})
		out.append({"pts": pts, "width": 0.3, "lift": LIFT_MARK, "color": COLOR_YELLOW, "paved": false})


## 滑走路 1 本(舗装 + 白の標示)を out に足す。along_t = true なら t の向きに延びる(円周方向。s = center が中心線)、false なら s の向き(軸方向。t = center が中心線)。half_len = 長さの半分。
## skip0〜skip1 = 別の滑走路との交差部(滑走路に沿う座標)。この範囲にかかる標示は描かない(舗装は描く)。
## names = [a が負の向きへ進む番号(a = +half_len の端から進入), 正の向きへ進む番号](`runway_names()` と同じ並び)。
func _runway(out: Array, along_t: bool, center: float, half_len: float, skip0: float, skip1: float, names: Array) -> void:
	var hw := RUNWAY_WIDTH * 0.5
	out.append(_m(along_t, center, -half_len, half_len, -hw, hw, LIFT_RUNWAY, COLOR_RUNWAY))
	for e in [-1.0, 1.0]:
		for k in 4:                                                                           # しきいの縞(両側に 4 本ずつ)
			for sg in [-1.0, 1.0]:
				var tc: float = sg * (5.0 + 4.5 * float(k))
				_mark(out, along_t, center, minf(e * (half_len - 6.0), e * (half_len - STRIPES_END)), maxf(e * (half_len - 6.0), e * (half_len - STRIPES_END)), tc - 1.0, tc + 1.0, skip0, skip1)
		for dist in [300.0, 600.0]:                                                           # 接地帯の標示
			for sg in [-1.0, 1.0]:
				var sc2: float = e * (half_len - dist)
				_mark(out, along_t, center, sc2 - 11.0, sc2 + 11.0, sg * 9.0 - 1.5, sg * 9.0 + 1.5, skip0, skip1)
		_designator(out, along_t, center, half_len, e, str(names[0] if e > 0.0 else names[1]), skip0, skip1)
	var c_end := STRIPES_END + DIGIT_FROM_STRIPES + DIGIT_H + 12.0                                   # 中心線は、番号の奥から(番号に重ねない。2026-12-05)
	var sc3 := -half_len + c_end
	while sc3 + 30.0 <= half_len - c_end:                                                     # 中心線(破線)
		_mark(out, along_t, center, sc3, sc3 + 30.0, -0.45, 0.45, skip0, skip1)
		sc3 += 50.0
	for sg in [-1.0, 1.0]:                                                                    # 縁の線
		_mark_edge(out, along_t, center, -half_len + 6.0, half_len - 6.0, sg * (hw - 1.0) - 0.25, sg * (hw - 1.0) + 0.25, skip0, skip1)


## 滑走路の番号(2 桁)を、端 e(+1 = a が +half_len の端)に描く。その端から進入する機(a の −e 向きに進む)から、正しく読める向き。
## JP: 数字の「上」は進む向き(滑走路の奥)。「右」は進む向きの右: 局所座標で、+s へ進むときの右は +t(HUD の方位は上から見て時計回りで、
## 000 = +s、090 = +t)。よって a = s(軸方向)なら右 = c の −e 向き、a = t(円周方向)なら右 = c の +e 向き。reverse は 180° 回すだけ(左右は変わらない)。
static func _designator(out: Array, along_t: bool, center: float, half_len: float, e: float, label: String, skip0: float, skip1: float) -> void:
	var base := e * (half_len - STRIPES_END - DIGIT_FROM_STRIPES)                                    # 数字の下端(しきいの縞の奥の端から DIGIT_FROM_STRIPES)
	var right := (e if along_t else -e)
	var total := DIGIT_W * float(label.length()) + DIGIT_GAP * float(label.length() - 1)
	for i in label.length():
		var u0 := -total * 0.5 + float(i) * (DIGIT_W + DIGIT_GAP)                              # この桁の左端(読む人から見て。中心線が 0)
		for r in _digit_rects(label[i]):
			var a0 := base - e * float(r.y)
			var a1 := base - e * float(r.w)
			var c0 := right * (u0 + float(r.x))
			var c1 := right * (u0 + float(r.z))
			_mark(out, along_t, center, minf(a0, a1), maxf(a0, a1), minf(c0, c1), maxf(c0, c1), skip0, skip1)


## 数字 1 つの、線の長方形: Vector4(u0, v0, u1, v1)。u = 右向き(0〜DIGIT_W)、v = 上向き(0〜DIGIT_H)。
static func _digit_rects(ch: String) -> Array:
	var w := DIGIT_W
	var h := DIGIT_H
	var k := DIGIT_STROKE
	if ch == "1":
		return [Vector4(w * 0.5 - k * 0.5, 0.0, w * 0.5 + k * 0.5, h)]
	var seg := {
		"a": Vector4(0.0, h - k, w, h), "d": Vector4(0.0, 0.0, w, k), "g": Vector4(0.0, h * 0.5 - k * 0.5, w, h * 0.5 + k * 0.5),
		"f": Vector4(0.0, h * 0.5, k, h), "b": Vector4(w - k, h * 0.5, w, h),
		"e": Vector4(0.0, 0.0, k, h * 0.5), "c": Vector4(w - k, 0.0, w, h * 0.5),
	}
	var out: Array = []
	for name in str(DIGIT_SEGMENTS.get(ch, "")):
		out.append(seg[name])
	return out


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
	out.append({"s": TOWER_S, "t": TOWER_T, "ds": 10.0, "dt": 10.0, "h": 27.0, "y0": 0.0, "color": COLOR_TOWER, "solid": true, "tower": true})       # 管制塔(柱)
	out.append({"s": TOWER_S, "t": TOWER_T, "ds": 14.0, "dt": 14.0, "h": 5.0, "y0": 22.0, "color": COLOR_CAB, "solid": false, "tower": true})       # 管制塔(管制室)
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
	for path in paths():
		_add_path(vertices, normals, colors, indices, path)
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


## 曲線の舗装(`paths()` の 1 本)を、折れ線に沿った帯として足す(幅 width。局所の (s, t) の平面で、折れ線の左右に半分ずつ)。
func _add_path(vertices: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray, indices: PackedInt32Array, path: Dictionary) -> void:
	var pts: PackedVector2Array = path["pts"]
	var half: float = float(path["width"]) * 0.5
	var base := vertices.size()
	for i in pts.size():
		var d: Vector2
		if i == 0:
			d = pts[1] - pts[0]
		elif i == pts.size() - 1:
			d = pts[i] - pts[i - 1]
		else:
			d = pts[i + 1] - pts[i - 1]
		d = d.normalized()
		var n := Vector2(-d.y, d.x) * half
		for sg in [-1.0, 1.0]:
			var q: Vector2 = pts[i] + n * sg
			var p := to_pos(q.x, q.y, float(path["lift"]))
			vertices.append(p)
			normals.append(-Vector3(0.0, p.y, p.z).normalized())
			colors.append(path["color"])
	for i in pts.size() - 1:
		var v0 := base + i * 2
		indices.append_array(PackedInt32Array([v0, v0 + 1, v0 + 2, v0 + 1, v0 + 3, v0 + 2]))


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
	# 鏡面反射を切る: 舗装は粗いので見た目はほぼ変わらないが、Android(Adreno・Mobile)では、これが有ると、舗装が真っ黒に描かれた(2026-12-03。roughness を 0.95 にしても直らなかった)
	gm.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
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
		mi.name = ("Tower%d" if b.get("tower", false) else "Box%d") % n        # 管制塔は名前で探せる(固定カメラが管制塔の中のとき、隠す。f16_scene.gd)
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
