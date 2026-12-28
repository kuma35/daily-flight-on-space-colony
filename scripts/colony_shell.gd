extends Node3D
## Generates the colony inner wall.
##
## JP: 半径3000m・長さ30kmの円筒の内側を、60度ずつ6枚のセクタメッシュとして生成する。
## 陸地3枚と採光窓3枚が交互に並ぶ(元プロジェクトの SPEC.md 8.7)。
##
## 手置きせずスクリプトで作るのは Phase 2 の colony_view.gd と同じ方針。
## 当たり判定は持たせない。地面との接触は ColonyPhysics.constrain_to_shell() が数式で解く。
## 18.8km x 30km ぶんの ConcavePolygonShape3D を作るのは無駄なため。

## セクタ1枚あたりの円周方向の分割数。120分割で 0.5度 = 26m。
## JP: 平らな三角形は弦なので、面の中央が理想の円より内側(=上)に来る。
## 60分割(1度=52m)では 11cm ずれ、足元が地面に埋まって見えた。120分割なら 2.9cm に収まる。
const CIRCUM_SEGMENTS := 120
## 軸方向の分割数。100分割で 300m。
const AXIAL_SEGMENTS := 100

## 陸地セクタのインデックス。0 が部屋のある陸地A(θ = -30〜+30度)。
const LAND_SECTORS := [0, 2, 4]
const WINDOW_SECTORS := [1, 3, 5]

## 地形(高さの表の読み込みと、メッシュ作り)。`class_name` でなく preload で参照する(`--script` の検査で認識されないため)。
const LoadTimer = preload("res://scripts/load_timer.gd")
const TerrainSetScript = preload("res://scripts/terrain_set.gd")
const TerrainMeshScript = preload("res://scripts/terrain_mesh.gd")
const EndMountainScript = preload("res://scripts/end_mountain.gd")
const EndDomeScript = preload("res://scripts/end_dome.gd")

## 部屋の周囲に密に置く畑・林のパッチ数と、その広がり(m)。
const NEAR_PATCHES := 1200
const NEAR_RANGE := 2500.0
## 全周にまばらに置くパッチ数。遠景用なので1枚を大きくする。
const FAR_PATCHES := 1600

## パッチの円周方向の幅(m)。層ごとに固定する。
## JP: 板を円筒の曲率に沿って曲げてあるので、幅を変えると曲率が合わなくなる。
## そのため幅は固定し、長さ(軸方向)だけインスタンスごとに伸縮させる。
## 円筒は軸方向にはまっすぐなので、そちらは伸ばしても曲率のずれが出ない。
const NEAR_PATCH_WIDTH := 60.0
const FAR_PATCH_WIDTH := 110.0
## 曲げた板の幅方向の分割数。
const PATCH_SEGMENTS := 8
## 夜の街明かりの数。
const LIGHT_COUNT := 900
## 乱数の種。起動ごとに配置が変わらないよう固定する。
const SCATTER_SEED := 20260827

## 地面から浮かせる高さ(m)。板が内壁のポリゴンに埋もれないだけの最小限にする。
## JP: 以前は板を平らなまま置いていたので、幅120mだと端が円弧から 0.6m ずれ、
## それを隠すために 0.8m 持ち上げていた。すると**その上を歩いたときに緑の面が
## 腰の高さに来て、下半身が隠れて沈み込んだように見えた**。
## 板を曲率に沿って曲げたので、この高さは内壁のポリゴンとの差(2.9cm)を
## 上回るだけでよくなった(2.9cm に少し余裕を足して 10cm)。
const PATCH_LIFT := 0.10
const LIGHT_LIFT := 0.10

## 地形(`terrain_field.gd`)の置き場所と、メッシュの粗さ(セル何個おきに頂点を置くか。1 = 10 m 間隔)。
## JP: データが無ければ、地形なし(今までの平らな陸)。データは PLATEAU 由来で、リポジトリに入れない(user:// に置く)。
## 地形を使うか。既定は使わない。屋外(colony.tscn)と飛行(f16.tscn)の場面が true。地形があれば、ロボット・ビークルは、見えている地面の上を歩く・走る
## (`ColonyPhysics.terrain`。`register_physics`)。屋内の場面の窓の外の景色(`indoor_scene.gd`)も true(物理には登録しない)。
@export var use_terrain := false
## 地形の置き場所(この下の、meta.json があるフォルダを、すべて読む。meta.json の sector で、陸のセクタが決まる)。
@export var terrain_dir := "user://terrain"
## 読む地形のフォルダ名(空なら、terrain_dir の下のすべて)。計測・検査で、一部の地形だけを読むときに使う。
@export var terrain_names := PackedStringArray()
@export var terrain_step := 3
## 地形を `ColonyPhysics.terrain` に登録するか(ロボット・ビークルが地形の上を歩く。屋外・飛行の場面)。屋内の場面の窓の外の景色では false。
@export var register_physics := true
## 地形に航空写真(`photo.webp`。あれば)を貼るか。写真のない所(α = 0)は頂点色のまま。
@export var use_terrain_photo := true
## 端の山(`user://endcap/<north|south>/`。あれば。半球の内側に貼る)を作るか。屋外・飛行の場面が true。データが無ければ何も変わらない(SPECS/end-mountain.md)。
@export var use_end_mountains := false

