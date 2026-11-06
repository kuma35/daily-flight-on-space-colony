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
const Weapons = preload("res://scripts/f16_weapons.gd")
const Enemy = preload("res://scripts/enemy_f16.gd")
const Visual = preload("res://scripts/aircraft_visual.gd")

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
## 射撃練習のバルーン: 数、出発点からの最初の距離(m)と間隔(m)、半径(m)、耐久(弾の数。ガン 1 発 = 1)。
const BALLOON_COUNT := 12
const BALLOON_FIRST := 700.0
const BALLOON_SPACING := 350.0
const BALLOON_RADIUS := 12.0          # 2026-11-06 に 6 m から 2 倍(ユーザー指示)
const BALLOON_HEALTH := 20.0
## バルーンを置く、地面(地形)からの最低の高さ(m)。
const BALLOON_CLEARANCE := 40.0
## 被弾の演出: 赤いフラッシュの濃さと消える速さ(1/s)、暗転の秒数。
const FLASH_ALPHA := 0.45
const FLASH_FADE := 1.5
const BLACKOUT_TIME := 0.4
## 曳光弾の描画: 色、尾の長さ(弾の速度 × この秒数 = 約 35 m)。
const TRACER_COLOR := Color(1.0, 0.85, 0.35)
const TRACER_TAIL := 0.03
## 敵機の当たり判定の半径(m。機体の全長の約半分)。被弾のフラッシュの強さ(1 回のダメージに比例。小さい連続の被弾でも赤くなる)。
const ENEMY_RADIUS := 8.0
const ENEMY_FLASH_MIN := 0.15
## 敵機の物理は、このステップ数に 1 回(dt はその倍)進める。敵機 1 機が 1 ステップで約 1.5 ms かかり(計測)、60 Hz で 3 機を回すと重いため。
## 30 Hz(2)にした(20 Hz でも結果は変わらなかったが、動きのなめらかさと、F16Flight.step の「1/60 s 以下」の約束に近づけるため)。
## 機ごとに回す番をずらして、負荷を均す。外観は、描画のたびに、位置・姿勢を外挿する(_update_enemy_visuals)。
const ENEMY_STEP_EVERY := 2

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
var weapons                           # F16Weapons(ガンと標的)
var damage := 0.0                     # 被弾のダメージ(%)。挙動は変えない。100 % 以上で暗転して初期位置へ戻る
var _balloon_nodes: Array[MeshInstance3D] = []
var _balloons_root: Node3D
var _flash: ColorRect
var _tracers: MeshInstance3D
var enemy_model_path := Visual.DEFAULT_MODEL      # 敵機の外観のファイル。差し替えるときは、ここか user://models/ のファイルを変える(AircraftVisual)
var _enemies: Array = []                           # EnemyF16(対戦モードのとき)
var _enemies_root: Node3D
var _enemy_tick := 0
var _enemy_template: Node3D                        # 読み込んだ外観(複製して使う)
var enemy_model_loaded := false                    # 外観のモデルを読めたか(読めなければ仮の形)
var _aim_body := Vector3.ZERO         # 着弾予想点を調べたときの、機体の座標での向き(x = 右、y = 上、z = 後ろ)
var _aim_serial_seen := -1
var _balloon_sel_shown := -2         # 色を付けた(選択中の)バルーンの番号。変わったら塗り直す
var _black: ColorRect
var _blackout := 0                    # 0 なし、1 暗くしている、2 明るく戻している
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
	if _enemy_template != null:
		_enemy_template.free()
		_enemy_template = null
	GravityState.set_source(GravityState.Source.FIXED)


