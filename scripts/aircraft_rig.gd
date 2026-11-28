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
##     "gear": ["<脚・脚庫の扉のノード名>"]   脚を出したときだけ見えるノード(車輪・脚柱・扉。空港 段階 2。アニメーションは無く、表示を切り替えるだけ)
##   }
## - nodes: 動かすノードの名前(Godot が付けた名前。glTF の名前の「.」は「_」に変わる)。
## - pivot: 回転の中心。"node_origin" = そのノードの原点、または [x, y, z]。
## - source: 舵角の元(dh = 水平尾翼、da = エルロン、dr = ラダー、lef = 前縁フラップ、flap = 後縁フラップ、airbrake = スピードブレーキ(開 = 1))。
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
	for w in inst.warnings:
		push_warning("rig.json: " + w)
	return inst


## 脚の表示を切り替える(rig.json の `gear` のノード)。
func set_gear(down: bool) -> void:
	for n in gear_nodes:
		n.visible = down


## 舵角を反映する。values のキーは dh・da・dr・lef・flap・airbrake(足りないものは無視)。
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
