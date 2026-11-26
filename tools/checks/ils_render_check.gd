extends SceneTree
## JP: 滑走路上の自機の外観(脚を出した外観が、舗装に沈まないか)と、ILS 風の進入の HUD(十字の針・VS・AOA・モード)の描画の確認。合成した平らな陸に空港を置いて、F-16 の場面を、その最終進入に置く。
## 画面のあるセッションで実行する(headless は描画できない):
##
##   DISPLAY=:0 godot4 --path . --script res://tools/checks/ils_render_check.gd --resolution 1280x720
##
## 保存先: user://ils_1_on_course.png(コース上)、_2_right_high.png(右・上にずれ)、_3_no_signal.png(範囲外)、_4_clean.png(脚を上げる = NAV)。
## 利用者の `user://terrain/` は読まない・書き換えない。

const TMP := "user://ils_check_terrain"
const SHOTS := ["user://ils_1_on_course.png", "user://ils_2_right_high.png", "user://ils_3_no_signal.png", "user://ils_4_clean.png", "user://ils_5_on_runway.png"]

var _frames := 0
var _scene: Node
var _physics
var _ap = null


func _initialize() -> void:
	root.get_node("UiState").start_mode = 0                      # 利用者の ui.cfg の「出発」(滑走路)に依らない(空中の出発で検査する)
	root.get_node("UiState").cfg_path = "user://ui_check.cfg"
	if OS.get_cmdline_user_args().size() > 0:
		root.get_node("UiState").aircraft_visual = OS.get_cmdline_user_args()[0]      # 機体のフォルダ名(user://models/<名前>/)。省略 = 自作のジェット機
	else:
		root.get_node("UiState").aircraft_visual = ""
	var dir := TMP.path_join("hamamatsu")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var meta := {"sector": 2, "sector_degrees": 60.0, "radius_m": 3000.0, "length_m": 30000.0, "cell_m": 10.0, "axial_cells": 3000, "angle_cells": 314}
	_write(dir.path_join("meta.json"), JSON.stringify(meta).to_utf8_buffer())
	var h := PackedFloat32Array()
	h.resize(3000 * 314)
	_write(dir.path_join("height.f32"), h.to_byte_array())
	var fl := PackedByteArray()
	fl.resize(3000 * 314)
	_write(dir.path_join("flags.u8"), fl)
	_write(dir.path_join("airport.json"), '{"version":2,"angle_deg":0,"axial_m":3000,"reverse":false}'.to_utf8_buffer())
	_scene = load("res://scenes/f16.tscn").instantiate()
	_scene.use_dev_cfg = false
	_scene.get_node("ColonyShell").terrain_dir = TMP
	root.add_child(_scene)
	_physics = root.get_node("ColonyPhysics")


func _write(path: String, bytes: PackedByteArray) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()


func _find(name: String) -> Dictionary:
	for ap in _scene.shell.terrain.ils_approaches():
		if ap["name"] == name:
			return ap
	return {}


## 進入 ap の、接地点の手前 along(m)・右へ lateral(m)・高さ alt の位置に、グライドパスの向き(3° 降下)で置く。
func _place(ap: Dictionary, along: float, lateral: float, alt: float) -> void:
	var d: Vector2 = ap["dir"]
	var dx: float = -along * d.x + lateral * (-d.y)
	var dy: float = -along * d.y + lateral * d.x
	var angle: float = float(ap["td_angle"]) + rad_to_deg(dy / 3000.0)
	var axial: float = float(ap["td_axial"]) + dx
	var f = _scene.flight
	f.pos = _physics.surface_position(angle, axial, alt)
	var up: Vector3 = _physics.up_at(f.pos)
	var dirv := Vector3(d.x, 0.0, 0.0)
	var right: Vector3 = dirv.cross(up).normalized()
	var g := deg_to_rad(-3.0)
	f.vel = (dirv * cos(g) + up * sin(g)) * 75.0
	f.basis = Basis(right, deg_to_rad(5.0)) * Basis(right, up, -dirv)             # 迎角 約 8°(経路 −3° に対して機首 +5°)
	f.thrust_hold = true
	f.thrust = 20000.0


func _physics_process(_delta: float) -> bool:
	_frames += 1
	var ap := _find("36")
	if _frames == 10:
		_scene.flight.gear_down = true
		_scene.flight.flap_pos = 20.0
		_place(ap, 4000.0, 0.0, 4000.0 * tan(deg_to_rad(3.0)))
	elif _frames == 40:
		_grab(0)
		_place(ap, 4000.0, 150.0, 4000.0 * tan(deg_to_rad(3.0)) + 60.0)
	elif _frames == 70:
		_grab(1)
		_scene.flight.pos = _physics.surface_position(0.0, -9000.0, 500.0)
	elif _frames == 100:
		_grab(2)
		_scene.flight.gear_down = false
		_place(ap, 4000.0, 0.0, 4000.0 * tan(deg_to_rad(3.0)))
	elif _frames == 130:
		_grab(3)
		_scene.flight.thrust_hold = false
		root.get_node("UiState").start_mode = 1                  # 滑走路 36 から(脚を出して、静止)
		_scene.reset_to_start()
		_scene.toggle_third_person()                             # 追尾視点: 外観が見える
	elif _frames == 190:
		_grab(4)
		_cleanup()
		quit()
	return false


func _grab(i: int) -> void:
	var image: Image = root.get_texture().get_image()
	image.save_png(SHOTS[i])
	print("保存: ", ProjectSettings.globalize_path(SHOTS[i]), "  mode=", _scene.hud.mode_text)


func _cleanup() -> void:
	var d := ProjectSettings.globalize_path(TMP.path_join("hamamatsu"))
	for f in ["meta.json", "height.f32", "flags.u8", "airport.json"]:
		DirAccess.remove_absolute(d.path_join(f))
	DirAccess.remove_absolute(d)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP))
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://ui_check.cfg"))
