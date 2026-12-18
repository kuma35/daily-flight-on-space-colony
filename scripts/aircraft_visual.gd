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
## 守ってほしい向き(ゲームの約束。Godot の前方): 機首が -Z、上が +Y、右が +X。原点は機体の中心付近。
## (glTF の標準の前方は +Z なので、モデルによっては、自機の外観では rig.json の yaw_deg 180 が要る。)
## **他者のモデルを使うときは、出所とライセンスを確かめ、AIRCRAFT.md の「使用モデルの出典」と CREDITS.md に書く**。
## ゲームのファイルはリポジトリに入れない(user:// に置く)ので、実行時に GLTFDocument で読む(取り込み設定は要らない)。

## 機体の全長(m)。F-16C の実機の値。
const TARGET_LENGTH := 15.06
const DEFAULT_MODEL := "user://models/enemy.glb"
const AircraftModel := preload("res://scripts/aircraft_model.gd")
const AircraftRig := preload("res://scripts/aircraft_rig.gd")
const AircraftAirbrake := preload("res://scripts/aircraft_airbrake.gd")
## 機体のフォルダを置く場所(リポジトリの外)。検査が、別の場所に差し替える。
static var models_dir := "user://models"
## 自作のジェット機の脚を見分ける高さ(m。機体の座標)。上端がこれより下の部品は脚(インテークの上端は -0.48、主脚の支柱の上端は -0.75)。
const GEAR_TOP_Y := -0.6


## モデルを読み込んで、全長を TARGET_LENGTH に合わせた Node3D を返す。ファイルが無い・読めないときは、自作のジェット機。
## 戻り値の "loaded" は、ファイルのモデルを読めたか(false = 自作のモデル。検査用)。
static func create(path := DEFAULT_MODEL) -> Dictionary:
	var node := _load_glb(path)
	if node != null:
		return {"node": _fit(node), "loaded": true}
	return {"node": builtin_jet(), "loaded": false}


## 機体のフォルダ(`<models_dir>/<名前>/`)から、舵面つきの外観を作る。自機の外観用(2026-11-20)。
## JP: フォルダの中身: モデル(`model.glb`、無ければ `model.gltf`・`scene.gltf`・最初に見つかった .glb / .gltf)と、
## 舵面の対応表 `rig.json`(aircraft_rig.gd)。**フォルダが無い・名前が空・モデルを読めないときは、自作のジェット機**(動翼は動かない)。
## 戻り値: {"node": Node3D, "loaded": bool, "rig": AircraftRig か null, "gear": Array[Node3D]}。rig.json が無いモデルは、静止した外観(rig = null)。
## "gear_bottom_y" = 脚の最も低い点の、外観の中心からの高さ(m。脚が無ければ INF)。
## "gear_up" = 脚を上げたときだけ見えるノード(rig.json の `patches`。脚庫のくぼみを埋める板)。
## "gear" = 脚を出したときだけ見えるノード(空港 段階 2。自作のジェット機は、脚の部品をまとめた 1 つ。モデルは rig.json の `gear`)。最初は見えない(脚が上がった姿)。
## ユーザーのモデルは、リポジトリに入れない。いつでも消去・差し替えできる(フォルダごと)。
static func create_rigged(name: String, length := TARGET_LENGTH) -> Dictionary:
	var dir := model_dir(name)
	if dir == "":
		return _builtin_with_gear()
	var file := _model_file(dir)
	var node := _load_glb(file) if file != "" else null
	if node == null:
		return _builtin_with_gear()
	var rig = null
	var rig_data := {}
	var rig_path := dir.path_join("rig.json")
	if FileAccess.file_exists(rig_path):
		var json := JSON.new()        # parse_string はエラーを engine のエラーとして出すので、JSON を直接使う(警告だけにする)
		if json.parse(FileAccess.get_file_as_string(rig_path)) == OK and typeof(json.data) == TYPE_DICTIONARY:
			rig_data = json.data
			rig = AircraftRig.attach(node, json.data)
		else:
			push_warning("rig.json を読めない: %s" % rig_path)
	var holder := _fit(node, length)
	if rig_data.has("chase_min_m"):                # 追尾視点のズームで、寄れる最小のカメラ距離(m)。既定(外接球の外)を置き換える
		holder.set_meta(&"chase_min_m", float(rig_data["chase_min_m"]))
	var gear: Array[Node3D] = []
	var gear_up: Array[Node3D] = []
	if rig != null:
		gear = rig.gear_nodes
		gear_up = rig.gear_up_nodes
	var airbrake = null                        # 外観のメッシュから切り出したエアブレーキの板(rig.json の airbrake。無ければ null = コードで足す板)
	if typeof(rig_data.get("airbrake", null)) == TYPE_DICTIONARY:
		airbrake = AircraftAirbrake.attach(holder, rig_data["airbrake"])
	if typeof(rig_data.get("prop_carve", null)) == TYPE_DICTIONARY:        # モデルのプロペラの三角形を取り除く(代わりの羽根は、諸元の `prop` で足す)
		remove_prop_mesh(holder, rig_data["prop_carve"])
	return {"node": holder, "loaded": true, "rig": rig, "gear": gear, "gear_up": gear_up, "gear_bottom_y": gear_bottom_y(holder, gear), "airbrake": airbrake}


