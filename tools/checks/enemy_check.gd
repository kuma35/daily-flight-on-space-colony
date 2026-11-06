extends SceneTree
## JP: 敵機(scripts/enemy_f16.gd)の巡回・追尾・攻撃を確かめる(headless で動く)。地形なし(平らな床)。
##
##   godot4 --headless --path . --script res://tools/checks/enemy_check.gd

const Enemy = preload("res://scripts/enemy_f16.gd")
const FCS = preload("res://scripts/f16_fcs.gd")
const DT := 1.0 / 60.0

var _failed := 0
var physics: Node
var _fcs


func _process(_delta: float) -> bool:
	physics = root.get_node("ColonyPhysics")
	# 迎角の表を作る(約 0.2 s)。敵機はこれを共有する
	var f0 = preload("res://scripts/f16_flight.gd").new(physics)
	_fcs = FCS.new()
	_fcs.prepare(f0)
	_test_patrol()
	_test_pursue_and_attack()
	_test_lose_and_return()
	_test_grace()
	_test_dive_recovery()
	_test_30hz_patrol()
	print("\n敵機のチェック: %s" % ("OK" if _failed == 0 else "NG(%d)" % _failed))
	quit(_failed)
	return true


func _expect(label: String, got, want) -> void:
	var ok: bool = got == want
	print("  %s %s  (%s)" % ["OK" if ok else "NG", label, str(got)])
	if not ok:
		_failed += 1


func _make(angle: float) -> RefCounted:
	var e = Enemy.new()
	e.setup(physics, _fcs, null, PackedFloat32Array(), angle, 0.0, 0.0)
	e.grace = 0.0                    # 検査では、出現の猶予なしで始める(猶予は _test_grace で別に確かめる)
	return e


func _test_patrol() -> void:
	print("-- 巡回(自機が遠い)--")
	var e = _make(120.0)
	var far: Vector3 = physics.surface_position(0.0, 0.0, 300.0)          # 反対側の遠く
	var min_alt := 1e9
	var max_alt := -1e9
	var min_speed := 1e9
	var max_ax := 0.0
	var max_dang := 0.0
	var wp_changes := 0
	var last_wp: int = e._wp
	for k in 60 * 300:                                                      # 300 秒
		e.step(DT, far)
		if k % 30 == 0:
			var d: Dictionary = e.flight.flight_data()
			min_alt = minf(min_alt, d["altitude_abs"])
			max_alt = maxf(max_alt, d["altitude_abs"])
			min_speed = minf(min_speed, d["speed"])
			max_ax = maxf(max_ax, absf(e.flight.pos.x))
			max_dang = maxf(max_dang, absf(wrapf(physics.angle_deg_at(e.flight.pos) - 120.0, -180.0, 180.0)))
		if e._wp != last_wp:
			wp_changes += 1
			last_wp = e._wp
		if not e.alive:
			break
	print("    高度 %.0f〜%.0f m(目標 %.0f)、最低速度 %.0f m/s、軸方向の最大 %.0f m、中心からの角度の最大 %.1f°、点の通過 %d 回" % [min_alt, max_alt, e.altitude, min_speed, max_ax, max_dang, wp_changes])
	_expect("300 秒飛んでも墜落しない", e.alive, true)
	_expect("巡回のまま(追尾しない)", e.state, Enemy.State.PATROL)
	_expect("高度は目標の −550 m〜+300 m に収まる(おおむね。ルーキーなので揺れる。低い側は、旋回で高度を失う)", min_alt > e.altitude - 550.0 and max_alt < e.altitude + 300.0, true)
	_expect("失速しない(最低速度 60 m/s 以上。旋回中の失速速度の目安 80 m/s 前後に近い)", min_speed > 60.0, true)
	_expect("オーバルを周回する(四隅の点を 3 回以上通過)", wp_changes >= 3, true)
	_expect("陸のセクタの近くにいる(中心から 40° 以内)", max_dang < 40.0, true)
	_expect("端の壁に当たらない(軸方向 ±14500 m 以内)", max_ax < 14500.0, true)


