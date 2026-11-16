extends SceneTree
## JP: 屋内(部屋)を、倉敷の建物に置く処理の検査(headless で動く。描画はしない)。
##
##   godot4 --headless --path . --script res://tools/checks/indoor_home_check.gd
##
## 利用者の `user://home.cfg`(`tools/plateau/pick_home.py --write` が書く)と、地形のデータ(`user://terrain/<名前>`)がある場合:
##  1. 屋内の場面(main.tscn)に、本物のコロニー(`Room/World`。地形つき)が窓の外にある。簡易な景色(ColonyView)は捨てられている
##  2. 部屋の座標系 → ワールドの変換: 部屋の床の上面の中心が、建物の底の中心から `floor_offset` 上(最上階。1 階なら 0)で、その場所の「上」が +Y になる。
##     1 階のときだけ、地形を 0.3 m(`FLOOR_CLEARANCE`)下げる(地形が床を覆わない)
##  3. その建物の箱は描かない(MultiMesh の数が、建物の数 − 1)。他のセクタの建物は全部ある
##  4. 屋外へ出るときの出現の位置が、その建物の上空(床の高さ + 120 m)
##  6. `window_yaw_deg` の符号(正 = スピンワード側へ回す。建物の yaw と同じ向き)と、回した部屋が建物の足跡に収まるか(`fits`)
##  5. 窓の高さ: 部屋の南の壁の窓は、床から敷居 1 m・上端 2.6 m。最上階(top)では、窓の上辺が屋根のてっぺんの 2 m 下(床 = 建物の高さ − 2 − 2.6 m)で、
##     部屋の天井が屋根の高さ(壁・天井の高さが `room_height` に変わる)。1 階(ground)では、床 = 地面、部屋の高さ 10 m
## 設定が無い場合(`home.cfg` を別の場所にして確かめる): 今までの屋内(ColonyView。World は無い)。
## データや設定が無いときは、1〜4 は飛ばす。

const HomeLocation = preload("res://scripts/home_location.gd")
const BuildingsScript = preload("res://scripts/terrain_buildings.gd")

var _failed := 0
var _phase := 0
var _frames := 0
var _scene: Node
var _home := {}
var _skipped_all := false
var _phys: Node            # ColonyPhysics(Autoload。--script では識別子として使えないので、ノードから取る)


func _expect(label: String, got, want) -> void:
	var ok: bool = got == want
	if not ok:
		_failed += 1
	print("%s %s%s" % ["OK " if ok else "NG ", label, "" if ok else "  (got %s, want %s)" % [str(got), str(want)]])


## 建物の底の位置(ワールド)。`ColonyPhysics.surface_position(angle, axial, 床の高さ)`。
func ColonyPhysics_surface(phys: Node, home: Dictionary) -> Vector3:
	return phys.surface_position(home.angle_deg, home.axial, home.floor_h)


func _near(a: Vector3, b: Vector3, eps := 0.01) -> bool:
	return (a - b).length() < eps


