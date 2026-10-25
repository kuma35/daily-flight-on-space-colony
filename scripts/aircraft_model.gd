@tool
extends Node3D
## Rough look-only aircraft models (prop, jet, space fighter).
##
## JP: Phase 3.1 用の粗い見た目だけのモデル(AIRCRAFT.md)。架空の機体で、
## 基本図形(箱・円柱)と、翼のような平たい多角形の板を組み合わせて作る。
## 当たり判定もフライトモデルも持たない。飛ばす側(後で作るコントローラ)が
## このノードを子に持ち、下の Marker3D を目印に使う想定。
##
## 向きは他のシーンと同じく **-Z が機首、+Y が上、+X が右翼**。単位は m。
## 原点はおおよその重心(主翼の付け根あたり)に置き、接地点の高さを
## `ground_offset()` で返す(地面に置くときは原点を地面からその分だけ上げる)。
##
## 目印として次のノードを作る(機種によって無いものもある):
## - `Cockpit` (Marker3D): 一人称視点の目の位置
## - `Propeller` (Node3D): プロペラ。Z 軸まわりに回せば回る
## - `Exhaust*` (Marker3D): 主推進の噴射口。-Z へ押す推力の作用点
## - `Rcs*` (Marker3D): 姿勢制御スラスタ(宇宙戦闘機のみ)
##
## `@tool` なのでエディタ上でも形が見える。

enum Kind { PROP, JET, SPACE_FIGHTER }

@export var kind: Kind = Kind.PROP:
	set(value):
		kind = value
		if is_inside_tree():
			_rebuild()

## 接地点(脚の下端)の y。原点からの相対。
var _ground_y := 0.0


func _ready() -> void:
	_rebuild()


## 原点から接地点までの高さ(正の値)。
func ground_offset() -> float:
	return -_ground_y


func _rebuild() -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	match kind:
		Kind.PROP:
			_build_prop()
		Kind.JET:
			_build_jet()
		Kind.SPACE_FIGHTER:
			_build_space_fighter()


# --- レシプロ機 -------------------------------------------------------------
# 単発・低翼単葉の尾輪式。全長 9m / 全幅 12m 程度(ゼロ戦くらいの大きさ)。

func _build_prop() -> void:
	var body := _mat(Color(0.78, 0.78, 0.70))
	var dark := _mat(Color(0.15, 0.15, 0.17))
	var accent := _mat(Color(0.85, 0.65, 0.15))
	var glass := _glass()

	# 胴体。前は太く、後ろへ細くなる。
	_cyl_z("Fuselage", 0.62, 0.22, 7.6, Vector3(0, 0.1, 0.3), body)
	_cyl_z("Cowling", 0.66, 0.66, 1.1, Vector3(0, 0.1, -3.9), dark)
	_box("Canopy", Vector3(0.75, 0.55, 1.9), Vector3(0, 0.78, -0.6), glass)

	# 主翼(低翼)。翼端に向かって細くなる。
	_plate("Wing", [
		Vector2(0.0, -1.4), Vector2(6.0, -0.7), Vector2(6.0, 0.3), Vector2(0.0, 1.0),
	], 0.22, Vector3(0, -0.4, -0.6), body, true)
	_box("WingStripeL", Vector3(0.6, 0.24, 1.4), Vector3(-5.2, -0.4, -0.75), accent)
	_box("WingStripeR", Vector3(0.6, 0.24, 1.4), Vector3(5.2, -0.4, -0.75), accent)

	# 尾翼。
	_plate("Tailplane", [
		Vector2(0.0, -0.6), Vector2(2.3, -0.1), Vector2(2.3, 0.4), Vector2(0.0, 0.6),
	], 0.12, Vector3(0, 0.2, 3.6), body, true)
	_fin("Fin", [
		Vector2(0.0, -0.9), Vector2(1.5, -0.1), Vector2(1.6, 0.5), Vector2(0.0, 0.7),
	], 0.12, Vector3(0, 0.3, 3.6), body)

	# プロペラ(3枚)。Propeller ごと Z 軸まわりに回す。
	var prop := Node3D.new()
	prop.name = "Propeller"
	prop.position = Vector3(0, 0.1, -4.55)
	add_child(prop)
	_cyl_z("Spinner", 0.05, 0.28, 0.5, Vector3.ZERO, accent, prop)
	for i in 3:
		var blade := _box("Blade%d" % i, Vector3(0.18, 1.5, 0.05), Vector3(0, 0.8, 0.1), dark, prop)
		blade.position = Vector3(0, 0.8, 0.1).rotated(Vector3.BACK, TAU * i / 3.0)
		blade.rotation.z = TAU * i / 3.0

	# 脚。主脚2本と尾輪。
	for side in [-1.0, 1.0]:
		_box("GearStrut", Vector3(0.12, 1.3, 0.12), Vector3(1.6 * side, -1.1, -1.3), dark)
		_wheel("Wheel", 0.38, 0.18, Vector3(1.6 * side, -1.75, -1.3), dark)
	_box("TailStrut", Vector3(0.08, 0.5, 0.08), Vector3(0, -0.3, 3.8), dark)
	_wheel("TailWheel", 0.15, 0.08, Vector3(0, -0.55, 3.85), dark)
	_ground_y = -1.75 - 0.38

	_marker("Cockpit", Vector3(0, 0.95, -0.4))
	_marker("Exhaust", Vector3(0, 0.1, -4.55))