## 自作のジェット機(脚つき)。脚の部品は「Gear」の 1 つのノードにまとめ、最初は隠す(脚を出したときに見せる)。
static func _builtin_with_gear() -> Dictionary:
	var node := builtin_jet(true)
	var gear: Array[Node3D] = []
	var g := node.find_child("Gear", true, false)
	if g is Node3D:
		(g as Node3D).visible = false
		gear.append(g as Node3D)
	return {"node": node, "loaded": false, "rig": null, "gear": gear, "gear_bottom_y": gear_bottom_y(node, gear)}


## 外観に無い主脚を、車輪の位置(機体軸。x 前・y 右・z 下。原点 = 重心)に合わせて足す(支柱と車輪の簡単な形。出す・仕舞うアニメは無く、表示の切り替えだけ)。
## wheels = 諸元の車輪(`pos` は Vector3)、names = 描く車輪の名前、offset = 外観の中心の、機体軸での位置(x, z)。戻り値は、最初は隠した 「Gear」のノード(holder の子)。
static func add_drawn_gear(holder: Node3D, wheels: Array, names: Array, offset: Vector2) -> Node3D:
	var gear := Node3D.new()
	gear.name = "DrawnGear"
	gear.visible = false
	var mat := _body_material()
	for w in wheels:
		if not names.has(w["name"]):
			continue
		var p: Vector3 = w["pos"]
		var radius := 0.33
		var top_z := 0.45                                             # 支柱の付け根 = 翼の下面(機体軸 z)
		var centre := _body_to_holder(Vector3(p.x, p.y, p.z - radius), offset)
		var attach := _body_to_holder(Vector3(p.x, p.y, top_z), offset)
		var tyre := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = radius
		cyl.bottom_radius = radius
		cyl.height = 0.22
		tyre.mesh = cyl
		tyre.material_override = mat
		tyre.position = centre
		tyre.rotation = Vector3(0.0, 0.0, PI * 0.5)                   # 軸を左右(X)に
		gear.add_child(tyre)
		var strut := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.12, attach.y - centre.y, 0.22)
		strut.mesh = box
		strut.material_override = mat
		strut.position = Vector3(centre.x, 0.5 * (attach.y + centre.y), centre.z)
		gear.add_child(strut)
	holder.add_child(gear)
	return gear


## 足した部品(脚・プロペラ)の色: 機体と同じ色(外観モデルの地の色に合わせた近似)。
static func _body_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.84, 0.82, 0.76)
	mat.roughness = 0.8
	return mat