func _ready() -> void:
	hud.vertical_fov_deg = camera.fov   # HUD の画角は、カメラの視野角(縦)と同じでないと、FPM とピッチスケールが景色からずれる
	_applied_mode = UiState.game_mode
	UiState.changed.connect(_on_ui_changed)
	_build_overlay()
	_build_tracers()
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
	elif event.is_action_pressed(&"target_next"):
		weapons.select_next(flight.pos)
	elif event.is_action_pressed(&"debug_hit_gun") and OS.is_debug_build():
		take_damage(10.0 * Weapons.GUN_DAMAGE)
	elif event.is_action_pressed(&"debug_hit_missile") and OS.is_debug_build():
		take_damage(Weapons.MISSILE_DAMAGE)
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
	damage = 0.0
	_blackout = 0                         # 途中の暗転・フラッシュは解く(暗転の終わりの reset は、直後に _blackout = 2 へ進める)
	_black.color.a = 0.0
	_flash.color.a = 0.0
	if weapons == null:
		weapons = Weapons.new()
	_setup_range(start)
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
	# 感度(メニュー): ジョイスティックの軸だけ、中央付近を緩くする(UiState.shape_stick)。キーのランプには掛けない(掛けると出だしが遅れるだけ)
	stick_pitch = clampf(UiState.shape_stick(InputActions.joy_axis(&"joy_push", &"joy_pull")) + _key_pitch, -1.0, 1.0)
	stick_roll = clampf(UiState.shape_stick(InputActions.joy_axis(&"joy_left", &"joy_right")) + _key_roll, -1.0, 1.0)
	pedal = clampf(UiState.shape_stick(InputActions.joy_axis(&"joy_yaw_left", &"joy_yaw_right")) + _key_pedal, -1.0, 1.0)
	_update_throttle(delta)
	flight.airbrake = InputActions.pressed(&"airbrake")      # 押している間だけ ON(メニュー中は OFF)
	flight.throttle = throttle
	fcs.update(flight, stick_pitch, stick_roll, pedal, delta)
	var p_before: Vector3 = flight.pos
	flight.step(delta)
	if race != null and not flight.crashed:
		if race.update(p_before, flight.pos) > 0:
			_refresh_rings()
	if not flight.crashed:
		var nose: Vector3 = flight.to_world(Vector3.RIGHT, flight.basis)
		var broke: int = weapons.step(delta, InputActions.pressed(&"fire_gun"), flight.pos, flight.vel, nose, ColonyPhysics, flight.terrain, flight.colliders)
		if broke > 0:
			_refresh_balloons()
	weapons.advance_bullets(delta, ColonyPhysics)
	_step_enemies(delta)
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
	_update_enemy_visuals()
	_update_look(delta)
	_update_view()
	_update_overlay(delta)
	_update_tracers()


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
	var lines := PackedStringArray(["GUN %d DMG %d%%" % [weapons.ammo, mini(floori(damage), 100)]])
	if UiState.game_mode == UiState.GameMode.VERSUS:
		lines.append("ENEMY %d/%d" % [weapons.alive_count(), weapons.targets.size()])
	elif not weapons.targets.is_empty():
		lines.append("BALLOON %d/%d" % [weapons.targets.size() - weapons.alive_count(), weapons.targets.size()])
	hud.extra_lines = lines
	_update_sight_hud()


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


# --- ガン・標的・被弾 -------------------------------------------------------

## 射撃練習のバルーンを作り直す(射撃練習でなければ消す)。出発点の前方に、少しずつずらして並べる。
func _setup_range(start: Dictionary) -> void:
	for n in _balloon_nodes:
		n.queue_free()
	_balloon_nodes.clear()
	for e in _enemies:
		if e.visual != null:
			e.visual.queue_free()
	_enemies.clear()
	weapons.targets.clear()
	weapons.reset()
	if UiState.game_mode == UiState.GameMode.VERSUS:
		_spawn_enemies()
		return
	if UiState.game_mode != UiState.GameMode.GUNNERY:
		return
	if _balloons_root == null:
		_balloons_root = Node3D.new()
		_balloons_root.name = "Balloons"
		add_child(_balloons_root)
	var heading: float = float(start["heading"])
	for k in BALLOON_COUNT:
		var d := BALLOON_FIRST + BALLOON_SPACING * float(k)
		var axial := float(start["axial"]) + heading * d
		if absf(axial) > 14500.0:
			break                                                   # 端の壁の手前まで(重ならないよう、はみ出す分は置かない)
		var da := 1.2 * sin(float(k) * 1.7)                         # 角度のずれ(度。1° ≒ 52 m)
		var dz := 30.0 * sin(float(k) * 2.3 + 1.0)                  # 高度のずれ(m)
		var angle := float(start["angle"]) + da
		var alt := float(start["altitude"]) + dz
		if shell != null and shell.terrain != null:
			alt = maxf(alt, shell.terrain.surface_altitude(angle, axial) + BALLOON_CLEARANCE)     # 山の中に置かない
		alt = maxf(alt, BALLOON_CLEARANCE)
		var pos: Vector3 = ColonyPhysics.surface_position(angle, axial, alt)
		weapons.add_target(pos, BALLOON_RADIUS, BALLOON_HEALTH)
		var mi := MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = BALLOON_RADIUS
		sphere.height = BALLOON_RADIUS * 2.0
		sphere.radial_segments = 16
		sphere.rings = 8
		mi.mesh = sphere
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = RING_COLOR_OTHER           # エアレースのリングと同じ色
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.position = pos
		_balloons_root.add_child(mi)
		_balloon_nodes.append(mi)


