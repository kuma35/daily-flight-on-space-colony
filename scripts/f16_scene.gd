extends Node3D
## F-16 の飛行の場面のルート。一人称(操縦席)の視点と HUD で、コロニー内を飛ぶ。
##
## JP: 運動方程式 F16Flight と制御則 F16FCS を物理ステップ(1/60 s)で回し、その状態をカメラと HUD に反映する。
## 操縦桿・ペダルはキーなので、押している間だけ目標へ動かし(STICK_RATE)、離すと中立へ戻す(STICK_RETURN)。
## 機体の外観モデルは作らない(SPEC.md)。カメラは機体の位置・姿勢そのもの。
## 場面の起動: `godot4 --path . res://scenes/f16.tscn`(scene_router への組み込みは、後で決める)。

const Flight = preload("res://scripts/f16_flight.gd")
const FCS = preload("res://scripts/f16_fcs.gd")

## 開始の状態: 軸方向の水平飛行の釣り合い(`f16_flight_check` の軸方向。高度 200 m、V=150 m/s)。
const START_ALTITUDE := 200.0
const START_SPEED := 150.0
const START_ALPHA := 2.19            # 度
const START_TRIM_DH := -2.03         # 度
const START_THRUST := 8960.0         # N

## 操縦桿・ペダルの動き(1 秒あたり。±1 が全開)。
const STICK_RATE := 2.0
const STICK_RETURN := 4.0
const THROTTLE_RATE := 0.4
## 墜落してから最初の状態に戻すまでの秒数。
const RESTART_DELAY := 3.0

@onready var camera: Camera3D = $Camera
@onready var hud = $HudLayer/HudF16
@onready var lighting = $Lighting

var flight                            # F16Flight
var fcs                               # F16FCS
var stick_pitch := 0.0                # +1 = 引く
var stick_roll := 0.0                 # +1 = 右
var pedal := 0.0                      # +1 = 右
var throttle := 0.0
var max_g := 1.0
var _crash_time := 0.0
# 描画の補間用: 直前と現在の物理ステップの位置・姿勢。物理は 1/60 s 固定で、描画の周期とは合わないので、間を補う
var _prev_pos := Vector3.ZERO
var _prev_quat := Quaternion.IDENTITY


func _enter_tree() -> void:
	GravityState.set_source(GravityState.Source.COLONY)


func _exit_tree() -> void:
	GravityState.set_source(GravityState.Source.FIXED)


func _ready() -> void:
	hud.vertical_fov_deg = camera.fov   # HUD の画角は、カメラの視野角(縦)と同じでないと、FPM とピッチスケールが景色からずれる
	reset_to_start()
	lighting.follow(camera)


