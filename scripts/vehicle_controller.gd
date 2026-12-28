extends CharacterBody3D
## コロニー内を移動するビークル。
##
## JP: 地上では車輪で走り、空中ではドローンのように飛ぶ二態(元プロジェクトの SPEC.md 8.10)。
## 走行は、自動車の運動モデル(`car_dynamics.gd`。4 輪の剛体。2026-12-23 user 指示。`SPECS/vehicle.md`)。
## 走行中は、車体が斜面に合わせて傾く。飛行に切り替えると、水平へ戻る。
## 操作系はロボットと揃えてある(↑↓ で前後、←→ で旋回、マウスは見回し専用)。
##
## Godot の VehicleBody3D は Y-up 前提が強く、向きの変わる重力に載せにくいので使わない。
## CharacterBody3D で速度を自前で積分し、地面との接触は
## ColonyPhysics.constrain_to_shell() に任せる。

signal mode_changed(mode: Mode)

enum Mode { GROUND, DRONE }

const Dynamics = preload("res://scripts/car_dynamics.gd")
const ChaseCamera = preload("res://scripts/chase_camera.gd")
const Kinds = preload("res://scripts/vehicle_kinds.gd")
const CarVisual = preload("res://scripts/car_visual.gd")

## 横転がこの時間(秒)続いたら、その場で起こす。
const RIGHT_AFTER := 1.5
## 走行を始めるとき、地面からこの高さ(m)より低ければ、地面に置く(それより高ければ、空中から落ちる)。
const GROUNDED_CLEARANCE := 1.0
## 飛行に切り替えたあと、車体を水平へ戻す速さ(rad/s の下限と、残りの角度に対する割合)。
const LEVEL_RATE_MIN := 1.0
const LEVEL_RATE_GAIN := 3.0
## 走行中に描く車体は、一番近いタイヤが、見えている地面へ、タイヤの変形ぶん(この量。m)だけ入る高さに合わせる
## (user 指示 2026-12-26。航空機の地上と同じ見え方。走りの計算・視点は変えない)。量は user と調整する。
const TIRE_SINK := 0.03
const SINK_RATE := 1.5                   ## 描く車体を下げる速さ(m/s)。上げるのは、潜らないようにすぐ
const SHIFT_MAX := 0.6                   ## 描く車体をずらす上限(m)。これより地面から離れていれば、宙にいる
## 走りに使う地形の高さは、この間隔(m)の格子の点から補間して、ならす。地形データの境目などの、ごく狭い急な段差で
## 動けなくなるのを防ぐ(タイヤは小さい段差を包んで越える。user 指示 2026-12-26)。一様な坂の傾きは変わらない。
const GROUND_SMOOTH := 1.0
const GROUND_LIFT := 0.25                ## 地形の上では、この高さだけ浮かせ気味に走る(斜面の起伏で潜って見えるのを避ける。user 指示 2026-12-24)
## 接地が 3 輪未満で動かない状態(屋根の縁などに引っかかった)が、この秒数続いたら、下の地面へ置き直す。
const AIR_STUCK_SECONDS := 1.0
## 空中で走行にしたあと、接地して安定した状態がこの時間(s)続いたら、種類の諸元に替える(user 指示 2026-12-26)。
const SETTLE_SECONDS := 1.5
const SETTLE_SIDE := 1.0                 ## 安定とみなす、横滑り・上下の速さ(m/s)と回転(rad/s)の上限
const SETTLE_VERTICAL := 0.5
const SETTLE_SPIN := 0.3
## 斜面などで安定しないときは、接地からこの時間(s)の後、前後・左右の操作があれば替える(user 指示 2026-12-26)。
const SETTLE_FALLBACK := 5.0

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
@onready var spring_arm: SpringArm3D = $CameraRig/PitchPivot/SpringArm3D
@onready var _arm_length: float = spring_arm.spring_length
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