func _refresh_balloons() -> void:
	for i in _balloon_nodes.size():
		_balloon_nodes[i].visible = weapons.targets[i]["alive"]
	_balloon_sel_shown = -2
	_color_balloons()


## 選んでいるバルーンを、「次に通るリング」と同じ黄色にする(ほかはリングの色)。選択が変わったときだけ塗り直す。
func _color_balloons() -> void:
	if weapons.selected == _balloon_sel_shown:
		return
	_balloon_sel_shown = weapons.selected
	for i in _balloon_nodes.size():
		var mat := _balloon_nodes[i].material_override as StandardMaterial3D
		mat.albedo_color = RING_COLOR_NEXT if i == weapons.selected else RING_COLOR_OTHER


## 被弾。ダメージを足し、赤くフラッシュする。100 % 以上で暗転 → 初期位置へ戻す(挙動は変えない)。
func take_damage(percent: float) -> void:
	damage += percent
	# 1 回のダメージが大きいほど濃く(敵機の連射のような小さいダメージでも、最低限は赤くなる)
	_flash.color.a = maxf(_flash.color.a, clampf(ENEMY_FLASH_MIN + percent * 0.3, ENEMY_FLASH_MIN, FLASH_ALPHA))
	if damage >= 100.0 and _blackout == 0:
		_blackout = 1


## 画面全体の赤いフラッシュと暗転。HUD より手前、メニュー(layer 10)より奥。
func _build_overlay() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 5
	add_child(layer)
	_flash = ColorRect.new()
	_flash.color = Color(1.0, 0.0, 0.0, 0.0)
	_black = ColorRect.new()
	_black.color = Color(0.0, 0.0, 0.0, 0.0)
	for r in [_flash, _black]:
		r.set_anchors_preset(Control.PRESET_FULL_RECT)
		r.mouse_filter = Control.MOUSE_FILTER_IGNORE
		layer.add_child(r)


func _build_tracers() -> void:
	_tracers = MeshInstance3D.new()
	_tracers.mesh = ImmediateMesh.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = TRACER_COLOR
	_tracers.material_override = mat
	_tracers.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_tracers.top_level = true
	_tracers.extra_cull_margin = 16384.0          # 原点にある空のメッシュとして、視錐台の外に切られないように
	add_child(_tracers)


## 飛んでいる曳光弾を、尾を引く短い線として描く(曳光弾以外は描かない)。
func _update_tracers() -> void:
	var im := _tracers.mesh as ImmediateMesh
	im.clear_surfaces()
	if weapons.bullet_pos.is_empty() or flight.crashed:
		return
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	for i in weapons.bullet_pos.size():
		var p: Vector3 = weapons.bullet_pos[i]
		im.surface_add_vertex(p - weapons.bullet_vel[i] * TRACER_TAIL)
		im.surface_add_vertex(p)
	im.surface_end()


func _update_overlay(delta: float) -> void:
	_flash.color.a = move_toward(_flash.color.a, 0.0, FLASH_FADE * delta)
	if not UiState.accepts_input():
		return                                # メニュー中は暗転も止める(飛行が止まっているのに機体が戻らない)
	if damage >= 100.0 and _blackout != 1:
		_blackout = 1                         # 明るく戻している間に 100 % に達しても、もう一度暗転する
	if _blackout == 1:
		_black.color.a = move_toward(_black.color.a, 1.0, delta / BLACKOUT_TIME)
		if _black.color.a >= 1.0:
			reset_to_start()          # ダメージは 0 %、弾も満タン
			_black.color.a = 1.0      # reset_to_start が暗転を解くので、暗いまま明るく戻す段へ
			_blackout = 2
	elif _blackout == 2:
		_black.color.a = move_toward(_black.color.a, 0.0, delta / BLACKOUT_TIME)
		if _black.color.a <= 0.0:
			_blackout = 0


