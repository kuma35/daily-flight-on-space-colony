extends SceneTree
## JP: F-16 のガン・バルーン・被弾の演出(scripts/f16_weapons.gd と f16_scene.gd の接続)を確かめる(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/weapons_check.gd
##
## 確かめること:
##  1. 弾道: 回転座標系なので、直線から外れて曲がる。撃たなければ弾は減らない
##  2. 発射レート: 1 秒撃つと 100 発減る。弾が尽きたら撃てない
##  3. 命中: 軌跡の上の標的は壊れる(耐久 20 = 弾 20 発 = 0.2 s)。軌跡から外れた標的は壊れない
##  4. 建物・地形に先に遮られる軌跡では、後ろの標的に当たらない
##  5. 射撃練習の場面: バルーン 12 個、HUD の表示、被弾(開発用の F9 は削除済み。同じ呼び出し)のダメージ・赤フラッシュ、100 % で暗転 → 初期位置・0 %

const Weapons = preload("res://scripts/f16_weapons.gd")
const Flight = preload("res://scripts/f16_flight.gd")
const DT := 1.0 / 60.0

var _failed := 0
var physics: Node
var ui: Node


func _process(_delta: float) -> bool:
	physics = root.get_node("ColonyPhysics")
	ui = root.get_node("UiState")
	ui.cfg_path = "user://ui_check.cfg"
	ui.weapons_load.clear()             # 機体ごとの数は既定(F-16 = GUN 511)。利用者の ui.cfg に左右されない
	_test_ballistics()
	_test_rate_and_ammo()
	_test_hit()
	_test_tracers()
	_test_aim_and_select()
	_test_moving_target()
	_test_blocked()
	_test_blocked_order()
	_test_scene()
	print("\nガン・被弾のチェック: %s" % ("OK" if _failed == 0 else "NG(%d)" % _failed))
	quit(_failed)
	return true


func _expect(label: String, got, want) -> void:
	var ok: bool = got == want
	print("  %s %s  (%s)" % ["OK" if ok else "NG", label, str(got)])
	if not ok:
		_failed += 1


## 足元(角度 0)・高度 300 m から、軸方向 +x へ、速度 150 m/s で飛ぶ機体。
func _plane() -> Dictionary:
	var pos: Vector3 = physics.surface_position(0.0, 0.0, 300.0)
	return {"pos": pos, "vel": Vector3(150, 0, 0), "nose": Vector3.RIGHT}


func _test_ballistics() -> void:
	print("-- 弾道 --")
	var w = Weapons.new()
	var pl := _plane()
	var r: Dictionary = w.trace(pl["pos"], pl["vel"], pl["nose"], physics, null, PackedFloat32Array())
	var pts: PackedVector3Array = r["points"]
	_expect("軌跡は 51 点(2.5 s ÷ 0.05 s + 始点)", pts.size(), 51)
	var straight: Vector3 = pl["pos"] + (pl["vel"] + pl["nose"] * Weapons.MUZZLE_SPEED) * Weapons.TRACE_TIME
	var off: float = pts[pts.size() - 1].distance_to(straight)
	_expect("回転座標系では直線から外れる(2.5 s で 5 m 以上)", off > 5.0, true)
	_expect("撃たなければ弾は減らない", [w.step(DT, false, pl["pos"], pl["vel"], pl["nose"], physics, null, PackedFloat32Array()), w.ammo], [0, Weapons.AMMO_MAX])


func _test_rate_and_ammo() -> void:
	print("-- 発射レートと弾数 --")
	var w = Weapons.new()
	var pl := _plane()
	for k in 60:
		w.step(DT, true, pl["pos"], pl["vel"], pl["nose"], physics, null, PackedFloat32Array())
	_expect("1 秒撃つと約 100 発減る", absi(Weapons.AMMO_MAX - w.ammo - 100) <= 1, true)
	_expect("撃っている", w.firing, true)
	w.ammo = 0
	w.step(DT, true, pl["pos"], pl["vel"], pl["nose"], physics, null, PackedFloat32Array())
	_expect("弾が尽きたら撃てない", [w.ammo, w.firing], [0, false])


