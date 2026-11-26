extends SceneTree
## JP: 進入パスのリング(`scripts/approach_rings.gd`。練習用)の確認(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/approach_rings_check.gd
##
## 1. 進入ごと(36・18・27。通常・反転)に、リングの数・間隔
## 2. 各リングの中心で、ILS の偏差(`ils_deviation`)が、横 0・グライドパス 0(= HUD の針が中央)
## 3. 向きは、進む向き(接地点側)。上向きの成分は小さい(3° の下り坂)

const AirportScript = preload("res://scripts/airport.gd")
const ApproachRings = preload("res://scripts/approach_rings.gd")

var _failed := 0


func _initialize() -> void:
	var physics = root.get_node("ColonyPhysics")
	for rev in [false, true]:
		var a = AirportScript.new()
		a.sector = 2
		a.angle_deg = 120.0
		a.axial_m = 6000.0
		a.reverse = rev
		for ap in a.ils_approaches():
			var label := "%s %s" % ["反転" if rev else "通常", ap["name"]]
			var rings: Array = ApproachRings.build(physics, ap)
			var expect_n := int(floor((ApproachRings.FAR_M - ApproachRings.NEAR_M) / ApproachRings.SPACING_M + 0.001)) + 1
			_expect("%s: リングの数 %d" % [label, expect_n], rings.size(), expect_n)
			var max_loc := 0.0
			var max_gs := 0.0
			var max_alt_err := 0.0
			for r in rings:
				var p: Vector3 = r["pos"]
				var dev: Dictionary = AirportScript.ils_deviation(ap, physics.angle_deg_at(p), p.x, physics.altitude_at(p))
				max_loc = maxf(max_loc, absf(float(dev["loc_deg"])))
				max_gs = maxf(max_gs, absf(float(dev["gs_deg"])))
				max_alt_err = maxf(max_alt_err, absf(float(dev["along"]) - float(r["along"])))
			print("  %s: 最大の横のずれ %.4f°・グライドパスのずれ %.4f°・距離の誤差 %.2f m" % [label, max_loc, max_gs, max_alt_err])
			_expect("%s: 横のずれ 0.05° 以下" % label, max_loc < 0.05, true)
			# 床に沿った距離でなく、半径方向の高さで決めるので、円周方向(27)では、わずかにずれる(0.7° の満点より十分小さい)
			_expect("%s: グライドパスのずれ 0.1° 以下" % label, max_gs < 0.1, true)
			_expect("%s: 距離の誤差 5 m 以下" % label, max_alt_err < 5.0, true)
			var r0: Dictionary = rings[0]
			var n: Vector3 = r0["normal"]
			var up: Vector3 = physics.up_at(r0["pos"] + n * ApproachRings.SPACING_M * 0.5)       # 円周方向(27)は、250 m で上向きが約 5° 変わるので、中間の点の上向きで測る
			_expect("%s: 向きは単位ベクトル" % label, absf(n.length() - 1.0) < 1e-4, true)
			_expect("%s: 向きは、下りの 3° 付近(上向き成分 約 -0.052 ±0.02。円周方向は、床が曲がるぶん、少しずれる)" % label, absf(n.dot(up) + sin(deg_to_rad(3.0))) < 0.02, true)
	print("進入リングのチェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)


func _expect(label: String, got, want) -> void:
	if got == want:
		print("  OK  ", label)
	else:
		_failed += 1
		print("  NG  ", label, "  実際: ", got, " 期待: ", want)
