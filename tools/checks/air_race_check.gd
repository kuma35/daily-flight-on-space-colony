extends SceneTree
## JP: エアレースのリング(scripts/air_race.gd)と、飛行の場面への接続を確かめる(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/air_race_check.gd
##
## 確かめること:
##  1. リングの通過: 中心を通る / 縁の外を通る / 逆向きに通る / 速くて 1 ステップで大きくまたぐ
##  2. 通過したリングは消え、通過数が増える。次のリングの番号が進む
##  3. 既定のコース(仮): 点の間隔が 2000 ft、出発がリングの手前で、リングのほうを向く
##  4. 飛行の場面: 通常飛行ではリングも HUD 表示も無い。メニューでエアレースにすると出て、HUD に RING 0/N
##  5. コースの順にリングの中を直進すると、通過数が増え、リングが消える
## 物理ステップは _physics_process() を直接呼んで進める。

const Race = preload("res://scripts/air_race.gd")
const DT := 1.0 / 60.0

var _failed := 0
var physics: Node
var ui: Node


func _process(_delta: float) -> bool:
	physics = root.get_node("ColonyPhysics")
	ui = root.get_node("UiState")
	ui.cfg_path = "user://ui_check.cfg"
	_test_pass_logic()
	_test_next_marker()
	_test_bisector()
	_test_sample_course()
	_test_scene()
	print("\nエアレースのチェック: %s" % ("OK" if _failed == 0 else "NG(%d)" % _failed))
	quit(_failed)
	return true


func _expect(label: String, got, want) -> void:
	var ok: bool = got == want
	if typeof(got) == TYPE_FLOAT and typeof(want) == TYPE_FLOAT:
		ok = absf(got - want) < 1e-4
	print("  %s %s  (%s)" % ["OK" if ok else "NG", label, str(got)])
	if not ok:
		_failed += 1


## 平らな 2 つのリング(x = 0 と x = 100。面の法線は +x)で、通過の判定だけを確かめる。
func _plain_race() -> RefCounted:
	var r = Race.new()
	r.radius = 10.0
	r.rings = [
		{"pos": Vector3(0, 0, 0), "normal": Vector3.RIGHT, "alive": true},
		{"pos": Vector3(100, 0, 0), "normal": Vector3.RIGHT, "alive": true},
	]
	return r


func _test_pass_logic() -> void:
	print("-- 通過の判定 --")
	var r = _plain_race()
	_expect("中心を通る", r.update(Vector3(-5, 0, 0), Vector3(5, 0, 0)), 1)
	_expect("通過数 1", r.passed, 1)
	_expect("通過したリングは消える", r.rings[0]["alive"], false)
	_expect("次のリングの番号は 1", r.next_index(), 1)
	_expect("同じリングを二度数えない", r.update(Vector3(-5, 0, 0), Vector3(5, 0, 0)), 0)
	r = _plain_race()
	_expect("縁の外(半径 10 m の外 11 m)を通る", r.update(Vector3(-5, 11, 0), Vector3(5, 11, 0)), 0)
	_expect("縁の内(9 m)を通る", r.update(Vector3(-5, 9, 0), Vector3(5, 9, 0)), 1)
	r = _plain_race()
	_expect("逆向きに通っても数えない", r.update(Vector3(5, 0, 0), Vector3(-5, 0, 0)), 0)
	r = _plain_race()
	_expect("速くて 1 ステップで 100 m またいでも数える", r.update(Vector3(-50, 0, 0), Vector3(50, 0, 0)), 1)
	r = _plain_race()
	_expect("2 つ同時にまたぐと 2", r.update(Vector3(-50, 0, 0), Vector3(150, 0, 0)), 2)
	_expect("全部通ったら残り 0・次は -1", [r.remaining(), r.next_index()], [0, -1])


