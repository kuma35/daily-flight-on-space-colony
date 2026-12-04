extends SceneTree
## Outdoor game GUN / MSL and game modes for the robot and the vehicle (colony_scene.gd + game_range.gd).
##
## JP: 屋外のロボット・ビークルの、ゲームの GUN・ゲームの MSL とゲームモード(2026-12-03 user 指示)を、
## 屋外の場面(`colony.tscn`)を作って確かめる(headless)。
##  1. OFF(既定): 遊び場・HUD は隠れていて、Space(fire_gun)で撃てない
##  2. ON + 射撃練習: バルーンが出る。視線の先のバルーンに、ゲームの GUN が当たる。弾は視線の向きへ飛ぶ
##  3. ゲームの MSL: 視線の先の標的をロックして撃ち、当たる
##  4. 編集のモード(コース作成)の間は撃たない
##  5. 対戦: 敵機が出て飛ぶ。敵機はロボットを狙わない(被弾の受け口が無い・enemies_attack が false)
##  6. エアレース: リングが出て、射手がくぐると数える
##  7. HUD: ground、ピッチ = 視線のピッチ、GUN・MSL の行
##  8. OFF に戻すと、標的・リングが消える
##  10. 空港の補給: 空港の敷地で、接地して止まると、ゲームの GUN・MSL が満タン。動いている・空中・敷地の外では補給しない
##  9. Android のタッチ操作(touch_controls.gd): ON の間だけ、左上に MSL・GUN のボタン。GUN のボタンで fire_gun が入る。ブーストのスロットルは無い
## 実行: godot4 --headless --path . --script res://tools/checks/outdoor_weapons_check.gd

const DT := 1.0 / 60.0

var _failed := 0
var _frames := 0
var _sc
var _ui
var _cp


