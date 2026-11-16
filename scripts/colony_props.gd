extends Node3D
## Buildings, roads and bridges on the land sector.
##
## JP: 陸地セクタA(部屋のある区画)の郊外の居住区と、採光窓セクタに架かる橋を生成する
## (元プロジェクトの SPEC.md 8.8 / 8.9)。内壁と同じくスクリプト生成で、シーンには手置きしない。
##
## 内壁の地面そのものは当たり判定を持たない(数式で解く)が、ここで作る建物と橋は
## 通常の StaticBody3D を持つ。数が知れているので普通にコライダを置いてよい。

## 部屋に対応する家の位置。陸地セクタAの中央。
const HOME_ANGLE := 0.0
const HOME_AXIAL := 0.0

## 住宅を散らす範囲。家を中心とした軸方向の広がり(m)と円周方向の広がり(度)。
const DISTRICT_AXIAL := 1000.0
const DISTRICT_ANGLE := 9.5
const HOUSE_COUNT := 80
const SCATTER_SEED := 20260828

## 道の見た目。
const ROAD_WIDTH := 9.0
const ROAD_LIFT := 0.12
## 円周方向の道の分割数。内壁(colony_shell.gd の CIRCUM_SEGMENTS)と同じ刻みにする。
## JP: 刻みがずれると、道と内壁で三角形の中央の膨らみ方が変わって道が地面に潜る。
const RING_ROAD_SEGMENTS := 120
## 軸方向の道を通す円周方向の位置(度)。
const AXIAL_ROAD_ANGLES := [-6.0, 0.0, 6.0]
const AXIAL_ROAD_REACH := 1200.0

## 橋。幅は ColonyPhysics.BRIDGE_HALF_WIDTH の2倍にそろえる。
const BRIDGE_LIFT := 0.15
const BRIDGE_SEGMENTS := 90
const RAILING_HEIGHT := 1.2
const RAILING_THICKNESS := 0.35

const Collision = preload("res://scripts/colony_collision.gd")
const LoadTimer = preload("res://scripts/load_timer.gd")
const TerrainBuildingsScript = preload("res://scripts/terrain_buildings.gd")
const BuildingGroundScript = preload("res://scripts/building_ground.gd")
const TerrainLod2Script = preload("res://scripts/terrain_lod2.gd")
const HiddenScript = preload("res://scripts/hidden_buildings.gd")

## 地形のセクタの建物を、軸方向にこの長さ(m)ごとの塊(MultiMesh)に分ける(視錐台カリングのため)。
const TERRAIN_BUILDING_CHUNK := 3000.0
## 地形の建物の色(昼)。夜は、この色を自己発光させる(`set_building_glow`)。
const TERRAIN_BUILDING_COLOR := Color(0.86, 0.84, 0.79)

## 描かない建物(屋内の場面で、部屋がある建物。窓から外を見るのに、その建物の箱が邪魔になるため)。skip_terrain = その地形のフォルダ名("" = 無し。
## セクタでなく名前で決める: 同じセクタを主張する地形が 2 つあって、片方が捨てられても、別の建物を消さない)、
## skip_index = その地形の buildings.f32 の行番号。`_ready` の前(add_child の前)に設定する。
var skip_terrain := ""
var skip_index := -1

var _terrain_building_material: StandardMaterial3D
## LOD2 の建物(`terrain_lod2.gd`)。_lod2_nodes = 詳細版のメッシュの親ノード、_lod2_box_nodes = その建物を箱で描くノード(切り替えで、どちらか一方だけ見せる)、
## _lod2_materials = 詳細版の材質(夜の発光を掛ける)。
var _lod2_sizes := {}                  # LOD2 の進捗の割り当て用(地形ごとの lod2.json の大きさ)
var _lod2_sizes_known := false
var _lod2_total := 0.0
var _lod2_done := 0.0
var _lod2_nodes: Array = []
var _lod2_box_nodes: Array = []
var _lod2_materials: Array = []

