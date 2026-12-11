extends SceneTree
## JP: リプレイの標的カメラ(9・0)の、追う標的の規則の検査(headless で動く。2026-12-12)。
##
##   godot4 --headless --path . --script res://tools/checks/target_cam_check.gd
##
## 確かめること(`f16_scene.gd` の `_tgt_cam_update`・`_tgt_cam_kind`):
##  1. 生きている間は、選んでいる標的を追う。選択が別の生きている標的に変わったら、即座にそちらへ
##  2. 選択が無いとき、最も近い標的が入れ替わっても、追っている標的を保つ
##  3. 敵機を撃破: 爆発が収まるまで(2.2 s)撃破された位置で待ち、待ち終えたら次の標的へ
##  4. バルーンを撃破: 0.9 s で次へ
##  5. 生きている標的が無くなる: 待ったあと、実効のカメラが Chase(2)に替わる。標的が復活すれば、9・0 に戻る
##  6. シーク(時刻の巻き戻し)で、状態を捨てる
## 状態機械だけを、標的の一覧(人形の遊び場の weapons.targets)を書き換えて検査する。

var _failed := 0
var _started := false


func _ok(cond: bool, msg: String) -> void:
	if not cond:
		_failed += 1
		print("NG: ", msg)


func _tg(x: float, alive := true, balloon := false) -> Dictionary:
	return {"pos": Vector3(x, 0, 0), "vel": Vector3.ZERO, "radius": 10.0, "alive": alive, "balloon": balloon}