## プロペラの羽根(スロットル 0 のときに見せる)。ハブ hub(機体軸の x, z)に、直径 diameter の n 枚を、真上から等間隔(3 枚なら 0°・120°・240°)に並べる。
## JP: 外観の半透明の円盤(`VINT`)は、スロットルが 0 でないときの絵。戻り値: {"blades": Node3D(最初は隠す), "disc": 円盤のノードか null}。
static func add_prop_blades(holder: Node3D, hub: Vector2, diameter: float, n: int, offset: Vector2, angle_deg := 0.0, color := Color(-1.0, 0.0, 0.0)) -> Dictionary:
	var blades := Node3D.new()
	blades.name = "PropBlades"
	blades.visible = false
	blades.position = _body_to_holder(Vector3(hub.x, 0.0, hub.y), offset)
	var mat := _body_material()
	if color.r >= 0.0:                                                  # 色の指定(木のプロペラの濃い茶色など)。無ければ、機体と同じ色
		mat.albedo_color = color
	var r := diameter * 0.5
	var root := 0.12
	for k in n:
		var arm := Node3D.new()
		arm.rotation = Vector3(0.0, 0.0, deg_to_rad(angle_deg + 360.0 * k / n))        # 機首から見て、真上から時計回りに angle_deg(10 時の位置 = −60°。等間隔に n 枚)
		var blade := MeshInstance3D.new()
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		# 根元の幅 0.22 m・先端の幅 0.12 m の、薄い台形(厚さ 0.03 m の箱)
		var w0 := 0.11
		var w1 := 0.06
		var hz := 0.015
		var pts := [Vector3(-w0, root, -hz), Vector3(w0, root, -hz), Vector3(w1, r, -hz), Vector3(-w1, r, -hz),
			Vector3(-w0, root, hz), Vector3(w0, root, hz), Vector3(w1, r, hz), Vector3(-w1, r, hz)]
		var quads := [[0, 1, 2, 3], [5, 4, 7, 6], [4, 0, 3, 7], [1, 5, 6, 2], [3, 2, 6, 7], [4, 5, 1, 0]]
		for q in quads:
			for i in [0, 1, 2, 0, 2, 3]:
				st.add_vertex(pts[q[i]])
		st.generate_normals()
		blade.mesh = st.commit()
		blade.material_override = mat
		arm.add_child(blade)
		blades.add_child(arm)
	holder.add_child(blades)
	var disc = holder.find_child("VINT*", true, false)
	if disc == null:                                                     # 外観に回転の円盤が無いモデル: 羽根と同じ色の、半透明の円盤を足す(スロットルが 0 でないとき)
		var dm := MeshInstance3D.new()
		dm.name = "PropDisc"
		var cyl := CylinderMesh.new()
		cyl.top_radius = r
		cyl.bottom_radius = r
		cyl.height = 0.02
		dm.mesh = cyl
		var dmat := StandardMaterial3D.new()
		dmat.albedo_color = Color(mat.albedo_color.r, mat.albedo_color.g, mat.albedo_color.b, 0.3)
		dmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		dmat.cull_mode = BaseMaterial3D.CULL_DISABLED
		dm.material_override = dmat
		dm.rotation = Vector3(PI * 0.5, 0.0, 0.0)                          # 円筒の軸(Y)を、機首の向き(Z)へ
		holder.add_child(dm)
		dm.position = blades.position
		dm.visible = false
		disc = dm
	return {"blades": blades, "disc": disc}


## ヘリのロータ(主ロータ = 軸が上、テールロータ = 軸が右)。ハブ hub(機体軸の (x, y, z)。原点 = 重心)に、直径 diameter の n 枚の羽根と、半透明の円盤を足す。
## JP: 戻り値 {"spinner": 回すノード(軸まわりに回す), "axis": 回転軸(外観の局所), "disc": 円盤のノード}。羽根は、台形でなく薄い長方形(翼弦 chord)。回転は、場面が毎フレーム `spinner.basis` を回す。
static func add_rotor(holder: Node3D, hub: Vector3, diameter: float, n: int, axis_name: String, chord: float, color: Color, offset: Vector2) -> Dictionary:
	var main := axis_name == "up"
	var spinner := Node3D.new()
	spinner.name = "RotorMain" if main else "RotorTail"
	spinner.position = _body_to_holder(hub, offset)
	var mat := _body_material()
	if color.r >= 0.0:
		mat.albedo_color = color
	var r := diameter * 0.5
	for k in n:
		var arm := Node3D.new()
		var blade := MeshInstance3D.new()
		var box := BoxMesh.new()
		if main:
			box.size = Vector3(r - 0.3, 0.04, chord)                # 水平面(XZ)の、+X 向きの羽根
			blade.position = Vector3(0.3 + (r - 0.3) * 0.5, 0.0, 0.0)
			arm.rotation = Vector3(0.0, deg_to_rad(360.0 * k / n), 0.0)
		else:
			box.size = Vector3(0.04, r - 0.1, chord)                # 垂直面(YZ)の、+Y 向きの羽根
			blade.position = Vector3(0.0, 0.1 + (r - 0.1) * 0.5, 0.0)
			arm.rotation = Vector3(deg_to_rad(360.0 * k / n), 0.0, 0.0)
		blade.mesh = box
		blade.material_override = mat
		arm.add_child(blade)
		spinner.add_child(arm)
	var disc := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = r
	cyl.bottom_radius = r
	cyl.height = 0.02
	disc.mesh = cyl
	var dmat := StandardMaterial3D.new()
	dmat.albedo_color = Color(mat.albedo_color.r, mat.albedo_color.g, mat.albedo_color.b, 0.22)
	dmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	dmat.cull_mode = BaseMaterial3D.CULL_DISABLED
	disc.material_override = dmat
	if not main:
		disc.rotation = Vector3(0.0, 0.0, PI * 0.5)                # 円筒の軸(Y)を、左右(X)へ
	disc.visible = false
	spinner.add_child(disc)                                          # 円盤は軸まわりの対称なので、spinner と一緒に回しても同じ見た目
	holder.add_child(spinner)
	return {"spinner": spinner, "axis": Vector3.UP if main else Vector3.RIGHT, "disc": disc}


