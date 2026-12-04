extends SceneTree
## JP: F-16 のミサイル(scripts/f16_missile.gd)・レーダー(f16_radar.gd)と、場面・HUD の接続を確かめる(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/missile_check.gd
##
## 確かめること:
##  1. シーカー: 円錐(±10°・5 km)の中の標的を 0.7 秒追うとロック。外・遠い・選んだ標的が外なら捕捉しない。ロックしないと撃てない
##  2. 飛行: 燃焼中は加速し、尽きたあとは減速する。回転座標系で積分する。横加速度は上限を超えない
##  3. 命中: 前方をまっすぐ飛ぶ標的・旋回する標的に当たり、耐久 100 の標的は 1 発で壊れる。同時に 1 発
##  4. 外れ: 近くを真横に横切る標的は、シーカーが追い切れず外れる。地面・端の壁に当たると消える
##  5. フレア: 確率でロックを失う
##  6. レーダー: 前方 ±60°・10 km だけ探知。画面の座標(機首が上、右が +x)
##  7. 場面: 射撃練習で、Shift 相当の入力でロック → 発射 → バルーンが割れる。HUD の表示

const Missile = preload("res://scripts/f16_missile.gd")
const Radar = preload("res://scripts/f16_radar.gd")
const Weapons = preload("res://scripts/f16_weapons.gd")
const DT := 1.0 / 60.0

var _failed := 0
var physics: Node
var ui: Node


func _process(_delta: float) -> bool:
	physics = root.get_node("ColonyPhysics")
	ui = root.get_node("UiState")
	ui.cfg_path = "user://ui_check.cfg"
	_test_seeker()
	_test_flight()
	_test_hit()
	_test_miss()
	_test_flare()
	_test_radar()
	_test_kinds()
	_test_scene()
	print("\nミサイルのチェック: %s" % ("OK" if _failed == 0 else "NG(%d)" % _failed))
	quit(_failed)
	return true


func _expect(label: String, got, want) -> void:
	var ok: bool = got == want
	print("  %s %s  (%s)" % ["OK" if ok else "NG", label, str(got)])
	if not ok:
		_failed += 1


## 足元(角度 0)・高度 1000 m から、軸方向 +x へ、速度 150 m/s で飛ぶ機体。
func _plane() -> Dictionary:
	var pos: Vector3 = physics.surface_position(0.0, 0.0, 1000.0)
	return {"pos": pos, "vel": Vector3(150, 0, 0), "nose": Vector3.RIGHT}


## 機体の前方 ahead(m)・右 right(m)に、速度 vel の標的を 1 つ持つ Weapons。
func _weapons_with(pl: Dictionary, ahead: float, right: float, vel: Vector3, health := 100.0) -> RefCounted:
	var w = Weapons.new()
	var up: Vector3 = physics.up_at(pl["pos"])
	var r: Vector3 = Vector3.RIGHT.cross(up).normalized()
	w.add_target(pl["pos"] + Vector3.RIGHT * ahead + r * right, 8.0, health)
	w.targets[0]["vel"] = vel
	return w


## ロックするまでシーカーを進めて、発射する。
func _lock_and_fire(m, pl: Dictionary, w, selected := -1) -> bool:
	for k in 60:
		m.update_seeker(DT, pl["pos"], pl["nose"], w.targets, selected)
	return m.fire(pl["pos"], pl["vel"], pl["nose"])


## 標的を等速で動かしながら、ミサイルを最後まで飛ばす。turn_acc は標的の横加速度(m/s²。速度に垂直・水平)。戻り値: 横加速度の最大。
func _fly(m, w, seconds: float, turn_acc := 0.0) -> float:
	var worst := 0.0
	for k in int(seconds / DT):
		for t in w.targets:
			if turn_acc != 0.0:
				var v: Vector3 = t["vel"]
				var side: Vector3 = v.cross(physics.up_at(t["pos"])).normalized()
				t["vel"] = (v + side * turn_acc * DT).normalized() * v.length()
			t["pos"] += t["vel"] * DT
		m.step(DT, w.targets, physics, null, PackedFloat32Array())
		worst = maxf(worst, m.last_lateral)
		if not m.flying:
			break
	return worst


