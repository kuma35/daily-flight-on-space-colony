class_name F16Weapons
extends RefCounted
## F-16 のガン(M61 20 mm)と、標的(バルーン)の当たり判定。描画をしない(headless で検査できる)。
##
## JP: 弾道は、F-16 と同じ回転座標系で積分する(ColonyPhysics.acceleration_at = 遠心力 + コリオリ)ので、コロニーでは弾が曲がる。
## 空気抵抗は入れない。毎ステップ、機首の向きに撃った弾 1 発の軌跡(寿命 TRACE_TIME)を調べ、先に当たるのが標的なら、
## 「発射レート × そのステップの長さ」ぶんの弾が当たったことにする(1 発ずつ当てない簡易計算。SPECS/weapons.md)。
## 弾の飛行時間(最大 2.5 s)は無視する。建物・地形に先に当たる軌跡は、そこで止める。

const Collision = preload("res://scripts/colony_collision.gd")

## M61A1: 発射レート 6000 発/分、初速 1030 m/s(機体の速度に足す)、携行弾数 511。
const GUN_RATE := 100.0
const MUZZLE_SPEED := 1030.0
const AMMO_MAX := 511
## 弾 1 発のダメージ(%)と、ミサイル 1 発のダメージ(%)。自機が受けるときの値。調整する。
const GUN_DAMAGE := 1.0
const MISSILE_DAMAGE := 30.0
## 軌跡を調べる長さ(s)と刻み(s)。
const TRACE_TIME := 2.5
const TRACE_STEP := 0.05
## 建物の判定をまとめて調べる刻みの数(0.05 s × 5 = 0.25 s ぶん。約 300 m)。
const BUILDING_CHUNK := 5
## 軌跡を調べ直す間隔(物理ステップ)。引き金を引いている間、毎ステップでなく、この間隔で調べ、結果を使い回す(負荷)。
const RETRACE_EVERY := 3
## HUD に弾を出しておく時間(s)と、同時に出す弾の上限。発射レート 100 発/s × 2 s = 200 発。
const BULLET_LIFE := 2.0
const BULLET_MAX := 240

var ammo := AMMO_MAX
## 標的ごとの Dictionary: pos(Vector3)、radius(m)、health(耐久。弾 1 発 = GUN_DAMAGE が引かれる)、alive(bool)。
var targets: Array = []
## HUD に出す弾(表示専用。当たり判定は trace が決める)。1 発ずつ回転座標系で積分し、BULLET_LIFE 秒たったら消す。
var bullet_pos := PackedVector3Array()
var bullet_vel := PackedVector3Array()
var bullet_age := PackedFloat32Array()
## 撃っているか(最後のステップで弾が出たか)。
var firing := false
var _carry := 0.0           # 弾の端数(レート × dt が整数にならないぶん)
var _since_trace := 0       # 軌跡を調べてからのステップ数
var _cached_hit := -1       # 最後に調べた軌跡が当たった標的の番号


func reset() -> void:
	ammo = AMMO_MAX
	bullet_pos.clear()
	bullet_vel.clear()
	bullet_age.clear()
	firing = false
	_carry = 0.0
	_since_trace = RETRACE_EVERY
	_cached_hit = -1
	for t in targets:
		t["alive"] = true
		t["health"] = t["max_health"]


func add_target(pos: Vector3, radius: float, health: float) -> void:
	targets.append({"pos": pos, "radius": radius, "health": health, "max_health": health, "alive": true})


func alive_count() -> int:
	var n := 0
	for t in targets:
		if t["alive"]:
			n += 1
	return n


## 弾の軌跡を調べる。pos・vel は回転座標系での機体の位置・速度、nose は機首の向き。
## 戻り値: points(軌跡の点列)、hit(当たった標的の番号。無ければ -1)。physics は ColonyPhysics。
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
		var t_hit := _segment_target(a, q)
		if t_hit >= 0:
			pts.append(q)
			return {"points": pts, "hit": t_hit}
		var blocked := false
		if blocked_chunk_end >= 0 and Collision.segment_hit(colliders, a, q) >= 0:
			blocked = true
		if not blocked:
			blocked = physics.altitude_at(q) - (terrain.ground_at(q) if terrain != null else 0.0) <= 0.0
		pts.append(q)
		if blocked:
			break
	return {"points": pts, "hit": -1}


## 線分 a → b に最も近い生きている標的のうち、半径の中に入るものの番号(無ければ -1)。
func _segment_target(a: Vector3, b: Vector3) -> int:
	var best := -1
	var best_t := 2.0
	var ab := b - a
	var len2 := ab.length_squared()
	for i in targets.size():
		var t: Dictionary = targets[i]
		if not t["alive"]:
			continue
		var c: Vector3 = t["pos"]
		var u := 0.0 if len2 < 1e-9 else clampf((c - a).dot(ab) / len2, 0.0, 1.0)
		if a.lerp(b, u).distance_to(c) < float(t["radius"]) and u < best_t:
			best_t = u
			best = i
	return best


## 1 物理ステップぶん進める。trigger = 引き金を引いているか。戻り値: このステップで壊れた標的の数。
func step(dt: float, trigger: bool, pos: Vector3, vel: Vector3, nose: Vector3, physics: Node, terrain, colliders: PackedFloat32Array) -> int:
	firing = false
	if not trigger or ammo <= 0:
		_carry = 0.0
		_since_trace = RETRACE_EVERY          # 引き金を離したら、次に引いたときは最初に調べ直す
		return 0
	_carry += GUN_RATE * dt
	var rounds := mini(int(_carry), ammo)
	_carry -= float(int(_carry))
	if rounds <= 0:
		return 0
	firing = true
	ammo -= rounds
	_spawn_bullets(rounds, pos, vel, nose)
	_since_trace += 1
	if _since_trace >= RETRACE_EVERY:
		_since_trace = 0
		var r := trace(pos, vel, nose, physics, terrain, colliders)
		_cached_hit = r["hit"]
	var hit := _cached_hit
	if hit < 0 or not targets[hit]["alive"]:
		return 0
	var t: Dictionary = targets[hit]
	t["health"] = float(t["health"]) - float(rounds) * GUN_DAMAGE
	if float(t["health"]) <= 0.0:
		t["alive"] = false
		return 1
	return 0


## 撃った弾を HUD 用に出す。位置は機体、速度は機体の速度 + 初速。上限を超えたぶんは出さない(当たり判定には影響しない)。
func _spawn_bullets(rounds: int, pos: Vector3, vel: Vector3, nose: Vector3) -> void:
	var v := vel + nose.normalized() * MUZZLE_SPEED
	for i in rounds:
		if bullet_pos.size() >= BULLET_MAX:
			return
		bullet_pos.append(pos)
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