func _test_hit() -> void:
	print("-- 命中 --")
	var pl := _plane()
	var w = Weapons.new()
	var pts: PackedVector3Array = w.trace(pl["pos"], pl["vel"], pl["nose"], physics, null, PackedFloat32Array())["points"]
	w.add_target(pts[20], 6.0, 20.0)                                   # 軌跡の上
	w.add_target(pts[20] + Vector3(0, 0, 200), 6.0, 20.0)              # 軌跡から 200 m 外れた所
	var broke := 0
	for k in 15:                                                        # 20 発ぶんが要る(0.2 s)。端数の揺れを見て 0.25 s
		broke += w.step(DT, true, pl["pos"], pl["vel"], pl["nose"], physics, null, PackedFloat32Array())
	_expect("軌跡の上の標的は壊れる(0.2 s)", [w.targets[0]["alive"], broke], [false, 1])
	_expect("外れた標的は無傷", [w.targets[1]["alive"], w.targets[1]["health"]], [true, 20.0])
	_expect("残りの標的は 1", w.alive_count(), 1)
	w.reset()
	_expect("reset で標的も弾も戻る", [w.alive_count(), w.ammo], [2, Weapons.AMMO_MAX])


## 曳光弾は砲口(機体の中心からのずれ)から出て、機軸と平行に飛ぶ(収束させない。描画だけ。当たり判定は変えない)。
func _test_muzzle_offset() -> void:
	print("-- 砲口の位置 --")
	var pl := _plane()
	var off := Vector3(-0.7, 0.0, -2.5)
	var c = Weapons.new()                                               # 中心から
	var m = Weapons.new()                                               # 砲口から
	m.muzzle_world = off
	for _k in 6:                                                        # 1 発目の曳光弾が出るまで(5 発に 1 発)
		c.step(DT, true, pl["pos"], pl["vel"], pl["nose"], physics, null, PackedFloat32Array())
		m.step(DT, true, pl["pos"], pl["vel"], pl["nose"], physics, null, PackedFloat32Array())
	_expect("曳光弾が出ている", c.bullet_pos.size() > 0 and m.bullet_pos.size() == c.bullet_pos.size(), true)
	_expect("砲口から出る(始点 = 機体の位置 + ずれ)", (m.bullet_pos[0] as Vector3).is_equal_approx(pl["pos"] + off), true)
	_expect("中心から撃った弾は、機体の位置から(既定は変わらない)", (c.bullet_pos[0] as Vector3).is_equal_approx(pl["pos"]), true)
	_expect("砲口の弾の速度は、中心の弾と同じ(機軸と平行)", (m.bullet_vel[0] as Vector3).is_equal_approx(c.bullet_vel[0]), true)
	# 砲口の定数は、Godot の局所軸(x 右・y 上・z 後ろ)。機体軸(x 前・y 右・z 下)に直して、前方・左側・中心より下か確かめる(2026-12-11 に軸を取り違えて、右の翼の前縁から出た)
	var fl = Flight.new()
	var scene_script: Script = load("res://scripts/f16_scene.gd")       # preload だと、起動前の自動読み込み(ColonyPhysics)が無くてコンパイルできない
	var b: Vector3 = fl.to_body(scene_script.get_script_constant_map()["GUN_MUZZLE_BODY"])
	_expect("砲口は機体の中心より前(%.2f m)" % b.x, b.x > 0.0, true)
	_expect("砲口は左側(%.2f m)" % b.y, b.y < 0.0, true)
	_expect("砲口は中心より下(%.2f m)" % b.z, b.z > 0.0, true)


