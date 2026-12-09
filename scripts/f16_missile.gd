class_name F16Missile
extends RefCounted
## ゲームの MSL。シーカーの捕捉、発射、飛行(誘導)、命中の判定。描画をしない(headless で検査できる)。
##
## JP: SPECS/weapons.md の「ミサイル」。**ロックしているときだけ発射できる**(2026-11-12 ユーザー決定)。
## 2 種類(2026-12-04 user 指示。`sel_kind` で選んで撃つ。満載の数は機体ごとに F2 で決める(`set_load`。既定は F-16・F-4EJ が
## 赤外線 4・レーダー 2、ほかは 0。UiState.weapons_load_of)。補給・やり直しで、満載と、既定の種類(`default_kind`)に戻る):
## - 赤外線(IR。AIM-9 風): 撃ちっぱなし。発射後は自機の狙いと無関係に、ミサイル自身のシーカーで追う。続けて何発でも撃てる
##   (残数まで)。発射のたびに、このクラスを新しく作って `ir_flights` に入れ、飛ばす。
## - レーダー(RDR。AIM-7 風。2026-12-03 までの唯一のミサイル): 自機が標的を捉え続けている(射手の円錐 `SEEKER_HALF_ANGLE`・
##   `SEEKER_RANGE` の中にある)間だけ誘導する。外れたら直進(LOST。戻らない)。照射は、場面が毎ステップ `illuminate` で決める。
##   同時に飛ばせるのは 1 発(このインスタンス自身の `flying`)。
## どちらも熱源・電波を模擬せず、単純に標的(F16Weapons.targets の 1 つ)の位置を追う。
## 飛行は、弾と同じ回転座標系(ColonyPhysics.acceleration_at = 遠心力 + コリオリ)で積分する質点。姿勢は持たず、機軸は速度の向きとみなす。
## - 推力: BURN_TIME 秒だけ、速度の向きに加速する。尽きたあとは、慣性と空力の舵だけで飛ぶ(空気抵抗で減速し、曲がれる量も減る)。
## - 誘導: 比例航法(視線の回る速さ × 接近速度 × NAV_GAIN)。見かけの力(遠心力・コリオリ)の横成分は、舵で打ち消す(実物の重力バイアスに相当)。
## - 舵で出せる横加速度は、動圧(空気の密度 × 速度²)に比例し、G_LIMIT で頭打ち。曲がると、誘導抵抗で減速する。
## - シーカーは、首振りの角度(GIMBAL_MAX)と、視線の回る速さ(TRACK_RATE_MAX)に限りがあり、超えるとロックを失って直進する
##   (真横へ飛ぶビーム機動などで逸らせる程度の機動性)。
## - フレアは、1 回ごとに確率(FLARE_DECOY_PROB)でロックを失う(flare)。今は撒く機体が無い(ルーキーは使わない)。
## 数値は、どれも仮置き(実機で調整する)。

const Collision = preload("res://scripts/colony_collision.gd")
const Flight = preload("res://scripts/f16_flight.gd")

enum Seeker { NONE, TRACK, LOCK }
enum Kind { IR, RDR }