## 着弾予想点(CCIP)と、選んでいる標的の TD ボックスを、HUD に渡す。どちらも機軸からの角度(FPM と同じ)に、見回しの角度を足す
## (首を振ったとき、景色の中の標的・予想点に重なるように。FPM やピッチスケールは機軸に固定のまま)。
## CCIP は、軌跡を調べ直したときの、機体の座標での向き(_aim_body)を、今の姿勢で描く(機首と一緒に動く)。
func _update_sight_hud() -> void:
	hud.ccip_on = false
	hud.td_on = false
	hud.marker_deg = PackedVector2Array()
	_color_balloons()
	if flight.crashed:
		return
	var look := Vector2(look_yaw, -look_pitch)       # 視線が + 左・+ 上。機軸からの角度(+ 右・+ 上)での標的のずれは、視線の逆
	if weapons.aim_serial != _aim_serial_seen:
		_aim_serial_seen = weapons.aim_serial
		_aim_body = flight.basis.inverse() * (weapons.aim_point - flight.pos)
	if weapons.aim_valid and _aim_body.z < -1.0:
		hud.ccip_on = true
		hud.ccip_deg = Vector2(rad_to_deg(atan2(_aim_body.x, -_aim_body.z)), rad_to_deg(atan2(_aim_body.y, -_aim_body.z))) + look
		hud.ccip_kind = weapons.aim_kind
	if UiState.game_mode == UiState.GameMode.VERSUS:
		var inv2: Basis = flight.basis.inverse()
		var marks := PackedVector2Array()
		for i in weapons.targets.size():
			if i == weapons.selected or not weapons.targets[i]["alive"]:
				continue
			var m: Vector3 = inv2 * (weapons.targets[i]["pos"] - flight.pos)
			if m.z < -1.0:
				marks.append(Vector2(rad_to_deg(atan2(m.x, -m.z)), rad_to_deg(atan2(m.y, -m.z))) + look)
			else:
				var ms := Vector2(m.x, m.y)
				marks.append((ms.normalized() if ms.length() > 0.001 else Vector2(0.0, -1.0)) * 89.0)
		hud.marker_deg = marks
	if weapons.selected >= 0 and weapons.selected < weapons.targets.size():
		var to_target: Vector3 = weapons.targets[weapons.selected]["pos"] - flight.pos
		var c: Vector3 = flight.basis.inverse() * to_target
		var dist := to_target.length()
		hud.td_on = true
		hud.td_range_m = dist
		hud.td_closure_ms = (flight.vel - weapons.targets[weapons.selected]["vel"]).dot(to_target / maxf(dist, 0.001))     # 接近速度(近づくとき正)。標的の速度を引く
		if c.z < -1.0:
			hud.td_deg = Vector2(rad_to_deg(atan2(c.x, -c.z)), rad_to_deg(atan2(c.y, -c.z))) + look
		else:
			var side := Vector2(c.x, c.y)
			hud.td_deg = (side.normalized() if side.length() > 0.001 else Vector2(0.0, -1.0)) * 89.0       # 後ろ・真横: 枠の縁へ寄せる(真後ろは下)


# --- 敵機(対戦モード) ------------------------------------------------------

## 陸のセクタごとに、敵機を 1 機置く(SPECS/weapons.md)。外観は AircraftVisual(モデルが無ければ仮の形)。
func _spawn_enemies() -> void:
	if _enemies_root == null:
		_enemies_root = Node3D.new()
		_enemies_root.name = "Enemies"
		add_child(_enemies_root)
	if _enemy_template == null:
		var made: Dictionary = Visual.create(enemy_model_path)
		_enemy_template = made["node"]
		enemy_model_loaded = made["loaded"]
	for sector in ColonyPhysics.LAND_SECTORS:
		var angle := float(sector) * ColonyPhysics.SECTOR_DEGREES
		var e = Enemy.new()
		e.setup(ColonyPhysics, fcs, shell.terrain, props.colliders, angle, 0.0, _ground_max(angle))
		var node := _enemy_template.duplicate() as Node3D
		_enemies_root.add_child(node)
		e.visual = node
		node.transform = Transform3D(e.flight.basis, e.flight.pos)
		_enemies.append(e)
		weapons.add_target(e.flight.pos, ENEMY_RADIUS, Enemy.HEALTH)