# --- ジェット機 -------------------------------------------------------------
# 単発・クリップトデルタ翼の軽戦闘機。全長 15m / 全幅 9.5m 程度(F-16 くらい)。

func _build_jet() -> void:
	var body := _mat(Color(0.62, 0.65, 0.69))
	var dark := _mat(Color(0.2, 0.21, 0.24))
	var glass := _glass()

	_cyl_z("Fuselage", 0.75, 0.65, 10.0, Vector3(0, 0, 0.6), body)
	_cyl_z("Nose", 0.0, 0.75, 3.2, Vector3(0, 0, -6.0), body)
	_cyl_z("Nozzle", 0.55, 0.48, 1.2, Vector3(0, 0, 6.2), dark)
	_box("Intake", Vector3(1.0, 0.75, 3.0), Vector3(0, -0.85, -1.6), body)
	_box("IntakeMouth", Vector3(0.9, 0.6, 0.05), Vector3(0, -0.85, -3.12), dark)
	var canopy := _sphere("Canopy", 0.5, Vector3(0, 0.75, -3.4), glass)
	canopy.scale = Vector3(1.0, 0.9, 2.6)

	# 主翼。付け根は長く、翼端は短く切り落としたデルタ。
	_plate("Wing", [
		Vector2(0.0, -2.2), Vector2(4.75, 1.6), Vector2(4.75, 2.6), Vector2(0.0, 3.4),
	], 0.18, Vector3(0, -0.05, 0.0), body, true)
	# 前縁の付け根の張り出し(ストレーキ)。
	_plate("Strake", [
		Vector2(0.0, -4.6), Vector2(1.2, -1.6), Vector2(0.0, -1.2),
	], 0.14, Vector3(0, -0.05, 0.0), body, true)
	_plate("Stabilizer", [
		Vector2(0.0, 4.0), Vector2(2.9, 5.6), Vector2(2.9, 6.2), Vector2(0.0, 6.4),
	], 0.12, Vector3(0, -0.15, 0.0), body, true)
	_fin("Fin", [
		Vector2(0.0, 2.6), Vector2(3.2, 5.0), Vector2(3.2, 5.8), Vector2(0.0, 6.2),
	], 0.14, Vector3(0, 0.5, 0.0), body)

	# 脚(三車輪式)。
	_box("NoseStrut", Vector3(0.12, 1.2, 0.12), Vector3(0, -1.6, -3.4), dark)
	_wheel("NoseWheel", 0.3, 0.14, Vector3(0, -2.1, -3.4), dark)
	for side in [-1.0, 1.0]:
		_box("MainStrut", Vector3(0.14, 1.3, 0.14), Vector3(1.2 * side, -1.4, 1.4), dark)
		_wheel("MainWheel", 0.38, 0.2, Vector3(1.2 * side, -2.02, 1.4), dark)
	_ground_y = -2.4

	_marker("Cockpit", Vector3(0, 0.95, -3.6))
	_marker("Exhaust", Vector3(0, 0, 6.8))


# --- 宇宙戦闘機 -------------------------------------------------------------
# 大気中は翼で飛び、宇宙では主機と姿勢制御スラスタで動く架空機。
# 全長 16m / 全幅 10m 程度。双発・双垂直尾翼(外へ傾ける)。