var _car := {}                              ## 種類の外観(`car_visual.gd`。空 = 謎ビークルの車体)
var _car_id := ""
var _wheel_turn := 0.0                      ## 外観の車輪の回転角(rad)
var _dyn                                    ## 走行の運動モデル
var _kind_id := "mystery"                   ## 走りの種類(接地しているときの諸元)
var _falling := false                       ## 空中で走行にしてから、まだ着地が落ち着いていない(その間は、謎ビークルの諸元)
var _settled_time := 0.0                    ## 着地して安定している時間(s)
var _landed_time := 0.0                     ## 最初に接地してからの時間(s)
var _height_cache := {}                     ## 格子の点の地形の高さ(1 刻みごとに捨てる)
var _spec_key := ""                         ## 今の諸元(種類と「車体に応じた挙動」)
var _synced := Transform3D()                ## 運動モデルから最後に写した位置・速度(ほかから動かされたら、始め直す)
var _synced_velocity := Vector3.ZERO
var _resync := true
var _over_time := 0.0
var _air_stuck := 0.0
var _floor_h := -INF                        ## 真下の固定の物(StaticBody)の上面の高さ(床から)
var _floor_at := Vector3.ZERO


func _ready() -> void:
	_apply_kind()
	UiState.changed.connect(_apply_kind)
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
	if mode == Mode.GROUND:
		return on_ground                     # 走行中は、車輪の接地で決める(斜面では、車体の原点が地面から離れるため)
	return on_ground and ColonyPhysics.clearance_at(global_position) < LANDED_ALTITUDE


## F2 の「種類」「車体に応じた挙動にする」を、運動モデルへ反映する。
func _apply_kind() -> void:
	var kind: Dictionary = Kinds.usable(UiState.vehicle_kind)
	_apply_look(kind)
	if kind.has("model") and _car.is_empty():           # モデルがあるのに読めない: 走りも謎ビークルにする
		kind = Kinds.KINDS[0]
	var key := "%s/%s" % [kind["id"], UiState.vehicle_tuned]
	if key == _spec_key:
		return
	_spec_key = key
	_kind_id = kind["id"]
	_falling = false
	_settled_time = 0.0
	_landed_time = 0.0
	_dyn = _new_dynamics(_kind_id)
	_resync = true


func _new_dynamics(id: String):
	return Dynamics.new(ColonyPhysics, _ground, Kinds.spec_of(id, UiState.vehicle_tuned))


## 空中で走行にしたあと、着地が落ち着いたら、種類の諸元に替える(位置・向き・速度・回転はそのまま)。
## 車輪の位置が変わるので、建物にかかるときは空いた所へずらす(かかったまま替えると、屋根の上へ跳ね上げられる)。
## ずらせなければ替えない(次の刻みで、また試す)。
func _land() -> void:
	var next = _new_dynamics(_kind_id)
	var basis_now: Basis = _dyn.basis
	var origin: Vector3 = _dyn.pos - basis_now.y * float(_dyn.spec["cg_height"])
	var old = _dyn
	_dyn = next                                             # 建物の判定は、替えた後の車輪の位置で
	var free := _free_of_building(origin, basis_now)
	_dyn = old
	if not free.is_finite():
		return
	var at: Vector3 = free + basis_now.y * float(next.spec["cg_height"])
	next.axis_drive = _dyn.axis_drive
	next.axis_steer = _dyn.axis_steer
	next.handbrake = _dyn.handbrake
	next.start(at, basis_now, _dyn.vel if free == origin else Vector3.ZERO)
	next.w = _dyn.w
	next.steer = _dyn.steer
	next.contacts = _dyn.contacts
	_dyn = next
	_falling = false


## 種類の外観に差し替える。外観モデルがある種類は、謎ビークルの車体を隠す。
func _apply_look(kind: Dictionary) -> void:
	if kind["id"] == _car_id:
		return
	_car_id = kind["id"]
	if not _car.is_empty():
		_car["node"].free()
	_car = CarVisual.create(kind["model"]) if kind.has("model") else {}
	if not _car.is_empty():
		body.add_child(_car["node"])
	for part in body.get_children():
		if part is MeshInstance3D:
			part.visible = _car.is_empty()
	_show_rotors()


## ローター(謎プロペラ)は、謎ビークルではいつも、ほかの外観では飛行中だけ出す(飛んでいるのが分かるように。user 指示 2026-12-26)。
func _show_rotors() -> void:
	rotors.visible = _car.is_empty() or mode == Mode.DRONE