## 飛行の衝突判定のデータ(建物ごとの箱。形式は colony_collision.gd)。建物を作るときに 1 回だけ積む。
var colliders := PackedFloat32Array()
## `colliders` の各建物の出どころ: [地形のフォルダ名, buildings.f32 の行番号]。家・住宅地(地形でない建物)は ["", -1]。ホームの選択(`home_picker.gd`)が使う。
var collider_rows: Array = []
## 非表示にする前の `colliders`(原本。照準の判定・青い目印の大きさに使う)。建物を作り終えたときの複製。
var pick_colliders := PackedFloat32Array()
## 建物(`colliders` の番号 ci)の描画・判定の参照。箱 = [MultiMesh, instance 番号, 元の Transform3D]、LOD2 のホルダー、屋根の地面(BuildingGround)の番号。
var _box_ref := {}
var _lod2_holder := {}
var _ground_index := {}
## "地形:行番号" → ci。地形 → 建物の数(非表示の記録の照合)。
var _row_ci := {}
var _land_counts := {}
## 非表示の建物の ci(値は true)。
var _hidden := {}
## 青い目印(非表示の建物の位置。非表示の選択モードの間だけ)。
var _markers: MultiMeshInstance3D
var _placed: Array = []      # 置いた建物の [底の中心, 平面の外接円の半径]。重なり避けに使う

var _wall_material: StandardMaterial3D
var _roof_material: StandardMaterial3D
var _home_material: StandardMaterial3D
var _home_roof_material: StandardMaterial3D
var _road_material: StandardMaterial3D
var _deck_material: StandardMaterial3D
var _railing_material: StandardMaterial3D
var _ground = null                      # 建物の屋根(building_ground.gd)。地形の建物を作ったときだけ


func _ready() -> void:
	LoadTimer.mark("(ColonyProps の前まで)")
	LoadTimer.progress("建物・道を作成中…", 0.34)
	_make_materials()
	_build_roads()
	_build_bridges()
	if not _is_terrain_sector(0):         # JP: 部屋のあるセクタ 0 が地形(倉敷)のときは、家・住宅地を作らない(地形の建物に置き換わる)
		_build_home()
		_build_district()
	LoadTimer.mark("ColonyProps: 道・橋・家")
	_build_terrain_buildings()
	pick_colliders = colliders.duplicate()        # 原本(Packed 配列は参照で渡るので、複製する)
	_apply_saved_hidden()
	LoadTimer.mark("ColonyProps: 地形の建物(箱・LOD2)")
	LoadTimer.progress("描画の準備中…", 0.94)


func _exit_tree() -> void:
	if _ground != null and ColonyPhysics.buildings == _ground:
		ColonyPhysics.buildings = null


func _make_materials() -> void:
	_wall_material = _flat(Color(0.86, 0.84, 0.79), 0.85)
	_roof_material = _flat(Color(0.36, 0.30, 0.28), 0.9)
	_home_material = _flat(Color(0.80, 0.78, 0.72), 0.85)
	_home_roof_material = _flat(Color(0.86, 0.42, 0.22), 0.8)
	_road_material = _flat(Color(0.30, 0.30, 0.32), 0.95)
	_deck_material = _flat(Color(0.55, 0.55, 0.58), 0.8)
	_railing_material = _flat(Color(0.75, 0.55, 0.32), 0.7)


func _flat(color: Color, roughness: float) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = roughness
	return material


# --- 家と住宅 -------------------------------------------------------------

## 部屋に対応する家。上空から見て自分の家が分かるよう、屋根を目立つ色にする。
func _build_home() -> void:
	var home := Node3D.new()
	home.name = "Home"
	home.transform = ColonyPhysics.surface_transform(HOME_ANGLE, HOME_AXIAL)
	add_child(home)

	# JP: 部屋は10m立方なので、外から見た家もそれに合わせる。
	# 玄関は描かない。屋内へは場所を問わず E で切り替える方針のため(元プロジェクトの SPEC.md 8.13)。
	# 屋根だけ色を変えて、上空から自分の家がどれか見分けられるようにしている。
	home.add_child(_box("Walls", Vector3(11.0, 6.0, 11.0), Vector3(0, 3.0, 0), _home_material, true))
	home.add_child(_box("Roof", Vector3(12.4, 0.8, 12.4), Vector3(0, 6.4, 0), _home_roof_material, true))
	Collision.append_building(colliders, home.transform.origin, home.transform.basis.y, home.transform.basis.x, 11.0, 11.0, 6.8)
	collider_rows.append(["", -1])
	_placed.append([home.transform.origin, 8.0])