## 読み込んだ地形(`terrain_set.gd`。1 枚も無ければ null)。飛行の衝突判定が、地面の高さに使う。
var terrain = null
## 読み込んだ端の山 {"south": EndMountain, "north": ...}(無い側は入らない)。
var end_mountains := {}

var _window_material: StandardMaterial3D
var _light_material: StandardMaterial3D


func _ready() -> void:
	LoadTimer.mark("(ColonyShell の前まで)")
	LoadTimer.progress("地形を読み込み中…", 0.05)
	if use_terrain:
		var set = TerrainSetScript.new()
		terrain = set if set.load_base(terrain_dir, terrain_names) else null
		LoadTimer.mark("地形の読み込み(高さ・flags・写真の画像のファイル読み)")
		_load_end_mountains()
		LoadTimer.mark("端の山の読み込み")
		_check_airports()
		LoadTimer.progress("地形のメッシュ・航空写真を作成中…", 0.10)
		if terrain != null:
			for f in terrain.fields:
				var nodes: Array = TerrainMeshScript.nodes_for(f, terrain_step)
				f.set_mesh_nodes(nodes[0], nodes[1])
			if register_physics:
				ColonyPhysics.terrain = terrain
	_build_sectors()
	LoadTimer.mark("セクタ(地形のメッシュ・写真のテクスチャ・内壁)の構築")
	LoadTimer.progress("端の半球・街灯を作成中…", 0.33)
	_build_end_domes()
	_build_airports()
	_scatter_patches()
	_scatter_lights()
	LoadTimer.mark("端の半球・畑・街灯")


func _exit_tree() -> void:
	if register_physics and ColonyPhysics.terrain != null and ColonyPhysics.terrain == terrain:
		ColonyPhysics.terrain = null


## セクタ index が、地形で置き換えたセクタか。畑・街灯・道などの小物は、そこには置かない。
func _is_terrain_sector(index: int) -> bool:
	return terrain != null and terrain.has_sector(index)


# --- 両端の半球 -------------------------------------------------------------

## 両端の半球(`end_dome.gd`)。高度(床からの高さ)の色分けは、森林限界 1300 m まで緑・2500 m まで茶・その上は灰(構造体)。
## 円筒の端(x = ±LENGTH/2)から先が半球で、一番奥は ±(LENGTH/2 + RADIUS)。陸の端の高さは、半球の手前 1.5 km で 0 へ下げる。
func _build_end_domes() -> void:
	for side: String in ["south", "north"]:
		var sign_x := -1.0 if side == "south" else 1.0           # 南 = x が負の端(HUD の方位 180)
		var mesh_instance := MeshInstance3D.new()
		mesh_instance.name = "EndDome%s" % ("Plus" if sign_x > 0.0 else "Minus")
		mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mesh_instance)
		_build_dome(side, mesh_instance, UiState.end_mountain)
	_mountains_shown = UiState.end_mountain


## 半球 1 つの面とメッシュを作る(作り直す)。with_mountain かつ、その側の山のデータがあれば、山を貼る。
func _build_dome(side: String, mesh_instance: MeshInstance3D, with_mountain: bool) -> void:
	var sign_x := -1.0 if side == "south" else 1.0
	var mtn = end_mountains.get(side) if with_mountain else null
	var dome = EndDomeScript.new()
	var edge := Callable()
	if terrain != null:
		edge = func(angle: float) -> float: return _edge_height(angle, sign_x)
	dome.build(sign_x, edge, mtn)
	if terrain != null:
		terrain.domes[int(sign_x)] = dome
	var mesh: ArrayMesh = dome.build_mesh()
	for i in mesh.get_surface_count():
		mesh.surface_set_material(i, _dome_material())
	if mtn != null and use_terrain_photo:
		var photo: Image = mtn.load_photo()
		if photo != null:
			var material := _terrain_photo_material(photo)
			material.shader.code = material.shader.code.replace("shader_type spatial;", "shader_type spatial;\nrender_mode cull_disabled;")
			mesh.surface_set_material(0, material)
	mesh_instance.mesh = mesh