func _test_pursue_and_attack() -> void:
	print("-- 追尾と攻撃 --")
	var e = _make(120.0)
	for k in 120:                                                           # 2 秒、巡回
		e.step(DT, physics.surface_position(0.0, 0.0, 300.0))
	# 自機を、敵機の前方 1000 m・同じ高さに置く(視界に入る)
	var nose: Vector3 = e.flight.to_world(Vector3.RIGHT, e.flight.basis)
	var player: Vector3 = e.flight.pos + nose * 1000.0
	var dmg: float = e.step(DT, player)
	_expect("視界に入ると追尾する", e.state, Enemy.State.PURSUE)
	# 自機が静止していても、追尾して撃つ。10 秒間のダメージ
	var total: float = dmg
	var fired := false
	for k in 600:
		total += e.step(DT, player)
		fired = fired or e.firing
	print("    10 秒で自機に与えたダメージ %.1f %%、距離 %.0f m" % [total, e.flight.pos.distance_to(player)])
	_expect("撃ってくる", fired, true)
	_expect("自機にダメージが入る(0 より大きい)", total > 0.0, true)
	_expect("ルーキーなので 10 秒では撃墜されない(100 % 未満)", total < 100.0, true)
	_expect("まだ飛んでいる", e.alive, true)


func _test_lose_and_return() -> void:
	print("-- 見失って巡回へ戻る --")
	var e = _make(120.0)
	var nose: Vector3 = e.flight.to_world(Vector3.RIGHT, e.flight.basis)
	e.step(DT, e.flight.pos + nose * 1000.0)
	_expect("視界に入ると追尾", e.state, Enemy.State.PURSUE)
	var far: Vector3 = physics.surface_position(0.0, 0.0, 300.0)
	for k in 60 * 5:
		e.step(DT, far)
	_expect("見失って 5 秒では、まだ追尾", e.state, Enemy.State.PURSUE)
	for k in 60 * 8:
		e.step(DT, far)
	_expect("10 秒以上見失うと、巡回へ戻る", e.state, Enemy.State.PATROL)
	_expect("墜落していない", e.alive, true)


func _test_grace() -> void:
	print("-- 出現の猶予 --")
	var e = Enemy.new()
	e.setup(physics, _fcs, null, PackedFloat32Array(), 120.0, 0.0, 0.0)
	var nose: Vector3 = e.flight.to_world(Vector3.RIGHT, e.flight.basis)
	var player: Vector3 = e.flight.pos + nose * 800.0
	e.step(DT, player)
	_expect("出現してすぐは、自機が目の前にいても気づかない(巡回)", e.state, Enemy.State.PATROL)
	for k in int(Enemy.SPAWN_GRACE * 60.0) + 5:
		e.step(DT, e.flight.pos + e.flight.to_world(Vector3.RIGHT, e.flight.basis) * 800.0)
	_expect("猶予が過ぎると、気づいて追尾する", e.state, Enemy.State.PURSUE)


## 翼が水平のまま、地面から 450 m・ピッチ −70°・140 m/s で急降下している敵機が、地面に当たらずに引き起こす(critic の指摘 2026-11-06。
## 以前は「翼が水平な急降下」を背面と取り違えて引かず、墜落した)。
func _test_dive_recovery() -> void:
	print("-- 急降下からの引き起こし --")
	for pitch in [-30.0, -50.0, -70.0]:
		var e = _make(120.0)
		var pos: Vector3 = physics.surface_position(120.0, 0.0, 450.0)
		var up: Vector3 = physics.up_at(pos)
		var fwd := Vector3(1, 0, 0)
		var right: Vector3 = fwd.cross(up).normalized()
		var nose: Vector3 = fwd * cos(deg_to_rad(pitch)) + up * sin(deg_to_rad(pitch))
		e.flight.pos = pos
		e.flight.vel = nose * 140.0
		e.flight.basis = Basis(right, right.cross(nose), -nose)
		e.fcs.reset()
		var min_agl := 1e9
		for k in 60 * 25:
			e.step(DT, physics.surface_position(0.0, 0.0, 300.0))
			min_agl = minf(min_agl, e.flight.flight_data()["altitude"])
			if not e.alive:
				break
		print("    ピッチ %.0f° から: 地面からの最低高度 %.0f m" % [pitch, min_agl])
		_expect("ピッチ %.0f° の急降下から、墜落せずに引き起こす" % pitch, e.alive and e.respawn_count == 0, true)


## ゲームで使う 30 Hz(dt = 1/30)でも、巡回で墜落しない(戻しは許す)。
func _test_30hz_patrol() -> void:
	print("-- 30 Hz の巡回 --")
	var e = _make(120.0)
	var far: Vector3 = physics.surface_position(0.0, 0.0, 300.0)
	for k in 30 * 240:
		e.step(1.0 / 30.0, far)
	print("    240 秒: 生存 %s、戻し %d 回" % [str(e.alive), e.respawn_count])
	_expect("30 Hz で 240 秒巡回しても、生きている(巡回から外れたら戻される)", e.alive, true)
	# 戻したら、出現の猶予もやり直す
	e.grace = 0.0
	e._start_at(0, 1.0)
	_expect("戻す(出発点へ置く)と、出現の猶予が戻る", e.grace, Enemy.SPAWN_GRACE)
