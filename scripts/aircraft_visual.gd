class_name AircraftVisual
extends RefCounted
## 機体の外観(3D モデル)。既定は、このプロジェクトで作った粗いジェット機(`aircraft_model.gd` の JET)。
##
## JP: **既定の外観は自作の粗いモデル**(箱・円柱・板の組み合わせ。他者の素材を使わないので、ライセンスの条件が無い)。
## 2026-11-13 に、Sketchfab の「F16-C Falcon」(出所を確認できず、流用の疑いが残る)から差し替えた(AIRCRAFT.md)。
## 外観は**差し替えられる**(ユーザー要望 2026-11-06)。差し替えるには、次のどちらか:
##   1. `user://models/enemy.glb` に、使いたいモデルの .glb を置く(あれば、それを読む。無ければ自作のモデル)。
##   2. 呼び出し側(敵機)の `model_path` を、別のファイルへ変える。
## どちらも、コードは変えない。読み込んだモデルは、**全長を TARGET_LENGTH に自動で合わせる**(大きさの違うモデルも、そのまま使える)。
## 守ってほしい向き(glTF の標準): 機首が -Z、上が +Y、右が +X。原点は機体の中心付近。
## **他者のモデルを使うときは、出所とライセンスを確かめ、AIRCRAFT.md の「使用モデルの出典」と CREDITS.md に書く**。
## ゲームのファイルはリポジトリに入れない(user:// に置く)ので、実行時に GLTFDocument で読む(取り込み設定は要らない)。

## 機体の全長(m)。F-16C の実機の値。
const TARGET_LENGTH := 15.06
const DEFAULT_MODEL := "user://models/enemy.glb"
const AircraftModel := preload("res://scripts/aircraft_model.gd")
## 自作のジェット機の脚を見分ける高さ(m。機体の座標)。上端がこれより下の部品は脚(インテークの上端は -0.48、主脚の支柱の上端は -0.75)。
const GEAR_TOP_Y := -0.6


## モデルを読み込んで、全長を TARGET_LENGTH に合わせた Node3D を返す。ファイルが無い・読めないときは、自作のジェット機。
## 戻り値の "loaded" は、ファイルのモデルを読めたか(false = 自作のモデル。検査用)。
static func create(path := DEFAULT_MODEL) -> Dictionary:
	var node := _load_glb(path)
	if node != null:
		return {"node": _fit(node), "loaded": true}
	return {"node": builtin_jet(), "loaded": false}


## 自作の粗いジェット機(aircraft_model.gd の JET。F-16 程度の大きさ)。脚を外し、全長を TARGET_LENGTH に合わせる。
static func builtin_jet() -> Node3D:
	var jet := Node3D.new()
	jet.set_script(AircraftModel)
	jet.kind = AircraftModel.Kind.JET
	jet._rebuild()                        # 木に入る前に組み立てる(_ready を待たない)
	for c in jet.get_children():
		# JP: 脚(支柱・車輪)は、胴体より下にだけある部品(上端が GEAR_TOP_Y より下)。名前では拾えない(左右 2 つ目は自動の名前になる)。
		var b := _bounds(c, Transform3D.IDENTITY)
		if c is Marker3D or (c is MeshInstance3D and b.position.y + b.size.y < GEAR_TOP_Y):
			jet.remove_child(c)
			c.free()
	jet.set_script(null)                  # 複製(duplicate)のたびに作り直さないよう、スクリプトを外して形だけ残す
	return _fit(jet)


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
		scene.free()                      # 根が Node3D でないモデルは使えない(解放して、自作のジェット機へ)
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
