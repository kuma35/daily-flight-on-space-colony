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
const GameRange = preload("res://scripts/game_range.gd")
const HudF16Scene = preload("res://scenes/hud_f16.tscn")
const Flight = preload("res://scripts/f16_flight.gd")
const FCS = preload("res://scripts/f16_fcs.gd")
const TouchControlsScript = preload("res://scripts/android/touch_controls.gd")
## 屋外の射撃練習のバルーンの、出発(遊び場を作り直したとき)の高さからの高さ(m)。地面の 40 m より下には置かない(`game_range.gd`)。
const RANGE_BALLOON_RISE := 60.0
## 空港での補給: 止まったとみなす速さ(m/s。F-16 の RESUPPLY_SPEED と同じ)。
const RESUPPLY_SPEED := 0.5

var riding := false
## ホームの選択モード(メニューの「ホームを選ぶ」。`home_picker.gd`)。
var home_picker: Node
## コース作成モード(メニューの「エアレースコース作成」「バルーンコース作成」。`course_maker.gd`)。
var course_maker: Node
## ゲームの GUN・MSL とゲームモード(メニューの「ゲームの GUN・MSL を使う」が ON のとき。2026-12-03 user 指示)。
## 射手は、乗っている機体(ロボット・ビークル)。狙う向きは視線(今のカメラの前)。敵機は、ロボット・ビークルを狙わない。
var game_range: GameRange
var range_hud                          # HudF16(ground = true。ピッチ = 視線のピッチ、バンクは出さない)
var _range_layer: CanvasLayer
var _race_only := false               # ゲームの GUN・MSL が OFF で、エアレースのリングだけ出しているか
var _range_on := false                 # 遊び場を作ってあるか(ON にしたとき・ゲームモードを変えたときに作り直す)
var _range_mode := -1                  # 遊び場を作ったときのゲームモード
var _range_prev_pos := Vector3.ZERO    # 前の物理ステップの射手の位置(リングの通過)
var _enemy_fcs = null                  # 対戦の敵機(F-16)の FCS(初めて使うときに作る)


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
	_build_range()


# --- ゲームの GUN・MSL とゲームモード(屋外) ---------------------------------

func _build_range() -> void:
	_range_layer = CanvasLayer.new()
	_range_layer.name = "RangeHudLayer"
	_range_layer.layer = 2
	_range_layer.visible = false
	add_child(_range_layer)
	range_hud = HudF16Scene.instantiate()
	range_hud.ground = true
	range_hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_range_layer.add_child(range_hud)
	game_range = GameRange.new()
	game_range.name = "GameRange"
	game_range.hud = range_hud
	var shell := get_node_or_null("ColonyShell")
	game_range.terrain = shell.terrain if shell != null else null
	game_range.colliders = props.colliders
	game_range.enemies_attack = false          # 敵機は、ロボット・ビークルを狙わない(user 指示 2026-12-03)
	game_range.enemy_fcs_provider = _enemy_fcs_for_range
	game_range.visible = false
	add_child(game_range)
	game_range.set_weapons_load(UiState.weapons_load_of(_vehicle_id()))


func _enemy_fcs_for_range():
	if _enemy_fcs == null:
		_enemy_fcs = FCS.new()
		_enemy_fcs.prepare(Flight.new(ColonyPhysics))
	return _enemy_fcs


## ゲームの GUN・MSL が動いているか(Android のタッチ操作が、MSL・GUN のボタンを出すかを見る。touch_controls.gd)。
func weapons_active() -> bool:
	return _range_on


## 今の機体の id(F2 の機体ごとの設定のキー。UiState.weapons_load_of)。
func _vehicle_id() -> String:
	return "vehicle" if riding else "robot"


## 今の射手(乗っている機体)。
func _shooter() -> CharacterBody3D:
	return vehicle if riding else player


## 狙う側のカメラ(今のビューポートのカメラ。一人称・三人称とも、その視線で狙う)。
func _aim_camera() -> Camera3D:
	return get_viewport().get_camera_3d()


## 弾・ミサイルが出る位置(一人称のカメラの位置 = 頭・操縦席。三人称でも、機体から撃つ)。
func _muzzle_pos() -> Vector3:
	var cam: Camera3D = vehicle.cockpit_camera if riding else player.first_person_camera
	return cam.global_position


## 遊び場を作り直す(標的・弾・ミサイルが満タンに戻る)。出発の場所は、今の射手の位置と、視線の向き(軸方向の正負)。
func _rebuild_range() -> void:
	var pos := _muzzle_pos()
	var cam := _aim_camera()
	var aim: Vector3 = -cam.global_basis.z if cam != null else Vector3.RIGHT
	game_range.camera = cam
	game_range.setup_race(_race_sector(pos))
	game_range.setup_range({
		"angle": ColonyPhysics.angle_deg_at(pos), "axial": pos.x,
		"altitude": ColonyPhysics.altitude_at(pos) + RANGE_BALLOON_RISE,
		"heading": -1.0 if aim.x < 0.0 else 1.0,
	})
	_range_mode = UiState.game_mode
	_range_prev_pos = pos


