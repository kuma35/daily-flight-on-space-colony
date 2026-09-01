extends Node3D
## 窓の外に見えるコロニー内景(暫定描写)。
## 円筒の内壁を帯状の板で近似し、遠方で地面が湾曲して上へ立ち上がる様子を作る。
## 当たり判定は持たない。Phase 3 で本物のコロニー内部に差し替える前提。
##
## 円筒の軸は X 方向(窓から見て左右)に取る。こうすると窓の正面(+Z)に
## 対岸が立ち上がって見える。軸を奥行き方向に取ると筒の長手方向を覗くことになり、
## 湾曲が窓から見えなくなるため。
##
## 円周は60度ずつ6分割され、陸地と採光窓(河)が交互に並ぶ。
## この部屋は陸地セクタの**中央**(theta = 0)にあるので、
## 正面やや上(theta 30〜90度、仰角15〜45度)が採光窓、
## その先(90〜150度、仰角45〜75度)が対岸の陸地、真上が向かいの採光窓になる。

## 地面(円筒の内壁)までの半径(m)。内径 6km。
## 外径は 6.4km で、地面から外殻までの 200m には円筒の支持構造・都市インフラの
## サービス機器・メンテナンス通路・気圧環境の維持設備が入る設定。
## 描画されるのは内壁の内側だけなので、この 200m は見た目には出てこない。
@export var radius := 3000.0
## 円筒の軸方向(X方向)に伸ばす帯の幅(m)。端は霧に溶けるので視界には入らない。
@export var band_width := 12000.0
## 遠方の板1枚が受け持つ角度(度)。60度セクタの約数にして、
## 1枚が陸地と採光窓をまたがないようにする。
@export var far_step_deg := 10.0
## 部屋の床と重ならないように地面を下げる量(m)
@export var ground_offset := -0.15
## 陸地に散らす街明かりの数
@export var land_light_count := 60
## 足元の陸地に散らす田畑・林のパッチの数
@export var land_patch_count := 160

## 陸地と採光窓が交互に並ぶときの1区画の角度(度)
const SECTOR_DEG := 60.0
## 足元まわりの板の境界角(度)。
## 半径3000mでは10度きざみの板1枚が780mにもなり、部屋のすぐ外が5度以上の斜面になって
## しまうので、手前だけ角度を細かく刻んで平坦に見せる。
const NEAR_SPLIT := [0.0, 0.5, 1.2, 2.4, 4.4, 7.6, 12.5, 20.0, 30.0]
## 足元の陸地の地の色。湿潤な土地の濃い緑。
const NEAR_LAND_COLOR := Color(0.22, 0.33, 0.21)
## 遠方の陸地の地の色。青みは距離霧に任せ、地の色は少し明るい緑にとどめる。
const FAR_LAND_COLOR := Color(0.33, 0.42, 0.30)
## 地の色が NEAR から FAR へ移りきる距離(m)
const LAND_COLOR_DISTANCE := 2200.0
## 林のパッチの色
const GROVE_COLOR := Color(0.15, 0.26, 0.15)
## 田畑のパッチの色
const PADDY_COLOR := Color(0.44, 0.53, 0.26)
## 採光窓(河)の地の色。暫定で空色にしてある。屋外(colony_shell.gd)と揃えて、
## 陸地と一目で区別できることを優先した。実際の色はミラーと河の構造で決まるので今後の課題。
## JP: 夜は emission が消えてこの色そのものになるため、やや沈めた空色にしている。
const WINDOW_COLOR := Color(0.34, 0.52, 0.72)
## 採光窓(河)の発光色。屋外(colony_shell.gd)と揃える。
## JP: emission が白く強いと albedo が白飛びして地の色が見えなくなるので、
## 発光そのものを空色に寄せ、強さも色が読める範囲まで落としてある。
const RIVER_EMISSION := Color(0.40, 0.68, 1.0)
## 採光窓が最も明るいときの emission の強さ
const WINDOW_GLOW_MAX := 0.9

## 時刻に応じて明るさを変えるため、採光窓のマテリアルを保持しておく
var _window_materials: Array[StandardMaterial3D] = []


func _ready() -> void:
	var bounds := _segment_bounds()
	_build_inner_wall(bounds)
	_build_land_patches(bounds)
	_build_city_lights(bounds)


