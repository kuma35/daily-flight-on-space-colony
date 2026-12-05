extends Node3D
## Game range: the game modes' targets (race rings, gunnery balloons, versus enemies) and the game GUN / MSL with their visuals and HUD values.
##
## JP: 遊び場(ゲームモードの標的と、ゲームの GUN・ゲームの MSL)。2026-12-03 に `f16_scene.gd` から切り出した
## (屋外のロボット・ビークルでも使うため。user 指示)。振る舞いは、切り出す前の F-16 と同じ。
## - モード: エアレース(リング)・射撃練習(バルーン)・対戦(敵機。`UiState.game_mode`)。
## - 撃つ側(射手)は、呼ぶ側が毎ステップ渡す: 位置・速度・狙う向き(`aim`。F-16 は機首、屋外は視線)。
## - HUD(`hud_f16.gd`)には、見る側の基準の姿勢(`view_basis`: 逆行列で x = 右・y = 上・-z = 前になる)と、
##   見回しの角度(`look`)で、着弾予想点・標的の枠・シーカー・レーダーを渡す。
## - 敵機が自機を狙うか(`enemies_attack`)。屋外のロボット・ビークルでは狙わない(user 指示 2026-12-03)。
## - 自機の被弾は、呼ぶ側の `on_player_hit`(Callable。引数 = ダメージ %)へ渡す。

const Race = preload("res://scripts/air_race.gd")
const Weapons = preload("res://scripts/f16_weapons.gd")
const Missile = preload("res://scripts/f16_missile.gd")
const Radar = preload("res://scripts/f16_radar.gd")
const Enemy = preload("res://scripts/enemy_f16.gd")
const Visual = preload("res://scripts/aircraft_visual.gd")
const SoundProfiles = preload("res://scripts/sound_profiles.gd")
## 爆発の大きさ(spawn_explosion の size。m)が、これ以上なら大きな爆発の音。
const EXPLOSION_LARGE_SIZE := 20.0
## シーカーの音のピッチ(レーダーは赤外線より低く)。
const SEEKER_PITCH := {0: 1.0, 1: 0.8}
## 撃ち始めの音(0.3 s)から、連射のループへ移るまでの秒数。
const GUN_START_LEN := 0.25

const RING_COLOR_NEXT := Color(1.0, 0.85, 0.1)
const RING_COLOR_OTHER := Color(0.2, 0.8, 1.0)
const RING_TUBE := 1.5
## 射撃練習のバルーン(既定の配置: 出発点の前方 BALLOON_FIRST から BALLOON_SPACING おき)
const BALLOON_COUNT := 12
const BALLOON_FIRST := 700.0
const BALLOON_SPACING := 350.0
const BALLOON_BURST := 0.75          # バルーン撃破の爆発の大きさ(バルーンの半径 × explosion_scale × これ。敵機の爆発より小さい)
const BALLOON_RADIUS := 12.0          # 2026-11-06 に 6 m から 2 倍(ユーザー指示)
const BALLOON_HEALTH := 20.0
## バルーンを置く、地面からの最低の高さ(m)
const BALLOON_CLEARANCE := 40.0
const TRACER_COLOR := Color(1.0, 0.85, 0.35)
const TRACER_TAIL := 0.03
const MISSILE_TRAIL_COLOR := Color(0.92, 0.92, 0.92)
## ミサイルの本体の箱(m。倍率 missile_scale を掛ける)
const MISSILE_BODY := Vector3(0.25, 0.25, 3.0)
## 煙を描き始める、発射位置からの距離(m。自機の近くは描かない)
const SMOKE_START_DIST := 200.0
## 敵機の爆発の大きさ(m。explosion_scale を掛ける)
const EXPLOSION_RADIUS := 30.0
## 煙の帯の幅(m。先頭 = ミサイル側・末尾。smoke_scale を掛ける)
const SMOKE_WIDTH_HEAD := 0.5
const SMOKE_WIDTH_TAIL := 1.6
const ENEMY_RADIUS := 8.0
## 敵機の物理は、ENEMY_STEP_EVERY 回に 1 回(機ごとに番をずらす)。外観は、描画のたびに外挿する(`update_visuals`)。
const ENEMY_STEP_EVERY := 2
## 敵機が狙わないとき(`enemies_attack` が false)に、敵機へ渡す自機の位置(遠く。巡回だけになる)
const FAR_AWAY := Vector3(0.0, 1.0e7, 0.0)

## 呼ぶ側が入れるもの
var hud                                 # HudF16(値を渡す先)
var camera: Camera3D                    # 煙の帯をカメラへ向ける
var terrain                             # TerrainField(無ければ null)
var colliders := PackedFloat32Array()   # 建物の判定のデータ
var enemy_fcs_provider: Callable        # 敵機(F-16)の FCS を返す(対戦のときだけ呼ぶ)
var enemies_attack := true              # 敵機が自機を狙い、撃つか
var on_player_hit: Callable             # 自機の被弾(ダメージ %)
var enemy_model_path := Visual.DEFAULT_MODEL      # 敵機の外観のファイル(無ければ自作のジェット機)