## 外観の車輪を、走りに合わせて回し、前輪を舵の向きにする。
func _turn_wheels(delta: float) -> void:
	if _car.is_empty():
		return
	var driving := mode == Mode.GROUND
	if driving and not TimeState.hold:
		_wheel_turn = fmod(_wheel_turn - _dyn.speed() / float(_car["radius"]) * delta, TAU)
	for wheel in _car["wheels"]:
		wheel["spin"].rotation.x = _wheel_turn
		wheel["steer"].rotation.y = -_dyn.steer_angle if driving and wheel["front"] else 0.0


## 走行中の車体(描くものだけ)の上下の位置を、タイヤが見えている地面に少し入る高さに合わせる。
func _seat_body(delta: float) -> void:
	var target := 0.0                                    # 車体を下げる量(負 = 上げる)
	var touching := false
	if mode == Mode.GROUND:
		var gap := _visual_gap()
		if gap < SHIFT_MAX:
			touching = true
			var tilt := global_transform.basis.y.dot(ColonyPhysics.up_at(global_position))  # 車体は斜めにずれるので、斜面では鉛直の量が増える
			target = clampf((gap + TIRE_SINK) * maxf(tilt, 0.0), -SHIFT_MAX, SHIFT_MAX)
	var now := -body.position.y
	var at_once := touching and target < now                # 潜らないための上げだけは、すぐ
	body.position.y = -(target if at_once else move_toward(now, target, SINK_RATE * delta))


## 車体を下げられる量の上限: タイヤの下の面と地面のすき間の最小(TIRE_SINK を足すと、そのタイヤが TIRE_SINK だけ入る)。
## 車体の底が、地面の盛り上がりに入らない量にも抑える。
func _visual_gap() -> float:
	var radius: float = 0.42 if _car.is_empty() else float(_car["radius"])
	var floor_height := 0.3 if _car.is_empty() else 0.12           # 車体の底の、地面からの高さ(静止時)
	var gap := INF
	var mean := Vector3.ZERO
	for wheel in _dyn.wheels:
		var local: Vector3 = wheel["pos"]
		mean += local / _dyn.wheels.size()
		for along in [-0.7, 0.0, 0.7]:                             # タイヤの丸みの 3 点(斜面では、山側が先に当たる)
			var d: float = along * radius
			var p: Vector3 = global_transform * Vector3(local.x, radius - sqrt(radius * radius - d * d), local.z + d)
			gap = minf(gap, ColonyPhysics.altitude_at(p) - _visible_height(p))
	for z in [-0.6, 0.0, 0.6]:                                     # 車体の底
		var p: Vector3 = global_transform * Vector3(0.0, floor_height, mean.z + z)
		gap = minf(gap, ColonyPhysics.altitude_at(p) - _visible_height(p) - TIRE_SINK)
	return gap


## p の下の、見えている面の高さ(`_ground` と違い、浮かせ・ならしを含まない)。
func _visible_height(p: Vector3) -> float:
	var terrain = ColonyPhysics.terrain
	var h: float = terrain.surface_at(p) if terrain != null else ColonyPhysics.floor_altitude(p.x)
	if terrain != null and terrain.has_method("surface_info"):
		var info: Dictionary = terrain.surface_info(ColonyPhysics.angle_deg_at(p), p.x)
		if str(info["kind"]) != "ground":
			h += float(info["lift"])
	if ColonyPhysics.buildings != null:
		var roof: float = ColonyPhysics.buildings.roof_altitude_at(p)
		if absf(p.x) <= ColonyPhysics.LENGTH * 0.5 and roof > h + 0.1 and roof < ColonyPhysics.altitude_at(p) + 1.0:          # 横の高い建物は、数えない
			h = roof
	if _floor_h > h and p.distance_to(_floor_at) < 3.0:
		h = _floor_h
	return h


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
	_resync = true
	_over_time = 0.0
	_show_rotors()
	mode_changed.emit(mode)


func _process(delta: float) -> void:
	# JP: ローターは飛行中だけ回す。見た目だけの処理で挙動には関わらない。
	var target_speed := 22.0 if mode == Mode.DRONE else 0.0
	_rotor_spin = fmod(_rotor_spin + target_speed * delta, TAU)
	rotors.rotation.y = _rotor_spin
	_turn_wheels(delta)
	_seat_body(delta)
	if chase_camera.current:
		ChaseCamera.keep_above(spring_arm, chase_camera, _arm_length)