## 陸の端(sign_x の側)の、角度 angle の高さ。セクタの境では、両側の高いほう。
func _edge_height(angle: float, sign_x: float) -> float:
	var axial := sign_x * (ColonyPhysics.LENGTH * 0.5 - 0.01)
	return maxf(terrain.surface_altitude(angle - 0.01, axial), terrain.surface_altitude(angle + 0.01, axial))


func _dome_material() -> StandardMaterial3D:
	var material := _land_material()
	# 鏡面反射を切る: 粗い面なので見た目はほぼ変わらない。Android(Adreno・Mobile)では、端の面の全体が、ときどき白く光った
	# (切れかけの蛍光灯のよう。user 報告 2026-12-03)。空港の舗装が真っ黒に化けた件(`airport.gd`)と同じ材質の組み合わせ
	material.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	return material


## 端の山のデータを読む。データが無い側は、読まない(凹凸の無い半球)。
func _load_end_mountains() -> void:
	if not use_end_mountains or terrain == null:
		return                           # 陸の地形が無いと、衝突に山が入らないので、山も貼らない
	for side: String in ["south", "north"]:
		var em = EndMountainScript.load_dir("user://endcap".path_join(side), side)
		if em != null:
			end_mountains[side] = em
	if not end_mountains.is_empty():
		UiState.changed.connect(_on_ui_changed)


## 空港(`airport.json`)が置ける場所か調べる(端の山の接合のあと)。置けなければ、理由を警告に出して、その空港は作らない。
func _check_airports() -> void:
	if terrain == null:
		return
	for f in terrain.fields:
		if f.airport == null:
			continue
		var reason: String = f.airport.check_site(f)
		if reason != "":
			push_warning("空港を置けない(%s): %s" % [f.dir.get_file(), reason])
			f.airport = null


## 空港の見える部分(舗装・草・標示・建物)。衝突の箱は `ColonyProps`、建物の自動非表示も `ColonyProps`。
func _build_airports() -> void:
	if terrain == null:
		return
	for a in terrain.airports():
		a.build_nodes(self)


## メニューの「端の山を表示」を切り替えたら、半球の面(表示と衝突)を作り直す。
func _on_ui_changed() -> void:
	set_end_mountains_active(UiState.end_mountain)


## 端の山を、貼る・貼らないにする。貼らないとき: 凹凸の無い半球。
var _mountains_shown := true


func set_end_mountains_active(on: bool) -> void:
	if end_mountains.is_empty() or _mountains_shown == on:
		return
	_mountains_shown = on
	var t0 := Time.get_ticks_msec()
	for side: String in end_mountains:
		_build_dome(side, get_node("EndDome%s" % ("Minus" if side == "south" else "Plus")), on)
	if LoadTimer.enabled():
		print("端の山を%s(%d ms)" % ["表示" if on else "非表示にした", Time.get_ticks_msec() - t0])


# --- 内壁本体 -------------------------------------------------------------

func _build_sectors() -> void:
	for index in ColonyPhysics.SECTOR_COUNT:
		var is_land: bool = index in LAND_SECTORS
		var mesh_instance := MeshInstance3D.new()
		mesh_instance.name = ("Land%d" % index) if is_land else ("Window%d" % index)
		if is_land and _is_terrain_sector(index):
			# JP: 地形のある陸は、高さの表から作る。地形のない所は、今までの陸と同じ色にする
			mesh_instance.mesh = TerrainMeshScript.build(terrain.field_for_sector(index), terrain_step, func(deg: float, axial: float) -> Color: return _surface_color(deg, axial, true))
		else:
			mesh_instance.mesh = _build_sector_mesh(index, is_land)
		var photo: Image = null
		if use_terrain_photo and is_land and _is_terrain_sector(index):
			photo = terrain.field_for_sector(index).load_photo()
		if photo != null:
			mesh_instance.material_override = _terrain_photo_material(photo)
		else:
			mesh_instance.material_override = _land_material() if is_land else _make_window_material()
		# JP: 内壁は自分自身に影を落とす意味がないうえ、30km 先まで影を計算させたくない。
		mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mesh_instance)


