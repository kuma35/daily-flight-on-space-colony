extends SceneTree
## JP: 地形(scripts/terrain_field.gd・terrain_mesh.gd・f16_flight.gd の地面の判定)の検査(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/terrain_check.gd
##
## 合成した高さの表で、次を確かめる:
##  1. 地面の高さ(補間・セクタの外・角度の巻き戻し・世界座標から)
##  2. メッシュ(頂点の高さ・向き = スピンワード側が高い・両端がちょうど縁・法線が中心軸の側)
##  3. F-16 の墜落の判定(地形の上は飛べる。地形の中は墜落。地形のない所は、平らな床)と、電波高度
## 利用者のデータ(user://terrain/okutama)があれば、湖の位置の高さも確かめる(無ければ飛ばす)。
## `class_name` は、`--script` では認識されないので、preload / 実行時の load を使う。

const Field = preload("res://scripts/terrain_field.gd")

var _failed := 0
var _physics: Node


func _initialize() -> void:
	_physics = root.get_node("ColonyPhysics")
	var field = _make_field(2)
	_test_ground(field)
	_test_mesh(field)
	_test_flight(field)
	_test_user_data()
	print("地形チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)


## 軸方向 60 セル(500 m)・角度 12 セル(5°)。高さ = 100 + 10 * 角度の番号(スピンワード側ほど高い)。最後の軸方向の 10 セルは地形なし
func _make_field(sector: int):
	var na := 60
	var nt := 12
	var h := PackedFloat32Array()
	var f := PackedByteArray()
	h.resize(na * nt)
	f.resize(na * nt)
	for i in na:
		for j in nt:
			if i >= na - 10:
				h[i * nt + j] = 0.0
				f[i * nt + j] = 0
			else:
				h[i * nt + j] = 100.0 + 10.0 * j
				f[i * nt + j] = Field.FLAG_COVERED | (Field.FLAG_LAKE if j == 3 else 0)
	var field = Field.new()
	field.set_arrays(sector, na, nt, h, f)
	return field


func _test_ground(field) -> void:
	print("\n[地面の高さ]")
	var center: float = field.center_deg()
	# セル (i = 20, j = 5) の中心 = 軸方向 -15000 + 20.5 * 500、角度 center - 30 + 5.5 * 5
	var axial := -15000.0 + 20.5 * 500.0
	var angle := center - 30.0 + 5.5 * 5.0
	_expect("セルの中心では、そのセルの値(100 + 10 * 5 = 150 m)", absf(field.ground_altitude(angle, axial) - 150.0) < 1e-3, true)
	_expect("角度方向の補間: 隣のセルの中間は、2 つの平均(155 m)", absf(field.ground_altitude(angle + 2.5, axial) - 155.0) < 1e-3, true)
	_expect("セクタの外(中心 + 31°)は 0", field.ground_altitude(center + 31.0, axial), 0.0)
	_expect("別のセクタ(中心 + 90°)は 0", field.ground_altitude(center + 90.0, axial), 0.0)
	_expect("軸方向の外(x = 16000)は 0", field.ground_altitude(angle, 16000.0), 0.0)
	_expect("地形のない軸方向(最後の 10 セル)は 0", field.ground_altitude(angle, 14000.0), 0.0)
	# 角度の巻き戻し: セクタ 4(中心 240°)を、-120° として指しても同じ
	var field4 = _make_field(4)
	_expect("角度の巻き戻し(セクタ 4 = 240° を、-120° で指す)", absf(field4.ground_altitude(-120.0 - 30.0 + 5.5 * 5.0, axial) - 150.0) < 1e-3, true)
	# 世界座標から: surface_position(angle, axial, 50 m の高度)の真下
	var pos: Vector3 = _physics.surface_position(angle, axial, 50.0)
	_expect("世界座標から引ける(真下の地面 150 m)", absf(field.ground_at(pos) - 150.0) < 1e-3, true)
	_expect("flags: 湖のセル(j = 3)", field.flags_at(center - 30.0 + 3.5 * 5.0, axial) & Field.FLAG_LAKE, Field.FLAG_LAKE)
	_expect("flags: セクタの外は 0", field.flags_at(center + 40.0, axial), 0)


func _test_mesh(field) -> void:
	print("\n[メッシュ]")
	var mesh_script = load("res://scripts/terrain_mesh.gd")      # ColonyPhysics を参照するので、実行時に読む
	var flat := func(_deg: float, _axial: float) -> Color: return Color.RED
	var mesh: ArrayMesh = mesh_script.build(field, 1, flat)
	var arrays := mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	# 格子 60 x 12 の頂点と、縁 4 辺ぶんのスカート(縁の頂点 2 * (60 + 12) 個の下の頂点。1 区間に 4 三角形(両面))
	_expect("頂点の数 = 格子 60 x 12 + スカートの下の頂点 2 * (60 + 12)", verts.size(), 60 * 12 + 2 * (60 + 12))
	_expect("三角形の数 = 格子 (60 - 1) x (12 - 1) x 2 + スカート 4 x (2 * 59 + 2 * 11)", idx.size() / 3, 59 * 11 * 2 + 4 * (2 * 59 + 2 * 11))
	# スカートの下の頂点は、高さ 0(床)。縁の頂点(高さ 100 + 10 * j)の真下
	var bottom: Vector3 = verts[60 * 12 + 5]                       # 最初の縁(角度 = -30° 側)の、軸方向 5 番目
	_expect("スカートの下の頂点は、高さ 0(床)", absf(_physics.altitude_at(bottom)) < 0.01, true)
	_expect("スカートの下の頂点は、縁の頂点の真下(同じ軸方向)", absf(bottom.x - verts[5].x) < 0.01, true)
	var min_x := 1e9
	var max_x := -1e9
	var min_a := 1e9
	var max_a := -1e9
	var up_ok := true
	for k in verts.size():
		min_x = minf(min_x, verts[k].x)
		max_x = maxf(max_x, verts[k].x)
		var a := rad_to_deg(atan2(-verts[k].y, -verts[k].z))
		min_a = minf(min_a, a)
		max_a = maxf(max_a, a)
		if normals[k].dot(_physics.up_at(verts[k])) <= 0.0:
			up_ok = false
	_expect("軸方向の両端が、ちょうど -15 km と +15 km", absf(min_x + 15000.0) < 0.01 and absf(max_x - 15000.0) < 0.01, true)
	var c: float = field.center_deg()
	_expect("角度の両端が、ちょうどセクタの縁(中心 ± 30°)", absf(min_a - (c - 30.0)) < 1e-3 and absf(max_a - (c + 30.0)) < 1e-3, true)
	_expect("法線がすべて、中心軸の側を向く", up_ok, true)
	# 向き: 角度の番号が大きい(スピンワード側)ほど高い。頂点の並びは、角度が外側、軸方向が内側(ノード a * n_ax + b)
	var n_ax := 60
	var alt_low: float = _physics.altitude_at(verts[1 * n_ax + 20])        # 角度ノード 1(j = 1)
	var alt_high: float = _physics.altitude_at(verts[9 * n_ax + 20])       # 角度ノード 9(j = 9)
	_expect("スピンワード側(角度が大きい)ほど高い(鏡像でない)", alt_high > alt_low + 50.0, true)
	_expect("頂点の高さが、表の値(j = 1 で 110 m、j = 9 で 190 m)", absf(alt_low - 110.0) < 0.5 and absf(alt_high - 190.0) < 0.5, true)
	# 色: 湖(j = 3)は青、地形のない所は flat_color(赤)
	# 頂点カラーはメッシュに 8 ビットで格納されるので、1/255 の許容差で比べる
	_expect("湖の頂点は、湖の色", _color_close(colors[3 * n_ax + 20], mesh_script.COLOR_LAKE), true)
	_expect("地形のない所は、flat_color の色(赤)", _color_close(colors[5 * n_ax + 55], Color.RED), true)
	# 間引き(3 セルおき): 頂点が減り、両端はそのまま縁
	var mesh3: ArrayMesh = mesh_script.build(field, 3, flat)
	var v3: PackedVector3Array = mesh3.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	_expect("間引くと、頂点が減る", v3.size() < 60 * 12 / 4 + 100, true)
	var max_x3 := -1e9
	for p in v3:
		max_x3 = maxf(max_x3, p.x)
	_expect("間引いても、端はちょうど +15 km", absf(max_x3 - 15000.0) < 0.01, true)


## F-16 の墜落の判定。地形の高さ 100〜210 m(セクタ 2)の上を飛ぶ
func _test_flight(field) -> void:
	print("\n[F-16 の衝突と電波高度]")
	var Flight = preload("res://scripts/f16_flight.gd")
	var center: float = field.center_deg()
	var angle := center - 30.0 + 5.5 * 5.0
	var axial := -15000.0 + 20.5 * 500.0
	var build := func(ang: float, ax: float, alt: float, terrain):
		var f = Flight.new(_physics)
		f.terrain = terrain
		var p: Vector3 = _physics.surface_position(ang, ax, alt)
		var up: Vector3 = _physics.up_at(p)
		var fwd := Vector3(1.0, 0.0, 0.0)
		var right := fwd.cross(up).normalized()
		f.pos = p
		f.vel = fwd * 150.0
		f.basis = Basis(right, up, -fwd)
		f.thrust = 9000.0
		f.thrust_hold = true
		return f
	var above = build.call(angle, axial, 400.0, field)                 # 地面は 150 m。その 250 m 上
	_expect("電波高度 = 床からの高度 - 地面の高さ(400 - 150 = 250 m)", absf(above.flight_data()["altitude"] - 250.0) < 0.5, true)
	_expect("絶対高度 = 床からの高度(地形に依らず 400 m)", absf(above.flight_data()["altitude_abs"] - 400.0) < 0.5, true)
	above.step(1.0 / 60.0)
	_expect("地形の上(250 m 上)は、墜落しない", above.crashed, false)
	var inside = build.call(angle, axial, 140.0, field)                # 地面(150 m)の 10 m 下
	inside.step(1.0 / 60.0)
	_expect("地形の中(地面の 10 m 下)は、墜落する(理由 ground)", inside.crashed and inside.crash_reason == "ground", true)
	var grazing = build.call(angle, axial, 150.5, field)               # 地面の 0.5 m 上: GROUND_MARGIN = 0 なので、触れるまでは墜落しない(脚が上がっているとき = 重心が触れたら墜落)
	grazing.step(1.0 / 60.0)
	_expect("地面の 0.5 m 上は、墜落しない(GROUND_MARGIN 0 m。尾根すれすれを飛べる)", grazing.crashed, false)
	# 脚を出しているときだけ、機体の硬い点(腹は重心の 0.95 m 下。空港 段階 3)が触れたら墜落する
	var belly = build.call(angle, axial, 150.0 + 0.95 - 0.2, field)    # 腹が地面の 0.2 m 下: 墜落する(重心はまだ地面の 0.75 m 上)
	belly.gear_down = true
	belly.step(1.0 / 60.0)
	_expect("脚を出していると、腹が地面に触れた時点で墜落する(重心はまだ地面の上。理由 ground)", belly.crashed and belly.crash_reason == "ground", true)
	var belly_up = build.call(angle, axial, 150.0 + 0.95 - 0.2, field)  # 脚が上がっていれば、同じ高さでも墜落しない(アクション寄りの判定。重心が触れるまで)
	belly_up.step(1.0 / 60.0)
	_expect("脚が上がっていれば、腹が地面の下でも、重心が上なら墜落しない(従来どおり)", belly_up.crashed, false)
	var touching = build.call(angle, axial, 149.5, field)              # 地面の 0.5 m 下: 触れた → 墜落
	touching.step(1.0 / 60.0)
	_expect("地面の 0.5 m 下は、墜落する(GROUND_MARGIN 0 m)", touching.crashed, true)
	var flat_sector = build.call(0.0, axial, 140.0, field)             # セクタ 0: 地形のない陸。平らな床
	flat_sector.step(1.0 / 60.0)
	_expect("地形のないセクタでは、高度 140 m でも墜落しない(平らな床)", flat_sector.crashed, false)
	_expect("地形のないセクタの電波高度は、床からの高度(140 m)", absf(flat_sector.flight_data()["altitude"] - 140.0) < 0.5, true)
	# 建物の根元へ低く突っ込む(終点が地面以下にもなる): 地面でなく建物として、外へ押し出される(建物の中から見ない)
	var Collision = preload("res://scripts/colony_collision.gd")
	var base: Vector3 = _physics.surface_position(0.0, 6000.0, 0.0)
	var base_up: Vector3 = _physics.up_at(base)
	var colliders := PackedFloat32Array()
	Collision.append_building(colliders, base, base_up, Vector3(1.0, 0.0, 0.0), 40.0, 40.0, 60.0)
	var diver = build.call(0.0, 6000.0 - 20.0, 5.0, null)
	diver.colliders = colliders
	diver.vel = Vector3(150.0, 0.0, 0.0) - base_up * 60.0
	diver.step(0.2)
	_expect("建物の根元に斜めに突っ込むと、「建物」の墜落(地面ではない)", diver.crashed and diver.crash_reason == "building", true)
	_expect("建物の外へ押し出される(箱の中ではない)", Collision.segment_hit(colliders, diver.pos + Vector3(-0.01, 0.0, 0.0), diver.pos + Vector3(0.01, 0.0, 0.0)) == -1, true)
	var no_terrain = build.call(angle, axial, 140.0, null)
	no_terrain.step(1.0 / 60.0)
	_expect("地形を渡さなければ(null)、今までと同じ平らな床(高度 140 m で墜落しない)", no_terrain.crashed, false)


func _test_user_data() -> void:
	print("\n[利用者の地形データ(user://terrain/okutama)]")
	var field = Field.new()
	if not field.load("user://terrain/okutama"):
		print("  (データが無いので、飛ばす)")
		return
	_expect("セル数が、meta.json と合う", field.heights.size(), field.axial_cells * field.angle_cells)
	var c: float = field.center_deg()
	# 軸方向にずらした帯(`strip_shift.py`。meta の axial_shift_m)は、湖の重心が x = −ずらした量 に動く
	var shift: float = float(field.meta.get("axial_shift_m", 0.0))
	var lake_x: float = -shift
	var lake_alt: float = field.ground_altitude(c, lake_x)
	var lake_flags: int = field.flags_at(c, lake_x)
	print("  湖の重心(軸方向 %.0f m): 地面の高さ %.1f m、flags %d(セクタ %d)" % [lake_x, lake_alt, lake_flags, field.sector])
	_expect("湖の重心は、湖(flags に湖のビット)", lake_flags & Field.FLAG_LAKE, Field.FLAG_LAKE)
	_expect("湖の水面は、高度 0 より上の台地(200〜400 m。ダム下流の川を高度 0 にした)", lake_alt > 200.0 and lake_alt < 400.0, true)
	# 地形のない側: 始め側へずらしていれば(shift > 0)終わり側の +10 km、ずらしていなければ元のとおり始め側の −10 km
	# (終わり側へずらした帯(shift < 0)は、この検査では使わない。必要になったら足す)
	var empty_x: float = 10000.0 if shift > 0.0 else -10000.0
	_expect("地形のない側(軸方向 %.0f km)は、地形なし(0 m)" % (empty_x / 1000.0), field.ground_altitude(c, empty_x), 0.0)
	_expect("セクタの外は 0", field.ground_altitude(c + 45.0, 0.0), 0.0)


func _color_close(a: Color, b: Color) -> bool:
	return absf(a.r - b.r) < 0.01 and absf(a.g - b.g) < 0.01 and absf(a.b - b.b) < 0.01


func _expect(label: String, actual: Variant, expected: Variant) -> void:
	if typeof(actual) == TYPE_FLOAT or typeof(expected) == TYPE_FLOAT:
		var ok := absf(float(actual) - float(expected)) < 1e-4
		print("  %s %s" % ["OK" if ok else "NG", label] + ("" if ok else "  (実際 %s / 期待 %s)" % [str(actual), str(expected)]))
		_failed += 0 if ok else 1
		return
	var ok2: bool = actual == expected
	print("  %s %s" % ["OK" if ok2 else "NG", label] + ("" if ok2 else "  (実際 %s / 期待 %s)" % [str(actual), str(expected)]))
	_failed += 0 if ok2 else 1
