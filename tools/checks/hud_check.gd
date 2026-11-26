extends SceneTree
## Render the F-16 style HUD over a 3D horizon in several attitudes.
##
## JP: scenes/hud_f16.tscn を、同じピッチ・ロールに傾けた 3D カメラの景色に重ねて描き、
## PNG に保存する(AIRCRAFT.md)。HUD の水平線(0度の線)が景色の地平線と重なれば、
## ピッチスケールの間隔とロールの向きが合っている。
## headless では描画できないので、画面のあるセッションで実行する。
##
##   DISPLAY=:0 godot4 --path . --script res://tools/checks/hud_check.gd --resolution 960x600

const FOV := 70.0

## 試す姿勢: [ピッチ, ロール, 方位, 速度 m/s, 電波高度 m]
const STATES := [
	[0.0, 0.0, 0.0, 120.0, 300.0],
	[10.0, 30.0, 47.0, 180.0, 1250.0],
	[-15.0, -45.0, 272.0, 90.0, 60.0],
	[30.0, 0.0, 355.0, 240.0, 2000.0],
]

var _frames := 0
var _camera: Camera3D
var _hud: Control
var _shots: Array[Image] = []


func _initialize() -> void:
	root.get_node("UiState").start_mode = 0                      # 利用者の ui.cfg の「出発」(滑走路)に依らない(空中の出発で検査する)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.32, 0.45, 0.62)
	root.add_child(env)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-50, 20, 0)
	root.add_child(light)

	# 地平線が無限遠に近く見えるよう、十分大きな地面を置く。
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(400000, 400000)
	ground.mesh = plane
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.3, 0.27, 0.2)
	ground.material_override = m
	root.add_child(ground)

	_camera = Camera3D.new()
	_camera.fov = FOV
	_camera.far = 300000.0
	_camera.position = Vector3(0, 10, 0)
	root.add_child(_camera)
	_camera.current = true

	var layer := CanvasLayer.new()
	root.add_child(layer)
	_hud = load("res://scenes/hud_f16.tscn").instantiate()
	_hud.vertical_fov_deg = FOV
	layer.add_child(_hud)


func _process(_delta: float) -> bool:
	_frames += 1
	var step := _frames - 3
	if step < 0 or step % 3 != 0:
		return false
	var idx := step / 3
	if idx > 0:
		_shots.append(root.get_texture().get_image())
	if idx >= STATES.size():
		_write_sheet()
		quit()
		return false
	var s: Array = STATES[idx]
	# JP: Godot の回転順は YXZ(ヨー→ピッチ→ロール)。右翼下げを正とするので Z は符号を反転する。
	_camera.rotation_degrees = Vector3(s[0], -s[2], -s[1])
	_hud.pitch_deg = s[0]
	_hud.roll_deg = s[1]
	_hud.heading_deg = s[2]
	_hud.airspeed = s[3]
	_hud.radar_altitude = s[4]
	_hud.altitude = s[4] + 250.0              # 絶対高度(電波高度とずらして、テープと枠の値が別であることを見る)
	_hud.g_load = 1.0 + absf(s[1]) / 60.0
	_hud.max_g = 2.4
	_hud.mach = s[3] / 340.0
	# JP: 単位・失速速度・エアブレーキは、利用者の ui.cfg に依らず固定する(最後の 1 枚だけ km/h・m、2 枚目にエアブレーキ)。
	# 注意: units は HUD の _ready(UiState の値)の後に入れる
	_hud.units = 1 if idx == STATES.size() - 1 else 0
	_hud.stall_speed = s[3] * 0.5
	_hud.airbrake = idx == 1
	# 色の切り替えも1枚ずつ確かめる(緑・アンバー・赤・任意色)。
	_hud.color_preset = idx % 4
	return false


func _write_sheet() -> void:
	var w := _shots[0].get_width()
	var h := _shots[0].get_height()
	var sheet := Image.create(w * 2, h * 2, false, _shots[0].get_format())
	for i in _shots.size():
		sheet.blit_rect(_shots[i], Rect2i(0, 0, w, h), Vector2i((i % 2) * w, (i / 2) * h))
	var path := "user://hud_check.png"
	sheet.save_png(path)
	print("保存: %s" % ProjectSettings.globalize_path(path))