## エアレースの出発の希望のセクタ(今の位置の 60° ごとの区画)。
func _race_sector(pos: Vector3) -> int:
	return int(floor(wrapf(ColonyPhysics.angle_deg_at(pos) + 30.0, 0.0, 360.0) / 60.0)) % 6


## ON / OFF とゲームモードの変化を反映する。戻り値 = 遊び場が動いているか。
## エアレースは、ゲームの GUN・MSL が OFF でも、リングだけ出して数える(`_race_only`。HUD は出さない。user 指示 2026-12-04)。
func _sync_range() -> bool:
	var want: bool = UiState.outdoor_weapons
	var race_only: bool = not want and UiState.game_mode == UiState.GameMode.AIR_RACE
	game_range.apply_weapons_load(UiState.weapons_load_of(_vehicle_id()))
	if want != _range_on:
		_range_on = want
		_range_layer.visible = want
		_race_only = false
		if want:
			_rebuild_range()
		else:
			game_range.clear()                   # OFF: 標的・敵機・リングを消す(負荷を残さない)
			game_range.update_visuals()          # 消した弾・ミサイルの描画も消す(エアレースのリングだけ残すとき、止まった曳光弾・煙が残らないように)
			_range_mode = -1
	elif want and UiState.game_mode != _range_mode:
		_rebuild_range()
	if race_only != _race_only:
		_race_only = race_only
		if race_only:
			var pos := _muzzle_pos()
			game_range.setup_race(_race_sector(pos))
			_range_prev_pos = pos
		else:
			game_range.clear()
			game_range.update_visuals()
	game_range.visible = want or race_only
	return want


## 編集のモード(ホームの選択・コース作成など)の間は撃たない(Space・Shift の誤射を避ける)。
func _editing() -> bool:
	return (home_picker != null and home_picker.active) or (course_maker != null and course_maker.active)


func _physics_process(delta: float) -> void:
	if game_range == null:
		return
	if not _sync_range():
		if _race_only and UiState.accepts_input():
			var p := _muzzle_pos()
			if not TimeState.hold:
				game_range.race_update(_range_prev_pos, p)     # エアレースのリングだけ(ゲームの GUN・MSL が OFF)
			_range_prev_pos = p
		return
	if not UiState.accepts_input():
		return                                   # メニューの間は止める(F-16 と同じ)
	var pos := _muzzle_pos()
	if TimeState.hold:
		game_range.advance_bullets(delta)
		game_range.step_missile(delta)
		_range_prev_pos = pos
		return
	var body := _shooter()
	var cam := _aim_camera()
	game_range.camera = cam
	game_range.race_update(_range_prev_pos, pos)
	_range_prev_pos = pos
	if cam != null and not _editing():
		game_range.step_fire(delta, pos, body.velocity, -cam.global_basis.z, InputActions.pressed(&"fire_gun"), InputActions.pressed(&"fire_missile"))
	else:
		game_range.drop_seeker()
	game_range.advance_bullets(delta)
	game_range.step_missile(delta)
	game_range.step_enemies(delta, pos, true)
	_update_resupply(body)


## 空港での補給(F-16 と同じ。user 指示 2026-12-03): 空港の敷地(舗装・芝)で、接地して止まった(速さ < 0.5 m/s)とき、
## ゲームの GUN・MSL の数が初期値に戻る。標的は生き返らせない。ロボット・ビークル(走行・飛行の着地)とも。
func _update_resupply(body: CharacterBody3D) -> void:
	_try_resupply(bool(body.get(&"on_ground")), body.velocity.length(), body.global_position)     # 屋外の接地は、内壁との数式判定(is_on_floor では取れない)


## 補給の判定の本体(検査が直接呼ぶ)。戻り値 = 補給したか。
func _try_resupply(on_floor: bool, speed: float, p: Vector3) -> bool:
	var w = game_range.weapons
	var m = game_range.missile
	if w.ammo >= w.ammo_max and m.is_full():
		return false
	if not on_floor or speed >= RESUPPLY_SPEED:
		return false
	var t = game_range.terrain
	if t == null or not t.has_method("surface_info"):
		return false
	if str(t.surface_info(ColonyPhysics.angle_deg_at(p), p.x)["kind"]) == "ground":
		return false                                 # 空港の敷地の外
	w.resupply()
	m.resupply()
	return true


func _process(_delta: float) -> void:
	if game_range == null or not _range_on:
		return
	_range_layer.visible = not _editing()          # 編集のモードの間は HUD を隠す(コース作成などの情報ラベルと重なるため)
	game_range.update_visuals()
	_update_range_hud()


