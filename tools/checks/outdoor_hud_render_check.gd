extends SceneTree
## Render the outdoor HUD (game GUN / MSL ON, gunnery) to a PNG for a visual check.
##
## JP: 屋外の HUD(ゲームの GUN・MSL を ON・射撃練習)を描いて、PNG に保存する(目で見る用。2026-12-03)。
## 描画するので headless では動かない。実行:
##   DISPLAY=:0 godot4 --path . --script res://tools/checks/outdoor_hud_render_check.gd --resolution 1280x720
## 出力: user://outdoor_hud_check.png

var _frames := 0
var _sc
var _ui
var _cp


func _initialize() -> void:
	_ui = root.get_node("UiState")
	_ui.cfg_path = "user://ui_check.cfg"
	_ui.set_game_mode(_ui.GameMode.GUNNERY)
	_ui.set_outdoor_weapons(true)
	_cp = root.get_node("ColonyPhysics")
	_sc = load("res://scenes/colony.tscn").instantiate()
	root.add_child(_sc)


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames == 5:
		_sc.request_riding(false)
		var p = _sc.player
		p.global_transform = _cp.surface_transform(0.0, 9.0)
		var gr = _sc.game_range
		var eye: Vector3 = _sc._muzzle_pos()
		var t: Dictionary = gr.weapons.targets[0]
		t["pos"] = eye + Vector3(400.0, 0.0, 0.0) + _cp.up_at(eye) * 60.0
		gr._balloon_nodes[0].global_position = t["pos"]
		gr.weapons.selected = 0
		p.pitch_pivot.rotation = Vector3.ZERO
		p.camera_rig.look_at(eye + Vector3(400.0, 0.0, 0.0) + _cp.up_at(eye) * 50.0, _cp.up_at(eye))
	if _frames == 90:
		var img := root.get_texture().get_image()
		img.save_png("user://outdoor_hud_check.png")
		print("保存: ", ProjectSettings.globalize_path("user://outdoor_hud_check.png"))
		_ui.set_outdoor_weapons(false)
		_ui.set_game_mode(0)
		quit()
	return false
