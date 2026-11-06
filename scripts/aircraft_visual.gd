class_name AircraftVisual
extends RefCounted
## 機体の外観(3D モデル)を読み込む。ファイルが無い・読めないときは、仮の簡単な形に切り替える。
##
## JP: 外観モデルは**差し替えられる**ようにしてある(ユーザー要望 2026-11-06)。差し替えるには、次のどちらか:
##   1. `user://models/` の同じ名前のファイル(`F16-C_Falcon.glb`)を、別のモデルの .glb に置き換える。
##   2. 呼び出し側(敵機)の `model_path` を、別のファイルへ変える。
## どちらも、コードは変えない。読み込んだモデルは、**全長を TARGET_LENGTH に自動で合わせる**(大きさの違うモデルも、そのまま使える)。
## 守ってほしい向き(glTF の標準): 機首が -Z、上が +Y、右が +X。原点は機体の中心付近。違うモデルは、Blender で直す
## (`tools/models/blend_to_glb_f16c.py` が例)。使ったモデルの出典は AIRCRAFT.md の「使用モデルの出典」に書く。
## ゲームのファイルはリポジトリに入れない(user:// に置く)ので、実行時に GLTFDocument で読む(取り込み設定は要らない)。

## 機体の全長(m)。F-16C の実機の値。
const TARGET_LENGTH := 15.06
const DEFAULT_MODEL := "user://models/F16-C_Falcon.glb"


## モデルを読み込んで、全長を TARGET_LENGTH に合わせた Node3D を返す。読めなければ、仮の形。
## 戻り値の "loaded" は、実際にモデルを読めたか(検査用)。
static func create(path := DEFAULT_MODEL) -> Dictionary:
	var node := _load_glb(path)
	if node != null:
		return {"node": _fit(node), "loaded": true}
	return {"node": placeholder(), "loaded": false}


static func _load_glb(path: String) -> Node3D:
	if not FileAccess.file_exists(path):
		return null
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file(path, state) != OK:
		push_warning("モデルを読めない: %s" % path)
		return null
	var scene := doc.generate_scene(state)
	if scene is Node3D:
		return scene as Node3D
	if scene != null:
		scene.free()                      # 根が Node3D でないモデルは使えない(解放して、仮の形へ)
	return null


## 全長(Z 方向の大きさ)を TARGET_LENGTH に合わせて、全体の中心を原点にする。
static func _fit(model: Node3D) -> Node3D:
	var box := _bounds(model, Transform3D.IDENTITY)
	var holder := Node3D.new()
	holder.add_child(model)
	if box.size.z < 0.001:
		return holder
	var s := TARGET_LENGTH / box.size.z
	model.scale = Vector3.ONE * s
	model.position = -box.get_center() * s
	return holder


## 子のメッシュを全部合わせた大きさ(ノードが木に入る前でも計算できるよう、変換を自分でたどる)。
static func _bounds(node: Node, parent_xf: Transform3D) -> AABB:
	var xf := parent_xf
	if node is Node3D:
		xf = parent_xf * (node as Node3D).transform
	var box := AABB()
	var have := false
	if node is MeshInstance3D:
		box = xf * (node as MeshInstance3D).get_aabb()
		have = true
	for c in node.get_children():
		var cb := _bounds(c, xf)
		if cb.size != Vector3.ZERO:
			box = cb if not have else box.merge(cb)
			have = true
	return box


## 仮の簡単な形(円柱の胴体、箱の主翼・尾翼)。向きと大きさは、モデルと同じ(機首 -Z、全長 TARGET_LENGTH、翼幅 約 9.6 m)。
static func placeholder() -> Node3D:
	var root := Node3D.new()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.55, 0.58, 0.62)
	mat.metallic = 0.3
	mat.roughness = 0.6
	var body := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.7
	cyl.bottom_radius = 0.9
	cyl.height = TARGET_LENGTH
	body.mesh = cyl
	body.rotation_degrees = Vector3(90.0, 0.0, 0.0)         # 円柱の軸(Y)を、機体の前後(Z)へ
	root.add_child(body)
	_box(root, Vector3(9.6, 0.15, 3.2), Vector3(0.0, 0.0, 1.5), mat)       # 主翼
	_box(root, Vector3(4.0, 0.12, 1.8), Vector3(0.0, 0.0, 6.2), mat)       # 水平尾翼
	_box(root, Vector3(0.12, 2.6, 2.4), Vector3(0.0, 1.5, 5.8), mat)       # 垂直尾翼
	for n in root.get_children():
		if n is MeshInstance3D:
			(n as MeshInstance3D).material_override = mat
	return root


static func _box(parent: Node3D, size: Vector3, pos: Vector3, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = pos
	mi.material_override = mat
	parent.add_child(mi)