## セクタ1枚ぶんの円筒面を張る。
## JP: 法線は中心軸を向く(内側から見るため)。頂点カラーで大きなむらを入れておくと、
## テクスチャ無しでも遠景が単色の帯にならずに済む。
func _build_sector_mesh(index: int, is_land: bool) -> ArrayMesh:
	var start_deg := index * ColonyPhysics.SECTOR_DEGREES - ColonyPhysics.SECTOR_DEGREES * 0.5
	var half_length := ColonyPhysics.LENGTH * 0.5

	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()

	for ci in CIRCUM_SEGMENTS + 1:
		var deg := start_deg + ColonyPhysics.SECTOR_DEGREES * float(ci) / CIRCUM_SEGMENTS
		for ai in AXIAL_SEGMENTS + 1:
			var axial := lerpf(-half_length, half_length, float(ai) / AXIAL_SEGMENTS)
			var pos := ColonyPhysics.surface_position(deg, axial)
			vertices.append(pos)
			normals.append(ColonyPhysics.up_at(pos))
			colors.append(_surface_color(deg, axial, is_land))

	var stride := AXIAL_SEGMENTS + 1
	for ci in CIRCUM_SEGMENTS:
		for ai in AXIAL_SEGMENTS:
			var v0 := ci * stride + ai
			var v1 := v0 + 1
			var v2 := v0 + stride
			var v3 := v2 + 1
			# JP: 内側(中心軸の側)から見て表になる向きに張る。逆に張ると
			# 背面カリングで内壁がまるごと消え、背景の霧だけが見える(元プロジェクトの SPEC.md 8.22)。
			indices.append_array([v0, v1, v2, v1, v3, v2])

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## 頂点カラー。ゆるやかなむらを2つの正弦波で作る。
## JP: ノイズテクスチャを使わないのは、この規模では波2本で足りるため。
func _surface_color(deg: float, axial: float, is_land: bool) -> Color:
	var arc := deg_to_rad(deg) * ColonyPhysics.RADIUS
	var n := 0.5
	n += 0.25 * sin(arc * 0.0042 + axial * 0.0013)
	n += 0.25 * sin(arc * 0.0131 - axial * 0.00037)
	if is_land:
		return Color(0.20, 0.33, 0.15).lerp(Color(0.42, 0.55, 0.24), n)
	# JP: 採光窓(河)は暫定で空色にしてある。陸地と一目で区別できることを優先した。
	# 実際の色はミラーの構造と河の構造(水深・流れ・向こうに透ける採光窓)で決まるので、
	# 詰めるのは今後の課題(元プロジェクトの SPEC.md 9章)。
	return Color(0.35, 0.60, 0.88).lerp(Color(0.55, 0.78, 0.97), n)


## 航空写真つきの地形のマテリアル。写真(α > 0)は写真の色、写真のない所(α = 0)は頂点色。速度と軽さ重視で、テクスチャは 1 枚・1 回の引きだけ。
## テクスチャは、α = 0 の所の RGB を、最も近い写真の色で広げてある(`tools/gsi/photo_bake.py` の dilate)。そのため `mix(頂点色, 写真, α)` で重ねると、
## フィルタ・ミップマップで α が中間になる縁でも、暗い縁取りが出ない(RGB を 0 にしてあると、縁が暗くなる)。
const PHOTO_SHADER_CODE := "shader_type spatial;\nuniform sampler2D photo : source_color, filter_linear_mipmap, repeat_disable;\nvoid fragment() {\n\tvec4 p = texture(photo, UV);\n\tALBEDO = mix(COLOR.rgb, p.rgb, p.a);\n\tROUGHNESS = 0.95;\n}\n"


func _terrain_photo_material(photo: Image) -> ShaderMaterial:
	photo.generate_mipmaps()
	var shader := Shader.new()
	shader.code = PHOTO_SHADER_CODE
	if OS.has_feature("android"):
		# JP: Android(Adreno)では鏡面反射が化けて、黒・白に光ることがあるので切る(`scripts/android/specular_off.gd` は ShaderMaterial を直せない)
		shader.code = shader.code.replace("shader_type spatial;", "shader_type spatial;\nrender_mode specular_disabled;")
	var material := ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("photo", ImageTexture.create_from_image(photo))
	return material


func _land_material() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.roughness = 0.95
	return material


