class_name F16Aero
extends RefCounted
## F-16 aerodynamic coefficients from NASA TP-1538 Table III.
##
## JP: NASA TP-1538(1979)の付録 B の式で、全係数 CX, CZ, Cm, CY, Cn, Cl を組み立てる。
## **式の一部は省いている**(スピードブレーキ(機体に無い)、Cm の η_δh(δh) の掛け算、ΔCm(α)、ΔCm,ds(α,δh)(ディープストールの補正と見られる)、
## Cn・Cl の ΔCnβ(α)β・ΔClβ(α)β、前縁フラップによる動的微係数の増分 ΔC*,lef)。報告書が静安定や横安定を変えて試すための補正で、
## 基本の機体には要らないと見ているが、確かめてはいない。
##
## 前縁フラップ: 式の (1 − δlef/25) から、`_lef` の表は δlef = 0(フラップを**下げない**)のときの係数、基本の表は δlef = 25° のときの係数にあたる。
## 表は `data/f16_aero/tp1538_table3.json`(文字認識による抽出。FlightGear の表との読み合わせで、食い違いを直した 2026-11-30。AIRCRAFT.md 参照)。
## 有効範囲はマッハ約 0.6 未満(報告書の記述)。それ以上は大雑把な補正だけを掛ける(`AIRCRAFT.md`)。
##
## 軸は F-16 の機体軸: x = 機首方向、y = 右翼、z = 下。迎角 α・横滑り β は度で受け取る。
## 回転率 p, q, r(rad/s)は機体軸まわり(p = 右翼下げ、q = 機首上げ、r = 機首右)。
##
## 動的微係数(回転率の項)の表は抽出していない。**出典のない大雑把な近似値**を使う(ユーザー了承済み。`AIRCRAFT.md`)。

const DATA_PATH := "res://data/f16_aero/tp1538_table3.json"

const ALPHAS := [-20, -15, -10, -5, 0, 5, 10, 15, 20, 25, 30, 35, 40, 45, 50, 55, 60, 70, 80, 90]
const BETAS := [-30, -25, -20, -15, -10, -8, -6, -4, -2, 0, 2, 4, 6, 8, 10, 15, 20, 25, 30]
## 水平尾翼角の表の位置(度)。CX・CZ・Cm は 5 点、Cn・Cl は 3 点。
const DH_FULL := [-25.0, -10.0, 0.0, 10.0, 25.0]
const DH_LAT := [-25.0, 0.0, 25.0]

## 諸元(報告書の Table I)
const WING_AREA := 27.87      # m^2
const WING_SPAN := 9.144      # m
const MEAN_CHORD := 3.45      # m
const XCG_REF := 0.35         # 表の基準重心(平均空力翼弦に対する割合)

## 動的微係数(近似。出典なし)。正規化した回転率 q*c/(2V)、p*b/(2V)、r*b/(2V) に掛ける。
const CXQ := 0.0
const CZQ := -4.0
const CMQ := -5.0
const CYP := 0.0
const CYR := 0.4
const CLP := -0.4
const CLR := 0.15
const CNP := -0.03
const CNR := -0.25

## 値は [迎角の行][横滑りの列] の PackedFloat64Array の配列。キーは "CX|dh=-25" のような文字列。
var _tables := {}
var loaded := false


func _init() -> void:
	load_data()


func load_data(path := DATA_PATH) -> bool:
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		push_error("F16Aero: データを読めない: %s" % path)
		return false
	var parsed: Variant = JSON.parse_string(text)
	if not parsed is Dictionary:
		push_error("F16Aero: JSON の形式が違う")
		return false
	_tables.clear()
	for t in parsed["tables"]:
		_tables["%s|%s" % [t["coefficient"], t["condition"]]] = _complete(t["values"])
	loaded = true
	return true


## 未読(null)を補間し、20 行(迎角 −20〜90°)に延ばす。
## JP: 未読セルは同じ行の左右から β の値に比例して補間。行がまるごと未読なら上下の行から。
## 読めた行が 20 行に満たない表(前縁フラップは迎角 45° まで)は、最後の行を延長する(粗い近似)。
func _complete(values: Array) -> Array:
	var rows: Array = []
	for r in values:
		var row := PackedFloat64Array()
		row.resize(19)
		var known: Array[int] = []
		for j in 19:
			if r[j] != null:
				row[j] = float(r[j])
				known.append(j)
		if known.is_empty():
			rows.append(null)
			continue
		for j in 19:
			if r[j] == null:
				row[j] = _interp_known(row, known, j)
		rows.append(row)
	# 行がまるごと未読のところは、上下の行から補間
	for i in rows.size():
		if rows[i] != null:
			continue
		var lo := i - 1
		while lo >= 0 and rows[lo] == null:
			lo -= 1
		var hi := i + 1
		while hi < rows.size() and rows[hi] == null:
			hi += 1
		var out := PackedFloat64Array()
		out.resize(19)
		for j in 19:
			if lo >= 0 and hi < rows.size():
				var f := float(ALPHAS[i] - ALPHAS[lo]) / float(ALPHAS[hi] - ALPHAS[lo])
				out[j] = lerpf(rows[lo][j], rows[hi][j], f)
			elif lo >= 0:
				out[j] = rows[lo][j]
			else:
				out[j] = rows[hi][j]
		rows[i] = out
	while rows.size() < ALPHAS.size():
		rows.append(rows[rows.size() - 1])
	return rows


func _interp_known(row: PackedFloat64Array, known: Array[int], j: int) -> float:
	var left := -1
	var right := -1
	for k in known:
		if k < j:
			left = k
		elif k > j and right < 0:
			right = k
	if left < 0:
		return row[right]
	if right < 0:
		return row[left]
	var f := float(BETAS[j] - BETAS[left]) / float(BETAS[right] - BETAS[left])
	return lerpf(row[left], row[right], f)