var weapons                             # F16Weapons(ゲームの GUN と標的)
var missile                             # F16Missile(シーカー・発射機・レーダーの発。赤外線の発は missile.ir_flights)
var race                                # AirRace(エアレースのとき)。それ以外は null
var enemy_model_loaded := false         # ファイルのモデルを読めたか(false = 自作のジェット機)
var _race_nodes: Array[MeshInstance3D] = []
var _rings_root: Node3D
var _balloon_nodes: Array[MeshInstance3D] = []
var _balloons_root: Node3D
var _tracers: MeshInstance3D
var _missile_trail: MeshInstance3D      # 1 発目の煙・本体(_msl_trails・_msl_bodies の 0 番)
var _missile_body: MeshInstance3D
var _msl_trails: Array[MeshInstance3D] = []     # 飛んでいる発の数だけ(足りなければ足す)
var _msl_bodies: Array[MeshInstance3D] = []
var _smoke_tex: ImageTexture
var _missile_held := false              # 発射のボタンを押し続けているか(押した瞬間だけ発射する)
## ゲームの GUN・MSL・リング・爆発の音(2026-12-05。`SPECS/sound.md`)。GUN は 撃ち始め → 連射のループ → 撃ち終わり。
var _gun := SoundProfiles.GUNS[SoundProfiles.DEFAULT_GUN]
var _gun_loop: Node
var _gun_start_player: AudioStreamPlayer      # 撃ち始めの音(早く離したら止める)
var _gun_firing := false
var _gun_time := 0.0                    # 撃ち始めてからの秒数(撃ち始めの音が終わるころ、ループへ)
var _seek_track: Node
var _seek_lock: Node
var _enemies: Array = []                # EnemyF16(対戦のとき)
var _enemies_root: Node3D
var _enemy_tick := 0
var _enemy_template: Node3D             # 読み込んだ外観(複製して使う)
var _aim_body := Vector3.ZERO           # 着弾予想点を調べたときの、見る側の座標での向き(x = 右、y = 上、z = 後ろ)
var _aim_serial_seen := -1
var _balloon_sel_shown := -2            # 色を付けた(選択中の)バルーンの番号。変わったら塗り直す


func _init() -> void:
	weapons = Weapons.new()
	missile = Missile.new()                # 撃つ種類の既定は赤外線(撃ちっぱなし)。F(msl_select)でレーダーへ


func _ready() -> void:
	_build_tracers()
	_seek_track = SoundManager.make_loop("seeker_track", "msl", self)
	_seek_lock = SoundManager.make_loop("seeker_lock", "msl", self)
	if _gun_loop == null:
		set_gun_sound(SoundProfiles.DEFAULT_GUN)


## ゲームの GUN の音の種類(`SoundProfiles.GUNS` の名前。機体の諸元の "sound" の "gun")。
func set_gun_sound(kind: String) -> void:
	_gun = SoundProfiles.GUNS.get(kind, SoundProfiles.GUNS[SoundProfiles.DEFAULT_GUN])
	if _gun_loop != null:
		_gun_loop.queue_free()
	_gun_loop = SoundManager.make_loop(str(_gun["loop"]), "gun", self)
	_gun_loop.volume_db = float(_gun["db"])
	_gun_firing = false


## GUN の音を、撃っているか(firing)に合わせる。撃ち始め → ループ → 撃ち終わり。素早い連打でも、鳴りっぱなしにならない。
func _update_gun_sound(delta: float, firing: bool) -> void:
	if firing and not _gun_firing:
		_gun_time = 0.0
		_gun_start_player = SoundManager.play(str(_gun["start"]), "gun", float(_gun["db"]))
	elif not firing and _gun_firing:
		# JP: 撃ち始めの音の枠は共有なので、終わった後は別の音に使い回される。まだ撃ち始めの音を鳴らしている間だけ止める
		if _gun_start_player != null and _gun_start_player.playing and _gun_time < GUN_START_LEN \
				and _gun_start_player.stream == SoundManager.stream(str(_gun["start"])):
			_gun_start_player.stop()
		_gun_start_player = null
		SoundManager.set_loop_active(_gun_loop, false)
		SoundManager.play(str(_gun["end"]), "gun", float(_gun["db"]))
	_gun_firing = firing
	if firing:
		_gun_time += delta
		SoundManager.set_loop_active(_gun_loop, _gun_time >= GUN_START_LEN)


## シーカーの音(探索中 = 低いうなり、ロック = 高い音)。MSL を選べないとき・撃てないときは止める。
func _update_seeker_sound() -> void:
	var s: int = missile.seeker if missile.sel_count() > 0 else Missile.Seeker.NONE
	SoundManager.set_loop_active(_seek_track, s == Missile.Seeker.TRACK)
	SoundManager.set_loop_active(_seek_lock, s == Missile.Seeker.LOCK)
	var pitch: float = SEEKER_PITCH.get(int(missile.sel_kind), 1.0)
	for p in [_seek_track, _seek_lock]:
		if p != null:
			p.pitch_scale = pitch
			p.volume_db = -12.0


