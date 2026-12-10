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
const Track = preload("res://scripts/replay_camera_track.gd")
const ReplayPlayerRef = preload("res://scripts/replay_player.gd")
const DT := 1.0 / 60.0
var _ts
const AUTO_A := "user://replays/replay-scenecheck-a.dfrp"
const AUTO_B := "user://replays/replay-scenecheck-b.dfrp"
const AUTO_C := "user://replays/replay-scenecheck-c.dfrp"

var _failed := 0
var _scene: Node3D


func _ok(cond: bool, msg: String) -> void:
	if not cond:
		_failed += 1
		print("NG: ", msg)


func _process(_delta: float) -> bool:
	_ts = root.get_node("TimeState")
	root.get_node("UiState").cfg_path = "user://ui_check.cfg"
	root.get_node("UiState").weapons_load.clear()
	_scene = load("res://scenes/f16.tscn").instantiate()
	_scene.al_log_path = "user://autoland_log_check.txt"
	_scene.use_dev_cfg = false
	_scene.get_node("ColonyShell").terrain_dir = "user://terrain/__none__"
	root.get_node("UiState").replay_enabled = true          # 利用者の設定(メニューで OFF)に左右されないように
	_scene.autosave_path_override = AUTO_A                # 利用者の本物のファイルを消さないよう、検査用の名前へ(上限の掃除もしない)
	root.add_child(_scene)
	var before := _list()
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
	# 4 自動保存: 10 秒の塊ごとに追記される。F6 の前などに、書き残しも出る
	_scene._autosave_flush()
	var after := _list()
	_ok(after.size() == before.size() + 1 and FileAccess.file_exists(AUTO_A), "飛ぶと、ファイルが自動でできる")
	var r: Dictionary = RFile.load_file(AUTO_A)
	_ok(bool(r["ok"]), "読み戻せる: %s" % str(r["error"]))
	_ok(str(r["header"]["aircraft"]) == "f16", "ヘッダの機体")
	_ok(float(r["header"]["duration"]) > 0.5, "長さ")
	_ok(not _scene._auto_failed and _scene._auto_path == AUTO_A, "自動保存は失敗していない")
	var n_before: int = r["frames"].size() / Recorder.STRIDE
	for i in 700:                                    # 11 秒以上 → 10 秒の塊が自動で追記される(flush を呼ばなくても)
		_scene._physics_process(DT)
	var r2: Dictionary = RFile.load_file(AUTO_A)
	_ok(r2["frames"].size() / Recorder.STRIDE >= n_before + 300, "10 秒ごとに自動で追記(%d → %d フレーム)" % [n_before, r2["frames"].size() / Recorder.STRIDE])
	# 設定 OFF: 記録も書き込みもしない。ON に戻すと、新しいファイル
	var ui = root.get_node("UiState")
	ui.replay_enabled = false
	var cnt_off: int = _scene.recorder.frame_count()
	for i in 120:
		_scene._physics_process(DT)
	_ok(_scene.recorder.frame_count() == cnt_off and _scene._auto_path == "", "OFF の間は、記録もファイルも動かない")
	ui.replay_enabled = true
	_scene.autosave_path_override = AUTO_B
	for i in 60:
		_scene._physics_process(DT)
	_ok(_scene._auto_path == AUTO_B and _scene.recorder.frame_count() > cnt_off, "ON に戻すと、新しいファイルへ記録")
	_test_playback()
	_test_camera()
	_final_cleanup()
	print("リプレイ場面のチェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)
	return true


## 場面を先に片付け(`_exit_tree` の書き残しが、後始末で消したファイルを作り直すため)、検査用のファイル(-a・-b・-c と付属)を消す(2026-12-11。-b が残っていた)。
func _final_cleanup() -> void:
	if _scene != null and is_instance_valid(_scene):
		root.remove_child(_scene)
		_scene.free()
	for p in [AUTO_A, AUTO_B, AUTO_C]:
		_cleanup_tracks(p)
		for q in [p, p + ".tmp"]:
			DirAccess.remove_absolute(ProjectSettings.globalize_path(q))


## 記録を捨て、新しいファイルに書き始める(再生の時刻が 0 から並ぶように)
func _fresh_file(sc, path: String) -> void:
	sc._autosave_flush()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	sc.autosave_path_override = path
	sc._auto_path = ""
	sc.recorder.clear()


## リプレイ p の付属ファイル(カメラ・トラック・コメント・一時ファイル)を消す
func _cleanup_tracks(p: String) -> void:
	for q in RFile.companions(p) + [p + ".cam.tmp"]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(q))