## まばらな住宅。家から離れるほど数を減らす。
func _build_district() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = SCATTER_SEED
	for i in HOUSE_COUNT:
		# JP: 中心ほど密になるよう、一様乱数を2乗して原点へ寄せている。
		var axial_t := rng.randf_range(-1.0, 1.0)
		var angle_t := rng.randf_range(-1.0, 1.0)
		var axial := HOME_AXIAL + signf(axial_t) * axial_t * axial_t * DISTRICT_AXIAL
		var deg := HOME_ANGLE + signf(angle_t) * angle_t * angle_t * DISTRICT_ANGLE
		# JP: 家のすぐ隣に建てない。
		if absf(axial - HOME_AXIAL) < 30.0 and absf(deg - HOME_ANGLE) < 0.6:
			continue

		# JP: 飛行機から見て建物らしい大きさ(2026-11-01 ユーザー指示: 幅・奥行き約 50 m、高さ約 100 m)
		var width := rng.randf_range(40.0, 60.0)
		var depth := rng.randf_range(40.0, 60.0)
		var height := rng.randf_range(80.0, 120.0)
		var house := Node3D.new()
		house.name = "House%d" % i
		house.transform = ColonyPhysics.surface_transform(
			deg, axial, 0.0, rng.randf_range(-180.0, 180.0)
		)
		# JP: 建物同士(と家)が重ならないようにする。平面の外接円(半径 = 対角線の半分)が重なる配置は置かない
		var reach := 0.5 * sqrt(width * width + depth * depth)
		var origin := house.transform.origin
		var overlaps := _touches_road(deg, axial, reach)
		for other in _placed:
			if origin.distance_to(other[0]) < reach + other[1] + 5.0:
				overlaps = true
				break
		if overlaps:
			house.free()
			continue
		_placed.append([origin, reach])
		# JP: ビルなので屋根の張り出しや色違いの屋根は付けない(箱ひとつ)
		house.add_child(_box(
			"Walls", Vector3(width, height, depth), Vector3(0, height * 0.5, 0), _wall_material, true
		))
		add_child(house)
		Collision.append_building(colliders, house.transform.origin, house.transform.basis.y, house.transform.basis.x, width, depth, height)
		collider_rows.append(["", -1])


## 建物(平面の外接円の半径 reach)が、道(円周方向の道・軸方向の道)にかかるか。道に建てると歩けなくなるので避ける。
func _touches_road(deg: float, axial: float, reach: float) -> bool:
	const MARGIN := 10.0
	if absf(axial - ColonyPhysics.BRIDGE_AXIAL) < reach + ROAD_WIDTH * 0.5 + MARGIN:
		return true
	if absf(axial) < AXIAL_ROAD_REACH + reach:
		for angle: float in AXIAL_ROAD_ANGLES:
			var arc: float = absf(deg - angle) * PI / 180.0 * ColonyPhysics.RADIUS
			if arc < reach + ROAD_WIDTH * 0.5 + MARGIN:
				return true
	return false


## 箱ひとつ。solid なら当たり判定も付ける。
func _box(
	node_name: String, size: Vector3, offset: Vector3, material: Material, solid: bool
) -> Node3D:
	var mesh_instance := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh_instance.mesh = mesh
	mesh_instance.material_override = material
	mesh_instance.position = offset
	if not solid:
		mesh_instance.name = node_name
		return mesh_instance

	var body := StaticBody3D.new()
	body.name = node_name
	var shape := CollisionShape3D.new()
	shape.name = "Shape"
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	shape.position = offset
	body.add_child(shape)
	body.add_child(mesh_instance)
	return body


# --- 道 -------------------------------------------------------------------

## 地形のセクタの建物(アクセント。SPECS/terrain-godot.md の D3)。地形のセクタごとに、`<その地形のフォルダ>/buildings.f32` が
## あるときだけ置く。見た目は単位の箱の MultiMesh(軸方向の塊ごと。影なし)、判定は既存の箱(append_building)。
func _build_terrain_buildings() -> void:
	_ground = BuildingGroundScript.new()
	_terrain_building_material = StandardMaterial3D.new()
	_terrain_building_material.albedo_color = TERRAIN_BUILDING_COLOR
	_terrain_building_material.roughness = 0.85
	_terrain_building_material.emission_enabled = true
	_terrain_building_material.emission = TERRAIN_BUILDING_COLOR
	_terrain_building_material.emission_energy_multiplier = 0.0
	var set = _terrain_set()
	if set == null:
		return
	var root := Node3D.new()
	root.name = "TerrainBuildings"
	add_child(root)
	for field in set.fields:
		_build_field_buildings(root, field)
	if not _lod2_nodes.is_empty():
		UiState.changed.connect(_apply_building_detail)
		_apply_building_detail()
	# JP: 屋根をロボット・ビークルの地面にする(物理に登録する場面だけ。屋内の窓の外の景色は登録しない)
	var shell: Node = get_parent().get_node_or_null("ColonyShell")
	if shell != null and shell.get("register_physics") == true and _ground.count() > 0:
		ColonyPhysics.buildings = _ground