func _test_seeker() -> void:
	print("-- シーカー --")
	var pl := _plane()
	var w = _weapons_with(pl, 2000.0, 100.0, Vector3.ZERO)
	var m = _rdr()
	m.update_seeker(DT, pl["pos"], pl["nose"], w.targets, -1)
	_expect("円錐の中の標的を追う(まだロックでない)", [m.seeker, m.seeker_target], [Missile.Seeker.TRACK, 0])
	_expect("ロックの前は撃てない", [m.fire(pl["pos"], pl["vel"], pl["nose"]), m.count], [false, Missile.COUNT_MAX])
	for k in 45:
		m.update_seeker(DT, pl["pos"], pl["nose"], w.targets, -1)
	_expect("0.7 秒追うとロック", [m.seeker, m.can_fire()], [Missile.Seeker.LOCK, true])
	# 機首を 15° 振ると、円錐(±10°)から外れる
	var nose_off: Vector3 = Vector3.RIGHT.rotated(physics.up_at(pl["pos"]), deg_to_rad(15.0))
	m.update_seeker(DT, pl["pos"], nose_off, w.targets, -1)
	_expect("円錐の外では捕捉なし(ロックも外れる)", [m.seeker, m.seeker_target], [Missile.Seeker.NONE, -1])
	var far = _weapons_with(pl, 5500.0, 0.0, Vector3.ZERO)
	m.update_seeker(DT, pl["pos"], pl["nose"], far.targets, -1)
	_expect("5 km より遠い標的は捕捉しない", m.seeker, Missile.Seeker.NONE)
	# 標的 2 つ: 0 は円錐の中、1 は外。1 を選んでいると、0 を捕捉しない
	w.add_target(pl["pos"] + Vector3.RIGHT * 2000.0 + physics.up_at(pl["pos"]) * 1500.0, 8.0, 100.0)
	m.update_seeker(DT, pl["pos"], pl["nose"], w.targets, 1)
	_expect("選んだ標的が円錐の外なら、円錐の中の標的を追う", [m.seeker, m.seeker_target], [Missile.Seeker.TRACK, 0])
	# 標的 2 を、円錐の中で、標的 0 より機首から遠い向き(右 150 m → 上 250 m)に置く
	w.add_target(pl["pos"] + Vector3.RIGHT * 2000.0 + physics.up_at(pl["pos"]) * 250.0, 8.0, 100.0)
	m.update_seeker(DT, pl["pos"], pl["nose"], w.targets, -1)
	_expect("選んでいなければ、機首に一番近い標的を追う", m.seeker_target, 0)
	m.update_seeker(DT, pl["pos"], pl["nose"], w.targets, 2)
	_expect("選んだ標的が円錐の中なら、それを優先する(機首から遠くても)", m.seeker_target, 2)
	w.targets[2]["alive"] = false
	w.targets[0]["alive"] = false
	m.update_seeker(DT, pl["pos"], pl["nose"], w.targets, -1)
	_expect("壊れた標的は追わない", m.seeker, Missile.Seeker.NONE)
	var empty = _rdr()
	empty.count = 0
	var w2 = _weapons_with(pl, 2000.0, 0.0, Vector3.ZERO)
	empty.update_seeker(DT, pl["pos"], pl["nose"], w2.targets, -1)
	_expect("残数が 0 なら捕捉しない", empty.seeker, Missile.Seeker.NONE)


