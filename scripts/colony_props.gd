extends Node3D
## Buildings and roads on the land sector.
##
## JP: 陸地セクタA(部屋のある区画)の郊外の居住区を生成する(河の橋は 2026-11-22 に撤去)
## (元プロジェクトの SPEC.md 8.8 / 8.9)。内壁と同じくスクリプト生成で、シーンには手置きしない。
##
## 内壁の地面そのものは当たり判定を持たない(数式で解く)が、ここで作る建物は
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


const Collision = preload("res://scripts/colony_collision.gd")
const LoadTimer = preload("res://scripts/load_timer.gd")
const TerrainBuildingsScript = preload("res://scripts/terrain_buildings.gd")
const BuildingGroundScript = preload("res://scripts/building_ground.gd")
const TerrainLod2Script = preload("res://scripts/terrain_lod2.gd")
const HiddenScript = preload("res://scripts/hidden_buildings.gd")
const Lod2ColliderScript = preload("res://scripts/lod2_collider.gd")
const Lod2CollidersScript = preload("res://scripts/lod2_colliders.gd")
const Lod2FootprintScript = preload("res://scripts/lod2_footprint.gd")

## LOD2 の建物の衝突判定の分割の細かさ(J で順に切り替える)。`lod2_collider.gd` の DEFAULTS を上書きする。
## unit_scale = **分割の最低単位 = LOD1 のフットプリントの短辺 × この係数**(m。それより細かい出っ張り・突起は、衝突判定にしない。ユーザー指示 2026-11-21)。
## rects_per_tier = 各段に、長方形を最大いくつ取るか。fit = 1 は、つながった塊を囲む長方形(外接。内接でなくてよい。ユーザー指示)、0 は、領域に内接する最大の長方形。
## どちらも、外に面した壁は、さらに寄せて小さめにする(`inset`)。rects_per_tier = 0 は、領域を隙間なく長方形に分ける(細かい)。
## 最初の分割は「大雑把」(段 2 つ = 低層階の箱 1 つ + 高層階の箱 1 つ)から。箱ができなければ、次の細かさへ進む(`split_collider`)。
const COLLIDER_PRESETS := [
	{"name": "大雑把", "unit_scale": 0.5, "cell": 3.0, "max_tiers": 2, "min_area": 12.0, "max_boxes": 6, "smooth": 2, "rects_per_tier": 1, "fit": 1},
	{"name": "粗い", "unit_scale": 0.3, "cell": 3.0, "max_tiers": 3, "min_area": 12.0, "max_boxes": 8, "smooth": 2, "rects_per_tier": 2, "fit": 1},
	{"name": "標準", "unit_scale": 0.15, "max_tiers": 4, "rects_per_tier": 4, "max_boxes": 12},
	{"name": "細かい", "unit_scale": 0.0, "cell": 1.5, "max_tiers": 8, "tier_penalty": 30.0, "min_area": 4.0, "max_boxes": 40, "smooth": 0, "rects_per_tier": 0},
]
## フットプリント方式(`lod2_footprint.gd`。方式 1)の細かさ: 底面に内接する、向きが自由な長方形を、いくつ取るか。
const FOOTPRINT_PRESETS := [
	{"name": "1 箱", "k": 1},
	{"name": "2 箱", "k": 2},
	{"name": "4 箱", "k": 4},
]
## 輪郭方式(`lod2_footprint.gd` の `outline`。方式 2)の細かさ: 外周の簡略化の許容(m)。
const OUTLINE_PRESETS := [
	{"name": "標準 1 m", "tolerance": 1.0},
	{"name": "粗い 2 m", "tolerance": 2.0},
	{"name": "細かい 0.5 m", "tolerance": 0.5},
]
## 衝突判定の分け方: 0 = 屋根の高さの段で分割(`COLLIDER_PRESETS`)、1 = 内接長方形(底面に内接する向きつきの箱。`FOOTPRINT_PRESETS`)、
## 2 = 輪郭(底面の外周そのままの凸多角柱 = 三角柱を含む。`OUTLINE_PRESETS`。2026-11-21)。
const METHOD_NAMES := ["段で分割", "内接長方形", "輪郭(凸多角柱)"]
const COLLIDER_INSET_DEFAULT := 1.5
const COLLIDER_INSET_MAX := 6.0

## 底の高さの調節の基準(J で順に切り替える。0 = 元のデータ = フットプリントの中心の地形の高さ)。6 = M/N で動かした値。
const REF_NAMES := ["中心(元のデータ)", "フットプリントの最低", "フットプリントの平均", "フットプリントの最高", "周囲の平均", "周囲の最高", "手動"]
const REF_MANUAL := 6
## 「周囲」の標本の輪: フットプリントの縁からこの距離(m)の矩形の周り。
const RING_OFFSETS := [10.0, 20.0, 30.0]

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
## 端の山の範囲にあるので、自動で隠した建物(ci → true)。`_hidden` にも入る(判定・描画は同じ経路)が、記録(hidden_buildings.cfg)・数・切り替えの対象にしない。
var _zone_hidden := {}
## 建物 ci の元の配置(箱・判定の底の位置など。底の高さの調節の基準)。{base, col_base, up, right, depth_dir, width, depth, h, sink}
var _geo := {}
## 底の高さの調節 ci → Vector2(調節量 m(> 0 で上げる)、基準の番号 `REF_NAMES`)。調節の無い建物は入れない。
var _offset := {}
## 調節の基準にする地形の高さの標本の控え(ci → {center, foot, ring})。
var _samples := {}
## LOD2 のホルダーの元の変換(ci → Transform3D。調節で動かす)。
var _lod2_xf0 := {}
## LOD2 の建物のメッシュの部品(ci → Array of {mesh, ...})。衝突判定の分割(`split_collider`)に使う。
var _lod2_parts := {}
## 衝突判定を複数の箱に分けた LOD2 の建物(ci → {boxes, inset, preset, yaw})。`boxes` = 寄せる前の箱(`lod2_collider.gd`)。
## 箱の座標系 = LOD2 のホルダーの座標系を、`yaw`(ラジアン。y 軸まわり)だけ回したもの(建物の向き = LOD1 の箱の向き。軸にそろえると、斜めの建物が階段状になり、箱が何倍にも増える)。
var _split := {}
## 分割の箱の枠(ci → {c: 飛行の判定の枠の ci の配列, g: 屋根の地面の箱の番号の配列, nc: 今使っている数, ng, cgeo: [{base, ch}], ggeo: [{base}]})。
## 枠は、やり直しても捨てず、再利用する(パック配列の途中を消さない。余った枠は、無効にしておく)。
var _slots := {}
## 読み込んだが、反映できなかった記録(地形 → {行 → 記録})。保存のとき、消さずに戻す。
var _unapplied := {}
## 分割の枠の ci → 元の建物の ci。
var _extra_of := {}
## 緑の目印(分割した建物の判定の箱。衝突判定を選ぶモードの間だけ)。
var _collider_markers: MultiMeshInstance3D
var _collider_markers_wanted := false
## 青い目印(非表示の建物の位置。非表示の選択モードの間だけ)。
var _markers: MultiMeshInstance3D
var _placed: Array = []      # 置いた建物の [底の中心, 平面の外接円の半径]。重なり避けに使う

