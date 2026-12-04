class_name F16Weapons
extends RefCounted
## F-16 のガン(M61 20 mm)と、標的(バルーン)の当たり判定。描画をしない(headless で検査できる)。
##
## JP: 弾道は、F-16 と同じ回転座標系で積分する(ColonyPhysics.acceleration_at = 遠心力 + コリオリ)ので、コロニーでは弾が曲がる。
## 空気抵抗は入れない。毎ステップ、機首の向きに撃った弾 1 発の軌跡(寿命 TRACE_TIME)を調べ、先に当たるのが標的なら、
## 「発射レート × そのステップの長さ」ぶんの弾が当たったことにする(1 発ずつ当てない簡易計算。SPECS/weapons.md)。
## 弾の飛行時間(最大 2.5 s)は、動く標的(敵機)の予測位置(等速 + 加速度)で考慮する(静止の標的では無関係)。建物・地形に先に当たる軌跡は、そこで止める。

const Collision = preload("res://scripts/colony_collision.gd")

## M61A1: 発射レート 6000 発/分、初速 1030 m/s(機体の速度に足す)、携行弾数 511。
const GUN_RATE := 100.0
const MUZZLE_SPEED := 1030.0
const AMMO_MAX := 511
## 自機のガン 1 発が標的に与えるダメージ(耐久に対する量)。調整する。敵機の弾・ミサイルが自機に与える量は GameSettings(enemy_gun_damage など)。
const GUN_DAMAGE := 1.0
## 軌跡を調べる長さ(s)と刻み(s)。
const TRACE_TIME := 2.5
const TRACE_STEP := 0.05
## 建物の判定をまとめて調べる刻みの数(0.05 s × 5 = 0.25 s ぶん。約 300 m)。
const BUILDING_CHUNK := 5
## 軌跡を調べ直す間隔(物理ステップ)。引き金を引いている間、毎ステップでなく、この間隔で調べ、結果を使い回す(負荷)。
const RETRACE_EVERY := 3
## 撃っていないとき(着弾予想点だけ)の調べ直しの間隔(物理ステップ)。標的が無ければ調べない。
const IDLE_RETRACE_EVERY := 6
## 標的の加速度の項を使う最長の時間(s)。
const PREDICT_ACC_TIME := 1.5
## 曳光弾: 何発に 1 発か(M61 の弾帯の曳光弾の割合の想定)、飛ばしておく時間(s)、同時に飛ばす数の上限。
## 発射レート 100 発/s ÷ 5 × 2.5 s = 50 発。
const TRACER_EVERY := 5
const BULLET_LIFE := 2.5
const BULLET_MAX := 80

## 満載の弾の数(機体ごと。F2 で決める。`set_ammo_max`。既定は AMMO_MAX = F-16)と、残り。
var ammo_max := AMMO_MAX
var ammo := AMMO_MAX
## 標的ごとの Dictionary: pos(Vector3)、vel(Vector3。動く標的(敵機)の速度。回転座標系。静止なら 0)、acc(Vector3。加速度。旋回する敵機の予測に使う。静止なら 0)、radius(m)、health(耐久。弾 1 発 = GUN_DAMAGE が引かれる)、alive(bool)。
var targets: Array = []
## 曳光弾(TRACER_EVERY 発に 1 発)。1 発ずつ回転座標系で積分し、BULLET_LIFE 秒たったら消す(表示専用。当たり判定は trace が決める)。
## 曳光弾以外の弾は、個別には計算せず、標的への当たり判定(trace)だけを行う。
var bullet_pos := PackedVector3Array()
var bullet_vel := PackedVector3Array()
var bullet_age := PackedFloat32Array()
## 撃っているか(最後のステップで弾が出たか)。
var firing := false
var _round_count := 0       # 撃った弾の通し番号(曳光弾を TRACER_EVERY 発に 1 発にするため)
var _carry := 0.0           # 弾の端数(レート × dt が整数にならないぶん)
## 着弾予想点(CCIP。ワールド座標): 標的を選んでいるときは、**弾の軌跡が標的(動くなら、その予測位置)に一番近づく点を、標的の今の位置の座標へ直した点**(標的に重ねれば当たる)。
## 選んでいないときは、弾が当たる所(標的・建物・地形。当たらなければ寿命の終点)。引き金を引いていなくても、標的があれば更新する。
## aim_kind: 0 = どこにも当たらない点(標的までの距離の点、または寿命の終点)、1 = 標的に当たる、2 = 建物・地形に当たる。
## aim_serial は、更新のたびに増える(呼び出し側が、そのときの機体の座標へ直して持つため)。
var aim_point := Vector3.ZERO
var aim_kind := 0
var aim_valid := false
var aim_serial := 0
## 選んでいる標的の番号(-1 = なし)。F-16 の TD ボックスの対象。
var selected := -1
var _order: Array[int] = []      # select_next が使う、距離順の写し
var _since_trace := RETRACE_EVERY       # 軌跡を調べてからのステップ数
var _cached_hit := -1       # 最後に調べた軌跡が当たった標的の番号


