extends CharacterBody3D
## プレイヤーキャラクター操作。
## 通常重力時は徒歩移動、無重力(GravityState.is_weightless())時は6方向の慣性移動に切り替わる。

const WALK_SPEED := 4.0
const JUMP_VELOCITY := 4.5
const MOUSE_SENSITIVITY := 0.003
const FLY_SPEED := 3.0
const FLY_ACCEL := 6.0
const PITCH_LIMIT_DEG := 80.0

@onready var camera_rig: Node3D = $CameraRig
@onready var pitch_pivot: Node3D = $CameraRig/PitchPivot
@onready var third_person_camera: Camera3D = $CameraRig/PitchPivot/SpringArm3D/ThirdPersonCamera
@onready var first_person_camera: Camera3D = $CameraRig/PitchPivot/FirstPersonCamera

var is_first_person := false


func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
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


func _physics_process(delta: float) -> void:
	if GravityState.is_weightless():
		_process_zero_gravity_movement(delta)
	else:
		_process_walking_movement(delta)
	move_and_slide()


func _process_walking_movement(delta: float) -> void:
	velocity += GravityState.gravity_vector * delta

	if Input.is_physical_key_pressed(KEY_SPACE) and is_on_floor():
		velocity.y = JUMP_VELOCITY

	var move_dir := _get_move_direction()
	velocity.x = move_dir.x * WALK_SPEED
	velocity.z = move_dir.z * WALK_SPEED


func _process_zero_gravity_movement(delta: float) -> void:
	var move_dir := _get_move_direction()
	if Input.is_physical_key_pressed(KEY_SPACE):
		move_dir += Vector3.UP
	if Input.is_physical_key_pressed(KEY_CTRL):
		move_dir -= Vector3.UP

	if move_dir.length() > 0.0:
		move_dir = move_dir.normalized()
		velocity = velocity.move_toward(move_dir * FLY_SPEED, FLY_ACCEL * delta)
	else:
		velocity = velocity.move_toward(Vector3.ZERO, FLY_ACCEL * delta)


func _get_move_direction() -> Vector3:
	var input_dir := _get_input_axis()
	var forward := -camera_rig.global_transform.basis.z
	var right := camera_rig.global_transform.basis.x
	var dir := forward * input_dir.y + right * input_dir.x
	dir.y = 0.0
	if dir.length() > 0.0:
		dir = dir.normalized()
	return dir


func _get_input_axis() -> Vector2:
	var dir := Vector2.ZERO
	if Input.is_physical_key_pressed(KEY_W):
		dir.y += 1
	if Input.is_physical_key_pressed(KEY_S):
		dir.y -= 1
	if Input.is_physical_key_pressed(KEY_A):
		dir.x -= 1
	if Input.is_physical_key_pressed(KEY_D):
		dir.x += 1
	return dir
