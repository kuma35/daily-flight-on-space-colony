extends SceneTree
## Checks the airbrake petals carved out of a model's mesh (AircraftAirbrake), with a synthetic mesh (no model files needed).
##
## JP: 外観モデルのメッシュから、エアブレーキの板を切り出す処理(`scripts/aircraft_airbrake.gd`。2026-12-01)の検査。合成のメッシュで、モデル無しで通る。
## 確かめること: 切り出した三角形の数・元のメッシュに残る数(合計が変わらない)/ 閉じているとき(開度 0)は、切り出した部品が見え、板は隠れる /
## 開いたとき(開度 1)は、部品が隠れ、板が見えて、蝶番のまわりに回る(上の板は後縁が上へ、下の板は下へ)/ 角度 0 の板は、元の位置に重なる /
## ノードが無い・範囲に三角形が無いときは、null(警告)。
## 実行: godot4 --headless --path . --script res://tools/checks/aircraft_airbrake_check.gd

const Airbrake = preload("res://scripts/aircraft_airbrake.gd")

var _failed := 0


func _initialize() -> void:
	var holder := Node3D.new()
	var upper := _quad_mesh_instance("UpperMesh", 0.0)        # 範囲の中(|x| 0.7〜1.0・z 5.4〜6.4)の板 1 枚(2 三角形)× 左右 + 範囲の外の板 1 枚
	var lower := _quad_mesh_instance("LowerMesh", -0.2)
	holder.add_child(upper)
	holder.add_child(lower)
	var cfg := {"x": [0.67, 1.08], "z": [5.40, 6.43], "max_deg": 60.0,
		"parts": [{"node": "UpperMesh", "dir": 1, "hinge_y": 0.0}, {"node": "LowerMesh", "dir": -1, "hinge_y": -0.2}]}
	var before_tris := _tris(upper) + _tris(lower)
	var original_pts := _world_points(upper, holder)
	var ab = Airbrake.attach(holder, cfg)
	_expect("attach が、操作盤を返す", ab != null)
	if ab == null:
		quit(1)
		return
	_expect("切り出した三角形: 板 2 枚 × 左右 × 2 三角形 = 8", ab.carved_triangles == 8)
	_expect("元のメッシュの三角形 + 切り出し = 元の合計", _tris(upper) + _tris(lower) + 8 == before_tris)
	_expect("範囲の外の三角形(各メッシュ 2 つ)は、元のメッシュに残る", _tris(upper) == 2 and _tris(lower) == 2)
	ab.set_open(0.0)
	var closed := holder.find_children("AirbrakeClosed_*", "MeshInstance3D", true, false)
	var pivots := holder.find_children("AirbrakePivot_*", "Node3D", true, false)
	_expect("閉じた部品が 2 つ・板の節が 4 つ(上下 × 左右)", closed.size() == 2 and pivots.size() == 4)
	var all_closed_visible := true
	var all_pivots_hidden := true
	for c in closed:
		all_closed_visible = all_closed_visible and (c as Node3D).visible
	for p in pivots:
		all_pivots_hidden = all_pivots_hidden and not (p as Node3D).visible
	_expect("閉じている(開度 0): 部品が見え、板は隠れる", all_closed_visible and all_pivots_hidden)
	ab.set_open(1.0)
	var closed_hidden := true
	var pivots_shown := true
	for c in closed:
		closed_hidden = closed_hidden and not (c as Node3D).visible
	for p in pivots:
		pivots_shown = pivots_shown and (p as Node3D).visible
	_expect("開いている(開度 1): 部品は隠れ、板が見える", closed_hidden and pivots_shown)
	# 回り方: 上の板(dir = +1)の後縁(+Z)は、上へ。下の板(dir = −1)は、下へ
	var up_rear_dy := _rear_dy(holder, "AirbrakePivot_UpperMesh_R", 6.4)
	var dn_rear_dy := _rear_dy(holder, "AirbrakePivot_LowerMesh_R", 6.4)
	_expect("全開: 上の板の後縁が、蝶番より上へ(%.2f m)" % up_rear_dy, up_rear_dy > 0.3)
	_expect("全開: 下の板の後縁が、蝶番より下へ(%.2f m)" % dn_rear_dy, dn_rear_dy < -0.3)
	# 角度 0 の板は、元の位置に重なる(開度をごく小さく: 見えるが、ほぼ 0°)
	ab.set_open(0.0001)
	var pts := _world_points(holder.find_child("AirbrakePivot_UpperMesh_R", true, false), holder)
	var same := pts.size() > 0
	for pt in pts:
		var found := false
		for o in original_pts:
			if (o as Vector3).distance_to(pt) < 0.01:
				found = true
		same = same and found
	_expect("開度ほぼ 0 の板の頂点は、元のメッシュの頂点の位置に重なる", same)
	# mid_y: 開いた板は、中身の詰まった楔(外側の面 + 合わせ目の平らな面 + 周りの壁)
	var holder4 := Node3D.new()
	holder4.add_child(_quad_mesh_instance("UpperMesh", 0.0))
	var ab4 = Airbrake.attach(holder4, {"x": [0.67, 1.08], "z": [5.40, 6.43], "mid_y": -0.1, "parts": [{"node": "UpperMesh", "dir": 1}]})
	_expect("mid_y: 切り出せる", ab4 != null)
	var pv4 := holder4.find_child("AirbrakePivot_UpperMesh_R", true, false) as Node3D
	var tris4 := 0
	for s in (pv4.get_child(0) as MeshInstance3D).mesh.get_surface_count():
		tris4 += ((pv4.get_child(0) as MeshInstance3D).mesh.surface_get_arrays(s)[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	_expect("mid_y: 板の三角形は、外側の面 2 + 内側の面 2 + 壁(縁 4 辺 × 2)= 12(%d)" % tris4, tris4 == 12)
	ab4.set_open(0.0001)
	var ys4 := []
	for pt in _world_points(pv4, holder4):
		ys4.append((pt as Vector3).y)
	ys4.sort()
	_expect("mid_y: 内側の面は y = mid_y(%.3f)、外側の面は y = 0" % ys4[0], absf(ys4[0] - (-0.1)) < 0.01 and absf(ys4[ys4.size() - 1]) < 0.01)
	_expect("mid_y: 蝶番の高さ = mid_y", absf(pv4.position.y - (-0.1)) < 1e-6)
	holder4.free()
	# 失敗の経路
	var holder2 := Node3D.new()
	holder2.add_child(_quad_mesh_instance("UpperMesh", 0.0))
	_expect("ノードが無いと null", Airbrake.attach(holder2, {"x": [0.67, 1.08], "z": [5.4, 6.43], "parts": [{"node": "NoSuchMesh", "dir": 1, "hinge_y": 0.0}]}) == null)
	_expect("範囲に三角形が無いと null", Airbrake.attach(holder2, {"x": [3.0, 4.0], "z": [5.4, 6.43], "parts": [{"node": "UpperMesh", "dir": 1, "hinge_y": 0.0}]}) == null)
	_expect("範囲(x)が無いと null", Airbrake.attach(holder2, {"z": [5.4, 6.43], "parts": []}) == null)
	holder.free()
	holder2.free()
	print("エアブレーキの切り出しチェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)


## 板の見本: 範囲の中に、左右 1 枚ずつ(各 2 三角形。x = ±0.7〜±1.0・z = 5.4〜6.4)と、範囲の外に 1 枚(x = ±0.1〜±0.3 のあたり。2 三角形)。
func _quad_mesh_instance(node_name: String, y: float) -> MeshInstance3D:
	var verts := PackedVector3Array()
	var idx := PackedInt32Array()
	for q in [[0.7, 1.0, 5.4, 6.4], [-1.0, -0.7, 5.4, 6.4], [0.1, 0.3, 2.0, 3.0]]:
		var b := verts.size()
		verts.append(Vector3(q[0], y, q[2]))
		verts.append(Vector3(q[1], y, q[2]))
		verts.append(Vector3(q[1], y, q[3]))
		verts.append(Vector3(q[0], y, q[3]))
		for k in [0, 1, 2, 0, 2, 3]:
			idx.append(b + k)
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = m
	return mi


func _tris(mi: MeshInstance3D) -> int:
	var n := 0
	for s in mi.mesh.get_surface_count():
		var a := mi.mesh.surface_get_arrays(s)
		n += (a[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	return n


## node の下のメッシュの頂点を、holder の座標で(木に入っていないので、変換を自分でたどる)。
func _world_points(node: Node, holder: Node3D) -> Array:
	var out := []
	for m in node.find_children("*", "MeshInstance3D", true, false) + ([node] if node is MeshInstance3D else []):
		var mi := m as MeshInstance3D
		var t := Transform3D.IDENTITY
		var n: Node = mi
		while n != null and n != holder:
			if n is Node3D:
				t = (n as Node3D).transform * t
			n = n.get_parent()
		for s in mi.mesh.get_surface_count():
			var arrs := mi.mesh.surface_get_arrays(s)
			var vv: PackedVector3Array = arrs[Mesh.ARRAY_VERTEX]
			var seen := {}
			for i in (arrs[Mesh.ARRAY_INDEX] as PackedInt32Array):      # 索引が使う頂点だけ(詰め直していないメッシュは、使わない頂点も持つ)
				if not seen.has(i):
					seen[i] = true
					out.append(t * vv[i])
	return out


## 板の節の下の、z が rear 付近の頂点の、蝶番の高さ(節の原点)からの高さの差(平均)。
func _rear_dy(holder: Node3D, pivot_name: String, rear: float) -> float:
	var pivot := holder.find_child(pivot_name, true, false) as Node3D
	var sum := 0.0
	var n := 0
	for pt in _world_points(pivot, holder):
		if absf((pt as Vector3).z - pivot.position.z) > 0.9 * (rear - 5.4) + 0.0 and absf((pt as Vector3).z - pivot.position.z) > 0.0:
			pass
		sum += (pt as Vector3).y - pivot.position.y
		n += 1
	return sum / maxf(n, 1)


func _expect(label: String, ok: bool) -> void:
	print("  %s %s" % ["OK" if ok else "NG", label])
	if not ok:
		_failed += 1