var _wall_material: StandardMaterial3D
var _roof_material: StandardMaterial3D
var _home_material: StandardMaterial3D
var _home_roof_material: StandardMaterial3D
var _road_material: StandardMaterial3D
var _ground = null                      # 建物の屋根(building_ground.gd)。地形の建物を作ったときだけ


func _ready() -> void:
	LoadTimer.mark("(ColonyProps の前まで)")
	LoadTimer.progress("建物・道を作成中…", 0.34)
	_make_materials()
	_build_roads()
	if not _is_terrain_sector(0):         # JP: 部屋のあるセクタ 0 が地形(倉敷)のときは、家・住宅地を作らない(地形の建物に置き換わる)
		_build_home()
		_build_district()
	LoadTimer.mark("ColonyProps: 道・家")
	_build_terrain_buildings()
	_build_airport_colliders()
	pick_colliders = colliders.duplicate()        # 原本(Packed 配列は参照で渡るので、複製する)
	_apply_saved_colliders()                      # 分割の箱は、非表示・調節より先(それらが、分割の箱にもかかる)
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
	# 玄関は描かない。屋内へは場所を問わずメニューの機体選択(Alt+1。旧 O)で切り替える方針のため(元プロジェクトの SPEC.md 8.13)。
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
			_geo[ci] = {"base": p.base, "col_base": col_base, "up": up, "right": p.right, "depth_dir": p.depth_dir,
					"width": float(p.width), "depth": float(p.depth), "h": h, "sink": sink, "ch": colliders[ci * Collision.STRIDE + 11]}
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
			_lod2_xf0[hci] = holder.transform
			_lod2_parts[hci] = b.parts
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
	return _hidden.size() - _zone_hidden.size()


func is_hidden(ci: int) -> bool:
	return _hidden.has(ci)


## 端の山の範囲にあるので、自動で隠した建物か(戻せない。山を非表示にすると出る)。
func is_zone_hidden(ci: int) -> bool:
	return _zone_hidden.has(ci)


## 建物 ci(`colliders` の番号)を、非表示・表示にする。非表示 = 描かない + 衝突しない(F-16 の判定 `colliders`、ロボット・ビークルの屋根の地面)。
## 地形の建物でない(家・住宅地)は何もしない。保存は `toggle_hidden`・`show_all_hidden`。
func set_building_hidden(ci: int, hidden: bool) -> void:
	if not _box_ref.has(ci) or hidden == _hidden.has(ci):
		return
	if not hidden and _zone_hidden.has(ci):
		return                       # 端の山の範囲の建物は、戻せない
	var ref: Array = _box_ref[ci]
	if hidden:
		_hidden[ci] = true
		(ref[0] as MultiMesh).set_instance_transform(ref[1], Transform3D(Basis.from_scale(Vector3.ZERO), (ref[2] as Transform3D).origin))
	else:
		_hidden.erase(ci)
		(ref[0] as MultiMesh).set_instance_transform(ref[1], ref[2])
	_refresh_colliders(ci)                   # 判定・屋根の地面を、有効 / 無効にする(分割した建物は、その箱も)。無効 = x を遠くへ動かす(球の足切りで外れる。高さを負にすると、地面の下に薄い箱ができてしまう)
	if _lod2_holder.has(ci):
		(_lod2_holder[ci] as Node3D).visible = not hidden
	_refresh_collider_markers()


## 建物 ci の、非表示・表示を切り替えて、保存する。切り替えたあとの状態(true = 非表示)。対象外・保存できなかったときは、変えずに今の状態を返す。
func toggle_hidden(ci: int) -> bool:
	if not _box_ref.has(ci):
		return false
	if _zone_hidden.has(ci):
		return true                  # 端の山の範囲の建物(自動で隠した)は、切り替えない
	var now := not _hidden.has(ci)
	set_building_hidden(ci, now)
	if not _save_hidden(str(collider_rows[ci][0])):
		set_building_hidden(ci, not now)         # 保存できなければ、元へ戻す(見た目と記録を食い違わせない)
		return not now
	if not now:
		refresh_mountain_zone()              # 戻した建物が山の範囲なら、自動で隠す
	_refresh_markers()
	return now


## 非表示を全部やめて、記録も空にする。戻した数を返す。記録を書けなかったときは -1(何も変えない。見た目と記録を食い違わせない)。
func show_all_hidden() -> int:
	var n := hidden_count()
	var lands := {}
	for ci in _hidden.keys():
		if not _zone_hidden.has(ci):
			lands[str(collider_rows[ci][0])] = true
	for land in lands:
		if not HiddenScript.save_land(land, PackedInt32Array(), _offsets_of(land), int(_land_counts.get(land, 0))):
			return -1
	for ci in _hidden.keys():
		set_building_hidden(ci, false)
	refresh_mountain_zone()          # 戻した建物が山の範囲なら、また自動で隠す
	_refresh_markers()
	return n


## 地形 land の非表示と、底の高さの調節を保存する。
func _save_hidden(land: String) -> bool:
	var rows := PackedInt32Array()
	for ci in _hidden:
		if str(collider_rows[ci][0]) == land and not _zone_hidden.has(ci):
			rows.append(int(collider_rows[ci][1]))
	return HiddenScript.save_land(land, rows, _offsets_of(land), int(_land_counts.get(land, 0)))


## 地形 land の、底の高さの調節(行番号 → Vector2(m, 基準の番号))。
func _offsets_of(land: String) -> Dictionary:
	var out := {}
	for ci in _offset:
		if str(collider_rows[ci][0]) == land:
			out[int(collider_rows[ci][1])] = _offset[ci]
	return out


## 建物を作り終えたあと、保存してある底の高さの調節と非表示を反映する(調節が先。非表示の建物も、調節した位置に控える)。
func _apply_saved_hidden() -> void:
	for land in _land_counts:
		var offs := HiddenScript.load_offsets(land, int(_land_counts[land]))
		for row in offs:
			var v: Vector2 = offs[row]
			set_building_offset(_row_ci.get("%s:%d" % [land, row], -1), v.x, int(v.y))
		for row in HiddenScript.load_rows(land, int(_land_counts[land])):
			set_building_hidden(_row_ci.get("%s:%d" % [land, row], -1), true)
	_apply_mountain_zone()