## 音を全部止める(墜落中・場面を離れるとき)。
func stop_sounds() -> void:
	if _gun_firing:
		_update_gun_sound(0.0, false)
	SoundManager.set_loop_active(_seek_track, false)
	SoundManager.set_loop_active(_seek_lock, false)


func _exit_tree() -> void:
	if _enemy_template != null:
		_enemy_template.free()
		_enemy_template = null


# --- モードの準備 ----------------------------------------------------------

## エアレースのコースを作り直す(エアレースでなければ消す)。start_sector = 出発の希望のセクタ(無ければ -1)。
func setup_race(start_sector: int) -> void:
	for n in _race_nodes:
		n.queue_free()
	_race_nodes.clear()
	race = null
	if UiState.game_mode != UiState.GameMode.AIR_RACE:
		return
	race = Race.new()
	race.load_default(ColonyPhysics, terrain, start_sector)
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
	refresh_rings()


## 通過したリングを消し、次に通るリングを明るくする。
func refresh_rings() -> void:
	if race == null:
		return
	var nxt: Array = race.next_indices()
	for i in _race_nodes.size():
		var alive: bool = race.rings[i]["alive"]
		_race_nodes[i].visible = alive
		var mat := _race_nodes[i].material_override as StandardMaterial3D
		mat.albedo_color = RING_COLOR_NEXT if i in nxt else RING_COLOR_OTHER


## リングの通過(この物理ステップで p_before → p_after と動いた)。
func race_update(p_before: Vector3, p_after: Vector3) -> void:
	if race != null and race.update(p_before, p_after) > 0:
		refresh_rings()
		SoundManager.play("ring_pass", "ring", -4.0)


## 標的・敵機・リングを全部消す(屋外で OFF にしたとき)。弾・ミサイルは満タンに戻る。
func clear() -> void:
	stop_sounds()                         # OFF にした後は step_fire・drop_seeker が呼ばれないので、ここで止める(シーカー・GUN のループが残らない)
	for n in _race_nodes:
		n.queue_free()
	_race_nodes.clear()
	race = null
	_clear_targets()


func _clear_targets() -> void:
	for n in _balloon_nodes:
		n.queue_free()
	_balloon_nodes.clear()
	for e in _enemies:
		if e.visual != null:
			e.visual.queue_free()
	_enemies.clear()
	weapons.targets.clear()
	weapons.reset()
	missile.reset()                       # 標的を作り直すので、飛んでいるミサイルと捕捉も消す
	_missile_held = false
	_balloon_sel_shown = -2


## 射撃練習のバルーン・対戦の敵機を作り直す(どちらでもなければ消す)。弾・ミサイルは満タンに戻る。
## start = 出発 {angle, axial, altitude, heading}(バルーンの既定の配置に使う)。
func setup_range(start: Dictionary) -> void:
	_clear_targets()
	if UiState.game_mode == UiState.GameMode.VERSUS:
		_spawn_enemies()
		return
	if UiState.game_mode != UiState.GameMode.GUNNERY:
		return
	if _balloons_root == null:
		_balloons_root = Node3D.new()
		_balloons_root.name = "Balloons"
		add_child(_balloons_root)
	var spots: Array[Vector3] = _course_balloon_spots()
	if spots.is_empty():
		spots = _default_balloon_spots(start)
	for pos in spots:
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


## 都市ごとの設定(course.json)のバルーンの位置(全都市ぶん)。無ければ空。高さは、地面の高さ + agl。
func _course_balloon_spots() -> Array[Vector3]:
	var out: Array[Vector3] = []
	if terrain == null:
		return out
	for c in terrain.courses():
		for b in c["balloons"]:
			var alt: float = clampf(terrain.surface_altitude(float(b["angle"]), float(b["axial"])) + float(b["agl"]), BALLOON_CLEARANCE, ColonyPhysics.RADIUS - 100.0)
			out.append(ColonyPhysics.surface_position(float(b["angle"]), float(b["axial"]), alt))
	return out


## 設定が無いときの既定の配置: 出発点の前方に、少しずつずらして並べる。
func _default_balloon_spots(start: Dictionary) -> Array[Vector3]:
	var out: Array[Vector3] = []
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
		if terrain != null:
			alt = maxf(alt, terrain.surface_altitude(angle, axial) + BALLOON_CLEARANCE)     # 山の中に置かない
		alt = maxf(alt, BALLOON_CLEARANCE)
		out.append(ColonyPhysics.surface_position(angle, axial, alt))
	return out


func refresh_balloons() -> void:
	for i in _balloon_nodes.size():
		var alive: bool = weapons.targets[i]["alive"]
		if _balloon_nodes[i].visible and not alive:
			spawn_explosion(_balloon_nodes[i].global_position, visual_scale("explosion_scale") * BALLOON_RADIUS * BALLOON_BURST)     # 撃破した瞬間(見えていたものが消える)だけ
		_balloon_nodes[i].visible = alive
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


# --- 1 物理ステップ ----------------------------------------------------------