func _initialize() -> void:
	_ui = root.get_node("UiState")
	_ui.cfg_path = "user://ui_check.cfg"                       # 利用者の保存(ui.cfg)を触らない
	_ui.set_outdoor_weapons(false)
	_ui.set_game_mode(0)
	_ui.weapons_load.clear()                                       # MSL の数は既定(ロボット・ビークルは 0)から
	_cp = root.get_node("ColonyPhysics")
	_sc = load("res://scenes/colony.tscn").instantiate()
	_sc.get_node("ColonyShell").terrain_dir = "user://terrain/__none__"   # 利用者の地形のデータに左右されない
	root.add_child(_sc)
	current_scene = _sc                                          # タッチ操作は current_scene の weapons_active を見る


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames < 3:
		return false
	_run()
	print("屋外のゲームの GUN・MSL のチェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	_ui.set_outdoor_weapons(false)
	_ui.set_game_mode(0)
	_ui.weapons_load.clear()
	_ui._save()
	quit(0 if _failed == 0 else 1)
	return true


func _step(n: int) -> void:
	for k in n:
		_sc._physics_process(DT)


## 射手のカメラを、点 p へ向ける(見回しのリグを回す)。
func _look_at(p: Vector3) -> void:
	var player = _sc.player
	var up: Vector3 = _cp.up_at(player.global_position)
	player.pitch_pivot.rotation = Vector3.ZERO
	player.camera_rig.look_at(p, up)


func _run() -> void:
	var player = _sc.player
	_sc.request_riding(false)
	player.global_transform = _cp.surface_transform(0.0, 9.0)
	player.velocity = Vector3.ZERO
	var gr = _sc.game_range
	# 1. OFF
	_step(2)
	Input.action_press(&"fire_gun")
	_step(30)
	Input.action_release(&"fire_gun")
	_expect("OFF: 遊び場・HUD は隠れている", not gr.visible and not _sc._range_layer.visible)
	_expect("OFF: Space で撃てない(弾は減らない)", gr.weapons.ammo == gr.weapons.AMMO_MAX and gr.weapons.bullet_pos.is_empty())
	_expect("機体ごとの既定の数(F-16・F-4EJ・零戦・SPAD XIII・UH-1J・ロボット)", [_ui.weapons_load_of("f16"), _ui.weapons_load_of("f4ej"), _ui.weapons_load_of("a6m"),
		_ui.weapons_load_of("spad13"), _ui.weapons_load_of("uh1j"), _ui.weapons_load_of("robot")]
		== [Vector3i(4, 2, 511), Vector3i(4, 2, 640), Vector3i(0, 0, 700), Vector3i(0, 0, 400), Vector3i(0, 0, 511), Vector3i(0, 0, 511)])
	# 2. ON + 射撃練習
	_ui.set_game_mode(_ui.GameMode.GUNNERY)
	_ui.set_outdoor_weapons(true)
	_step(1)
	_expect("ON: 遊び場・HUD が見える", gr.visible and _sc._range_layer.visible)
	_expect("射撃練習: バルーンが出る(%d 個)" % gr.weapons.targets.size(), gr.weapons.targets.size() >= 6)
	_sc._process(DT)
	_expect("ロボットの MSL の数は既定 0(HUD は %s)" % _sc.range_hud.extra_lines[0], [gr.missile.ir_max, gr.missile.rdr_max, _sc.range_hud.extra_lines[0]] == [0, 0, "GUN 511"])
	_ui.set_weapons_load("robot", Vector3i(4, 2, 300))
	_step(1)
	_expect("F2 で数を変えると、すぐ入る(4・2・GUN 300)", [gr.missile.ir_count, gr.missile.rdr_count, gr.weapons.ammo, gr.weapons.ammo_max] == [4, 2, 300, 300])
	var eye: Vector3 = _sc._muzzle_pos()
	var t0: Dictionary = gr.weapons.targets[0]
	var fwd: Vector3 = _cp.spinward_at(eye)
	t0["pos"] = eye + fwd * 150.0 + _cp.up_at(eye) * 20.0      # 近くへ動かす(当たり判定は、辞書の位置)
	_look_at(t0["pos"])
	var aim: Vector3 = -_sc._aim_camera().global_basis.z
	Input.action_press(&"fire_gun")
	_step(3)
	var bv: Vector3 = gr.weapons.bullet_vel[0] if not gr.weapons.bullet_vel.is_empty() else Vector3.ZERO
	_expect("弾は視線の向きへ飛ぶ(角度 %.2f°)" % rad_to_deg(bv.angle_to(aim)), bv != Vector3.ZERO and rad_to_deg(bv.angle_to(aim)) < 2.0)
	_step(60)
	Input.action_release(&"fire_gun")
	_step(30)
	_expect("視線の先のバルーンに、ゲームの GUN が当たって壊れる", not t0["alive"] and gr.weapons.ammo < gr.weapons.ammo_max)
	_expect("壊れたバルーンは消える", not gr._balloon_nodes[0].visible)
	# 3. ゲームの MSL
	var t1: Dictionary = gr.weapons.targets[1]
	t1["pos"] = eye + Vector3(1200.0, 0.0, 0.0) + _cp.up_at(eye) * 150.0     # 軸方向へ(円周方向は、床が前方で持ち上がり、1200 m 先では 240 m 上がる)
	_look_at(t1["pos"])
	gr.weapons.selected = 1
	_step(int(1.2 / DT))
	_expect("ゲームの MSL: 視線の先の標的をロックする", gr.missile.can_fire())
	var count_before: int = gr.missile.count
	Input.action_press(&"fire_missile")
	_step(2)
	Input.action_release(&"fire_missile")
	_expect("ゲームの MSL: 撃てる(残り %d → %d)" % [count_before, gr.missile.count], gr.missile.count == count_before - 1 and gr.missile.flying_count() == 1)
	for k in int(8.0 / DT):
		_step(1)
		if gr.missile.flying_count() == 0:
			break
	_expect("ゲームの MSL: 当たる(結果 %s)" % gr.missile.result, not t1["alive"])
	# 10. 空港の補給(地形は差し替え: x > 0 を空港の敷地とみなす)
	var real_terrain = gr.terrain
	gr.terrain = FakeAirport.new()
	var here: Vector3 = player.global_position
	var away := Vector3(-100.0, here.y, here.z)
	var at := Vector3(100.0, here.y, here.z)
	var w = gr.weapons
	_expect("補給: 敷地の外では補給しない", not _sc._try_resupply(true, 0.0, away))
	_expect("補給: 動いている(1 m/s)と補給しない", not _sc._try_resupply(true, 1.0, at))
	_expect("補給: 空中では補給しない", not _sc._try_resupply(false, 0.0, at))
	_expect("補給: 空港で止まると、ゲームの GUN・MSL が満タン", _sc._try_resupply(true, 0.0, at) and w.ammo == w.ammo_max and gr.missile.is_full())
	gr.terrain = real_terrain
	# 4. 編集のモード
	var ammo_before: int = gr.weapons.ammo
	_sc.course_maker.active = true
	Input.action_press(&"fire_gun")
	_step(30)
	Input.action_release(&"fire_gun")
	_sc.course_maker.active = false
	_expect("コース作成の間は撃たない", gr.weapons.ammo == ammo_before)
	# 7. HUD
	_look_at(eye + fwd * 100.0 + _cp.up_at(eye) * 100.0)     # 45° 上
	_sc._process(DT)
	var hud = _sc.range_hud
	_expect("HUD: ground・ピッチは視線(%.1f°)・バンク 0" % hud.pitch_deg, hud.ground and absf(hud.pitch_deg - 45.0) < 3.0 and hud.roll_deg == 0.0)
	_expect("HUD: GUN・MSL の行(%s)" % ", ".join(hud.extra_lines), hud.extra_lines.size() > 0 and hud.extra_lines[0].begins_with("GUN "))
	# 5. 対戦
	_ui.set_game_mode(_ui.GameMode.VERSUS)
	_step(1)
	_expect("対戦: 敵機が出る(%d 機)" % gr._enemies.size(), gr._enemies.size() > 0 and gr.weapons.targets.size() == gr._enemies.size())
	_expect("対戦: 敵機はロボット・ビークルを狙わない(enemies_attack = false・被弾の受け口なし)", not gr.enemies_attack and not gr.on_player_hit.is_valid())
	var e0 = gr._enemies[0]
	var p0: Vector3 = e0.flight.pos
	player.global_position = p0 - e0.flight.vel.normalized() * 400.0     # 敵機の真後ろ 400 m(撃てる位置)。敵機は撃ってこない
	_step(int(3.0 / DT))
	_expect("対戦: 敵機は飛んでいる(%.0f m 動いた)" % e0.flight.pos.distance_to(p0), e0.alive and e0.flight.pos.distance_to(p0) > 100.0)
	# 6. エアレース
	_ui.set_game_mode(_ui.GameMode.AIR_RACE)
	_step(1)
	_expect("エアレース: リングが出る", gr.race != null and gr.race.total() > 0)
	if gr.race != null and gr.race.total() > 0:
		var nxt: Array = gr.race.next_indices()
		var ring: Dictionary = gr.race.rings[nxt[0]]
		var n: Vector3 = ring["normal"]
		var cam_off: Vector3 = _sc._muzzle_pos() - player.global_position
		player.global_position = ring["pos"] - n * 10.0 - cam_off
		_step(1)
		player.global_position = ring["pos"] + n * 10.0 - cam_off
		_step(1)
		_expect("エアレース: リングをくぐると数える(%d)" % gr.race.passed, gr.race.passed == 1)
		var nxt2: Array = gr.race.next_indices()
		_look_at(gr.race.rings[nxt2[0]]["pos"])
		_sc._process(DT)
		var hd = _sc.range_hud
		_expect("エアレース: 次のリングを TD ボックスで囲む(%.0f m)" % hd.td_range_m, hd.td_on and hd.td_deg.length() < 2.0
			and absf(hd.td_range_m - _sc._muzzle_pos().distance_to(gr.race.rings[nxt2[0]]["pos"])) < 1.0)
	# 8. OFF(エアレースのまま): リングは残り、HUD は隠れる(user 指示 2026-12-04)
	_ui.set_outdoor_weapons(false)
	_step(1)
	_expect("OFF でもエアレースなら、リングは残る(HUD は隠れる)", gr.race != null and gr.visible and not _sc._range_layer.visible and gr.weapons.targets.is_empty())
	if gr.race != null and gr.race.total() > 0:
		var ring2: Dictionary = gr.race.rings[gr.race.next_indices()[0]]
		var n2: Vector3 = ring2["normal"]
		var off2: Vector3 = _sc._muzzle_pos() - player.global_position
		var before: int = gr.race.passed
		player.global_position = ring2["pos"] - n2 * 10.0 - off2
		_step(1)
		player.global_position = ring2["pos"] + n2 * 10.0 - off2
		_step(1)
		_expect("OFF でも、リングをくぐると数える(%d → %d)" % [before, gr.race.passed], gr.race.passed == before + 1)
	_ui.set_game_mode(_ui.GameMode.NORMAL)
	_step(1)
	_expect("OFF で通常に戻すと、リングが消え、隠れる", gr.race == null and gr.weapons.targets.is_empty() and not gr.visible)
	# 9. Android のタッチ操作
	var tc = load("res://scripts/android/touch_controls.gd").new()
	root.add_child(tc)
	tc._process(DT)
	var names_off: Array = tc._buttons().map(func(b): return b[0])
	_expect("タッチ: OFF のロボットは MSL・GUN なし(%s)" % ", ".join(names_off), not names_off.has("GUN") and not names_off.has("MSL"))
	_ui.set_outdoor_weapons(true)
	_step(1)
	tc._process(DT)
	var names_on: Array = tc._buttons().map(func(b): return b[0])
	_expect("タッチ: ON のロボットは、先頭に MSL・GUN(%s)" % ", ".join(names_on), names_on.slice(0, 2) == ["MSL", "GUN"] and names_on.has("UP"))
	var r: Rect2 = tc._button_rect(1)
	_expect("タッチ: GUN は左上(%s)" % str(r.position), r.position.x < 600.0 and r.position.y < 400.0)
	tc._touch_down(7, r.get_center())
	Input.flush_buffered_events()                                # parse_input_event は、溜めてから流す
	var held: bool = Input.is_action_pressed(&"fire_gun")
	tc._touch_up(7)
	Input.flush_buffered_events()
	_expect("タッチ: GUN のボタンで fire_gun が入り、離すと切れる", held and not Input.is_action_pressed(&"fire_gun"))
	var tr := Vector2(tc._throttle_x(), tc._throttle_top() + 100.0)
	tc._touch_down(8, tr)
	_expect("タッチ: ロボット・ビークルにスロットル(ブースト)は無い", not tc._touches.has(8) or tc._touches[8] != "throttle")
	tc._touch_up(8)
	_ui.set_outdoor_weapons(false)
	_step(1)
	tc._process(DT)
	_expect("タッチ: OFF に戻すと MSL・GUN が消える", not tc._buttons().map(func(b): return b[0]).has("GUN"))
	tc.queue_free()


func _expect(label: String, ok: bool) -> void:
	print("  %s %s" % ["OK" if ok else "NG", label])
	if not ok:
		_failed += 1


## 空港の敷地の代わり(x > 0 が舗装)。
class FakeAirport:
	func surface_info(_angle: float, axial: float) -> Dictionary:
		return {"kind": "runway" if axial > 0.0 else "ground", "lift": 0.0}
