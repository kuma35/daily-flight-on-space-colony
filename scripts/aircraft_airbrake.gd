extends RefCounted
## Airbrake petals carved out of the model's own meshes (closed = the original picture, open = animated petals).
##
## JP: エアブレーキの板を、外観モデルの三角形から切り出して部品にする(2026-12-01。user 指示)。
## - 閉じているとき: 切り出した部品(元のモデルの絵のまま。位置も形も変わらない)を見せる。
## - 開いているとき: その部品を隠し、同じ形の板(上の板・下の板。左右)を、蝶番(板の前縁)のまわりに回して見せる。元の板は、中心に残らない。
## モデル固有の値(メッシュのノード名・切り出す範囲・蝶番の高さ)は、コードに書かず、モデルのフォルダの `rig.json` の `airbrake` に置く。
## 座標は、モデルを全長に合わせて中心へ置いたあとの座標(機首 −Z・上 +Y・右 +X。`AircraftVisual.create_rigged` が返す節の座標)。
##
##   "airbrake": {
##     "x": [0.67, 1.08],             板の、中心線からの横の範囲(m。|x|。左右の両方)
##     "z": [5.40, 6.43],             板の前後の範囲(m。+Z = 後ろ)。前縁(= 蝶番)が z[0]
##     "max_deg": 60,                 全開の角度(度)
##     "mid_y": -0.715,               (任意)上下の板の合わせ目の高さ(m)。あれば、開く板を「中身の詰まった楔」にする: 板の外側の面(元の絵)と、合わせ目の平らな面(内側)、周りの壁で閉じた立体にして、合わせ目の前縁を蝶番に回す。楔の角度は、閉じているときの半分。無ければ、薄い板のまま
##     "parts": [                     板を持つメッシュのノード名。dir = +1 は後縁が上へ開く板、−1 は下へ開く板。hinge_y = 蝶番の高さ(m)
##       {"node": "Object_26", "dir": 1, "hinge_y": -0.593,
##       {"node": "Object_24", "dir": -1, "hinge_y": -0.802}
##     ]
##   }
## 切り出しは、三角形の重心が範囲に入るかで決める(板の縁がメッシュの辺に沿っていれば、きれいに切れる)。モデルのメッシュは、残りの三角形だけに差し替える。
## 範囲の中に三角形が 1 つも無い・ノードが無いときは、警告して、何もしない(`attach` が null を返す。呼び出し側は、コードで足す板に戻す)。
## `class_name` は付けない(`--script` の検査で認識されないため)。使う側は preload する。

var _closed: Array[MeshInstance3D] = []          # 閉じているときだけ見える部品(元の位置・形)
var _petals: Array = []                          # [{pivot: Node3D, dir: float}]
var _max_deg := 60.0
var warnings: PackedStringArray = []
## 切り出した三角形の数(検査用)。
var carved_triangles := 0


## holder(AircraftVisual が作った節。木に入る前でもよい)から、cfg の範囲の三角形を切り出す。切り出せたら、操作盤(AircraftAirbrake)を返す。無ければ null。
static func attach(holder: Node3D, cfg: Dictionary):
	var inst = new()
	inst._max_deg = _num(cfg.get("max_deg", 60.0), 60.0)
	var xr: Array = _range(cfg.get("x", null))
	var zr: Array = _range(cfg.get("z", null))
	if xr.is_empty() or zr.is_empty():
		inst.warnings.append("airbrake: x と z の範囲が要る")
		return null
	var hinge_z: float = zr[0]
	var parts = cfg.get("parts", [])
	if typeof(parts) != TYPE_ARRAY:
		inst.warnings.append("airbrake: parts が配列でない")
		return null
	for p in parts:
		if typeof(p) != TYPE_DICTIONARY:
			inst.warnings.append("airbrake: parts の要素が辞書でない: %s" % str(p))
			continue
		inst._carve_part(holder, str(p.get("node", "")), _num(p.get("dir", 1.0), 1.0), _num(p.get("hinge_y", 0.0), 0.0), hinge_z, xr, zr, _num(cfg.get("mid_y", NAN), NAN))
	if inst.carved_triangles == 0:
		for w in inst.warnings:
			push_warning(w)
		return null
	return inst