## 空港(`airport.gd`)の建物(格納庫・管制塔)の、F-16 の衝突判定を積む。見た目は `ColonyShell._build_airports`。ロボット・ビークルの屋根の地面は、まだ無い(段階 1 の既知の限界)。
func _build_airport_colliders() -> void:
	var set = _terrain_set()
	if set == null:
		return
	for a in set.airports():
		for b in a.collider_boxes():
			Collision.append_building(colliders, b["base"], b["up"], b["right"], float(b["width"]), float(b["depth"]), float(b["height"]))
			collider_rows.append(["", -1])


## 端の山の範囲(陸を山の下へ沈めた所。`end_mountain.gd`)にある建物を、自動で隠す(描かない・衝突しない)。記録(hidden_buildings.cfg)には書かない。
## 山を隠したとき(メニューの「端の山を表示」OFF)は、自動で隠した建物を出す(`refresh_mountain_zone`)。ユーザーが自分で隠した建物は、どちらでも隠れたまま。
func _apply_mountain_zone() -> void:
	refresh_mountain_zone()


## 端の山の範囲の建物を、今の山の状態(使う・使わない)に合わせる。
func refresh_mountain_zone() -> void:
	var set = _terrain_set()
	if set == null or (set.end_mountains.is_empty() and set.airports().is_empty()):
		return
	for ci in _geo:
		var base: Vector3 = _geo[ci]["base"]
		var angle := rad_to_deg(atan2(-base.y, -base.z))
		var extra := 0.5 * maxf(float(_geo[ci]["width"]), float(_geo[ci]["depth"]))               # 大きな建物が、縁にはみ出して残らないように
		var want: bool = set.in_mountain_zone(angle, base.x) or set.in_airport_zone(angle, base.x, extra)      # 空港の範囲の建物も、同じ仕組みで隠す
		if want and not _zone_hidden.has(ci) and not _hidden.has(ci):          # ユーザーが隠した建物は、そのまま(自動の印を付けない。記録が消えるため)
			set_building_hidden(ci, true)
			_zone_hidden[ci] = true
		elif not want and _zone_hidden.has(ci):
			_zone_hidden.erase(ci)
			set_building_hidden(ci, false)


# --- LOD2 の建物の、衝突判定の分割(`lod2_collider.gd`。`home_picker.gd` の COLLIDER モード。`user://lod2_colliders.cfg`) ------------------
# 低層階が広く一部だけ超高層の建物は、LOD1 の「1 つの箱」だと、低層階の上空まで衝突する。選んだ LOD2 の建物だけ、複数の箱に分ける。
# **LOD1 の箱(元の ci)は、そのまま持つ**。分割の箱は、配列の末尾に足した枠(ci)で、メニューの「建物の詳細(LOD2)」に合わせて、どちらか一方だけを有効にする
# (ON = 分割の箱、OFF = LOD1 の箱。見た目と判定が合う)。非表示・底の高さの調節は、両方にかかる。F-16 の判定(`colliders`)と、屋根の地面(`_ground`)の両方。

## 分割の枠の ci → 元の建物の ci。元の ci(や、分割していない建物)は、そのまま返す。
func primary_of(ci: int) -> int:
	return int(_extra_of.get(ci, ci))


## 建物 ci が、衝突判定を分けられるか(LOD2 の建物か)。
func can_split(ci: int) -> bool:
	ci = primary_of(ci)
	return _lod2_parts.has(ci) and _geo.has(ci)


func is_split(ci: int) -> bool:
	return _split.has(primary_of(ci))


## 分割の記録 {boxes, inset, preset}。無ければ空。
func split_info(ci: int) -> Dictionary:
	return _split.get(primary_of(ci), {})


## 衝突判定を分けた建物の数。
func split_count() -> int:
	return _split.size()


## 分割の箱を使う状態か(分けてあって、「建物の詳細(LOD2)」が ON)。
func _use_split(ci: int) -> bool:
	return _split.has(ci) and UiState.building_detail


## 建物 ci(元)の判定・屋根の地面を、いまの状態(非表示・分割・LOD2 の ON / OFF)に合わせて、有効 / 無効にする。
## 無効 = 判定の箱の x を遠くへ動かす(球の足切りで外れる)。有効に戻すとき、pick_colliders(原本)の x を使う。
func _refresh_colliders(ci: int) -> void:
	var hidden := _hidden.has(ci)
	var use := _use_split(ci)
	_set_collider_enabled(ci, not hidden and not use)
	if _ground != null and _ground_index.has(ci):
		_ground.set_enabled(_ground_index[ci], not hidden and not use)
	if not _slots.has(ci):
		return
	var s: Dictionary = _slots[ci]
	var cs: Array = s.c
	for k in cs.size():
		_set_collider_enabled(int(cs[k]), not hidden and use and k < int(s.nc))
	var gs: Array = s.g
	for k in gs.size():
		_ground.set_enabled(int(gs[k]), not hidden and use and k < int(s.ng))


func _set_collider_enabled(slot: int, on: bool) -> void:
	var o := slot * Collision.STRIDE
	colliders[o] = pick_colliders[o] if on else 1.0e9


## 建物 ci(LOD2)のメッシュの三角形(メッシュの座標系 = ホルダーの座標系。LOD1 の箱とは、yaw の分だけ向きが違う)。
func _lod2_triangles(ci: int) -> PackedVector3Array:
	var tris := PackedVector3Array()
	for part in _lod2_parts.get(ci, []):
		tris.append_array(Lod2ColliderScript.triangles_of(part.mesh))
	return tris


## 建物 ci の向き(ラジアン): LOD2 のホルダーの x 軸から、LOD1 の箱の幅の向きまでの、y 軸まわりの角度。
func _building_yaw(ci: int) -> float:
	var xf: Transform3D = _lod2_xf0[ci]
	var right: Vector3 = (_geo[ci] as Dictionary).right
	return atan2(right.dot(xf.basis.z), right.dot(xf.basis.x))


## 三角形を、y 軸まわりに −yaw だけ回す(建物の向きにそろえる。x' = 建物の幅の向き、z' = 奥行きの向き)。
func _rotated(tris: PackedVector3Array, yaw: float) -> PackedVector3Array:
	var c := cos(yaw)
	var s := sin(yaw)
	var out := PackedVector3Array()
	out.resize(tris.size())
	for i in tris.size():
		var v := tris[i]
		out[i] = Vector3(c * v.x + s * v.z, v.y, -s * v.x + c * v.z)
	return out


