extends SceneTree
## JP: 空港(`airport.gd`)の描画の確認。合成した平らな陸(セクタ 2 = 空港(通常)、セクタ 4 = 空港(180° 回した))を、
## `user://airport_check_terrain/` に作って、コロニーの場面に読ませる。利用者の `user://terrain/` は読まない・書き換えない。
## 画面のあるセッションで実行する(headless は描画できない):
##
##   DISPLAY=:0 godot4 --path . --script res://tools/checks/airport_render_check.gd --resolution 1280x720
##
## 数値(置けた・建物の衝突の箱・メッシュのノード)を確かめたあと、`user://airport_*.png` に絵を保存する。

const TMP := "user://airport_check_terrain"

var _failed := 0
var _frames := 0
var _camera: Camera3D
var _physics
var _shell
var _props
## [名前, カメラの角度, 軸方向, 高さ, 注視点の角度, 軸方向, 高さ]
var _shots := [
	["axial_aerial", 120.0, 3800.0, 900.0, 120.0, 5000.0, 0.0],
	["axial_runway_low", 120.0, 3600.0, 40.0, 120.0, 5000.0, 0.0],
	["axial_apron", 123.0, 4800.0, 90.0, 123.4, 5000.0, 0.0],
	["circ_runway_low", 96.0, 4200.0, 40.0, 120.0, 4200.0, 0.0],      # 4200 = 5000 + CROSS_S(-800)
	["cross_aerial_high", 120.0, 4000.0, 2400.0, 120.0, 4600.0, 0.0],
	["reversed_aerial", 240.0, 3300.0, 900.0, 240.0, 5000.0, 0.0],
	["rwy36_designator", 120.0, 3480.0, 120.0, 120.0, 3560.0, 0.0],   # 2026-12-05: 36 へ進入する機から、番号が読める向きか(軸方向 3500 = s −1500 の端。低い視点では細い線が潰れるので、近く高めから)
	["rwy18_designator", 120.0, 6520.0, 120.0, 120.0, 6440.0, 0.0],
	["rwy09_designator", 93.0, 4200.0, 50.0, 97.4, 4200.0, 0.0],      # 09 = スピンワード向き(t −1250 の端 ≒ 角度 96.1°)
	["rwy27_designator", 147.0, 4200.0, 50.0, 142.6, 4200.0, 0.0],
]


func _expect(label: String, ok: bool, detail := "") -> void:
	if not ok:
		_failed += 1
	print("%s %s%s" % ["OK " if ok else "NG ", label, "" if ok else "  (%s)" % detail])


func _initialize() -> void:
	var ui0 = root.get_node("UiState")
	ui0.cfg_path = "user://ui_check.cfg"
	_make_land("land2", 2, '{"version":2,"angle_deg":0,"axial_m":5000,"reverse":false}')
	_make_land("land4", 4, '{"version":2,"angle_deg":0,"axial_m":5000,"reverse":true}')
	var scene = load("res://scenes/colony.tscn").instantiate()
	_shell = scene.get_node("ColonyShell")
	_shell.terrain_dir = TMP
	root.add_child(scene)
	_physics = root.get_node("ColonyPhysics")
	_props = scene.get_node_or_null("ColonyProps")
	_camera = Camera3D.new()
	_camera.far = 40000.0
	_camera.fov = 70.0
	root.add_child(_camera)


## 高さ 0・flags 0 の、セクタ sector の陸(軸方向 3000 セル、角度 314 セル)。
func _make_land(name: String, sector: int, airport_json: String) -> void:
	var dir := TMP.path_join(name)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var meta := {"sector": sector, "sector_degrees": 60.0, "radius_m": 3000.0, "length_m": 30000.0, "cell_m": 10.0, "axial_cells": 3000, "angle_cells": 314}
	_write(dir.path_join("meta.json"), JSON.stringify(meta).to_utf8_buffer())
	var h := PackedFloat32Array()
	h.resize(3000 * 314)
	_write(dir.path_join("height.f32"), h.to_byte_array())
	var fl := PackedByteArray()
	fl.resize(3000 * 314)
	_write(dir.path_join("flags.u8"), fl)
	_write(dir.path_join("airport.json"), airport_json.to_utf8_buffer())
	if sector == 2:                                      # 建物 4 棟(0 = 敷地の中、1 = 軸方向に離れた外、2 = 円周方向に離れた外(28° = 約 1470 m)、3 = 十字の帯の間の角(s = +1000 m、t = 約 785 m。外接する長方形の中だが、敷地の外))。[軸方向 m, θ(度。セクタ中心から), 底の高さ, 幅, 奥行き, 高さ, yaw, 元の番号, 段差]
		var b := PackedFloat32Array([5000.0, 0.5, 0.0, 20.0, 20.0, 30.0, 0.0, 0.0, 0.0,
			9000.0, 0.0, 0.0, 20.0, 20.0, 30.0, 0.0, 1.0, 0.0,
			5000.0, 28.0, 0.0, 20.0, 20.0, 30.0, 0.0, 2.0, 0.0,
			6000.0, 15.0, 0.0, 20.0, 20.0, 30.0, 0.0, 3.0, 0.0])
		_write(dir.path_join("buildings.f32"), b.to_byte_array())