## 搭載数の既定(赤外線 4 + レーダー 2 = 合計 6。2026-12-04 user 決定。機体ごとの数は `set_load`)、1 種類の上限(F2 で選べる範囲)と、1 発のダメージ(標的の耐久から引く。敵機の耐久は 100 なので、当たれば撃墜。2026-11-12 ユーザー決定)。
const COUNT_IR := 4
const COUNT_RDR := 2
const COUNT_MAX := COUNT_IR + COUNT_RDR
const LOAD_MAX := 8
const DAMAGE := 120.0
## シーカー(発射前): 機首からの半角(度)、距離(m)、追い続けてロックになるまでの秒数。
const SEEKER_HALF_ANGLE := 10.0
const SEEKER_RANGE := 5000.0
const LOCK_TIME := 0.7
## 発射のとき、機体の速度に足す、機首の向きの速度(m/s)。
const LAUNCH_SPEED := 20.0
## ロケットモーター: 燃焼の秒数と、その間の加速度(m/s²。抵抗が無ければ 800 m/s の増速。抵抗こみでは、150 m/s で発射して、燃焼の終わりに 約 890 m/s)。
const BURN_TIME := 5.0
const BOOST_ACCEL := 160.0
## 空気抵抗の係数(1/m。減速 = DRAG_K × 密度の比 × 速度²。900 m/s で 約 41 m/s²)。
## 直径 127 mm・抗力係数 0.5・質量 75 kg の大雑把な見積もり。
const DRAG_K := 5.0e-5
## 比例航法の定数。
const NAV_GAIN := 3.0
## 舵で出せる横加速度: 速度 V_REF(m/s)・地表の密度で A_REF(m/s²)。動圧に比例。上限は G_LIMIT(m/s²)。
const V_REF := 600.0
const A_REF := 30.0 * 9.81
const G_LIMIT := 30.0 * 9.81
## 誘導抵抗: 出せる最大の横加速度で曲がるとき、その INDUCED 倍の減速(揚抗比 4 の想定)。横加速度の 2 乗に比例。
const INDUCED := 0.25
## シーカー(飛行中): 速度の向きから標的までの角度の上限(度)と、視線の回る速さの上限(度/s)。
## 近く(TRACK_RATE_NEAR m 未満)では、回る速さを見ない(当たる直前は、当たる軌道でも視線が速く回るため)。
const GIMBAL_MAX := 40.0
const TRACK_RATE_MAX := 25.0
const TRACK_RATE_NEAR := 150.0
## 近接信管: 標的の半径に、これ(m)を足した距離の内側を通れば命中。
const FUSE_RADIUS := 6.0
## 寿命(s)と、燃焼が終わったあと、これ(m/s)より遅くなったら消える速度。
const LIFE := 20.0
const MIN_SPEED := 120.0
## フレア 1 回で、ロックを失う確率。
const FLARE_DECOY_PROB := 0.12
## 表示用の軌跡: 何ステップに 1 点を残すか、点の数の上限。結果(HIT・MISS)を表示しておく秒数。
const TRAIL_EVERY := 2
const TRAIL_MAX := 150
const RESULT_SHOW := 3.0

## 満載の数(機体ごと。`set_load`)と、残数。
var ir_max := COUNT_IR
var rdr_max := COUNT_RDR
var ir_count := COUNT_IR
var rdr_count := COUNT_RDR
## 合計の残数。代入すると、赤外線から先に割り振る(検査用)。
var count: int:
	get: return ir_count + rdr_count
	set(v):
		ir_count = clampi(v, 0, ir_max)
		rdr_count = clampi(v - ir_count, 0, rdr_max)
## 撃つ種類(発射機として)。このインスタンスが飛ばす発の種類は `kind`(自身 = レーダー、`ir_flights` の各発 = 赤外線)。
var sel_kind := Kind.IR
var kind := Kind.RDR
## 飛んでいる赤外線の発(F16Missile。撃ちっぱなし)。
var ir_flights: Array = []
## レーダーの照射: 自機が標的を捉えているか(`illuminate`)。false のステップで、レーダーの発は誘導を失う。
var illuminated := true
## シーカーの状態と、追っている標的の番号(-1 = なし)。
var seeker := Seeker.NONE
var seeker_target := -1
var _lock_timer := 0.0
## 飛んでいるか、位置・速度(回転座標系)、経過秒、誘導しているか(false = ロックを失って直進)、標的の番号。
var flying := false
var pos := Vector3.ZERO
var vel := Vector3.ZERO
var age := 0.0
var guided := false
var target := -1
## 最後の発の結果("" / "HIT" / "MISS")と、出てからの秒数。last_lateral は、最後のステップの横加速度(m/s²。検査用)。
var result := ""
var result_age := 0.0
var last_lateral := 0.0
## 表示用の軌跡(古い順)。
var trail := PackedVector3Array()
var _trail_tick := 0
## 発射ごとの通し番号(リプレイの記録用。0 = まだ付けていない。`GameRange.snapshot()` が付ける。発射で 0 に戻す)。
var serial := 0