## 採光窓(河)の発光色。
## JP: 地の色(頂点カラー)をいくら青くしても、emission が白く強いと足し込みで白飛びして
## 見た目が変わらない。河を空色に見せるには emission も空色に寄せる必要がある。
const RIVER_EMISSION := Color(0.40, 0.68, 1.0)
## 採光窓の emission の強さの上限。
## JP: 2.5 だと albedo が完全に埋もれるので、色が読める範囲まで落としてある。
const RIVER_GLOW_MAX := 0.9


## 採光窓(河)のマテリアル。emission の強さは時刻に連動させる。
func _make_window_material() -> StandardMaterial3D:
	if _window_material == null:
		_window_material = StandardMaterial3D.new()
		_window_material.vertex_color_use_as_albedo = true
		_window_material.roughness = 0.15
		_window_material.metallic = 0.3
		_window_material.emission_enabled = true
		_window_material.emission = RIVER_EMISSION
		if OS.has_feature("android"):
			# JP: Android(Adreno・Mobile)では、艶のある窓の鏡面反射が化けて、窓と端の壁のあたりが、高速に白く光ったり
			# 戻ったりした(切れかけの蛍光灯のよう。user 報告 2026-12-03)。Android だけ鏡面反射を切る(PC の艶は残す)
			_window_material.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	return _window_material


# --- 装飾 -----------------------------------------------------------------

## 畑(明るい黄緑)と林(濃い緑)のパッチを散らす。
## JP: 板が多いので MultiMesh でまとめる。板は内壁の曲率に沿って曲げてあるので、
## 地面から 5cm 浮かせるだけで済む。長辺は軸方向(X)に取り、そちらだけ伸縮させる。
func _scatter_patches() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = SCATTER_SEED
	_add_patch_layer(rng, "NearPatches", NEAR_PATCHES, [0], NEAR_RANGE, NEAR_PATCH_WIDTH, 100.0, 400.0)
	_add_patch_layer(
		rng, "FarPatches", FAR_PATCHES, LAND_SECTORS, ColonyPhysics.LENGTH * 0.5,
		FAR_PATCH_WIDTH, 400.0, 1200.0
	)


func _add_patch_layer(
	rng: RandomNumberGenerator,
	node_name: String,
	count: int,
	sectors: Array,
	axial_range: float,
	width: float,
	min_length: float,
	max_length: float,
) -> void:
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.mesh = _curved_patch_mesh(width)
	multimesh.instance_count = count

	var half_sector: float = ColonyPhysics.SECTOR_DEGREES * 0.5
	var kept := 0
	for i in count:
		var sector: int = sectors[rng.randi() % sectors.size()]
		var deg := sector * ColonyPhysics.SECTOR_DEGREES + rng.randf_range(-half_sector, half_sector)
		var axial := rng.randf_range(-axial_range, axial_range)
		var length := rng.randf_range(min_length, max_length)
		# JP: 乱数は毎回同じだけ引く(他のセクタの配置を、地形の有無で変えないため)
		var is_field := rng.randf() < 0.55
		var tint := rng.randf() * 0.5
		if _is_terrain_sector(sector):
			continue
		var pos := ColonyPhysics.surface_position(deg, axial, PATCH_LIFT)
		# JP: 幅(Z)は 1.0 のまま。曲げた形が崩れるので伸縮させない。
		multimesh.set_instance_transform(kept, _surface_transform(pos, length, 1.0))
		# JP: 田畑(明るい黄緑)と雑木林(濃い緑)を混ぜる。一様な緑だと平面に見えてしまう。
		var base := Color(0.55, 0.66, 0.26) if is_field else Color(0.16, 0.27, 0.13)
		multimesh.set_instance_color(kept, base.lerp(Color(0.35, 0.45, 0.20), tint))
		kept += 1
	multimesh.visible_instance_count = kept     # JP: 地形のセクタ(畑・林を置かない)を除いた数だけ描く。instance_count を変えるとバッファが消える

	var instance := MultiMeshInstance3D.new()
	instance.name = node_name
	instance.multimesh = multimesh
	instance.material_override = _land_material()
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(instance)