func _process(_delta: float) -> bool:
	_frames += 1
	_phys = root.get_node("ColonyPhysics")
	match _phase:
		0:
			var router: Node = root.get_node("SceneRouter")
			_home = router.home()
			if _home.is_empty():
				print("[設定あり] home.cfg(または地形のデータ)が無いので、飛ばす")
				_skipped_all = true
				_phase = 2
				return false
			_scene = load("res://scenes/main.tscn").instantiate()
			root.add_child(_scene)
			_phase = 1
			_frames = 0
		1:
			if _frames >= 3:
				_check_with_home()
				_scene.queue_free()
				_phase = 2
				_frames = 0
		2:
			if _frames >= 2:
				_prepare_no_home()
				_phase = 3
				_frames = 0
		3:
			if _frames >= 3:
				_check_without_home()
				_scene.queue_free()
				print("屋内の建物チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
				quit(0 if _failed == 0 else 1)
	return false


func _check_with_home() -> void:
	print("[屋内の建物: %s の %d 番(地形のセクタ %d)]" % [_home.terrain, _home.index, _home.sector])
	var world: Node3D = _scene.get_node_or_null("Room/World")
	_expect("窓の外に、本物のコロニー(Room/World)がある", world != null, true)
	_expect("簡易な景色(ColonyView)は捨てられている", _scene.get_node_or_null("Room/ColonyView") == null, true)
	if world == null:
		return
	var t := world.transform
	var lowered := Vector3(0.0, 0.0 if _home.floor_offset > 0.01 else -HomeLocation.FLOOR_CLEARANCE, 0.0)
	_expect("部屋の床の上面の中心(= 部屋の原点)は、ワールドの変換で、原点(1 階なら 0.3 m 下)に来る", _near(t * (_home.origin as Vector3), lowered), true)
	var base_world: Vector3 = ColonyPhysics_surface(_phys, _home)
	_expect("部屋の床は、建物の底から floor_offset(%.2f m)上にある" % _home.floor_offset, _near(t * base_world, lowered - Vector3(0.0, _home.floor_offset, 0.0), 0.02), true)
	var up_world: Vector3 = _phys.up_at(_home.origin)
	_expect("その場所の「上」が、部屋の +Y になる", _near(t.basis * up_world, Vector3.UP, 1e-4), true)
	var phys_pos: Vector3 = _phys.surface_position(_home.angle_deg, _home.axial, _home.floor_h)
	_expect("建物の底の位置(角度・軸方向・床の高さ)を、変換すると、部屋の床の floor_offset 下に来る", _near(t * phys_pos, lowered - Vector3(0.0, _home.floor_offset, 0.0), 0.02), true)
	_expect("部屋の座標系は、回転だけ(鏡像でない)", t.basis.determinant() > 0.999 and t.basis.determinant() < 1.001, true)
	# その建物の箱だけ、描かない
	var props: Node = world.get_node("ColonyProps")
	var table = BuildingsScript.new()
	table.load(HomeLocation.terrain_base.path_join(_home.terrain))
	var drawn := 0
	for chunk in props.get_node("TerrainBuildings").get_children():
		# JP: LOD2 の詳細版(Node3D)は数えない。箱の MultiMesh(通常の塊と、LOD2 に差し替える建物の箱の塊)だけ数える
		if chunk is MultiMeshInstance3D and chunk.name.begins_with("Sector%d_" % _home.sector):
			drawn += (chunk as MultiMeshInstance3D).multimesh.instance_count
	_expect("その建物の箱は描かない(MultiMesh の数 = 建物の数 − 1 = %d)" % (table.count() - 1), drawn, table.count() - 1)
	_expect("ColonyPhysics には地形を登録しない(屋内の物理は部屋の中だけ)", _phys.terrain == null, true)
	# 部屋の床に立つ・窓の高さ
	_expect("部屋は、建物の足跡と高さに収まる(fits)", _home.fits, true)
	_check_yaw_offset()
	# 屋外へ出るときの出現: 建物の上空
	var spawn: Transform3D = root.get_node("SceneRouter").outdoor_spawn_transform()
	var want: Transform3D = _phys.surface_transform(_home.angle_deg, _home.axial, _home.floor_h + 120.0)
	_expect("屋外へ出る位置は、建物の上空(床の高さ + 120 m)", _near(spawn.origin, want.origin), true)
	# 窓の高さ(南の壁の窓: 床から敷居 1 m、上端 2.6 m)。壁の高さが変わっても、窓は同じ高さ
	var south: Node3D = _scene.get_node("Room/WallSouth")
	var below: Node3D = south.get_node("MeshBelow")
	var above: Node3D = south.get_node("MeshAbove")
	var below_h: float = (below as MeshInstance3D).mesh.size.y
	var above_h: float = (above as MeshInstance3D).mesh.size.y
	var sill: float = south.position.y + below.position.y + below_h * 0.5                  # 下の壁の上端
	var top: float = south.position.y + above.position.y - above_h * 0.5                   # 上の壁の下端
	_expect("窓の敷居は 1 m、上端は 2.6 m(部屋の床から)", [snappedf(sill, 0.01), snappedf(top, 0.01)], [1.0, 2.6])
	var ceiling_y: float = (_scene.get_node("Room/Ceiling") as Node3D).position.y
	_expect("天井の下面の高さ = room_height(%.2f m)" % _home.room_height, snappedf(ceiling_y - 0.1, 0.01), snappedf(_home.room_height, 0.01))
	_expect("北の壁の高さ = room_height", snappedf(((_scene.get_node("Room/WallNorth/MeshInstance3D") as MeshInstance3D).mesh as BoxMesh).size.y, 0.01), snappedf(_home.room_height, 0.01))
	_expect("壁・窓の上の壁は、天井まで届く(窓の上端 2.6 m から天井まで)", snappedf(above_h, 0.01), snappedf(_home.room_height - 2.6, 0.01))
	if _home.floor_mode == "top":
		var building_h: float = _home.height
		_expect("最上階: 窓の上辺は、屋根のてっぺんの %.1f m 下(床 %.2f + 窓の上端 2.6 + %.1f = 建物の高さ %.2f)" % [_home.below_roof, _home.floor_offset, _home.below_roof, building_h], snappedf(_home.floor_offset + 2.6 + _home.below_roof, 0.01), snappedf(building_h, 0.01))
		_expect("最上階: 天井の板の上面 = 屋根の高さ(room_height + 0.2 + 床 = 建物の高さ)", snappedf(_home.floor_offset + _home.room_height + 0.2, 0.01), snappedf(building_h, 0.01))


## window_yaw_deg の符号: +90 度なら、部屋の +X が、もとの奥行きの向き(スピンワード側。建物の yaw の正の向き)になる。-90 度ならその逆。
## 回した部屋が、足跡に収まるかの判定(fits)も、足跡の短い辺に応じて変わる。
func _check_yaw_offset() -> void:
	var base_home: Dictionary = _home
	var cfg_text := "[home]\nterrain=\"%s\"\nbuilding=%d\nwindow_yaw_deg=%s\n"
	var saved: String = HomeLocation.cfg_path
	HomeLocation.cfg_path = "user://__yaw_check_home.cfg"
	var out := {}
	for yaw in [90.0, -90.0, 45.0]:
		var f := FileAccess.open(HomeLocation.cfg_path, FileAccess.WRITE)
		f.store_string(cfg_text % [base_home.terrain, base_home.index, str(yaw)])
		f.close()
		out[yaw] = HomeLocation.load_home(_phys)
	HomeLocation.cfg_path = saved
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://__yaw_check_home.cfg"))
	var b0: Basis = (base_home.basis as Basis).rotated((base_home.basis as Basis).y, deg_to_rad(base_home.yaw_offset_deg))     # 設定の window_yaw_deg を戻した、もとの向き(利用者の設定が 0° でなくてもよい)
	var depth_dir: Vector3 = b0.z                                    # もとの窓の向き = 奥行きの向き(幅の向き × 上)。幅 → スピンワード側
	var spin: Vector3 = _phys.spinward_at(base_home.origin)
	_expect("(前提)もとの奥行きの向きは、スピンワード側(内積 > 0)", depth_dir.dot(spin) > 0.0, true)
	_expect("window_yaw_deg = +90: 部屋の +X が、もとの奥行きの向き(スピンワード側)になる", _near((out[90.0].basis as Basis).x, depth_dir, 1e-3), true)
	_expect("window_yaw_deg = -90: 部屋の +X が、その逆(反スピンワード側)になる", _near((out[-90.0].basis as Basis).x, -depth_dir, 1e-3), true)
	_expect("回しても、上は変わらない・右手系のまま", _near((out[45.0].basis as Basis).y, b0.y, 1e-4) and absf((out[45.0].basis as Basis).determinant() - 1.0) < 1e-3, true)
	var small := HomeLocation._fits(15.0, 15.5, 13.0, 0.0)
	var rotated := HomeLocation._fits(15.0, 15.5, 13.0, 45.0)
	_expect("fits: 15 x 15.5 m の足跡は、10.2 m 角を 0° でも 45° に回しても収める(45° の半幅 7.2 m ≤ 7.5 m)", small and rotated, true)
	_expect("fits: 12 m 角の足跡は、45° に回すと(半幅 7.2 m > 6 m)収まらない", HomeLocation._fits(12.0, 12.0, 13.0, 45.0), false)


func _prepare_no_home() -> void:
	var router: Node = root.get_node("SceneRouter")
	HomeLocation.cfg_path = "user://__no_such_home__.cfg"
	router._home_loaded = false
	router._home = {}
	_scene = load("res://scenes/main.tscn").instantiate()
	root.add_child(_scene)


func _check_without_home() -> void:
	print("\n[設定なし(今までの屋内)]")
	_expect("World は無い", _scene.get_node_or_null("Room/World") == null, true)
	_expect("簡易な景色(ColonyView)がある", _scene.get_node_or_null("Room/ColonyView") != null, true)
	var spawn: Transform3D = root.get_node("SceneRouter").outdoor_spawn_transform()
	var want: Transform3D = _phys.surface_transform(0.0, 0.0, 120.0)
	_expect("屋外へ出る位置は、今までどおり(角度 0・軸方向 0・高度 120 m)", _near(spawn.origin, want.origin), true)