func _build_space_fighter() -> void:
	var body := _mat(Color(0.86, 0.87, 0.9))
	var trim := _mat(Color(0.18, 0.28, 0.55))
	var dark := _mat(Color(0.17, 0.17, 0.2))
	var glow := _mat(Color(0.35, 0.75, 1.0))
	glow.emission_enabled = true
	glow.emission = Color(0.35, 0.75, 1.0)
	glow.emission_energy_multiplier = 1.5
	var glass := _glass()

	# 胴体は角ばった箱を重ねる。
	_box("Fuselage", Vector3(1.8, 1.2, 9.0), Vector3(0, 0, 0.5), body)
	_cyl_z("Nose", 0.0, 0.85, 3.6, Vector3(0, -0.05, -5.8), body)
	_box("Spine", Vector3(1.0, 0.5, 5.0), Vector3(0, 0.75, 1.5), trim)
	var canopy := _sphere("Canopy", 0.5, Vector3(0, 0.75, -2.6), glass)
	canopy.scale = Vector3(1.1, 0.9, 2.4)

	# 主翼は後退角のついたデルタ。
	_plate("Wing", [
		Vector2(0.8, -1.5), Vector2(5.0, 2.8), Vector2(5.0, 3.6), Vector2(0.8, 3.8),
	], 0.2, Vector3(0, -0.2, 0.0), body, true)
	# 前翼(カナード)。
	_plate("Canard", [
		Vector2(0.8, -4.0), Vector2(2.4, -2.9), Vector2(2.4, -2.5), Vector2(0.8, -2.6),
	], 0.1, Vector3(0, 0.1, 0.0), trim, true)

	# 双発の主機。
	for side in [-1.0, 1.0]:
		_cyl_z("Engine", 0.55, 0.6, 5.0, Vector3(1.05 * side, -0.1, 3.0), trim)
		_cyl_z("EngineGlow", 0.45, 0.45, 0.1, Vector3(1.05 * side, -0.1, 5.55), glow)
		_marker("Exhaust" + ("L" if side < 0 else "R"), Vector3(1.05 * side, -0.1, 5.6))

	# 双垂直尾翼。外側へ 20 度傾ける。
	for side in [-1.0, 1.0]:
		var fin := _fin("Fin" + ("L" if side < 0 else "R"), [
			Vector2(0.0, 2.2), Vector2(2.4, 4.0), Vector2(2.4, 4.8), Vector2(0.0, 5.0),
		], 0.12, Vector3(0.9 * side, 0.5, 0.0), body)
		fin.rotation.z += deg_to_rad(-20.0) * side

	# 姿勢制御スラスタ。機首の上下左右と翼端に置く。見た目は小さな箱。
	var rcs := {
		"RcsNoseUp": Vector3(0, 0.6, -4.5), "RcsNoseDown": Vector3(0, -0.6, -4.5),
		"RcsNoseL": Vector3(-0.6, 0, -4.5), "RcsNoseR": Vector3(0.6, 0, -4.5),
		"RcsWingL": Vector3(-5.0, -0.2, 3.2), "RcsWingR": Vector3(5.0, -0.2, 3.2),
	}
	for key in rcs:
		_box(key + "Pod", Vector3(0.3, 0.3, 0.3), rcs[key], dark)
		_marker(key, rcs[key])

	# 脚。宇宙では引き込む想定だが、今は出したまま。
	_box("NoseStrut", Vector3(0.14, 1.0, 0.14), Vector3(0, -1.1, -3.0), dark)
	_box("NoseSkid", Vector3(0.4, 0.12, 0.8), Vector3(0, -1.6, -3.0), dark)
	for side in [-1.0, 1.0]:
		_box("MainStrut", Vector3(0.16, 1.0, 0.16), Vector3(1.6 * side, -1.1, 2.0), dark)
		_box("MainSkid", Vector3(0.5, 0.12, 1.4), Vector3(1.6 * side, -1.6, 2.0), dark)
	_ground_y = -1.66

	_marker("Cockpit", Vector3(0, 0.95, -2.8))


# --- 部品 -------------------------------------------------------------------

