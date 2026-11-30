extends RefCounted
## Formula-based aerodynamics for aircraft without a wind-tunnel table (lift slope, stall, drag polar, linear derivatives).
##
## JP: 数表の無い機種の空力(式型。2026-11-30)。`F16Aero.coefficients` と同じ入出力({CX, CZ, Cm, CY, Cn, Cl})。
## 揚力 = 傾き × 迎角(失速の手前まで)→ 失速で、平板の値へ滑らかに移る。抗力 = CD0 + k·CL²(失速後は平板の値へ)。
## 縦・横の微係数は、定数(線形)。マッハ数の影響は `F16Flight.evaluate` が、あとから掛ける(揚力・抗力のマッハ補正)。
## 値は諸元(`data/aircraft/<id>.json` の `aero_simple`)から。**根拠は機体ごとに `AIRCRAFT.md` に書く**(公表の諸元・性能からの推定は、根拠が弱い)。
## 符号の約束は `F16Aero` と同じ: 機首上げ = δh 負、右ロール = δa 負、右ヨー = δr 負。機体軸は x 前・y 右・z 下。
## `class_name` は付けない(`--script` の検査で認識されないため)。使う側は preload する。

## 既定値(F-4 級のジェット戦闘機の大雑把な値)。諸元の `aero_simple` が、同じ名前のキーで置き換える。
var wing_area := 49.2
var wing_span := 11.7
var mean_chord := 4.89
var xcg_ref := 0.35
var cl_alpha := 3.6                  # 1/rad(線形域)
var alpha_stall := 22.0              # 度(揚力が頭打ちになる迎角)
var cl0 := 0.0
var cd0 := 0.022
var k_induced := 0.15
var cd_flat := 1.3                   # 失速後(迎角 90°)の抗力係数(平板)
var cl_flat := 1.0                   # 失速後の揚力係数の振幅(CL = cl_flat · sin 2α)
var stall_width := 4.0               # 度(失速への移り変わりの幅)
var cm0 := 0.01
var cm_alpha := -0.2                 # 1/rad(負 = 静安定)
var cm_dh := -0.0131                 # 1/度(δh 正 = 後縁下げ = 頭下げ)
var cm_q := -4.0
var cz_q := -3.0
var cm_stall := -0.35                # 失速後の頭下げ(Cm += cm_stall · sin 2α · 重み)
var cy_beta := -0.9                  # 1/rad
var cl_beta := -0.10
var cn_beta := 0.10
var cl_p := -0.35
var cl_r := 0.10
var cn_p := -0.03
var cn_r := -0.25
var cy_r := 0.4
var cy_p := 0.0
var cl_da := -0.0022                 # 1/度
var cn_da := 0.0002
var cy_dr := 0.0020
var cn_dr := -0.0018
var cl_dr := 0.0002                  # 方向舵の力は重心より上 → 右への力(δr 正)は右ロール(Cl 正)
var beta_roll_off := 25.0            # 度(これを超える横滑りでは、横の係数を飽和させる)


## 諸元の `aero_simple`(Dictionary)で、同名の変数を置き換える。数値以外・知らないキーは無視する。
func apply(params: Dictionary) -> void:
	for key in params:
		var k := String(key)
		if k.begins_with("_"):
			continue
		if typeof(params[key]) in [TYPE_FLOAT, TYPE_INT] and typeof(get(k)) == TYPE_FLOAT:
			set(k, float(params[key]))


## 全係数を返す。引数と戻りは `F16Aero.coefficients` と同じ(dlef は使わない)。
func coefficients(alpha: float, beta: float, dh: float, da: float, dr: float, _dlef: float,
		p: float, q: float, r: float, v: float, xcg := 0.35) -> Dictionary:
	var vv := maxf(v, 1.0)
	var qh := q * mean_chord / (2.0 * vv)
	var ph := p * wing_span / (2.0 * vv)
	var rh := r * wing_span / (2.0 * vv)
	var a := deg_to_rad(alpha)
	var sa := sin(a)
	var ca := cos(a)
	# 失速への重み(0 = 付着、1 = 平板)。正負どちらの迎角でも
	var w := smoothstep(alpha_stall - stall_width, alpha_stall + stall_width, absf(alpha))
	var a_lin := deg_to_rad(clampf(alpha, -alpha_stall, alpha_stall))
	var cl_att := cl0 + cl_alpha * a_lin
	var cl_ps := cl_flat * sin(2.0 * a)
	var cl := lerpf(cl_att, cl_ps, w)
	var cd_att := cd0 + k_induced * cl_att * cl_att
	var cd_ps := cd0 + cd_flat * sa * sa
	var cd := lerpf(cd_att, cd_ps, w)
	var cx := cl * sa - cd * ca
	var cz := -cl * ca - cd * sa + qh * cz_q
	var cm := cm0 + cm_alpha * deg_to_rad(clampf(alpha, -alpha_stall, alpha_stall)) * (1.0 - w) + cm_stall * sin(2.0 * a) * w \
		+ cm_dh * dh + qh * cm_q + cz * (xcg_ref - xcg)
	var b := clampf(beta, -beta_roll_off, beta_roll_off)
	var bb := deg_to_rad(b)
	var cy := cy_beta * bb + cy_dr * dr + rh * cy_r + ph * cy_p
	var cn := cn_beta * bb + cn_da * da + cn_dr * dr + rh * cn_r + ph * cn_p - cy * (xcg_ref - xcg) * mean_chord / wing_span
	var cl_roll := cl_beta * bb + cl_da * da + cl_dr * dr + ph * cl_p + rh * cl_r
	return {"CX": cx, "CZ": cz, "Cm": cm, "CY": cy, "Cn": cn, "Cl": cl_roll}