func _test_flight() -> void:
	print("-- 飛行(推力・抵抗・回転座標系)--")
	var pl := _plane()
	# 標的は遠く(4.5 km)を同じ向きに速く逃げる。追う間の速度を見る
	var w = _weapons_with(pl, 4500.0, 0.0, Vector3(700, 0, 0))
	var m = _rdr()
	_expect("ロックして発射できる", _lock_and_fire(m, pl, w), true)
	_expect("残数が 1 減り、飛んでいる", [m.count, m.flying, m.guided], [Missile.COUNT_MAX - 1, true, true])
	_expect("飛んでいる間は、次を撃てない(同時に 1 発)", m.can_fire(), false)
	var worst := 0.0
	var v_burn := 0.0
	for k in int(8.0 / DT):
		w.targets[0]["pos"] += w.targets[0]["vel"] * DT
		m.step(DT, w.targets, physics, null, PackedFloat32Array())
		worst = maxf(worst, m.last_lateral)
		if absf(m.age - Missile.BURN_TIME) < DT * 0.6:
			v_burn = m.vel.length()
	print("    燃焼の終わりの速度 %.0f m/s、8 秒後 %.0f m/s、横加速度の最大 %.1f G" % [v_burn, m.vel.length(), worst / 9.81])
	_expect("燃焼の終わりには 600 m/s 以上", v_burn > 600.0, true)
	_expect("推力が尽きたあとは減速する", m.vel.length() < v_burn - 50.0, true)
	_expect("横加速度は上限(30 G)を超えない", worst <= Missile.G_LIMIT + 0.01, true)
	_expect("軌跡(表示用)が残る", m.trail.size() > 10, true)
	# 誘導しないミサイルは、回転座標系の見かけの力で、直線から外れる
	var b = _rdr()
	var wb = _weapons_with(pl, 2000.0, 0.0, Vector3.ZERO)
	_lock_and_fire(b, pl, wb)
	wb.targets[0]["alive"] = false                 # 標的が消えた: 直進
	var up0: Vector3 = physics.up_at(pl["pos"])
	b.vel = (Vector3.RIGHT + up0 * 0.5).normalized() * 300.0     # 上向きの成分を持たせる(コリオリが効く)
	var start: Vector3 = b.pos
	var v0: Vector3 = b.vel
	for k in 120:
		b.step(DT, wb.targets, physics, null, PackedFloat32Array())
	var off: float = (b.pos - start).cross(v0.normalized()).length()
	_expect("標的が消えると誘導をやめる", b.guided, false)
	_expect("誘導なしでは、見かけの力で直線から外れる(2 秒で 5 m 以上)", off > 5.0, true)


func _test_hit() -> void:
	print("-- 命中 --")
	var pl := _plane()
	var w = _weapons_with(pl, 2500.0, 150.0, Vector3(125, 0, 0))
	var m = _rdr()
	_lock_and_fire(m, pl, w)
	_fly(m, w, 20.0)
	print("    飛行 %.1f 秒" % m.age)
	_expect("前方 2.5 km をまっすぐ飛ぶ標的に当たる", m.result, "HIT")
	_expect("耐久 100 の標的は、1 発(120)で壊れる", [w.targets[0]["alive"], w.targets[0]["health"]], [false, -20.0])
	_expect("当たったら、次を撃てる状態に戻る", m.flying, false)
	for k in int(Missile.RESULT_SHOW / DT) + 2:
		m.step(DT, w.targets, physics, null, PackedFloat32Array())
	_expect("結果の表示は、3 秒で消える", m.result, "")
	# 3G で旋回する標的(敵機の旋回の程度)
	var w3 = _weapons_with(pl, 3000.0, -200.0, Vector3(125, 0, 0))
	var m3 = _rdr()
	_lock_and_fire(m3, pl, w3)
	var worst := _fly(m3, w3, 20.0, 3.0 * 9.81)
	print("    3G 旋回の標的: 飛行 %.1f 秒、横加速度の最大 %.1f G" % [m3.age, worst / 9.81])
	_expect("3G で旋回する標的にも当たる", m3.result, "HIT")
	# 耐久の大きい標的は、壊れずに耐久だけ減る
	var wh = _weapons_with(pl, 2000.0, 0.0, Vector3.ZERO, 300.0)
	var mh = _rdr()
	_lock_and_fire(mh, pl, wh)
	_fly(mh, wh, 20.0)
	_expect("耐久 300 の標的は、当たっても壊れない(耐久 180)", [mh.result, wh.targets[0]["alive"], wh.targets[0]["health"]], ["HIT", true, 180.0])
	# 円周方向(スピンワード)へ逃げる標的: コリオリが大きい向きでも当たる
	var up: Vector3 = physics.up_at(pl["pos"])
	var spin: Vector3 = physics.spinward_at(pl["pos"])
	var pls := {"pos": pl["pos"], "vel": spin * 150.0, "nose": spin}
	var ws = Weapons.new()
	ws.add_target(pl["pos"] + spin * 1500.0 + up * 200.0, 8.0, 100.0)
	ws.targets[0]["vel"] = spin * 120.0
	var ms = _rdr()
	_lock_and_fire(ms, pls, ws)
	_fly(ms, ws, 20.0)
	_expect("周方向(スピンワード)の標的にも当たる", ms.result, "HIT")