## 撃つ(1 物理ステップ)。pos・vel = 射手、aim = 狙う向き(単位)、gun = ゲームの GUN の引き金、msl = ゲームの MSL のボタン(押した瞬間だけ撃つ)。
## muzzle = 曳光弾を描き始める、射手からのずれ(描画だけ)。
func step_fire(delta: float, pos: Vector3, vel: Vector3, aim: Vector3, gun: bool, msl: bool, muzzle := Vector3.ZERO) -> void:
	weapons.muzzle_world = muzzle
	if weapons.step(delta, gun, pos, vel, aim, ColonyPhysics, terrain, colliders) > 0:
		refresh_balloons()
	_update_gun_sound(delta, weapons.firing)
	# ミサイル: シーカーの捕捉と、発射(押した瞬間だけ。ロックしているときだけ撃てる)
	missile.update_seeker(delta, pos, aim, weapons.targets, weapons.selected)
	missile.illuminate(pos, aim, weapons.targets)      # レーダーの発: 自機が標的を捉えている間だけ誘導
	if msl and not _missile_held:
		if missile.fire(pos, vel, aim):
			SoundManager.play("missile_launch", "msl", -2.0)
		else:
			SoundManager.play("ui_deny", "ui", -6.0)          # 撃てない(ロックしていない・積んでいない・撃ち尽くした)
	_missile_held = msl
	_update_seeker_sound()


## 撃てないとき(墜落中など): シーカーを外す。
func drop_seeker() -> void:
	missile.drop_seeker()
	missile.illuminated = false                       # 撃てない(墜落中・編集中など)= 照射も切れる
	_missile_held = false
	stop_sounds()


## ゲームの MSL・GUN の満載の数(機体ごと。F2 で決める。UiState.weapons_load_of)を入れて、満タンにする。
## load = (赤外線, レーダー, GUN の弾)。
func set_weapons_load(load: Vector3i) -> void:
	missile.set_load(load.x, load.y)
	weapons.set_ammo_max(load.z)


## F2 で数が変わったときだけ、入れ直す(関係のない設定の変更で、満タンに戻さない)。
func apply_weapons_load(load: Vector3i) -> void:
	if load != Vector3i(missile.ir_max, missile.rdr_max, weapons.ammo_max):
		set_weapons_load(load)


## HUD の先頭の行の、ゲームの GUN・MSL の数("GUN 511 [IR 4] RDR 2"。MSL を積んでいなければ "GUN 511")。
func weapons_text() -> String:
	var t: String = missile.count_text()
	return "GUN %d" % weapons.ammo + (" " + t if t != "" else "")


## 撃つゲームの MSL の種類を切り替える(赤外線 ⇔ レーダー。PC の F、Android の IR / RDR のボタン)。
func toggle_msl_kind() -> void:
	missile.toggle_kind()


## 飛んでいる弾(曳光弾)を進める。
func advance_bullets(delta: float) -> void:
	weapons.advance_bullets(delta, ColonyPhysics)


## 飛んでいるミサイルを進める(当たれば、バルーンを消す)。
func step_missile(delta: float) -> void:
	if missile.step(delta, weapons.targets, ColonyPhysics, terrain, colliders) > 0:
		refresh_balloons()


## 敵機を 1 物理ステップ進める。自機の弾で壊れた敵機は落とす。敵機の弾の命中は `on_player_hit` へ(enemies_attack のときだけ)。
## player_pos = 自機の位置、player_alive = 自機が生きているか(墜落中は被弾しない)。
func step_enemies(delta: float, player_pos: Vector3, player_alive: bool) -> void:
	_enemy_tick += 1
	# 対戦では、標的を選んでいなければ(最初、撃墜したあと)、一番近い敵機を自動で選ぶ(ボックスと目印で、敵機の場所が分かるように)
	if UiState.game_mode == UiState.GameMode.VERSUS and weapons.selected < 0 and weapons.alive_count() > 0:
		weapons.select_next(player_pos)
	for i in _enemies.size():
		var e = _enemies[i]
		var t: Dictionary = weapons.targets[i]
		if e.alive and not t["alive"]:
			e.destroy()                    # 自機の弾で、耐久が尽きた
		if not e.alive:
			t["alive"] = false
			if e.visual != null:
				if e.visual.visible:
					spawn_explosion(e.flight.pos)       # 撃墜・墜落した最初の 1 回
				e.visual.visible = false
			continue
		if (_enemy_tick + i) % ENEMY_STEP_EVERY != 0:
			continue                       # この機は、今回は回さない(次の回で、dt を倍にして進める)
		var dmg: float = e.step(delta * float(ENEMY_STEP_EVERY), player_pos if enemies_attack else FAR_AWAY)
		if dmg > 0.0 and player_alive and enemies_attack and on_player_hit.is_valid():
			on_player_hit.call(dmg / Weapons.GUN_DAMAGE * visual_scale("enemy_gun_damage"))     # dmg / GUN_DAMAGE = このステップの命中数の期待値
		e.last_step_frame = Engine.get_physics_frames()
		var step_dt: float = delta * float(ENEMY_STEP_EVERY)
		if t["vel"] != Vector3.ZERO:
			t["acc"] = (e.flight.vel - t["vel"]) / step_dt          # 旋回する敵機の予測に使う加速度
		t["pos"] = e.flight.pos
		t["vel"] = e.flight.vel
		if not e.alive:
			t["alive"] = false             # 地面などに衝突して墜落