## モデルのメッシュに含まれるプロペラの三角形を、取り除く(代わりの羽根を `add_prop_blades` で足すため)。
## JP: cfg(モデルの rig.json の `prop_carve`): {"node": メッシュのノード名, "axis": [x, y](プロペラの軸の位置。holder の座標。機首 −Z・上 +Y)、"z_max": この z(m)より前(−Z 側)の三角形だけ、"r_min": 軸からこの距離(m)より外の三角形だけ(中心のハブは残す)、"r_ring"(任意): この距離より外の三角形は、z によらず取り除く(カウルのリングは、z_max より後ろ・r_ring の内側にあるので残る)}。
## 三角形の重心で決める。戻り値は、取り除いた三角形の数(0 = 何もしなかった。警告を出す)。
static func remove_prop_mesh(holder: Node3D, cfg: Dictionary) -> int:
	var mi := holder.find_child(str(cfg.get("node", "")), true, false) as MeshInstance3D
	var axis: Array = cfg.get("axis", [])
	if mi == null or mi.mesh == null or axis.size() != 2 or not (cfg.has("z_max") and cfg.has("r_min")):
		push_warning("prop_carve: ノードか範囲の指定が不正: %s" % str(cfg))
		return 0
	var rel: Transform3D = AircraftAirbrake._rel_transform(mi, holder)
	var z_max := float(cfg["z_max"])
	var r_min := float(cfg["r_min"])
	var r_ring := float(cfg.get("r_ring", INF))                           # この半径(m)より外の三角形は、z によらず取り除く(カウルのリングの外。羽根の根元以外の部分)
	var ax := Vector2(float(axis[0]), float(axis[1]))
	var out := ArrayMesh.new()
	var removed := 0
	var src: Mesh = mi.mesh
	for s in src.get_surface_count():
		var arr: Array = src.surface_get_arrays(s)
		var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		if idx.is_empty():
			out.add_surface_from_arrays(src.surface_get_primitive_type(s), arr)
			out.surface_set_material(out.get_surface_count() - 1, src.surface_get_material(s))
			continue
		var keep := PackedInt32Array()
		for t in idx.size() / 3:
			var c: Vector3 = (rel * vs[idx[t * 3]] + rel * vs[idx[t * 3 + 1]] + rel * vs[idx[t * 3 + 2]]) / 3.0
			var rr := Vector2(c.x - ax.x, c.y - ax.y).length()
			if rr > r_min and (c.z < z_max or rr > r_ring):
				removed += 1
			else:
				keep.append(idx[t * 3])
				keep.append(idx[t * 3 + 1])
				keep.append(idx[t * 3 + 2])
		AircraftAirbrake._add_surface(out, arr, keep, src.surface_get_material(s), src.surface_get_primitive_type(s), true)
	if removed == 0:
		push_warning("prop_carve: 範囲の中に三角形が無い: %s" % str(cfg))
		return 0
	mi.mesh = out
	return removed


## 機体軸の点を、外観(holder)の座標へ。外観は 前 = −Z・上 = +Y・右 = +X。offset = 外観の中心の、機体軸での (x, z)。
static func _body_to_holder(p: Vector3, offset: Vector2) -> Vector3:
	return Vector3(p.y, -(p.z - offset.y), -(p.x - offset.x))


## 機体の名前のフォルダ(存在するときだけ。名前が空・不正・フォルダが無いときは "")。
static func model_dir(name: String) -> String:
	if not is_valid_name(name):
		return ""
	var dir := models_dir.path_join(name)
	return dir if DirAccess.dir_exists_absolute(dir) else ""


## 機体の名前として使えるか(空でなく、パスの区切り・「.」始まりを含まない。フォルダの外へ出ないため)。
static func is_valid_name(name: String) -> bool:
	return name != "" and not name.begins_with(".") and not name.contains("/") and not name.contains("\\") and not name.contains(":")