## 満載の弾の数を決めて、満タンにする(機体の乗り換え・F2 で数を変えたとき)。
func set_ammo_max(n: int) -> void:
	ammo_max = maxi(n, 0)
	ammo = ammo_max


## 弾薬だけ満タンにする(空港で停止したときの補給。標的・曳光弾は、そのまま)。
func resupply() -> void:
	ammo = ammo_max


func reset() -> void:
	ammo = ammo_max
	bullet_pos.clear()
	bullet_vel.clear()
	bullet_age.clear()
	firing = false
	_carry = 0.0
	_round_count = 0
	_since_trace = RETRACE_EVERY
	_cached_hit = -1
	aim_valid = false
	selected = -1
	_order.clear()
	for t in targets:
		t["alive"] = true
		t["health"] = t["max_health"]


func add_target(pos: Vector3, radius: float, health: float) -> void:
	targets.append({"pos": pos, "vel": Vector3.ZERO, "acc": Vector3.ZERO, "radius": radius, "health": health, "max_health": health, "alive": true})


func alive_count() -> int:
	var n := 0
	for t in targets:
		if t["alive"]:
			n += 1
	return n


## 弾の軌跡を調べる。pos・vel は回転座標系での機体の位置・速度、nose は機首の向き。
## 戻り値: points(軌跡の点列)、hit(当たった標的の番号。無ければ -1)、blocked(建物・地形に遮られて止まったか)。
## physics は ColonyPhysics。
## terrain は TerrainField(無ければ null)、colliders は建物の判定のデータ。
## JP: 負荷のため、建物の判定(全棟の総当たり)は、細かい刻み(TRACE_STEP)ではなく、BUILDING_CHUNK 刻みぶんの
## まとまり(弦)で調べる。まとまりが遮られたときだけ、そのまとまりの中を刻みごとに調べ直し、最初に遮られる刻みを探す。
func trace(pos: Vector3, vel: Vector3, nose: Vector3, physics: Node, terrain, colliders: PackedFloat32Array) -> Dictionary:
	# 先に、遮りを考えない軌跡の点を全部作る(安い)
	var path := PackedVector3Array()
	var p := pos
	var v := vel + nose.normalized() * MUZZLE_SPEED
	path.append(p)
	var steps := int(TRACE_TIME / TRACE_STEP)
	for k in steps:
		v += physics.acceleration_at(p, v) * TRACE_STEP
		p += v * TRACE_STEP
		path.append(p)
	var pts := PackedVector3Array()
	pts.append(path[0])
	var blocked_chunk_end := -1       # この番号の点までは、建物に遮られていない(まとまり単位)
	for k in steps:
		var a := path[k]
		var q := path[k + 1]
		# 建物: まとまりの先頭の刻みで、そのまとまり全体の弦を調べる
		if not colliders.is_empty() and k % BUILDING_CHUNK == 0:
			var end := mini(k + BUILDING_CHUNK, steps)
			blocked_chunk_end = end if Collision.segment_hit(colliders, a, path[end]) >= 0 else -1
		# 同じ刻みに標的と建物・地形があるときは、標的を優先する(1 刻みは約 50〜80 m。簡易)
		var t_hit := _segment_target(a, q, (float(k) + 0.5) * TRACE_STEP)
		if t_hit >= 0:
			pts.append(q)
			return {"points": pts, "hit": t_hit, "blocked": false}
		var blocked := false
		if blocked_chunk_end >= 0 and Collision.segment_hit(colliders, a, q) >= 0:
			blocked = true
		if not blocked:
			blocked = physics.altitude_at(q) - (terrain.ground_at(q) if terrain != null else 0.0) <= 0.0
		pts.append(q)
		if blocked:
			return {"points": pts, "hit": -1, "blocked": true}
	return {"points": pts, "hit": -1, "blocked": false}


