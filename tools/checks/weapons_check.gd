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
##  5. 射撃練習の場面: バルーン 12 個、HUD の表示、被弾(F9 相当)のダメージ・赤フラッシュ、100 % で暗転 → 初期位置・0 %

const Weapons = preload("res://scripts/f16_weapons.gd")
const DT := 1.0 / 60.0

var _failed := 0
var physics: Node
var ui: Node


func _process(_delta: float) -> bool:
	physics = root.get_node("ColonyPhysics")
	ui = root.get_node("UiState")
	ui.cfg_path = "user://ui_check.cfg"
	_test_ballistics()
	_test_rate_and_ammo()
	_test_hit()
	_test_bullets_on_hud()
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


func _test_bullets_on_hud() -> void:
	print("-- HUD に出す弾 --")
	var w = Weapons.new()
	var pl := _plane()
	for k in 30:                                                        # 0.5 s 撃つ
		w.step(DT, true, pl["pos"], pl["vel"], pl["nose"], physics, null, PackedFloat32Array())
		w.advance_bullets(DT, physics)
	_expect("0.5 s 撃つと約 50 発が飛んでいる", absi(w.bullet_pos.size() - 50) <= 2, true)
	var first_age: float = w.bullet_age[0]
	_expect("一番古い弾は約 0.5 s たった", absf(first_age - 0.5) < 0.05, true)
	# 引き金を離して 2 s 進めると、弾は全部消える(BULLET_LIFE)
	for k in 130:
		w.advance_bullets(DT, physics)
	_expect("離して 2 s たつと全部消える", w.bullet_pos.size(), 0)
	# 上限
	var w2 = Weapons.new()
	w2.ammo = 100000
	for k in 300:
		w2.step(DT, true, pl["pos"], pl["vel"], pl["nose"], physics, null, PackedFloat32Array())
		w2.advance_bullets(DT, physics)
	_expect("同時に出す弾は上限(%d)まで" % Weapons.BULLET_MAX, w2.bullet_pos.size() <= Weapons.BULLET_MAX, true)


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
	_expect("HUD: GUN 511 DMG 0% / BALLOON 0/12", lines, PackedStringArray(["GUN 511 DMG 0%", "BALLOON 0/12"]))
	# 先頭のバルーンを壊す
	scene.weapons.targets[0]["alive"] = false
	scene._refresh_balloons()
	scene._update_view()
	_expect("壊れたバルーンは消え、HUD は 1/12", [scene._balloon_nodes[0].visible, scene.hud.extra_lines[1]], [false, "BALLOON 1/12"])
	var hud_angles: PackedVector2Array = scene._bullet_angles()
	_expect("撃っていなければ HUD に弾は無い", hud_angles.size(), 0)
	scene.weapons.step(DT, true, scene.flight.pos, scene.flight.vel, Vector3.RIGHT, physics, null, PackedFloat32Array())
	for k in 6:
		scene.weapons.advance_bullets(DT, physics)
	hud_angles = scene._bullet_angles()
	_expect("撃った弾が HUD の角度で渡る(ボアサイトの近く)", hud_angles.size() > 0 and absf(hud_angles[0].x) < 5.0, true)
	scene.weapons.bullet_pos.clear()
	scene.weapons.bullet_vel.clear()
	scene.weapons.bullet_age.clear()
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