func _build_field_buildings(root: Node3D, field) -> void:
	var table = TerrainBuildingsScript.new()
	if not table.load(field.dir, field.meta):
		return
	var center_deg: float = field.center_deg()
	var mesh := BoxMesh.new()
	mesh.size = Vector3.ONE
	LoadTimer.mark("  地形の建物(%s): 表の読み込み" % field.dir.get_file())
	var lod2 = TerrainLod2Script.new()
	# JP: 進捗(読み込み中の表示)。LOD2 の読み込みの全体を、地形ごとの lod2.json の大きさで按分して、進捗バーの 0.35〜0.93 に割り当てる
	var lod2_file: String = field.dir.path_join("lod2/lod2.json")
	var share: Vector2 = _lod2_progress_range(lod2_file)
	var land: String = field.dir.get_file()
	lod2.load(field.dir.path_join("lod2"), table, func(text: String, f: float) -> void:
		LoadTimer.progress("地形の建物(%s): %s" % [land, text], share.x + (share.y - share.x) * f))
	LoadTimer.mark("  地形の建物(%s): LOD2 の読み込み(%d 棟。画像・メッシュ)" % [field.dir.get_file(), lod2.count()])
	_land_counts[land] = table.count()
	var chunks := {}                                # 塊の番号 → 建物の番号の配列
	for i in table.count():
		if skip_terrain != "" and field.dir.get_file() == skip_terrain and i == skip_index:
			continue                                # 屋内の部屋がある建物は描かない
		# JP: LOD2 に差し替える建物の箱は、専用の塊(-1)へ。メニューの「建物の詳細(LOD2)」が OFF のとき、これを見せる
		var key := -1 if lod2.rows.has(i) else int(floor((table.axial_of(i) + ColonyPhysics.LENGTH * 0.5) / TERRAIN_BUILDING_CHUNK))
		if not chunks.has(key):
			chunks[key] = []
		chunks[key].append(i)
	for key in chunks:
		var ids: Array = chunks[key]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = mesh
		mm.instance_count = ids.size()
		for n in ids.size():
			var p: Dictionary = table.placement(ColonyPhysics, center_deg, ids[n])
			var up: Vector3 = p.up
			var h: float = p.height
			var sink: float = p.sink
			var basis := Basis(p.right * float(p.width), up * (h + sink), p.depth_dir * float(p.depth))
			var xform := Transform3D(basis, p.base + up * ((h - sink) * 0.5))
			mm.set_instance_transform(n, xform)
			# JP: LOD2 に差し替えた建物は、見える屋根が(床 − めり込ませる量 + 高さ)にある。衝突・屋根の地面も、そこへ合わせる
			#     (「建物の詳細(LOD2)」を OFF にして箱に戻すと、見える箱の屋根は、衝突より sink だけ高い。ON を基準にする)
			var col_base: Vector3 = p.base
			if lod2.rows.has(ids[n]):
				col_base -= up * lod2.sink_for(table, ids[n])
			var ci := collider_rows.size()
			Collision.append_building(colliders, col_base, up, p.right, p.width, p.depth, h)
			collider_rows.append([land, ids[n]])
			_ground_index[ci] = _ground.count()
			_ground.add(col_base, up, p.right, p.width, p.depth, h)
			_box_ref[ci] = [mm, n, xform]
			_row_ci["%s:%d" % [land, ids[n]]] = ci
		var node := MultiMeshInstance3D.new()
		node.name = "Sector%d_Chunk%d" % [field.sector, key] if key >= 0 else "Sector%d_Lod2Boxes" % field.sector
		node.multimesh = mm
		node.material_override = _terrain_building_material
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(node)
		if key < 0:
			_lod2_box_nodes.append(node)
	LoadTimer.mark("  地形の建物(%s): 箱の MultiMesh・判定" % field.dir.get_file())
	_build_lod2_meshes(root, field, table, lod2, center_deg)
	LoadTimer.mark("  地形の建物(%s): LOD2 のノード・材質" % field.dir.get_file())


