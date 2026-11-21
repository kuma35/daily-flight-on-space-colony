extends Node3D
## 屋外(コロニー内部)シーンのルート。
##
## JP: このシーンでは重力が回転由来になることを宣言し、ロボットとビークルの
## 乗り換えを取り持つ(元プロジェクトの SPEC.md 8.11)。シーン側が自分で重力ソースを名乗ることで、
## colony.tscn を単体で起動しても正しい重力で動く(開発中の確認に効く)。

## 降りたときにビークルの横へ立たせる距離(m)。
const DISMOUNT_OFFSET := 2.6

@onready var player: CharacterBody3D = $Player
@onready var vehicle: CharacterBody3D = $Vehicle
@onready var hud = $ColonyHUD
@onready var guide = $GuideUI
@onready var lighting = $Lighting
@onready var props = $ColonyProps

const HomePickerScript = preload("res://scripts/home_picker.gd")
const CourseMakerScript = preload("res://scripts/course_maker.gd")

var riding := false
## ホームの選択モード(メニューの「ホームを選ぶ」。`home_picker.gd`)。
var home_picker: Node
## コース作成モード(メニューの「コースを作る」。`course_maker.gd`)。
var course_maker: Node


func _enter_tree() -> void:
	GravityState.set_source(GravityState.Source.COLONY)


func _exit_tree() -> void:
	# JP: 屋内へ戻るときに固定重力へ戻す。
	GravityState.set_source(GravityState.Source.FIXED)


func _ready() -> void:
	_snap_to_shell(vehicle)
	_snap_to_shell(player)
	_set_riding(false)
	home_picker = HomePickerScript.new()
	home_picker.name = "HomePicker"
	add_child(home_picker)
	home_picker.setup(props, guide)
	course_maker = CourseMakerScript.new()
	course_maker.name = "CourseMaker"
	add_child(course_maker)
	course_maker.setup(guide, func() -> Node: return vehicle if riding else player)


## 今の位置・向き・乗り物の状態を控える(ホームの選択で屋内へ入る前。取消で、この位置へ戻る。`restore_pose`)。
func capture_pose() -> Dictionary:
	return {
		"riding": riding,
		"vehicle": vehicle.global_transform, "player": player.global_transform,
		"drone": vehicle.mode == vehicle.Mode.DRONE,
		"vehicle_look": [vehicle.camera_rig.rotation.y, vehicle.pitch_pivot.rotation.x],
		"player_look": [player.camera_rig.rotation.y, player.pitch_pivot.rotation.x],
	}


## `capture_pose` の状態へ戻す。
func restore_pose(pose: Dictionary) -> void:
	if pose.is_empty():
		return
	vehicle.global_transform = pose.vehicle
	vehicle.velocity = Vector3.ZERO
	if (vehicle.mode == vehicle.Mode.DRONE) != bool(pose.drone):
		vehicle.toggle_mode()
	player.global_transform = pose.player
	player.velocity = Vector3.ZERO
	player.remove_meta(&"_shell_prev_pos")
	vehicle.camera_rig.rotation.y = pose.vehicle_look[0]
	vehicle.pitch_pivot.rotation.x = pose.vehicle_look[1]
	player.camera_rig.rotation.y = pose.player_look[0]
	player.pitch_pivot.rotation.x = pose.player_look[1]
	_set_riding(bool(pose.riding))


## メニューの「ホームを選ぶ」: 選択モードを入れる・終える。
func toggle_home_select() -> void:
	course_maker.set_active(false)
	home_picker.toggle()


## メニューの「建物の表示・非表示を選ぶ」: 表示/非表示の選択モードを入れる・終える。
func toggle_hide_select() -> void:
	course_maker.set_active(false)
	home_picker.toggle(HomePickerScript.Mode.HIDE)


## メニューの「LOD2 の衝突判定を分割」: LOD2 の建物の衝突判定を、複数の箱に分ける選択モードを入れる・終える。
func toggle_collider_select() -> void:
	course_maker.set_active(false)
	home_picker.toggle(HomePickerScript.Mode.COLLIDER)


