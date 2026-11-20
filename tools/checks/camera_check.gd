extends SceneTree
## JP: カメラが体のどちら側にあって、どちらを向いているかを実測する。
## godot4 --headless --script res://tools/checks/camera_check.gd --path .

var _frames := 0
var _player: CharacterBody3D
var _vehicle: CharacterBody3D
var _stage := 0
var _looking := false


func _initialize() -> void:
	_player = load("res://scenes/player.tscn").instantiate()
	_vehicle = load("res://scenes/vehicle.tscn").instantiate()
	root.add_child(_player)
	root.add_child(_vehicle)


func _physics_process(_delta: float) -> bool:
	_frames += 1
	if _looking:
		_process_look_stage()
		return false
	# JP: SpringArm3D は子の位置を毎フレーム動かすので、数フレーム待ってから測る。
	if _frames < 10:
		return false

	_report("ロボット 三人称", _player, _player.third_person_camera)
	_report("ロボット 一人称", _player, _player.first_person_camera)
	_vehicle.set_active(true)
	_report("ビークル 追従", _vehicle, _vehicle.chase_camera)
	_report("ビークル 一人称(操縦席)", _vehicle, _vehicle.cockpit_camera)

	_stage = 0
	_looking = true
	return false


## JP: 実際にキーを流し込んで測る。コードの符号を直接読まないので、
## 実装を変えても確認がずれない。parse_input_event() は次フレーム反映なので間を空ける。
const LOOK_KEYS := [KEY_X, KEY_E, KEY_S, KEY_D]
const LOOK_LABELS := ["X", "E", "S", "D"]


func _process_look_stage() -> void:
	var index := _stage / 30
	if index >= LOOK_KEYS.size():
		_process_view_stage()
		return
	var phase := _stage % 30
	if phase == 0:
		if _stage == 0:
			print("\n-- チルト・パンの向き (三人称。実キーを押して測る) --")
		_player.center_view()
		_press(LOOK_KEYS[index], true)
	elif phase == 20:
		_press(LOOK_KEYS[index], false)
		var body := _player.global_transform.basis
		var cam: Vector3 = -_player.third_person_camera.global_transform.basis.z
		print("  %s を押した → 上下 %+.2f (正=見上げ)  左右 %+.2f (正=右)" % [
			LOOK_LABELS[index], cam.dot(body.y), cam.dot(body.x)])
	_stage += 1


## JP: `V` を実際に押して、有効なカメラが切り替わるかを見る。
## ロボットとビークルの両方でやる。ビークルは操作一覧に載っていながら
## 実装が漏れていたことがあるので、キー入力から確かめる。
##
## 一方だけを active にしてから押す。Camera3D.current はビューポートに1つしか
## 立たないので、両方が入力を受け取っていると後勝ちで判定がずれるため。
func _process_view_stage() -> void:
	var phase := _stage - LOOK_KEYS.size() * 30
	if phase == 0:
		print("\n-- V による視点切替 (実キーを押して測る) --")
		_player.set_active(false)
		_vehicle.set_active(true)
		_press(KEY_V, true)
	elif phase == 10:
		_press(KEY_V, false)
	elif phase == 20:
		_print_view("ビークル", _vehicle, _vehicle.cockpit_camera)
		_vehicle.set_active(false)
		_player.set_active(true)
		_press(KEY_V, true)
	elif phase == 30:
		_press(KEY_V, false)
	elif phase >= 40:
		_print_view("ロボット", _player, _player.first_person_camera)
		quit()
		return
	_stage += 1


## JP: 判定は「コントローラの状態」と「ビューポートが実際に使うカメラ」の両方を見る。
## 状態だけだとカメラの差し替え漏れを見逃す。
func _print_view(label: String, body: Node, first: Camera3D) -> void:
	var active_camera := root.get_camera_3d()
	var ok: bool = body.is_first_person and active_camera == first
	print("  %s: V を1回押した → 一人称フラグ %s / 使用カメラ %s  → %s" % [
		label, body.is_first_person,
		"一人称" if active_camera == first else str(active_camera),
		"OK" if ok else "NG(切り替わっていない)"])


func _press(key: Key, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = key
	event.keycode = key
	event.pressed = pressed
	Input.parse_input_event(event)


func _report(label: String, body: Node3D, camera: Camera3D) -> void:
	var body_forward: Vector3 = -body.global_transform.basis.z
	var body_right: Vector3 = body.global_transform.basis.x
	var offset: Vector3 = camera.global_position - body.global_position
	var cam_forward: Vector3 = -camera.global_transform.basis.z

	var along := offset.dot(body_forward)
	var side := offset.dot(body_right)
	var facing := cam_forward.dot(body_forward)

	print("%s" % label)
	print("    カメラの位置: 前後 %+.2f m (正=体の前方 / 負=後方)  左右 %+.2f m  高さ %+.2f m" % [
		along, side, offset.dot(body.global_transform.basis.y)])
	print("    カメラの向き: 体の正面との内積 %+.2f (正=同じ向き / 負=体を正面から見ている)" % facing)
	print("    → %s" % _verdict(along, facing))


func _verdict(along: float, facing: float) -> String:
	var place := "体の後ろ" if along < -0.1 else ("体の前" if along > 0.1 else "体の位置")
	var look := "前を見ている" if facing > 0.0 else "後ろを見ている(体を正面から映す)"
	return "%s から %s" % [place, look]
