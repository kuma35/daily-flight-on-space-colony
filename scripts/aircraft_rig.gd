extends RefCounted
## 機体の外観モデルの舵面を、飛行の状態(舵角)に合わせて動かす。
##
## JP: モデル固有の部品名・回転軸は、コードに書かず、モデルのフォルダにある `rig.json`(対応表)に置く。
## これで、モデルの消去・差し替えがコードの変更なしにできる(`user://models/<機体名>/`。リポジトリには入れない)。
## 部品が見つからない・対応表が壊れている(値の型が違う場合を含む)ときは、警告して無視する(動かないだけで、落とさない)。
## 同じ部品を 2 つの舵面に書いた・親子の部品を別々の舵面に書いたときは、後のものを警告して無視する(付け替えで、先のものが動かなくなるため)。
##
## rig.json の形(座標・軸は、モデルの根のノード(GLTFDocument.generate_scene が返すもの)の座標):
##   {
##     "yaw_deg": 180,                       モデルを、機首が -Z(ゲームの約束)になるよう回す(Y 軸まわり。省略 = 0)
##     "surfaces": [
##       {"nodes": ["<水平尾翼のノード名>"], "pivot": "node_origin", "axis": [1, 0, 0], "source": "dh", "gain": -1.0, "max_deg": 30},
##       {"nodes": ["<エルロンのノード名>"], "pivot": [0.5, 0.0, -2.0], "axis": [1, 0, 0], "source": "da", "gain": 1.0}
##     ],
##     "hide": ["<ノード名>"],                常に隠すノード
##     "patches": [{"name": "fill_L", "y": 1.636, "polygon": [[x, z], ...], "material_from": "<ノード名>", "uv": [u, v], "color": [r, g, b, a]}],
##                                           脚を上げたときだけ見える平らな板(脚庫のくぼみを、翼の下面と同じ高さで埋める)。下記
##     "brighten": [{"nodes": ["<ノード名>"], "mul": 1.0, "emission": 0.0, "metallic": 0.0}]   部品の材質を調整する(2026-12-19。材質は複製。mul = 色の倍率、emission = 自己発光(材質の色×この値)、metallic = 金属度。glTF は metallic の既定が 1 で、指定の無い材質は、環境光で照らされず、影で真っ黒になる)
##     "gear": ["<脚・脚庫の扉のノード名>"]   脚を出したときだけ見えるノード(車輪・脚柱・扉。空港 段階 2。アニメーションは無く、表示を切り替えるだけ)
##   }
## - patches: 脚を上げたとき(飛行中)だけ見える、水平な板。脚庫のくぼみを、周りの面と同じ高さで埋める(扉は `gear` で隠す)。
##   polygon = 輪郭 [[x, z], ...](モデルの座標。凸でなくてもよい)、y = 板の高さ(下向きの面。周りの面より数 mm 手前にして、重なりのちらつきを避ける)。
##   material_from = 材質を借りるノード名(周りの面と同じ見た目になる。材質は複製して、両面を描き、つや消しにする)、uv = 貼る位置([u, v]。1 点なので無地になる)、
##   平らでない面は、polygon の代わりに `strip` = [[[x, y, z], ...], [[x, y, z], ...]](同じ点数の点列 2 本)で、帯にして結ぶ(前後の面を、まっすぐつなぐ)。点列の両端を、周りの面の高さまで立ち上げると、側面の壁になる(横から透けない)。strip は y を使わない(各点の高さを持つ)。
##   color = 頂点の色(周りの面が頂点色を持つモデルは、それに合わせる。既定は白)。
## - nodes: 動かすノードの名前(Godot が付けた名前。glTF の名前の「.」は「_」に変わる)。
## - pivot: 回転の中心。"node_origin" = そのノードの原点、または [x, y, z]。
## - source: 舵角の元(dh = 水平尾翼、da = エルロン、dr = ラダー、lef = 前縁フラップ、flap = 後縁フラップ、airbrake = スピードブレーキ(開 = 1)、gear_up = 脚を上げたら 1・出していたら 0(即時。gain = 閉じる角度(度。max_deg の既定は 90 なので、90° を超えるときは、max_deg も書く)。脚庫の扉を、閉じた姿に置く))。
##   値は F16Flight.surfaces() の度数(airbrake は 0〜1 の開度 = F16Flight.airbrake_pos。全閉 0、全開 1。脚を出している間の上限は 0.7)。flap = 後縁フラップの下げ角(度。F16Flight.flap_deflection)。
## - 回転の角度(度)= 値 × gain(既定 1)。max_deg を付けると、その範囲に収める。軸まわりの右ねじの向きが正。
## - also(任意): 同じ部品に、別の source の動きを足す(`[{"source": "flap", "gain": -1.0}]`)。F-16 のフラッペロンは、エルロンと同じ部品なので、
##   「da」の舵面に「flap」を足す(別の舵面にすると、同じ部品を 2 つに指定したことになって捨てられる)。後縁が下がる向きは、エルロンの da の gain の符号と
##   逆の向きの左側(+X 側が左のモデル)は −gain、右側は +gain(k_f16 は左右とも −1)。

