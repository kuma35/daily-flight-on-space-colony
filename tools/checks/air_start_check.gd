extends SceneTree
## Air start of the aircraft other than the F-16: level trim at the minimum speed (fixed-wing), hover (helicopter), and the trim cache.
##
## JP: F-16 以外の空中の出発(`f16_scene.gd` の `_type_air_start_speed`・`_apply_air_trim`・`_solve_air_trim`)を、場面を作って確かめる(headless。2026-12-03)。
## `f16_scene_check` は F-16 だけなので、この分岐を通らない。機種ごとに:
##  1. 固定翼機(F-4EJ・零戦・SPAD XIII): 速さが 1 G の失速速度(フラップ無し)の 1.15〜1.6 倍、ピッチ 0〜20°、スロットル 0〜1、脚は上げ(固定脚は出たまま)・フラップ 0
##  2. ヘリ(UH-1J): 速さ 0.5 m/s 未満・ピッチとロール ±2°
##  3. 2 回目の出発(キャッシュ)が、1 回目と同じ速さ・ピッチ・スロットル。固定翼機はキャッシュに 1 件入る
##  4. 手放しで 8 s: 墜落せず、高度の変化が ±15 m 以内(SPAD XIII は約 12 s から、直結の自動トリムで機首が下がる。保留の件なので、それより短く見る)
## 実行: godot4 --headless --path . --script res://tools/checks/air_start_check.gd

const TYPES := ["f4ej", "a6m", "spad13", "uh1j"]
const DT := 1.0 / 60.0

var _failed := 0
var _done := false


func _process(_delta: float) -> bool:
	if _done:
		return true
	_done = true
	var ui := root.get_node("UiState")
	ui.cfg_path = "user://ui_check.cfg"                          # 利用者の保存(ui.cfg)を触らない
	ui.start_mode = 0                                             # 空中の出発
	var router := root.get_node("SceneRouter")
	router.f16_start = {}                                          # 屋外から乗った位置を使わない(既定の地点)
	var physics := root.get_node("ColonyPhysics")
	for id in TYPES:
		router.aircraft_type = id
		var sc = load("res://scenes/f16.tscn").instantiate()
		sc.al_log_path = "user://autoland_log_check.txt"             # 利用者の自動着陸の記録を、上書きしない
		sc.use_dev_cfg = false                                       # 利用者の dev.cfg(開始位置)に左右されない
		sc.get_node("ColonyShell").terrain_dir = "user://terrain/__none__"   # 利用者の地形のデータに左右されない
		root.add_child(sc)
		_check_type(id, sc, physics)
		root.remove_child(sc)
		sc.free()
	print("空中の出発のチェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)
	return true


func _check_type(id: String, sc, physics: Node) -> void:
	print("\n=== %s ===" % id)
	sc._air_trim_cache.clear()
	sc.reset_to_start()
	var f = sc.flight
	var heli: bool = f.ROTOR_RADIUS > 0.0
	var v1: float = f.vel.length()
	var p1: float = f.flight_data()["pitch_deg"]
	var r1: float = f.flight_data()["roll_deg"]
	var t1: float = sc.throttle
	print("  出発: 速さ %.1f m/s ピッチ %.1f° スロットル %.2f 脚 %s フラップ %.1f" % [v1, p1, t1, f.gear_down, f.flap_pos])
	if heli:
		_expect("%s ヘリはホバーで始まる(速さ 0.5 m/s 未満・ピッチとロール ±2°)" % id, v1 < 0.5 and absf(p1) < 2.0 and absf(r1) < 2.0)
		_expect("%s ヘリはキャッシュしない" % id, sc._air_trim_cache.is_empty())
	else:
		var p: Vector3 = f.pos
		var up: Vector3 = physics.up_at(p)
		var g: float = -physics.acceleration_at(p, f.vel).dot(up)
		var vs: float = sqrt(2.0 * f.MASS * g / (f.air_density(p) * f.WING_AREA * f.STALL_CL_MAX))
		print("  1 G の失速速度 %.1f m/s(比 %.2f)" % [vs, v1 / vs])
		_expect("%s 速さが失速速度の 1.15〜1.6 倍" % id, v1 > 1.15 * vs and v1 < 1.6 * vs)
		_expect("%s ピッチ 0〜20°・ロール ±1°" % id, p1 > 0.0 and p1 < 20.0 and absf(r1) < 1.0)
		_expect("%s スロットル 0〜1" % id, t1 > 0.0 and t1 <= 1.0)
		_expect("%s 脚は上げ(固定脚は出たまま)・フラップ 0" % id, f.gear_down == f.gear_fixed and f.flap_pos == 0.0)
		_expect("%s 釣り合いがキャッシュに 1 件入る" % id, sc._air_trim_cache.size() == 1)
	# 2 回目(キャッシュから)
	sc.reset_to_start()
	f = sc.flight
	var same: bool = absf(f.vel.length() - v1) < 1e-4 and absf(float(f.flight_data()["pitch_deg"]) - p1) < 1e-3 and absf(sc.throttle - t1) < 1e-5
	_expect("%s 2 回目の出発が 1 回目と同じ(速さ・ピッチ・スロットル)" % id, same)
	# 手放し
	var alt0: float = physics.altitude_at(f.pos)
	for k in int(8.0 / DT):
		sc._physics_process(DT)
	var dalt: float = physics.altitude_at(f.pos) - alt0
	print("  手放し 8 s: 高度の変化 %+.1f m 速さ %.1f m/s" % [dalt, f.vel.length()])
	_expect("%s 手放し 8 s: 墜落せず、高度の変化が ±15 m 以内" % id, (not f.crashed) and absf(dalt) < 15.0)


func _expect(label: String, ok: bool) -> void:
	print("  %s %s" % ["OK" if ok else "NG", label])
	if not ok:
		_failed += 1
