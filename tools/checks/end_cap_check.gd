extends SceneTree
## JP: 円筒の両端の半球(`end_dome.gd`・`colony_shell.gd` の `_build_end_domes`)の検査(headless で動く。手元のデータは使わない)。
##
##   godot4 --headless --path . --script res://tools/checks/end_cap_check.gd
##
## 球の中心は (±15000, 0, 0)、半径 3000 m。色は高度(床からの高さ)で、〜1300 m 緑、1300〜2500 m 茶、2500 m 以上 灰。
## 描画と衝突が同じ面であること(三角形の重心で、`ground_altitude` と比べる)は、人工の山と陸の端で確かめる。

var ShellScript = null         # ColonyPhysics(Autoload)を使うので、preload でなく実行時に load する
var Dome = null
var Mountain = null

var _failed := 0
var _shell: Node3D
var _physics


func _initialize() -> void:
	ShellScript = load("res://scripts/colony_shell.gd")
	Dome = load("res://scripts/end_dome.gd")
	Mountain = load("res://scripts/end_mountain.gd")
	_shell = Node3D.new()
	_shell.set_script(ShellScript)
	root.add_child(_shell)


func _process(_delta: float) -> bool:
	_physics = root.get_node("ColonyPhysics")
	_check_plain()
	_check_floor()
	_check_shaped()
	print("端の半球チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)
	return true


func _expect(label: String, ok: bool, detail := "") -> void:
	if not ok:
		_failed += 1
	print("%s %s%s" % ["OK " if ok else "NG ", label, "" if ok else "  (%s)" % detail])


func _close(a: Color, b: Color) -> bool:
	return absf(a.r - b.r) < 0.01 and absf(a.g - b.g) < 0.01 and absf(a.b - b.b) < 0.01


func _check_plain() -> void:
	print("[両端の半球(陸なし)]")
	for side: float in [1.0, -1.0]:
		var node: MeshInstance3D = _shell.get_node_or_null("EndDomePlus" if side > 0.0 else "EndDomeMinus")
		_expect("半球がある(x %s の端)" % ("+" if side > 0.0 else "−"), node != null)
		if node == null:
			continue
		var arr := node.mesh.surface_get_arrays(0)
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var n: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
		var c: PackedColorArray = arr[Mesh.ARRAY_COLOR]
		var center := Vector3(side * 15000.0, 0.0, 0.0)
		var worst := 0.0
		var deepest := 0.0
		var bad_normal := 0
		var bad_color := 0
		for i in v.size():
			worst = maxf(worst, absf(v[i].distance_to(center) - 3000.0))
			deepest = maxf(deepest, v[i].x * side)
			if n[i].dot((center - v[i]).normalized()) < 0.95:
				bad_normal += 1
			var alt := 3000.0 - Vector2(v[i].y, v[i].z).length()
			for band: Array in [[0.0, 1290.0, Dome.FOREST_COLOR], [1310.0, 2490.0, Dome.ROCK_COLOR], [2510.0, 3000.0, Dome.STRUCTURE_COLOR]]:
				if alt > band[0] and alt < band[1] and not _close(c[i], band[2]):
					bad_color += 1
		_expect("頂点は、中心 (±15000, 0, 0)・半径 3000 m の球の上", worst < 0.01, "ずれ %.3f m" % worst)
		_expect("一番奥は |x| = 18000 m", absf(deepest - 18000.0) < 0.01, "%.1f" % deepest)
		_expect("法線は内側(球の中心)向き", bad_normal == 0, "%d 点" % bad_normal)
		_expect("色は高度で 緑(〜1300)・茶(〜2500)・灰", bad_color == 0, "%d 点" % bad_color)


func _check_floor() -> void:
	print("[地面の高さ]")
	_expect("円筒の範囲は 0", _physics.floor_altitude(0.0) == 0.0 and _physics.floor_altitude(-15000.0) == 0.0)
	var want := 3000.0 - sqrt(3000.0 * 3000.0 - 1500.0 * 1500.0)
	_expect("端から 1500 m 奥は、球面の高さ(%.0f m)" % want, absf(_physics.floor_altitude(16500.0) - want) < 0.1 and absf(_physics.floor_altitude(-16500.0) - want) < 0.1)
	var dome = Dome.new()
	dome.build(1.0)
	var worst := 0.0
	for dx: float in [0.0, 1.0, 300.0, 1500.0, 2400.0, 2900.0, 2990.0]:
		for angle: float in [0.0, 0.5, 33.3, 120.0, 359.7]:
			var r: float = 3000.0 - dome.ground_altitude(angle, 15000.0 + dx)
			worst = maxf(worst, absf(Vector2(dx, r).length() - 3000.0))      # 球の中心からの距離で比べる(急な所の、軸方向の誤差を拡げない)
	_expect("表の面は、凹凸の無い球面と一致する(球の中心からの距離)", worst < 1.5, "ずれ %.2f m" % worst)
	_expect("面より奥は、軸まで中身(3000 m)", dome.ground_altitude(10.0, 18100.0) == 3000.0)


## 人工の山(方位で高さが違う)と、陸の端の高さ(角度で違う)を貼った半球。
func _check_shaped() -> void:
	print("[山と陸の端を貼った半球]")
	var em = Mountain.new()
	em.n_phi = 360
	em.k = 0.3
	em.d_step = 10.0
	em.foot_radius = 7700.0
	em.n_d = 400
	var h := PackedFloat32Array()
	h.resize(em.n_phi * em.n_d)
	for i in em.n_phi:
		for j in em.n_d:
			var rho: float = float(j) * em.d_step / em.k
			h[i * em.n_d + j] = clampf(2500.0 * (1.0 - rho / 9000.0) * (1.0 + 0.15 * sin(deg_to_rad(float(i)) * 6.0) * clampf(rho / 2000.0, 0.0, 1.0)), 0.0, 2500.0)
	em.set_heights(h)
	var edge := func(angle: float) -> float: return 200.0 + 100.0 * sin(deg_to_rad(angle) * 3.0)
	var dome = Dome.new()
	dome.build(-1.0, edge, em)
	var k: float = Dome.mountain_scale(em)
	_expect("縮尺は (陸の端 − 灰色の縁) / 麓の半径(約 0.54)", absf(k - 0.547) < 0.01, "%.3f" % k)
	var worst := 0.0
	for angle: float in [0.0, 30.0, 90.0, 200.0, 310.0]:
		worst = maxf(worst, absf(dome.ground_altitude(angle, -15000.0) - edge.call(angle)))
	_expect("陸の端では、陸の端の高さにつながる", worst < 0.1, "ずれ %.2f m" % worst)
	# 灰色の中(軸から 500 m 以内)は、凹凸が無い
	var gray_x: float = -15000.0 - 3000.0 * cos(asin(100.0 / 3000.0))
	_expect("灰色の構造体の中は、球面のまま", absf(dome.ground_altitude(77.0, gray_x + 5.0) - Dome.smooth_altitude(gray_x + 5.0)) < 2.0, "%.1f / %.1f" % [dome.ground_altitude(77.0, gray_x + 5.0), Dome.smooth_altitude(gray_x + 5.0)])
	var bumps := 0.0
	for angle in 360:
		bumps = maxf(bumps, absf(dome.ground_altitude(float(angle), -16500.0) - Dome.smooth_altitude(-16500.0)))
	_expect("山の帯には凹凸がある", bumps > 30.0, "%.1f m" % bumps)
	# 描画と衝突: 三角形の重心で、衝突の高さと比べる
	var mesh: ArrayMesh = dome.build_mesh()
	var errors := PackedFloat32Array()
	for s in mesh.get_surface_count() - 1:                       # 最後の面(縁)は除く
		var arr := mesh.surface_get_arrays(s)
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		for t in range(0, idx.size(), 3 * 7):
			var p := (v[idx[t]] + v[idx[t + 1]] + v[idx[t + 2]]) / 3.0
			if absf(p.x) < 15000.5:
				continue
			errors.append(absf(dome.ground_altitude(_physics.angle_deg_at(p), p.x) - _physics.altitude_at(p)))
	errors.sort()
	var p99: float = errors[int(errors.size() * 0.99)]
	_expect("描画の面と衝突の高さが一致する(%d 点の 99%% が 1 m 以内)" % errors.size(), p99 < 1.0, "99%% = %.2f m、最大 %.2f m" % [p99, errors[errors.size() - 1]])
	print("   一致の実測: 中央値 %.3f m、99%% %.3f m、最大 %.2f m" % [errors[errors.size() / 2], p99, errors[errors.size() - 1]])
	# 点の位置で交点を選ぶ呼び方(ゲームが使う): 面の内側 3 m は空中、外側 3 m は地中
	var center := Vector3(-15000.0, 0.0, 0.0)
	var total := 0
	var wrong := 0
	for surface in mesh.get_surface_count() - 1:
		var arr := mesh.surface_get_arrays(surface)
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		for t in range(0, idx.size(), 3 * 7):
			var p := (v[idx[t]] + v[idx[t + 1]] + v[idx[t + 2]]) / 3.0
			var n := (v[idx[t + 1]] - v[idx[t]]).cross(v[idx[t + 2]] - v[idx[t]])
			if p.x > -15010.0 or n.length() < 1e-3:
				continue
			n = n.normalized() * (3.0 if n.dot(center - p) > 0.0 else -3.0)
			for q: Array in [[p + n, false], [p - n, true]]:
				var at: Vector3 = q[0]
				var alt: float = _physics.altitude_at(at)
				total += 1
				if (alt <= dome.ground_altitude(_physics.angle_deg_at(at), at.x, alt)) != q[1]:
					wrong += 1
	_expect("面の前後 3 m の空中・地中の判定が合う(%d 点の違いが 1%% 以内)" % total, total > 1000 and wrong < total * 0.01, "違い %d" % wrong)
	# 灰色の帯と山の帯の縁が一致する(輪のすき間が無い)
	var edges := []
	for surface in 2:
		var lo := INF
		var hi := 0.0
		for p: Vector3 in mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]:
			var r := Vector2(p.y, p.z).length()
			lo = minf(lo, r)
			hi = maxf(hi, r)
		edges.append([lo, hi])
	_expect("灰色の帯の外の縁と、山の帯の内の縁がつながる", absf(edges[1][1] - edges[0][0]) < 0.1, "%.1f / %.1f" % [edges[1][1], edges[0][0]])