## 舵面 1 つぶんの、動かすための情報。
class Surface:
	var pivot: Node3D
	var axis := Vector3.RIGHT
	var source := ""
	var gain := 1.0
	var max_deg := 90.0
	var extra: Array = []                    # [{source, gain}]: 同じ部品に足す別の source(例: フラッペロンの flap)

var surfaces: Array[Surface] = []
var _claimed := {}                       # すでに舵面へ付け替えたノード(同じ部品を 2 回動かさない)
var warnings: PackedStringArray = []
var yaw_deg := 0.0
## 脚を出したときだけ見えるノード(rig.json の `gear`)。`set_gear` で切り替える。
var gear_nodes: Array[Node3D] = []
## 脚を上げたときだけ見えるノード(rig.json の `patches`)。`set_gear` で、`gear_nodes` と逆に切り替える。
var gear_up_nodes: Array[Node3D] = []


## `model`(木に入る前でもよい)に、対応表を適用する。戻り値は、動かすための操作盤(AircraftRig)。
static func attach(model: Node3D, rig: Dictionary):
	var inst = new()
	inst.yaw_deg = _num(rig.get("yaw_deg", 0.0), 0.0)
	model.rotation.y = deg_to_rad(inst.yaw_deg)
	var surf_list = rig.get("surfaces", [])
	if typeof(surf_list) == TYPE_ARRAY:
		for s in surf_list:
			if typeof(s) == TYPE_DICTIONARY:
				inst._add_surface(model, s)
			else:
				inst.warnings.append("舵面の指定が辞書でない: %s" % str(s))
	var hide_list = rig.get("hide", [])
	var hidden_nodes: Array[Node3D] = []
	if typeof(hide_list) == TYPE_ARRAY:
		for n in hide_list:
			var node := _find(model, str(n))
			if node == null:
				inst.warnings.append("隠す部品が見つからない: %s" % n)
			else:
				node.visible = false
				hidden_nodes.append(node)
	var bright_list = rig.get("brighten", [])
	if typeof(bright_list) == TYPE_ARRAY:
		for b in bright_list:
			if typeof(b) != TYPE_DICTIONARY or typeof(b.get("nodes", null)) != TYPE_ARRAY:
				inst.warnings.append("brighten の指定が {nodes, mul} でない: %s" % str(b))
				continue
			for n in b["nodes"]:
				var bnode := _find(model, str(n))
				if bnode == null:
					inst.warnings.append("明るくする部品が見つからない: %s" % n)
				else:
					_brighten(bnode, _num(b.get("mul", 1.0), 1.0), _num(b.get("emission", 0.0), 0.0), _num(b.get("metallic", -1.0), -1.0))
	var gear_list = rig.get("gear", [])
	if typeof(gear_list) == TYPE_ARRAY:
		for n in gear_list:
			var gnode := _find(model, str(n))
			if gnode == null:
				inst.warnings.append("脚の部品が見つからない: %s" % n)
			elif gnode in inst.gear_nodes:
				inst.warnings.append("脚の部品が重複している: %s" % n)
			elif gnode in hidden_nodes:
				inst.warnings.append("脚の部品が hide にもある(hide は無視して、gear として扱う): %s" % n)
				inst.gear_nodes.append(gnode)
				gnode.visible = false
			else:
				inst.gear_nodes.append(gnode)
				gnode.visible = false                # 最初は、脚が上がった姿
	elif rig.has("gear"):
		inst.warnings.append("gear が配列でない")
	var patch_list = rig.get("patches", [])
	if typeof(patch_list) == TYPE_ARRAY:
		for p in patch_list:
			if typeof(p) == TYPE_DICTIONARY:
				inst._add_patch(model, p)
			else:
				inst.warnings.append("patches の指定が辞書でない: %s" % str(p))
	elif rig.has("patches"):
		inst.warnings.append("patches が配列でない")
	for w in inst.warnings:
		push_warning("rig.json: " + w)
	return inst


