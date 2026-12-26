extends SceneTree
## Render the vehicle on the floor and on the end mountain, and the F2 vehicle page, to PNG files for a visual check.
##
## JP: ビークルの走行(平地・端の山の斜面)と、F2 のビークルのページを描いて、PNG に保存する(目で見る用)。
##   DISPLAY=:0 godot4 --path . --script res://tools/checks/vehicle_render_check.gd --resolution 1280x720
## 出力: user://vehicle_flat.png / vehicle_slope.png / vehicle_menu.png / vehicle_ae86.png / vehicle_ae86_fly.png / vehicle_ae86_under.png

var _frames := 0
var _sc
var _ui
var _cp


func _initialize() -> void:
	_ui = root.get_node("UiState")
	_ui.cfg_path = "user://ui_check.cfg"
	_cp = root.get_node("ColonyPhysics")
	_sc = load("res://scenes/colony.tscn").instantiate()
	root.add_child(_sc)


func _put(x: float, heading_x: float) -> void:
	var v = _sc.vehicle
	var at: Vector3 = _cp.surface_position(0.0, x, _cp.ground_height_at(_cp.surface_position(0.0, x)))
	var up: Vector3 = _cp.up_at(at)
	var fwd := Vector3(heading_x, 0.0, 0.0)
	v.global_transform = Transform3D(Basis(fwd.cross(up), up, -fwd).orthonormalized(), at)
	v.velocity = Vector3.ZERO
	v.camera_rig.rotation.y = 1.3                  # 横から見て、傾きが分かるように


func _save(name: String) -> void:
	root.get_texture().get_image().save_png("user://%s.png" % name)
	print("保存: ", ProjectSettings.globalize_path("user://%s.png" % name))


func _process(_delta: float) -> bool:
	_frames += 1
	match _frames:
		5:
			_sc.request_riding(true)
			if _sc.vehicle.mode != _sc.vehicle.Mode.GROUND:
				_sc.vehicle.toggle_mode()
			_put(1000.0, 1.0)
		90:
			_save("vehicle_flat")
			_put(-15000.0 + 2600.0, -1.0)
		200:
			_save("vehicle_slope")
			var menu = _sc.get_node("MenuUI")
			menu._show_panel(menu.PANEL_AIRCRAFT)
			menu._select_vehicle(menu.VEHICLE_VEHICLE)        # この検査では current_scene でないので、ページを指定する
		230:
			_save("vehicle_menu")
			var menu = _sc.get_node("MenuUI")
			menu._show_panel(-1)
			_ui.set_vehicle_kind("ae86")
			_put(1000.0, 1.0)
			_sc.vehicle.camera_rig.rotation.y = 2.4
		330:
			_save("vehicle_ae86")
			_sc.vehicle.toggle_mode()
		360:
			_save("vehicle_ae86_fly")
			var v = _sc.vehicle                               # 下から見る
			v.set_physics_process(false)
			v.global_position += _cp.up_at(v.global_position) * 6.0
			v.camera_rig.rotation.y = 2.4
			v.pitch_pivot.rotation.x = 0.75
		390:
			_save("vehicle_ae86_under")
			_ui.set_vehicle_kind("mystery")
			quit()
	return false