func _test_miss() -> void:
	print("-- 外れ --")
	var pl := _plane()
	# 400 m 前方を、真横に 250 m/s で横切る標的: 視線が 25°/s より速く回り、シーカーが追い切れない
	var up: Vector3 = physics.up_at(pl["pos"])
	var side: Vector3 = Vector3.RIGHT.cross(up).normalized()
	var w = _weapons_with(pl, 400.0, 0.0, side * 250.0)
	var m = _rdr()
	_lock_and_fire(m, pl, w)
	_fly(m, w, 1.0)
	_expect("近くを真横に横切る標的は、追い切れずロックを失う", [m.flying, m.guided], [true, false])
	_fly(m, w, 30.0)
	_expect("外れたミサイルは、端の壁か寿命で消える(MISS)", [m.flying, m.result], [false, "MISS"])
	_expect("標的は無傷", w.targets[0]["health"], 100.0)
	# 地面: 下向きに飛ばすと、地面で消える
	var g = _rdr()
	var wg = _weapons_with(pl, 2000.0, 0.0, Vector3.ZERO)
	_lock_and_fire(g, pl, wg)
	wg.targets[0]["alive"] = false
	g.vel = -up * 300.0
	_fly(g, wg, 10.0)
	_expect("地面に当たると消える(高度 0 付近)", [g.result, physics.altitude_at(g.pos) < 10.0], ["MISS", true])


func _test_flare() -> void:
	print("-- フレア --")
	var rng := RandomNumberGenerator.new()
	rng.seed = 12345
	var lost := 0
	var n := 2000
	for k in n:
		var m = _rdr()
		m.flying = true
		m.guided = true
		if m.flare(rng):
			lost += 1
			if m.guided:
				_failed += 1
	print("    %d 回のうち %d 回(%.3f)" % [n, lost, float(lost) / float(n)])
	_expect("フレア 1 回でロックを失う割合は、約 0.12", absf(float(lost) / float(n) - Missile.FLARE_DECOY_PROB) < 0.03, true)
	var idle = _rdr()
	_expect("飛んでいないミサイルには効かない", idle.flare(rng), false)