## 満載の数を決めて、満タンにする(機体の乗り換え・F2 で数を変えたとき)。各 0〜LOAD_MAX。
func set_load(ir: int, rdr: int) -> void:
	ir_max = clampi(ir, 0, LOAD_MAX)
	rdr_max = clampi(rdr, 0, LOAD_MAX)
	resupply()


## 満タンか(補給の判定)。
func is_full() -> bool:
	return ir_count >= ir_max and rdr_count >= rdr_max


## 既定の撃つ種類: 赤外線(積んでいなければ、レーダー)。
func default_kind() -> Kind:
	return Kind.IR if ir_max > 0 or rdr_max <= 0 else Kind.RDR


## ミサイルの残数を満タンにし、撃つ種類を既定へ戻す(空港で停止したときの補給。user 指示 2026-12-04)。
## 飛んでいるミサイル・シーカーは、そのまま。
func resupply() -> void:
	ir_count = ir_max
	rdr_count = rdr_max
	sel_kind = default_kind()


func reset() -> void:
	resupply()
	ir_flights.clear()
	illuminated = true
	seeker = Seeker.NONE
	seeker_target = -1
	_lock_timer = 0.0
	flying = false
	guided = false
	target = -1
	age = 0.0
	result = ""
	result_age = 0.0
	last_lateral = 0.0
	trail.clear()


## シーカーを外す(墜落中など)。
func drop_seeker() -> void:
	seeker = Seeker.NONE
	seeker_target = -1
	_lock_timer = 0.0


## 標的が、シーカーの円錐(機首から SEEKER_HALF_ANGLE)と距離の内にあるか。戻り値: 機首からの角度(度)。外なら -1。
func _in_cone(t: Dictionary, from: Vector3, nose: Vector3) -> float:
	if not t["alive"]:
		return -1.0
	var d: Vector3 = t["pos"] - from
	var dist := d.length()
	if dist > SEEKER_RANGE or dist < 1.0:
		return -1.0
	var off := rad_to_deg(acos(clampf(d.dot(nose) / dist, -1.0, 1.0)))
	return off if off <= SEEKER_HALF_ANGLE else -1.0


## 発射前のシーカーを 1 ステップ進める。from・nose は機体の位置・機首の向き(単位ベクトル)、selected は選んでいる標的(-1 = なし)。
## JP: 選んでいる標的が円錐の中にあれば、それを優先する。円錐の外(または、選んでいない)なら、円錐の中で機首に一番近い標的。
## (対戦では、一番近い敵機が自動で選ばれる。それが後ろにいても、正面の敵機を捕捉できるように。)
## 同じ標的を LOCK_TIME 秒追い続けると、ロック。残数が無いときは、捕捉しない。
func update_seeker(dt: float, from: Vector3, nose: Vector3, targets: Array, selected: int) -> void:
	var cand := -1
	if sel_count() > 0:
		if selected >= 0 and selected < targets.size() and _in_cone(targets[selected], from, nose) >= 0.0:
			cand = selected
		else:
			var best := 1e9
			for i in targets.size():
				var off := _in_cone(targets[i], from, nose)
				if off >= 0.0 and off < best:
					best = off
					cand = i
	if cand < 0:
		drop_seeker()
		return
	if cand != seeker_target:
		seeker_target = cand
		_lock_timer = 0.0
	_lock_timer += dt
	seeker = Seeker.LOCK if _lock_timer >= LOCK_TIME else Seeker.TRACK


## 選んでいる種類の残数。
func sel_count() -> int:
	return ir_count if sel_kind == Kind.IR else rdr_count


## 撃つ種類を切り替える(赤外線 ⇔ レーダー)。片方しか積んでいなければ、変えない。
func toggle_kind() -> void:
	if ir_max > 0 and rdr_max > 0:
		sel_kind = Kind.RDR if sel_kind == Kind.IR else Kind.IR


## 発射できるか(ロックしていて、選んでいる種類の残数があり、レーダーなら前の発が飛んでいない)。
func can_fire() -> bool:
	return seeker == Seeker.LOCK and sel_count() > 0 and (sel_kind == Kind.IR or not flying)