## LOD2 に差し替える建物の、詳細版のメッシュ(箱と同じ座標系。衝突は箱のまま)。
func _build_lod2_meshes(root: Node3D, field, table, lod2, center_deg: float) -> void:
	if lod2.count() == 0:
		return
	var parent := Node3D.new()
	parent.name = "Sector%d_Lod2" % field.sector
	root.add_child(parent)
	_lod2_nodes.append(parent)
	for b in lod2.buildings:
		if skip_terrain != "" and field.dir.get_file() == skip_terrain and int(b.row) == skip_index:
			continue                                # 屋内の部屋がある建物は描かない(詳細版も)
		var holder := Node3D.new()
		holder.name = "Lod2_%d" % int(b.row)
		holder.transform = lod2.transform_of(ColonyPhysics, center_deg, table, b)
		parent.add_child(holder)
		var hci: int = _row_ci.get("%s:%d" % [field.dir.get_file(), int(b.row)], -1)
		if hci >= 0:
			_lod2_holder[hci] = holder
		for part in b.parts:
			var mat: StandardMaterial3D
			if part.texture != null:
				# JP: 画像を貼る面は、画像のまま(夜の発光は画像の色で掛ける)
				mat = StandardMaterial3D.new()
				mat.roughness = 1.0
				mat.albedo_texture = part.texture
				# JP: 夜の発光は、箱と同じクリーム色。画像の明暗だけを掛ける(画像の色は使わない)
				mat.emission_enabled = true
				mat.emission_texture = part.glow
				mat.emission = TERRAIN_BUILDING_COLOR
				# JP: Godot の発光は、既定では「色 + テクスチャ」の足し算(二重に明るくなる)。「色 × テクスチャ」にする
				mat.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
				mat.emission_energy_multiplier = 0.0
				_lod2_materials.append(mat)
			else:
				# JP: 画像のない面(形だけ)は、箱と同じ材質(クリーム色。夜の発光も箱と同じ)
				mat = _terrain_building_material
			var mi := MeshInstance3D.new()
			mi.mesh = part.mesh
			mi.material_override = mat
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			holder.add_child(mi)


# --- 建物の表示・非表示(`home_picker.gd` の HIDE モード。`user://hidden_buildings.cfg`) ------------------

## 非表示の建物の数。
func hidden_count() -> int:
	return _hidden.size()


func is_hidden(ci: int) -> bool:
	return _hidden.has(ci)


## 建物 ci(`colliders` の番号)を、非表示・表示にする。非表示 = 描かない + 衝突しない(F-16 の判定 `colliders`、ロボット・ビークルの屋根の地面)。
## 地形の建物でない(家・住宅地)は何もしない。保存は `toggle_hidden`・`show_all_hidden`。
func set_building_hidden(ci: int, hidden: bool) -> void:
	if not _box_ref.has(ci) or hidden == _hidden.has(ci):
		return
	var ref: Array = _box_ref[ci]
	var o := ci * Collision.STRIDE
	if hidden:
		_hidden[ci] = true
		(ref[0] as MultiMesh).set_instance_transform(ref[1], Transform3D(Basis.from_scale(Vector3.ZERO), (ref[2] as Transform3D).origin))
		colliders[o] = 1.0e9                 # 遠くへ動かす(球の足切りで外れる。高さを負にすると、地面の下に薄い箱ができてしまう)
	else:
		_hidden.erase(ci)
		(ref[0] as MultiMesh).set_instance_transform(ref[1], ref[2])
		colliders[o] = pick_colliders[o]
	if _lod2_holder.has(ci):
		(_lod2_holder[ci] as Node3D).visible = not hidden
	if _ground != null and _ground_index.has(ci):
		_ground.set_enabled(_ground_index[ci], not hidden)


## 建物 ci の、非表示・表示を切り替えて、保存する。切り替えたあとの状態(true = 非表示)。対象外・保存できなかったときは、変えずに今の状態を返す。
func toggle_hidden(ci: int) -> bool:
	if not _box_ref.has(ci):
		return false
	var now := not _hidden.has(ci)
	set_building_hidden(ci, now)
	if not _save_hidden(str(collider_rows[ci][0])):
		set_building_hidden(ci, not now)         # 保存できなければ、元へ戻す(見た目と記録を食い違わせない)
		return not now
	_refresh_markers()
	return now


