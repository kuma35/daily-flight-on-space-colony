extends SceneTree
## Render the rough aircraft models from several angles and save PNGs.
##
## JP: scenes/aircraft/ の粗いモデル3機を横に並べ、いくつかの角度から実際に描画して
## PNG に保存する(AIRCRAFT.md)。翼の板はスクリプトで三角形を張っているので、
## 巻き順の誤りで消えていないかは描いてみないと分からない(元プロジェクトの SPEC.md 8.22)。
## 1機ずつ4方向から撮り、2x2 の1枚にまとめる。地面の板を接地点の高さに置くので、脚が地面に届いているかも見られる。
## headless では描画できないので、画面のあるセッションで実行する。
##
##   DISPLAY=:0 godot4 --path . --script res://tools/checks/aircraft_models_check.gd --resolution 640x400

const SCENES := [
	"res://scenes/aircraft/prop_plane.tscn",
	"res://scenes/aircraft/jet_plane.tscn",
	"res://scenes/aircraft/space_fighter.tscn",
]
## 1機ずつ、4つの角度から撮って 2x2 の1枚にまとめる。
const VIEWS := [
	Vector3(-1.0, 0.55, -1.2),  # 左前ななめ上
	Vector3(1.0, 0.7, 1.2),     # 右後ろななめ上
	Vector3(-1.0, 0.02, 0.0),   # 左真横
	Vector3(0.3, -1.0, -0.4),   # 下
]
const CAM_DIST := 26.0

var _frames := 0
var _camera: Camera3D
var _models: Array[Node3D] = []
var _grounds: Array[Node3D] = []
var _shots: Array[Image] = []


func _initialize() -> void:
	for path in SCENES:
		var packed: PackedScene = load(path)
		if packed == null:
			print("NG: 読み込めなかった: %s" % path)
			quit(1)
			return
		var model: Node3D = packed.instantiate()
		root.add_child(model)
		_models.append(model)

	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.55, 0.62, 0.7)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.5, 0.5, 0.55)
	root.add_child(env)

	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-55, -35, 0)
	root.add_child(light)

	_camera = Camera3D.new()
	_camera.fov = 40
	root.add_child(_camera)
	_camera.current = true


## 撮影の段取り: 3フレームごとに1枚。直前のフレームで置いたカメラの絵を拾う。
func _process(_delta: float) -> bool:
	_frames += 1
	if _frames == 2:
		# JP: ready 後に接地点が分かるので、ここで各機の下に地面の板を置く。
		for model in _models:
			var ground := MeshInstance3D.new()
			var plane := PlaneMesh.new()
			plane.size = Vector2(18, 20)
			ground.mesh = plane
			var m := StandardMaterial3D.new()
			m.albedo_color = Color(0.35, 0.45, 0.3)
			ground.material_override = m
			ground.position = Vector3(0, -model.ground_offset(), 0)
			root.add_child(ground)
			_grounds.append(ground)
			print("%s: 接地点まで %.2f m" % [model.name, model.ground_offset()])
	var step := _frames - 4
	if step < 0 or step % 3 != 0:
		return false
	var idx := step / 3
	if idx > 0:
		_shots.append(root.get_texture().get_image())
	var total := _models.size() * VIEWS.size()
	if idx >= total:
		_write_sheets()
		quit()
		return false
	var model_idx := idx / VIEWS.size()
	var view: Vector3 = VIEWS[idx % VIEWS.size()]
	for i in _models.size():
		_models[i].visible = i == model_idx
		_grounds[i].visible = i == model_idx and view.y > 0.0
	var dir := view.normalized()
	_camera.global_position = dir * CAM_DIST
	var up := Vector3.FORWARD if absf(dir.y) > 0.9 else Vector3.UP
	_camera.look_at(Vector3.ZERO, up)
	return false


func _write_sheets() -> void:
	var w := _shots[0].get_width()
	var h := _shots[0].get_height()
	for m in _models.size():
		var sheet := Image.create(w * 2, h * 2, false, _shots[0].get_format())
		for v in VIEWS.size():
			var shot := _shots[m * VIEWS.size() + v]
			sheet.blit_rect(shot, Rect2i(0, 0, w, h), Vector2i((v % 2) * w, (v / 2) * h))
		var path := "user://aircraft_%s.png" % _models[m].name.to_snake_case()
		sheet.save_png(path)
		print("保存: %s" % ProjectSettings.globalize_path(path))