func _test_next_marker() -> void:
	print("-- 次のリングの目印 --")
	var r = _plain_race()
	r.rings.append({"pos": Vector3(200, 0, 0), "normal": Vector3.RIGHT, "alive": true})
	r.update(Vector3(95, 0, 0), Vector3(105, 0, 0))        # リング 0 を取り逃して、リング 1 を通る
	_expect("リング 0 を取り逃しても、次はリング 2", r.next_index(), 2)
	r.update(Vector3(195, 0, 0), Vector3(205, 0, 0))
	_expect("後ろが全部通ったら、取り逃したリング 0 に戻る", r.next_index(), 0)


func _test_bisector() -> void:
	print("-- 急に曲がるコース --")
	# 直角に曲がるコース(軸方向へ 100 m 進んで、角度方向へ曲がる)。曲がり角のリングも、普通に飛んで通過できる
	var r = Race.new()
	r.build([[120.0, 0.0, 700.0], [120.0, 100.0, 700.0], [125.0, 100.0, 700.0]], physics, "corner")
	var c: Vector3 = r.rings[1]["pos"]
	var n: Vector3 = r.rings[1]["normal"]
	var a: Vector3 = r.rings[0]["pos"]
	var b: Vector3 = r.rings[2]["pos"]
	_expect("曲がり角: 前から来て通過できる(手前 → 前の側)", r.update(c + (a - c).normalized() * 5.0, c + (b - c).normalized() * 5.0), 1)
	_expect("法線は単位ベクトル", n.length(), 1.0)


func _test_sample_course() -> void:
	print("-- 仮のコース --")
	var r = Race.new()
	r.build(Race.sample_points(), physics, "sample")
	_expect("リングがある", r.total() > 2, true)
	var d: float = r.rings[0]["pos"].distance_to(r.rings[1]["pos"])
	_expect("間隔は約 2000 ft(609.6 m。円筒の曲がりで弦は少し短い)", absf(d - 609.6) < 2.0, true)
	_expect("出発の向きは +x(軸方向が増える側)", r.start["heading"], 1.0)
	_expect("出発は最初のリングの手前(軸方向)", float(r.start["axial"]) < -1000.0, true)
	_expect("リングの半径は 10 m(翼幅 9.144 m の 2 倍を切り上げ、直径 20 m)", r.radius, 10.0)


func _test_scene() -> void:
	print("-- 飛行の場面 --")
	ui.game_mode = 0
	var scene: Node3D = load("res://scenes/f16.tscn").instantiate()
	scene.use_dev_cfg = false
	scene.get_node("ColonyShell").terrain_dir = "user://terrain/__none__"
	root.add_child(scene)
	_expect("通常飛行: リングは無い", scene.race == null, true)
	_expect("通常飛行: HUD の表示は空", scene.hud.race_text, "")
	ui.set_game_mode(1)
	_expect("エアレース: コースがある", scene.race != null, true)
	if scene.race == null:
		ui.game_mode = 0
		root.remove_child(scene)
		scene.free()
		return
	var total: int = scene.race.total()
	scene._update_view()
	_expect("エアレース: HUD は RING 0/N", scene.hud.race_text, "RING 0/%d" % total)
	_expect("エアレース: リングの描画ノード数がリングの数", scene._race_nodes.size(), total)
	# 最初のリングへ向けて、機体を直進させる(操縦せず、リングの中心を通る位置・速度に置く)
	var ring0: Vector3 = scene.race.rings[0]["pos"]
	scene.flight.pos = ring0 - scene.race.rings[0]["normal"] * 3.0
	scene.flight.vel = scene.race.rings[0]["normal"] * 150.0
	for k in 12:
		scene._physics_process(DT)
	_expect("リング 0 を通過して 1", scene.race.passed, 1)
	_expect("リング 0 は消えた", scene._race_nodes[0].visible, false)
	_expect("リング 1 はまだ見える", scene._race_nodes[1].visible, true)
	_expect("次のリングの目印は 1", scene.race.next_index(), 1)
	scene._update_view()
	_expect("HUD は RING 1/N", scene.hud.race_text, "RING 1/%d" % total)
	ui.set_game_mode(0)
	_expect("通常飛行へ戻すと、リングは無い", scene.race == null, true)
	root.remove_child(scene)
	scene.free()