func _write(path: String, bytes: PackedByteArray) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()


func _physics_process(_delta: float) -> bool:
	_frames += 1
	if _frames == 5:
		_numbers()
	var step := 40
	if _frames >= 30 and (_frames - 30) % step == 0:
		var idx := (_frames - 30) / step
		if idx > 0:
			_save(idx - 1)
		if idx < _shots.size():
			_aim(_shots[idx])
		else:
			_cleanup()
			print("空港描画チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
			quit(0 if _failed == 0 else 1)
	return false


func _numbers() -> void:
	var ts = _shell.terrain
	_expect("合成した陸が 2 枚読めた", ts != null and ts.fields.size() == 2)
	if ts == null:
		return
	var aps: Array = ts.airports()
	_expect("空港が 2 つ置けた(通常・反転)", aps.size() == 2, "%d" % aps.size())
	for sector in [2, 4]:
		var node: Node = _shell.get_node_or_null("Airport%d" % sector)
		_expect("セクタ %d: 空港のノードがある" % sector, node != null)
		if node != null:
			_expect("セクタ %d: 舗装のメッシュと建物の箱(6 個)" % sector, node.get_node_or_null("Ground") != null and node.get_child_count() == 7, "子 %d" % node.get_child_count())
	if _props != null:
		var n: int = _props.colliders.size() / load("res://scripts/colony_collision.gd").STRIDE
		print("  衝突の箱の数: %d(空港 2 つぶんの 10 を含む)" % n)
		_expect("衝突の箱に、空港の建物 10 個が入る", n >= 10)
	_expect("空港の範囲の中は in_airport_zone、外は false", ts.in_airport_zone(120.0, 5000.0) and not ts.in_airport_zone(120.0, 9000.0))
	if _props != null:
		var ci0: int = _props._row_ci.get("land2:0", -1)
		var ci1: int = _props._row_ci.get("land2:1", -1)
		var ci2: int = _props._row_ci.get("land2:2", -1)
		var ci3: int = _props._row_ci.get("land2:3", -1)
		_expect("陸の建物が 4 棟読めた", ci0 >= 0 and ci1 >= 0 and ci2 >= 0 and ci3 >= 0, "%d %d %d %d" % [ci0, ci1, ci2, ci3])
		_expect("空港の範囲の建物は、自動で隠れる(zone)", _props.is_hidden(ci0) and _props.is_zone_hidden(ci0))
		_expect("範囲の外の建物は、隠れない(十字の帯の間の角も、敷地の外)", not _props.is_hidden(ci1) and not _props.is_hidden(ci2) and not _props.is_hidden(ci3))
		_expect("自動で隠した建物は、非表示の数に入らない", _props.hidden_count() == 0)


func _cleanup() -> void:
	for name in ["land2", "land4"]:
		var d := ProjectSettings.globalize_path(TMP.path_join(name))
		for f in ["meta.json", "height.f32", "flags.u8", "airport.json", "buildings.f32"]:
			DirAccess.remove_absolute(d.path_join(f))
		DirAccess.remove_absolute(d)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP))
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://ui_check.cfg"))


func _aim(s: Array) -> void:
	var pos = _physics.surface_position(s[1], s[2], s[3])
	_camera.global_position = pos
	_camera.look_at(_physics.surface_position(s[4], s[5], s[6]), _physics.up_at(pos))
	_camera.current = true


func _save(idx: int) -> void:
	var image: Image = root.get_texture().get_image()
	var path := "user://airport_%s.png" % _shots[idx][0]
	image.save_png(path)
	print("  保存: %s" % ProjectSettings.globalize_path(path))