## 標的の time 秒後の予測位置。等速直線に、加速度の項(旋回の分。長く外挿すると外れるので、PREDICT_ACC_TIME 秒までで頭打ち)を足す。
func _predict(t: Dictionary, time: float) -> Vector3:
	var ta := minf(time, PREDICT_ACC_TIME)
	return t["pos"] + t["vel"] * time + 0.5 * t["acc"] * ta * ta


## 線分 a → b(弾が t_mid の頃に飛ぶ区間)に最も近い生きている標的のうち、半径の中に入るものの番号(無ければ -1)。
func _segment_target(a: Vector3, b: Vector3, t_mid := 0.0) -> int:
	var best := -1
	var best_t := 2.0
	var ab := b - a
	var len2 := ab.length_squared()
	for i in targets.size():
		var t: Dictionary = targets[i]
		if not t["alive"]:
			continue
		# 動く標的(敵機)は、弾がこの刻みを飛ぶ時刻の位置(今の位置 + 速度 × 時刻。等速直線の予測)で調べる
		var c: Vector3 = _predict(t, t_mid)
		var u := 0.0 if len2 < 1e-9 else clampf((c - a).dot(ab) / len2, 0.0, 1.0)
		if a.lerp(b, u).distance_to(c) < float(t["radius"]) and u < best_t:
			best_t = u
			best = i
	return best


## 1 物理ステップぶん進める。trigger = 引き金を引いているか。戻り値: このステップで壊れた標的の数。
## JP: 着弾予想点(CCIP)のために、標的があるときは、引き金を引いていなくても、IDLE_RETRACE_EVERY ステップに 1 回、軌跡を調べる
## (撃っているときは RETRACE_EVERY)。標的が無く、撃ってもいないときは調べない。
func step(dt: float, trigger: bool, pos: Vector3, vel: Vector3, nose: Vector3, physics: Node, terrain, colliders: PackedFloat32Array) -> int:
	firing = false
	_since_trace += 1
	var need_aim := not targets.is_empty()
	var every := RETRACE_EVERY if trigger and ammo > 0 else IDLE_RETRACE_EVERY
	if (need_aim or (trigger and ammo > 0)) and _since_trace >= every:
		_since_trace = 0
		var r := trace(pos, vel, nose, physics, terrain, colliders)
		var points: PackedVector3Array = r["points"]
		_cached_hit = r["hit"]
		aim_kind = 1 if _cached_hit >= 0 else (2 if r["blocked"] else 0)
		var end := points[points.size() - 1]
		if selected >= 0 and selected < targets.size() and targets[selected]["alive"]:
			# 標的を選んでいる: 弾の軌跡が、標的(動くなら、その予測の位置)に一番近づく点を、標的の「今の位置」の座標へ直した点。
			# これを標的に重ねて撃てば、標的がその間に動いても、弾と標的が出会う(見越し射撃が要らない)
			var tt: Dictionary = targets[selected]
			var best_k := 0
			var best_d := 1e30
			for k in points.size():
				var dd: float = points[k].distance_to(_predict(tt, float(k) * TRACE_STEP))
				if dd < best_d:
					best_d = dd
					best_k = k
			aim_point = points[best_k] - (_predict(tt, float(best_k) * TRACE_STEP) - tt["pos"])
			if _cached_hit >= 0:
				aim_kind = 1
			elif r["blocked"] and best_k == points.size() - 1:
				aim_kind = 2                    # 標的に届く前に、建物・地形に遮られる
			else:
				aim_kind = 0
		else:
			aim_point = end
		aim_valid = true
		aim_serial += 1
	elif not need_aim and not (trigger and ammo > 0):
		aim_valid = false
	if selected >= targets.size() or (selected >= 0 and not targets[selected]["alive"]):
		selected = -1
	if not trigger or ammo <= 0:
		_carry = 0.0
		return 0
	_carry += GUN_RATE * dt
	var rounds := mini(int(_carry), ammo)
	_carry -= float(int(_carry))
	if rounds <= 0:
		return 0
	firing = true
	ammo -= rounds
	_spawn_bullets(rounds, pos, vel, nose)
	var hit := _cached_hit
	if hit < 0 or not targets[hit]["alive"]:
		return 0
	var t: Dictionary = targets[hit]
	t["health"] = float(t["health"]) - float(rounds) * GUN_DAMAGE
	if float(t["health"]) <= 0.0:
		t["alive"] = false
		if selected == hit:
			selected = -1
		return 1
	return 0


