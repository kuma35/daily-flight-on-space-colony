extends CharacterBody3D
## コロニー内を移動するビークル。
##
## JP: 地上では車輪で走り、空中ではドローンのように飛ぶ二態(元プロジェクトの SPEC.md 8.10)。
## 操作系はロボットと揃えてある(↑↓ で前後、←→ で旋回、マウスは見回し専用)。
##
## Godot の VehicleBody3D は Y-up 前提が強く、向きの変わる重力に載せにくいので使わない。
## CharacterBody3D で速度を自前で積分し、地面との接触は
## ColonyPhysics.constrain_to_shell() に任せる。

signal mode_changed(mode: Mode)

enum Mode { GROUND, DRONE }

## 走行時の最高速度(m/s)。30 m/s = 108 km/h。
const GROUND_SPEED := 30.0
## 走行時の後退速度(m/s)。
const GROUND_BACK_SPEED := 12.0
## 前後のキーを押し続けたときの上限(m/s。`InputActions.forward_hold_gain` で、通常の値からここまで上がる。user 指示 2026-12-03)。
const GROUND_SPEED_HOLD := 60.0
const GROUND_BACK_SPEED_HOLD := 24.0
## 走行時の加速・減速(m/s^2)。
const GROUND_ACCEL := 14.0
## 走行時の旋回の速さ(度/秒)。
const GROUND_TURN_DEG := 70.0

## 飛行時の推力(m/s^2)。抗力とのつり合いで最高速度が決まる。
const DRONE_THRUST := 20.0
## 前後のキーを押し続けたときの推力(m/s^2。`InputActions.forward_hold_gain` で、通常の推力からここまで上がる。前は Shift のブースト)。
const DRONE_BOOST_THRUST := 37.5
## 飛行時の抗力係数(1/s)。最高速度 = 推力 / 抗力係数。
## JP: 20/0.25 = 80 m/s、押し続けると 37.5/0.25 = 150 m/s になる。
const DRONE_DRAG := 0.25
## 上昇・下降の加速度(m/s^2)。
const DRONE_LIFT_ACCEL := 12.0
## 飛行時の旋回の速さ(度/秒)。
const DRONE_TURN_DEG := 60.0
## この高度を超えたら着陸扱いをやめる(m)。
const LANDED_ALTITUDE := 0.2

## ジョイスティックの HAT で首を振れる左右・上下の限界(度)と、視線が動く速さ(度/秒)。F-16(f16_scene.gd)と同じ。ただし上下は、3 人称カメラ(SpringArm)が地面に潜らないよう PITCH_LIMIT_DEG まで。
const HAT_LOOK_MAX_DEG := 90.0
const LOOK_RATE_DEG := 400.0
const MOUSE_SENSITIVITY := 0.003
const PITCH_LIMIT_DEG := 80.0
## キーボードでの視点操作の速さ(度/秒)。X=見下ろす E=仰ぎ見る、S/D でパン、C で正面に戻す。
const LOOK_SPEED_DEG := 90.0

@onready var camera_rig: Node3D = $CameraRig
@onready var pitch_pivot: Node3D = $CameraRig/PitchPivot
@onready var chase_camera: Camera3D = $CameraRig/PitchPivot/SpringArm3D/ChaseCamera
## 操縦席(一人称)のカメラ。キャノピーの内側に置いてある。
## JP: 箱の内側からは背面カリングでキャノピーが抜けるので、視界は塞がらない。
@onready var cockpit_camera: Camera3D = $CameraRig/PitchPivot/CockpitCamera
@onready var body: Node3D = $Body
@onready var rotors: Node3D = $Body/Rotors

var mode: Mode = Mode.GROUND
var on_ground := false
var _hat_look := false    # HAT で見回し中(中立に戻って正面に着くまで true)
## 操縦されているか。ロボットに乗り換えている間は false になり、その場に停まる。
var active := false
## 一人称(操縦席)から見ているか。ロボット側と同じく `V` で切り替える。
var is_first_person := false

## ローターの回転角(見た目のみ)。
var _rotor_spin := 0.0


