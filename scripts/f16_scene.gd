extends Node3D
## F-16 の飛行の場面のルート。一人称(操縦席)の視点と HUD で、コロニー内を飛ぶ。
##
## JP: 運動方程式 F16Flight と制御則 F16FCS を物理ステップ(1/60 s)で回し、その状態をカメラと HUD に反映する。
## 操縦桿・ペダルはキーなので、押している間だけ目標へ動かし(STICK_RATE)、離すと中立へ戻す(STICK_RETURN)。
## 機体の外観モデルは作らない(SPEC.md)。カメラは機体の位置・姿勢そのもの。
## 場面の起動: `godot4 --path . res://scenes/f16.tscn`(scene_router への組み込みは、後で決める)。

const Flight = preload("res://scripts/f16_flight.gd")
const FCS = preload("res://scripts/f16_fcs.gd")
const Race = preload("res://scripts/air_race.gd")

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
## スロットルのレバーを、基準の位置からこれ(軸の値で 0〜2 の範囲)以上動かしたら、レバーを使う。
const LEVER_MOVED := 0.05
## 見回しの最大の角度(度)と、視線が動く速さ(度/秒)。HAT は -1 / 0 / +1 の 3 値なので、速さで滑らかにつなぐ。
const LOOK_YAW_MAX := 90.0
const LOOK_PITCH_MAX := 90.0
const LOOK_RATE := 400.0
## 墜落してから最初の状態に戻すまでの秒数。
const RESTART_DELAY := 3.0
## 屋外(ロボット・ビークルのいた場所)から乗るときの、出発の絶対高度(ft。HUD の既定の単位。床からの高さ)と、前方の地形の最も高い所の上の余裕(m)、
## 前方で地形を調べる距離(m)と間隔(m)。建物は高さ 72 m が最大なので、絶対高度 2000 ft(610 m)には届かない。
const SPAWN_ALTITUDE_FT := 2000.0
const SPAWN_TERRAIN_CLEARANCE := 100.0
const SPAWN_LOOKAHEAD := 3000.0
const SPAWN_LOOKAHEAD_STEP := 50.0
## 端の壁の手前この距離(m)以内で、壁のほうを向くなら、向きを反対にする(150 m/s で約 20 秒ぶん)。
const SPAWN_END_MARGIN := 3000.0
const FEET := 0.3048
## エアレースのリングの色(次に通るリングは明るく、そのほかは暗く)と、輪の太さ(m)。
const RING_COLOR_NEXT := Color(1.0, 0.85, 0.1)
const RING_COLOR_OTHER := Color(0.2, 0.8, 1.0)
const RING_TUBE := 1.5

@onready var camera: Camera3D = $Camera
@onready var hud = $HudLayer/HudF16
@onready var lighting = $Lighting
@onready var props = $ColonyProps
@onready var shell = $ColonyShell

var flight                            # F16Flight
var fcs                               # F16FCS
var stick_pitch := 0.0                # +1 = 引く(ジョイスティック + キーのランプ)
var stick_roll := 0.0                 # +1 = 右
var pedal := 0.0                      # +1 = 右
var throttle := 0.0
var max_g := 1.0
var look_yaw := 0.0                   # 視線の向き(度)。+ = 左。機体は動かさない(カメラだけ)
var look_pitch := 0.0                 # 視線の仰角(度)。+ = 上
var _crash_time := 0.0
var race                              # AirRace(エアレースのモードのとき)。通常飛行では null
var _race_nodes: Array[MeshInstance3D] = []
var _rings_root: Node3D
var _applied_mode := 0
# キー操作のランプ(押している間だけ目標へ動き、離すと中立へ戻る)。ジョイスティックの値と足し合わせて、操縦桿・ペダルにする
var _key_pitch := 0.0
var _key_roll := 0.0
var _key_pedal := 0.0
## スロットルのレバー(ジョイスティックの絶対位置)を使っているか。基準の位置から動かすと true、PageUp / PageDown を押すと false
var _joy_throttle_active := false
var _joy_throttle_base := 0.0         # 基準のレバー位置(場面に入ったとき、キーで動かしたとき)。ここから動いたら、レバーを使う
# 描画の補間用: 直前と現在の物理ステップの位置・姿勢。物理は 1/60 s 固定で、描画の周期とは合わないので、間を補う
var _prev_pos := Vector3.ZERO
var _prev_quat := Quaternion.IDENTITY