## ノード(とその子)の材質の色(アルベド)を mul 倍にし、emission > 0 なら自己発光を足し、metallic >= 0 なら金属度を置く。材質は複製して、元の資源は変えない。
static func _brighten(node: Node, mul: float, emission: float, metallic: float) -> void:
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		var mi := node as MeshInstance3D
		for si in mi.mesh.get_surface_count():
			var m = mi.get_active_material(si)
			if m is BaseMaterial3D:
				var d := (m as BaseMaterial3D).duplicate() as BaseMaterial3D
				d.albedo_color = Color(d.albedo_color.r * mul, d.albedo_color.g * mul, d.albedo_color.b * mul, d.albedo_color.a)
				if metallic >= 0.0:
					d.metallic = metallic
				if emission > 0.0:
					d.emission_enabled = true
					d.emission = Color(d.albedo_color.r, d.albedo_color.g, d.albedo_color.b)
					d.emission_texture = d.albedo_texture
					d.emission_energy_multiplier = emission
				mi.set_surface_override_material(si, d)
	for c in node.get_children():
		_brighten(c, mul, emission, metallic)


## 脚の表示を切り替える(rig.json の `gear` のノード)。
func set_gear(down: bool) -> void:
	for n in gear_nodes:
		n.visible = down
	for n in gear_up_nodes:
		n.visible = not down