## 発射する。from・from_vel は機体の位置・速度、nose は機首の向き。発射できなければ false。
func fire(from: Vector3, from_vel: Vector3, nose: Vector3) -> bool:
	if not can_fire():
		return false
	if sel_kind == Kind.IR:
		ir_count -= 1
		var m = get_script().new()
		m.kind = Kind.IR
		m.ir_count = 0
		m.rdr_count = 0
		m._launch(from, from_vel, nose, seeker_target)
		ir_flights.append(m)
	else:
		rdr_count -= 1
		_launch(from, from_vel, nose, seeker_target)
	drop_seeker()                   # 次の発は、捕捉し直す
	return true


## 自身を、標的 tgt へ向けて飛ばし始める。
func _launch(from: Vector3, from_vel: Vector3, nose: Vector3, tgt: int) -> void:
	flying = true
	guided = true
	illuminated = true
	target = tgt
	pos = from
	vel = from_vel + nose.normalized() * LAUNCH_SPEED
	age = 0.0
	result = ""
	result_age = 0.0
	last_lateral = 0.0
	trail.clear()
	trail.append(pos)
	_trail_tick = 0
	serial = 0


## レーダーの照射: 自機(from・狙う向き aim)の円錐に、飛んでいるレーダーの発の標的が入っているか。毎ステップ、場面が呼ぶ。
func illuminate(from: Vector3, aim: Vector3, targets: Array) -> void:
	illuminated = flying and target >= 0 and target < targets.size() and _in_cone(targets[target], from, aim) >= 0.0


## 飛んでいる発の数(レーダー 0〜1 + 赤外線)。
func flying_count() -> int:
	return (1 if flying else 0) + ir_flights.size()


## 飛んでいる発(F16Missile)の一覧。描画・HUD 用。
func flights() -> Array:
	var out: Array = [self] if flying else []
	out.append_array(ir_flights)
	return out


## 飛んでいる発のどれかが誘導しているか。
func any_guided() -> bool:
	for m in flights():
		if m.guided:
			return true
	return false


## HUD の残数の表記。選んでいる種類を [ ] で囲む(例 "[IR 4] RDR 2")。積んでいない種類は出さない(両方無ければ "")。
func count_text() -> String:
	var parts := PackedStringArray()
	if ir_max > 0:
		parts.append(("[IR %d]" if sel_kind == Kind.IR else "IR %d") % ir_count)
	if rdr_max > 0:
		parts.append(("[RDR %d]" if sel_kind == Kind.RDR else "RDR %d") % rdr_count)
	return " ".join(parts)


## フレアが撒かれた。確率でロックを失う(失ったら true)。飛んでいない・誘導していないときは false。
func flare(rng: RandomNumberGenerator) -> bool:
	if not flying or not guided:
		return false
	if rng.randf() < FLARE_DECOY_PROB:
		guided = false
		return true
	return false


## 空気の密度の、地表との比(F16Flight.air_density と同じ式。等温で、回転軸に近いほど薄い)。
func _sigma(p: Vector3, physics: Node) -> float:
	var r: float = physics.radius_at(p)
	var w: float = physics.OMEGA
	var big_r: float = physics.RADIUS
	return exp(-w * w * (big_r * big_r - r * r) / (2.0 * Flight.GAS_R * Flight.TEMP))


func _finish(text: String) -> void:
	flying = false
	guided = false
	target = -1
	result = text
	result_age = 0.0


## 1 物理ステップ進める(自身のレーダーの発と、赤外線の発すべて)。戻り値: このステップで壊した標的の数。
## targets は F16Weapons.targets(pos・vel・radius・health・alive)。terrain は TerrainField(無ければ null)、colliders は建物の判定のデータ。
func step(dt: float, targets: Array, physics: Node, terrain, colliders: PackedFloat32Array) -> int:
	var kills := _step_self(dt, targets, physics, terrain, colliders)
	for i in range(ir_flights.size() - 1, -1, -1):
		var m = ir_flights[i]
		kills += m._step_self(dt, targets, physics, terrain, colliders)
		if not m.flying:
			result = m.result                                     # 最後の結果(HIT・MISS)を、発射機の表示へ
			result_age = 0.0
			ir_flights.remove_at(i)
	return kills


