extends SceneTree
## JP: ILS 風の進入(HUD の中の模擬。`airport.gd` の `ils_approaches`・`ils_deviation`・`ils_in_capture`。空港 段階 3)の確認(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/ils_check.gd
##
## 1. 進入の一覧: 軸方向の 36・18、円周方向の 27 だけ(09 は無い)。反転した空港でも、番号と世界の向き(HUD の方位)が一致
## 2. 偏差: コース上・グライドパス上で 0。右へずれると横が正、高いと縦が正(36・18・27 のそれぞれ。反転でも)
## 3. 自動で選べる範囲: 範囲外・横・仰角・機首の方位
## (場面での自動の切り替え・I キーの手動は `f16_scene_check.gd`)

const AirportScript = preload("res://scripts/airport.gd")
const R := 3000.0

var _failed := 0


func _initialize() -> void:
	for rev in [false, true]:
		var a = _make(rev)
		var label := "反転" if rev else "通常"
		var aps: Array = a.ils_approaches()
		var names := []
		for ap in aps:
			names.append(ap["name"])
		names.sort()
		_expect("%s: 進入は 18・27・36 だけ(09 は無い)" % label, names, ["18", "27", "36"])
		for ap in aps:
			_expect("%s: %s の HUD の方位(コース)= 番号 × 10" % [label, ap["name"]], absf(fposmod(float(ap["heading"]) - float(ap["name"]) * 10.0 + 180.0, 360.0) - 180.0) < 1e-4 or (ap["name"] == "36" and ap["heading"] == 0.0), true)
		_check_geometry(a, label)
		_check_deviation(a, label)
	_check_capture()
	print("ILS チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)


func _make(rev: bool):
	var a = AirportScript.new()
	a.sector = 2
	a.angle_deg = 120.0
	a.axial_m = 6000.0
	a.reverse = rev
	return a


func _by_name(a, name: String) -> Dictionary:
	for ap in a.ils_approaches():
		if ap["name"] == name:
			return ap
	return {}


## 進入 ap の、接地点から along(m。手前)・横 lateral(m。コースの右が正)の位置の (角度, 軸方向)。
func _point(ap: Dictionary, along: float, lateral: float) -> Vector2:
	var d: Vector2 = ap["dir"]
	var dx: float = -along * d.x + lateral * (-d.y)
	var dy: float = -along * d.y + lateral * d.x
	return Vector2(float(ap["td_angle"]) + rad_to_deg(dy / R), float(ap["td_axial"]) + dx)


func _check_geometry(a, label: String) -> void:
	# 世界の向き: 36 = +x、18 = −x、27 = アンチスピンワード(角度が減る向き)
	var d36: Vector2 = _by_name(a, "36")["dir"]
	var d18: Vector2 = _by_name(a, "18")["dir"]
	var d27: Vector2 = _by_name(a, "27")["dir"]
	_expect("%s: 36 は +x 向き、18 は −x 向き、27 はアンチスピンワード向き" % label, [d36, d18, d27], [Vector2(1, 0), Vector2(-1, 0), Vector2(0, -1)])
	# 接地点は、進入側の端から 300 m 内側(局所座標)
	for name in ["36", "18", "27"]:
		var ap := _by_name(a, name)
		var st: Vector2 = a.to_local(ap["td_angle"], ap["td_axial"])
		var end_dist: float = (1500.0 - absf(st.x)) if ap["kind"] == "axial" else (1250.0 - absf(st.y))
		_expect("%s: %s の接地点は、進入側の端から 300 m 内側" % [label, name], absf(end_dist - 300.0) < 1.0 or absf(end_dist - 300.0) < 2.0, true)
		# 接地点は、進入側の端(手前)にある: 進んでくる向きの手前側に、滑走路の残りが 長い側がある
		var ahead: Vector2 = _point(ap, -1000.0, 0.0)               # 接地点から 1 km 先(滑走路の上)
		_expect("%s: %s の 1 km 先は、滑走路の上(敷地の中)" % [label, name], a.contains(ahead.x, ahead.y), true)


func _check_deviation(a, label: String) -> void:
	for name in ["36", "18", "27"]:
		var ap := _by_name(a, name)
		var along := 3000.0
		var alt := along * tan(deg_to_rad(3.0))
		var p0 := _point(ap, along, 0.0)
		var dev0: Dictionary = AirportScript.ils_deviation(ap, p0.x, p0.y, alt)
		_expect("%s: %s コース上・グライドパス上: 横 ≈ 0・縦 ≈ 0・距離 3000 m" % [label, name], absf(float(dev0["loc_deg"])) < 0.02 and absf(float(dev0["gs_deg"])) < 0.02 and absf(float(dev0["along"]) - 3000.0) < 2.0, true)
		var pr := _point(ap, along, 200.0)                          # コースの右へ 200 m
		var devr: Dictionary = AirportScript.ils_deviation(ap, pr.x, pr.y, alt)
		_expect("%s: %s 右へずれると、横が正(約 3.8°)" % [label, name], float(devr["loc_deg"]) > 3.0 and float(devr["loc_deg"]) < 4.5, true)
		var pl := _point(ap, along, -200.0)
		_expect("%s: %s 左へずれると、横が負" % [label, name], float(AirportScript.ils_deviation(ap, pl.x, pl.y, alt)["loc_deg"]) < -3.0, true)
		_expect("%s: %s 高いと縦が正、低いと負" % [label, name], float(AirportScript.ils_deviation(ap, p0.x, p0.y, alt + 40.0)["gs_deg"]) > 0.5 and float(AirportScript.ils_deviation(ap, p0.x, p0.y, alt - 40.0)["gs_deg"]) < -0.5, true)
	# 右の向きの確認(HUD の方位で): 36(000)の右 = スピンワード(角度が増える)、27(270)の右 = +x
	var ap36 := _by_name(a, "36")
	var p36 := _point(ap36, 3000.0, 100.0)
	_expect("%s: 36 の右は、スピンワード側(角度が増える)" % label, p36.x > float(ap36["td_angle"]), true)
	var ap27 := _by_name(a, "27")
	var p27 := _point(ap27, 3000.0, 100.0)
	_expect("%s: 27 の右は、+x 側(北向きの右 = 西向きの右は北)" % label, p27.y > float(ap27["td_axial"]), true)


func _check_capture() -> void:
	print("\n[自動で選べる範囲]")
	var a = _make(false)
	var ap := _by_name(a, "36")
	var p := _point(ap, 3000.0, 0.0)
	var alt := 3000.0 * tan(deg_to_rad(3.0))
	var dev: Dictionary = AirportScript.ils_deviation(ap, p.x, p.y, alt)
	_expect("コース上・方位 000: 範囲内", AirportScript.ils_in_capture(ap, dev, 0.0), true)
	_expect("機首の方位が 30° ずれていても範囲内、60° ずれると範囲外", [AirportScript.ils_in_capture(ap, dev, 30.0), AirportScript.ils_in_capture(ap, dev, 60.0)], [true, false])
	_expect("逆向き(180)は範囲外", AirportScript.ils_in_capture(ap, dev, 180.0), false)
	var far := _point(ap, 13000.0, 0.0)
	_expect("13 km 先は範囲外(軸方向の範囲 12 km)", AirportScript.ils_in_capture(ap, AirportScript.ils_deviation(ap, far.x, far.y, 600.0), 0.0), false)
	var near := _point(ap, 300.0, 0.0)
	_expect("接地点の手前 300 m(500 m 未満)は範囲外", AirportScript.ils_in_capture(ap, AirportScript.ils_deviation(ap, near.x, near.y, 20.0), 0.0), false)
	var side := _point(ap, 3000.0, 1500.0)
	_expect("横のずれ角が 20° を超えると範囲外(1500 m ÷ 3000 m = 26.6°)", AirportScript.ils_in_capture(ap, AirportScript.ils_deviation(ap, side.x, side.y, alt), 0.0), false)
	_expect("仰角が 10° を超えると範囲外(高すぎる)", AirportScript.ils_in_capture(ap, AirportScript.ils_deviation(ap, p.x, p.y, 3000.0 * tan(deg_to_rad(12.0))), 0.0), false)
	var ap27 := _by_name(a, "27")
	var p27 := _point(ap27, 5000.0, 0.0)
	_expect("円周方向 27: 5 km 先は範囲内(円周の範囲 6 km)、7 km 先は範囲外", [AirportScript.ils_in_capture(ap27, AirportScript.ils_deviation(ap27, p27.x, p27.y, 5000.0 * tan(deg_to_rad(3.0))), 270.0), AirportScript.ils_in_capture(ap27, AirportScript.ils_deviation(ap27, _point(ap27, 7000.0, 0.0).x, _point(ap27, 7000.0, 0.0).y, 300.0), 270.0)], [true, false])


func _expect(label: String, got, want) -> void:
	var ok: bool = got == want
	if not ok:
		_failed += 1
	print("%s %s%s" % ["OK " if ok else "NG ", label, "" if ok else "  (got %s, want %s)" % [str(got), str(want)]])