## 板を、開度 pos(0〜1。1 = 全開 max_deg)に合わせる。pos がほぼ 0 なら、閉じた部品を見せ、板を隠す。
func set_open(pos: float) -> void:
	var open := pos > 0.01
	for c in _closed:
		c.visible = not open
	for pt in _petals:
		var pivot: Node3D = pt["pivot"]
		pivot.visible = open
		# X 軸まわりの正の回転は、後縁(+Z)を下げる。上の板(dir = +1)は負(後縁が上へ)、下の板(dir = −1)は正
		pivot.basis = Basis(Vector3.RIGHT, -float(pt["dir"]) * deg_to_rad(_max_deg) * pos)


# --- 切り出し ----------------------------------------------------------------------

func _carve_part(holder: Node3D, node_name: String, dir: float, hinge_y: float, hinge_z: float, xr: Array, zr: Array, mid_y: float) -> void:
	var mi := holder.find_child(node_name, true, false) as MeshInstance3D
	if mi == null or mi.mesh == null:
		warnings.append("airbrake: メッシュのノードが見つからない: %s" % node_name)
		return
	var rel := _rel_transform(mi, holder)                       # メッシュの座標 → holder の座標
	var rest := ArrayMesh.new()
	var carved_all := ArrayMesh.new()
	var carved_side := {-1: ArrayMesh.new(), 1: ArrayMesh.new()}
	var total := 0
	for s in mi.mesh.get_surface_count():
		var arr := mi.mesh.surface_get_arrays(s)
		var mat := mi.mesh.surface_get_material(s)
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
		if idx.is_empty():                                     # 頂点だけの(索引の無い)メッシュ: 索引を作る
			idx.resize(verts.size())
			for i in verts.size():
				idx[i] = i
		var wv: PackedVector3Array = rel * verts
		var keep := PackedInt32Array()
		var pick := {-1: PackedInt32Array(), 1: PackedInt32Array()}
		for t in idx.size() / 3:
			var i0 := idx[t * 3]
			var i1 := idx[t * 3 + 1]
			var i2 := idx[t * 3 + 2]
			var c := (wv[i0] + wv[i1] + wv[i2]) / 3.0
			var ax := absf(c.x)
			if ax >= xr[0] and ax <= xr[1] and c.z >= zr[0] and c.z <= zr[1]:
				var sd := 1 if c.x > 0.0 else -1
				pick[sd].append(i0)
				pick[sd].append(i1)
				pick[sd].append(i2)
				total += 1
			else:
				keep.append(i0)
				keep.append(i1)
				keep.append(i2)
		_add_surface(rest, arr, keep, mat, Mesh.PRIMITIVE_TRIANGLES)
		for sd in [-1, 1]:
			if not (pick[sd] as PackedInt32Array).is_empty():
				if is_nan(mid_y):
					_add_surface(carved_side[sd], arr, pick[sd], mat, Mesh.PRIMITIVE_TRIANGLES, true)
				else:                                                  # 中身の詰まった楔(holder の座標)
					var comp := arr.duplicate()
					comp[Mesh.ARRAY_INDEX] = pick[sd]
					comp = _compact(comp, pick[sd])
					var solid := _solidify(comp, rel, mid_y, dir > 0.0)
					carved_side[sd].add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, solid)
					if mat != null:
						carved_side[sd].surface_set_material(carved_side[sd].get_surface_count() - 1, mat)
				_add_surface(carved_all, arr, pick[sd], mat, Mesh.PRIMITIVE_TRIANGLES, true)
	if total == 0:
		warnings.append("airbrake: 範囲の中に三角形が無い: %s" % node_name)
		return
	carved_triangles += total
	mi.mesh = rest
	# 閉じているときの部品: 元のメッシュと同じ場所(同じ親・同じ変換)。元の絵のまま
	var closed := MeshInstance3D.new()
	closed.name = "AirbrakeClosed_" + node_name
	closed.mesh = carved_all
	closed.transform = mi.transform
	mi.get_parent().add_child(closed)
	_closed.append(closed)
	# 開いているときの板(左右): 蝶番(板の前縁。z = hinge_z・高さ = hinge_y)を原点にした節の下に置く。角度 0 のとき、元の位置に重なる
	for sd in [-1, 1]:
		var m: ArrayMesh = carved_side[sd]
		if m.get_surface_count() == 0:
			continue
		var pivot := Node3D.new()
		pivot.name = "AirbrakePivot_%s_%s" % [node_name, "R" if sd > 0 else "L"]
		var xmid: float = 0.5 * (xr[0] + xr[1])
		pivot.position = Vector3(float(sd) * xmid, hinge_y if is_nan(mid_y) else mid_y, hinge_z)
		pivot.visible = false
		holder.add_child(pivot)
		var petal := MeshInstance3D.new()
		petal.mesh = m
		petal.transform = Transform3D(Basis.IDENTITY, pivot.position).affine_inverse() * (Transform3D.IDENTITY if not is_nan(mid_y) else rel)
		pivot.add_child(petal)
		_petals.append({"pivot": pivot, "dir": dir})


