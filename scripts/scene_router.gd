extends Node
## 屋内と屋外のシーンを行き来する Autoload シングルトン。
##
## JP: 部屋(main.tscn)とコロニー内部(colony.tscn)は別シーンで、ドアで切り替える
## (元プロジェクトの SPEC.md 8.13)。TimeState / GravityState / ColonyPhysics は Autoload なので、
## 時刻はシーンをまたいで保たれる。
##
## 暗転用の CanvasLayer は自分で持つ。Autoload なのでシーンが入れ替わっても消えない。

signal travelled(scene_path: String)

const INDOOR_SCENE := "res://scenes/main.tscn"
const OUTDOOR_SCENE := "res://scenes/colony.tscn"
const F16_SCENE := "res://scenes/f16.tscn"

## 暗転にかける秒数(片道)。
const FADE_TIME := 0.35

## 屋外へ出る位置。部屋の真上の空中。
## JP: 出口は描画せず `E` の切り替えだけにしたので、外へ出た瞬間から
## **ビークルに乗って部屋の上空に浮いている**状態で始める。
## 高度はコロニーの広がりが見えて、なお家が見分けられるあたりに取った。
const OUTDOOR_SPAWN_ANGLE := 0.0
const OUTDOOR_SPAWN_AXIAL := 0.0
const OUTDOOR_SPAWN_ALTITUDE := 120.0
## 屋内へ入る位置。部屋の中央寄り。
const INDOOR_SPAWN := Vector3(0.0, 0.0, 3.0)

var _fade: ColorRect
var busy := false


func _ready() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 128
	add_child(layer)

	_fade = ColorRect.new()
	_fade.color = Color(0, 0, 0, 0)
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	_fade.visible = false
	layer.add_child(_fade)


## 屋外へ出る。部屋の上空に、ビークルに乗った状態で現れる。
func go_outdoor() -> void:
	_travel(OUTDOOR_SCENE, _spawn_outdoor)


## 屋内へ入る。部屋の中に立つ。
func go_indoor() -> void:
	_travel(INDOOR_SCENE, _spawn_indoor)


## F-16 に乗る。飛行の場面は、自分で出発の状態を作る(f16_scene.gd の reset_to_start)ので、出現の処理は無い。
func go_f16() -> void:
	_travel(F16_SCENE, func(_scene: Node) -> void: pass)


func _spawn_outdoor(scene: Node) -> void:
	scene.spawn_in_vehicle(ColonyPhysics.surface_transform(
		OUTDOOR_SPAWN_ANGLE, OUTDOOR_SPAWN_AXIAL, OUTDOOR_SPAWN_ALTITUDE
	))


func _spawn_indoor(scene: Node) -> void:
	var player := scene.get_node_or_null("Player")
	if player == null:
		return
	player.global_transform = Transform3D(Basis.IDENTITY, INDOOR_SPAWN)
	player.velocity = Vector3.ZERO


## シーンを差し替え、読み込み後に on_ready を呼ぶ。
## JP: 出現のさせ方はシーンごとに違う(屋外はビークルごと空中、屋内はロボットが床に立つ)ので、
## ルーター側は「差し替えて暗転を戻す」ことだけを受け持つ。
func _travel(path: String, on_ready: Callable) -> void:
	if busy:
		return
	busy = true
	await _fade_to(1.0)

	get_tree().change_scene_to_file(path)
	# JP: change_scene_to_file は遅延実行なので、current_scene が入れ替わるまで待つ。
	await get_tree().process_frame
	await get_tree().process_frame

	var scene := get_tree().current_scene
	if scene != null:
		on_ready.call(scene)

	travelled.emit(path)
	await _fade_to(0.0)
	busy = false


func _fade_to(alpha: float) -> void:
	_fade.visible = true
	var tween := create_tween()
	tween.tween_property(_fade, "color:a", alpha, FADE_TIME)
	await tween.finished
	_fade.visible = alpha > 0.0