func _process(_delta: float) -> bool:
	if _started:
		return true
	_started = true
	var GameRange = load("res://scripts/game_range.gd")
	var ui = root.get_node("UiState")
	ui.cfg_path = "user://ui_check.cfg"
	ui.weapons_load.clear()
	var sc = load("res://scenes/f16.tscn").instantiate()
	sc.al_log_path = "user://autoland_log_check.txt"
	sc.use_dev_cfg = false
	sc.get_node("ColonyShell").terrain_dir = "user://terrain/__none__"
	root.add_child(sc)
	var gr = GameRange.new()
	sc._replay_range = gr
	var w = gr.weapons
	var own := Vector3.ZERO
	var F: int = sc.ReplayCamera.FROM_TARGET
	# 1. 選択に従う・即座の切り替え
	w.targets = [_tg(100.0), _tg(200.0), _tg(300.0)]
	w.selected = 1
	sc._tgt_cam_update(own, 0.0)
	_ok(sc._tgt_id == 1, "選んでいる標的 1 を追う(%d)" % sc._tgt_id)
	w.selected = 2
	sc._tgt_cam_update(own, 0.1)
	_ok(sc._tgt_id == 2, "選択が変わったら、即座に 2 へ(%d)" % sc._tgt_id)
	# 2. 選択なし: 追っている標的を保つ(最も近い標的が入れ替わっても)
	w.selected = -1
	w.targets[0]["pos"] = Vector3(10.0, 0, 0)                    # 標的 0 のほうが近くなる
	sc._tgt_cam_update(own, 0.2)
	_ok(sc._tgt_id == 2, "選択が無くても、追っている標的 2 を保つ(%d)" % sc._tgt_id)
	# 3. 敵機の撃破: 2.2 s 待つ
	w.targets[2]["alive"] = false
	sc._tgt_cam_update(own, 1.0)
	_ok(sc._tgt_id == 2 and sc._tgt_hold_until > 1.0, "撃破された標的 2 の位置で待つ(id %d)" % sc._tgt_id)
	_ok(sc._tgt_result.get("pos", Vector3.INF).is_equal_approx(Vector3(300, 0, 0)), "待つ間は、撃破された位置を見る")
	sc._tgt_cam_update(own, 2.0)
	_ok(sc._tgt_id == 2, "撃破の 1.0 s 後は、まだ待つ")
	sc._tgt_cam_update(own, 2.6)
	sc._tgt_cam_update(own, 3.1)
	_ok(sc._tgt_id == 2, "撃破の 2.1 s 後は、まだ待つ(待ちは 2.2 s)")
	sc._tgt_cam_update(own, 3.3)
	_ok(sc._tgt_id == 0, "2.2 s 後に、最も近い生きている標的 0 へ(%d)" % sc._tgt_id)
	# 4. バルーンの撃破: 0.9 s
	w.targets = [_tg(100.0, true, true), _tg(200.0, true, true)]
	w.selected = 0
	sc._tgt_cam_reset()
	sc._tgt_cam_update(own, 10.0)
	_ok(sc._tgt_id == 0, "バルーン 0 を追う")
	w.targets[0]["alive"] = false
	w.selected = 1                                               # 撃破のとき、選択は次へ移る(自動)
	sc._tgt_cam_update(own, 10.5)
	_ok(sc._tgt_id == 0, "バルーンの撃破でも、選択が移っただけでは、すぐには切り替えない")
	sc._tgt_cam_update(own, 11.0)
	_ok(sc._tgt_id == 0, "バルーンの撃破の 0.5 s 後は、まだ待つ")
	sc._tgt_cam_update(own, 11.5)
	_ok(sc._tgt_id == 1, "0.9 s 後に、次のバルーン 1 へ(%d)" % sc._tgt_id)
	# 5. 全部撃破: 待ったあと Chase
	w.targets[1]["alive"] = false
	sc._tgt_cam_update(own, 12.0)
	_ok(sc._tgt_id == 1 and not sc._tgt_result.is_empty(), "最後の 1 つの撃破: 待つ間は、標的カメラのまま")
	_ok(sc._tgt_cam_kind(F) == F, "待つ間は、9 のまま")
	sc._tgt_cam_update(own, 13.0)
	_ok(sc._tgt_id == -1 and sc._tgt_result.is_empty(), "待ち終えて、生きている標的が無い")
	_ok(sc._tgt_cam_kind(sc.ReplayCamera.FROM_TARGET) == sc.ReplayCamera.CHASE, "9 → Chase に替わる")
	_ok(sc._tgt_cam_kind(sc.ReplayCamera.TO_TARGET) == sc.ReplayCamera.CHASE, "0 → Chase に替わる")
	_ok(sc._tgt_cam_kind(sc.ReplayCamera.COCKPIT) == sc.ReplayCamera.COCKPIT, "ほかのカメラは、替えない")
	w.targets[1]["alive"] = true
	sc._tgt_cam_update(own, 13.1)
	_ok(sc._tgt_id == 1 and sc._tgt_cam_kind(sc.ReplayCamera.FROM_TARGET) == sc.ReplayCamera.FROM_TARGET, "標的が復活したら、9 に戻る")
	# 6. 巻き戻し: 状態を捨てる
	w.targets = [_tg(100.0), _tg(200.0)]
	w.selected = 1
	sc._tgt_cam_update(own, 5.0)
	_ok(sc._tgt_id == 1, "巻き戻し: 新しい時刻で選び直す")
	w.selected = 0
	sc._tgt_cam_update(own, 0.0)
	_ok(sc._tgt_id == 0, "巻き戻し(時刻が戻った)で、状態を捨て、選択 0 を追う")
	# 待ちの最中に巻き戻す: 待ちを捨てて、選び直す
	w.targets = [_tg(100.0), _tg(200.0)]
	w.selected = 1
	sc._tgt_cam_reset()
	sc._tgt_cam_update(own, 20.0)
	w.targets[1]["alive"] = false
	w.selected = 0
	sc._tgt_cam_update(own, 20.5)
	_ok(sc._tgt_id == 1 and sc._tgt_hold_until > 0.0, "撃破の待ちに入る")
	w.targets[1]["alive"] = true
	sc._tgt_cam_update(own, 19.0)
	_ok(sc._tgt_id == 0 and sc._tgt_hold_until < 0.0, "待ちの最中に巻き戻すと、待ちを捨てて選び直す(選択 0)")
	# 標的が無い記録
	w.targets = []
	w.selected = -1
	sc._tgt_cam_update(own, 0.1)
	_ok(sc._tgt_result.is_empty() and sc._tgt_cam_kind(sc.ReplayCamera.TO_TARGET) == sc.ReplayCamera.CHASE, "標的が無い記録: 0 も Chase")
	sc.free()
	gr.free()
	print("target_cam_check: ", "OK" if _failed == 0 else "NG %d" % _failed)
	quit(0 if _failed == 0 else 1)
	return true