# --- 敵機(対戦) ----------------------------------------------------------

## 陸のセクタごとに、敵機を 1 機置く(SPECS/weapons.md)。外観は AircraftVisual(既定は自作のジェット機)。
func _spawn_enemies() -> void:
	if _enemies_root == null:
		_enemies_root = Node3D.new()
		_enemies_root.name = "Enemies"
		add_child(_enemies_root)
	if _enemy_template == null:
		var made: Dictionary = Visual.create(enemy_model_path)
		_enemy_template = made["node"]
		enemy_model_loaded = made["loaded"]
	var enemy_fcs = enemy_fcs_provider.call()
	for sector in ColonyPhysics.LAND_SECTORS:
		var angle := float(sector) * ColonyPhysics.SECTOR_DEGREES
		var e = Enemy.new()
		e.setup(ColonyPhysics, enemy_fcs, terrain, colliders, angle, 0.0, _ground_max(angle))
		var node := _enemy_template.duplicate() as Node3D
		_enemies_root.add_child(node)
		e.visual = node
		node.set_meta(&"snd_engine", SoundManager.make_loop("jet_f16", "enemy", node, true))      # 敵機の音(位置つき。外観の子なので、一緒に動き・消える)
		node.set_meta(&"snd_gun", SoundManager.make_loop("gun_m61_loop", "enemy", node, true))
		node.transform = Transform3D(e.flight.basis, e.flight.pos)
		_enemies.append(e)
		weapons.add_target(e.flight.pos, ENEMY_RADIUS, Enemy.HEALTH)


## オーバルの範囲の、地面の最高の高さ(床から。m)。巡回の高度は、これの上 2000 ft。地形が無ければ 0。
func _ground_max(angle: float) -> float:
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


# --- 描画 ----------------------------------------------------------------

## 描画のたびに: 敵機の外観の外挿・曳光弾・ミサイル。show_tracers = 曳光弾を描くか(墜落中は描かない)。
func update_visuals(show_tracers := true) -> void:
	update_enemy_visuals()
	_update_tracers(show_tracers)
	update_missile_visual()


func _build_tracers() -> void:
	_tracers = _make_line_node(TRACER_COLOR)
	_smoke_tex = _make_smoke_texture()
	_add_missile_nodes()
	_missile_trail = _msl_trails[0]
	_missile_body = _msl_bodies[0]


## ミサイル 1 発分の煙の帯と本体を足す。
func _add_missile_nodes() -> void:
	var tr := _make_line_node(MISSILE_TRAIL_COLOR)
	(tr.material_override as StandardMaterial3D).vertex_color_use_as_albedo = true
	(tr.material_override as StandardMaterial3D).transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	(tr.material_override as StandardMaterial3D).cull_mode = BaseMaterial3D.CULL_DISABLED
	(tr.material_override as StandardMaterial3D).albedo_texture = _smoke_tex
	_msl_trails.append(tr)
	_msl_bodies.append(_make_box_node(MISSILE_BODY, Color(0.95, 0.95, 0.95)))


## 煙の帯に貼る、まだらな半透明のテクスチャ(小さい。ノイズ × 帯の縁へ薄れる)。処理は起動時に 1 回だけ。
func _make_smoke_texture() -> ImageTexture:
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.07
	noise.seed = 7
	var w := 32
	var h := 64
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		for x in w:
			var u := (float(x) + 0.5) / float(w) * 2.0 - 1.0          # 帯の幅方向 -1〜1
			var edge := clampf(1.0 - absf(u), 0.0, 1.0)
			var n := noise.get_noise_2d(float(x), float(y)) * 0.5 + 0.5
			var a := clampf((n * 2.2 - 0.3) * sqrt(edge) * 1.5, 0.0, 1.0)
			img.set_pixel(x, y, Color(1.0, 1.0, 1.0, a))
	return ImageTexture.create_from_image(img)


## 見た目だけの箱(陰影なし・影なし)。毎フレーム、位置・向き・大きさを置き直す。
func _make_box_node(box_size: Vector3, color: Color) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = box_size
	node.mesh = box
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	node.material_override = mat
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.top_level = true
	node.visible = false
	add_child(node)
	return node


## 設定値(GameSettings。無ければ既定)。見た目の倍率と、敵機のダメージに使う。
func visual_scale(key: String) -> float:
	var gs := get_node_or_null("/root/GameSettings")
	return float(gs.get_value(key)) if gs != null else float(GameSettings.ITEMS[key]["default"])