func _mat(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.55
	m.metallic = 0.2
	return m


func _glass() -> StandardMaterial3D:
	var m := _mat(Color(0.24, 0.6, 0.72))
	m.metallic = 0.6
	m.roughness = 0.12
	return m


func _add(node: Node3D, parent: Node) -> Node3D:
	(parent if parent != null else self).add_child(node)
	return node


func _mesh(node_name: String, mesh: Mesh, pos: Vector3, material: Material, parent: Node = null) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	mi.position = pos
	mi.material_override = material
	_add(mi, parent)
	return mi


func _box(node_name: String, size: Vector3, pos: Vector3, material: Material, parent: Node = null) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	return _mesh(node_name, mesh, pos, material, parent)


func _sphere(node_name: String, radius: float, pos: Vector3, material: Material) -> MeshInstance3D:
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	mesh.radial_segments = 16
	mesh.rings = 8
	return _mesh(node_name, mesh, pos, material)


## 機軸(Z)方向の円柱。front_r が機首側(-Z)、back_r が後ろ側の半径。0 にすると円錐。
func _cyl_z(node_name: String, front_r: float, back_r: float, length: float, pos: Vector3, material: Material, parent: Node = null) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	# CylinderMesh は +Y が top。X 軸まわりに -90 度回すと top が -Z(機首側)へ向く。
	mesh.top_radius = front_r
	mesh.bottom_radius = back_r
	mesh.height = length
	mesh.radial_segments = 16
	mesh.rings = 1
	var mi := _mesh(node_name, mesh, pos, material, parent)
	mi.rotation_degrees = Vector3(-90, 0, 0)
	return mi


## 車輪。軸を X に向けた円柱。
func _wheel(node_name: String, radius: float, width: float, pos: Vector3, material: Material) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = width
	mesh.radial_segments = 12
	mesh.rings = 1
	var mi := _mesh(node_name, mesh, pos, material)
	mi.rotation_degrees = Vector3(0, 0, 90)
	return mi


func _marker(node_name: String, pos: Vector3) -> Marker3D:
	var m := Marker3D.new()
	m.name = node_name
	m.position = pos
	add_child(m)
	return m


## 翼のような水平の板。outline は右半分の平面形 (x = 右, y = 後ろ(+Z)) を
## 凸多角形の頂点順に並べたもの。mirror なら左右対称に左半分も作る。
func _plate(node_name: String, outline: Array, thickness: float, pos: Vector3, material: Material, mirror: bool) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_extrude(st, outline, thickness, 1.0)
	if mirror:
		_extrude(st, outline, thickness, -1.0)
	st.generate_normals()
	return _mesh(node_name, st.commit(), pos, material)


## 垂直の板(垂直尾翼)。outline の x を高さ(上向き)、y を前後(+Z が後ろ)とする。
func _fin(node_name: String, outline: Array, thickness: float, pos: Vector3, material: Material) -> MeshInstance3D:
	var mi := _plate(node_name, outline, thickness, pos, material, false)
	# Z 軸まわりに +90 度回すと、板の +X が +Y(上)を向く。
	mi.rotation_degrees = Vector3(0, 0, 90)
	return mi


## 凸多角形を y 方向に厚み thickness で押し出す。side = -1 で x を反転した鏡像を作る。
## JP: 鏡像にすると頂点の回る向きが逆になり、面の表裏(巻き順)が反転して消える
## (元プロジェクトの SPEC.md 8.22)。符号付き面積で向きをそろえてから三角形を張る。
func _extrude(st: SurfaceTool, outline: Array, thickness: float, side: float) -> void:
	var pts: Array[Vector2] = []
	for p in outline:
		pts.append(Vector2(p.x * side, p.y))
	var area := 0.0
	for i in pts.size():
		var a := pts[i]
		var b := pts[(i + 1) % pts.size()]
		area += a.x * b.y - b.x * a.y
	if area < 0.0:
		pts.reverse()
	var h := thickness * 0.5
	var n := pts.size()
	# 上面と下面(扇形に三角形分割)。
	for i in range(1, n - 1):
		_tri(st, _v(pts[0], h), _v(pts[i + 1], h), _v(pts[i], h))
		_tri(st, _v(pts[0], -h), _v(pts[i], -h), _v(pts[i + 1], -h))
	# 側面。
	for i in n:
		var a := pts[i]
		var b := pts[(i + 1) % n]
		_tri(st, _v(a, h), _v(b, h), _v(b, -h))
		_tri(st, _v(a, h), _v(b, -h), _v(a, -h))


func _v(p: Vector2, y: float) -> Vector3:
	return Vector3(p.x, y, p.y)


func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3) -> void:
	st.add_vertex(a)
	st.add_vertex(b)
	st.add_vertex(c)
