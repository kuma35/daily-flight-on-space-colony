extends CharacterBody3D
## プレイヤーキャラクター操作。
##
## JP: 戦車型の操作系。←→ はその場旋回で本体ごと向きを変え、↑↓ は振り返らずに
## 自分の正面基準で前進・後退する。マウスは移動には影響せず、首を振るように見回すだけ。
## 通常重力時は徒歩+ジェット上昇、無重力(GravityState.is_weightless())時は慣性移動になる。

## 前進速度(m/s)。
const WALK_SPEED := 4.0
## 後退速度(m/s)。あとずさりなので前進より遅くする。
const BACK_SPEED := 2.2
## その場旋回の速さ(度/秒)。
const TURN_SPEED_DEG := 140.0
## マウス感度(ラジアン/ピクセル)。
const MOUSE_SENSITIVITY := 0.003
## カメラの上下限界(度)。
const PITCH_LIMIT_DEG := 80.0
## スペース押下中の上向き加速度(m/s^2)。重力に打ち勝つ必要があるので 9.8 より大きくする。
const JUMP_ACCEL := 16.0
## スペースで得られる上昇速度の上限(m/s)。
const MAX_JUMP_SPEED := 6.0
## 無重力時の加速度(m/s^2)。
const FLY_ACCEL := 6.0
## 無重力時の速度上限(m/s)。
const MAX_FLY_SPEED := 5.0

@onready var camera_rig: Node3D = $CameraRig
@onready var pitch_pivot: Node3D = $CameraRig/PitchPivot
@onready var third_person_camera: Camera3D = $CameraRig/PitchPivot/SpringArm3D/ThirdPersonCamera
@onready var first_person_camera: Camera3D = $CameraRig/PitchPivot/FirstPersonCamera
@onready var neck: Node3D = $Body/Hips/Chest/Neck

var is_first_person := false
## 一人称時に描画を切る頭部まわりのメッシュ(視界を塞ぐため)。
var _head_meshes: Array[MeshInstance3D] = []


func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	for node in neck.find_children("*", "MeshInstance3D", true, false):
		_head_meshes.append(node)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		# JP: 見回すだけ。移動の基準は本体の向きなので、ここを回しても進む方向は変わらない。
		camera_rig.rotate_y(-event.relative.x * MOUSE_SENSITIVITY)
		pitch_pivot.rotate_x(-event.relative.y * MOUSE_SENSITIVITY)
		var clamped_x := clampf(pitch_pivot.rotation.x, deg_to_rad(-PITCH_LIMIT_DEG), deg_to_rad(PITCH_LIMIT_DEG))
		pitch_pivot.rotation.x = clamped_x
	elif event is InputEventKey and event.pressed:
		if event.physical_keycode == KEY_V:
			toggle_view()
		elif event.physical_keycode == KEY_ESCAPE:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event is InputEventMouseButton and event.pressed:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func toggle_view() -> void:
	is_first_person = not is_first_person
	first_person_camera.current = is_first_person
	third_person_camera.current = not is_first_person
	# 一人称では頭が視界を塞ぐので描画を切る。影は残して床への映り込みは保つ。
	var mode := (
		GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if is_first_person
		else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	)
	for mesh in _head_meshes:
		mesh.cast_shadow = mode


func _physics_process(delta: float) -> void:
	_process_turn(delta)
	if GravityState.is_weightless():
		_process_zero_gravity_movement(delta)
	else:
		_process_walking_movement(delta)
	move_and_slide()
	if GravityState.is_weightless():
		_stop_on_collision()


## ←→ でその場旋回する。
## JP: 本体(CharacterBody3D)ごと Y 軸回転させるので、見た目もカメラも自動で追従する。
## カプセル形状は Y 軸回転で変わらないため、コリジョンへの影響はない。
func _process_turn(delta: float) -> void:
	var turn := 0.0
	if Input.is_physical_key_pressed(KEY_LEFT):
		turn += 1.0
	if Input.is_physical_key_pressed(KEY_RIGHT):
		turn -= 1.0
	if turn != 0.0:
		rotate_y(turn * deg_to_rad(TURN_SPEED_DEG) * delta)


func _process_walking_movement(delta: float) -> void:
	velocity += GravityState.gravity_vector * delta

	# JP: 押している間ずっと上向きに加速する。離せば重力に任せて減速・落下する。
	if Input.is_physical_key_pressed(KEY_SPACE):
		velocity.y = minf(velocity.y + JUMP_ACCEL * delta, MAX_JUMP_SPEED)

	var horizontal := _get_forward_velocity()
	velocity.x = horizontal.x
	velocity.z = horizontal.z


## 無重力時は加速度だけを与える。
## JP: 入力を離しても速度が残り、そのまま進み続ける(慣性)。
func _process_zero_gravity_movement(delta: float) -> void:
	var accel_dir := -global_transform.basis.z * _get_forward_input()
	if Input.is_physical_key_pressed(KEY_SPACE):
		accel_dir += Vector3.UP
	if Input.is_physical_key_pressed(KEY_CTRL):
		accel_dir += Vector3.DOWN
	if accel_dir.length() == 0.0:
		return
	velocity += accel_dir.normalized() * FLY_ACCEL * delta
	velocity = velocity.limit_length(MAX_FLY_SPEED)


## 無重力時、漂って何かに接触したら速度をゼロにする。
## JP: 入力中は壁沿いに進めるよう止めない。止めてしまうと壁際で身動きが取れなくなる。
func _stop_on_collision() -> void:
	if get_slide_collision_count() == 0 or _has_move_input():
		return
	velocity = Vector3.ZERO


## 前後入力から水平速度を求める。向きは変えずに前進・後退する。
func _get_forward_velocity() -> Vector3:
	var input := _get_forward_input()
	if input == 0.0:
		return Vector3.ZERO
	var speed := WALK_SPEED if input > 0.0 else BACK_SPEED
	return -global_transform.basis.z * input * speed


func _get_forward_input() -> float:
	var input := 0.0
	if Input.is_physical_key_pressed(KEY_UP):
		input += 1.0
	if Input.is_physical_key_pressed(KEY_DOWN):
		input -= 1.0
	return input


func _has_move_input() -> bool:
	return (
		_get_forward_input() != 0.0
		or Input.is_physical_key_pressed(KEY_SPACE)
		or Input.is_physical_key_pressed(KEY_CTRL)
	)