func _physics_process(delta: float) -> void:
	var up := GravityState.get_up(global_position)
	up_direction = up
	if mode == Mode.DRONE:
		_level_to(up, delta)
	_process_look(delta)
	if TimeState.hold:
		return                                   # P でその場に静止(速度・重力を無視。見回しは効く。速度は保持したまま)

	if mode == Mode.GROUND:
		_process_ground(delta)
		return

	_process_drone(delta, up)
	move_and_slide()

	if GravityState.source == GravityState.Source.COLONY:
		# JP: 河(採光窓セクタ)も走れる(2026-11-22 ユーザー指示。岸への押し戻しは廃止)。
		on_ground = ColonyPhysics.constrain_to_shell(self) or is_on_floor()
	else:
		on_ground = is_on_floor()


# --- 走行 -----------------------------------------------------------------

func _process_ground(delta: float) -> void:
	_dyn.axis_drive = _forward_input()
	_dyn.axis_steer = -InputActions.turn_axis()
	_dyn.handbrake = InputActions.pressed(&"wheel_brake")
	var gain := InputActions.forward_hold_gain()                 # 押し続けると、上限が上がる(上限のある諸元だけ)
	var spec: Dictionary = _dyn.spec
	_dyn.speed_limit = lerpf(spec.get("speed_limit", INF), spec.get("speed_limit_hold", INF), gain) if spec.has("speed_limit") else INF
	_dyn.reverse_limit = lerpf(spec.get("reverse_limit", 8.0), spec.get("reverse_limit_hold", 8.0), gain)
	drive(delta)


## 走行を 1 ステップ進める(操作は `_dyn` に入れてから呼ぶ。検査も使う)。
func drive(delta: float) -> void:
	_height_cache.clear()                                    # 端の山の表示の切り替えなどで変わるので、持ち越さない
	if _resync or not global_transform.is_equal_approx(_synced) or not velocity.is_equal_approx(_synced_velocity):
		_start_from_node()
	var before := global_transform
	var saved: Array = [_dyn.pos, _dyn.basis]
	_find_static_floor()
	_dyn.step(delta)
	if _hits_body(before, _dyn.pos - saved[0]):              # 部屋などの固定の物(当たり判定を持つもの)は、壁
		var contacts: int = _dyn.contacts                    # start() が 0 に戻すので、残す(押し当てていても、接地のまま)
		var steer: float = _dyn.steer
		var steer_angle: float = _dyn.steer_angle
		_dyn.start(saved[0], saved[1], Vector3.ZERO)
		_dyn.contacts = contacts
		_dyn.steer = steer
		_dyn.steer_angle = steer_angle
	var limit := ColonyPhysics.AXIAL_LIMIT - 2.0
	if absf(_dyn.pos.x) > limit:
		_dyn.pos.x = clampf(_dyn.pos.x, -limit, limit)
		_dyn.vel.x = 0.0
	_over_time = _over_time + delta if _dyn.overturned() else 0.0
	if _over_time > RIGHT_AFTER:                             # 横転が続いたら、その場で起こす
		_over_time = 0.0
		var up := ColonyPhysics.up_at(_dyn.pos)
		var at: Vector3 = _dyn.pos - up * (ColonyPhysics.altitude_at(_dyn.pos) - float(_ground(_dyn.pos)["h"]))
		_dyn.place(at, _dyn.forward())
	_air_stuck = _air_stuck + delta if _dyn.contacts < 3 and not _dyn.parked and _dyn.vel.length() < 0.5 else 0.0
	if _air_stuck > AIR_STUCK_SECONDS:
		_air_stuck = 0.0
		_dyn.place(global_position, _dyn.forward())
	if _falling:
		_settled_time = _settled_time + delta if _is_settled() else 0.0
		if _landed_time > 0.0 or _dyn.contacts > 0:
			_landed_time += delta
		var steered: bool = absf(_dyn.axis_drive) > Dynamics.INPUT_MIN or absf(_dyn.axis_steer) > Dynamics.INPUT_MIN
		if _settled_time >= SETTLE_SECONDS or (_landed_time > SETTLE_FALLBACK and steered and _dyn.contacts >= 3 and not _dyn.overturned()):
			_land()
	on_ground = _dyn.contacts > 0
	velocity = _dyn.vel
	global_transform = Transform3D(_dyn.basis, _dyn.pos - _dyn.basis.y * float(_dyn.spec["cg_height"]))
	remove_meta(&"_shell_prev_pos")                          # 飛行の崖の判定の記録は、走行中は使わない
	_synced = global_transform
	_synced_velocity = velocity