func _test_tracers() -> void:
	print("-- 曳光弾 --")
	var w = Weapons.new()
	var pl := _plane()
	for k in 60:                                                        # 1 s 撃つ = 約 100 発
		w.step(DT, true, pl["pos"], pl["vel"], pl["nose"], physics, null, PackedFloat32Array())
		w.advance_bullets(DT, physics)
	_expect("100 発撃って、曳光弾は 5 発に 1 発(約 20 発)", absi(w.bullet_pos.size() - 20) <= 2, true)
	_expect("弾は 100 発減る(曳光弾でない弾も数える)", absi(Weapons.AMMO_MAX - w.ammo - 100) <= 1, true)
	# 曳光弾は、直線でなく曲がる(回転座標系)。最初の曳光弾は 1 s たち、始点から約 1180 m 先にあり、直線からずれる
	var straight: Vector3 = pl["pos"] + (pl["vel"] + pl["nose"] * Weapons.MUZZLE_SPEED) * float(w.bullet_age[0])
	_expect("曳光弾は回転座標系で曲がる(直線から 0.5 m 以上ずれる)", w.bullet_pos[0].distance_to(straight) > 0.5, true)
	# 引き金を離して寿命(2.5 s)が過ぎると、全部消える
	for k in 160:
		w.advance_bullets(DT, physics)
	_expect("離して寿命がたつと全部消える", w.bullet_pos.size(), 0)
	_test_muzzle_offset()
	# 上限
	var w2 = Weapons.new()
	w2.ammo = 100000
	for k in 400:
		w2.step(DT, true, pl["pos"], pl["vel"], pl["nose"], physics, null, PackedFloat32Array())
		w2.advance_bullets(DT, physics)
	_expect("同時に飛ぶ曳光弾は上限(%d)まで" % Weapons.BULLET_MAX, w2.bullet_pos.size() <= Weapons.BULLET_MAX, true)


func _test_aim_and_select() -> void:
	print("-- 着弾予想点と標的の選択 --")
	var pl := _plane()
	var w = Weapons.new()
	w.step(DT, false, pl["pos"], pl["vel"], pl["nose"], physics, null, PackedFloat32Array())
	_expect("標的が無く、撃ってもいないときは、着弾予想点を計算しない(負荷)", [w.aim_valid, w.aim_serial], [false, 0])
	var pts: PackedVector3Array = w.trace(pl["pos"], pl["vel"], pl["nose"], physics, null, PackedFloat32Array())["points"]
	w.add_target(pts[20], 6.0, 20.0)
	w._since_trace = Weapons.IDLE_RETRACE_EVERY
	w.step(DT, false, pl["pos"], pl["vel"], pl["nose"], physics, null, PackedFloat32Array())
	_expect("標的があれば、引き金を引かなくても着弾予想点が出る", [w.aim_valid, w.firing, w.ammo], [true, false, Weapons.AMMO_MAX])
	_expect("標的を選んでいなければ、弾が当たる所(種類 1、標的の近く)", [w.aim_kind, w.aim_point.distance_to(pts[20]) < 80.0], [1, true])
	# 標的を選ぶと、その標的までの距離での弾の位置(標的に重ねれば当たる)。標的を軌跡の少し脇(3 m。半径 6 m の内)に置く
	var w3 = Weapons.new()
	w3.add_target(pts[30] + Vector3(0, 3, 0), 6.0, 20.0)
	w3.selected = 0
	w3._since_trace = Weapons.IDLE_RETRACE_EVERY
	w3.step(DT, false, pl["pos"], pl["vel"], pl["nose"], physics, null, PackedFloat32Array())
	_expect("選んだ標的までの距離での弾の位置は、標的の近く(10 m 以内)", w3.aim_point.distance_to(w3.targets[0]["pos"]) < 10.0, true)
	_expect("標的に当たる軌跡なので種類 1", w3.aim_kind, 1)
	var wall := FakeRamp.new(pts[5].x)
	var w4 = Weapons.new()
	w4.add_target(pts[30], 6.0, 20.0)
	w4._since_trace = Weapons.IDLE_RETRACE_EVERY
	w4.step(DT, false, pl["pos"], pl["vel"], pl["nose"], physics, wall, PackedFloat32Array())
	_expect("標的の手前の地形に当たるときは種類 2", w4.aim_kind, 2)
	# 標的の選択: 近い順に送る。最後の次は最初に戻る。壊れた標的は飛ばす
	var s = Weapons.new()
	s.add_target(Vector3(0, 0, -300), 5.0, 10.0)    # 番号 0: 300 m
	s.add_target(Vector3(0, 0, -100), 5.0, 10.0)    # 番号 1: 100 m(一番近い)
	s.add_target(Vector3(0, 0, -200), 5.0, 10.0)    # 番号 2: 200 m
	s.select_next(Vector3.ZERO)
	_expect("最初は一番近い標的(番号 1)", s.selected, 1)
	s.select_next(Vector3.ZERO)
	_expect("次は 2 番目に近い(番号 2)", s.selected, 2)
	s.select_next(Vector3.ZERO)
	_expect("次は 3 番目(番号 0)", s.selected, 0)
	s.select_next(Vector3.ZERO)
	_expect("最後の次は最初に戻る(番号 1)", s.selected, 1)
	# 飛んで距離が変わっても、最初の順(1, 2, 0)を飛ばさない
	s.targets[1]["pos"] = Vector3(0, 0, -500)       # 番号 1 が一番遠くなった
	s.select_next(Vector3.ZERO)
	_expect("距離が変わっても、順は写しのまま(1 の次は 2)", s.selected, 2)
	s.targets[s.selected]["alive"] = false           # 選んでいる標的(番号 2)が壊れる
	s.step(DT, false, Vector3.ZERO, Vector3.ZERO, Vector3.RIGHT, physics, null, PackedFloat32Array())
	_expect("選んでいた標的が壊れたら選択は外れる", s.selected, -1)
	s.select_next(Vector3.ZERO)
	_expect("壊れた標的は飛ばして、一番近い生きている標的(番号 0 = 300 m)", s.selected, 0)
	s.targets[0]["alive"] = false
	s.targets[1]["alive"] = false
	s.select_next(Vector3.ZERO)
	_expect("生きている標的が無ければ -1", s.selected, -1)