## 選べる機体の名前の一覧(`models_dir` の下の、モデルのあるフォルダ)。並びは名前順。
static func list_models() -> PackedStringArray:
	var out := PackedStringArray()
	if not DirAccess.dir_exists_absolute(models_dir):                # モデルの置き場が無い(既定の状態)ときは、空の一覧(エラーを出さない)
		return out
	for d in DirAccess.get_directories_at(models_dir):
		if is_valid_name(d) and _model_file(models_dir.path_join(d)) != "":
			out.append(d)
	out.sort()
	return out


## フォルダの中のモデルのファイル(無ければ "")。
static func _model_file(dir: String) -> String:
	for n in ["model.glb", "model.gltf", "scene.gltf", "scene.glb"]:
		if FileAccess.file_exists(dir.path_join(n)):
			return dir.path_join(n)
	var names := DirAccess.get_files_at(dir)
	names.sort()
	for f in names:
		if f.ends_with(".glb") or f.ends_with(".gltf"):
			return dir.path_join(f)
	return ""


## 自作の粗いジェット機(aircraft_model.gd の JET。F-16 程度の大きさ)。脚を外し(keep_gear = true なら、「Gear」の 1 つのノードにまとめて残し)、全長を TARGET_LENGTH に合わせる。
static func builtin_jet(keep_gear := false) -> Node3D:
	var jet := Node3D.new()
	jet.set_script(AircraftModel)
	jet.kind = AircraftModel.Kind.JET
	jet._rebuild()                        # 木に入る前に組み立てる(_ready を待たない)
	var gear_holder: Node3D = null
	if keep_gear:
		gear_holder = Node3D.new()
		gear_holder.name = "Gear"
	for c in jet.get_children():
		# JP: 脚(支柱・車輪)は、胴体より下にだけある部品(上端が GEAR_TOP_Y より下)。名前では拾えない(左右 2 つ目は自動の名前になる)。
		var b := _bounds(c, Transform3D.IDENTITY)
		if c is Marker3D or (c is MeshInstance3D and b.position.y + b.size.y < GEAR_TOP_Y):
			jet.remove_child(c)
			if gear_holder != null and c is MeshInstance3D:
				gear_holder.add_child(c)
			else:
				c.free()
	jet.set_script(null)                  # 複製(duplicate)のたびに作り直さないよう、スクリプトを外して形だけ残す
	var fitted := _fit(jet)               # 大きさ・中心は、脚を外した形で決める(隠した脚を含めると、機体全体が 0.6 m ずれる。critic の実測)
	if gear_holder != null:
		jet.add_child(gear_holder)        # 脚は、あとから元の位置(機体の座標)へ戻す
	return fitted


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


## 脚(gear_nodes)の最も低い点の、外観の座標(holder の座標。原点 = 外観の中心)での高さ y(m。負 = 中心より下)。脚が無ければ INF。
## 脚を出した外観を、車輪の接地点に合わせて動かす(`f16_scene.gd`)ために使う。隠れていても、形から求める。
static func gear_bottom_y(holder: Node3D, gear_nodes: Array) -> float:
	if holder == null or holder.get_child_count() == 0 or not (holder.get_child(0) is Node3D):
		return INF
	var model := holder.get_child(0) as Node3D
	var low := INF
	for g in gear_nodes:
		if not is_instance_valid(g):
			continue
		var parent_xf := model.transform
		var par: Node = (g as Node).get_parent()
		if par is Node3D and par != model:
			parent_xf = model.transform * AircraftRig._xf_in(model, par as Node3D)
		var box := _bounds(g, parent_xf)
		if box.size != Vector3.ZERO:
			low = minf(low, box.position.y)
	return low


## 全長(Z 方向の大きさ)を length(既定 TARGET_LENGTH。機種ごとの全長は、諸元の `length_m`)に合わせて、全体の中心を原点にする。
static func _fit(model: Node3D, length := TARGET_LENGTH) -> Node3D:
	var box := _bounds(model, Transform3D.IDENTITY)
	var holder := Node3D.new()
	holder.add_child(model)
	if box.size.z < 0.001:
		return holder
	var s := length / box.size.z
	model.scale = Vector3.ONE * s
	model.position = -box.get_center() * s
	holder.set_meta(&"radius", (box.size * s).length() * 0.5)       # 外接球の半径(m)。追尾視点のズームの、寄る限界に使う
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