## オーバルの範囲の、地面の最高の高さ(床から。m)。巡回の高度は、これの上 2000 ft。地形が無ければ 0。
func _ground_max(angle: float) -> float:
	var terrain = shell.terrain
	if terrain == null:
		return 0.0
	# 敵機は旋回でオーバルからはみ出す(軸方向に ±2500 m、角度に ±15° ほど)ので、広めに調べる
	var top := 0.0
	var a := -Enemy.OVAL_HALF_LENGTH - 2500.0
	while a <= Enemy.OVAL_HALF_LENGTH + 2500.0:
		for da in [-25.0, -12.0, 0.0, 12.0, 25.0]:
			top = maxf(top, terrain.ground_at(ColonyPhysics.surface_position(angle + da, a, 0.0)))
		a += 500.0
	return top


## 敵機を 1 物理ステップ進める。自機の弾で壊れた敵機は落とし、敵機の弾で自機がダメージを受ける。
func _step_enemies(delta: float) -> void:
	_enemy_tick += 1
	# 対戦では、標的を選んでいなければ(最初、撃墜したあと)、一番近い敵機を自動で選ぶ(ボックスと目印で、敵機の場所が分かるように)
	if UiState.game_mode == UiState.GameMode.VERSUS and weapons.selected < 0 and weapons.alive_count() > 0:
		weapons.select_next(flight.pos)
	for i in _enemies.size():
		var e = _enemies[i]
		var t: Dictionary = weapons.targets[i]
		if e.alive and not t["alive"]:
			e.destroy()                    # 自機の弾で、耐久が尽きた
		if not e.alive:
			t["alive"] = false
			if e.visual != null:
				e.visual.visible = false
			continue
		if (_enemy_tick + i) % ENEMY_STEP_EVERY != 0:
			continue                       # この機は、今回は回さない(次の回で、dt を倍にして進める)
		var dmg: float = e.step(delta * float(ENEMY_STEP_EVERY), flight.pos)
		if dmg > 0.0 and not flight.crashed:
			take_damage(dmg)
		e.last_step_frame = Engine.get_physics_frames()
		var step_dt: float = delta * float(ENEMY_STEP_EVERY)
		if t["vel"] != Vector3.ZERO:
			t["acc"] = (e.flight.vel - t["vel"]) / step_dt          # 旋回する敵機の予測に使う加速度
		t["pos"] = e.flight.pos
		t["vel"] = e.flight.vel
		if not e.alive:
			t["alive"] = false             # 地面などに衝突して墜落


## 敵機の外観を、描画のたびに、カメラと同じ時刻へ外挿する(物理は 30 Hz。そのままだと、近くで跳んで見える)。
## カメラ(自機)は、直前と今の物理ステップの間を、Engine.get_physics_interpolation_fraction() で補って描く(1 ステップ弱遅れる)。
## 敵機も同じ時刻 = (最新の物理フレーム − 1 + fraction) の位置へ、自分の状態の時刻(last_step_frame)から、位置 = 位置 + 速度 × 差、
## 姿勢 = 姿勢 × (角速度 × 差の回転)で外挿する(差が負なら、少し戻す)。
func _update_enemy_visuals() -> void:
	var frames := Engine.get_physics_frames()
	var frac := clampf(Engine.get_physics_interpolation_fraction(), 0.0, 1.0)
	var step_sec := 1.0 / float(Engine.physics_ticks_per_second)
	for e in _enemies:
		if e.visual == null or not e.alive:
			continue
		var dt := clampf((float(frames - 1 - e.last_step_frame) + frac) * step_sec, -0.1, 0.25)
		var basis: Basis = e.flight.basis
		var w: Vector3 = e.flight.omega_to_local(e.flight.omega)
		if w.length() > 1e-6:
			basis = basis * Basis(w.normalized(), w.length() * dt)
		e.visual.transform = Transform3D(basis, e.flight.pos + e.flight.vel * dt)
