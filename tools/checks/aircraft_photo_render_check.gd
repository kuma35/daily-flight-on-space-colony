extends SceneTree
## JP: 機種ごとの外観写真を撮る(図解ページ用)。出発 = 空中の、水平飛行を、機体の左斜め前から撮って、PNG に保存する。
##
##   DISPLAY=:0 godot4 --path . --script res://tools/checks/aircraft_photo_render_check.gd -- <機種> [前] [左] [上] [保存先]
##
## 機種 = `data/aircraft/<名前>.json` の名前(f16・f4ej・a6m・spad13・uh1j)。前・左・上 = カメラの位置(機体の全長に対する倍率。
## 機首の向きが「前」。既定 0.9・0.9・0.25)。保存先の既定は user://aircraft_photo_<機種>.png。
## 描画するので headless では動かない。外観モデルは user://models/ にある(無ければ自作の粗い機体になる)。ゲームの設定(ui.cfg)は書き換えない。
## 画面の表示(メニュー・HUD・操作説明)は消して撮る。

const ReplayCamera = preload("res://scripts/replay_camera.gd")
const AircraftSpec = preload("res://scripts/aircraft_spec.gd")

var _frames := 0
var _scene: Node
var _cam: Camera3D
var _type := "f16"
var _front := 0.9
var _left := 0.9
var _up := 0.25
var _out := ""
var _len := 15.0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		_type = args[0]
	if args.size() > 1:
		_front = float(args[1])
	if args.size() > 2:
		_left = float(args[2])
	if args.size() > 3:
		_up = float(args[3])
	_out = args[4] if args.size() > 4 else "user://aircraft_photo_%s.png" % _type
	root.get_node("UiState").start_mode = 0                       # 出発 = 空中
	root.get_node("UiState").cfg_path = "user://ui_check.cfg"       # 利用者の ui.cfg を書き換えない
	root.get_node("SceneRouter").aircraft_type = _type
	_len = float(AircraftSpec.load_spec(_type).get("length_m", 15.0))
	_scene = load("res://scenes/f16.tscn").instantiate()
	_scene.use_dev_cfg = false
	_scene.get_node("ColonyShell").terrain_dir = "user://terrain/__none__"
	root.add_child(_scene)


func _physics_process(_delta: float) -> bool:
	_frames += 1
	if _frames == 5:
		if OS.get_environment("GEAR") != "":
			_scene.flight.gear_down = true                     # 環境変数 GEAR=1: 脚を出した姿を撮る
		_scene.toggle_third_person()                       # 追尾視点にして、外観モデルを出す
		for c in _scene.get_children():
			if c is CanvasLayer:
				c.visible = false                          # 画面の表示を消す
		_cam = Camera3D.new()
		_cam.fov = 40.0
		_scene.add_child(_cam)
		_cam.make_current()
	if _frames >= 5 and _cam != null:
		var f = _scene.flight
		var b: Basis = f.basis.orthonormalized()
		var fwd := -b.z
		var right := b.x
		var up := b.y
		var origin: Vector3 = f.pos + (fwd * _front - right * _left + up * _up) * _len
		_cam.global_transform = ReplayCamera.look(origin, f.pos + fwd * (0.05 * _len), up)
	if _frames == 90:
		var image: Image = root.get_texture().get_image()
		image.save_png(_out)
		print("保存: ", ProjectSettings.globalize_path(_out) if _out.begins_with("user://") else _out)
		quit()
	return false