func _test_moving_target() -> void:
	print("-- 動く標的(敵機)--")
	var pl := _plane()
	var w = Weapons.new()
	var pts: PackedVector3Array = w.trace(pl["pos"], pl["vel"], pl["nose"], physics, null, PackedFloat32Array())["points"]
	# 標的を、弾が 1.0 s(点 20)に通る所の、横 60 m・速度 60 m/s(横向き)で動いて、1.0 s に弾の所へ来るように置く
	var v := Vector3(0, 0, 60)
	var start: Vector3 = pts[20] - v * 1.0
	w.add_target(start, 8.0, 100.0)
	_expect("弾の軌跡と、予測の位置が出会う標的に当たる(静止の位置では外れる)", [w.trace(pl["pos"], pl["vel"], pl["nose"], physics, null, PackedFloat32Array())["hit"] == -1], [true])
	w.targets[0]["vel"] = v
	_expect("動く標的は、速度を持てば、弾が通るときの位置で当たる", w.trace(pl["pos"], pl["vel"], pl["nose"], physics, null, PackedFloat32Array())["hit"], 0)
	# 着弾予想点: 標的を選ぶと、弾と標的が出会う点を、標的の「今の位置」の座標へ直した点。標的の今の位置に重なれば当たる
	w.selected = 0
	w._since_trace = Weapons.IDLE_RETRACE_EVERY
	w.step(DT, false, pl["pos"], pl["vel"], pl["nose"], physics, null, PackedFloat32Array())
	_expect("着弾予想点は、標的の今の位置の近く(標的が動いても、見越しは要らない。20 m 以内)", w.aim_point.distance_to(start) < 20.0, true)


func _test_blocked() -> void:
	print("-- 遮られる軌跡 --")
	var pl := _plane()
	var w = Weapons.new()
	var pts: PackedVector3Array = w.trace(pl["pos"], pl["vel"], pl["nose"], physics, null, PackedFloat32Array())["points"]
	# 地形: 弾の出る所がすでに地形の中になる高い台地。TerrainField の代わりの擬似物
	var wall := FakeTerrain.new()
	w.add_target(pts[30], 6.0, 20.0)
	var r: Dictionary = w.trace(pl["pos"], pl["vel"], pl["nose"], physics, wall, PackedFloat32Array())
	_expect("地形に先に当たる軌跡は、後ろの標的に届かない(hit = -1)", r["hit"], -1)
	_expect("軌跡は地形で止まる(51 点より短い)", r["points"].size() < 51, true)