func _test_radar() -> void:
	print("-- レーダー --")
	var pl := _plane()
	var pos: Vector3 = pl["pos"]
	var nose: Vector3 = pl["nose"]
	var up: Vector3 = physics.up_at(pos)
	var right: Vector3 = nose.cross(up).normalized()
	_expect("前方 8 km は探知", Radar.detects(pos, nose, pos + nose * 8000.0), true)
	_expect("前方 11 km は探知しない", Radar.detects(pos, nose, pos + nose * 11000.0), false)
	_expect("後ろは探知しない", Radar.detects(pos, nose, pos - nose * 2000.0), false)
	_expect("右 50° は探知、70° は探知しない", [
		Radar.detects(pos, nose, pos + nose.rotated(up, deg_to_rad(-50.0)) * 3000.0),
		Radar.detects(pos, nose, pos + nose.rotated(up, deg_to_rad(-70.0)) * 3000.0)], [true, false])
	var ahead: Vector2 = Radar.map_offset(physics, pos, nose, pos + nose * 3000.0)
	_expect("画面: 前方 3 km は、上へ 3 km", [absf(ahead.x) < 1.0, absf(ahead.y - 3000.0) < 1.0], [true, true])
	var side: Vector2 = Radar.map_offset(physics, pos, nose, pos + right * 300.0)
	_expect("画面: 右 300 m は、右へ約 300 m", [absf(side.x - 300.0) < 5.0, absf(side.y) < 5.0], [true, true])
	var back: Vector2 = Radar.map_offset(physics, pos, -nose, pos + nose * 3000.0)
	_expect("画面: 反対向き(-x)に飛ぶと、同じ標的は下へ 3 km", [absf(back.x) < 1.0, absf(back.y + 3000.0) < 1.0], [true, true])
	var turned: Vector2 = Radar.map_offset(physics, pos, right, pos + nose * 3000.0)
	_expect("画面: 右へ 90° 向くと、もとの前方の標的は左へ 3 km", [absf(turned.x + 3000.0) < 1.0, absf(turned.y) < 1.0], [true, true])
	var w = Weapons.new()
	w.add_target(pos + nose * 3000.0, 8.0, 100.0)
	w.add_target(pos - nose * 3000.0, 8.0, 100.0)
	w.add_target(pos + nose * 5000.0 + right * 500.0, 8.0, 100.0)
	w.add_target(pos + nose * 6000.0, 8.0, 100.0)
	w.targets[3]["alive"] = false
	var c: PackedVector3Array = Radar.contacts(physics, pos, nose, w.targets, 2, 0)
	_expect("点の一覧: 前方 2 つ + 後方 1 つ(壊れた標的は出ない)", c.size(), 3)
	_expect("種類: シーカーが追う標的 = 2、後方 = 0 + OUTSIDE、選んでいる標的 = 1", [c[0].z, c[1].z, c[2].z], [2.0, Radar.OUTSIDE, 1.0])


