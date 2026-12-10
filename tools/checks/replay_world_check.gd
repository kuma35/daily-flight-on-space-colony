extends SceneTree
## JP: リプレイの R4(自機以外の記録・再生。SPECS/replay.md)の検査(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/replay_world_check.gd
##
## 確かめること:
##  1. ゲームモードを変えると、記録が新しいファイルに分かれる(短い前のファイルは消える)。出発・墜落の再スタートでは分けない
##  2. 対戦で、敵機・曳光弾・ゲームの MSL・爆発・HUD の状態と文字が記録される(ヘッダに game_mode)
##  3. 形式 4 の往復で、ワールドと文字がフレームと同じ数で戻る。形式 3 のファイルも読める(ワールドは空)
##  4. 再生: 人形の遊び場が、記録の敵機の位置・標的・MSL と煙を描き、いまの遊び場は隠れる。爆発は順方向で越えたときだけ
##  5. 抜けると、人形が消え、いまの遊び場が戻る。メモリの再生でも、ワールドが使える
## 物理ステップは _physics_process() を直接呼んで進める。検査用のファイル名を使い、最後に消す。

const Recorder = preload("res://scripts/replay_recorder.gd")
const RFile = preload("res://scripts/replay_file.gd")
var GameRange                                               # game_range.gd は Autoload(SoundManager)を使うので、起動後に load する
var _started := false
const Missile = preload("res://scripts/f16_missile.gd")
const DT := 1.0 / 60.0
const W_A := "user://replays/replay-worldcheck-a.dfrp"
const W_B := "user://replays/replay-worldcheck-b.dfrp"
const W_OLD := "user://replays/replay-worldcheck-old.dfrp"
const W_RT := "user://replays/replay-worldcheck-rt.dfrp"

var _failed := 0
var _scene: Node3D


func _ok(cond: bool, msg: String) -> void:
	if not cond:
		_failed += 1
		print("NG: ", msg)