## HUD(F-16 のものを流用。ground = true): ピッチ = 視線のピッチ、バンクは固定(出さない)。速さ・高度は機体、方位は視線。
func _update_range_hud() -> void:
	var cam := _aim_camera()
	if cam == null:
		return
	var body := _shooter()
	var pos := _muzzle_pos()
	var up: Vector3 = ColonyPhysics.up_at(pos)
	var aim: Vector3 = -cam.global_basis.z
	var axial := Vector3(1.0, 0.0, 0.0)
	var right := axial.cross(up).normalized()
	range_hud.vertical_fov_deg = cam.fov
	if OS.has_feature("android"):
		range_hud.radar_center = TouchControlsScript.radar_center(get_viewport().get_visible_rect().size)     # 右上のボタンの枠の 3 段目(F-16 と同じ。屋外のボタンは 2 段まで)
	range_hud.airspeed = body.velocity.length()
	range_hud.altitude = ColonyPhysics.altitude_at(pos)
	range_hud.radar_altitude = ColonyPhysics.altitude_at(pos) - ColonyPhysics.ground_height_at(pos)
	range_hud.heading_deg = fposmod(rad_to_deg(atan2(aim.dot(right), aim.dot(axial))), 360.0)
	range_hud.pitch_deg = rad_to_deg(asin(clampf(aim.dot(up), -1.0, 1.0)))
	range_hud.roll_deg = 0.0
	range_hud.mode_text = ("DRONE" if vehicle.mode == vehicle.Mode.DRONE else "CAR") if riding else "ROBOT"
	range_hud.race_text = game_range.race_text()
	range_hud.extra_lines = game_range.hud_lines(game_range.weapons_text())
	# HUD の基準 = カメラ(画面の中央が視線)。見回しの角度は足さない(カメラが既に向いている)
	game_range.update_hud(pos, body.velocity, aim, cam.global_basis, 0.0, 0.0, true)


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


## メニューの「建物を地形にめり込ませる」: 底の高さの調節モードを入れる・終える(2026-12-03 に「建物の表示・非表示」から独立)。
func toggle_sink_select() -> void:
	course_maker.set_active(false)
	home_picker.toggle(HomePickerScript.Mode.SINK)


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


## メニューの「エアレースコース作成」(ring = true)・「バルーンコース作成」(false): コース作成モードを入れる・終える(ほかの選択モードは終える)。
func toggle_course_make(ring: bool = true) -> void:
	home_picker.set_active(false)
	course_maker.toggle_kind(CourseMakerScript.KIND_RING if ring else CourseMakerScript.KIND_BALLOON)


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
	# JP: ロボット ⇔ ビークルのキーは無い(ジョイスティックのボタンだけ)。部屋・F-16 へは、メニューの機体選択(Alt+1 / Alt+4。2026-11-28 に O・B から変更)
	if event.is_action_pressed(&"replay_load"):
		board_f16_for_replay()
	elif event.is_action_pressed(&"swap_vehicle"):
		_toggle_ride()
	elif event.is_action_pressed(&"target_next") and _range_on and not _editing():
		game_range.weapons.select_next(_muzzle_pos())      # R: 標的の選択(ゲームの GUN・MSL が ON のとき)
	elif event.is_action_pressed(&"msl_select") and _range_on and not _editing():
		game_range.toggle_msl_kind()                       # F: ゲームの MSL の種類(赤外線 ⇔ レーダー)


## F-16 に乗る(メニューの機体選択・Alt+4)。
## JP: ロボット・ビークルのいた場所の上空から、F-16 で始める(絶対高度 2000 ft。地形・建物と干渉しない高さ)。
func board_f16() -> void:
	if SceneRouter.busy:
		return
	var body: CharacterBody3D = vehicle if riding else player
	SceneRouter.go_f16_from(body.global_position, -body.global_transform.basis.z)


## F7: F-16 の場面へ移り、リプレイの選択画面を開く(リプレイは飛行の場面だけ。移れなければ何もしない)。
func board_f16_for_replay() -> void:
	if SceneRouter.busy:
		return
	SceneRouter.open_replay_browser_on_enter = true
	board_f16()


## ビークルに乗る・降りる(メニューの機体選択)。すでにその状態なら何もしない。降りる・乗る条件は `_toggle_ride`(ジョイスティックのボタン)と同じ。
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
	_range_prev_pos = _muzzle_pos()                # 乗り換え・位置の復元で飛んだ分を、リングの通過と数えない
	if game_range != null:
		game_range.set_weapons_load(UiState.weapons_load_of(_vehicle_id()))     # ゲームの MSL・GUN の満載の数(機体ごと。F2)
	if game_range != null and _range_on:
		game_range.weapons.resupply()              # 乗り換えで、ゲームの GUN・MSL を満タンに(標的はそのまま)
		game_range.missile.resupply()
		game_range.drop_seeker()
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