## arr の頂点などの属性はそのまま、索引だけを差し替えた面を、mesh に足す(compact = true: 使う頂点だけに詰め直す。切り出した小さな部品用)。
static func _add_surface(mesh: ArrayMesh, arr: Array, index: PackedInt32Array, mat: Material, prim: int, compact := false) -> void:
	if index.is_empty():
		return
	var a := arr.duplicate()
	a[Mesh.ARRAY_INDEX] = index
	if compact:
		a = _compact(a, index)
	mesh.add_surface_from_arrays(prim, a)
	if mat != null:
		mesh.surface_set_material(mesh.get_surface_count() - 1, mat)


## node の座標を holder の座標にする変換(木に入る前でも計算できるよう、変換を自分でたどる)。
static func _rel_transform(node: Node3D, holder: Node3D) -> Transform3D:
	var t := Transform3D.IDENTITY
	var n: Node = node
	while n != null and n != holder:
		if n is Node3D:
			t = (n as Node3D).transform * t
		n = n.get_parent()
	return t


## 板の外側の面(skin。詰め直した属性。メッシュの座標)から、中身の詰まった楔(holder の座標)を作る。
## 立体 = 外側の面(元の絵)+ 合わせ目の平らな面 y = mid_y(外側の面を平面へ落とした形。内側を向く)+ 周りの壁(外側の面の縁から平面まで)。
## upper = true: 外側の面は平面の上(内側の面は下向き)、false: 下(内側の面は上向き)。楔の角度は、外側の面と平面の間 = 閉じた全体の半分。
static func _solidify(a: Array, rel: Transform3D, mid_y: float, upper: bool) -> Array:
	var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
	var n = a[Mesh.ARRAY_NORMAL]
	var uv = a[Mesh.ARRAY_TEX_UV]
	var tg = a[Mesh.ARRAY_TANGENT]
	var idx: PackedInt32Array = a[Mesh.ARRAY_INDEX]
	var nv := v.size()
	var has_n: bool = n != null and n.size() == nv
	var has_uv: bool = uv != null and uv.size() == nv
	var has_t: bool = tg != null and tg.size() == nv * 4
	var p: PackedVector3Array = rel * v
	var ov := PackedVector3Array(p)
	var on := PackedVector3Array()
	var ou := PackedVector2Array()
	var ot := PackedFloat32Array()
	var oi := PackedInt32Array(idx)
	for i in nv:
		on.append((rel.basis * n[i]).normalized() if has_n else Vector3.UP)
		ou.append(uv[i] if has_uv else Vector2.ZERO)
		var tv := (rel.basis * Vector3(tg[i * 4], tg[i * 4 + 1], tg[i * 4 + 2])).normalized() if has_t else Vector3.RIGHT
		ot.append(tv.x)
		ot.append(tv.y)
		ot.append(tv.z)
		ot.append(float(tg[i * 4 + 3]) if has_t else 1.0)
	# 合わせ目の平らな面: 外側の面を y = mid_y へ落とし、向きを逆にする
	var inner_n := Vector3(0.0, -1.0 if upper else 1.0, 0.0)
	for i in nv:
		ov.append(Vector3(p[i].x, mid_y, p[i].z))
		on.append(inner_n)
		ou.append(uv[i] if has_uv else Vector2.ZERO)
		ot.append(1.0)
		ot.append(0.0)
		ot.append(0.0)
		ot.append(1.0)
	for t in idx.size() / 3:
		oi.append(nv + idx[t * 3])
		oi.append(nv + idx[t * 3 + 2])
		oi.append(nv + idx[t * 3 + 1])
	# 周りの壁: 外側の面の縁(1 つの三角形にしか使われない辺。同じ位置の頂点は、同じものとして数える)
	var weld := {}
	var wid := PackedInt32Array()
	wid.resize(nv)
	var centroid := Vector3.ZERO
	for i in nv:
		var k := Vector3i(roundi(p[i].x * 10000.0), roundi(p[i].y * 10000.0), roundi(p[i].z * 10000.0))
		if not weld.has(k):
			weld[k] = weld.size()
		wid[i] = weld[k]
		centroid += p[i]
	centroid /= maxf(nv, 1)
	var edges := {}
	for t in idx.size() / 3:
		for e in 3:
			var i := idx[t * 3 + e]
			var j := idx[t * 3 + (e + 1) % 3]
			if wid[i] == wid[j]:
				continue
			var key := Vector2i(mini(wid[i], wid[j]), maxi(wid[i], wid[j]))
			if edges.has(key):
				edges[key]["c"] += 1
			else:
				edges[key] = {"c": 1, "a": i, "b": j}
	for key in edges:
		var ed: Dictionary = edges[key]
		if ed["c"] != 1:
			continue
		var pa: Vector3 = p[ed["a"]]
		var pb: Vector3 = p[ed["b"]]
		if absf(pa.y - mid_y) < 0.004 and absf(pb.y - mid_y) < 0.004:
			continue                                                  # 平面に接する縁(後縁の尖った端)は、壁が要らない
		var along := pb - pa
		var out := along.cross(Vector3.UP).normalized()
		if out.dot(0.5 * (pa + pb) - centroid) < 0.0:
			out = -out
		var pa2 := Vector3(pa.x, mid_y, pa.z)
		var pb2 := Vector3(pb.x, mid_y, pb.z)
		var base := ov.size()
		for q in [[pa, ed["a"]], [pb, ed["b"]], [pb2, ed["b"]], [pa2, ed["a"]]]:
			ov.append(q[0])
			on.append(out)
			ou.append(uv[q[1]] if has_uv else Vector2.ZERO)
			var tdir := along.normalized()
			ot.append(tdir.x)
			ot.append(tdir.y)
			ot.append(tdir.z)
			ot.append(1.0)
		var face_n := along.cross(pb2 - pa)
		if face_n.dot(out) >= 0.0:
			oi.append_array(PackedInt32Array([base, base + 1, base + 2, base, base + 2, base + 3]))
		else:
			oi.append_array(PackedInt32Array([base, base + 2, base + 1, base, base + 3, base + 2]))
	var res := []
	res.resize(Mesh.ARRAY_MAX)
	res[Mesh.ARRAY_VERTEX] = ov
	res[Mesh.ARRAY_NORMAL] = on
	res[Mesh.ARRAY_TANGENT] = ot
	res[Mesh.ARRAY_TEX_UV] = ou
	res[Mesh.ARRAY_INDEX] = oi
	return res