## 分割の細かさの番号 → lod2_collider.gd へ渡す設定。分割の最低単位(min_unit)= 建物 ci の LOD1 のフットプリントの短辺 × unit_scale。
func _preset_params(preset: int, ci: int) -> Dictionary:
	var p: Dictionary = (COLLIDER_PRESETS[clampi(preset, 0, COLLIDER_PRESETS.size() - 1)] as Dictionary).duplicate()
	p.erase("name")
	var g: Dictionary = _geo[ci]
	p["min_unit"] = minf(float(g.width), float(g.depth)) * float(p.get("unit_scale", 0.0))
	p.erase("unit_scale")
	return p


## 建物 ci(元)を、衝突判定を複数の箱に分ける(`preset` = 細かさの番号、`inset` = 外に面した壁を寄せる量 m。省略 = 今の値、無ければ標準・既定)。保存まで行う。
## 分けられない(LOD2 でない・屋根が取れない)・保存できなかったときは、false(元の状態のまま)。
func split_collider(ci: int, preset := -1, inset := -1.0, method := -1) -> bool:
	ci = primary_of(ci)
	if not can_split(ci):
		return false
	var old: Dictionary = _split.get(ci, {})
	var m: int = method if method >= 0 else int(old.get("method", 0))
	var pre: int = preset if preset >= 0 else (int(old.get("preset", 0)) if m == int(old.get("method", 0)) else 0)       # 方式を替えたら、その方式の最初の細かさから
	var ins: float = inset if inset >= 0.0 else float(old.get("inset", COLLIDER_INSET_DEFAULT))
	ins = clampf(ins, 0.0, COLLIDER_INSET_MAX)
	if m == 2:
		var mesh2 := _lod2_triangles(ci)
		while pre < OUTLINE_PRESETS.size():
			var res2: Dictionary = Lod2FootprintScript.outline(mesh2, {"tolerance": float((OUTLINE_PRESETS[pre] as Dictionary).tolerance)})
			if not res2.is_empty():
				return _set_split(ci, {"method": 2, "boxes": res2.pieces, "inset": ins, "preset": pre, "yaw": 0.0, "coverage": float(res2.coverage)})
			pre += 1
		return false
	if m == 1:
		var mesh := _lod2_triangles(ci)
		while pre < FOOTPRINT_PRESETS.size():             # 箱が取れなければ、次の細かさ(箱の数を増やす)へ進む
			var res: Dictionary = Lod2FootprintScript.fit(mesh, {"k": int((FOOTPRINT_PRESETS[pre] as Dictionary).k)})
			if not res.is_empty():
				return _set_split(ci, {"method": 1, "boxes": res.boxes, "inset": ins, "preset": pre, "yaw": 0.0, "coverage": float(res.coverage)})
			pre += 1
		return false
	var yaw := _building_yaw(ci)
	var tris := _rotated(_lod2_triangles(ci), yaw)
	var boxes: Array = []
	while pre < COLLIDER_PRESETS.size():                 # 最低単位が大きすぎて、箱ができなければ、次の細かさへ進む
		boxes = Lod2ColliderScript.split(tris, _preset_params(pre, ci))
		if not boxes.is_empty():
			break
		pre += 1
	if boxes.is_empty():
		return false
	return _set_split(ci, {"method": 0, "boxes": boxes, "inset": ins, "preset": pre, "yaw": yaw})


## 方式 m の細かさの数。
func preset_count(m: int) -> int:
	return OUTLINE_PRESETS.size() if m == 2 else (FOOTPRINT_PRESETS.size() if m == 1 else COLLIDER_PRESETS.size())


## 方式 m・細かさ pre の名前。
func preset_name(m: int, pre: int) -> String:
	var list: Array = OUTLINE_PRESETS if m == 2 else (FOOTPRINT_PRESETS if m == 1 else COLLIDER_PRESETS)
	return str((list[clampi(pre, 0, list.size() - 1)] as Dictionary).name)


## 外に面した壁を寄せる量だけを変える(箱は、そのまま)。保存まで行う。
func set_split_inset(ci: int, inset: float) -> bool:
	ci = primary_of(ci)
	if not _split.has(ci):
		return false
	var e: Dictionary = (_split[ci] as Dictionary).duplicate()
	e["inset"] = clampf(snappedf(inset, 0.01), 0.0, COLLIDER_INSET_MAX)
	return _set_split(ci, e)


## 分割の記録 e を、建物 ci に適用して保存する。保存できなければ、元へ戻して false。
func _set_split(ci: int, e: Dictionary) -> bool:
	var old = _split.get(ci)
	_split[ci] = e
	_materialize_split(ci)
	if not _save_split(str(collider_rows[ci][0])):
		if old != null:
			_split[ci] = old
			_materialize_split(ci)
		else:
			_split.erase(ci)
			_retire_slots(ci)
			_refresh_colliders(ci)
		_refresh_collider_markers()
		return false
	_refresh_collider_markers()
	return true


## 分割の記録を、控えた状態 e に戻す(エディットの取りやめ。e が空なら、分割を外す)。保存する。
func restore_split(ci: int, e: Dictionary) -> bool:
	ci = primary_of(ci)
	if e.is_empty():
		return reset_split(ci) if _split.has(ci) else true
	return _set_split(ci, e.duplicate(true))


## 建物 ci の分割を、やめて元の 1 つの箱に戻す。保存まで行う。保存できなければ、変えずに false。
func reset_split(ci: int) -> bool:
	ci = primary_of(ci)
	if not _split.has(ci):
		return true
	var old: Dictionary = _split[ci]
	_split.erase(ci)
	if not _save_split(str(collider_rows[ci][0])):
		_split[ci] = old                                   # 保存できなければ、変えない
		return false
	_retire_slots(ci)
	_refresh_colliders(ci)
	_refresh_collider_markers()
	return true


## 分割を全部やめる。戻した数を返す。記録を書けなかったときは -1(何も変えない)。
func reset_all_splits() -> int:
	var n := _split.size()
	var lands := {}
	for ci in _split:
		lands[str(collider_rows[ci][0])] = true
	var done: Array = []
	for land in lands:
		if not Lod2CollidersScript.save_land(land, _unapplied.get(land, {}), int(_land_counts.get(land, 0))):
			for l2 in done:                                # 途中で失敗したら、先に空にした地形の記録を、元へ戻す(何も変えなかった、にする)
				_save_split(str(l2))
			return -1
		done.append(land)
	for ci in _split.keys():
		_split.erase(ci)
		_retire_slots(int(ci))
		_refresh_colliders(int(ci))
	_refresh_collider_markers()
	return n


## 地形 land の分割を保存する。反映できなかった記録(その建物が、いまは LOD2 でない、など)も、消さずに残す。
func _save_split(land: String) -> bool:
	var entries: Dictionary = (_unapplied.get(land, {}) as Dictionary).duplicate()
	for ci in _split:
		if str(collider_rows[ci][0]) == land:
			entries[int(collider_rows[ci][1])] = _split[ci]
	return Lod2CollidersScript.save_land(land, entries, int(_land_counts.get(land, 0)))


