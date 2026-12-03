extends CanvasLayer
## 屋外シーンの計器表示。
##
## JP: 回転由来の重力変化とコリオリは、絵だけ見ても効いているか分からない。
## 数字で出しておくと操作の手応えとして伝わるし、調整時のデバッグにもそのまま使える
## (元プロジェクトの SPEC.md 8.12)。

## 進行方向をスピンワード/アンチスピンワードと呼ぶ下限の速度(m/s)。これ未満は「停止」。
const HEADING_THRESHOLD := 0.5
## 円周方向と軸方向を区別する内積のしきい値。
const AXIAL_THRESHOLD := 0.7

const TouchControls := preload("res://scripts/android/touch_controls.gd")

const HEAVY_COLOR:= Color(1.0, 0.62, 0.42)
const NORMAL_COLOR := Color(0.92, 0.94, 0.96)
const LIGHT_COLOR := Color(0.58, 0.84, 1.0)

@onready var mode_value: Label = $Panel/Margin/Grid/ModeValue
@onready var speed_value: Label = $Panel/Margin/Grid/SpeedValue
@onready var altitude_value: Label = $Panel/Margin/Grid/AltitudeValue
@onready var gravity_value: Label = $Panel/Margin/Grid/GravityValue
@onready var heading_value: Label = $Panel/Margin/Grid/HeadingValue

## 表示対象。コロニーシーンのルートが乗り換えのたびに差し替える。
var _target: Node3D


func _ready() -> void:
	if OS.has_feature("android"):
		# JP: 左下のままだと、タッチ操作のスロットルの下端と重なる。スロットルの右の、画面の下端へ移す
		# (Android ではメッセージの帯を出さないので、下端が空く。`menu_ui.gd` の `_apply`)。
		# 文字は、画面が小さい(約 15×7cm)ので大きくする(user 指示 2026-12-03)。
		# 大きさは中身に合わせて、右と上へ伸びる(grow_vertical = 0)
		var panel: PanelContainer = $Panel
		var t := Theme.new()
		t.default_font_size = 36
		panel.theme = t
		panel.offset_left = TouchControls.free_bottom_margins().x
		panel.offset_right = panel.offset_left
		panel.offset_bottom = -20.0
		panel.offset_top = panel.offset_bottom


## 表示対象を差し替える。body は global_position / velocity / mode_name() を持つこと。
func track(body: Node3D) -> void:
	_target = body


func _process(_delta: float) -> void:
	if _target == null or not is_instance_valid(_target):
		return
	var pos: Vector3 = _target.global_position
	var vel: Vector3 = _target.velocity

	mode_value.text = _target.mode_name()
	speed_value.text = "%.0f km/h" % (vel.length() * 3.6)
	altitude_value.text = "%.0f m" % ColonyPhysics.altitude_at(pos)
	heading_value.text = _heading_text(pos, vel)

	var g := ColonyPhysics.felt_gravity(pos, vel)
	gravity_value.text = "%.2f G" % g
	gravity_value.modulate = _gravity_color(g)


## 進行方向をコロニーの言葉で言い換える。
## JP: スピンワードかアンチスピンワードかで重力の増減が決まるので、ここが一番効く表示になる。
func _heading_text(pos: Vector3, vel: Vector3) -> String:
	if vel.length() < HEADING_THRESHOLD:
		return "停止"
	var dir := vel.normalized()
	if absf(dir.x) > AXIAL_THRESHOLD:
		return "軸方向"
	var along := dir.dot(ColonyPhysics.spinward_at(pos))
	if along > 0.2:
		return "スピンワード"
	if along < -0.2:
		return "アンチスピンワード"
	return "半径方向"


## 1G から離れるほど色を振る。重いと暖色、軽いと寒色。
func _gravity_color(g: float) -> Color:
	if g >= 1.0:
		return NORMAL_COLOR.lerp(HEAVY_COLOR, clampf((g - 1.0) / 1.0, 0.0, 1.0))
	return NORMAL_COLOR.lerp(LIGHT_COLOR, clampf((1.0 - g) / 1.0, 0.0, 1.0))