## 区間の位置を探す。(下の添字, 上の添字への補間率)
func _locate(grid: Array, x: float) -> Vector2:
	if x <= grid[0]:
		return Vector2(0.0, 0.0)
	var last := grid.size() - 1
	if x >= grid[last]:
		return Vector2(last - 1, 1.0)
	var i := 0
	while grid[i + 1] < x:
		i += 1
	return Vector2(i, (x - grid[i]) / float(grid[i + 1] - grid[i]))


## 1 枚の表の、迎角・横滑りの双線形補間。範囲外は端の値で止める。
func _table(key: String, alpha: float, beta: float) -> float:
	var rows: Array = _tables[key]
	var a := _locate(ALPHAS, alpha)
	var b := _locate(BETAS, beta)
	var i := int(a.x)
	var j := int(b.x)
	var v00: float = rows[i][j]
	var v01: float = rows[i][j + 1]
	var v10: float = rows[i + 1][j]
	var v11: float = rows[i + 1][j + 1]
	return lerpf(lerpf(v00, v01, b.y), lerpf(v10, v11, b.y), a.y)


## 水平尾翼角 δh に依存する表(CX・CZ・Cm は 5 点、Cn・Cl は 3 点)の補間。
func _dh_table(coef: String, alpha: float, beta: float, dh: float) -> float:
	var grid: Array = DH_FULL if coef in ["CX", "CZ", "Cm"] else DH_LAT
	var p := _locate(grid, dh)
	var i := int(p.x)
	var v0 := _table("%s|dh=%d" % [coef, int(grid[i])], alpha, beta)
	var v1 := _table("%s|dh=%d" % [coef, int(grid[i + 1])], alpha, beta)
	return lerpf(v0, v1, p.y)


## 全係数を返す。{CX, CZ, Cm, CY, Cn, Cl}。
## alpha, beta: 度。dh(水平尾翼)、da(エルロン)、dr(ラダー)、dlef(前縁フラップ): 度。
## p, q, r: rad/s。v: 対気速度 m/s。xcg: 重心(平均空力翼弦に対する割合)。
func coefficients(alpha: float, beta: float, dh: float, da: float, dr: float, dlef: float,
		p: float, q: float, r: float, v: float, xcg := 0.35) -> Dictionary:
	var lef := 1.0 - dlef / 25.0
	var vv := maxf(v, 1.0)
	var qh := q * MEAN_CHORD / (2.0 * vv)
	var ph := p * WING_SPAN / (2.0 * vv)
	var rh := r * WING_SPAN / (2.0 * vv)

	# 前縁フラップ・エルロン・ラダーの「差」は、報告書の式どおり、絶対値の表どうしの引き算で作る
	var cx := _dh_table("CX", alpha, beta, dh) \
		+ (_table("CX_lef|", alpha, beta) - _table("CX|dh=0", alpha, beta)) * lef + qh * CXQ
	var cz := _dh_table("CZ", alpha, beta, dh) \
		+ (_table("CZ_lef|", alpha, beta) - _table("CZ|dh=0", alpha, beta)) * lef + qh * CZQ
	var cm := _dh_table("Cm", alpha, beta, dh) \
		+ cz * (XCG_REF - xcg) \
		+ (_table("Cm_lef|", alpha, beta) - _table("Cm|dh=0", alpha, beta)) * lef + qh * CMQ

	var cy_base := _table("CY|", alpha, beta)
	var d_lef_y := _table("CY_lef|", alpha, beta) - cy_base
	var d_da_y := _table("CY|da=20", alpha, beta) - cy_base
	var d_da_lef_y := (_table("CY_lef|da=20", alpha, beta) - _table("CY_lef|", alpha, beta)) - d_da_y
	var d_dr_y := _table("CY|dr=30", alpha, beta) - cy_base
	var cy := cy_base + d_lef_y * lef + (d_da_y + d_da_lef_y * lef) * (da / 20.0) + d_dr_y * (dr / 30.0) \
		+ rh * CYR + ph * CYP

	var cn0 := _dh_table("Cn", alpha, beta, 0.0)
	var d_lef_n := _table("Cn_lef|", alpha, beta) - cn0
	var d_da_n := _table("Cn|da=20", alpha, beta) - cn0
	var d_da_lef_n := (_table("Cn_lef|da=20", alpha, beta) - _table("Cn_lef|", alpha, beta)) - d_da_n
	var d_dr_n := _table("Cn|dr=30", alpha, beta) - cn0
	var cn := _dh_table("Cn", alpha, beta, dh) + d_lef_n * lef \
		- cy * (XCG_REF - xcg) * MEAN_CHORD / WING_SPAN \
		+ (d_da_n + d_da_lef_n * lef) * (da / 20.0) + d_dr_n * (dr / 30.0) + rh * CNR + ph * CNP

	var cl0 := _dh_table("Cl", alpha, beta, 0.0)
	var d_lef_l := _table("Cl_lef|", alpha, beta) - cl0
	var d_da_l := _table("Cl|da=20", alpha, beta) - cl0
	var d_da_lef_l := (_table("Cl_lef|da=20", alpha, beta) - _table("Cl_lef|", alpha, beta)) - d_da_l
	var d_dr_l := _table("Cl|dr=30", alpha, beta) - cl0
	var cl := _dh_table("Cl", alpha, beta, dh) + d_lef_l * lef \
		+ (d_da_l + d_da_lef_l * lef) * (da / 20.0) + d_dr_l * (dr / 30.0) + rh * CLR + ph * CLP

	return {"CX": cx, "CZ": cz, "Cm": cm, "CY": cy, "Cn": cn, "Cl": cl}