## 内壁の曲率に沿って曲げた板。MultiMesh の元メッシュに使う。
##
## JP: ローカル系は Y が上・X が軸方向・Z が円周方向。長さ方向(X)は ±0.5 にしてあり、
## インスタンス側で実寸に伸ばす。円周方向(Z)は曲げてあるぶん伸縮できないので実寸で作る。
## 曲率はコロニーのどこでも同じなので、1つ作れば全インスタンスで使い回せる。
##
## 中心から円周方向に z だけ離れた点は、接平面から R(1-cos(z/R)) だけ中心軸側へ持ち上がる。
## 幅110mなら端で 0.5m。以前はこれを平らな板で近似していたので、
## ずれを隠すために板ごと 0.8m 浮かせる必要があった。
func _curved_patch_mesh(width: float) -> ArrayMesh:
	var radius: float = ColonyPhysics.RADIUS
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var indices := PackedInt32Array()

	for i in PATCH_SEGMENTS + 1:
		var offset := lerpf(-width * 0.5, width * 0.5, float(i) / PATCH_SEGMENTS)
		var phi := offset / radius
		var lift := radius * (1.0 - cos(phi))
		var across := radius * sin(phi)
		var normal := Vector3(0.0, cos(phi), -sin(phi))
		for side in [-0.5, 0.5]:
			vertices.append(Vector3(side, lift, across))
			normals.append(normal)

	for i in PATCH_SEGMENTS:
		var v0 := i * 2
		indices.append_array([v0, v0 + 1, v0 + 2, v0 + 1, v0 + 3, v0 + 2])

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## 夜の街明かり。陸地セクタに散らし、部屋の周囲に多めに割り振る。
func _scatter_lights() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = SCATTER_SEED + 1

	var plane := PlaneMesh.new()
	plane.size = Vector2(1.0, 1.0)

	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = plane
	multimesh.instance_count = LIGHT_COUNT

	var half_sector: float = ColonyPhysics.SECTOR_DEGREES * 0.5
	var kept := 0
	for i in LIGHT_COUNT:
		var near_home := rng.randf() < 0.45
		var sector: int = 0 if near_home else LAND_SECTORS[rng.randi() % LAND_SECTORS.size()]
		var deg := sector * ColonyPhysics.SECTOR_DEGREES + rng.randf_range(-half_sector, half_sector)
		var reach := NEAR_RANGE if near_home else ColonyPhysics.LENGTH * 0.5
		var axial := rng.randf_range(-reach, reach)
		var size := rng.randf_range(6.0, 14.0)
		if _is_terrain_sector(sector):      # JP: 地形のセクタには、街灯を置かない(乱数は同じだけ引く)
			continue
		var pos := ColonyPhysics.surface_position(deg, axial, LIGHT_LIFT)
		multimesh.set_instance_transform(kept, _surface_transform(pos, size, size))
		kept += 1
	multimesh.visible_instance_count = kept

	_light_material = StandardMaterial3D.new()
	_light_material.albedo_color = Color(1.0, 0.93, 0.78)
	_light_material.emission_enabled = true
	_light_material.emission = Color(1.0, 0.90, 0.68)
	_light_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED

	var instance := MultiMeshInstance3D.new()
	instance.name = "StreetLights"
	instance.multimesh = multimesh
	instance.material_override = _light_material
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(instance)


## 内壁上の点に、面に沿った板を置くための変換を作る。
## JP: PlaneMesh は XZ 平面に寝ていて法線が +Y なので、Y を上、X を軸方向、
## Z をスピンワードに割り当てる。この順で右手系になる。
func _surface_transform(pos: Vector3, axial_size: float, circum_size: float) -> Transform3D:
	var up := ColonyPhysics.up_at(pos)
	var spinward := ColonyPhysics.spinward_at(pos)
	var basis := Basis(Vector3(axial_size, 0.0, 0.0), up, spinward * circum_size)
	return Transform3D(basis, pos)


# --- 時刻連動 -------------------------------------------------------------
#
# JP: 時刻は自分では読まない。照明スクリプト(colony_lighting.gd)から呼ばれる。
# colony_view.gd と同じインターフェイスに揃えてあるので、駆動側は共通にできる。

## 採光窓の明るさを設定する。intensity はミラーが開いている度合い (0.0〜1.0)。
## JP: 昼夜はミラーの開閉で作られる(元プロジェクトの SPEC.md 7.3)ので、夜は窓の光が消える。
func set_window_glow(intensity: float, tint: Color) -> void:
	if _window_material == null:
		return
	# JP: 時刻の色みは少しだけ混ぜる。混ぜすぎると空色でなくなるので 0.15 に留める。
	_window_material.emission = RIVER_EMISSION.lerp(tint, 0.15)
	_window_material.emission_energy_multiplier = lerpf(0.03, RIVER_GLOW_MAX, intensity)


## 街明かりの強さ。窓が暗いほど明るくする。
func set_street_lights(intensity: float) -> void:
	if _light_material == null:
		return
	_light_material.emission_energy_multiplier = lerpf(0.0, 1.6, intensity)