## 2 種類(2026-12-04): 赤外線 = 撃ちっぱなし・続けて撃てる、レーダー = 自機が捉えている間だけ誘導・同時に 1 発。
func _test_kinds() -> void:
	print("-- 赤外線とレーダー --")
	var pl := _plane()
	var up: Vector3 = physics.up_at(pl["pos"])
	var side: Vector3 = Vector3.RIGHT.cross(up).normalized()
	var m = Missile.new()
	_expect("満載は 赤外線 4・レーダー 2", [m.ir_count, m.rdr_count, m.count], [Missile.COUNT_IR, Missile.COUNT_RDR, 6])
	m.sel_kind = Missile.Kind.IR
	var w = _weapons_with(pl, 2500.0, 150.0, Vector3(125, 0, 0))
	w.add_target(pl["pos"] + Vector3.RIGHT * 3000.0 - side * 150.0, 8.0, 100.0)
	_expect("赤外線: 1 発目(標的 0)", _lock_and_fire(m, pl, w, 0), true)
	_expect("赤外線: 1 発目が飛んでいる間に、2 発目(標的 1)を撃てる", _lock_and_fire(m, pl, w, 1), true)
	_expect("赤外線: 2 発が飛ぶ・残り 2(レーダーは 2 のまま)", [m.flying_count(), m.ir_count, m.rdr_count, m.flying], [2, 2, 2, false])
	# 撃ったあと、射手は真横を向く(赤外線は照射に関係しない)
	for k in int(20.0 / DT):
		for t in w.targets:
			t["pos"] += t["vel"] * DT
		m.illuminate(pl["pos"], side, w.targets)
		m.step(DT, w.targets, physics, null, PackedFloat32Array())
		if m.flying_count() == 0:
			break
	_expect("赤外線: 射手が横を向いても、2 発とも当たる(撃ちっぱなし)", [w.targets[0]["alive"], w.targets[1]["alive"], m.result], [false, false, "HIT"])
	var w4 = _weapons_with(pl, 2000.0, 0.0, Vector3.ZERO, 10000.0)
	_lock_and_fire(m, pl, w4)
	_lock_and_fire(m, pl, w4)
	_expect("赤外線: 4 発撃つと、5 発目は出ない(残数 0)", [m.ir_count, _lock_and_fire(m, pl, w4)], [0, false])
	_expect("赤外線が 0 なら、捕捉もしない", m.seeker, Missile.Seeker.NONE)
	m.toggle_kind()
	_expect("切り替えでレーダーへ(レーダーの残数 2 で捕捉できる)", [m.sel_kind, _lock_and_fire(m, pl, w4), m.flying, m.rdr_count], [Missile.Kind.RDR, true, true, 1])
	_expect("レーダー: 飛んでいる間は、次を撃てない(同時に 1 発)", _lock_and_fire(m, pl, w4), false)
	# レーダー: 射手が標的を捉えている間は誘導、横を向くと LOST(戻らない)
	var r = _rdr()
	var wr = _weapons_with(pl, 2500.0, 150.0, Vector3(125, 0, 0))
	_lock_and_fire(r, pl, wr)
	for k in int(1.0 / DT):
		r.illuminate(pl["pos"], (wr.targets[0]["pos"] - pl["pos"]).normalized(), wr.targets)
		r.step(DT, wr.targets, physics, null, PackedFloat32Array())
	_expect("レーダー: 捉えている間は誘導する", [r.flying, r.guided], [true, true])
	r.illuminate(pl["pos"], side, wr.targets)
	r.step(DT, wr.targets, physics, null, PackedFloat32Array())
	_expect("レーダー: 射手が横を向くと、誘導を失う(LOST)", [r.flying, r.guided], [true, false])
	r.illuminate(pl["pos"], (wr.targets[0]["pos"] - pl["pos"]).normalized(), wr.targets)
	r.step(DT, wr.targets, physics, null, PackedFloat32Array())
	_expect("レーダー: 向き直しても、誘導は戻らない", r.guided, false)
	m.resupply()
	_expect("補給で 4・2 に戻る", [m.ir_count, m.rdr_count], [4, 2])
	m.reset()
	_expect("やり直しで、飛んでいる赤外線も消える", m.flying_count(), 0)
	# 補給で、撃つ種類も既定(赤外線)へ戻る(user 指示 2026-12-04)
	m.toggle_kind()
	m.resupply()
	_expect("補給で、撃つ種類が赤外線に戻る", m.sel_kind, Missile.Kind.IR)
	# 機体ごとの満載の数(F2。set_load)
	var ld = Missile.new()
	ld.set_load(8, 0)
	_expect("満載 8・0: 残数と表記(レーダーは出さない)", [ld.ir_count, ld.rdr_count, ld.count_text()], [8, 0, "[IR 8]"])
	ld.toggle_kind()
	_expect("片方しか積んでいなければ、切り替わらない", ld.sel_kind, Missile.Kind.IR)
	ld.set_load(0, 3)
	_expect("満載 0・3: 既定はレーダー", [ld.sel_kind, ld.count_text(), ld.is_full()], [Missile.Kind.RDR, "[RDR 3]", true])
	ld.set_load(0, 0)
	_expect("満載 0・0: 表記は空、捕捉しない", [ld.count_text(), ld.sel_count()], ["", 0])
	ld.set_load(20, -1)
	_expect("上限 8・下限 0 に収める", [ld.ir_max, ld.rdr_max], [8, 0])