func _process(_delta: float) -> bool:
	if _started:
		return true                                          # 途中の実行時エラーで、もう一度最初から回さない
	_started = true
	GameRange = load("res://scripts/game_range.gd")
	# 人形を、自機と同じ時刻へ外挿する時間(標的を見るカメラも使う。2026-12-11)
	_ok(is_equal_approx(GameRange.puppet_render_dt(1.0, 30), 0.0) and is_equal_approx(GameRange.puppet_render_dt(0.0, 30), -1.0 / 30.0) and is_equal_approx(GameRange.puppet_render_dt(0.25, 60), -0.75 / 60.0), "puppet_render_dt: frac = 1 で 0、frac = 0 で -1 ステップ、途中は比例")
	_ok(is_equal_approx(GameRange.puppet_render_dt(2.0, 30), 0.0) and is_equal_approx(GameRange.puppet_render_dt(0.0, 30), GameRange.puppet_render_dt(0.0, 30)), "puppet_render_dt: frac の範囲外は 0〜1 に収める")
	var ui = root.get_node("UiState")
	ui.cfg_path = "user://ui_check.cfg"
	ui.weapons_load.clear()
	ui.replay_enabled = true
	ui.replay_min_seconds = 120
	ui.game_mode = 0
	_cleanup()
	_scene = load("res://scenes/f16.tscn").instantiate()
	_scene.al_log_path = "user://autoland_log_check.txt"
	_scene.use_dev_cfg = false
	_scene.get_node("ColonyShell").terrain_dir = "user://terrain/__none__"
	_scene.autosave_path_override = W_A
	root.add_child(_scene)
	var sc = _scene
	for i in 60:
		sc._physics_process(DT)
	sc._autosave_flush()
	_ok(sc._auto_path == W_A and FileAccess.file_exists(W_A), "通常飛行で、ファイル A に記録")
	_ok(int(RFile.load_file(W_A)["header"].get("game_mode", -1)) == 0, "ヘッダの game_mode = 通常")
	# 1. 再スタート(墜落・出発)では分けない
	sc.reset_to_start()
	_ok(sc._auto_path == W_A, "再スタートでは、同じファイルのまま")
	# 1. モードを変えると、分かれる
	sc.autosave_path_override = W_B
	ui.set_game_mode(3)                                     # 対戦(changed → _on_ui_changed → reset_to_start)
	_ok(sc._auto_path == "", "モードを変えると、ファイル A を閉じる")
	_ok(not FileAccess.file_exists(W_A), "短い(120 秒未満)ファイル A は消える")
	_ok(sc.recorder.frame_count() == 0, "メモリの記録も捨てる")
	var gr = sc.game_range
	_ok(gr._enemies.size() == 3, "対戦の敵機 3 機(%d)" % gr._enemies.size())
	for i in 60:
		sc._physics_process(DT)
	_ok(sc._auto_path == W_B, "新しいファイル B に記録")
	# 2. 撃つ・MSL・撃墜
	Input.action_press(&"fire_gun")
	for i in 30:
		sc._physics_process(DT)
	Input.action_release(&"fire_gun")
	_ok(gr.weapons.bullet_pos.size() > 0, "曳光弾が飛んでいる(%d)" % gr.weapons.bullet_pos.size())
	gr.missile.seeker = Missile.Seeker.LOCK
	gr.missile.seeker_target = 1
	gr.missile.sel_kind = Missile.Kind.IR
	_ok(gr.missile.fire(sc.flight.pos, sc.flight.vel, sc.flight.to_world(Vector3.RIGHT, sc.flight.basis)), "ゲームの MSL を撃てる(検査用にロック)")
	for i in 60:
		sc._physics_process(DT)
	gr.weapons.targets[2]["alive"] = false                   # 撃墜(次の step_enemies で爆発)
	for i in 30:
		sc._physics_process(DT)
	for i in 120:
		sc._physics_process(DT)
	sc._autosave_flush()
	var r: Dictionary = RFile.load_file(W_B)
	_ok(bool(r["ok"]), "B を読める: %s" % str(r["error"]))
	var nfr: int = (r["frames"] as PackedFloat64Array).size() / Recorder.STRIDE
	_ok((r["world"] as Array).size() == nfr and (r["texts"] as PackedStringArray).size() == nfr, "ワールド・文字がフレームと同じ数(%d)" % nfr)
	_ok(int(r["header"].get("game_mode", -1)) == 3, "ヘッダの game_mode = 対戦")
	var seen := _types_in(r["world"])
	for t in [GameRange.REC_ENEMY, GameRange.REC_TRACER, GameRange.REC_MISSILE, GameRange.REC_EXPLOSION, GameRange.REC_HUD]:
		_ok(seen.has(t), "記録に型 %d がある" % t)
	_ok(str(r["texts"][nfr - 1]).contains("ENEMY 1/3"), "HUD の文字に撃墜数(%s)" % str(r["texts"][nfr - 1]).replace("\n", " | "))
	# サイズの目安
	var fsize := FileAccess.open(W_B, FileAccess.READ).get_length()
	var dur := float(r["header"]["duration"])
	print("対戦の記録: %.1f 秒・%d バイト(約 %.2f MB/分)" % [dur, fsize, float(fsize) / maxf(dur, 0.1) * 60.0 / 1048576.0])
	# 3. 往復と、形式 3
	_ok(RFile.save(W_RT, r["header"], r["frames"], [r["world"], r["texts"]]) == OK, "形式 4 で保存")
	var rt: Dictionary = RFile.load_file(W_RT)
	_ok(bool(rt["ok"]) and rt["world"] == r["world"] and rt["texts"] == r["texts"], "形式 4 の往復で、ワールドと文字が一致")
	_ok(RFile.frame_count(W_RT) == nfr, "frame_count(形式 4)= %d" % RFile.frame_count(W_RT))
	_write_format3(W_OLD, r["frames"])
	var old: Dictionary = RFile.load_file(W_OLD)
	_ok(bool(old["ok"]) and (old["world"] as Array).size() == nfr and (old["world"][0] as PackedFloat32Array).is_empty(), "形式 3 も読める(ワールドは空): %s" % str(old["error"]))
	_ok(RFile.frame_count(W_OLD) == nfr, "frame_count(形式 3)")
	# 4. 再生
	_ok(sc.replay_open_file(W_B), "B を再生")
	_ok(sc.replay_mode and not gr.visible, "再生中は、いまの遊び場を隠す")
	var pr = sc._replay_range
	_ok(pr != null and pr.visible and pr.puppet, "人形の遊び場が出る")
	sc._replay.seek(1.5)                                     # MSL を撃つ前
	sc._physics_process(DT)
	_ok(pr.weapons.targets.size() == 3, "人形の標的 3(%d)" % pr.weapons.targets.size())
	var e0 := _first_enemy(sc._replay_rec)
	_ok(e0.size() > 0 and pr._puppet_enemy_nodes.size() >= 1, "人形の敵機がある")
	if e0.size() > 0 and pr._puppet_enemy_nodes.size() >= 1:
		_ok(pr._puppet_enemy_nodes[0].position.distance_to(Vector3(e0[4], e0[5], e0[6])) < 0.01, "人形の敵機の位置 = 記録(補間)の位置")
	# MSL が飛んでいる時刻: 記録で探す
	var msl_t := _time_of_type(r, GameRange.REC_MISSILE, 20)
	_ok(msl_t >= 0.0, "MSL の飛んでいる時刻がある")
	sc._replay.seek(msl_t)
	sc._physics_process(DT)
	var fl: Array = pr.missile.flights()
	_ok(fl.size() >= 1 and (fl[0].trail as PackedVector3Array).size() >= 10, "人形の MSL と煙(点 %d)" % ((fl[0].trail as PackedVector3Array).size() if fl.size() > 0 else -1))
	# 爆発: 順方向で越えたときだけ出す
	var ex_t := _time_of_type(r, GameRange.REC_EXPLOSION, 0)
	sc._replay.seek(maxf(ex_t - 0.2, 0.0))
	sc._physics_process(DT)
	var c0: int = pr.get_child_count()
	for i in 30:
		sc._physics_process(DT)
	_ok(pr.get_child_count() >= c0 + 2, "順方向で爆発を越えると、爆発が出る(%d → %d)" % [c0, pr.get_child_count()])
	var c1: int = pr.get_child_count()
	sc._replay.seek(ex_t + 0.05)
	sc._physics_process(DT)
	_ok(pr.get_child_count() == c1, "シークでは、爆発を出さない")
	sc._process(0.016)                                       # HUD(記録の文字・人形の update_hud)
	_ok(str(sc.hud.extra_lines).contains("ENEMY"), "再生中の HUD の行は、記録の文字(%s)" % str(sc.hud.extra_lines))
	# 5. 抜ける
	sc.replay_toggle()
	_ok(not sc.replay_mode and gr.visible and not pr.visible, "抜けると、いまの遊び場が戻り、人形が消える")
	_ok(pr.weapons.targets.is_empty() and pr.missile.flights().is_empty(), "人形は空になる")
	# メモリの再生
	sc.autosave_path_override = "/dev/null"
	sc._auto_path = ""
	sc._auto_failed = true                                   # ファイルを使わない(メモリの再生)
	for i in 60:
		sc._physics_process(DT)
	sc._replay_path = ""
	var wf: Array = sc.recorder.world_frames()
	_ok((wf[0] as Array).size() == sc.recorder.frame_count(), "メモリのワールドもフレームと同じ数")
	sc.replay_toggle()
	_ok(sc.replay_mode and sc._replay_world != null and sc._replay_world.has_data(), "メモリの再生でも、ワールドを使う")
	sc.replay_toggle()
	# 人形のリング: 多い記録の後に、少ない記録(同じ半径)を当てても、範囲外を読まない(critic 指摘 1)
	var rr = sc._replay_range
	var three := PackedFloat32Array([GameRange.REC_RACE, 10.0])
	for i in 3:
		three.append_array(PackedFloat32Array([GameRange.REC_RING, i, 100.0 * i, 0.0, 0.0, 1.0, 0.0, 0.0, 2.0 if i == 0 else 1.0]))
	rr.apply_snapshot(three)
	_ok(rr._race_nodes.size() == 3, "人形のリング 3")
	rr.apply_snapshot(PackedFloat32Array([GameRange.REC_RACE, 10.0, GameRange.REC_RING, 0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 2.0]))
	_ok(rr._race_nodes.size() == 1 and rr._race_nodes[0].visible, "少ない記録では、余りのリングを消す")
	rr.puppet_clear()
	ui.game_mode = 0
	print("リプレイ R4 のチェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	_cleanup()
	quit(0 if _failed == 0 else 1)
	return true


func _types_in(world: Array) -> Dictionary:
	var out := {}
	for rec in world:
		var k := 0
		while k < rec.size():
			var t := int(rec[k])
			var n: int = GameRange.REC_LEN.get(t, 0)
			if n <= 0:
				break
			out[t] = true
			k += n
	return out


## 記録で、型 typ が最初に出るフレームの時刻(+ after フレーム)。無ければ -1。
func _time_of_type(r: Dictionary, typ: int, after: int) -> float:
	var fr: PackedFloat64Array = r["frames"]
	var t0 := fr[Recorder.F_T]
	for i in (r["world"] as Array).size():
		var rec: PackedFloat32Array = r["world"][i]
		var k := 0
		while k < rec.size():
			var t := int(rec[k])
			var n: int = GameRange.REC_LEN.get(t, 0)
			if n <= 0:
				break
			if t == typ:
				var j := mini(i + after, (r["world"] as Array).size() - 1)
				return fr[j * Recorder.STRIDE + Recorder.F_T] - t0
			k += n
	return -1.0


func _first_enemy(rec: PackedFloat32Array) -> PackedFloat32Array:
	var k := 0
	while k < rec.size():
		var t := int(rec[k])
		var n: int = GameRange.REC_LEN.get(t, 0)
		if n <= 0:
			break
		if t == GameRange.REC_ENEMY and rec[k + 2] > 0.5:
			return rec.slice(k, k + n)
		k += n
	return PackedFloat32Array()


## 形式 3(ワールドなし)のファイルを、手で書く。
func _write_format3(path: String, frames: PackedFloat64Array) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	var h := RFile.make_header("f16", null, frames)
	h["format"] = 3
	f.store_buffer(RFile.MAGIC.to_ascii_buffer())
	f.store_pascal_string(JSON.stringify(h))
	f.store_32(Recorder.STRIDE)
	var n := frames.size() / Recorder.STRIDE
	var at := 0
	while at < n:
		var cnt := mini(RFile.CHUNK_FRAMES, n - at)
		var comp := frames.slice(at * Recorder.STRIDE, (at + cnt) * Recorder.STRIDE).to_byte_array().compress(FileAccess.COMPRESSION_ZSTD)
		f.store_32(cnt)
		f.store_32(comp.size())
		f.store_buffer(comp)
		at += cnt
	f.close()


func _cleanup() -> void:
	for p in [W_A, W_B, W_OLD, W_RT]:
		for q in [p, p + ".tmp"] + RFile.companions(p):
			if FileAccess.file_exists(q):
				DirAccess.remove_absolute(ProjectSettings.globalize_path(q))