## 着地して安定しているか(3 輪以上が接地し、横滑り・跳ね・回転が小さい)。
func _is_settled() -> bool:
	var basis_now: Basis = _dyn.basis
	return (_dyn.contacts >= 3 and not _dyn.overturned() and absf(_dyn.vel.dot(basis_now.x)) < SETTLE_SIDE
		and absf(_dyn.vel.dot(ColonyPhysics.up_at(_dyn.pos))) < SETTLE_VERTICAL and (_dyn.w as Vector3).length() < SETTLE_SPIN)


## 今のノードの位置・向き・速度から、運動モデルを始める。
func _start_from_node() -> void:
	var basis_now := global_transform.basis.orthonormalized()
	_air_stuck = 0.0
	_leave_building(basis_now)
	_find_static_floor()
	var clearance := ColonyPhysics.altitude_at(global_position) - float(_ground(global_position)["h"])
	var falling := clearance >= GROUNDED_CLEARANCE and _kind_id != "mystery"
	var model := "mystery" if falling else _kind_id          # 空中から落ちる間は、謎ビークルの諸元(user 指示 2026-12-26)
	if falling != _falling:
		_falling = falling
		_dyn = _new_dynamics(model)
	_settled_time = 0.0
	_landed_time = 0.0
	if clearance < GROUNDED_CLEARANCE:                       # 地面にいる: 斜面の向きに合わせて置く(水平のままだと、急斜面で跳ねる)
		var along := velocity
		_dyn.place(global_position, -basis_now.z)
		_dyn.vel = along - _dyn.basis.y * along.dot(_dyn.basis.y)
	else:
		_dyn.start(global_position + basis_now.y * float(_dyn.spec["cg_height"]), basis_now, velocity)
	_resync = false


## 車輪が建物の壁の中にあれば、近くの空いた所へずらす(飛行の当たりは車体の原点だけなので、壁際では車体がめり込める。
## そのまま走行にすると、屋根の上へ押し出されるため)。
func _leave_building(basis_now: Basis) -> void:
	var at := _free_of_building(global_position, basis_now)
	if at.is_finite() and at != global_position:
		global_position = at
		velocity = Vector3.ZERO


## at(車体の原点)で車輪が建物にかからなければ at。かかれば、近くの空いた所。無ければ Vector3.INF。
func _free_of_building(at: Vector3, basis_now: Basis) -> Vector3:
	if not _in_building(at, basis_now):
		return at
	for radius in [0.5, 1.0, 1.5, 2.0, 3.0, 4.0, 6.0, 8.0]:
		for k in 8:
			var a := TAU * k / 8.0
			var near: Vector3 = at + (basis_now.x * cos(a) - basis_now.z * sin(a)) * radius
			if not _in_building(near, basis_now):
				return near
	return Vector3.INF


func _in_building(at: Vector3, basis_now: Basis) -> bool:
	if ColonyPhysics.buildings == null:
		return false
	var cg: Vector3 = at + basis_now.y * float(_dyn.spec["cg_height"])
	var points := [cg]
	for wheel in _dyn.wheels:
		var local: Vector3 = wheel["pos"]
		points.append(cg + basis_now * Vector3(local.x * 1.15, local.y, local.z * 1.15))     # 少し余裕を持たせる
	for p: Vector3 in points:
		if absf(p.x) > ColonyPhysics.LENGTH * 0.5:
			continue                        # 半球に建物は無い(谷は高度が 0 より低いので、屋根の 0 と比べない)
		if ColonyPhysics.buildings.roof_altitude_at(p) - ColonyPhysics.altitude_at(p) > Dynamics.WALL_STEP:
			return true
	return false