func _enter_tree() -> void:
	GravityState.set_source(GravityState.Source.COLONY)


func _exit_tree() -> void:
	GravityState.set_source(GravityState.Source.FIXED)


func _ready() -> void:
	hud.vertical_fov_deg = camera.fov   # HUD の画角は、カメラの視野角(縦)と同じでないと、FPM とピッチスケールが景色からずれる
	_applied_mode = UiState.game_mode
	UiState.changed.connect(_on_ui_changed)
	reset_to_start()
	lighting.follow(camera)


## Esc でマウスを解放し、クリックで取り直す(メニューのボタンを押すため)。メニューが開いている間は取り直さない。
## JP: 部屋・屋外では、これをプレイヤー・ビークルのコントローラが持つ。飛行の場面には無いので、ここで受ける。
func _unhandled_input(event: InputEvent) -> void:
	if not UiState.accepts_input():
		return
	if event.is_action_pressed(&"enter_exit"):
		if not SceneRouter.busy:
			# JP: 初期位置へ戻さず、F-16 のいた位置(機首の向き)でビークルに乗り換える
			SceneRouter.go_outdoor_at(flight.pos, flight.to_world(Vector3.RIGHT, flight.basis))
	elif event.is_action_pressed(&"menu_escape"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event is InputEventMouseButton and event.pressed:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


## 開発用の開始位置を使うか。検査は、false にして(add_child の前に)、利用者の dev.cfg に左右されないようにする。
var use_dev_cfg := true
const DEV_CFG := "user://dev.cfg"
var dev_cfg_path := DEV_CFG          # 検査が、利用者の dev.cfg を触らないよう、別の場所に差し替える


## 開始の位置・速度。既定は、足元(角度 0)・軸方向 0・高度 START_ALTITUDE・START_SPEED・+x 向き。
## JP: 開発用に、`user://dev.cfg` の [f16_start] で変えられる(個人の設定で、リポジトリに入れない):
##   angle_deg(角度。足元が 0、スピンワードが正)、axial_m(軸方向 m)、altitude_m(床からの高度 m)、speed_ms、heading(1 = +x 向き、-1 = -x 向き)。
## 地形の上空から始めて確かめるために使う(地形の陸は、セクタ 2 = 角度 120°)。
## エアレースのときは、位置・高度・向きをコースの出発が決める(dev.cfg・屋外から乗った位置より優先。速さは dev.cfg の speed_ms が残る)。
func _start_state() -> Dictionary:
	var start := {"angle": 0.0, "axial": 0.0, "altitude": START_ALTITUDE, "speed": START_SPEED, "heading": 1.0}
	var cfg := ConfigFile.new()
	if use_dev_cfg and cfg.load(dev_cfg_path) == OK:
		start["angle"] = float(cfg.get_value("f16_start", "angle_deg", start["angle"]))
		start["axial"] = clampf(float(cfg.get_value("f16_start", "axial_m", start["axial"])), -14000.0, 14000.0)
		start["altitude"] = clampf(float(cfg.get_value("f16_start", "altitude_m", start["altitude"])), 1.0, ColonyPhysics.RADIUS - 100.0)
		start["speed"] = clampf(float(cfg.get_value("f16_start", "speed_ms", start["speed"])), 20.0, 600.0)
		start["heading"] = 1.0 if float(cfg.get_value("f16_start", "heading", start["heading"])) >= 0.0 else -1.0     # JP: 0 などは +x 向き(向きが零ベクトルになるのを防ぐ)
	# 屋外(ロボット・ビークルのいた場所)から乗ったときは、その場所の上空から(開発用の設定より優先)。高度は、絶対高度 2000 ft。
	# ただし、前方 3 km の地形の最も高い所の 100 m 上より低ければ、その高さにする(山へ突っ込まない)。
	var from_outdoor: Dictionary = SceneRouter.f16_start
	# エアレースのときは、コースの最初のリングの手前から(屋外から乗ったときの位置より優先)
	if race != null and not race.start.is_empty():
		var rs: Dictionary = race.start
		start["angle"] = rs["angle"]
		start["axial"] = rs["axial"]
		start["altitude"] = rs["altitude"]
		start["heading"] = rs["heading"]
		return start
	if not from_outdoor.is_empty():
		start["angle"] = float(from_outdoor["angle_deg"])
		start["axial"] = clampf(float(from_outdoor["axial_m"]), -14000.0, 14000.0)
		start["heading"] = 1.0 if float(from_outdoor["heading"]) >= 0.0 else -1.0
		# 端の壁(軸方向 ±15000 m)の手前 SPAWN_END_MARGIN(m)以内で、壁のほうを向くなら、反対向きにする(150 m/s で数秒で壁に当たるため)
		if float(start["axial"]) * float(start["heading"]) > ColonyPhysics.LENGTH * 0.5 - SPAWN_END_MARGIN:
			start["heading"] = -float(start["heading"])
		start["speed"] = START_SPEED                         # 速度は、dev.cfg の [f16_start] でなく、既定(屋外の位置が優先)
		start["altitude"] = spawn_altitude(start["angle"], start["axial"], start["heading"])
	return start


## 出発の高度(m。床から)。絶対高度 2000 ft(609.6 m)。前方(heading の側)3 km の地形の最も高い所の SPAWN_TERRAIN_CLEARANCE 上より低ければ、その高さ。
func spawn_altitude(angle: float, axial: float, heading: float) -> float:
	var altitude := SPAWN_ALTITUDE_FT * FEET
	var terrain = shell.terrain if shell != null else null
	if terrain != null:
		var peak := 0.0
		var steps := int(SPAWN_LOOKAHEAD / SPAWN_LOOKAHEAD_STEP)
		for k in steps + 1:
			var ax := clampf(axial + signf(heading) * SPAWN_LOOKAHEAD_STEP * float(k), -14999.0, 14999.0)
			peak = maxf(peak, terrain.surface_altitude(angle, ax))
		altitude = maxf(altitude, peak + SPAWN_TERRAIN_CLEARANCE)
	return clampf(altitude, 1.0, ColonyPhysics.RADIUS - 100.0)


## 開始の状態に戻す(メニューの「初期位置に戻す」からも呼ばれる)。
func reset_to_start() -> void:
	_setup_race()
	flight = Flight.new(ColonyPhysics)
	# JP: 迎角の表づくり(約 0.2 s)は最初の 1 回だけ。作り直すと、再開のたびに止まる
	if fcs == null:
		fcs = FCS.new()
	fcs.reset()
	fcs.prepare(flight)
	var start := _start_state()
	var pos: Vector3 = ColonyPhysics.surface_position(start["angle"], start["axial"], start["altitude"])
	var up: Vector3 = ColonyPhysics.up_at(pos)
	var fwd := Vector3(signf(start["heading"]), 0.0, 0.0)
	var right := fwd.cross(up).normalized()
	flight.pos = pos
	flight.vel = fwd * start["speed"]
	flight.basis = Basis(right, deg_to_rad(START_ALPHA)) * Basis(right, up, -fwd)
	flight.thrust = START_THRUST
	flight.colliders = props.colliders       # 建物の判定のデータは、ColonyProps が作ったものをそのまま使う
	flight.terrain = shell.terrain           # 地形の高さの表(無ければ null = 平らな床)。ColonyShell が読み込んだものをそのまま使う
	flight.pitch_trim_dh = START_TRIM_DH
	throttle = _throttle_for_thrust(START_THRUST)
	flight.throttle = throttle
	stick_pitch = 0.0
	stick_roll = 0.0
	pedal = 0.0
	_key_pitch = 0.0
	_key_roll = 0.0
	_key_pedal = 0.0
	max_g = 1.0
	_crash_time = 0.0
	look_yaw = 0.0
	look_pitch = 0.0
	_joy_throttle_active = false
	_joy_throttle_base = _lever()         # レバーが中央以外で止まっていても、動かすまでは使わない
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
	# JP: ジョイスティックは、倒した量(遊びを除いて 0〜1 に引き伸ばした値)を使い、キーの操作(中立へ戻るランプ)と足し合わせる。
	# どちらかが無視されない(ジョイスティックが遊びの外でドリフトしても、キーで操縦できる)。
	_key_pitch = _approach(_key_pitch, _axis(&"stick_push", &"stick_pull"), delta)
	_key_roll = _approach(_key_roll, _axis(&"stick_left", &"stick_right"), delta)
	_key_pedal = _approach(_key_pedal, _axis(&"pedal_left", &"pedal_right"), delta)
	stick_pitch = clampf(InputActions.joy_axis(&"joy_push", &"joy_pull") + _key_pitch, -1.0, 1.0)
	stick_roll = clampf(InputActions.joy_axis(&"joy_left", &"joy_right") + _key_roll, -1.0, 1.0)
	pedal = clampf(InputActions.joy_axis(&"joy_yaw_left", &"joy_yaw_right") + _key_pedal, -1.0, 1.0)
	_update_throttle(delta)
	flight.airbrake = InputActions.pressed(&"airbrake")      # 押している間だけ ON(メニュー中は OFF)
	flight.throttle = throttle
	fcs.update(flight, stick_pitch, stick_roll, pedal, delta)
	var p_before: Vector3 = flight.pos
	flight.step(delta)
	if race != null and not flight.crashed:
		if race.update(p_before, flight.pos) > 0:
			_refresh_rings()
	if flight.crashed and flight.crash_reason == "ground":
		_rest_on_ground()


## レバーの位置(−1〜+1。押し込む(出力を上げる)側が −1)。ジョイスティックが無ければ 0。
func _lever() -> float:
	return InputActions.joy_axis(&"joy_slider_up", &"joy_slider_down")


## スロットル。キー(PageUp / PageDown)は、押している間だけ動かす。ジョイスティックのレバーは、動かしたら、その位置をそのまま使う。
## JP: レバーは絶対位置の軸。接続しただけでは位置が分からない(最初は 0 を報告する機種がある)ので、基準の位置から
## LEVER_MOVED 以上動くまでは使わない。基準は、場面に入ったとき(reset_to_start)と、キーで動かしたときの位置。
## 1 ステップごとの差でなく、基準からの差で見るので、ゆっくり動かしても効く。
func _update_throttle(delta: float) -> void:
	var keys := _axis(&"throttle_down", &"throttle_up")
	var lever := _lever()
	if keys != 0.0:
		_joy_throttle_active = false
		_joy_throttle_base = lever
		throttle = clampf(throttle + keys * THROTTLE_RATE * delta, 0.0, 1.0)
		return
	if absf(lever - _joy_throttle_base) > LEVER_MOVED:
		_joy_throttle_active = true
	if _joy_throttle_active:
		throttle = clampf(0.5 * (1.0 - lever), 0.0, 1.0)


func _process(delta: float) -> void:
	_update_look(delta)
	_update_view()


## 見回し。HAT(十字キーのボタン)とキー(A D S W)の入力を、視線の目標の角度にして、LOOK_RATE の速さで近づける。離すと正面に戻る。
## JP: 右が +、上が + の入力を、視線では 左が +(Basis の Y 軸まわりの正)にするので、符号を反転している。
func _update_look(delta: float) -> void:
	# JP: メニューを開いている間は、視線もその向きのまま止める(飛行の一時停止と同じ扱い)
	if not UiState.accepts_input():
		return
	var x := clampf(InputActions.joy_axis(&"joy_look_left", &"joy_look_right") + _axis(&"look_left", &"look_right"), -1.0, 1.0)
	var y := clampf(InputActions.joy_axis(&"joy_look_down", &"joy_look_up") + _axis(&"look_down", &"look_up"), -1.0, 1.0)
	look_yaw = move_toward(look_yaw, -x * LOOK_YAW_MAX, LOOK_RATE * delta)
	look_pitch = move_toward(look_pitch, y * LOOK_PITCH_MAX, LOOK_RATE * delta)


## 墜落した位置を、地面の少し上へ戻す(そのままだと、地面の下から見ることになる)。
func _rest_on_ground() -> void:
	var radial: Vector3 = ColonyPhysics.radial_at(flight.pos)
	# JP: 地形があるときは、床でなく地面(地形の高さ + 0.5 m)の上へ戻す。山腹で墜落して、地形の中から見続けないため
	var rest_alt: float = flight.ground_height() + 0.5
	if radial.length() > 1.0 and ColonyPhysics.altitude_at(flight.pos) < rest_alt:
		var r := radial.normalized() * (ColonyPhysics.RADIUS - rest_alt)
		flight.pos = Vector3(flight.pos.x, r.y, r.z)


## カメラと HUD を、機体の状態に合わせる。
## JP: カメラは、直前と現在の物理ステップの間を補う(150 m/s では 1 ステップで 2.5 m 進み、描画の周期と合わないと、ガクつく)。
func _update_view() -> void:
	var t := clampf(Engine.get_physics_interpolation_fraction(), 0.0, 1.0)
	var q: Quaternion = _prev_quat.slerp(flight.basis.get_rotation_quaternion(), t)
	# JP: 視線のずれは、機体の姿勢の上に重ねる(先に機体の上向きまわりに首を振り、次にその向きの右向きまわりに上下)
	var look := Basis(Vector3.UP, deg_to_rad(look_yaw)) * Basis(Vector3.RIGHT, deg_to_rad(look_pitch))
	camera.global_transform = Transform3D(Basis(q) * look, _prev_pos.lerp(flight.pos, t))
	var d: Dictionary = flight.flight_data()
	var g: float = fcs.measured_load(flight, d)
	max_g = maxf(max_g, g)
	hud.airspeed = d["speed"]
	hud.altitude = d["altitude_abs"]
	hud.radar_altitude = d["altitude"]
	hud.heading_deg = heading_deg()
	hud.pitch_deg = d["pitch_deg"]
	hud.roll_deg = d["roll_deg"]
	hud.fpm_offset_deg = _fpm_offset()
	hud.g_load = g
	hud.max_g = max_g
	hud.mach = d["mach"]
	hud.throttle = throttle
	hud.airbrake = flight.airbrake
	hud.stall_speed = _stall_speed(d, g)
	hud.mode_text = "CRASH" if flight.crashed else "NAV"      # 理由は flight.crash_reason
	hud.race_text = "RING %d/%d" % [race.passed, race.total()] if race != null else ""


## 失速速度 (m/s) の概算。表示用で、精度より計算の軽さを優先する(式 1 つ)。
## JP: V = √(2·m·g0·n / (ρ·S·CL_MAX))。n は翼が支える荷重(G0 = 9.81 を単位とした揚力 / 重量)で、引くと上がる。
## n の下限は、地球の 1G ではなく、今の位置の体感重力(felt_g。回転軸に近いほど小さい)。
## 水平飛行で支えるべき揚力が、局所の体感重力に比例するため。軸付近(無重力)では 0 に近づく。
## 空気の密度 ρ は flight_data の値(コロニーの遠心力による気圧の変化は小さく、そのまま使う)。
## CL_MAX は迎角制限(25°)付近の概算の固定値。マッハ・フラップの影響は無視する。
const STALL_CL_MAX := 1.6

func _stall_speed(d: Dictionary, load_g: float) -> float:
	var rho: float = d["rho"]
	if rho <= 0.0:
		return 0.0
	var n := maxf(load_g, float(d["felt_g"]))
	return sqrt(2.0 * flight.MASS * ColonyPhysics.SURFACE_GRAVITY * n / (rho * flight.Aero.WING_AREA * STALL_CL_MAX))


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


# --- エアレース -------------------------------------------------------------

## メニューでモードが変わったら、最初からやり直す(モードの切り替えで、リングが出る・消える)。
func _on_ui_changed() -> void:
	if UiState.game_mode != _applied_mode:
		_applied_mode = UiState.game_mode
		reset_to_start()


## モードに合わせて、リングを作り直す(通常飛行なら消す)。reset_to_start の先頭で呼ぶ。
func _setup_race() -> void:
	for n in _race_nodes:
		n.queue_free()
	_race_nodes.clear()
	race = null
	if UiState.game_mode != UiState.GameMode.AIR_RACE:
		return
	race = Race.new()
	race.load_default(ColonyPhysics)
	if _rings_root == null:
		_rings_root = Node3D.new()
		_rings_root.name = "Rings"
		add_child(_rings_root)
	for ring in race.rings:
		var mi := MeshInstance3D.new()
		var torus := TorusMesh.new()
		torus.inner_radius = race.radius                       # 輪の内側の穴 = 通過と判定する半径(輪に触れて見えるのに通過、を避ける)
		torus.outer_radius = race.radius + 2.0 * RING_TUBE
		torus.rings = 24
		torus.ring_segments = 8
		mi.mesh = torus
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var y: Vector3 = ring["normal"]
		var x := y.cross(Vector3.UP)
		if x.length() < 0.01:
			x = y.cross(Vector3.RIGHT)
		x = x.normalized()
		mi.transform = Transform3D(Basis(x, y, x.cross(y)), ring["pos"])
		_rings_root.add_child(mi)
		_race_nodes.append(mi)
	_refresh_rings()


## 通過したリングを消し、次に通るリングを明るくする。
func _refresh_rings() -> void:
	var nxt: int = race.next_index()
	for i in _race_nodes.size():
		var alive: bool = race.rings[i]["alive"]
		_race_nodes[i].visible = alive
		var mat := _race_nodes[i].material_override as StandardMaterial3D
		mat.albedo_color = RING_COLOR_NEXT if i == nxt else RING_COLOR_OTHER
