extends CharacterBody3D
## プレイヤーキャラクター操作。
##
## JP: 戦車型の操作系。←→ はその場旋回で本体ごと向きを変え、↑↓ は振り返らずに
## 自分の正面基準で前進・後退する。マウスは移動には影響せず、首を振るように見回すだけ。
## 通常重力時は徒歩+ジェット上昇、無重力時は慣性移動になる。
##
## Phase 3 で「上」が場所ごとに変わるコロニー内壁に対応した(元プロジェクトの SPEC.md 8.6)。
## 重力の向きは GravityState に問い合わせ、Y 軸ではなくその上方向ベクトルを基準に動く。
## 屋内では上方向が常に (0,1,0) なので、Phase 2 までと挙動は変わらない。

const ChaseCamera = preload("res://scripts/chase_camera.gd")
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
## キーボードでの視点操作の速さ(度/秒)。
## JP: X で見下ろし、E で仰ぎ見る(チルト)。S/D で首を振る(パン)。体は動かさない。
## マウスと同じことをキーでもできるようにしてある。メニューを開くと
## マウスカーソルが出てしまうので、キーだけで見回せると都合がよい。
const LOOK_SPEED_DEG := 90.0
## ジョイスティックの HAT で首を振れる左右・上下の限界(度)と、視線が動く速さ(度/秒)。F-16(f16_scene.gd)と同じ。ただし上下は、3 人称カメラ(SpringArm)が地面に潜らないよう PITCH_LIMIT_DEG まで。
const HAT_LOOK_MAX_DEG := 90.0
const LOOK_RATE_DEG := 400.0
## スペース押下中の上向き加速度(m/s^2)。重力に打ち勝つ必要があるので 9.8 より大きくする。
const JUMP_ACCEL := 16.0
## スペースで得られる上昇速度の上限(m/s)。
const MAX_JUMP_SPEED := 6.0
## 無重力時の加速度(m/s^2)。
const FLY_ACCEL := 6.0
## 無重力時の速度上限(m/s)。
const MAX_FLY_SPEED := 5.0
## 前後のキーを押し続けたときの上限(m/s。`InputActions.forward_hold_gain` で、通常の値からここまで上がる。user 指示 2026-12-03)。
const WALK_SPEED_HOLD := 10.0
const BACK_SPEED_HOLD := 5.5
const MAX_FLY_SPEED_HOLD := 12.0

@onready var camera_rig: Node3D = $CameraRig
@onready var spring_arm: SpringArm3D = $CameraRig/PitchPivot/SpringArm3D
@onready var _arm_length: float = spring_arm.spring_length
@onready var pitch_pivot: Node3D = $CameraRig/PitchPivot
@onready var third_person_camera: Camera3D = $CameraRig/PitchPivot/SpringArm3D/ThirdPersonCamera
@onready var first_person_camera: Camera3D = $CameraRig/PitchPivot/FirstPersonCamera
@onready var neck: Node3D = $Body/Hips/Chest/Neck

var is_first_person := false
## 接地しているか。屋外は内壁との数式判定、屋内は is_on_floor() を使う。
var on_ground := false
## 操縦の対象か。ビークルに乗り換えている間は false になる。
var active := true
var _hat_look := false    # HAT で見回し中(中立に戻って正面に着くまで true)
## 一人称時に描画を切る頭部まわりのメッシュ(視界を塞ぐため)。
var _head_meshes: Array[MeshInstance3D] = []


func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	add_to_group(&"touch_look")             # Android のタッチ操作が、操縦の対象を探す・見回しを渡す(touch_controls.gd)
	for node in neck.find_children("*", "MeshInstance3D", true, false):
		_head_meshes.append(node)


## 操縦の対象にするかどうか。
## JP: ビークルに乗っている間はその場に残して処理と描画を止める(元プロジェクトの SPEC.md 8.11)。
func set_active(value: bool) -> void:
	active = value
	visible = value
	set_physics_process(value)
	set_process_unhandled_input(value)
	if value:
		first_person_camera.current = is_first_person
		third_person_camera.current = not is_first_person
	else:
		velocity = Vector3.ZERO
		first_person_camera.current = false
		third_person_camera.current = false


## HUD に出す移動モード名。ビークルと同じインターフェイスに揃えてある。
func mode_name() -> String:
	if GravityState.is_weightless_at(global_position):
		return "浮遊"
	return "徒歩"