## rig.json の `patches` の 1 枚を作る(水平な板。脚を上げたときだけ見える)。
func _add_patch(model: Node3D, spec: Dictionary) -> void:
	var verts := PackedVector3Array()
	var tri := PackedInt32Array()
	if spec.has("strip"):
		# strip: 2 本の点列 [[[x, y, z], ...], [[x, y, z], ...]](同じ点数)を、帯で結ぶ(平らでない面。例: 隙間を、前後の面からまっすぐつなぐ)
		var rows = spec["strip"]
		if typeof(rows) != TYPE_ARRAY or rows.size() != 2 or typeof(rows[0]) != TYPE_ARRAY or typeof(rows[1]) != TYPE_ARRAY or rows[0].size() < 2 or rows[0].size() != rows[1].size():
			warnings.append("patches: strip が、同じ点数(2 点以上)の点列 2 本でない: %s" % str(spec.get("name", "")))
			return
		var n: int = rows[0].size()
		for row in rows:
			for pt in row:
				var v := _vec3(pt, Vector3(INF, INF, INF))
				if v.x == INF:
					warnings.append("patches: strip の点が [x, y, z] でない: %s" % str(pt))
					return
				verts.append(v)
		for i in range(n - 1):
			tri.append_array(PackedInt32Array([i, i + 1, n + i, i + 1, n + i + 1, n + i]))
	else:
		var poly_v = spec.get("polygon", [])
		if typeof(poly_v) != TYPE_ARRAY or poly_v.size() < 3:
			warnings.append("patches: polygon が 3 点以上の配列でない")
			return
		var poly := PackedVector2Array()
		for pt in poly_v:
			if typeof(pt) != TYPE_ARRAY or pt.size() != 2 or (typeof(pt[0]) != TYPE_FLOAT and typeof(pt[0]) != TYPE_INT) or (typeof(pt[1]) != TYPE_FLOAT and typeof(pt[1]) != TYPE_INT):
				warnings.append("patches: polygon の点が [x, z] でない: %s" % str(pt))
				return
			poly.append(Vector2(float(pt[0]), float(pt[1])))
		tri = Geometry2D.triangulate_polygon(poly)
		if tri.is_empty():
			warnings.append("patches: polygon を三角形にできない(自己交差など): %s" % str(spec.get("name", "")))
			return
		var y := _num(spec.get("y", 0.0), 0.0)
		for p in poly:
			verts.append(Vector3(p.x, y, p.y))
	# 面ごとに頂点を分け、面の法線(平らな陰)にする。頂点を共有すると、帯の底と壁の折れ目で法線が平均されて、陰がぼける。
	# 法線は、機体の内側(点の重心の、外形の半分だけ上)から外へ向ける(底と、帯の両側の壁の両方が、外向きになる)。
	var lo := verts[0]
	var hi := verts[0]
	var centre := Vector3.ZERO
	for v in verts:
		lo = lo.min(v)
		hi = hi.max(v)
		centre += v
	centre = centre / float(verts.size()) + Vector3(0, 0.5 * (hi - lo).length(), 0)
	var flat_v := PackedVector3Array()
	var normals := PackedVector3Array()
	var flat_i := PackedInt32Array()
	for t in range(0, tri.size(), 3):
		var pa := verts[tri[t]]
		var pb := verts[tri[t + 1]]
		var pc := verts[tri[t + 2]]
		var fn := (pb - pa).cross(pc - pa)
		if fn.length() < 1e-12:
			continue                                              # 面積 0 の三角形は捨てる
		var nrm := fn.normalized()
		if nrm.dot((pa + pb + pc) / 3.0 - centre) < 0.0:
			nrm = -nrm
		if fn.dot(nrm) > 0.0:                                     # 巻き順を、外向きの法線に合わせる(Godot の表 = 時計回り)。裏向きのままだと、両面描画で法線が反転して、ぼけた陰になる
			var tmp := pb
			pb = pc
			pc = tmp
		for q in [pa, pb, pc]:
			flat_i.append(flat_v.size())
			flat_v.append(q)
			normals.append(nrm)
	if flat_v.is_empty():
		warnings.append("patches: 面積のある三角形が無い: %s" % str(spec.get("name", "")))
		return
	verts = flat_v
	tri = flat_i
	var uv_a = spec.get("uv", [0.5, 0.5])
	var uv := Vector2(_num(uv_a[0], 0.5), _num(uv_a[1], 0.5)) if typeof(uv_a) == TYPE_ARRAY and uv_a.size() == 2 else Vector2(0.5, 0.5)
	var col_a = spec.get("color", [1, 1, 1, 1])
	var col := Color(_num(col_a[0], 1.0), _num(col_a[1], 1.0), _num(col_a[2], 1.0), _num(col_a[3], 1.0)) if typeof(col_a) == TYPE_ARRAY and col_a.size() == 4 else Color.WHITE
	var uvs := PackedVector2Array()
	var cols := PackedColorArray()
	for i in verts.size():
		uvs.append(uv)
		cols.append(col)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_INDEX] = tri
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var src_name := str(spec.get("material_from", ""))
	var src := _find(model, src_name) if src_name != "" else null
	var mat: Material = null
	if src != null:
		var mi := _first_mesh_instance(src)
		if mi != null and mi.mesh != null and mi.mesh.get_surface_count() > 0:
			var m0 = mi.get_active_material(0)
			if m0 != null:
				mat = m0.duplicate()
	if mat == null:
		warnings.append("patches: material_from のノードか材質が見つからない: %s" % src_name)
	elif mat is BaseMaterial3D:
		(mat as BaseMaterial3D).cull_mode = BaseMaterial3D.CULL_DISABLED      # 面の向きによらず見える
		(mat as BaseMaterial3D).roughness = 1.0                               # 平らな板に、光の反射(白いぼかし)が出ないように、つや消しにする
		(mat as BaseMaterial3D).metallic_specular = 0.0
	mesh.surface_set_material(0, mat)
	var node := MeshInstance3D.new()
	node.name = "Patch_" + str(spec.get("name", "patch"))
	node.mesh = mesh
	model.add_child(node)
	gear_up_nodes.append(node)


static func _first_mesh_instance(n: Node) -> MeshInstance3D:
	if n is MeshInstance3D:
		return n
	for c in n.get_children():
		var r := _first_mesh_instance(c)
		if r != null:
			return r
	return null


## 舵角を反映する。values のキーは dh・da・dr・lef・flap・airbrake・gear_up(足りないものは無視)。
func apply(values: Dictionary) -> void:
	for s in surfaces:
		if not values.has(s.source):
			continue
		var total := _num(values[s.source], 0.0) * s.gain
		for e in s.extra:
			if values.has(e["source"]):
				total += _num(values[e["source"]], 0.0) * float(e["gain"])
		var angle := clampf(total, -s.max_deg, s.max_deg)
		s.pivot.basis = Basis(s.axis, deg_to_rad(angle))


