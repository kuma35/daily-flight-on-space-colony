extends SceneTree
## JP: 飛行の場面(scenes/f16.tscn)が、リプレイを記録し、F5 で保存することの検査(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/replay_scene_check.gd
##
## 確かめること:
##  1. 物理ステップを進めると、30 Hz でフレームが溜まる
##  2. 記録した位置が、機体の位置と一致する
##  3. 墜落しても記録が続き、再スタートで不連続の印が付く
##  4. F5(replay_save アクション)でファイルができ、読み戻せる
##  5. 記録が空のときは、保存せず、落ちない
## 物理ステップは _physics_process() を直接呼んで進める。保存先は user://replays を使うので、検査の後で作ったファイルを消す。

const Recorder = preload("res://scripts/replay_recorder.gd")
const RFile = preload("res://scripts/replay_file.gd")
const ReplayPlayerRef = preload("res://scripts/replay_player.gd")
const DT := 1.0 / 60.0

var _failed := 0
var _scene: Node3D


func _ok(cond: bool, msg: String) -> void:
	if not cond:
		_failed += 1
		print("NG: ", msg)


func _process(_delta: float) -> bool:
	root.get_node("UiState").cfg_path = "user://ui_check.cfg"
	root.get_node("UiState").weapons_load.clear()
	_scene = load("res://scenes/f16.tscn").instantiate()
	_scene.al_log_path = "user://autoland_log_check.txt"
	_scene.use_dev_cfg = false
	_scene.get_node("ColonyShell").terrain_dir = "user://terrain/__none__"
	root.add_child(_scene)
	var before := _list()
	# 5. 空
	_scene.recorder.clear()
	_scene.save_replay()
	_ok(_list() == before, "記録が空のときは保存しない")
	# 1, 2
	for i in 120:
		_scene._physics_process(DT)
	var rec = _scene.recorder
	_ok(rec.frame_count() >= 55 and rec.frame_count() <= 65, "2 秒で約 60 フレーム(%d)" % rec.frame_count())
	var fr: PackedFloat64Array = rec.frames()
	var n := fr.size() / Recorder.STRIDE
	var o := (n - 1) * Recorder.STRIDE
	var p: Vector3 = _scene.flight.pos
	var rp := Vector3(fr[o + Recorder.F_POS], fr[o + Recorder.F_POS + 1], fr[o + Recorder.F_POS + 2])
	_ok(rp.distance_to(p) < 5.0, "最後のフレームの位置が機体と近い(%.2f m)" % rp.distance_to(p))
	# 3 墜落 → 再スタート
	_scene.flight.crashed = true
	_scene.flight.crash_reason = "ground"
	var cnt: int = rec.frame_count()
	for i in 20:
		_scene._physics_process(DT)
	_ok(rec.frame_count() > cnt, "墜落中も記録が続く")
	_scene.reset_to_start()
	for i in 4:
		_scene._physics_process(DT)
	var f2: PackedFloat64Array = rec.frames()
	var cut_found := false
	for i in range(f2.size() / Recorder.STRIDE - 3, f2.size() / Recorder.STRIDE):
		if (int(f2[i * Recorder.STRIDE + Recorder.F_FLAGS]) & Recorder.FLAG_CUT) != 0:
			cut_found = true
	_ok(cut_found, "再スタート直後のフレームに不連続の印")
	# 4 F5
	var ev := InputEventAction.new()
	ev.action = &"replay_save"
	ev.pressed = true
	_scene._unhandled_input(ev)
	var after := _list()
	_ok(after.size() == before.size() + 1, "F5 でファイルが 1 つできる")
	for fn in after:
		if not (fn in before):
			var r: Dictionary = RFile.load_file(RFile.DIR.path_join(fn))
			_ok(bool(r["ok"]), "読み戻せる: %s" % str(r["error"]))
			_ok(str(r["header"]["aircraft"]) == "f16", "ヘッダの機体")
			_ok(float(r["header"]["duration"]) > 1.0, "長さ")
			DirAccess.remove_absolute(ProjectSettings.globalize_path(RFile.DIR.path_join(fn)))
	_test_playback()
	print("リプレイ場面のチェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)
	return true


func _list() -> PackedStringArray:
	var d := ProjectSettings.globalize_path(RFile.DIR)
	if not DirAccess.dir_exists_absolute(d):
		return PackedStringArray()
	return DirAccess.get_files_at(d)


func _key(action: StringName) -> void:
	var ev := InputEventAction.new()
	ev.action = action
	ev.pressed = true
	_scene._unhandled_input(ev)


## 再生(R2): 入る・状態が記録どおりになる・物理が動かない・操作を受けない・シーク・抜けると元の状態へ戻る
func _test_playback() -> void:
	var sc = _scene
	sc.reset_to_start()
	sc.recorder.clear()
	for i in 240:                                  # 4 秒。ピッチを引いて、状態を変える
		sc.stick_pitch = 0.0
		sc._physics_process(DT)
	var live_pos: Vector3 = sc.flight.pos
	var live_vel: Vector3 = sc.flight.vel
	var live_throttle: float = sc.throttle
	var live_gear: bool = sc.flight.gear_down
	_ok(not sc.replay_mode, "最初は再生中でない")
	_key(&"replay_toggle")
	_ok(sc.replay_mode, "F6 で再生に入る")
	_ok(sc._replay != null and sc._replay.duration > 3.0, "記録の長さ(%.2f)" % sc._replay.duration)
	# 先頭の状態: 記録の最初のフレーム
	var fr0: PackedFloat64Array = sc.recorder.frames()
	var first := Vector3(fr0[Recorder.F_POS], fr0[Recorder.F_POS + 1], fr0[Recorder.F_POS + 2])
	_ok(sc.flight.pos.distance_to(first) < 0.01, "先頭で、機体の位置が記録の最初と一致")
	# 進める: 物理ステップを進めても、flight.step は呼ばれない(位置は記録をなぞる)
	var steps := 120
	for i in steps:
		sc._physics_process(DT)
	_ok(absf(sc._replay.time - 2.0) < 0.02, "2 秒進んだ(%.3f)" % sc._replay.time)
	var mid: PackedFloat64Array = sc._replay.sample()
	_ok(sc.flight.pos.distance_to(Vector3(mid[Recorder.F_POS], mid[Recorder.F_POS + 1], mid[Recorder.F_POS + 2])) < 0.01, "位置が、記録のその時刻と一致")
	# 動翼: surfaces() が記録の値と一致する(指令の逆算)
	var surf: Dictionary = sc.flight.surfaces()
	_ok(absf(float(surf["dh"]) - mid[Recorder.F_DH]) < 1e-6 and absf(float(surf["da"]) - mid[Recorder.F_DA]) < 1e-6 and absf(float(surf["dr"]) - mid[Recorder.F_DR]) < 1e-6, "surfaces() が、記録の動翼と一致")
	# 接地中の方向舵の逆算(RUDDER_GROUND_GAIN): 記録の dr が、surfaces() にそのまま出る
	var gfr := PackedFloat64Array(sc.recorder.frames().slice(0, Recorder.STRIDE))
	gfr[Recorder.F_FLAGS] = float(Recorder.FLAG_WOW)
	gfr[Recorder.F_DR] = -7.5
	gfr[Recorder.F_DA] = 10.0
	gfr[Recorder.F_DH] = -5.0
	sc._replay_apply(gfr)
	var gs: Dictionary = sc.flight.surfaces()
	_ok(absf(float(gs["dr"]) + 7.5) < 1e-6 and absf(float(gs["da"]) - 10.0) < 1e-6 and absf(float(gs["dh"]) + 5.0) < 1e-6, "接地中でも、surfaces() が記録の動翼と一致(dr=%.3f)" % float(gs["dr"]))
	sc._replay_apply(mid)                          # 元の時刻の状態へ戻す
	# 操作を受けない: 脚・フラップは動かない
	var gear_before: bool = sc.flight.gear_down
	_key(&"gear_toggle")
	_ok(sc.flight.gear_down == gear_before, "再生中は、脚の操作を受けない(再生の状態のまま)")
	# 再生の操作
	var t_before: float = sc._replay.time
	_key(&"replay_back")
	_ok(absf(sc._replay.time - maxf(t_before - 5.0, 0.0)) < 1e-6, "← で 5 秒戻る(先頭で止まる)")
	_key(&"replay_play")
	_ok(not sc._replay.playing, "Space で停止")
	var t_stop: float = sc._replay.time
	for i in 30:
		sc._physics_process(DT)
	_ok(sc._replay.time == t_stop, "停止中は進まない")
	_key(&"replay_play")
	_key(&"replay_end")
	_ok(sc._replay.time == sc._replay.duration, "End で末尾")
	_key(&"replay_faster")
	_ok(sc._replay.speed_index == ReplayPlayerRef.DEFAULT_SPEED_INDEX + 1, "↑ で速くなる")
	# 再生中の外観視点(三人称)では、HUD が消える。一人称へ戻す・再生を抜けると、元の表示へ戻る
	_ok(sc.hud_layer.visible, "再生中の一人称では、HUD が出ている")
	sc.toggle_third_person()
	sc._process(0.016)
	_ok(not sc.hud_layer.visible, "再生中の外観視点では、HUD が消える")
	sc.toggle_third_person()
	sc._process(0.016)
	_ok(sc.hud_layer.visible, "一人称へ戻すと、HUD が戻る")
	sc.toggle_third_person()
	sc._process(0.016)
	_key(&"toggle_hud")
	_ok(not sc.hud_layer.visible, "外観視点で隠している間も、HUD は消えたまま")
	sc.toggle_third_person()
	sc._process(0.016)
	_ok(not sc.hud_layer.visible, "隠している間の Y は、戻したときの状態を変える(Y で消した = 消えたまま)")
	_key(&"toggle_hud")
	_ok(sc.hud_layer.visible, "もう一度 Y で出る")
	sc.toggle_third_person()
	sc._process(0.016)
	_key(&"replay_toggle")
	sc._process(0.016)
	_ok(sc.hud_layer.visible, "外観視点のまま再生を抜けると、HUD が戻る")
	_key(&"replay_toggle")                          # 再び入る(以降の検査は、元の流れで抜ける)
	sc.toggle_third_person()
	sc._process(0.016)
	# 抜ける: 入る前の状態へ戻る
	_key(&"replay_toggle")
	_ok(not sc.replay_mode, "F6 で抜ける")
	_ok(sc.flight.pos.distance_to(live_pos) < 1e-6 and sc.flight.vel.distance_to(live_vel) < 1e-6, "抜けると、入る前の位置・速度へ戻る")
	_ok(sc.throttle == live_throttle and sc.flight.gear_down == live_gear, "スロットル・脚も戻る")
	_ok(sc._td_time == 0.0, "抜けた直後に、偽の接地表示(TD)が出ない")
	# 再生中は、TD の表示を出さない(記録の接地でも)
	sc._td_time = 0.0
	# 抜けた後は、また物理が動く
	var p0: Vector3 = sc.flight.pos
	for i in 30:
		sc._physics_process(DT)
	_ok(sc.flight.pos.distance_to(p0) > 1.0, "抜けた後は、物理が進む")
	# 記録が空なら入らない
	sc.recorder.clear()
	_key(&"replay_toggle")
	_ok(not sc.replay_mode, "記録が空なら、再生に入らない")
	# 再生中の再スタートは、再生を抜ける
	for i in 120:
		sc._physics_process(DT)
	_key(&"replay_toggle")
	_ok(sc.replay_mode, "(再入)")
	sc.reset_to_start()
	_ok(not sc.replay_mode, "再スタートで再生を抜ける")
