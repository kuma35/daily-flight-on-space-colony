extends SceneTree
## JP: 見える地面(メッシュ)と衝突の地面(10 m の表の双一次補間)のずれを、terrain_step ごとに数値で出す(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/terrain_mismatch.gd -- [標本数 既定 200000] [地形のフォルダ名 既定 okutama]
##
## 方法: 被覆のある範囲(利用者の user://terrain/okutama)から、角度・軸方向を一様乱数(固定の種)で選ぶ。各点で、
## 中心軸からの放射方向の線(衝突は、この線の上の高度で判定する)が、メッシュの三角形と交わる高度(見える地面)を求め、
## `field.ground_altitude()`(衝突の地面)との差を取る。差 = 見える地面 − 衝突の地面(m)。
##   差 > 0: 見える地面が高い(見える地面の中へ入っても、墜落しない)
##   差 < 0: 衝突の地面が高い(見える地面の上で、墜落する)
## 「内部」= 標本点の周り(±1 セル)がすべて被覆で、切り抜き・水・端でない所。「縁」= それ以外(被覆の境の崖など)。
## 結果は標準出力。表の整合の検査ではないので、NG にはならない(測るだけ)。

const Field = preload("res://scripts/terrain_field.gd")
var TMesh = null            # ColonyPhysics(Autoload)を使うので、preload でなく実行時に load する
const STEPS := [1, 2, 3, 4]
const SEED := 20261104


func _initialize() -> void:
	TMesh = load("res://scripts/terrain_mesh.gd")
	var n := 200000
	var name := "okutama"
	for a in OS.get_cmdline_user_args():
		if a.is_valid_int():
			n = int(a)
		else:
			name = a
	var field = Field.new()
	if not field.load("user://terrain/%s" % name):
		print("利用者の地形のデータが無いので、飛ばす")
		quit()
		return
	var physics: Node = root.get_node("ColonyPhysics")
	var pts := _sample_points(field, n)
	print("地形: %s。標本 %d 点(内部 %d / 縁 %d)。差 = 見える地面 − 衝突の地面(m)" % [name, pts.size(), _count(pts, true), _count(pts, false)])
	for step in STEPS:
		var t0 := Time.get_ticks_msec()
		var mesh: ArrayMesh = TMesh.build(field, step, func(_d: float, _a: float) -> Color: return Color.WHITE)
		var arrays := mesh.surface_get_arrays(0)
		var diffs_in := PackedFloat32Array()
		var diffs_edge := PackedFloat32Array()
		_measure(field, step, arrays[ArrayMesh.ARRAY_VERTEX], pts, physics, diffs_in, diffs_edge)
		print("\n== terrain_step = %d(頂点 %d、%.1f 秒)" % [step, (arrays[ArrayMesh.ARRAY_VERTEX] as PackedVector3Array).size(), (Time.get_ticks_msec() - t0) / 1000.0])
		_report("内部", diffs_in)
		_report("縁  ", diffs_edge)
	quit()


## 標本点: [相対の角度 0〜60°, 軸方向 m, 内部か]。被覆のある点だけ。
func _sample_points(field, n: int) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	var out := []
	var tries := 0
	while out.size() < n and tries < n * 20:
		tries += 1
		var rel := rng.randf_range(0.0, field.sector_degrees)
		var axial := rng.randf_range(-field.length_m * 0.5, field.length_m * 0.5)
		var f: int = field.flags_at(field.center_deg() + rel - field.sector_degrees * 0.5, axial)
		if f & Field.FLAG_COVERED == 0:
			continue
		out.append([rel, axial, _is_interior(field, rel, axial)])
	return out


## 周り(±1 セル。角度は 0.19° ≈ 10 m、軸方向 10 m)がすべて被覆で、切り抜き・水でない。
func _is_interior(field, rel: float, axial: float) -> bool:
	var dd: float = field.sector_degrees / float(field.angle_cells)
	var da: float = field.length_m / float(field.axial_cells)
	for i in [-1, 0, 1]:
		for j in [-1, 0, 1]:
			var r: float = rel + float(i) * dd
			var a: float = axial + float(j) * da
			if r <= 0.0 or r >= field.sector_degrees or absf(a) >= field.length_m * 0.5:
				return false
			var f: int = field.flags_at(field.center_deg() + r - field.sector_degrees * 0.5, a)
			if f & Field.FLAG_COVERED == 0 or f & (Field.FLAG_CUT | Field.FLAG_LAKE | Field.FLAG_RIVER) != 0:
				return false
	return true


