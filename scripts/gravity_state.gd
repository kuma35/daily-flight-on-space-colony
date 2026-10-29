extends Node
## Gravity source for the current scene.
##
## JP: 重力を「問い合わせ形式」で提供する Autoload シングルトン。
##
## 屋内(FIXED)は Phase 1 からのデバッグ機能そのままで、キー入力で重力ベクトルを切り替える。
## 屋外(COLONY)は場所ごとに重力の向きも強さも変わるので、定数では表せない。
## そこで利用側は gravity_vector を直接見るのではなく get_acceleration() / get_up() を
## 呼ぶようにし、屋内・屋外で同じコントローラが使えるようにしている(元プロジェクトの SPEC.md 8.5)。

signal gravity_changed(gravity_vector: Vector3)

## 重力の供給元。
## JP: FIXED は一定の重力ベクトル、COLONY は ColonyPhysics の回転由来の計算。
enum Source { FIXED, COLONY }

enum GravityMode { NORMAL, LOW, ZERO }

const NORMAL_GRAVITY := Vector3(0, -9.8, 0)
const LOW_GRAVITY := Vector3(0, -2.0, 0)
const ZERO_GRAVITY := Vector3.ZERO

var source: Source = Source.FIXED
var current_mode: GravityMode = GravityMode.NORMAL
var gravity_vector: Vector3 = NORMAL_GRAVITY


func _unhandled_input(event: InputEvent) -> void:
	# JP: 重力切替は屋内のデバッグ機能。屋外では回転が重力を決めるので受け付けない。
	if source != Source.FIXED or not UiState.accepts_input():
		return
	if event.is_action_pressed(&"gravity_normal"):
		set_mode(GravityMode.NORMAL)
	elif event.is_action_pressed(&"gravity_low"):
		set_mode(GravityMode.LOW)
	elif event.is_action_pressed(&"gravity_zero"):
		set_mode(GravityMode.ZERO)


## 重力の供給元を切り替える。シーン遷移時に呼ぶ。
func set_source(new_source: Source) -> void:
	source = new_source
	if source == Source.FIXED:
		set_mode(current_mode)
	else:
		gravity_changed.emit(Vector3.ZERO)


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


## その場所・その速度で受ける加速度(m/s^2)。
## JP: COLONY では遠心力とコリオリ力の合計になるので、速度によっても変わる。
func get_acceleration(pos: Vector3, vel: Vector3) -> Vector3:
	if source == Source.COLONY:
		return ColonyPhysics.acceleration_at(pos, vel)
	return gravity_vector


## その場所での「上」。CharacterBody3D の up_direction に渡す。
func get_up(pos: Vector3) -> Vector3:
	if source == Source.COLONY:
		return ColonyPhysics.up_at(pos)
	if gravity_vector.length_squared() < 0.0001:
		return Vector3.UP
	return -gravity_vector.normalized()


## 浮遊(慣性)移動に切り替えるべきか。
## JP: COLONY では重力がゼロになるのは中心軸のごく近傍だけなので、遠心力の強さで判定する。
func is_weightless() -> bool:
	return get_acceleration(Vector3.ZERO, Vector3.ZERO).length() < 0.01


## 指定位置が実質無重力か。屋外で中心軸付近にいるときに真になる。
func is_weightless_at(pos: Vector3) -> bool:
	if source == Source.COLONY:
		return ColonyPhysics.static_gravity_at(pos).length() < 0.05
	return is_weightless()