## 常に高さ 5000 m を返す擬似の地形(弾は高度 300 m 付近から出るので、すぐ地形の中)。
class FakeTerrain:
	func ground_at(_pos: Vector3) -> float:
		return 5000.0


func _test_blocked_order() -> void:
	print("-- 遮るものと標的の順序 --")
	var pl := _plane()
	var w = Weapons.new()
	var pts: PackedVector3Array = w.trace(pl["pos"], pl["vel"], pl["nose"], physics, null, PackedFloat32Array())["points"]
	w.add_target(pts[10], 6.0, 20.0)
	var open: Dictionary = w.trace(pl["pos"], pl["vel"], pl["nose"], physics, FakeRamp.new(1e9), PackedFloat32Array())
	_expect("遮るものが遠くにあるなら、手前の標的に当たる", open["hit"], 0)
	var ramp := FakeRamp.new(pts[10].x - 300.0)                       # 標的の 300 m 手前から先が地形の中
	var blocked: Dictionary = w.trace(pl["pos"], pl["vel"], pl["nose"], physics, ramp, PackedFloat32Array())
	_expect("標的の手前で地形に遮られると、当たらない", blocked["hit"], -1)
	var ramp2 := FakeRamp.new(pts[10].x + 300.0)                      # 標的の 300 m 先から先が地形の中
	_expect("標的の先が地形なら、標的には当たる", w.trace(pl["pos"], pl["vel"], pl["nose"], physics, ramp2, PackedFloat32Array())["hit"], 0)


## x が x0 を超えたら高さ 5000 m、手前は 0 m の擬似の地形。
class FakeRamp:
	var x0: float
	func _init(p_x0: float) -> void:
		x0 = p_x0
	func ground_at(pos: Vector3) -> float:
		return 5000.0 if pos.x > x0 else 0.0


func _test_scene() -> void:
	print("-- 射撃練習の場面 --")
	ui.game_mode = 2
	var scene: Node3D = load("res://scenes/f16.tscn").instantiate()
	scene.use_dev_cfg = false
	scene.get_node("ColonyShell").terrain_dir = "user://terrain/__none__"
	root.add_child(scene)
	_expect("バルーンは 12 個", scene.weapons.targets.size(), 12)
	scene._update_view()
	var lines: PackedStringArray = scene.hud.extra_lines
	_expect("HUD: GUN 511 [IR 4] RDR 2 DMG 0% / BALLOON 0/12", lines, PackedStringArray(["GUN 511 [IR 4] RDR 2 DMG 0%", "BALLOON 0/12"]))
	# 先頭のバルーンを壊す
	scene.weapons.targets[0]["alive"] = false
	scene._refresh_balloons()
	scene._update_view()
	_expect("壊れたバルーンは消え、HUD は 1/12", [scene._balloon_nodes[0].visible, scene.hud.extra_lines[1]], [false, "BALLOON 1/12"])
	_expect("曳光弾を飛ばす 3D のノードがある", scene._tracers != null, true)
	scene.take_damage(10.0)
	scene._update_view()
	_expect("被弾 10 %: DMG 10%", scene.hud.extra_lines[0].ends_with("DMG 10%"), true)
	_expect("画面が赤くフラッシュ", scene._flash.color.a > 0.3, true)
	for k in 120:
		scene._update_overlay(DT)
	_expect("フラッシュは消える", scene._flash.color.a, 0.0)
	scene.take_damage(30.0)
	_expect("ミサイル 1 発 30 % で合計 40 %、暗転はまだ", [scene.damage, scene._blackout], [40.0, 0])
	scene.take_damage(60.0)
	_expect("100 % 以上で暗転が始まる", scene._blackout, 1)
	for k in 40:
		scene._update_overlay(DT)
	_expect("暗転のあと初期位置へ戻り、ダメージ 0 %・弾は満タン・バルーンも戻る", [scene.damage, scene.weapons.ammo, scene.weapons.alive_count()], [0.0, Weapons.AMMO_MAX, 12])
	for k in 60:
		scene._update_overlay(DT)
	_expect("暗転は明けて、通常に戻る", [scene._blackout, scene._black.color.a], [0, 0.0])
	ui.game_mode = 0
	root.remove_child(scene)
	scene.free()