## 建物を作り終えたあと、保存してある分割を反映する(非表示・底の高さの調節より先)。
func _apply_saved_colliders() -> void:
	for land in _land_counts:
		var saved: Dictionary = Lod2CollidersScript.load_land(land, int(_land_counts[land]))
		for row in saved:
			var ci: int = _row_ci.get("%s:%d" % [land, row], -1)
			if ci < 0 or not can_split(ci):
				if not _unapplied.has(land):
					_unapplied[land] = {}
				_unapplied[land][row] = saved[row]          # 反映できないが、消さずに保存し続ける
				continue
			_split[ci] = saved[row]
			_materialize_split(ci)


## 建物 ci の分割の枠を、全部使わない状態にする(判定・照準の原本の x を遠くへ置き、屋根の地面も無効)。枠は捨てず、再利用する。
func _retire_slots(ci: int) -> void:
	if not _slots.has(ci):
		return
	var s: Dictionary = _slots[ci]
	for slot in s.c:
		pick_colliders[int(slot) * Collision.STRIDE] = 1.0e9          # 照準の原本からも外す(使わない枠が、別の建物の照準を遮らないように)
		colliders[int(slot) * Collision.STRIDE] = 1.0e9
	s.nc = 0
	s.ng = 0
	for g in s.g:
		_ground.set_enabled(int(g), false)


## 分割の記録(_split[ci])の箱を、判定の枠・屋根の地面の箱へ書く(足りない枠は、配列の末尾に足す。余った枠は、無効にしておく)。
## 判定 = 外に面した壁を寄せた箱 + 裾の箱(`shrink_exposed`)、屋根の地面 = 寄せる前の箱(見える建物そのまま)。
func _materialize_split(ci: int) -> void:
	var sp: Dictionary = _split[ci]
	# JP: 箱の座標系は、LOD2 のメッシュの座標系 = ホルダーの座標系(x = スピンワード、y = 上、z = −軸方向。**yaw 無し**)。
	# LOD1 の箱(`_geo` の right・depth_dir)は、建物の向きに合わせて yaw があるので、使わない(使うと、箱が建物と違う向きになる)。原点 = 判定の底(sink を引いた位置)
	var xf: Transform3D = _lod2_xf0[ci]
	var up: Vector3 = xf.basis.y
	var lists := _oriented_lists(sp)
	var flight: Array = lists.flight                 # 判定(外に面した壁を寄せた箱)。向きつき [cx, cz, hw, hd, θ, h](メッシュの座標系)
	var ground: Array = lists.ground                 # 屋根の地面(寄せる前の、見える建物そのままの箱)
	var s: Dictionary = _slots.get(ci, {"c": [], "g": [], "nc": 0, "ng": 0, "cgeo": [], "ggeo": []})
	for k in flight.size():
		var b: Array = flight[k]
		var right: Vector3 = xf.basis * Vector3(cos(float(b[4])), 0.0, sin(float(b[4])))
		var bbase: Vector3 = xf * Vector3(float(b[0]), 0.0, float(b[1]))
		var w := float(b[2]) * 2.0
		var d := float(b[3]) * 2.0
		var ch := Collision.roof_height(float(b[5]))
		var slot: int
		if k < (s.c as Array).size():
			slot = int(s.c[k])
			_write_box(colliders, slot, bbase, up, right, 0.5 * w, 0.5 * d, ch)
		else:
			slot = colliders.size() / Collision.STRIDE
			Collision.append_exact(colliders, bbase, up, right, w, d, float(b[5]))
			collider_rows.append(collider_rows[ci])
			_extra_of[slot] = ci
			(s.c as Array).append(slot)
			(s.cgeo as Array).append({})
			pick_colliders.resize(colliders.size())
		_write_box(pick_colliders, slot, bbase, up, right, 0.5 * w, 0.5 * d, ch)
		var fplanes: Array = b[6] if b.size() > 6 else []
		_write_planes(colliders, slot, fplanes)
		_write_planes(pick_colliders, slot, fplanes)
		s.cgeo[k] = {"base": bbase, "ch": ch}
	s.nc = flight.size()
	for k in range(flight.size(), (s.c as Array).size()):             # 余った枠は、使わない(古い箱が、照準の原本に残らないように)
		pick_colliders[int(s.c[k]) * Collision.STRIDE] = 1.0e9
		colliders[int(s.c[k]) * Collision.STRIDE] = 1.0e9
	for k in ground.size():
		var b: Array = ground[k]
		var right: Vector3 = xf.basis * Vector3(cos(float(b[4])), 0.0, sin(float(b[4])))
		var bbase: Vector3 = xf * Vector3(float(b[0]), 0.0, float(b[1]))
		var w := float(b[2]) * 2.0
		var d := float(b[3]) * 2.0
		var gplanes: Array = b[6] if b.size() > 6 else []
		if k < (s.g as Array).size():
			_ground.update_prism(int(s.g[k]), bbase, up, right, 0.5 * w, 0.5 * d, float(b[5]), gplanes)
			s.ggeo[k] = {"base": bbase}
		else:
			(s.g as Array).append(_ground.add_prism(bbase, up, right, 0.5 * w, 0.5 * d, float(b[5]), gplanes))
			(s.ggeo as Array).append({"base": bbase})
	s.ng = ground.size()
	for k in range(ground.size(), (s.g as Array).size()):
		_ground.set_enabled(int(s.g[k]), false)
	_slots[ci] = s
	_offset_split(ci, offset_of(ci))
	_refresh_colliders(ci)


## 分割の記録 sp の箱を、向きつきの箱 [cx, cz, hw, hd, θ, h](メッシュの座標系)の 2 つの並びにする。
## flight = 判定用(外に面した壁だけ、inset 寄せる)、ground = 屋根の地面用(寄せる前)。
## 方式 0(段で分割)は、共通の向き yaw の軸にそろった箱 [x0, x1, z0, z1, h](回した座標系)から。方式 1(フットプリント)は、最初から向きつき。
func _oriented_lists(sp: Dictionary) -> Dictionary:
	var inset := float(sp.inset)
	if int(sp.get("method", 0)) == 2:                # 輪郭: 部品ごとの凸多角柱。[cx, cz, hw, hd, 0, h, planes]
		var fl: Array = []
		var gr: Array = []
		for pc: Dictionary in sp.boxes:
			var pf := Lod2FootprintScript.piece_prism(pc, inset)
			var pg := Lod2FootprintScript.piece_prism(pc, 0.0)
			if not pf.is_empty():
				fl.append([pf.cx, pf.cz, pf.hw, pf.hd, 0.0, float(pc.h), pf.planes])
			if not pg.is_empty():
				gr.append([pg.cx, pg.cz, pg.hw, pg.hd, 0.0, float(pc.h), pg.planes])
		return {"flight": fl, "ground": gr}
	if int(sp.get("method", 0)) == 1:
		return {"flight": Lod2FootprintScript.shrink_oriented(sp.boxes, inset), "ground": sp.boxes}
	var yaw: float = float(sp.get("yaw", 0.0))
	var flight: Array = []
	for b in Lod2ColliderScript.shrink_exposed(sp.boxes, inset):
		flight.append(_aligned_to_oriented(b, yaw))
	var ground: Array = []
	for b in sp.boxes:
		ground.append(_aligned_to_oriented(b, yaw))
	return {"flight": flight, "ground": ground}


