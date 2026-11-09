extends SceneTree
## JP: PLATEAU の LOD2 の 1 棟(`tools/plateau/lod2_extract.py` の出力 JSON)を、
## テクスチャつきで描いて PNG にする試作の確認(2026-11-09)。
## 画面のあるセッションで実行する(headless では描画できない)。
##
##   DISPLAY=:0 godot4 --path . --script res://tools/checks/lod2_building_check.gd --resolution 900x600
##
## 出力: user://lod2_<n>.png(3 方向)。データはリポジトリ外(PLATEAU の回答待ち)。
## 面の巻き順は未そろえなので、裏面も描く(cull を切る)。

const DATA_DIR := "~/work/daily-flight-on-space-colony-data/plateau/kurashiki_lod2/"
const JSON_NAME := "art_museum.json"

var _frames := 0
var _cam: Camera3D
var _views := [
	[Vector3(-70, 45, 70), "南西から"],
	[Vector3(70, 40, -60), "北東から"],
	[Vector3(0, 110, 1), "真上から"],
]


func _initialize() -> void:
	var dir := DATA_DIR.replace("~", OS.get_environment("HOME"))
	var f := FileAccess.open(dir + JSON_NAME, FileAccess.READ)
	if f == null:
		push_error("JSON が開けない: " + dir + JSON_NAME)
		quit(1)
		return
	var parsed = JSON.parse_string(f.get_as_text())
	if not (parsed is Dictionary) or parsed.get("image") == null:
		push_error("JSON が読めない、または image が無い")
		quit(1)
		return
	var d: Dictionary = parsed
	var pos: Array = d["positions"]
	var uvs: Array = d["uvs"]
	var verts := PackedVector3Array()
	var uv := PackedVector2Array()
	for i in pos.size():
		verts.append(Vector3(pos[i][0], pos[i][1], pos[i][2]))
		uv.append(Vector2(uvs[i][0], uvs[i][1]))
	var idx := PackedInt32Array()
	for t in d["indices"]:
		idx.append_array([t[0], t[1], t[2]])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	var img := Image.load_from_file(dir + str(d["image"]).get_file())
	if img == null:
		push_error("画像が開けない")
		quit(1)
		return
	img.generate_mipmaps()
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = ImageTexture.create_from_image(img)
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.roughness = 1.0
	mesh.surface_set_material(0, mat)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	root.add_child(mi)

	# 地面(大きさの目安)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(200, 200)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.35, 0.45, 0.3)
	ground.material_override = gm
	root.add_child(ground)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 30, 0)
	root.add_child(sun)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.6, 0.75, 0.9)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.8, 0.8, 0.85)
	root.add_child(env)

	_cam = Camera3D.new()
	_cam.far = 1000.0
	root.add_child(_cam)
	print("頂点 ", verts.size(), " 三角形 ", idx.size() / 3)


func _process(_delta: float) -> bool:
	_frames += 1
	var step := _frames / 10
	if _frames % 10 == 0 and step >= 1 and step <= _views.size():
		var v = _views[step - 1]
		_cam.global_position = v[0]
		var up := Vector3.UP if step != 3 else Vector3(0, 0, -1)
		_cam.look_at(Vector3(0, 8, 0), up)
		_cam.current = true
	elif _frames % 10 == 5 and step >= 1 and step <= _views.size():
		var image: Image = root.get_texture().get_image()
		var path := "user://lod2_%d.png" % step
		image.save_png(path)
		print("保存: ", ProjectSettings.globalize_path(path), "  ", _views[step - 1][1])
		if step == _views.size():
			quit()
	return false