## 標的を、自機に近い順に 1 つずつ送って選ぶ(ジョイスティックのボタン、キー R)。最後の次は最初に戻る。
## 選んでいる標的が無い(または壊れた)ときは、一番近い標的を選ぶ。生きている標的が無ければ -1。
func select_next(from: Vector3) -> void:
	# 順は、最初に押したときの距離順の写しを使う(飛んで距離が変わっても、飛ばしたり往復したりしない)。一周したら取り直す
	if selected >= 0 and selected < targets.size() and targets[selected]["alive"] and _order.has(selected):
		var at := _order.find(selected)
		for k in range(at + 1, _order.size()):
			if targets[_order[k]]["alive"]:
				selected = _order[k]
				return
	_order.clear()
	for i in targets.size():
		if targets[i]["alive"]:
			_order.append(i)
	if _order.is_empty():
		selected = -1
		return
	_order.sort_custom(func(a: int, b: int) -> bool:
		return from.distance_squared_to(targets[a]["pos"]) < from.distance_squared_to(targets[b]["pos"]))
	selected = _order[0]


## 曳光弾の出る位置の、機体の中心からのずれ(世界座標。m)。**描画だけ**(当たり判定は変わらない)。既定は 0(機体の中心 = 一人称のカメラ)。
## JP: 三人称視点では、場面が毎ステップ、機体の砲口の位置(機体の向きで回したもの)を入れる(2026-11-20)。
## 弾の向きは、機軸の先 MUZZLE_CONVERGE m で、中心から撃った弾の道筋と交わるようにする(実機のガンの調整と同じ。左右にずれて見えるだけで、狙いは変わらない)。
var muzzle_world := Vector3.ZERO
const MUZZLE_CONVERGE := 500.0


## 撃った弾のうち、曳光弾だけを飛ばす。位置は機体(+ muzzle_world)、速度は機体の速度 + 初速。上限を超えたぶんは出さない(当たり判定には影響しない)。
func _spawn_bullets(rounds: int, pos: Vector3, vel: Vector3, nose: Vector3) -> void:
	var v := vel + nose.normalized() * MUZZLE_SPEED
	var start := pos + muzzle_world
	if muzzle_world != Vector3.ZERO:
		v -= muzzle_world / (MUZZLE_CONVERGE / MUZZLE_SPEED)         # 先の収束点(中心から撃った弾の、約 MUZZLE_CONVERGE m 先)へ向ける
	for i in rounds:
		_round_count += 1
		if _round_count % TRACER_EVERY != 0:
			continue                     # 曳光弾でない弾は、個別に計算しない
		if bullet_pos.size() >= BULLET_MAX:
			return
		bullet_pos.append(start)
		bullet_vel.append(v)
		bullet_age.append(0.0)


## 飛んでいる弾を 1 ステップ進める(回転座標系なので曲がる)。BULLET_LIFE を過ぎた弾は消す。引き金を離していても進める。
func advance_bullets(dt: float, physics: Node) -> void:
	var keep := 0
	for i in bullet_pos.size():
		var age := bullet_age[i] + dt
		if age >= BULLET_LIFE:
			continue
		var v := bullet_vel[i]
		v += physics.acceleration_at(bullet_pos[i], v) * dt
		bullet_vel[keep] = v
		bullet_pos[keep] = bullet_pos[i] + v * dt
		bullet_age[keep] = age
		keep += 1
	bullet_pos.resize(keep)
	bullet_vel.resize(keep)
	bullet_age.resize(keep)
