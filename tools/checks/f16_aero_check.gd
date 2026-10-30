extends SceneTree
## JP: F16Aero(NASA TP-1538 の数表から組み立てる空力係数)が、物理的に妥当かを確かめる(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/f16_aero_check.gd
##
## データは文字認識による抽出(未検証)なので、ここで「揚力が迎角とともに増える」「釣り合う迎角が妥当」など、
## 物理から見て明らかにおかしくないことだけを確かめる。数値の正しさそのものの保証ではない。

const Aero = preload("res://scripts/f16_aero.gd")

var _failed := 0
var aero


func _initialize() -> void:
	aero = Aero.new()
	_expect("データを読み込めた", aero.loaded, true)

	# 迎角ごとの揚力係数(CL = -CZ cosα + CX sinα の近似。ここでは -CZ で見る)
	print("迎角に対する係数(β=0、舵面なし、前縁フラップなし、V=150 m/s)")
	print("   α      CX       CZ       Cm")
	var cz_prev := 0.0
	var monotone := true
	for a in [-10, -5, 0, 5, 10, 15, 20]:
		var c = aero.coefficients(a, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 150.0)
		print("  %3d  %+7.4f  %+7.4f  %+7.4f" % [a, c["CX"], c["CZ"], c["Cm"]])
		if a > -10 and c["CZ"] > cz_prev - 1e-6:
			monotone = false
		cz_prev = c["CZ"]
	_expect("迎角 −10〜20° で、-CZ(揚力)が単調に増える", monotone, true)

	var c0 = aero.coefficients(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 150.0)
	var c1 = aero.coefficients(1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 150.0)
	var cl_alpha: float = (-c1["CZ"] + c0["CZ"]) / deg_to_rad(1.0)
	print("  揚力傾斜 dCL/dα(α=0〜1°)= %.2f /rad" % cl_alpha)
	_expect("揚力傾斜が 2〜6 /rad の範囲", cl_alpha > 2.0 and cl_alpha < 6.0, true)

	# 縦の静安定: 緩和静安定の機体なので、釣り合い付近(α=5〜10°)で dCm/dα は正(不安定)
	var cm5: float = aero.coefficients(5.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 150.0)["Cm"]
	var cm10: float = aero.coefficients(10.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 150.0)["Cm"]
	print("  dCm/dα(α=5〜10°)= %+.4f /度" % ((cm10 - cm5) / 5.0))
	_expect("縦に不安定(dCm/dα > 0): 緩和静安定", cm10 > cm5, true)

	# 水平尾翼: 後縁を上げる(δh < 0)と機首上げ(Cm 正)
	var cm_dh0: float = aero.coefficients(5.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 150.0)["Cm"]
	var cm_dhn: float = aero.coefficients(5.0, 0.0, -10.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 150.0)["Cm"]
	var cm_dhp: float = aero.coefficients(5.0, 0.0, 10.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 150.0)["Cm"]
	print("  Cm(α=5°): δh=-10 → %+.4f / 0 → %+.4f / +10 → %+.4f" % [cm_dhn, cm_dh0, cm_dhp])
	_expect("δh が負(後縁上げ)で機首上げ方向(Cm が増える)", cm_dhn > cm_dh0 and cm_dh0 > cm_dhp, true)

	# 横滑り: 右へ滑る(β > 0)と、機首を風上へ戻す(Cn > 0)、右翼が上がる方向(Cl < 0 = 上反角効果)
	var cs = aero.coefficients(5.0, 5.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 150.0)
	print("  β=+5°(α=5°): CY=%+.4f  Cn=%+.4f  Cl=%+.4f" % [cs["CY"], cs["Cn"], cs["Cl"]])
	_expect("方向安定: β>0 で Cn>0", cs["Cn"] > 0.0, true)
	_expect("横力: β>0 で CY<0", cs["CY"] < 0.0, true)
	_expect("上反角効果: β>0 で Cl<0", cs["Cl"] < 0.0, true)

	# 舵面の向き(これでコントローラの符号を決める)
	var base = aero.coefficients(5.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 150.0)
	var ail = aero.coefficients(5.0, 0.0, 0.0, 10.0, 0.0, 0.0, 0.0, 0.0, 0.0, 150.0)
	var rud = aero.coefficients(5.0, 0.0, 0.0, 0.0, 10.0, 0.0, 0.0, 0.0, 0.0, 150.0)
	print("  δa=+10°: ΔCl=%+.5f ΔCn=%+.5f   δr=+10°: ΔCl=%+.5f ΔCn=%+.5f" % [
		ail["Cl"] - base["Cl"], ail["Cn"] - base["Cn"], rud["Cl"] - base["Cl"], rud["Cn"] - base["Cn"]])
	print("  → 右ロール(Cl>0)は δa %s 、右ヨー(Cn>0)は δr %s" % [
		"正" if ail["Cl"] - base["Cl"] > 0.0 else "負", "正" if rud["Cn"] - base["Cn"] > 0.0 else "負"])

	# 前縁フラップ(絶対値の表の差)
	var lef_off = aero.coefficients(20.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 150.0)
	var lef_on = aero.coefficients(20.0, 0.0, 0.0, 0.0, 0.0, 25.0, 0.0, 0.0, 0.0, 150.0)
	print("  α=20°: 前縁フラップ 0° → CX %+.4f CZ %+.4f / 25° → CX %+.4f CZ %+.4f" % [
		lef_off["CX"], lef_off["CZ"], lef_on["CX"], lef_on["CZ"]])

	# 数値の健全性: 範囲全体で NaN・極端な値がないか
	var worst := 0.0
	var nan_found := false
	for a in range(-20, 91, 5):
		for b in range(-30, 31, 5):
			for dh in [-25.0, 0.0, 25.0]:
				var c = aero.coefficients(a, b, dh, 10.0, 10.0, 12.0, 0.1, 0.1, 0.1, 150.0)
				for k in c:
					if is_nan(c[k]) or is_inf(c[k]):
						nan_found = true
					worst = maxf(worst, absf(c[k]))
	_expect("NaN・無限大が出ない", nan_found, false)
	print("  全範囲での係数の最大の絶対値 = %.3f" % worst)
	_expect("係数の絶対値が 4 を超えない", worst < 4.0, true)

	print("F16Aero チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)


func _expect(label: String, actual: Variant, expected: Variant) -> void:
	var ok: bool = actual == expected
	if not ok:
		_failed += 1
	print("  %s %s" % ["OK" if ok else "NG", label])