func _test_scene() -> void:
	print("-- 場面(射撃練習)--")
	ui.game_mode = 2
	ui.weapons_load.clear()             # F-16 の MSL・GUN の数は既定(4・2・511)。利用者の ui.cfg の設定に左右されない
	var scene: Node3D = load("res://scenes/f16.tscn").instantiate()
	scene.use_dev_cfg = false
	scene.get_node("ColonyShell").terrain_dir = "user://terrain/__none__"
	root.add_child(scene)
	scene._update_view()
	_expect("HUD: GUN 511 [IR 4] RDR 2 DMG 0%(既定は赤外線)", scene.hud.extra_lines[0], "GUN 511 [IR 4] RDR 2 DMG 0%")
	_expect("レーダー画面とシーカーの円が出る", [scene.hud.radar_on, scene.hud.seeker_on], [true, true])
	_expect("レーダーに、前方のバルーンが映る", scene.hud.radar_contacts.size() > 0, true)
	# 機首を、先頭のバルーンへ向け続ける(場面の物理は回さず、シーカーだけ進める)
	var t0: Dictionary = scene.weapons.targets[0]
	var nose: Vector3 = (t0["pos"] - scene.flight.pos).normalized()
	Input.action_press(&"fire_missile")
	scene._physics_process(DT)
	Input.action_release(&"fire_missile")
	_expect("ロックの前に押しても、発射されない", [scene.missile.flying_count(), scene.missile.count], [0, 6])
	for k in 60:
		scene.missile.update_seeker(DT, scene.flight.pos, nose, scene.weapons.targets, -1)
	scene._update_view()
	_expect("ロックすると、HUD のシーカーが 2(LOCK)", [scene.hud.seeker_state, scene.hud.seeker_ready], [2, true])
	scene.missile.fire(scene.flight.pos, scene.flight.vel, nose)
	scene._update_view()
	_expect("発射(赤外線): 残数 5、HUD に MSL FLY", [scene.missile.count, scene.hud.extra_lines[0], scene.hud.extra_lines[2]], [5, "GUN 511 [IR 3] RDR 2 DMG 0%", "MSL FLY"])
	for k in 60 * 10:
		scene._physics_process(DT)                      # 機首はバルーンへ向いていないが、赤外線は撃ちっぱなしで追う
		if scene.missile.flying_count() == 0:
			break
	scene._update_view()
	_expect("バルーンに当たって割れる(消える)", [scene.missile.result, t0["alive"], scene._balloon_nodes[0].visible], ["HIT", false, false])
	_expect("HUD: BALLOON 1/12、MSL HIT", [scene.hud.extra_lines[1], scene.hud.extra_lines[2]], ["BALLOON 1/12", "MSL HIT"])
	scene._update_missile_visual()
	_expect("ミサイルを描くノードがある", [scene._missile_trail != null, scene._missile_body != null], [true, true])
	# 入力からの発射(レーダー): 場面の物理で、水平飛行のままロックできる標的を、機首の正面に置く
	scene.reset_to_start()
	_expect("やり直すと、残数は 6 に戻る", scene.missile.count, 6)
	var fe := InputEventAction.new()
	fe.action = &"msl_select"
	fe.pressed = true
	scene._unhandled_input(fe)
	scene._update_view()
	_expect("F で、レーダーに切り替わる(HUD の [ ] が移る)", [scene.missile.sel_kind, scene.hud.extra_lines[0]], [Missile.Kind.RDR, "GUN 511 IR 4 [RDR 2] DMG 0%"])
	var fwd: Vector3 = scene.flight.to_world(Vector3.RIGHT, scene.flight.basis)
	for t in scene.weapons.targets:
		t["alive"] = false
	scene.weapons.targets[0]["alive"] = true
	scene.weapons.targets[0]["pos"] = scene.flight.pos + fwd * 1500.0
	for k in 50:
		scene.weapons.targets[0]["pos"] = scene.flight.pos + scene.flight.to_world(Vector3.RIGHT, scene.flight.basis) * 1500.0
		scene._physics_process(DT)
	_expect("場面の物理で、正面の標的をロックする", scene.missile.seeker, 2)
	Input.action_press(&"fire_missile")
	scene._physics_process(DT)
	scene._physics_process(DT)
	_expect("発射の入力(Shift・ボタン 1)で撃てる", [scene.missile.flying, scene.missile.count], [true, 5])
	# 押したまま、前の発が消えてロックし直しても、次は出ない(押した瞬間だけ発射)。離して押し直すと出る
	scene.missile._finish("MISS")
	for k in 60:
		scene.weapons.targets[0]["pos"] = scene.flight.pos + scene.flight.to_world(Vector3.RIGHT, scene.flight.basis) * 1500.0
		scene._physics_process(DT)
	_expect("押し続けている間は、ロックし直しても次を撃たない", [scene.missile.seeker, scene.missile.flying, scene.missile.count], [2, false, 5])
	Input.action_release(&"fire_missile")
	scene._physics_process(DT)
	Input.action_press(&"fire_missile")
	scene._physics_process(DT)
	_expect("離して押し直すと、次を撃てる", [scene.missile.flying, scene.missile.count], [true, 4])
	Input.action_release(&"fire_missile")
	# 対戦: 一番近い敵機(自動で選ばれる)が後ろにいても、正面の敵機をロックして、撃墜できる
	ui.game_mode = 3
	scene.enemy_model_path = "user://models/__none__.glb"
	scene.reset_to_start()
	var e_back = scene._enemies[0]
	var e_front = scene._enemies[1]
	for k in 60:
		var f: Vector3 = scene.flight.to_world(Vector3.RIGHT, scene.flight.basis)
		e_back.flight.pos = scene.flight.pos - f * 800.0
		e_front.flight.pos = scene.flight.pos + f * 2000.0
		scene._physics_process(DT)
	_expect("対戦: 自動で選ばれるのは後ろの近い敵機、シーカーは正面の敵機をロック", [scene.weapons.selected, scene.missile.seeker_target, scene.missile.seeker], [0, 1, 2])
	scene._update_view()
	_expect("対戦: レーダーには距離内の敵機すべて(正面は種類 2 = シーカーが追っている)", [scene.hud.radar_contacts.size(), scene.hud.radar_contacts[1].z if scene.hud.radar_contacts.size() > 1 else -1.0], [3, 2.0])
	Input.action_press(&"fire_missile")
	for k in 60 * 10:
		var f2: Vector3 = scene.flight.to_world(Vector3.RIGHT, scene.flight.basis)
		e_back.flight.pos = scene.flight.pos - f2 * 800.0
		if e_front.alive:
			e_front.flight.pos = scene.flight.pos + f2 * 2000.0
		scene._physics_process(DT)
		if scene.missile.result != "":
			break
	Input.action_release(&"fire_missile")
	scene._update_view()
	_expect("対戦: ミサイル 1 発で敵機を撃墜(ENEMY 1/3)", [scene.missile.result, e_front.alive, e_front.visual.visible, scene.hud.extra_lines[1]], ["HIT", false, false, "ENEMY 1/3"])
	# 通常飛行では、レーダーもシーカーも出さない
	ui.game_mode = 0
	scene.reset_to_start()
	scene._update_view()
	_expect("通常飛行(標的なし)では、レーダー画面・シーカーを出さない", [scene.hud.radar_on, scene.hud.seeker_on], [false, false])
	root.remove_child(scene)
	scene.free()


## レーダーを選んだミサイル(2026-12-03 までの唯一の種類。前半の検査は、この 1 発の飛行を見る)。
func _rdr():
	var m = Missile.new()
	m.sel_kind = Missile.Kind.RDR
	return m