## 回した座標系(x' = x cos yaw + z sin yaw、z' = −x sin yaw + z cos yaw)の、軸にそろった箱 [x0, x1, z0, z1, h] → 向きつきの箱。
func _aligned_to_oriented(b: Array, yaw: float) -> Array:
	var cx := (float(b[0]) + float(b[1])) * 0.5
	var cz := (float(b[2]) + float(b[3])) * 0.5
	var c := cos(yaw)
	var s := sin(yaw)
	return [c * cx - s * cz, s * cx + c * cz, (float(b[1]) - float(b[0])) * 0.5, (float(b[3]) - float(b[2])) * 0.5, yaw, float(b[4])]


## 配列 arr(colliders か pick_colliders)の枠 slot に、箱を書く(`Collision.STRIDE` の並び)。
func _write_box(arr: PackedFloat32Array, slot: int, base: Vector3, up: Vector3, right: Vector3, hw: float, hd: float, h: float) -> void:
	var o := slot * Collision.STRIDE
	arr[o] = base.x
	arr[o + 1] = base.y
	arr[o + 2] = base.z
	arr[o + 3] = up.x
	arr[o + 4] = up.y
	arr[o + 5] = up.z
	arr[o + 6] = right.x
	arr[o + 7] = right.y
	arr[o + 8] = right.z
	arr[o + 9] = hw
	arr[o + 10] = hd
	arr[o + 11] = h
	arr[o + 12] = 0.0                       # ただの箱(凸多角柱の半平面は、`_write_prism` が書く)


## 配列 arr の枠 slot に、凸多角柱の半平面 [a, b, c] を書く(planes が空 = ただの箱)。
func _write_planes(arr: PackedFloat32Array, slot: int, planes: Array) -> void:
	var o := slot * Collision.STRIDE
	arr[o + 12] = float(mini(planes.size(), Collision.PRISM_MAX))
	for j in Collision.PRISM_MAX:
		var has := j < planes.size()
		arr[o + Collision.PLANE0 + j * 3] = float(planes[j][0]) if has else 0.0
		arr[o + Collision.PLANE0 + j * 3 + 1] = float(planes[j][1]) if has else 0.0
		arr[o + Collision.PLANE0 + j * 3 + 2] = float(planes[j][2]) if has else 0.0


## 建物 ci の底の高さの調節 d(m)を、分割の箱にもかける(`set_building_offset` と同じ規則: 上げたときは底を元の位置のまま屋根を上げ、下げたときは底ごと下げる。屋根の地面は、底ごと動かす)。
func _offset_split(ci: int, d: float) -> void:
	if not _slots.has(ci):
		return
	var up: Vector3 = (_geo[ci] as Dictionary).up
	var s: Dictionary = _slots[ci]
	for k in int(s.nc):                                   # 使っている枠だけ(使わない枠の x を、書き戻さない)
		var geo: Dictionary = s.cgeo[k]
		var nb: Vector3 = (geo.base as Vector3) + up * minf(d, 0.0)
		var o := int(s.c[k]) * Collision.STRIDE
		var ch: float = float(geo.ch) + maxf(d, 0.0)
		pick_colliders[o] = nb.x
		pick_colliders[o + 1] = nb.y
		pick_colliders[o + 2] = nb.z
		pick_colliders[o + 11] = ch
		if colliders[o] < 1.0e8:                      # 有効な枠だけ x を書く(無効は、遠くへ置いたまま)
			colliders[o] = nb.x
		colliders[o + 1] = nb.y
		colliders[o + 2] = nb.z
		colliders[o + 11] = ch
	if _ground != null:
		for k in int(s.ng):
			_ground.set_base(int(s.g[k]), ((s.ggeo[k] as Dictionary).base as Vector3) + up * d)


## 建物 ci の、いま有効な判定の箱(ワールド)の変換。箱は単位の立方体を、この変換で置く。分割していなければ空。
func split_box_transforms(ci: int) -> Array:
	var out: Array = []
	ci = primary_of(ci)
	if not _slots.has(ci) or not _split.has(ci) or _hidden.has(ci) or not _use_split(ci):
		return out                              # 使っていない(非表示・「建物の詳細(LOD2)」が OFF)ときは、見せない
	var s: Dictionary = _slots[ci]
	for k in int(s.nc):
		var o := int(s.c[k]) * Collision.STRIDE
		var c := pick_colliders
		var base := Vector3(c[o], c[o + 1], c[o + 2])
		var up := Vector3(c[o + 3], c[o + 4], c[o + 5])
		var ax := Vector3(c[o + 6], c[o + 7], c[o + 8])
		var h := c[o + 11]
		if c[o + 12] > 0.0:
			continue                                    # 凸多角柱は、箱でなく、`split_prism_mesh` で描く
		out.append(Transform3D(Basis(ax * (c[o + 9] * 2.0), up * h, ax.cross(up) * (c[o + 10] * 2.0)), base + up * (h * 0.5)))
	return out


## 建物 ci の、いま有効な凸多角柱(判定の箱のうち、半平面を持つもの)を、押し出した形のメッシュ(ワールドの座標。両面)にして返す。無ければ null。
func split_prism_mesh(ci: int) -> ArrayMesh:
	ci = primary_of(ci)
	if not _slots.has(ci) or not _split.has(ci) or _hidden.has(ci) or not _use_split(ci):
		return null
	var s: Dictionary = _slots[ci]
	var verts := PackedVector3Array()
	var c := pick_colliders
	for k in int(s.nc):
		var slot := int(s.c[k])
		var o := slot * Collision.STRIDE
		if c[o + 12] <= 0.0:
			continue
		var base := Vector3(c[o], c[o + 1], c[o + 2])
		var up := Vector3(c[o + 3], c[o + 4], c[o + 5])
		var ax := Vector3(c[o + 6], c[o + 7], c[o + 8])
		var az := ax.cross(up)
		var h := c[o + 11]
		var poly := Collision.prism_polygon(c, slot)
		var n := poly.size()
		if n < 3:
			continue
		var lo: Array = []
		var hi: Array = []
		for p in poly:
			var q := base + ax * p.x + az * p.y
			lo.append(q)
			hi.append(q + up * h)
		for i in n:                                         # 側面(両面)
			var j := (i + 1) % n
			for tri in [[lo[i], lo[j], hi[j]], [lo[i], hi[j], hi[i]]]:
				verts.append_array(PackedVector3Array([tri[0], tri[1], tri[2], tri[2], tri[1], tri[0]]))
		for i in range(1, n - 1):                           # 上面(両面)
			verts.append_array(PackedVector3Array([hi[0], hi[i], hi[i + 1], hi[i + 1], hi[i], hi[0]]))
	if verts.is_empty():
		return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## 建物 ci の、いま使っている判定の箱の数(裾の箱を含む)。使っていなければ 0。