## 非表示を全部やめて、記録も空にする。戻した数を返す。記録を書けなかったときは -1(何も変えない。見た目と記録を食い違わせない)。
func show_all_hidden() -> int:
	var n := _hidden.size()
	var lands := {}
	for ci in _hidden.keys():
		lands[str(collider_rows[ci][0])] = true
	for land in lands:
		if not HiddenScript.save_rows(land, PackedInt32Array(), int(_land_counts.get(land, 0))):
			return -1
	for ci in _hidden.keys():
		set_building_hidden(ci, false)
	_refresh_markers()
	return n


## 地形 land の非表示を保存する。
func _save_hidden(land: String) -> bool:
	var rows := PackedInt32Array()
	for ci in _hidden:
		if str(collider_rows[ci][0]) == land:
			rows.append(int(collider_rows[ci][1]))
	return HiddenScript.save_rows(land, rows, int(_land_counts.get(land, 0)))


## 建物を作り終えたあと、保存してある非表示を反映する。
func _apply_saved_hidden() -> void:
	for land in _land_counts:
		for row in HiddenScript.load_rows(land, int(_land_counts[land])):
			set_building_hidden(_row_ci.get("%s:%d" % [land, row], -1), true)


## 青い目印(非表示の建物の箱。非表示の選択モードの間だけ見せる)。
func hidden_markers_visible(on: bool) -> void:
	if _markers != null:
		_markers.queue_free()
		_markers = null
	_markers_wanted = on
	if on:
		_refresh_markers()


var _markers_wanted := false


func _refresh_markers() -> void:
	if _markers != null:
		_markers.queue_free()
		_markers = null
	if not _markers_wanted or _hidden.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	var mesh := BoxMesh.new()
	mesh.size = Vector3.ONE
	mm.mesh = mesh
	mm.instance_count = _hidden.size()
	var n := 0
	var c := pick_colliders
	for ci in _hidden:
		var o: int = int(ci) * Collision.STRIDE
		var base := Vector3(c[o], c[o + 1], c[o + 2])
		var up := Vector3(c[o + 3], c[o + 4], c[o + 5])
		var ax := Vector3(c[o + 6], c[o + 7], c[o + 8])
		var hw := c[o + 9] / Collision.WIDTH_SCALE
		var hd := c[o + 10] / Collision.WIDTH_SCALE
		var h := c[o + 11]
		mm.set_instance_transform(n, Transform3D(Basis(ax * (hw * 2.0), up * h, ax.cross(up) * (hd * 2.0)), base + up * (h * 0.5)))
		n += 1
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.2, 0.45, 1.0, 0.45)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_markers = MultiMeshInstance3D.new()
	_markers.name = "HiddenMarkers"
	_markers.multimesh = mm
	_markers.material_override = mat
	_markers.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_markers)


## 「建物の詳細(LOD2)」の ON/OFF。ON = 指定した建物を詳細版で描く、OFF = 箱に戻す(重いとき用)。
func _apply_building_detail() -> void:
	var on: bool = UiState.building_detail
	for n in _lod2_nodes:
		n.visible = on
	for n in _lod2_box_nodes:
		n.visible = not on


## LOD2 の進捗の割り当て(進捗バーの 0.35〜0.93 を、地形ごとの lod2.json の大きさで按分)。返す: Vector2(この地形の始め, 終わり)。
func _lod2_progress_range(lod2_file: String) -> Vector2:
	if not _lod2_sizes_known:
		_lod2_sizes_known = true
		var set = _terrain_set()
		if set != null:
			for fld in set.fields:
				var p: String = fld.dir.path_join("lod2/lod2.json")
				if FileAccess.file_exists(p):
					var f := FileAccess.open(p, FileAccess.READ)
					if f == null:
						continue
					_lod2_sizes[p] = float(f.get_length())
					_lod2_total += float(f.get_length())
	var start := 0.35 + 0.58 * _lod2_done / maxf(_lod2_total, 1.0)
	var size: float = _lod2_sizes.get(lod2_file, 0.0)
	_lod2_done += size
	return Vector2(start, 0.35 + 0.58 * _lod2_done / maxf(_lod2_total, 1.0))