## Android のタッチ操作の見回し(画面の中央をなぞった指の動き。px)。マウスの見回しと同じ向き・感度。
## JP: Android では、タッチから作られるマウスの動き(DEVICE_ID_EMULATION)では見回さない。スティックの指でも見回してしまうため
## (F-16 と同じ。user 指示 2026-12-03)。範囲は touch_controls.gd の _look_rect。
func apply_touch_look(relative: Vector2) -> void:
	if not active or not UiState.accepts_input():
		return
	camera_rig.rotate_y(-relative.x * MOUSE_SENSITIVITY)
	pitch_pivot.rotate_x(-relative.y * MOUSE_SENSITIVITY)
	var limit := deg_to_rad(PITCH_LIMIT_DEG)
	pitch_pivot.rotation.x = clampf(pitch_pivot.rotation.x, -limit, limit)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and event.device == InputEvent.DEVICE_ID_EMULATION and OS.has_feature("android"):
		return                                   # タッチから作られたマウスの動き(Android)。見回しは apply_touch_look で受ける
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		# JP: 見回すだけ。移動の基準は本体の向きなので、ここを回しても進む方向は変わらない。
		camera_rig.rotate_y(-event.screen_relative.x * MOUSE_SENSITIVITY)
		pitch_pivot.rotate_x(-event.screen_relative.y * MOUSE_SENSITIVITY)
		var clamped_x := clampf(pitch_pivot.rotation.x, deg_to_rad(-PITCH_LIMIT_DEG), deg_to_rad(PITCH_LIMIT_DEG))
		pitch_pivot.rotation.x = clamped_x
	elif UiState.accepts_input() and event.is_action_pressed(&"toggle_view"):
		toggle_view()
	elif UiState.accepts_input() and event.is_action_pressed(&"center_view"):
		center_view()
	elif UiState.accepts_input() and event.is_action_pressed(&"menu_escape"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event is InputEventMouseButton and event.pressed and UiState.accepts_input() and event.button_index != MOUSE_BUTTON_WHEEL_UP and event.button_index != MOUSE_BUTTON_WHEEL_DOWN:
		# JP: メニューを開いている間は再キャプチャしない。ボタンが押せなくなるため。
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


## 首を正面に戻す。キーで見回していると向きを見失いやすいので用意した。
func center_view() -> void:
	camera_rig.rotation.y = 0.0
	pitch_pivot.rotation.x = 0.0


func _physics_process(delta: float) -> void:
	var up := GravityState.get_up(global_position)
	up_direction = up
	ColonyPhysics.align_to_up(self, up)
	_process_look(delta)
	if third_person_camera.current:
		ChaseCamera.keep_above(spring_arm, third_person_camera, _arm_length)
	if TimeState.hold:
		return                                   # P でその場に静止(速度・重力を無視。見回しは効く。速度は保持したまま)
	_process_turn(delta)

	var weightless := GravityState.is_weightless_at(global_position)
	if weightless:
		_process_zero_gravity_movement(delta, up)
	else:
		_process_walking_movement(delta, up)

	move_and_slide()

	if GravityState.source == GravityState.Source.COLONY:
		# JP: 橋や建物の上に立っているときは通常のコライダで支えられるので両方見る。
		on_ground = ColonyPhysics.constrain_to_shell(self) or is_on_floor()
	else:
		on_ground = is_on_floor()

	if weightless:
		_stop_on_collision()


## X/E でチルト(X=見下ろす / E=仰ぎ見る)、S/D でパン(首を振る)。
## JP: 体は一切動かさない。カメラリグを回すだけなので、進む向きは正面のまま変わらない。
## マウスの見回しと同じ場所を回しているので、両方を混ぜて使える。
func _process_look(delta: float) -> void:
	var tilt := 0.0
	# JP: X で見下ろし、E で見上げる。ユーザーの指定によりこの向きにしている。
	if InputActions.pressed(&"look_down"):
		tilt -= 1.0
	if InputActions.pressed(&"look_up"):
		tilt += 1.0
	var pan := 0.0
	if InputActions.pressed(&"look_left"):
		pan += 1.0
	if InputActions.pressed(&"look_right"):
		pan -= 1.0
	# JP: HAT(十字キーのボタン)は F-16 と同じ挙動: 倒した向きに左右・上下 90° を目標にして LOOK_RATE の速さで近づき、
	# 中立に戻したら正面へ戻る。HAT を使っている間と戻るまでの間は、キー(E X S D)の連続回転は働かない。
	var hat_x := InputActions.joy_axis(&"joy_look_left", &"joy_look_right")
	var hat_y := InputActions.joy_axis(&"joy_look_down", &"joy_look_up")
	if hat_x != 0.0 or hat_y != 0.0:
		_hat_look = true
	if _hat_look:
		if not UiState.accepts_input():
			return                      # JP: メニュー中は視線もそのまま止める(F-16 と同じ)
		var yaw := move_toward(rad_to_deg(camera_rig.rotation.y), -hat_x * HAT_LOOK_MAX_DEG, LOOK_RATE_DEG * delta)
		var pit := move_toward(rad_to_deg(pitch_pivot.rotation.x), hat_y * minf(HAT_LOOK_MAX_DEG, PITCH_LIMIT_DEG), LOOK_RATE_DEG * delta)
		camera_rig.rotation.y = deg_to_rad(yaw)
		pitch_pivot.rotation.x = deg_to_rad(pit)
		if hat_x == 0.0 and hat_y == 0.0 and yaw == 0.0 and pit == 0.0:
			_hat_look = false
		return
	if pan != 0.0:
		camera_rig.rotate_y(pan * deg_to_rad(LOOK_SPEED_DEG) * delta)
	if tilt != 0.0:
		var limit := deg_to_rad(PITCH_LIMIT_DEG)
		pitch_pivot.rotation.x = clampf(
			pitch_pivot.rotation.x + tilt * deg_to_rad(LOOK_SPEED_DEG) * delta, -limit, limit
		)


## ←→ でその場旋回する。
## JP: 本体(CharacterBody3D)ごとローカル Y 軸で回す。_align_to_up でローカル Y は
## 常に「上」に揃っているので、内壁のどこにいても足元を軸に回る。
## カプセル形状はこの回転で変わらないため、コリジョンへの影響はない。
func _process_turn(delta: float) -> void:
	var turn := InputActions.turn_axis()
	if turn != 0.0:
		rotate_object_local(Vector3.UP, turn * deg_to_rad(TURN_SPEED_DEG) * delta)


func _process_walking_movement(delta: float, up: Vector3) -> void:
	velocity += GravityState.get_acceleration(global_position, velocity) * delta

	# JP: 上下と水平を上方向ベクトルで分解する。屋内では up が (0,1,0) なので
	# velocity.y を直接触っていた Phase 2 までと同じ結果になる。
	var vertical := velocity.dot(up)

	# JP: 押している間ずっと上向きに加速する。離せば重力に任せて減速・落下する。
	if InputActions.pressed(&"ascend"):
		vertical = minf(vertical + JUMP_ACCEL * delta, MAX_JUMP_SPEED)

	velocity = _get_forward_velocity() + up * vertical


## 無重力時は加速度だけを与える。
## JP: 入力を離しても速度が残り、そのまま進み続ける(慣性)。
func _process_zero_gravity_movement(delta: float, up: Vector3) -> void:
	var accel_dir := -global_transform.basis.z * _get_forward_input()
	if InputActions.pressed(&"ascend"):
		accel_dir += up
	if InputActions.pressed(&"descend"):
		accel_dir -= up
	if accel_dir.length() == 0.0:
		return
	velocity += accel_dir.normalized() * FLY_ACCEL * delta
	velocity = velocity.limit_length(lerpf(MAX_FLY_SPEED, MAX_FLY_SPEED_HOLD, InputActions.forward_hold_gain()))


## 無重力時、漂って何かに接触したら速度をゼロにする。
## JP: 入力中は壁沿いに進めるよう止めない。止めてしまうと壁際で身動きが取れなくなる。
func _stop_on_collision() -> void:
	if get_slide_collision_count() == 0 or _has_move_input():
		return
	velocity = Vector3.ZERO


## 前後入力から水平速度を求める。向きは変えずに前進・後退する。
## JP: -basis.z は上方向と直交しているので、返る速度は必ず地面に沿った成分になる。
func _get_forward_velocity() -> Vector3:
	var input := _get_forward_input()
	if input == 0.0:
		return Vector3.ZERO
	var gain := InputActions.forward_hold_gain()                 # 押し続けると加速
	var speed := lerpf(WALK_SPEED, WALK_SPEED_HOLD, gain) if input > 0.0 else lerpf(BACK_SPEED, BACK_SPEED_HOLD, gain)
	return -global_transform.basis.z * input * speed


func _get_forward_input() -> float:
	return InputActions.forward_axis()


func _has_move_input() -> bool:
	return (
		_get_forward_input() != 0.0
		or InputActions.pressed(&"ascend")
		or InputActions.pressed(&"descend")
	)