## 自身(1 発)を 1 物理ステップ進める。
func _step_self(dt: float, targets: Array, physics: Node, terrain, colliders: PackedFloat32Array) -> int:
	if not flying:
		if result != "":
			result_age += dt
			if result_age >= RESULT_SHOW:
				result = ""
		return 0
	age += dt
	var speed := vel.length()
	var dir := vel / maxf(speed, 0.001)
	var has_target: bool = target >= 0 and target < targets.size() and targets[target]["alive"]
	if not has_target:
		guided = false
	if kind == Kind.RDR and not illuminated:
		guided = false                                            # レーダー: 自機が標的を捉えていない(照射が切れた)。以後は直進
	var sigma := _sigma(pos, physics)
	var apparent: Vector3 = physics.acceleration_at(pos, vel)
	var lateral := Vector3.ZERO
	var avail := minf(A_REF * sigma * (speed / V_REF) * (speed / V_REF), G_LIMIT)
	if guided:
		var t: Dictionary = targets[target]
		var r: Vector3 = t["pos"] - pos
		var dist := maxf(r.length(), 0.001)
		var los := r / dist
		var vrel: Vector3 = t["vel"] - vel
		var los_rate := r.cross(vrel) / (dist * dist)             # 視線の回る角速度(rad/s)
		var gimbal := rad_to_deg(acos(clampf(los.dot(dir), -1.0, 1.0)))
		if gimbal > GIMBAL_MAX or (dist > TRACK_RATE_NEAR and rad_to_deg(los_rate.length()) > TRACK_RATE_MAX):
			guided = false                                        # シーカーが追い切れない: 以後は直進
		else:
			var closing := -vrel.dot(los)
			lateral = los_rate.cross(los) * (NAV_GAIN * closing)
			lateral -= apparent                                   # 見かけの力(遠心力・コリオリ)を打ち消す
			lateral -= dir * lateral.dot(dir)                     # 舵で出せるのは、速度に垂直な成分だけ
			if lateral.length() > avail:
				lateral = lateral.normalized() * avail
	last_lateral = lateral.length()
	var along := -DRAG_K * sigma * speed * speed
	if avail > 0.001:
		along -= INDUCED * last_lateral * last_lateral / avail
	if age <= BURN_TIME:
		along += BOOST_ACCEL
	var p0 := pos
	vel += (apparent + lateral + dir * along) * dt
	pos += vel * dt
	_trail_tick += 1
	if _trail_tick % TRAIL_EVERY == 0:
		if trail.size() >= TRAIL_MAX:
			trail.remove_at(0)
		trail.append(pos)
	# 近接信管: このステップの間に、標的(等速で動くとみなす)の近くを通ったか。誘導を失っていても、近くを通れば当たる
	if has_target:
		var t2: Dictionary = targets[target]
		var rel0: Vector3 = p0 - t2["pos"]
		var rel1: Vector3 = pos - (t2["pos"] + t2["vel"] * dt)
		var seg := rel1 - rel0
		var len2 := seg.length_squared()
		var u := 0.0 if len2 < 1e-9 else clampf(-rel0.dot(seg) / len2, 0.0, 1.0)
		if (rel0 + seg * u).length() < float(t2["radius"]) + FUSE_RADIUS:
			t2["health"] = float(t2["health"]) - DAMAGE
			_finish("HIT")
			if float(t2["health"]) <= 0.0:
				t2["alive"] = false
				return 1
			return 0
	# 地形・建物・端の壁に当たった、寿命、失速
	var blocked: bool = absf(pos.x) > physics.LENGTH * 0.5
	if not blocked:
		blocked = physics.altitude_at(pos) - (terrain.ground_at(pos) if terrain != null else 0.0) <= 0.0
	if not blocked and not colliders.is_empty():
		blocked = Collision.segment_hit(colliders, p0, pos) >= 0
	if blocked or age >= LIFE or (age > BURN_TIME and vel.length() < MIN_SPEED):
		_finish("MISS")
	return 0