## 夜の建物の明るさ(0〜1)。夜は、地形の建物を自己発光させて、暗い風景を少し明るくする(昼は 0 = 発光なし)。
## 照明(`colony_lighting.gd` / `sky_lighting.gd`)が、毎フレーム呼ぶ。最大の強さは BUILDING_GLOW_MAX(後で調整する)。
const BUILDING_GLOW_MAX := 0.6
## LOD2 の詳細版の発光に掛ける係数。発光は「クリーム色 × 画像の明暗」(明暗の平均 約 0.55〜0.75)なので、そのぶん暗くなる。
## 夜の描画(`lod2_render_check.gd`)で、箱の明るさ(sRGB 160〜176)に、詳細版の平均(約 155)と明部(約 215)を合わせた値。
const LOD2_GLOW_GAIN := 1.7


func set_building_glow(level: float) -> void:
	if _terrain_building_material != null:
		# JP: 灯りを OFF にしているときは、発光なし(昼と同じ。従前どおり)
		var on: bool = UiState.building_lights
		_terrain_building_material.emission_energy_multiplier = clampf(level, 0.0, 1.0) * BUILDING_GLOW_MAX if on else 0.0
		for m in _lod2_materials:
			# JP: 発光は「クリーム色 × 画像の明暗」で、そのぶん暗くなるので、箱と同じ明るさになるよう LOD2_GLOW_GAIN を掛ける
			m.emission_energy_multiplier = _terrain_building_material.emission_energy_multiplier * LOD2_GLOW_GAIN


## ColonyShell が読み込んだ地形(`terrain_set.gd`)。無ければ null。
func _terrain_set():
	var parent := get_parent()
	var shell: Node = parent.get_node_or_null("ColonyShell") if parent != null else null
	return shell.get("terrain") if shell != null else null


## セクタ index が、地形で置き換えたセクタか。道・家・住宅地は、そこには作らない。
func _is_terrain_sector(index: int) -> bool:
	var set = _terrain_set()
	return set != null and set.has_sector(index)


func _build_roads() -> void:
	# JP: 円周方向の道。橋とつながるよう陸地セクタを端から端まで通す。
	var half: float = ColonyPhysics.SECTOR_DEGREES * 0.5
	for sector: int in ColonyPhysics.LAND_SECTORS:
		if _is_terrain_sector(sector):      # JP: 地形のセクタには、道を引かない(地面が平らでないため)
			continue
		var center: float = sector * ColonyPhysics.SECTOR_DEGREES
		_add_arc_strip(
			"RingRoad%d" % sector, center - half, center + half,
			ColonyPhysics.BRIDGE_AXIAL, ROAD_WIDTH, ROAD_LIFT, RING_ROAD_SEGMENTS,
				_road_material, false
		)
	# JP: 軸方向の道。こちらを走ってもコリオリは効かない(元プロジェクトの SPEC.md 8.3 帰結4)。セクタ 0 が地形のときは引かない。
	for i in AXIAL_ROAD_ANGLES.size():
		if _is_terrain_sector(0):
			break
		_add_axial_strip(
			"AxialRoad%d" % i, AXIAL_ROAD_ANGLES[i],
			-AXIAL_ROAD_REACH, AXIAL_ROAD_REACH, ROAD_WIDTH, ROAD_LIFT, _road_material
		)


# --- 橋 -------------------------------------------------------------------

## 各採光窓セクタに1本ずつ架ける。
## JP: 内壁に沿った円弧なので長さは弧長ぶん(60度で 3142m)ある。
## 徒歩だと片道13分かかるが、「歩いてでも行ける」ことに意味がある。
func _build_bridges() -> void:
	var half: float = ColonyPhysics.SECTOR_DEGREES * 0.5
	var width: float = ColonyPhysics.BRIDGE_HALF_WIDTH * 2.0
	for sector in [1, 3, 5]:
		var center: float = sector * ColonyPhysics.SECTOR_DEGREES
		var from_deg := center - half
		var to_deg := center + half
		_add_arc_strip(
			"BridgeDeck%d" % sector, from_deg, to_deg, ColonyPhysics.BRIDGE_AXIAL,
			width, BRIDGE_LIFT, BRIDGE_SEGMENTS, _deck_material, true
		)
		for side in [-1.0, 1.0]:
			_add_arc_railing(
				"BridgeRail%d_%d" % [sector, int(side)], from_deg, to_deg,
				ColonyPhysics.BRIDGE_AXIAL + side * ColonyPhysics.BRIDGE_HALF_WIDTH, side
			)