func _count(pts: Array, interior: bool) -> int:
	var c := 0
	for p in pts:
		if p[2] == interior:
			c += 1
	return c


## 位置 pos (0〜span)を含むノードの区間の番号(0 起点。区間 k = ノード k と k + 1 の間)。
func _segment(pos_arr: PackedFloat32Array, pos: float) -> int:
	var lo := 0
	var hi := pos_arr.size() - 1
	while hi - lo > 1:
		var mid := (lo + hi) / 2
		if pos_arr[mid] <= pos:
			lo = mid
		else:
			hi = mid
	return lo


func _measure(field, step: int, vertices: PackedVector3Array, pts: Array, physics: Node, out_in: PackedFloat32Array, out_edge: PackedFloat32Array) -> void:
	var ax: Array = TMesh._nodes(field.axial_cells, field.length_m, step, TMesh._seam_cells(field))
	var an: Array = TMesh._nodes(field.angle_cells, field.sector_degrees, step)
	var ap: PackedFloat32Array = ax[1]
	var cp: PackedFloat32Array = an[1]
	var n_ax := ap.size()
	var radius: float = physics.RADIUS
	for p in pts:
		var rel: float = p[0]
		var axial: float = p[1]
		var b := _segment(ap, axial + field.length_m * 0.5)
		var a := _segment(cp, rel)
		var v0 := a * n_ax + b
		var tri := [[v0, v0 + 1, v0 + n_ax], [v0 + 1, v0 + n_ax + 1, v0 + n_ax]]
		var ang := deg_to_rad(field.center_deg() + rel - field.sector_degrees * 0.5)
		var dir := Vector3(0.0, -sin(ang), -cos(ang))
		var origin := Vector3(axial, 0.0, 0.0)
		var hit_alt := NAN
		for t in tri:
			var hit = Geometry3D.ray_intersects_triangle(origin, dir, vertices[t[0]], vertices[t[1]], vertices[t[2]])
			if hit != null:
				hit_alt = radius - (hit as Vector3 - origin).length()
				break
		if is_nan(hit_alt):
			# 三角形の辺の上で、両方を外れる丸めの誤差。両面を試す
			for t in tri:
				var hit2 = Geometry3D.ray_intersects_triangle(origin, dir, vertices[t[0]], vertices[t[2]], vertices[t[1]])
				if hit2 != null:
					hit_alt = radius - (hit2 as Vector3 - origin).length()
					break
		if is_nan(hit_alt):
			continue
		var d: float = hit_alt - field.ground_altitude(field.center_deg() + rel - field.sector_degrees * 0.5, axial)
		if p[2]:
			out_in.append(d)
		else:
			out_edge.append(d)


func _report(label: String, d: PackedFloat32Array) -> void:
	if d.is_empty():
		print("%s: 標本なし" % label)
		return
	var s := d.duplicate()
	s.sort()
	var n := s.size()
	var a := PackedFloat32Array()
	for v in d:
		a.append(absf(v))
	a.sort()
	var over2 := 0
	var over5 := 0
	var pos := 0
	var sum := 0.0
	for v in d:
		sum += v
		if absf(v) > 2.0:
			over2 += 1
		if absf(v) > 5.0:
			over5 += 1
		if v > 0.0:
			pos += 1
	print("%s: n=%d 平均 %+.2f m | |差| 中央 %.2f / p90 %.2f / p99 %.2f / p99.9 %.2f / 最大 %.1f | 最小 %+.1f 最大 %+.1f | |差|>2 m %.1f%% |差|>5 m %.1f%% | 見える地面が高い %.0f%%" % [
		label, n, sum / n, a[n / 2], a[int(n * 0.9)], a[int(n * 0.99)], a[int(n * 0.999)], a[n - 1], s[0], s[n - 1],
		100.0 * over2 / n, 100.0 * over5 / n, 100.0 * pos / n])