## 採光窓の光り方を設定する。ミラーが開いている間だけ光る。
## 光の強さと色は照明側(sky_lighting.gd)が一元管理しているので、そこから渡してもらう。
func set_window_glow(level: float, color: Color) -> void:
	for material in _window_materials:
		# JP: 時刻の色みは少しだけ混ぜる。混ぜすぎると空色でなくなるので 0.15 に留める。
		material.emission = RIVER_EMISSION.lerp(color, 0.15)
		material.emission_energy_multiplier = level * WINDOW_GLOW_MAX


## 板の境界角(度)の一覧。手前は NEAR_SPLIT、そこから先は far_step_deg きざみ。
func _segment_bounds() -> Array[float]:
	var bounds: Array[float] = []
	for angle: float in NEAR_SPLIT:
		bounds.append(angle)
	var last: float = bounds[bounds.size() - 1]
	while last < 180.0 - 0.001:
		last = minf(last + far_step_deg, 180.0)
		bounds.append(last)
	return bounds


## 円筒の内壁を帯状の板で近似して並べる。
func _build_inner_wall(bounds: Array[float]) -> void:
	for i in range(bounds.size() - 1):
		var start := deg_to_rad(bounds[i])
		var end := deg_to_rad(bounds[i + 1])
		var mid := (start + end) * 0.5
		var arc := end - start
		var is_land := _is_land(rad_to_deg(mid))
		var mesh := PlaneMesh.new()
		# 弦の長さ。継ぎ目に隙間が出ないよう、ごくわずかに長めにする
		mesh.size = Vector2(band_width, 2.0 * radius * sin(arc * 0.5) * 1.002)
		var node := MeshInstance3D.new()
		node.name = ("Land%d" % i) if is_land else ("SolarWindow%d" % i)
		node.mesh = mesh
		node.position = _chord_midpoint(mid, arc) + Vector3(0, ground_offset, 0)
		# PlaneMesh の法線 +Y を円の中心へ向ける
		node.rotation = Vector3(-mid, 0, 0)
		if is_land:
			node.material_override = _land_material(node.position.length())
		else:
			var material := _window_material()
			_window_materials.append(material)
			node.material_override = material
		add_child(node)


## 足元の陸地に田畑と林のパッチを散らす。
## 一様な緑の平面だけでは畑や雑木林の入り混じった風景に見えないため。
## 枚数が多いので MultiMesh でまとめて1ドローコールにする。
func _build_land_patches(bounds: Array[float]) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 771  # 起動ごとに配置が変わらないよう固定する
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(1.0, 1.0)
	var transforms: Array[Transform3D] = []
	var colors: Array[Color] = []
	for i in land_patch_count:
		# 部屋のすぐ足元は避ける。近すぎるパッチは視界を覆ってしまう
		var theta_deg := rng.randf_range(0.4, 29.0)
		var theta := deg_to_rad(theta_deg)
		var point := _surface_point(theta_deg, bounds)
		# 遠いものほど大きくしないと、近景だけが細かく遠景がのっぺりする
		var size := clampf(point.length() * 0.15, 40.0, 400.0)
		var basis := Basis(Vector3.RIGHT, -theta) * Basis(Vector3.UP, rng.randf_range(0.0, TAU))
		basis *= Basis.from_scale(Vector3(size, 1.0, size * rng.randf_range(0.5, 1.0)))
		# 重なったパッチ同士が z-fighting しないよう、浮かせる高さをばらす
		var origin := point + _wall_normal(theta) * rng.randf_range(0.6, 1.6)
		origin.x = rng.randf_range(-band_width * 0.25, band_width * 0.25)
		transforms.append(Transform3D(basis, origin))
		var color := GROVE_COLOR if rng.randf() < 0.42 else PADDY_COLOR
		# 一枚ごとに少しだけ濃さを散らす
		colors.append(color * rng.randf_range(0.85, 1.15))
	_add_multimesh("LandPatches", mesh, _patch_material(), transforms, colors)


## 陸地に街明かりを散らす。夜に光の粒として見える。
func _build_city_lights(bounds: Array[float]) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 20260827  # 起動ごとに配置が変わらないよう固定する
	var mesh := BoxMesh.new()
	mesh.size = Vector3(1.0, 0.05, 0.6)
	var transforms: Array[Transform3D] = []
	for i in land_light_count:
		var theta_deg := _random_land_angle(rng)
		var theta := deg_to_rad(theta_deg)
		var point := _surface_point(theta_deg, bounds)
		# 遠いものほど大きくして、見かけの大きさがおおよそ揃うようにする
		var size := maxf(point.length() * 0.015, 5.0)
		var basis := Basis(Vector3.RIGHT, -theta) * Basis.from_scale(Vector3.ONE * size)
		# 板から浮かせて z-fighting を避ける
		var origin := point + _wall_normal(theta) * 2.0
		origin.x = rng.randf_range(-band_width * 0.25, band_width * 0.25)
		transforms.append(Transform3D(basis, origin))
	_add_multimesh("CityLights", mesh, _city_light_material(), transforms, [])