func split_box_count(ci: int) -> int:
	ci = primary_of(ci)
	if not _slots.has(ci) or not _split.has(ci) or _hidden.has(ci) or not _use_split(ci):
		return 0
	return int((_slots[ci] as Dictionary).nc)


## 緑の目印(分割した建物の、判定の箱。衝突判定を選ぶモードの間だけ)。
func collider_markers_visible(on: bool) -> void:
	_collider_markers_wanted = on
	_refresh_collider_markers()


func _refresh_collider_markers() -> void:
	if _collider_markers != null:
		_collider_markers.queue_free()
		_collider_markers = null
	if not _collider_markers_wanted or _split.is_empty():
		return
	var xfs: Array = []
	var prism_meshes: Array = []
	for ci in _split:
		xfs.append_array(split_box_transforms(int(ci)))
		var pm := split_prism_mesh(int(ci))
		if pm != null:
			prism_meshes.append(pm)
	if xfs.is_empty() and prism_meshes.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	var mesh := BoxMesh.new()
	mesh.size = Vector3.ONE
	mm.mesh = mesh
	mm.instance_count = xfs.size()
	for i in xfs.size():
		mm.set_instance_transform(i, xfs[i])
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.2, 0.9, 0.35, 0.35)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_collider_markers = MultiMeshInstance3D.new()
	_collider_markers.name = "ColliderMarkers"
	_collider_markers.multimesh = mm
	_collider_markers.material_override = mat
	_collider_markers.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_collider_markers)
	for pm: ArrayMesh in prism_meshes:                  # 凸多角柱は、箱でなく押し出した形で(ワールドの座標なので、ここでは top_level)
		var mi := MeshInstance3D.new()
		mi.mesh = pm
		mi.material_override = mat
		mi.top_level = true
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_collider_markers.add_child(mi)


# --- 建物の底の高さの調節(`home_picker.gd` の HIDE モード。丘・斜面の建物が、地面にめり込む・浮くのを直す) ------------------

## 建物 ci の底の調節量(m。> 0 で上げる)。無ければ 0。
func offset_of(ci: int) -> float:
	return float((_offset.get(ci, Vector2.ZERO) as Vector2).x)


## 建物 ci の調節の基準の番号(`REF_NAMES`)。調節が無ければ 0(中心)。
func offset_ref(ci: int) -> int:
	return int((_offset.get(ci, Vector2.ZERO) as Vector2).y)


## 建物 ci の底の高さを、調節量 d(m)・基準の番号 ref にする(見た目・F-16 の判定・屋根の地面・照準の原本。保存はしない)。
## 箱は、上げたときは底を元の位置のまま延ばして浮かせず、下げたときは底ごと下げる。LOD2 は、全体を動かす。
func set_building_offset(ci: int, d: float, ref: int) -> void:
	if not _geo.has(ci):
		return
	d = snappedf(d, 0.01)
	if absf(d) < 0.005:
		d = 0.0
	if d == 0.0 and (ref == 0 or ref == REF_MANUAL):
		_offset.erase(ci)                          # 調節なし(中心・0 m の手動)。基準が 1〜5 なら、0 m でも基準を覚える(J が次へ進めるように)
	else:
		_offset[ci] = Vector2(d, ref)
	var g: Dictionary = _geo[ci]
	var up: Vector3 = g.up
	var bottom := minf(d, 0.0) - float(g.sink)
	var top := float(g.h) + d
	var xform := Transform3D(Basis(g.right * float(g.width), up * (top - bottom), g.depth_dir * float(g.depth)), (g.base as Vector3) + up * ((top + bottom) * 0.5))
	var ref_arr: Array = _box_ref[ci]
	ref_arr[2] = xform
	if not _hidden.has(ci):
		(ref_arr[0] as MultiMesh).set_instance_transform(ref_arr[1], xform)
	# 判定: 上げたときは、底を元の位置のまま屋根を d 上げる(見える箱と同じ。底に判定の穴を作らない)。下げたときは、底ごと下げる(高さは同じ)
	var nb: Vector3 = (g.col_base as Vector3) + up * minf(d, 0.0)
	var o := ci * Collision.STRIDE
	pick_colliders[o] = nb.x
	pick_colliders[o + 1] = nb.y
	pick_colliders[o + 2] = nb.z
	pick_colliders[o + 11] = float(g.ch) + maxf(d, 0.0)
	if not _hidden.has(ci) and not _use_split(ci):
		colliders[o] = nb.x                       # 非表示の建物・分割の箱を使っている建物は、x を遠くへ置いたまま(戻すとき pick_colliders から戻す)
	colliders[o + 1] = nb.y
	colliders[o + 2] = nb.z
	colliders[o + 11] = pick_colliders[o + 11]
	if _ground != null and _ground_index.has(ci):
		_ground.set_base(_ground_index[ci], (g.col_base as Vector3) + up * d)       # 屋根の地面は、屋根の高さだけ見る(底ごと d 動かす)
	if _lod2_holder.has(ci):
		var xf0: Transform3D = _lod2_xf0[ci]
		(_lod2_holder[ci] as Node3D).transform = Transform3D(xf0.basis, xf0.origin + up * d)
	_offset_split(ci, d)


## 調節の変更を、保存まで行う。保存できなければ元へ戻して false。非表示の建物・地形の建物でないものは変えない(false)。
func change_offset(ci: int, d: float, ref: int) -> bool:
	if not _geo.has(ci) or _hidden.has(ci):
		return false
	var old: Vector2 = _offset.get(ci, Vector2.ZERO)
	set_building_offset(ci, d, ref)
	if not _save_hidden(str(collider_rows[ci][0])):
		set_building_offset(ci, old.x, int(old.y))
		return false
	return true


