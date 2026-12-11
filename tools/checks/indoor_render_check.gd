extends SceneTree
## JP: 屋内(部屋)の窓の外の景色を、実際に描いて PNG に保存する(目で確かめる用)。
##
##   DISPLAY=:0 godot4 --path . --script res://tools/checks/indoor_render_check.gd --resolution 1000x600
##
## 窓(部屋の南の壁。+Z)のほうを向いて、時刻を変えて撮る: 正午・夕方・夜(建物が少し明るい)。
## 保存先: user://indoor_render_<番号>.png。屋外からの建物の見え方(窓が外見に出ない)は、`outdoor_render` の 2 枚。
## 屋内の建物の設定(user://home.cfg)と地形のデータが無ければ、今までの屋内を撮る。

const SHOTS := [
	["窓の外(正午)", 12.0, "indoor", 0.0],
	["窓の外(夕方)", 17.5, "indoor", 0.0],
	["窓の外(夜)", 22.0, "indoor", 0.0],
	["窓の外(夜。窓から少し左へ)", 22.0, "indoor", 25.0],
	["床(下を向く。地形が部屋の床を覆っていないか)", 12.0, "indoor", 0.0, -55.0],
	["窓に近づいて、外を見下ろす(正午)", 12.0, "indoor_near", 0.0, -20.0],
	["屋外(昼。建物の上空から。窓は外見に出ない)", 12.0, "outdoor", 0.0],
	["屋外(夜。建物が少し明るい)", 22.0, "outdoor", 0.0],
]

var _index := 0
var _frames := 0
var _scene: Node


func _initialize() -> void:
	_start()


func _start() -> void:
	var s: Array = SHOTS[_index]
	root.get_node("TimeState").paused = true
	root.get_node("TimeState").set_hour(s[1])
	_scene = load("res://scenes/colony.tscn" if s[2] == "outdoor" else "res://scenes/main.tscn").instantiate()
	root.add_child(_scene)
	_frames = 0


func _physics_process(_delta: float) -> bool:
	_frames += 1
	if _frames == 3 and SHOTS[_index][2] == "outdoor":
		_scene.spawn_in_vehicle(root.get_node("SceneRouter").outdoor_spawn_transform())          # 屋内の建物の上空(ビークル)
		_scene.vehicle.pitch_pivot.rotation.x = deg_to_rad(-35.0)                                 # 少し見下ろす
	elif _frames == 3:
		var player: Node3D = _scene.get_node("Player")
		# 窓(+Z)のほうを向く(main.tscn の Player が、初めから +Z を向いている)。見回しは、カメラの首(camera_rig)を回す
		player.global_position = Vector3(0.0, 0.0, 3.2) if SHOTS[_index][2] == "indoor_near" else Vector3(0.0, 0.0, 0.0)
		player.get_node("CameraRig").rotation.y = deg_to_rad(SHOTS[_index][3])
		var pitch: float = SHOTS[_index][4] if SHOTS[_index].size() > 4 else 8.0
		player.get_node("CameraRig/PitchPivot").rotation.x = deg_to_rad(pitch)
		player.toggle_view()                                                  # 一人称
	if _frames == 25:
		var image: Image = root.get_texture().get_image()
		var path := "user://indoor_render_%d.png" % _index
		image.save_png(path)
		print("保存(%s): %s" % [SHOTS[_index][0], ProjectSettings.globalize_path(path)])
		_scene.queue_free()
		_scene = null
	elif _frames == 27:
		_index += 1
		if _index >= SHOTS.size():
			root.get_node("TimeState").paused = false
			quit()
		else:
			_start()
	return false