## 橋の手すり。橋桁の縁に立てる垂直な板。
## JP: 落ちないための当たり判定も兼ねる。法線は橋の内側を向かせる。
func _add_arc_railing(
	node_name: String, from_deg: float, to_deg: float, axial: float, side: float
) -> void:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var indices := PackedInt32Array()

	for i in BRIDGE_SEGMENTS + 1:
		var deg := lerpf(from_deg, to_deg, float(i) / BRIDGE_SEGMENTS)
		vertices.append(ColonyPhysics.surface_position(deg, axial, BRIDGE_LIFT))
		vertices.append(ColonyPhysics.surface_position(deg, axial, BRIDGE_LIFT + RAILING_HEIGHT))
		# JP: 板の面は軸方向を向く。手すりの内側(橋の中央側)へ。
		var inward := Vector3(-side, 0.0, 0.0)
		normals.append(inward)
		normals.append(inward)

	for i in BRIDGE_SEGMENTS:
		var v0 := i * 2
		if side < 0.0:
			indices.append_array([v0, v0 + 1, v0 + 2, v0 + 1, v0 + 3, v0 + 2])
		else:
			indices.append_array([v0, v0 + 2, v0 + 1, v0 + 1, v0 + 2, v0 + 3])

	_add_strip_node(node_name, vertices, normals, indices, _railing_material, true)


# --- 帯メッシュ -----------------------------------------------------------

## 内壁に沿った円弧状の帯を張る。道と橋の両方に使う。
## JP: 幅は軸方向(X)に取る。円筒は X 方向にはまっすぐなので、帯は平らでよい。
func _add_arc_strip(
	node_name: String,
	from_deg: float,
	to_deg: float,
	axial_center: float,
	width: float,
	altitude: float,
	segments: int,
	material: Material,
	solid: bool,
) -> void:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var indices := PackedInt32Array()
	var half_width := width * 0.5

	for i in segments + 1:
		var deg := lerpf(from_deg, to_deg, float(i) / segments)
		for side in [-1.0, 1.0]:
			var pos := ColonyPhysics.surface_position(deg, axial_center + side * half_width, altitude)
			vertices.append(pos)
			normals.append(ColonyPhysics.up_at(pos))

	for i in segments:
		var v0 := i * 2
		indices.append_array([v0, v0 + 1, v0 + 2, v0 + 1, v0 + 3, v0 + 2])

	_add_strip_node(node_name, vertices, normals, indices, material, solid)


## 軸方向にまっすぐな帯を張る。
func _add_axial_strip(
	node_name: String,
	deg: float,
	from_axial: float,
	to_axial: float,
	width: float,
	altitude: float,
	material: Material,
) -> void:
	# JP: 幅は円周方向に取る。曲率の影響が出ないよう角度に換算する。
	var half_deg := rad_to_deg(width * 0.5 / ColonyPhysics.RADIUS)
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var indices := PackedInt32Array()

	for i in 2:
		var axial := from_axial if i == 0 else to_axial
		for side in [-1.0, 1.0]:
			var pos := ColonyPhysics.surface_position(deg + side * half_deg, axial, altitude)
			vertices.append(pos)
			normals.append(ColonyPhysics.up_at(pos))
	indices.append_array([0, 1, 2, 1, 3, 2])

	_add_strip_node(node_name, vertices, normals, indices, material, false)


func _add_strip_node(
	node_name: String,
	vertices: PackedVector3Array,
	normals: PackedVector3Array,
	indices: PackedInt32Array,
	material: Material,
	solid: bool,
) -> void:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	var mesh_instance := MeshInstance3D.new()
	mesh_instance.mesh = mesh
	mesh_instance.material_override = material
	mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	if not solid:
		mesh_instance.name = node_name
		add_child(mesh_instance)
		return

	# JP: 橋は歩いて渡るので当たり判定が要る。板からそのまま三角形コライダを作る。
	var body := StaticBody3D.new()
	body.name = node_name
	var shape := CollisionShape3D.new()
	shape.name = "Shape"
	shape.shape = mesh.create_trimesh_shape()
	body.add_child(shape)
	body.add_child(mesh_instance)
	add_child(body)