func _add_surface(model: Node3D, spec: Dictionary) -> void:
	var names = spec.get("nodes", [])
	var axis_v = spec.get("axis", [1, 0, 0])
	if typeof(names) != TYPE_ARRAY or typeof(axis_v) != TYPE_ARRAY or axis_v.size() != 3:
		warnings.append("舵面の指定が壊れている: %s" % str(spec))
		return
	var axis := _vec3(axis_v, Vector3.ZERO)
	if axis.length() < 1e-6:
		warnings.append("回転軸が 0: %s" % str(names))
		return
	var found: Array[Node3D] = []
	for n in names:
		var node := _find(model, str(n))
		if node == null:
			warnings.append("部品が見つからない: %s" % n)
		elif _claimed.has(node) or _under_claimed(node):
			warnings.append("部品は、すでに別の舵面に指定されている(同じ部品・親子)ので無視: %s" % n)
		else:
			found.append(node)
	if found.is_empty():
		return
	var pivot_spec = spec.get("pivot", "node_origin")
	var pivot_pos := Vector3.ZERO
	if typeof(pivot_spec) == TYPE_ARRAY and pivot_spec.size() == 3:
		pivot_pos = _vec3(pivot_spec, Vector3.ZERO)
	else:
		pivot_pos = _xf_in(model, found[0]).origin       # "node_origin"(最初のノードの原点)
	var pivot := Node3D.new()
	pivot.name = "Pivot_" + str(names[0])
	pivot.transform = Transform3D(Basis.IDENTITY, pivot_pos)
	model.add_child(pivot)
	for node in found:
		var xf := _xf_in(model, node)                   # 付け替える前の、根から見た位置・姿勢
		node.get_parent().remove_child(node)
		node.owner = null                               # 読み込んだ場面の持ち主(owner)を外す(付け替えると食い違うため)
		pivot.add_child(node)
		node.transform = pivot.transform.affine_inverse() * xf
		_claimed[node] = true
	var s := Surface.new()
	s.pivot = pivot
	s.axis = axis.normalized()
	s.source = str(spec.get("source", ""))
	s.gain = _num(spec.get("gain", 1.0), 1.0)
	s.max_deg = absf(_num(spec.get("max_deg", 90.0), 90.0))
	var also = spec.get("also", [])
	if typeof(also) == TYPE_ARRAY:
		for e in also:
			if typeof(e) == TYPE_DICTIONARY and typeof(e.get("source", null)) == TYPE_STRING:
				s.extra.append({"source": str(e["source"]), "gain": _num(e.get("gain", 1.0), 1.0)})
			else:
				warnings.append("also の指定が壊れている: %s" % str(e))
	elif spec.has("also"):
		warnings.append("also が配列でない: %s" % str(names))
	surfaces.append(s)


## 数として読めるなら float、そうでなければ既定値(型の違う rig.json で落ちないため)。
static func _num(v, default: float) -> float:
	return float(v) if typeof(v) == TYPE_FLOAT or typeof(v) == TYPE_INT else default


## 長さ 3 の配列を Vector3 にする(数でない要素があれば既定値)。
static func _vec3(a, default: Vector3) -> Vector3:
	if typeof(a) != TYPE_ARRAY or a.size() != 3:
		return default
	for v in a:
		if typeof(v) != TYPE_FLOAT and typeof(v) != TYPE_INT:
			return default
	return Vector3(float(a[0]), float(a[1]), float(a[2]))


## 先に付け替えた舵面のノードの下にあるか(親が動くと子もついていくので、別の舵面にできない)。
func _under_claimed(node: Node) -> bool:
	var cur := node.get_parent()
	while cur != null:
		if _claimed.has(cur):
			return true
		cur = cur.get_parent()
	return false


## 名前でノードを探す(根の下を全部たどる)。見つからなければ null。
static func _find(root_node: Node, node_name: String) -> Node3D:
	for c in root_node.get_children():
		if str(c.name) == node_name and c is Node3D:
			return c
		var r := _find(c, node_name)
		if r != null:
			return r
	return null


## ノードの、根(model)から見た変換(木に入る前でも計算できる)。
static func _xf_in(model: Node3D, node: Node3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var cur: Node = node
	while cur != null and cur != model:
		if cur is Node3D:
			xf = (cur as Node3D).transform * xf
		cur = cur.get_parent()
	return xf