func _list() -> PackedStringArray:
	var d := ProjectSettings.globalize_path(RFile.DIR)
	if not DirAccess.dir_exists_absolute(d):
		return PackedStringArray()
	return DirAccess.get_files_at(d)


func _key_f8(shift := false, ctrl := false) -> void:
	var ev := InputEventKey.new()
	ev.keycode = KEY_F8
	ev.physical_keycode = KEY_F8
	ev.pressed = true
	ev.shift_pressed = shift
	ev.ctrl_pressed = ctrl
	_scene._unhandled_input(ev)


func _key(action: StringName) -> void:
	var ev := InputEventAction.new()
	ev.action = action
	ev.pressed = true
	_scene._unhandled_input(ev)


## 再生(R2): 入る・状態が記録どおりになる・物理が動かない・操作を受けない・シーク・抜けると元の状態へ戻る
func _test_playback() -> void:
	var sc = _scene
	sc.reset_to_start()
	_fresh_file(sc, AUTO_C)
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
	_fresh_file(sc, AUTO_C)                              # 新しいファイル(まだ何も書いていない)+ 空のメモリ
	_key(&"replay_toggle")
	_ok(not sc.replay_mode, "記録が空なら、再生に入らない")
	# 再生中の再スタートは、再生を抜ける
	for i in 120:
		sc._physics_process(DT)
	_key(&"replay_toggle")
	_ok(sc.replay_mode, "(再入)")
	sc.reset_to_start()
	_ok(not sc.replay_mode, "再スタートで再生を抜ける")


