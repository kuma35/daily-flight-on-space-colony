extends SceneTree
## JP: 航空機の表示用モデル(art-books/aircraft.md 参照)が読み込めて、
## 実際に画面に描画されるかを確かめる。
## headless では描画できないので、画面のあるセッションで実行する。
##
##   DISPLAY=:0 godot4 --path . --script res://tools/checks/aircraft_check.gd --resolution 800x500

const MODEL_PATH := "res://assets/aircraft/aeroplane_gilang_romadhan_ccby.glb"
const SHOT_PATH := "user://aircraft_check.png"

var _frames := 0
var _camera: Camera3D
var _model: Node3D


func _initialize() -> void:
	var packed: PackedScene = load(MODEL_PATH)
	if packed == null:
		print("NG: モデルを読み込めなかった: %s" % MODEL_PATH)
		quit()
		return
	_model = packed.instantiate()
	root.add_child(_model)

	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-50, -30, 0)
	root.add_child(light)

	_camera = Camera3D.new()
	root.add_child(_camera)
	_camera.current = true


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames == 2:
		# JP: _initialize() 直後はまだツリーに完全に入っておらず
		# global_transform が正しく取れないので、1フレーム待ってから合わせる。
		var aabb := _bounds(_model)
		print("モデルの寸法(AABB): position=%s size=%s" % [aabb.position, aabb.size])
		var center := aabb.get_center()
		var radius: float = max(aabb.size.length() * 0.9, 1.0)
		_camera.global_position = center + Vector3(radius, radius * 0.6, radius)
		_camera.look_at(center, Vector3.UP)
	if _frames == 20:
		var image: Image = root.get_texture().get_image()
		image.save_png(SHOT_PATH)
		print("OK: スクリーンショットを保存した: %s" % ProjectSettings.globalize_path(SHOT_PATH))
		quit()
	return false


func _bounds(node: Node) -> AABB:
	var result: AABB
	var first := true
	for mesh_inst in _find_mesh_instances(node):
		var global_aabb: AABB = mesh_inst.global_transform * mesh_inst.get_aabb()
		if first:
			result = global_aabb
			first = false
		else:
			result = result.merge(global_aabb)
	return result


func _find_mesh_instances(node: Node) -> Array:
	var result := []
	if node is MeshInstance3D:
		result.append(node)
	for c in node.get_children():
		result.append_array(_find_mesh_instances(c))
	return result