func _ready() -> void:
	set_active(false)
	add_to_group(&"touch_look")             # Android のタッチ操作が、操縦の対象を探す・見回しを渡す(touch_controls.gd)


## 操縦の対象にするかどうか。
## JP: 非アクティブのときは入力も物理も止め、その場に置いたままにする(元プロジェクトの SPEC.md 8.11)。
func set_active(value: bool) -> void:
	active = value
	set_physics_process(value)
	set_process(value)
	set_process_unhandled_input(value)
	if value:
		_apply_camera()
	else:
		chase_camera.current = false
		cockpit_camera.current = false
		# JP: 降りたあとは外から眺めることになるので、隠していた車体を戻す。
		body.visible = true
		velocity = Vector3.ZERO


## HUD に出す移動モード名。
func mode_name() -> String:
	return "飛行" if mode == Mode.DRONE else "走行"


## 乗り換えてよいか。空中で降りると落下してしまうので接地時に限る。
## JP: 飛行モードのまま着地している場合も許し、降りるときに走行モードへ戻す。
## 走行 ⇔ 飛行の切り替えをしてから乗り換えさせるのは手間なだけなので。
func can_dismount() -> bool:
	return on_ground and ColonyPhysics.clearance_at(global_position) < LANDED_ALTITUDE


## 降りられる状態に整える。
func settle() -> void:
	if mode == Mode.DRONE:
		toggle_mode()
	velocity = Vector3.ZERO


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
		camera_rig.rotate_y(-event.screen_relative.x * MOUSE_SENSITIVITY)
		pitch_pivot.rotate_x(-event.screen_relative.y * MOUSE_SENSITIVITY)
		var limit := deg_to_rad(PITCH_LIMIT_DEG)
		pitch_pivot.rotation.x = clampf(pitch_pivot.rotation.x, -limit, limit)
	elif UiState.accepts_input() and event.is_action_pressed(&"toggle_flight_mode"):
		toggle_mode()
	elif UiState.accepts_input() and event.is_action_pressed(&"toggle_view"):
		toggle_view()
	elif UiState.accepts_input() and event.is_action_pressed(&"center_view"):
		center_view()
	elif UiState.accepts_input() and event.is_action_pressed(&"menu_escape"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event is InputEventMouseButton and event.pressed and UiState.accepts_input() and event.button_index != MOUSE_BUTTON_WHEEL_UP and event.button_index != MOUSE_BUTTON_WHEEL_DOWN:
		# JP: メニューを開いている間は再キャプチャしない。ボタンが押せなくなるため。
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


## 三人称(追従)⇔ 一人称(操縦席)を切り替える。
## JP: ロボット側と同じ `V`。屋外の操作一覧に載せてあるのにビークルだけ未実装だった。
func toggle_view() -> void:
	is_first_person = not is_first_person
	_apply_camera()


## 現在の視点に合わせて有効なカメラを選ぶ。
func _apply_camera() -> void:
	cockpit_camera.current = is_first_person
	chase_camera.current = not is_first_person
	# JP: 一人称のあいだは車体を丸ごと消す。キャノピーやローターが視界に入って
	# 邪魔になるため(元プロジェクトの SPEC.md 8.23)。当たり判定とカメラは Body の外なので影響しない。
	body.visible = not is_first_person


## 視点を正面に戻す。
func center_view() -> void:
	camera_rig.rotation.y = 0.0
	pitch_pivot.rotation.x = 0.0


## X/E でチルト(X=見下ろす / E=仰ぎ見る)、S/D でパン(首を振る)。
## JP: 機体は一切動かさない。カメラリグを回すだけなので、進む向きは正面のまま変わらない。
## コロニーは頭上にも地面が続くので、飛びながら仰ぎ見られると効く。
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


func toggle_mode() -> void:
	mode = Mode.GROUND if mode == Mode.DRONE else Mode.DRONE
	mode_changed.emit(mode)


func _process(delta: float) -> void:
	# JP: ローターは飛行中だけ回す。見た目だけの処理で挙動には関わらない。
	var target_speed := 22.0 if mode == Mode.DRONE else 0.0
	_rotor_spin = fmod(_rotor_spin + target_speed * delta, TAU)
	rotors.rotation.y = _rotor_spin


func _physics_process(delta: float) -> void:
	var up := GravityState.get_up(global_position)
	up_direction = up
	ColonyPhysics.align_to_up(self, up)
	_process_look(delta)
	if TimeState.hold:
		return                                   # P でその場に静止(速度・重力を無視。見回しは効く。速度は保持したまま)

	if mode == Mode.DRONE:
		_process_drone(delta, up)
	else:
		_process_ground(delta, up)

	move_and_slide()

	if GravityState.source == GravityState.Source.COLONY:
		# JP: 河(採光窓セクタ)も走れる(2026-11-22 ユーザー指示。岸への押し戻しは廃止)。
		on_ground = ColonyPhysics.constrain_to_shell(self) or is_on_floor()
	else:
		on_ground = is_on_floor()


# --- 走行 -----------------------------------------------------------------

func _process_ground(delta: float, up: Vector3) -> void:
	_turn(delta, GROUND_TURN_DEG)
	velocity += GravityState.get_acceleration(global_position, velocity) * delta

	var vertical := velocity.dot(up)
	var forward := -global_transform.basis.z
	var along := velocity.dot(forward)
	var input := _forward_input()

	# JP: 車輪なので横滑りはしない。速度は常に正面方向へ揃える。
	var target := 0.0
	var gain := InputActions.forward_hold_gain()                 # 押し続けると加速
	if input > 0.0:
		target = lerpf(GROUND_SPEED, GROUND_SPEED_HOLD, gain) * input                  # JP: ジョイスティックは倒した量に比例(キーは ±1)
	elif input < 0.0:
		target = lerpf(GROUND_BACK_SPEED, GROUND_BACK_SPEED_HOLD, gain) * input
	along = move_toward(along, target, GROUND_ACCEL * delta)

	velocity = forward * along + up * vertical


# --- 飛行 -----------------------------------------------------------------

## ドローン飛行。
## JP: ホバリングは自動で、遠心力ぶんの推力を常に出している。
## **コリオリは打ち消さない。** 上昇するとスピンワードへ流され、円周を高速で回ると
## 重さが変わる。これを体感させるのが Phase 3 の狙いなので、自動補正は入れない(元プロジェクトの SPEC.md 8.10)。
func _process_drone(delta: float, up: Vector3) -> void:
	_turn(delta, DRONE_TURN_DEG)

	# JP: 見かけの加速度のうち、遠心力ぶんだけをホバリング推力で相殺する。残るのはコリオリ。
	var residual := (
		GravityState.get_acceleration(global_position, velocity)
		- ColonyPhysics.static_gravity_at(global_position)
	)
	velocity += residual * delta

	var thrust := lerpf(DRONE_THRUST, DRONE_BOOST_THRUST, InputActions.forward_hold_gain())     # 押し続けると加速
	var input := _forward_input()
	if input != 0.0:
		velocity += -global_transform.basis.z * input * thrust * delta

	var lift := 0.0
	if InputActions.pressed(&"ascend"):
		lift += 1.0
	if InputActions.pressed(&"descend"):
		lift -= 1.0
	if lift != 0.0:
		velocity += up * lift * DRONE_LIFT_ACCEL * delta

	# JP: 空気抗力。入力を離せば止まるが、コリオリは持続的な力なので終端速度ぶんの
	# 横流れは残る(10 m/s 上昇なら 1.14 / 0.25 = 4.6 m/s)。
	velocity -= velocity * DRONE_DRAG * delta

	# JP: 中心軸より内側へは行けない。
	if ColonyPhysics.radius_at(global_position) < 1.0 and velocity.dot(up) > 0.0:
		velocity -= up * velocity.dot(up)


# --- 共通 -----------------------------------------------------------------

func _turn(delta: float, speed_deg: float) -> void:
	var turn := InputActions.turn_axis()
	if turn != 0.0:
		rotate_object_local(Vector3.UP, turn * deg_to_rad(speed_deg) * delta)


func _forward_input() -> float:
	return InputActions.forward_axis()