## 建物 ci の調節の基準を、次へ切り替える(中心 → フットプリントの最低・平均・最高 → 周囲の平均・最高 → 中心。手動の値からは中心へ)。
## 調節量は、地形の高さの範囲(`offset_range`)の中。保存まで行う。
func cycle_reference(ci: int) -> bool:
	var cur := offset_ref(ci)
	var nxt := 0 if cur >= REF_MANUAL - 1 else cur + 1
	var r := _reference_offset(ci, nxt)
	if is_nan(r):
		return false
	var span := offset_range(ci)
	return change_offset(ci, clampf(r, span.x, span.y), nxt)


## 底を delta(m)だけ動かす(M/N)。地形の高さの範囲(`offset_range`)の外へは出ない(浮かせる・埋めるのが目的でない)。基準は「手動」になる。
func nudge_offset(ci: int, delta: float) -> bool:
	if _terrain_samples(ci).is_empty():
		return false                              # 地形の高さが取れないときは、範囲が分からないので動かさない
	var cur := offset_of(ci)
	var span := offset_range(ci)
	return change_offset(ci, clampf(cur + delta, minf(span.x, cur), maxf(span.y, cur)), REF_MANUAL)      # 範囲の外にある保存値は、跳ばさない


## 調節を消す(元のデータ = 中心に戻す)。
func reset_offset(ci: int) -> bool:
	return change_offset(ci, 0.0, 0)


## 調節できる範囲 Vector2(最小, 最大)(m。中心の地形の高さを 0 とした、フットプリントと周囲の地形の高さの最低〜最高。0 を含む)。標本が取れなければ (0, 0)。
func offset_range(ci: int) -> Vector2:
	var sm := _terrain_samples(ci)
	if sm.is_empty():
		return Vector2.ZERO
	var lo := 0.0
	var hi := 0.0
	for arr in [sm.foot, sm.ring]:
		for v in (arr as PackedFloat32Array):
			lo = minf(lo, float(v) - float(sm.center))
			hi = maxf(hi, float(v) - float(sm.center))
	return Vector2(lo, hi)


## 基準 ref(`REF_NAMES`。手動を除く)の調節量(m)。標本が取れなければ NaN。
func _reference_offset(ci: int, ref: int) -> float:
	var sm := _terrain_samples(ci)
	if sm.is_empty():
		return NAN
	var foot: PackedFloat32Array = sm.foot
	var ring: PackedFloat32Array = sm.ring
	var c: float = sm.center
	match ref:
		1: return _min_of(foot) - c
		2: return _mean_of(foot) - c
		3: return _max_of(foot) - c
		4: return _mean_of(ring) - c
		5: return _max_of(ring) - c
	return 0.0


static func _min_of(a: PackedFloat32Array) -> float:
	var m := INF
	for v in a:
		m = minf(m, v)
	return m


static func _max_of(a: PackedFloat32Array) -> float:
	var m := -INF
	for v in a:
		m = maxf(m, v)
	return m


static func _mean_of(a: PackedFloat32Array) -> float:
	var t := 0.0
	for v in a:
		t += v
	return t / maxf(a.size(), 1)


## 建物 ci の足元の、見えている地面の高さの標本(控える)。center = 中心、foot = フットプリントの内側(5 × 5 の格子。角を含む)、
## ring = フットプリントの外側の、縁から RING_OFFSETS m の輪(矩形の周り)。地形が無いときは空。
func _terrain_samples(ci: int) -> Dictionary:
	if _samples.has(ci):
		return _samples[ci]
	var set = _terrain_set()
	if set == null or not _geo.has(ci):
		return {}
	var g: Dictionary = _geo[ci]
	var hw := float(g.width) * 0.5
	var hd := float(g.depth) * 0.5
	var foot := PackedFloat32Array()
	for iu in 5:
		for iv in 5:
			_append_sample(foot, _terrain_at(set, g, (iu - 2) * 0.5 * hw, (iv - 2) * 0.5 * hd))
	var ring := PackedFloat32Array()
	for m: float in RING_OFFSETS:
		var xh := hw + m
		var zh := hd + m
		for i in 9:
			var t := -1.0 + 0.25 * i
			_append_sample(ring, _terrain_at(set, g, t * xh, zh))
			_append_sample(ring, _terrain_at(set, g, t * xh, -zh))
			_append_sample(ring, _terrain_at(set, g, xh, t * zh))
			_append_sample(ring, _terrain_at(set, g, -xh, t * zh))
	# 中心の高さは、建物の底(元データの floor_h)。差をここへ足すので、地形のメッシュの補間値ではなく、実際の底の高さを基準にする
	var sm := {"center": ColonyPhysics.altitude_at(g.base), "foot": foot, "ring": ring}
	_samples[ci] = sm
	return sm


## 建物の中心から、幅の向きに x m・奥行きの向きに z m の位置の、見えている地面の高さ(m。床から)。地形のセクタ・軸方向の外(地形の端の向こう)は NAN。
func _terrain_at(set, g: Dictionary, x: float, z: float) -> float:
	var pt: Vector3 = (g.base as Vector3) + (g.right as Vector3) * x + (g.depth_dir as Vector3) * z
	var angle := ColonyPhysics.angle_deg_at(pt)
	if absf(pt.x) > ColonyPhysics.LENGTH * 0.5 or set.field_for_sector(set.sector_at(angle)) == null:
		return NAN
	return float(set.surface_altitude(angle, pt.x))


func _append_sample(arr: PackedFloat32Array, v: float) -> void:
	if is_finite(v):
		arr.append(v)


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
	if not _markers_wanted or _hidden.size() == _zone_hidden.size():          # 自動で隠した建物(山の範囲)には、印を付けない
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	var mesh := BoxMesh.new()
	mesh.size = Vector3.ONE
	mm.mesh = mesh
	mm.instance_count = _hidden.size() - _zone_hidden.size()
	var n := 0
	var c := pick_colliders
	for ci in _hidden:
		if _zone_hidden.has(ci):
			continue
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
	for ci in _split:                  # 分割した建物の判定も、LOD2 の ON = 分割の箱、OFF = 元の 1 つの箱 に合わせる
		_refresh_colliders(int(ci))
	_refresh_collider_markers()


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
	# JP: 円周方向の道。陸地セクタを端から端まで通す(河の橋は、2026-11-22 に撤去した)。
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


# --- 帯メッシュ -----------------------------------------------------------

## 内壁に沿った円弧状の帯を張る。道に使う(今後、陸の橋を架けるときにも使う)。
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

	# JP: solid = true(橋など歩いて渡るもの)は当たり判定が要る。板からそのまま三角形コライダを作る。
	var body := StaticBody3D.new()
	body.name = node_name
	var shape := CollisionShape3D.new()
	shape.name = "Shape"
	shape.shape = mesh.create_trimesh_shape()
	body.add_child(shape)
	body.add_child(mesh_instance)
	add_child(body)