## 索引が使う頂点だけを残して、頂点の属性(位置・法線・接線・色・UV)と索引を詰め直す。
static func _compact(a: Array, index: PackedInt32Array) -> Array:
	var verts: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
	var remap := {}
	var order := PackedInt32Array()
	var new_index := PackedInt32Array()
	new_index.resize(index.size())
	for i in index.size():
		var old := index[i]
		if not remap.has(old):
			remap[old] = order.size()
			order.append(old)
		new_index[i] = remap[old]
	var out := a.duplicate()
	for k in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL, Mesh.ARRAY_TEX_UV, Mesh.ARRAY_TEX_UV2, Mesh.ARRAY_COLOR]:
		var src = a[k]
		if src == null or src.size() != verts.size():
			continue
		var dst = src.duplicate()
		dst.resize(order.size())
		for j in order.size():
			dst[j] = src[order[j]]
		out[k] = dst
	var tan = a[Mesh.ARRAY_TANGENT]
	if tan != null and tan.size() == verts.size() * 4:
		var t2 := PackedFloat32Array()
		t2.resize(order.size() * 4)
		for j in order.size():
			for q in 4:
				t2[j * 4 + q] = tan[order[j] * 4 + q]
		out[Mesh.ARRAY_TANGENT] = t2
	for k in [Mesh.ARRAY_BONES, Mesh.ARRAY_WEIGHTS, Mesh.ARRAY_CUSTOM0, Mesh.ARRAY_CUSTOM1, Mesh.ARRAY_CUSTOM2, Mesh.ARRAY_CUSTOM3]:
		out[k] = null                         # スキニング・カスタム属性は、このメッシュ(戦闘機の外装)に無い
	out[Mesh.ARRAY_INDEX] = new_index
	return out


static func _range(v) -> Array:
	if typeof(v) == TYPE_ARRAY and v.size() == 2 and (typeof(v[0]) == TYPE_FLOAT or typeof(v[0]) == TYPE_INT) and (typeof(v[1]) == TYPE_FLOAT or typeof(v[1]) == TYPE_INT):
		return [minf(float(v[0]), float(v[1])), maxf(float(v[0]), float(v[1]))]
	return []


static func _num(v, fallback: float) -> float:
	return float(v) if typeof(v) == TYPE_FLOAT or typeof(v) == TYPE_INT else fallback
