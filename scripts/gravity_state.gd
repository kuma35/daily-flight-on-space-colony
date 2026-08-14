extends Node
## 重力状態を管理する Autoload シングルトン。
## 1st step では開発者向けデバッグ機能として、キー入力で重力モードを切り替える。

signal gravity_changed(gravity_vector: Vector3)

enum GravityMode { NORMAL, LOW, ZERO }

const NORMAL_GRAVITY := Vector3(0, -9.8, 0)
const LOW_GRAVITY := Vector3(0, -2.0, 0)
const ZERO_GRAVITY := Vector3.ZERO

var current_mode: GravityMode = GravityMode.NORMAL
var gravity_vector: Vector3 = NORMAL_GRAVITY


func _unhandled_key_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed:
		return
	match event.physical_keycode:
		KEY_1:
			set_mode(GravityMode.NORMAL)
		KEY_2:
			set_mode(GravityMode.LOW)
		KEY_3:
			set_mode(GravityMode.ZERO)


func set_mode(mode: GravityMode) -> void:
	current_mode = mode
	match mode:
		GravityMode.NORMAL:
			gravity_vector = NORMAL_GRAVITY
		GravityMode.LOW:
			gravity_vector = LOW_GRAVITY
		GravityMode.ZERO:
			gravity_vector = ZERO_GRAVITY
	gravity_changed.emit(gravity_vector)


func is_weightless() -> bool:
	return gravity_vector.length() < 0.01