## 線を毎フレーム描き直すためのノード(ImmediateMesh。影なし・陰影なし)。
func _make_line_node(color: Color) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = ImmediateMesh.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	node.material_override = mat
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.top_level = true
	node.extra_cull_margin = 16384.0              # 原点にある空のメッシュとして、視錐台の外に切られないように
	add_child(node)
	return node


## 飛んでいるミサイルを描く(見た目だけ。2026-11-12 ユーザー: 小さくて見えない → 倍率つきの本体と、太い煙)。
## 本体は箱(倍率 missile_scale。炎は描かない)、煙はカメラに向く半透明のまだら帯(幅が末尾へ太くなり、薄く消える。smoke_scale)。
func update_missile_visual() -> void:
	var fl: Array = missile.flights()
	while _msl_bodies.size() < fl.size():
		_add_missile_nodes()
	for i in _msl_bodies.size():
		(_msl_trails[i].mesh as ImmediateMesh).clear_surfaces()
		_msl_bodies[i].visible = i < fl.size()
		if i < fl.size():
			_draw_missile(fl[i], _msl_bodies[i], _msl_trails[i].mesh as ImmediateMesh)


## 1 発(F16Missile)の本体と煙を描く。
func _draw_missile(m, body: MeshInstance3D, trail: ImmediateMesh) -> void:
	var mvel: Vector3 = m.vel
	var mpos: Vector3 = m.pos
	var dir: Vector3 = mvel.normalized() if mvel.length() > 0.1 else Vector3.FORWARD
	var up := Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.95 else Vector3.RIGHT
	var basis := Basis.looking_at(dir, up)
	var k := visual_scale("missile_scale")
	body.global_transform = Transform3D(basis.scaled(Vector3.ONE * k), mpos)
	var mtrail: PackedVector3Array = m.trail
	var n: int = mtrail.size()
	if n < 1:
		return
	# 発射位置から SMOKE_START_DIST より先の点だけ使う(先頭 = ミサイル本体の位置まで)
	var first := 0
	while first < n and mtrail[first].distance_to(mtrail[0]) < SMOKE_START_DIST:
		first += 1
	var pts := PackedVector3Array()
	for i in range(first, n):
		pts.append(mtrail[i])
	pts.append(mpos)
	if first >= n or pts.size() < 2:
		return
	var w := visual_scale("smoke_scale")
	var cam := camera.global_position if camera != null else mpos + Vector3.UP
	trail.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	for i in pts.size():
		var p: Vector3 = pts[i]
		var q: Vector3 = pts[i + 1] if i + 1 < pts.size() else p + dir
		var seg := (q - p).normalized() if (q - p).length() > 0.001 else dir
		var side: Vector3 = seg.cross(cam - p)
		side = side.normalized() if side.length() > 0.001 else basis.x
		var f := float(i) / float(pts.size() - 1)     # 0 = 末尾(古い)、1 = 先頭
		var half := lerpf(SMOKE_WIDTH_TAIL, SMOKE_WIDTH_HEAD, f) * w * 0.5
		var col := Color(1.0, 1.0, 1.0, lerpf(0.0, 1.0, sqrt(f)))
		var v := float(i) * 0.6
		trail.surface_set_color(col)
		trail.surface_set_uv(Vector2(0.0, v))
		trail.surface_add_vertex(p + side * half)
		trail.surface_set_color(col)
		trail.surface_set_uv(Vector2(1.0, v))
		trail.surface_add_vertex(p - side * half)
	trail.surface_end()


## 爆発(見た目だけ。敵機の撃墜・バルーンの撃破): 火の玉が膨らんで消え、煙の玉が少し遅れて大きく広がる。大きさ size(m)は、省略すると敵機用(explosion_scale。既定 2 倍)。
func spawn_explosion(at: Vector3, size := -1.0) -> void:
	var k := size if size > 0.0 else visual_scale("explosion_scale") * EXPLOSION_RADIUS
	if k >= EXPLOSION_LARGE_SIZE:
		SoundManager.play_at("explosion_large", "explosion", at, 6.0)
	else:
		SoundManager.play_at("explosion_small", "explosion", at, 3.0)
	for spec in [[Color(1.0, 0.55, 0.15, 0.9), 1.0, 0.9], [Color(0.25, 0.25, 0.25, 0.6), 1.6, 2.2]]:
		var node := MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = 1.0
		sphere.height = 2.0
		sphere.radial_segments = 12
		sphere.rings = 6
		node.mesh = sphere
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.albedo_color = spec[0]
		node.material_override = mat
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.top_level = true
		add_child(node)
		node.global_transform = Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * k * 0.15), at)
		var life: float = spec[2]
		var tw := node.create_tween().set_parallel(true)
		tw.tween_property(node, "scale", Vector3.ONE * k * float(spec[1]), life).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
		tw.tween_property(mat, "albedo_color:a", 0.0, life).set_ease(Tween.EASE_IN)
		tw.chain().tween_callback(node.queue_free)