## メニューの「分割した衝突判定を全て元に戻す」(確認のため、5 秒以内に 2 回押す)。
func reset_colliders() -> void:
	var n: int = props.split_count()
	if n == 0:
		guide.show_line("衝突判定を分割した建物は無い。")
		return
	var now := Time.get_ticks_msec()
	if now - _collider_clear_armed_at > 5000:
		_collider_clear_armed_at = now
		guide.show_line("衝突判定を分割した建物 %d 棟を、全て元の 1 つの箱に戻す。5 秒以内にもう一度押すと実行。" % n)
		return
	_collider_clear_armed_at = -100000
	var done: int = props.reset_all_splits()
	guide.show_line("衝突判定を、%d 棟分、元の 1 つの箱に戻した。" % done if done >= 0 else "記録(lod2_colliders.cfg)を書けなかったので、戻さなかった。")


var _collider_clear_armed_at := -100000


## メニューの「コースを作る」: コース作成モードを入れる・終える(ほかの選択モードは終える)。
func toggle_course_make() -> void:
	home_picker.set_active(false)
	course_maker.toggle()


## メニューの「コースを全て消す」: いまいるセクタのコースを消す(確認のため、5 秒以内に 2 回押す)。
func reset_course() -> void:
	course_maker.request_clear()


## メニューの「非表示の建物を全て再表示」。
func reset_hidden() -> void:
	var n: int = props.show_all_hidden()
	if n < 0:
		guide.show_line("非表示の記録(hidden_buildings.cfg)を書けなかったので、戻さなかった。")
	else:
		guide.show_line("非表示の建物 %d 棟を、全て表示に戻した。" % n if n > 0 else "非表示の建物は無い。")


## メニューの「ホームを起動時の設定に戻す」。
func reset_home() -> void:
	home_picker.set_active(false)
	if SceneRouter.reset_home_to_startup():
		guide.show_line("ホームを、起動時の設定に戻した。")
	else:
		guide.show_line("ホームの設定(home.cfg)を書けなかった。")


func _unhandled_input(event: InputEvent) -> void:
	if not UiState.accepts_input():
		return
	if event.is_action_pressed(&"swap_vehicle"):
		_toggle_ride()
	elif event.is_action_pressed(&"board_f16"):
		board_f16()
	elif event.is_action_pressed(&"enter_exit"):
		# JP: 部屋の出口は描画しない方針なので、場所を問わず O だけで切り替える。
		if not SceneRouter.busy:
			SceneRouter.go_indoor()


## F-16 に乗る(B キー・メニューの機体選択)。
## JP: ロボット・ビークルのいた場所の上空から、F-16 で始める(絶対高度 2000 ft。地形・建物と干渉しない高さ)。
func board_f16() -> void:
	if SceneRouter.busy:
		return
	var body: CharacterBody3D = vehicle if riding else player
	SceneRouter.go_f16_from(body.global_position, -body.global_transform.basis.z)


## ビークルに乗る・降りる(メニューの機体選択)。すでにその状態なら何もしない。降りる・乗る条件は G(`_toggle_ride`)と同じ。
func request_riding(value: bool) -> void:
	if riding != value:
		_toggle_ride()


## 屋外へ出たときの状態を作る。部屋の上空に、ビークルに乗って浮いた状態で現れる。
## JP: 出口を描かない代わりに、外へ出た瞬間から探検を始められるようにする(元プロジェクトの SPEC.md 8.13)。
func spawn_in_vehicle(spawn: Transform3D) -> void:
	vehicle.global_transform = spawn
	vehicle.velocity = Vector3.ZERO
	if vehicle.mode != vehicle.Mode.DRONE:
		vehicle.toggle_mode()
	_set_riding(true)