## 真下の固定の物(部屋の屋根など)の上面を調べる(運動モデルの地面に足す。1 ステップに 1 回だけ)。
func _find_static_floor() -> void:
	_floor_h = -INF
	var up := ColonyPhysics.up_at(global_position)
	var query := PhysicsRayQueryParameters3D.create(global_position + up * 1.0, global_position - up * 1.5)
	query.exclude = [get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty() and (hit["normal"] as Vector3).dot(up) > 0.7:
		_floor_at = hit["position"]
		_floor_h = ColonyPhysics.altitude_at(_floor_at)


## motion だけ動くと、固定の物(StaticBody)の壁に向かって当たるか(上面は、地面として扱うので、含めない)。
func _hits_body(from: Transform3D, motion: Vector3) -> bool:
	if motion.length_squared() < 1e-10:
		return false
	var hit := KinematicCollision3D.new()
	if not test_move(from, motion, hit):
		return false
	var normal := hit.get_normal()
	return normal.dot(ColonyPhysics.up_at(from.origin)) < 0.7 and motion.dot(normal) < -1e-4


## 運動モデルの地面: 見えている地面と建物の屋根の高いほう。空港の舗装は "paved"。
func _ground(p: Vector3) -> Dictionary:
	var terrain = ColonyPhysics.terrain
	var h: float = ColonyPhysics.floor_altitude(p.x)
	if terrain != null:                                                 # 半球は、高さがその点の位置で決まるので、格子でならさない
		h = terrain.surface_at(p) if absf(p.x) > ColonyPhysics.LENGTH * 0.5 else _smooth_height(p)
	var out := {"h": h + GROUND_LIFT, "kind": "ground"}
	if terrain != null and terrain.has_method("surface_info"):
		var info: Dictionary = terrain.surface_info(ColonyPhysics.angle_deg_at(p), p.x)
		if str(info["kind"]) != "ground":
			out["kind"] = "paved"
			out["h"] = h + float(info["lift"])
	if ColonyPhysics.buildings != null:
		var roof: float = ColonyPhysics.buildings.roof_altitude_at(p)
		if absf(p.x) <= ColonyPhysics.LENGTH * 0.5 and roof > float(out["h"]) + 0.1:
			out = {"h": roof, "kind": "paved", "roof": true}
	if _floor_h > float(out["h"]) and p.distance_to(_floor_at) < 3.0:
		out = {"h": _floor_h, "kind": "paved", "roof": true}
	return out


## p の下の地形の高さを、GROUND_SMOOTH の格子(軸方向 × 円周方向)の 4 点から補間したもの。
func _smooth_height(p: Vector3) -> float:
	var around := roundi(TAU * ColonyPhysics.RADIUS / GROUND_SMOOTH)          # 一周の格子の数(端がつながる)
	var u := p.x / GROUND_SMOOTH
	var v := fposmod(ColonyPhysics.angle_deg_at(p), 360.0) / 360.0 * around
	var i := floori(u)
	var j := floori(v)
	var h := [0.0, 0.0, 0.0, 0.0]
	for k in 4:
		var key := Vector2i(i + (k & 1), posmod(j + (k >> 1), around))
		if not _height_cache.has(key):
			var at := ColonyPhysics.surface_position(float(key.y) * 360.0 / around, float(key.x) * GROUND_SMOOTH)
			_height_cache[key] = float(ColonyPhysics.terrain.surface_at(at))
		h[k] = _height_cache[key]
	return lerpf(lerpf(h[0], h[1], u - i), lerpf(h[2], h[3], u - i), v - j)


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

## 車体の上を、up へ少しずつ合わせる(走行で傾いたまま飛行にしても、なめらかに水平へ戻る)。
func _level_to(up: Vector3, delta: float) -> void:
	var current := global_transform.basis.y
	var angle := current.angle_to(up)
	var axis := current.cross(up)
	if axis.length_squared() < 1e-12:
		return
	var step := minf(angle, maxf(angle * LEVEL_RATE_GAIN, LEVEL_RATE_MIN) * delta)
	global_transform.basis = (Basis(axis.normalized(), step) * global_transform.basis).orthonormalized()


func _turn(delta: float, speed_deg: float) -> void:
	var turn := InputActions.turn_axis()
	if turn != 0.0:
		rotate_object_local(Vector3.UP, turn * deg_to_rad(speed_deg) * delta)


func _forward_input() -> float:
	return InputActions.forward_axis()