## 飛んでいる曳光弾を、尾を引く短い線として描く(曳光弾以外は描かない)。
func _update_tracers(show := true) -> void:
	var im := _tracers.mesh as ImmediateMesh
	im.clear_surfaces()
	if weapons.bullet_pos.is_empty() or not show:
		return
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	for i in weapons.bullet_pos.size():
		var p: Vector3 = weapons.bullet_pos[i]
		# JP: 尾の長さは、飛んだ時間までに収める(撃った直後は、砲口から。機体の中を通らない)
		im.surface_add_vertex(p - weapons.bullet_vel[i] * minf(TRACER_TAIL, weapons.bullet_age[i]))
		im.surface_add_vertex(p)
	im.surface_end()


## 敵機の外観を、描画のたびに、カメラと同じ時刻へ外挿する(物理は 30 Hz。そのままだと、近くで跳んで見える)。
## カメラ(自機)は、直前と今の物理ステップの間を、Engine.get_physics_interpolation_fraction() で補って描く(1 ステップ弱遅れる)。
## 敵機も同じ時刻 = (最新の物理フレーム − 1 + fraction) の位置へ、自分の状態の時刻(last_step_frame)から、位置 = 位置 + 速度 × 差、
## 姿勢 = 姿勢 × (角速度 × 差の回転)で外挿する(差が負なら、少し戻す)。
func update_enemy_visuals() -> void:
	var frames := Engine.get_physics_frames()
	var frac := clampf(Engine.get_physics_interpolation_fraction(), 0.0, 1.0)
	var step_sec := 1.0 / float(Engine.physics_ticks_per_second)
	for e in _enemies:
		_update_enemy_sound(e)
		if e.visual == null or not e.alive:
			continue
		var dt := clampf((float(frames - 1 - e.last_step_frame) + frac) * step_sec, -0.1, 0.25)
		var basis: Basis = e.flight.basis
		var w: Vector3 = e.flight.omega_to_local(e.flight.omega)
		if w.length() > 1e-6:
			basis = basis * Basis(w.normalized(), w.length() * dt)
		e.visual.transform = Transform3D(basis, e.flight.pos + e.flight.vel * dt)


## 敵機の音: 生きている間はエンジン(スロットルでピッチ)、撃っている間は GUN。
func _update_enemy_sound(e) -> void:
	if e.visual == null:
		return
	var eng: Node = e.visual.get_meta(&"snd_engine", null)
	var gun: Node = e.visual.get_meta(&"snd_gun", null)
	SoundManager.set_loop_active(eng, e.alive)
	SoundManager.set_loop_active(gun, e.alive and e.firing)
	if eng != null:
		eng.pitch_scale = lerpf(0.6, 1.3, clampf(float(e.flight.throttle), 0.0, 1.0))
		eng.volume_db = 4.0


# --- HUD -----------------------------------------------------------------

## HUD の文字行(GUN・MSL の数・撃墜数・ミサイルの結果)。head = 先頭の行(F-16 は「GUN 511 [IR 4] RDR 2 DMG 0%」。`weapons_text()`)。
func hud_lines(head: String) -> PackedStringArray:
	var lines := PackedStringArray([head])
	if UiState.game_mode == UiState.GameMode.VERSUS:
		lines.append("ENEMY %d/%d" % [weapons.targets.size() - weapons.alive_count(), weapons.targets.size()])    # 撃墜数/全数(BALLOON と同じ)
	elif not weapons.targets.is_empty():
		lines.append("BALLOON %d/%d" % [weapons.targets.size() - weapons.alive_count(), weapons.targets.size()])
	var n: int = missile.flying_count()
	if n > 0:
		lines.append(("MSL FLY" if missile.any_guided() else "MSL LOST") + (" %d" % n if n > 1 else ""))
	elif missile.result != "":
		lines.append("MSL " + missile.result)
	return lines


## エアレースの HUD の文字("RING 通過数/全数"。エアレースでなければ空)。
func race_text() -> String:
	return "RING %d/%d" % [race.passed, race.total()] if race != null else ""