## ロボットが、指定の位置に立った状態にする(開発用の開始位置。ビークルは、その横の地面に置く)。
func spawn_robot(transform: Transform3D) -> void:
	player.global_transform = transform
	player.velocity = Vector3.ZERO
	var side := transform.basis.x.normalized()
	var vpos := transform.origin + side * 4.0
	var angle := ColonyPhysics.angle_deg_at(vpos)
	vehicle.global_transform = ColonyPhysics.surface_transform(angle, vpos.x, ColonyPhysics.ground_height_at(vpos))
	vehicle.velocity = Vector3.ZERO
	if vehicle.mode != vehicle.Mode.GROUND:
		vehicle.toggle_mode()
	_set_riding(false)
	player.center_view()


func _toggle_ride() -> void:
	# JP: 降りる・乗るに、場所の制限は無い(ユーザー指示 2026-11-21。ロボットなので、空中に放り出されても問題ない。
	# 遠くにいても、ビークルのいる所で乗れる)。以前は、空中では降りられず(can_dismount)、200 m より遠いと乗れなかった。
	if riding:
		var airborne: bool = not vehicle.can_dismount()
		if not airborne:
			vehicle.settle()                       # 空中では、ビークルは飛行のまま空中で待つ(走行にすると、止まったまま浮く)
		_place_player_beside_vehicle(airborne)
		_set_riding(false)
	else:
		_set_riding(true)


func _set_riding(value: bool) -> void:
	riding = value
	player.set_active(not value)
	vehicle.set_active(value)
	var body: CharacterBody3D = vehicle if value else player
	hud.track(body)
	# JP: 太陽の向きは機体の位置での「上」を基準に組み立てるので、追従先も差し替える。
	lighting.follow(body)


## 初期位置に戻す(メニューの「初期位置に戻す」から呼ばれる)。
## JP: 屋外の初期位置は「部屋の上空にビークルで浮いている」状態(元プロジェクトの SPEC.md 8.13)。
## ロボットで降りていた場合もビークルに乗り直す。
func reset_to_start() -> void:
	spawn_in_vehicle(SceneRouter.outdoor_spawn_transform())
	vehicle.center_view()
	guide.show_line("出発地点に戻ってきた。")


## 内壁の上にきちんと載せ直す。
## JP: シーンに手で書いた座標は半径がぴったり 3000 にならない。ビークルは操縦していない間
## 物理を止めているので、そのずれが直らないまま残る。開始時に一度だけ整えておく。
func _snap_to_shell(body: CharacterBody3D) -> void:
	var pos := body.global_position
	# JP: 地形があれば、その場所の地面の高さの上に載せる(地形の中に埋まらない)。
	body.global_transform = ColonyPhysics.surface_transform(
		ColonyPhysics.angle_deg_at(pos), pos.x, ColonyPhysics.ground_height_at(pos)
	)


## 降りた位置をビークルの真横にする。
## JP: 同じ座標に出すとロボットが車体に埋まるので、内壁に沿った横方向へずらす。
func _place_player_beside_vehicle(airborne := false) -> void:
	var side := vehicle.global_transform.basis.x.normalized()
	var pos := vehicle.global_position + side * DISMOUNT_OFFSET
	if airborne:
		# JP: 空中で降りたロボットは、ビークルの横の空中に出て、落ちる(ユーザー指示 2026-11-21)
		player.global_position = pos
		player.remove_meta(&"_shell_prev_pos")
		player.velocity = Vector3.ZERO
		return
	var h := ColonyPhysics.ground_height_at(pos)
	# JP: 横が建物の壁なら、屋根の上(最大数十 m 上)へ飛ばさず、ビークルのいる場所に降りる
	if h > ColonyPhysics.ground_height_at(vehicle.global_position) + 3.0:
		pos = vehicle.global_position
		h = ColonyPhysics.ground_height_at(pos)
	player.global_position = ColonyPhysics.surface_position(ColonyPhysics.angle_deg_at(pos), pos.x, h)
	# JP: 前に歩いていた位置の記録を捨てる(置いた位置を、崖への一歩と誤判定して引き戻さないため)
	player.remove_meta(&"_shell_prev_pos")
	player.velocity = Vector3.ZERO