## Esc でマウスを解放し、クリックで取り直す(メニューのボタンを押すため)。メニューが開いている間は取り直さない。
## JP: 部屋・屋外では、これをプレイヤー・ビークルのコントローラが持つ。飛行の場面には無いので、ここで受ける。
func _unhandled_input(event: InputEvent) -> void:
	if not UiState.accepts_input():
		return
	if event.is_action_pressed(&"menu_escape"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event is InputEventMouseButton and event.pressed:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


## 開始の状態に戻す(メニューの「初期位置に戻す」からも呼ばれる)。
func reset_to_start() -> void:
	flight = Flight.new(ColonyPhysics)
	# JP: 迎角の表づくり(約 0.2 s)は最初の 1 回だけ。作り直すと、再開のたびに止まる
	if fcs == null:
		fcs = FCS.new()
	fcs.reset()
	fcs.prepare(flight)
	var pos: Vector3 = ColonyPhysics.surface_position(0.0, 0.0, START_ALTITUDE)
	var up: Vector3 = ColonyPhysics.up_at(pos)
	var fwd := Vector3(1.0, 0.0, 0.0)
	var right := fwd.cross(up).normalized()
	flight.pos = pos
	flight.vel = fwd * START_SPEED
	flight.basis = Basis(right, deg_to_rad(START_ALPHA)) * Basis(right, up, -fwd)
	flight.thrust = START_THRUST
	flight.pitch_trim_dh = START_TRIM_DH
	throttle = _throttle_for_thrust(START_THRUST)
	flight.throttle = throttle
	stick_pitch = 0.0
	stick_roll = 0.0
	pedal = 0.0
	max_g = 1.0
	_crash_time = 0.0
	_prev_pos = flight.pos
	_prev_quat = flight.basis.get_rotation_quaternion()
	_update_view()


func _physics_process(delta: float) -> void:
	# JP: メニューを開いている間は、飛行を止める(一時停止)。開いたまま墜落したり、再開の秒読みが進んだりしない
	if not UiState.accepts_input():
		return
	_prev_pos = flight.pos
	_prev_quat = flight.basis.get_rotation_quaternion()
	if flight.crashed:
		_crash_time += delta
		if _crash_time >= RESTART_DELAY:
			reset_to_start()
		return
	stick_pitch = _approach(stick_pitch, _axis(&"stick_push", &"stick_pull"), delta)
	stick_roll = _approach(stick_roll, _axis(&"stick_left", &"stick_right"), delta)
	pedal = _approach(pedal, _axis(&"pedal_left", &"pedal_right"), delta)
	throttle = clampf(throttle + _axis(&"throttle_down", &"throttle_up") * THROTTLE_RATE * delta, 0.0, 1.0)
	flight.throttle = throttle
	fcs.update(flight, stick_pitch, stick_roll, pedal, delta)
	flight.step(delta)
	if flight.crashed and flight.crash_reason == "ground":
		_rest_on_ground()


func _process(_delta: float) -> void:
	_update_view()


## 墜落した位置を、地面の少し上へ戻す(そのままだと、地面の下から見ることになる)。
func _rest_on_ground() -> void:
	var radial: Vector3 = ColonyPhysics.radial_at(flight.pos)
	if radial.length() > 1.0 and ColonyPhysics.altitude_at(flight.pos) < 0.5:
		var r := radial.normalized() * (ColonyPhysics.RADIUS - 0.5)
		flight.pos = Vector3(flight.pos.x, r.y, r.z)


## カメラと HUD を、機体の状態に合わせる。
## JP: カメラは、直前と現在の物理ステップの間を補う(150 m/s では 1 ステップで 2.5 m 進み、描画の周期と合わないと、ガクつく)。
func _update_view() -> void:
	var t := clampf(Engine.get_physics_interpolation_fraction(), 0.0, 1.0)
	var q: Quaternion = _prev_quat.slerp(flight.basis.get_rotation_quaternion(), t)
	camera.global_transform = Transform3D(Basis(q), _prev_pos.lerp(flight.pos, t))
	var d: Dictionary = flight.flight_data()
	var g: float = fcs.measured_load(flight, d)
	max_g = maxf(max_g, g)
	hud.airspeed = d["speed"]
	hud.radar_altitude = d["altitude"]
	hud.heading_deg = heading_deg()
	hud.pitch_deg = d["pitch_deg"]
	hud.roll_deg = d["roll_deg"]
	hud.fpm_offset_deg = _fpm_offset()
	hud.g_load = g
	hud.max_g = max_g
	hud.mach = d["mach"]
	hud.mode_text = "CRASH" if flight.crashed else "NAV"      # 理由は flight.crash_reason


## 機首の方位(度、0〜360)。0° = 軸方向(+X)、90° = その右(局所の水平面で、軸方向から上を見て右へ回る向き)。
func heading_deg() -> float:
	var up: Vector3 = ColonyPhysics.up_at(flight.pos)
	var axial := Vector3(1.0, 0.0, 0.0)
	var right := axial.cross(up).normalized()
	var fwd: Vector3 = flight.to_world(Vector3.RIGHT, flight.basis)
	return fposmod(rad_to_deg(atan2(fwd.dot(right), fwd.dot(axial))), 360.0)


## 速度ベクトルの、機首(ボアサイト)からのずれ(度。x = 右、y = 上)。HUD の FPM の位置になる。
func _fpm_offset() -> Vector2:
	var vc: Vector3 = flight.basis.inverse() * flight.vel      # カメラの座標: x = 右、y = 上、z = 後ろ
	if vc.length() < 1.0:
		return Vector2.ZERO
	return Vector2(rad_to_deg(atan2(vc.x, -vc.z)), rad_to_deg(atan2(vc.y, -vc.z)))


func _axis(negative: StringName, positive: StringName) -> float:
	return float(InputActions.pressed(positive)) - float(InputActions.pressed(negative))


func _approach(value: float, target: float, delta: float) -> float:
	var rate := STICK_RATE if target != 0.0 else STICK_RETURN
	return move_toward(value, target, rate * delta)


## 推力(N)になるスロットルの位置を、二分探索で求める。
func _throttle_for_thrust(thrust: float) -> float:
	var lo := 0.0
	var hi := 1.0
	for k in 30:
		var mid := 0.5 * (lo + hi)
		flight.throttle = mid
		if flight.thrust_target(flight.pos) < thrust:
			lo = mid
		else:
			hi = mid
	return 0.5 * (lo + hi)