## 着弾予想点(CCIP)・選んでいる標的の TD ボックス・目印・シーカー・レーダーを、HUD に渡す。
## pos・vel = 射手、aim = 狙う向き(シーカーの円錐・レーダー)、view_basis = HUD の角度の基準(逆行列で x = 右・y = 上・-z = 前)、
## look = 見回しの角度(度。+ = 左・+ = 上。F-16 は機軸に固定の HUD に、景色の中の標的を重ねるため足す。屋外は 0)、alive = 自機が生きているか。
## CCIP は、軌跡を調べ直したときの、見る側の座標での向き(_aim_body)を、今の姿勢で描く(見る向きと一緒に動く)。
func update_hud(pos: Vector3, vel: Vector3, aim: Vector3, view_basis: Basis, look_yaw: float, look_pitch: float, alive: bool) -> void:
	hud.ccip_on = false
	hud.td_on = false
	hud.marker_deg = PackedVector2Array()
	hud.seeker_on = false
	hud.seeker_state = 0
	hud.radar_on = false
	_color_balloons()
	if not alive:
		return
	var look := Vector2(look_yaw, -look_pitch)       # 視線が + 左・+ 上。見る側の基準からの角度(+ 右・+ 上)での標的のずれは、視線の逆
	var inv: Basis = view_basis.inverse()
	_update_missile_hud(pos, aim, inv, look)
	if weapons.aim_serial != _aim_serial_seen:
		_aim_serial_seen = weapons.aim_serial
		_aim_body = inv * (weapons.aim_point - pos)
	if weapons.aim_valid and _aim_body.z < -1.0:
		hud.ccip_on = true
		hud.ccip_deg = Vector2(rad_to_deg(atan2(_aim_body.x, -_aim_body.z)), rad_to_deg(atan2(_aim_body.y, -_aim_body.z))) + look
		hud.ccip_kind = weapons.aim_kind
	if UiState.game_mode == UiState.GameMode.VERSUS:
		var marks := PackedVector2Array()
		for i in weapons.targets.size():
			if i == weapons.selected or not weapons.targets[i]["alive"]:
				continue
			var m: Vector3 = inv * (weapons.targets[i]["pos"] - pos)
			if m.z < -1.0:
				marks.append(Vector2(rad_to_deg(atan2(m.x, -m.z)), rad_to_deg(atan2(m.y, -m.z))) + look)
			else:
				var ms := Vector2(m.x, m.y)
				marks.append((ms.normalized() if ms.length() > 0.001 else Vector2(0.0, -1.0)) * 89.0)
		hud.marker_deg = marks
	if weapons.selected >= 0 and weapons.selected < weapons.targets.size():
		var to_target: Vector3 = weapons.targets[weapons.selected]["pos"] - pos
		var c: Vector3 = inv * to_target
		var dist := to_target.length()
		hud.td_on = true
		hud.td_range_m = dist
		hud.td_closure_ms = (vel - weapons.targets[weapons.selected]["vel"]).dot(to_target / maxf(dist, 0.001))     # 接近速度(近づくとき正)。標的の速度を引く
		if c.z < -1.0:
			hud.td_deg = Vector2(rad_to_deg(atan2(c.x, -c.z)), rad_to_deg(atan2(c.y, -c.z))) + look
		else:
			var side := Vector2(c.x, c.y)
			hud.td_deg = (side.normalized() if side.length() > 0.001 else Vector2(0.0, -1.0)) * 89.0       # 後ろ・真横: 枠の縁へ寄せる(真後ろは下)
	_update_race_td(pos, vel, inv, look)


## エアレース: 次に通るリング(コースが複数なら、いちばん近いもの)を、標的と同じ TD ボックスで囲む(user 指示 2026-12-04)。
## 順に通るのが決まりなので、R の手動の選択は無い(エアレースには標的が無く、R は何も選ばない)。
func _update_race_td(pos: Vector3, vel: Vector3, inv: Basis, look: Vector2) -> void:
	if race == null:
		return
	var best := -1
	var best_d := INF
	for i in race.next_indices():
		var d: float = (race.rings[i]["pos"] - pos).length()
		if d < best_d:
			best_d = d
			best = i
	if best < 0:
		return
	var to_ring: Vector3 = race.rings[best]["pos"] - pos
	var c: Vector3 = inv * to_ring
	hud.td_on = true
	hud.td_range_m = best_d
	hud.td_closure_ms = vel.dot(to_ring / maxf(best_d, 0.001))
	if c.z < -1.0:
		hud.td_deg = Vector2(rad_to_deg(atan2(c.x, -c.z)), rad_to_deg(atan2(c.y, -c.z))) + look
	else:
		var side := Vector2(c.x, c.y)
		hud.td_deg = (side.normalized() if side.length() > 0.001 else Vector2(0.0, -1.0)) * 89.0


## ミサイルのシーカー(円と、追っている標的のひし形)と、レーダー画面を、HUD に渡す。標的があるモード(射撃練習・対戦)だけ出す。
func _update_missile_hud(pos: Vector3, aim: Vector3, inv: Basis, look: Vector2) -> void:
	if weapons.targets.is_empty():
		return
	hud.radar_on = true
	hud.radar_range_m = Radar.SCOPE_RANGE
	hud.radar_half_angle_deg = Radar.HALF_ANGLE
	hud.radar_contacts = Radar.contacts(ColonyPhysics, pos, aim, weapons.targets, weapons.selected, missile.seeker_target)
	if missile.sel_count() <= 0:
		return
	hud.seeker_on = true
	hud.seeker_center_deg = look                     # シーカーの円錐は狙う向き。首を振ったら、景色の中の狙う向きに重ねる
	hud.seeker_radius_deg = Missile.SEEKER_HALF_ANGLE
	hud.seeker_state = missile.seeker
	hud.seeker_ready = missile.can_fire()
	if missile.seeker_target >= 0 and missile.seeker_target < weapons.targets.size():
		var c: Vector3 = inv * (weapons.targets[missile.seeker_target]["pos"] - pos)
		if c.z < -1.0:
			hud.seeker_deg = Vector2(rad_to_deg(atan2(c.x, -c.z)), rad_to_deg(atan2(c.y, -c.z))) + look
		else:
			hud.seeker_state = 0