## カメラワーク(R3): 編集停止中(F11)の手動のカメラ・種類ごとのズーム・見回し / 編集中は操作がトラックに記録される(最初の編集で新しい .cam ができる。いじらなければ作らない)・自動生成・開き直し(最新のトラックのコピー)・Delete(後ろだけ消す)・抜けると視点が戻る
func _test_camera() -> void:
	var sc = _scene
	var Cam = load("res://scripts/replay_camera.gd")
	sc.reset_to_start()
	_fresh_file(sc, AUTO_C)
	_cleanup_tracks(AUTO_C)
	for i in 600:                                   # 10 秒
		sc._physics_process(DT)
	sc._cam_track.clear()
	var fov0: float = sc.camera.fov
	var tp0: bool = sc.third_person
	_key(&"replay_toggle")
	_ok(sc.replay_mode and sc._cam_eff_kind == Cam.COCKPIT and sc._cam_track.is_empty() and not sc._cam_edit_paused, "入った直後は、トラックが空・編集中・一人称(Cockpit)")
	sc._cam_track_path = ""
	_ok(RFile.track_files(AUTO_C).is_empty(), "いじらなければ、トラックのファイルは作らない")
	# --- 編集停止中(F11): 手動。記録しない ---
	_key(&"replay_cam_pause")
	_ok(sc._cam_edit_paused, "F11 で編集停止中")
	sc._update_replay_ui()
	_ok(sc._rec_badge.visible and sc._rec_badge.text.contains("編集停止中"), "編集停止中は左上に表示(%s)" % sc._rec_badge.text)
	_key(&"replay_cam_2")
	_ok(sc._cam_kind == Cam.CHASE and sc.third_person, "2 で Chase(外観視点)")
	_key(&"replay_cam_5")
	_ok(sc._cam_kind == Cam.OVAL and sc.third_person, "数字キー 5 で Oval を直接選ぶ")
	_key(&"replay_cam_1")
	_ok(sc._cam_kind == Cam.COCKPIT and not sc.third_person, "数字キー 1 で Cockpit")
	_key(&"replay_cam_3")
	sc._physics_process(DT)
	sc._process(0.016)
	_ok(sc._cam_kind == Cam.BROAD and sc.third_person, "数字キー 3 で Broad")
	_ok(sc._cam_track.is_empty() and RFile.track_files(AUTO_C).is_empty(), "編集停止中の操作は、トラックにも記録されず、ファイルも作らない")
	# Broad のカメラは、機体の真横
	var ac: Vector3 = sc.flight.pos
	var off: Vector3 = sc.camera.global_transform.origin - ac
	_ok(off.length() > 10.0 and off.length() < 80.0, "Broad のカメラは、機体の近く(%.1f m)" % off.length())
	var fwd: Vector3 = -sc.flight.basis.z
	_ok(absf(off.normalized().dot(fwd)) < 0.35, "Broad のカメラは、機体の真横(前後成分 %.2f)" % off.normalized().dot(fwd))
	# 種類ごとのズーム: Broad を寄る → Broad の距離が縮む。Chase の chase_zoom は変わらない
	var chase_before: float = sc.chase_zoom
	var d_before: float = off.length()
	sc._zoom_input(3.0)
	sc._physics_process(DT)
	sc._process(0.016)
	var d_after: float = (sc.camera.global_transform.origin - sc.flight.pos).length()
	_ok(d_after < d_before * 0.85, "ホイールで Broad の距離が縮む(%.1f → %.1f)" % [d_before, d_after])
	_ok(sc.chase_zoom == chase_before and sc._cam_zoom_of(Cam.BROAD) < 1.0 and sc._cam_zoom_of(Cam.OVAL) == 1.0, "ズームは種類ごと(Chase・Oval は変わらない)")
	# 一人称と Fly-by は、画角でズーム
	sc._cam_kind = Cam.COCKPIT
	sc._cam_sync_third(false)
	sc._zoom_input(5.0)
	sc._physics_process(DT)
	sc._process(0.016)
	_ok(sc._cam_zoom_of(Cam.COCKPIT) < 1.0 and sc.camera.fov < sc._cam_base_fov - 1.0, "Cockpit のホイールは画角(%.1f → %.1f)" % [sc._cam_base_fov, sc.camera.fov])
	# 見回し(手動の Broad)
	sc._cam_kind = Cam.BROAD
	sc._cam_sync_third(true)
	sc._cam_zoom[Cam.BROAD] = 1.0
	sc.look_yaw = 0.0
	sc._physics_process(DT)
	sc._process(0.016)
	var look_a: Vector3 = -sc.camera.global_transform.basis.z
	sc.look_yaw = 40.0
	sc._process(0.016)
	var look_b: Vector3 = -sc.camera.global_transform.basis.z
	_ok(look_a.angle_to(look_b) > 0.5, "手動のカメラは、見回しで向きが変わる(%.2f rad)" % look_a.angle_to(look_b))
	sc.look_yaw = 0.0
	_key(&"replay_cam_auto")
	_key(&"replay_cam_clear")
	_ok(sc._cam_track.is_empty() and RFile.track_files(AUTO_C).is_empty(), "編集停止中は、O・Delete も断られる")
	_key(&"replay_cam_pause")
	_ok(not sc._cam_edit_paused, "もう一度 F11 で編集を再開")
	sc._update_replay_ui()
	_ok(not sc._rec_badge.visible, "再開すると、表示が消える")
	# --- 編集中: 操作がトラックになる ---
	_key(&"replay_cam_auto")
	_ok(not sc._cam_track.is_empty(), "R で自動のトラック(%d キー)" % sc._cam_track.keys.size())
	var made: Array = RFile.track_files(AUTO_C)
	_ok(made.size() == 1 and sc._cam_track_path == made[0] and str(made[0]).begins_with(AUTO_C + ".") and str(made[0]).ends_with(".cam"), "最初の編集で、新しいトラックのファイル(<名前>.dfrp.<日時>.cam)ができる")
	sc._physics_process(DT)
	sc._process(0.016)
	var ev: Dictionary = sc._cam_track.evaluate(sc._replay_render_time())
	_ok(sc._cam_eff_kind == int(ev["kind"]), "トラックに従って、種類が決まる(%s)" % Cam.name_of(sc._cam_eff_kind))
	_ok(sc._cam_track.auto_count() == sc._cam_track.keys.size() and sc._cam_origin_text().begins_with("R·"), "R のキーは由来が R(CAM 行 = %s)。時間軸も、状態を受けて落ちない" % sc._cam_origin_text())
	_ok(sc._replay_bar != null and sc._replay_bar.get_script() != null, "操作バーの時間軸(replay_timeline.gd)がある")
	var panel_ctl := sc._replay_bar.get_parent().get_parent() as Control
	sc._process(0.016)
	await process_frame
	await process_frame
	_ok(panel_ctl.size.x <= 700.0, "操作バーのパネルの幅が、ヘルプの長い行で広がらない(%.0f px)" % panel_ctl.size.x)
	var n_keys: int = sc._cam_track.keys.size()
	sc._replay.seek(4.0)
	sc._replay_physics(0.0)
	var k_before: int = sc._cam_shown_kind()
	var z_before: float = sc._cam_shown_zoom()
	sc._zoom_input(3.0)
	_ok(sc._cam_shown_zoom() < z_before and sc._cam_track.keys.size() >= n_keys, "トラックに従っている間のホイールは、そのカメラの距離(画角)を、トラックに書く(%.2f → %.2f)" % [z_before, sc._cam_shown_zoom()])
	_key(&"replay_cam_3")
	var kn: int = Cam.BROAD
	_ok(sc._cam_shown_kind() == kn and sc._replay.time == 4.0, "数字キーが、その時刻のキーになり、すぐ映像が替わる")
	sc._replay.seek(1.0)
	sc._replay_physics(0.0)
	var k1: int = sc._cam_shown_kind()
	sc._replay.seek(4.5)
	sc._replay_physics(0.0)
	_ok(sc._cam_shown_kind() == kn and k1 != -1, "4 秒のキーは、その後も効く")
	# 2 のキーを押すたびに、Chase → 左斜め後ろ → 右斜め後ろ → Chase(Chase 系でないときは Chase)
	sc._replay.seek(6.0)
	sc._replay_physics(0.0)
	_key(&"replay_cam_2")
	var c1: int = sc._cam_shown_kind()
	_key(&"replay_cam_2")
	var c2: int = sc._cam_shown_kind()
	_key(&"replay_cam_2")
	var c3: int = sc._cam_shown_kind()
	_key(&"replay_cam_2")
	var c4: int = sc._cam_shown_kind()
	_ok(c1 == Cam.CHASE and c2 == Cam.CHASE_L and c3 == Cam.CHASE_R and c4 == Cam.FREE, "2 のキーの繰り返し: Chase → L → R → Free(%d %d %d %d)" % [c1, c2, c3, c4])
	_key(&"replay_cam_2")
	_key(&"replay_cam_2")
	sc._replay_physics(0.0)
	sc._process(0.016)
	_ok(sc._cam_eff_kind == Cam.CHASE_L and sc._cam_origin_text().contains("Chase L") and sc._cam_origin_text().begins_with("手動 2"), "Chase L の CAM 行は「手動 2·Chase L」(%s)" % sc._cam_origin_text())
	_key(&"replay_cam_5")
	_key(&"replay_cam_2")
	_ok(sc._cam_shown_kind() == Cam.CHASE, "ほかのカメラから 2 を押すと Chase")
	# 見回し(; で ON / OFF)。ON の間、向きをトラックに記録し、OFF で正面へ戻す記録を置く。トラックに従っている間は、記録を再生する
	sc._replay.seek(8.0)
	sc._replay_physics(0.0)
	var looks_before: int = sc._cam_track.looks.size()
	_key(&"replay_look")
	_ok(sc._look_on, "; で見回し ON")
	sc._mouse_yaw = 40.0                                          # マウスの見回し(apply_mouse_look が入れる値)
	sc._mouse_pitch = 10.0
	sc.look_yaw = 40.0
	sc.look_pitch = 10.0
	sc._process(0.016)
	sc._replay.seek(8.3)
	sc._replay_physics(0.0)
	sc._process(0.016)
	_ok(sc._cam_track.looks.size() >= looks_before + 2, "ON の間、見回しがトラックに記録される(%d → %d)" % [looks_before, sc._cam_track.looks.size()])
	_key(&"replay_look")
	_ok(not sc._look_on and sc.look_yaw == 0.0, "もう一度 ; で OFF(正面へ)")
	var tr = sc._cam_track
	_ok(tr.look_at(8.3).is_equal_approx(Vector2(40.0, 10.0)) and tr.look_at(8.3 + Track.LOOK_EASE_S + 0.01) == Vector2.ZERO, "OFF で、記録した向きから正面へ戻す")
	sc._replay.seek(8.3)
	sc._replay_physics(0.0)
	_ok(sc._look_now(8.3).is_equal_approx(Vector2(40.0, 10.0)), "OFF のとき、トラックに従って、記録した見回しを再生する")
	# Free: 選ぶと見回し ON、別のカメラへ替えると OFF(正面へ戻す記録)
	sc._replay.seek(12.0)
	sc._replay_physics(0.0)
	sc._cam_select(Cam.FREE)
	_ok(sc._look_on and sc._cam_shown_kind() == Cam.FREE, "Free を選ぶと、見回しが ON")
	var free_key_t: float = -1.0
	for k in sc._cam_track.keys:
		if int(k["kind"]) == Cam.FREE:
			free_key_t = float(k["t"])
	_ok(absf(free_key_t - sc._replay.time) < 0.3 and int(sc._cam_track.evaluate(free_key_t - 0.5)["kind"]) != Cam.FREE, "Free のキーは、選んだ時刻から(0 秒から Free に書き換えない。キー %s)" % str(sc._cam_track.keys.map(func(k): return [snappedf(float(k["t"]), 0.01), k["kind"]])))
	sc._cam_pause_toggle()
	_ok(not sc._look_on, "F11 で編集停止にすると、見回しは OFF(終わりの記録を置く)")
	sc._cam_pause_toggle()
	sc._process(0.016)
	_ok(sc._cam_eff_kind == Cam.FREE and sc._cam_origin_text().begins_with("手動 2·Free"), "CAM 行は「手動 2·Free」(%s)" % sc._cam_origin_text())
	sc._cam_select(Cam.CHASE)
	_ok(not sc._look_on, "Free から替えると、見回しが OFF")
	# 固定カメラ(F8)・飛行カメラ(F5)
	var n_spots: int = sc._cam_track.spots.size()
	_key_f8()
	_ok(sc._cam_shown_kind() == Cam.FIXED and sc._cam_track.spots.size() == n_spots + 1, "F8: 固定点が無ければ、登録して選ぶ(この検査の地形には空港が無いので、いまの位置)")
	var spot_a: int = sc._cam_shown_spot()
	sc._process(0.016)
	sc._physics_process(DT)
	_ok(sc.camera.global_position.distance_to(sc._cam_track.spot_pos(spot_a)) < 0.5, "固定カメラの位置は、登録した固定点")
	_ok(sc._cam_origin_text().begins_with("手動 F8·Fixed"), "CAM 行は「手動 F8·Fixed」(%s)" % sc._cam_origin_text())
	sc._fly_toggle()
	_ok(sc._fly_on and not sc._replay.playing, "F5: 飛行カメラ ON。再生は止まる")
	sc._fly_pos += Vector3(0.0, 0.0, 40.0)
	sc._process(0.016)
	_key_f8(true)
	_ok(not sc._fly_on and sc._cam_track.spots.size() == n_spots + 2 and sc._cam_shown_spot() == n_spots + 1, "Shift+F8: 飛行カメラの位置を、新しい固定点に登録して選ぶ(飛行カメラは OFF)")
	_key_f8()
	_ok(sc._cam_shown_spot() == n_spots, "F8: 次の固定点へ(巡回)")
	sc._replay.seek(5.0)
	_key(&"replay_cam_2")
	sc._replay_physics(0.0)
	sc._process(0.016)
	_ok(not sc._tower_hidden, "固定カメラを離れると、管制塔は隠さない")
	var reloaded = preload("res://scripts/replay_camera_track.gd").new()
	_ok(reloaded.from_json(sc._cam_track.to_json()) == sc._cam_track.keys.size() and reloaded.spots.size() == sc._cam_track.spots.size(), "固定点つきのトラックが、JSON で往復する")
	# 保存した最新のトラックのコピーで、開き直す。いじらなければ、新しいファイルは作らない
	var saved_keys: int = sc._cam_track.keys.size()
	_ok(sc.replay_open_file(sc._replay_path), "ファイルを開き直せる")
	_ok(sc._cam_track.keys.size() == saved_keys and sc._cam_track_path == "", "開き直すと、最新のトラックのコピーが作業用になる(%d キー。まだファイルは作らない)" % sc._cam_track.keys.size())
	_ok(RFile.track_files(AUTO_C).size() == 1, "いじらずに終われば、新しいトラックは作られない")
	# いじると、新しいファイルになる。元のトラックは変わらない
	var orig: String = RFile.track_files(AUTO_C)[0]
	var orig_text := FileAccess.get_file_as_string(orig)
	sc._replay.seek(2.0)
	sc._replay_physics(0.0)
	_key(&"replay_cam_6")
	var all: Array = RFile.track_files(AUTO_C)
	_ok(all.size() == 2 and sc._cam_track_path != orig and FileAccess.get_file_as_string(orig) == orig_text, "いじると、新しいトラックのファイルができる(元のトラックは、そのまま)")
	_ok(RFile.list_tracks(AUTO_C).size() == 2 and str(RFile.list_tracks(AUTO_C)[0]["path"]) == sc._cam_track_path, "一覧は、新しい順(いちばん上が、いま作ったもの)")
	sc._physics_process(DT)
	sc._process(0.016)
	_ok(not sc._cam_track.auto_count() == sc._cam_track.keys.size() and sc._cam_origin_text().begins_with("手動 6·"), "手動で選んだカットは、由来が手動(CAM 行 = %s)。O のカットは残る(%d 個)" % [sc._cam_origin_text(), sc._cam_track.auto_count()])
	# Delete: いまの時刻より後のキーを消す
	sc._replay.seek(2.0)
	sc._replay_physics(0.0)
	var before_del: int = sc._cam_track.keys.size()
	_key(&"replay_cam_clear")
	var after_ok := true
	for k in sc._cam_track.keys:
		if float(k["t"]) > 2.0:
			after_ok = false
	_ok(after_ok and sc._cam_track.keys.size() < before_del, "Delete で、いまの時刻より後のキーが消える(%d → %d)" % [before_del, sc._cam_track.keys.size()])
	_ok(RFile.track_files(AUTO_C).size() == 2, "Delete は、新しいファイルを足さない(いまのトラックへ保存)")
	# 書き出しの区間(R6): 9 = イン、0 = アウト、Backspace = 消す。トラックのファイルに保存される。編集停止中は断る
	sc._replay.seek(1.0)
	_key(&"replay_mark_in")
	sc._replay.seek(1.8)
	_key(&"replay_mark_out")
	_ok(is_equal_approx(sc._cam_track.in_t, 1.0) and is_equal_approx(sc._cam_track.out_t, 1.8), "I / O で、書き出しの区間がトラックに入る(%.1f–%.1f)" % [sc._cam_track.in_t, sc._cam_track.out_t])
	var rinfo: Dictionary = RFile.track_info(sc._cam_track_path)
	_ok(is_equal_approx(float(rinfo["in"]), 1.0) and is_equal_approx(float(rinfo["out"]), 1.8), "区間はトラックのファイルへ保存される")
	_ok(RFile.track_files(AUTO_C).size() == 2, "区間の指定は、新しいファイルを足さない")
	sc._replay.seek(0.5)
	_key(&"replay_mark_out")
	_ok(sc._cam_track.in_t < 0.0 and is_equal_approx(sc._cam_track.out_t, 0.5), "アウトをインより前に置くと、インを外す")
	_key(&"replay_mark_clear")
	_ok(sc._cam_track.in_t < 0.0 and sc._cam_track.out_t < 0.0, "Backspace で区間が消える")
	_key(&"replay_cam_pause")
	_key(&"replay_mark_in")
	_ok(sc._cam_track.in_t < 0.0, "編集停止中は、区間を指定できない")
	_key(&"replay_cam_pause")
	# 時刻の再現(2026-12-09 user 指示): 再生中は記録の時刻で TimeState を動かし(1 日目固定)、T で次の時間帯へずらす(トラックに保存)。抜けると戻る
	sc._replay.seek(1.0)
	sc._replay_physics(0.0)
	var rec_clock: float = fposmod(float(sc._replay.sample()[Recorder.F_CLOCK]) + float(sc._cam_track.clock_offset), 86400.0)
	_ok(_ts.driven and _ts.day == 1 and absf(_ts.time_sec - rec_clock) < 0.01, "再生中は、記録の時刻になる(%.0f 秒。driven)" % _ts.time_sec)
	var before_h: float = _ts.hour_float()
	var off_before: float = sc._cam_track.clock_offset
	_ts.driven_phase_jump.emit()
	var want_h := 5.0
	for st in _ts.PHASE_STARTS:
		if st > before_h:
			want_h = st
			break
	if want_h <= before_h:
		want_h = _ts.PHASE_STARTS[0]
	_ok(absf(_ts.hour_float() - want_h) < 0.01 and sc._cam_track.clock_offset != off_before, "T で、次の時間帯の先頭へずれる(%.2f → %.2f 時)" % [before_h, _ts.hour_float()])
	var saved_t := Track.new()
	saved_t.load_file(sc._cam_track_path)
	_ok(absf(saved_t.clock_offset - sc._cam_track.clock_offset) < 0.01, "ずらしは、トラックのファイルに保存される(%.0f 秒)" % saved_t.clock_offset)
	sc._replay.seek(2.0)
	sc._replay_physics(0.0)
	_ok(absf(_ts.time_sec - fposmod(float(sc._replay.sample()[Recorder.F_CLOCK]) + float(sc._cam_track.clock_offset), 86400.0)) < 0.01, "シークしても、記録の時刻 + ずらしに追従する")
	_key(&"replay_cam_pause")
	var off_paused: float = sc._cam_track.clock_offset
	_ts.driven_phase_jump.emit()
	_ok(sc._cam_track.clock_offset == off_paused, "編集停止中は、T のずらしを断る")
	_key(&"replay_cam_pause")
	# コメント(トラック)
	sc._cam_track.comment = "離陸から着陸まで"
	sc._cam_touched()
	_ok(RFile.track_info(sc._cam_track_path)["comment"] == "離陸から着陸まで" and RFile.list_tracks(AUTO_C)[0]["comment"] == "離陸から着陸まで", "トラックのコメントが、.cam に保存される")
	# 抜けると、視点・画角が戻る
	_key(&"replay_toggle")
	_ok(not sc.replay_mode and sc.third_person == tp0 and absf(sc.camera.fov - fov0) < 1e-3, "抜けると、視点の種類・画角が、入る前に戻る")
	# ファイルの再生のあとの、メモリの再生は、前のカット割りを持ち越さない
	_ok(not sc._cam_track.is_empty(), "(前提)ファイルの再生のトラックが、作業用に残っている")
	sc._auto_failed = true
	_key(&"replay_toggle")
	_ok(sc.replay_mode and sc._replay_path == "" and sc._cam_track.is_empty() and sc._cam_track_path == "", "メモリの再生は、空のトラックで始まる")
	_key(&"replay_cam_6")
	_ok(RFile.track_files(AUTO_C).size() == 2, "メモリの再生では、トラックのファイルを作らない")
	_key(&"replay_toggle")
	sc._auto_failed = false
	_ok(not _ts.driven, "再生を抜けると、TimeState の driven が切れる")
	# 後始末
	for p in [AUTO_A, AUTO_B, AUTO_C]:
		_cleanup_tracks(p)
		for q in [p, p + ".tmp"]:
			DirAccess.remove_absolute(ProjectSettings.globalize_path(q))