## 同じ形のものをまとめて配置する。colors が空でなければ1つずつ色を変える。
func _add_multimesh(
	node_name: String,
	mesh: Mesh,
	material: Material,
	transforms: Array[Transform3D],
	colors: Array[Color],
) -> void:
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = not colors.is_empty()
	multimesh.mesh = mesh
	multimesh.instance_count = transforms.size()
	for i in transforms.size():
		multimesh.set_instance_transform(i, transforms[i])
		if multimesh.use_colors:
			multimesh.set_instance_color(i, colors[i])
	var node := MultiMeshInstance3D.new()
	node.name = node_name
	node.multimesh = multimesh
	node.material_override = material
	add_child(node)


## 街明かりを置く角度(度)を選ぶ。足元の陸地と対岸の陸地の2箇所に散らす。
## 対岸の陸地は仰角60度以上にあって窓からはほとんど見えないので、
## 足元の陸地(窓の正面に広がる平原)へ多めに割り振る。
func _random_land_angle(rng: RandomNumberGenerator) -> float:
	if rng.randf() < 0.65:
		return rng.randf_range(1.5, 28.0)
	return rng.randf_range(92.0, 148.0)


## 円周を60度ずつ6分割したときに、その角度が陸地かどうか。
## theta = 0(部屋の足元)が陸地セクタの中央になるよう半区画ずらして数える。
func _is_land(theta_deg: float) -> bool:
	var sector := int(floor((theta_deg + SECTOR_DEG * 0.5) / SECTOR_DEG))
	return sector % 2 == 0


## 板の中心位置。弦の両端が内壁の円弧上に乗るよう、中点を円の内側へ寄せる。
## 円弧上に中点を置くと板が円に外接する接線になり、
## 半径が大きいほど部屋の足元で地面が大きく落ち込んでしまう。
func _chord_midpoint(theta: float, arc: float) -> Vector3:
	var inset := radius * cos(arc * 0.5)
	return Vector3(0.0, radius - inset * cos(theta), inset * sin(theta))


## 角度 theta_deg にあたる板の表面上の点。街明かりを板の上に乗せるために使う。
func _surface_point(theta_deg: float, bounds: Array[float]) -> Vector3:
	for i in range(bounds.size() - 1):
		if theta_deg < bounds[i] or theta_deg > bounds[i + 1]:
			continue
		var start := deg_to_rad(bounds[i])
		var end := deg_to_rad(bounds[i + 1])
		var mid := (start + end) * 0.5
		# 板は弦なので、中点から接線方向に弧長ぶん進んだ位置で近似する
		var tangent := Vector3(0.0, sin(mid), cos(mid))
		return _chord_midpoint(mid, end - start) + tangent * radius * (
			deg_to_rad(theta_deg) - mid
		)
	return _wall_point(deg_to_rad(theta_deg))


## 角度 theta の内壁上の点。theta = 0 が足元の地面。
func _wall_point(theta: float) -> Vector3:
	return Vector3(0.0, radius - radius * cos(theta), radius * sin(theta))


## 内壁上の点における内向き(円の中心向き)の法線。
func _wall_normal(theta: float) -> Vector3:
	return Vector3(0.0, cos(theta), -sin(theta))


## 地の色。遠いほど明るい緑に寄せる。青みは距離霧が付けるのでここでは入れない。
func _land_material(distance: float) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	var t := clampf(distance / LAND_COLOR_DISTANCE, 0.0, 1.0)
	material.albedo_color = NEAR_LAND_COLOR.lerp(FAR_LAND_COLOR, t)
	material.roughness = 1.0
	return material


func _patch_material() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.roughness = 1.0
	# パッチごとの色は MultiMesh のインスタンス色で与える
	material.vertex_color_use_as_albedo = true
	return material


func _city_light_material() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.85, 0.78, 0.62)
	material.emission_enabled = true
	material.emission = Color(1.0, 0.86, 0.58)
	material.emission_energy_multiplier = 1.4
	return material


func _window_material() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = WINDOW_COLOR
	material.roughness = 0.4
	material.emission_enabled = true
	material.emission = RIVER_EMISSION
	material.emission_energy_multiplier = 0.0
	return material
