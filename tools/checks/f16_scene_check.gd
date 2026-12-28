extends SceneTree
## JP: 飛行の場面(scenes/f16.tscn)の接続を確かめる(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/f16_scene_check.gd
##
## 確かめること:
##  1. 操縦桿を触らずに 10 s 飛ぶと、墜落せず、高度がほぼ保たれる(開始の釣り合い)
##  2. カメラが機体の位置・姿勢と一致し、HUD に値が渡る(方位 0°、ロール 0° など)
##  3. 操縦のキー: ↓ で引くと荷重が増え高度が上がる / ← で左ロール / @ で推力が増える / 離すと操縦桿が中立へ戻る
##  4. 墜落すると 3 s 後に最初の状態へ戻る
## 物理ステップは _physics_process() を直接呼んで進める(エンジンの時刻に依らない)。

const ApproachRings = preload("res://scripts/approach_rings.gd")
const DT := 1.0 / 60.0
## 検査が注入する擬似のジョイスティック(軸)のデバイス番号。実機は 0 などなので、混ざらない(2026-11-03)。
const TEST_JOY_DEVICE := 9

var _failed := 0
var _scene: Node3D
var physics: Node


func _process(_delta: float) -> bool:
	physics = root.get_node("ColonyPhysics")
	root.get_node("UiState").cfg_path = "user://ui_check.cfg"      # 利用者の保存(ui.cfg)を触らない
	root.get_node("UiState").weapons_load.clear()                 # 機体ごとの GUN・MSL の数は既定
	root.get_node("UiState").stick_feel = 0                       # 軸の対応を見る検査なので、感度は標準(入力をそのまま。感度の検査は stick_feel_check)
	_isolate_from_real_joystick()
	_scene = load("res://scenes/f16.tscn").instantiate()
	_scene.al_log_path = "user://autoland_log_check.txt"             # 利用者の自動着陸の記録を、上書きしない
	_scene.use_dev_cfg = false                                    # 利用者の dev.cfg(開始位置)に左右されない
	_scene.get_node("ColonyShell").terrain_dir = "user://terrain/__none__"   # 利用者の地形のデータに左右されない
	root.add_child(_scene)
	_test_hands_off()
	_test_view()
	_test_keys()
	_test_orientation()
	_test_crash_restart()
	_test_limits()
	_test_collision()
	_test_box_corner()
	_test_real_corners()
	_test_big_buildings()
	_test_airbrake()
	_test_gear_flaps()
	_test_ground_start()
	_test_ils()
	_test_autoland()
	_test_look()
	_test_joystick()
	_test_menu()
	_test_lever_after_menu_restart()
	_test_mouse_look()
	_test_hold()
	_test_zoom()
	print("F16 場面チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)
	return true


func _run(seconds: float) -> void:
	for k in int(seconds * 60.0):
		_scene._physics_process(DT)
	_scene._process(DT)


func _alt() -> float:
	return physics.altitude_at(_scene.flight.pos)


func _test_hands_off() -> void:
	print("\n[手放し] 10 s")
	var h0 := _alt()
	_run(10.0)
	print("  高度のずれ %+.2f m、V=%.1f m/s" % [_alt() - h0, (_scene.flight.vel as Vector3).length()])
	_expect("墜落しない", _scene.flight.crashed, false)
	_expect("高度のずれが 5 m 以内", absf(_alt() - h0) < 5.0, true)


func _test_view() -> void:
	print("\n[カメラと HUD]")
	var cam: Camera3D = _scene.camera
	var f = _scene.flight
	# JP: カメラは直前と現在の物理ステップの間を補う。エンジンの補間の割合は検査から決められないので、線分上にあることを見る
	var seg: float = (_scene._prev_pos as Vector3).distance_to(f.pos)
	var via: float = cam.global_position.distance_to(_scene._prev_pos) + cam.global_position.distance_to(f.pos)
	_expect("カメラの位置が、直前と現在の機体の位置の間にある", absf(via - seg) < 0.01, true)
	_expect("カメラが現在のカメラ", cam.current, true)
	# 機首の向き: カメラの -Z が速度の向き(軸方向)にほぼ一致する(α は数度)
	var look: Vector3 = -cam.global_transform.basis.z
	var vhat: Vector3 = (f.vel as Vector3).normalized()
	print("  カメラの向きと速度の向きの差 = %.2f°" % rad_to_deg(look.angle_to(vhat)))
	_expect("カメラの向きが速度の向きの 10° 以内", look.angle_to(vhat) < deg_to_rad(10.0), true)
	var hud = _scene.hud
	print("  HUD: 速度 %.1f 高度 %.1f 方位 %.1f ピッチ %.2f ロール %.2f FPM (%.2f, %.2f) G %.2f マッハ %.3f" % [
		hud.airspeed, hud.radar_altitude, hud.heading_deg, hud.pitch_deg, hud.roll_deg,
		hud.fpm_offset_deg.x, hud.fpm_offset_deg.y, hud.g_load, hud.mach])
	_expect("HUD の高度テープは絶対高度、AR の枠は電波高度(平らな床では同じ値)", absf(hud.altitude - physics.altitude_at(f.pos)) < 0.5 and absf(hud.radar_altitude - physics.altitude_at(f.pos)) < 0.5, true)
	_expect("HUD の速度が機体の速さ", absf(hud.airspeed - (f.vel as Vector3).length()) < 0.5, true)
	_expect("HUD の方位が軸方向(0° か 360° の近く)", hud.heading_deg < 2.0 or hud.heading_deg > 358.0, true)
	_expect("HUD のロールが 0° 近く", absf(hud.roll_deg) < 1.0, true)
	# 水平飛行(経路角 0)の機首のピッチ角は、迎角と同じ
	_expect("HUD のピッチが迎角(START_ALPHA)と同じ(水平飛行)", absf(hud.pitch_deg - _scene.START_ALPHA) < 0.5, true)
	# 水平飛行のとき、FPM はボアサイトの下(機首上げの迎角ぶん。y < 0)にある
	_expect("HUD の FPM がボアサイトの少し下(迎角ぶん)", hud.fpm_offset_deg.y < 0.0 and hud.fpm_offset_deg.y > -6.0, true)
	_expect("HUD の G が約 1G(0.5〜1.5)", hud.g_load > 0.5 and hud.g_load < 1.5, true)
	# 進む向き(G の後ろの SW / ASW。2026-12-05)。軸方向へ進むときは表示しない
	_expect("軸方向へ進む: SW / ASW は出さない", _scene.spin_dir() == "" and hud.spin_dir == "", true)
	var v0: Vector3 = f.vel
	var spinward: Vector3 = (physics.spinward_at(f.pos) as Vector3).normalized()             # 実装(heading の 090)と独立に、コロニーの回転の向きから作る
	f.vel = spinward * 100.0
	var sw: String = _scene.spin_dir()
	f.vel = -spinward * 100.0
	var asw: String = _scene.spin_dir()
	f.vel = v0
	_expect("スピンワード(方位 090)へ進む = SW、逆 = ASW", sw == "SW" and asw == "ASW", true)


func _test_keys() -> void:
	print("\n[操縦のキー]")
	_scene.reset_to_start()
	var f = _scene.flight
	var h0 := _alt()
	_key(KEY_DOWN, true)
	_run(2.0)
	print("  K で 2 s: 操縦桿 %.2f、高度 %+.1f m、G %.2f" % [_scene.stick_pitch, _alt() - h0, _scene.hud.g_load])
	_expect("↓ を押すと操縦桿が引かれる(> 0.9)", _scene.stick_pitch > 0.9, true)
	_expect("↓ で高度が上がる", _alt() - h0 > 10.0, true)
	_expect("↓ で荷重が 1G より増える", _scene.hud.g_load > 2.0, true)
	_key(KEY_DOWN, false)
	_run(0.6)
	_expect("↓ を離すと操縦桿が中立へ戻る", absf(_scene.stick_pitch) < 0.01, true)

	_scene.reset_to_start()
	_key(KEY_LEFT, true)
	_run(1.0)
	var roll_left: float = _scene.hud.roll_deg
	print("  J で 1 s: ロール角 %.1f°(右翼下げが正)" % roll_left)
	_expect("← で左へロールする(右翼下げが正なので、角度が負)", roll_left < -20.0, true)
	_key(KEY_LEFT, false)

	_scene.reset_to_start()
	var t0: float = _scene.throttle
	_key(KEY_BRACKETLEFT, true)
	_run(1.0)
	_key(KEY_BRACKETLEFT, false)
	print("  PageUp で 1 s: スロットル %.3f → %.3f、推力 %.0f N" % [t0, _scene.throttle, _scene.flight.thrust])
	_expect("@ でスロットルが上がる", _scene.throttle > t0 + 0.3, true)
	_expect("@ で推力が増える", _scene.flight.thrust > 20000.0, true)
	_run(0.1)


## 向きの検査。機体の向きを変えて、方位(左右)・ピッチ・ロールが、カメラの向きから独立に求めた値と合う。
func _test_orientation() -> void:
	print("\n[向き(カメラの向きから独立に確かめる)]")
	_scene.reset_to_start()
	var f = _scene.flight
	var up: Vector3 = physics.up_at(f.pos)
	var spin: Vector3 = physics.spinward_at(f.pos)
	var axial := Vector3(1.0, 0.0, 0.0)
	# 機首をスピンワードへ向ける(速度も)。方位は 90°(右)、アンチスピンワードは 270°
	for case in [[spin, 90.0], [-spin, 270.0], [-axial, 180.0]]:
		var fwd: Vector3 = case[0]
		var right := fwd.cross(up).normalized()
		f.basis = Basis(right, up, -fwd)
		f.vel = fwd * START_SPEED_FOR_CHECK
		_scene._update_view()
		var expect_deg: float = case[1]
		print("  機首 %s: 方位 %.1f°(期待 %.0f°)" % [fwd.snapped(Vector3(0.01, 0.01, 0.01)), _scene.hud.heading_deg, expect_deg])
		_expect("方位 %.0f°(左右が逆でない)" % expect_deg, absf(angle_difference(deg_to_rad(_scene.hud.heading_deg), deg_to_rad(expect_deg))) < deg_to_rad(1.0), true)
	# 機首上げ・左ロールを、カメラの基底から独立に確かめる
	var fwd2 := axial
	var right2 := fwd2.cross(up).normalized()
	var pitched := Basis(right2, deg_to_rad(20.0)) * Basis(right2, up, -fwd2)       # 機首を 20° 上げる
	f.basis = pitched
	f.vel = fwd2 * START_SPEED_FOR_CHECK
	_scene._update_view()
	var look: Vector3 = pitched * Vector3(0, 0, -1)
	print("  機首上げ 20°: カメラの向きの上方成分 %.3f、HUD のピッチ %.1f°" % [look.dot(up), _scene.hud.pitch_deg])
	_expect("機首上げでカメラが上を向く", look.dot(up) > 0.3, true)
	_expect("HUD のピッチが +20° 近く", absf(_scene.hud.pitch_deg - 20.0) < 1.0, true)
	var rolled := Basis(pitched * Vector3(0, 0, -1), deg_to_rad(-30.0)) * pitched              # 前方軸まわりに −30°(操縦席から見て反時計回り = 左翼下げ)
	f.basis = rolled
	_scene._update_view()
	var cam_right: Vector3 = rolled.x
	print("  左翼下げ 30°: カメラの右方向の上方成分 %.3f、HUD のロール %.1f°" % [cam_right.dot(up), _scene.hud.roll_deg])
	_expect("左翼下げ: 右翼が上がる(カメラの右の上方成分 > 0)", cam_right.dot(up) > 0.2, true)
	_expect("左翼下げ: HUD のロールが負(右翼下げが正)", _scene.hud.roll_deg < -20.0, true)


const START_SPEED_FOR_CHECK := 150.0


## 端の半球・墜落時のカメラ位置・再開の速さ。
func _test_limits() -> void:
	print("\n[端の半球・墜落時の位置・再開の速さ]")
	for sign in [1.0, -1.0]:
		var label := "+X 端" if sign > 0.0 else "−X 端"
		_scene.reset_to_start()
		_scene.flight.pos.x = sign * (physics.LENGTH * 0.5 - 20.0)
		_scene.flight.vel = Vector3(sign * 150.0, 0.0, 0.0)
		_run(1.0)
		_expect("%s: 陸の端を越えて、半球の中へ飛べる" % label, not _scene.flight.crashed and absf(_scene.flight.pos.x) > physics.LENGTH * 0.5 + 50.0, true)
		for i in 200:                      # 墜落後は自動で再開するので、墜落した所で止める
			if _scene.flight.crashed:
				break
			_run(0.1)
		print("  %s: 墜落=%s 理由=%s x=%.1f" % [label, _scene.flight.crashed, _scene.flight.crash_reason, _scene.flight.pos.x])
		_expect("%s: 半球の面に当たると墜落する" % label, _scene.flight.crashed, true)
		_expect("%s: 理由が end_wall" % label, _scene.flight.crash_reason, "end_wall")
		_expect("%s: 位置は半球の中" % label, absf(_scene.flight.pos.x) < physics.AXIAL_LIMIT, true)
	_scene.reset_to_start()
	_scene.flight.pos = physics.surface_position(0.0, 6000.0, 0.5)
	_scene.flight.vel = -physics.up_at(_scene.flight.pos) * 80.0
	_run(1.0)
	print("  墜落した位置の高度 = %.2f m" % _alt())
	_expect("墜落した位置が地面の下でない", _alt() >= 0.0, true)
	_expect("地面への墜落の理由が ground", _scene.flight.crash_reason, "ground")
	var t0 := Time.get_ticks_usec()
	_scene.reset_to_start()
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	print("  reset_to_start() = %.1f ms" % ms)
	_expect("再開(reset_to_start)が 50 ms 以内(迎角の表を作り直さない)", ms < 50.0, true)


## 衝突判定(アクション寄り: 小さめ・簡略化)。建物は、縮めた箱。地面は、見えている地面に GROUND_MARGIN(0 m)だけ下げる。
func _test_collision() -> void:
	print("\n[衝突判定(小さめ・簡略化)]")
	var col = preload("res://scripts/colony_collision.gd")
	var cyl: PackedFloat32Array = _scene.props.colliders
	print("  建物の判定 %d 棟(家 1 + 住宅)。1 棟 %d 個の数値" % [cyl.size() / col.STRIDE, col.STRIDE])
	_expect("建物の判定が作ってある(家 1 棟 + 住宅)", cyl.size() / col.STRIDE >= 30, true)
	# 家(角度 0、軸 0)へ、屋根の高さで、水平に飛び込む
	var up: Vector3 = physics.up_at(physics.surface_position(0.0, 0.0, 0.0))
	var base: Vector3 = physics.surface_position(0.0, 0.0, 0.0)
	var half_w: float = cyl[9]
	var half_d: float = cyl[10]
	var radius: float = half_d
	var height: float = cyl[11]
	print("  家の判定: 半幅 %.2f m・半奥行き %.2f m(実物は 5.5 m)、高さ %.2f m(実物は 6.8 m)" % [half_w, half_d, height])
	# JP: 期待値は、家の寸法(11 × 11 × 6.8 m。colony_props.gd)と縮小率から、データを読まずに求める
	_expect("家の判定の半幅・半奥行き = 5.5 m × WIDTH_SCALE", absf(half_w - 5.5 * col.WIDTH_SCALE) < 0.01 and absf(half_d - 5.5 * col.WIDTH_SCALE) < 0.01, true)
	_expect("家の判定の高さ = 6.8 m × HEIGHT_SCALE", absf(height - 6.8 * col.HEIGHT_SCALE) < 0.01, true)
	_expect("家の判定が、実物より小さい(半幅・半奥行き 5.5 m 未満、高さ 6.8 m 未満)", half_w < 5.5 and half_d < 5.5 and height < 6.8, true)
	_scene.reset_to_start()
	_scene.flight.pos = base + up * (height * 0.5) + Vector3(-60.0, 0.0, 0.0)
	_scene.flight.vel = Vector3(150.0, 0.0, 0.0)
	_run(1.0)
	print("  家の中心へ真正面: 墜落=%s 理由=%s" % [_scene.flight.crashed, _scene.flight.crash_reason])
	_expect("家の真正面へ飛び込むと墜落する", _scene.flight.crashed, true)
	_expect("理由が building", _scene.flight.crash_reason, "building")
	# 墜落した位置は、見えている家(11 m 角)の外 = 建物の中から見ない(一番近い面の外へ押し出す)
	var d_hit: Vector3 = _scene.flight.pos - base
	var h_ax := Vector3(cyl[6], cyl[7], cyl[8])
	var h_az := h_ax.cross(up)
	var outside := maxf(absf(d_hit.dot(h_ax)), absf(d_hit.dot(h_az)))
	print("  墜落した位置の、家の中心からの距離(箱の軸ごとの大きいほう)= %.1f m(見えている家は 5.5 m)" % outside)
	_expect("墜落した位置が、見えている家の外(5.5 m より遠い)", outside > 5.5, true)
	# 判定の外(半径 + 1 m)をかする。見えている壁(5.5 m)より内側 0.65 m まで入るが、判定は小さめなので墜落しない(意図)
	_scene.reset_to_start()
	var side := Vector3(0.0, 0.0, 1.0).cross(up).normalized()
	var right: Vector3 = Vector3(1.0, 0.0, 0.0).cross(up).normalized()
	_scene.flight.pos = base + up * (height * 0.5) - Vector3(60.0, 0.0, 0.0) + right * (radius + 1.0)
	_scene.flight.vel = Vector3(150.0, 0.0, 0.0)
	_run(0.9)
	print("  判定の外 1 m をかすめる: 墜落=%s" % _scene.flight.crashed)
	_expect("判定の外(半径 + 1 m)をかすめても墜落しない", _scene.flight.crashed, false)
	# 屋根の高さより上は通れる
	_scene.reset_to_start()
	_scene.flight.pos = base + up * (height + 3.0) + Vector3(-60.0, 0.0, 0.0)
	_scene.flight.vel = Vector3(150.0, 0.0, 0.0)
	_run(0.9)
	_expect("判定の高さの 3 m 上を通り抜けられる", _scene.flight.crashed, false)
	# 高速でも、1 ステップが建物より長く進んですり抜けない(線分で判定)
	_scene.reset_to_start()
	_scene.flight.pos = base + up * (height * 0.5) + Vector3(-60.0, 0.0, 0.0)
	_scene.flight.vel = Vector3(330.0, 0.0, 0.0)
	_run(0.5)
	_expect("330 m/s(1 ステップ 5.5 m)でも家をすり抜けない", _scene.flight.crashed, true)
	# 線分判定: 幅 2 m の箱を、1 ステップ 10 m で通り抜ける線分が、端点だけでは当たらなくても当たる
	var tiny := PackedFloat32Array()
	var w_tiny: float = 2.0 / col.WIDTH_SCALE      # 半幅 = 0.5 × w × WIDTH_SCALE = 1.0(幅 2 m の箱)
	col.append_building(tiny, Vector3(0.0, 0.0, 0.0), Vector3(0.0, 1.0, 0.0), Vector3(1.0, 0.0, 0.0), w_tiny, w_tiny, 10.0)
	_expect("合成データの半幅が 1 m", absf(tiny[9] - 1.0) < 0.01, true)
	_expect("端点が箱の両側(±5 m)で、どちらも外でも、線分は箱を貫くので当たる", col.segment_hit(tiny, Vector3(-5.0, 2.0, 0.0), Vector3(5.0, 2.0, 0.0)), 0)
	_expect("箱から 3 m 離れた線分は当たらない", col.segment_hit(tiny, Vector3(-5.0, 2.0, 3.0), Vector3(5.0, 2.0, 3.0)), -1)
	_expect("箱の上(高さ 10 × HEIGHT_SCALE より上)を通る線分は当たらない", col.segment_hit(tiny, Vector3(-5.0, 10.0 * col.HEIGHT_SCALE + 0.5, 0.0), Vector3(5.0, 10.0 * col.HEIGHT_SCALE + 0.5, 0.0)), -1)
	# 5: 箱の下端は、判定の地面(高度 -GROUND_MARGIN)。その少し上の線分は当たり、少し下は建物の判定ではない
	var gm0: float = col.GROUND_MARGIN
	_expect("判定の地面の 0.2 m 上を横切る線分は、建物に当たる", col.segment_hit(tiny, Vector3(-5.0, -gm0 + 0.2, 0.0), Vector3(5.0, -gm0 + 0.2, 0.0)), 0)
	_expect("判定の地面(−GROUND_MARGIN)より 0.5 m 下は、建物の判定ではない", col.segment_hit(tiny, Vector3(-5.0, -gm0 - 0.5, 0.0), Vector3(5.0, -gm0 - 0.5, 0.0)), -1)
	# 地面: GROUND_MARGIN だけ潜るまでは墜落しない(0 なら、触れるまで)。脚が上がっているときは、重心が触れたら(従来どおり。尾根すれすれを優先)
	var gm: float = col.GROUND_MARGIN
	_scene.reset_to_start()
	_scene.flight.pos = physics.surface_position(0.0, 6000.0, 0.5)
	_scene.flight.vel = Vector3(150.0, 0.0, 0.0)
	_run(0.05)
	_expect("地面すれすれ(高度 0.5 m)を飛んでも墜落しない", _scene.flight.crashed, false)
	_scene.reset_to_start()
	_scene.flight.pos = physics.surface_position(0.0, 6000.0, -(gm - 0.3))
	_scene.flight.vel = Vector3.ZERO
	_scene.flight.step(1.0 / 600.0)
	_expect("地面の判定(−%.1f m)の 0.3 m 手前までは墜落しない" % gm, _scene.flight.crashed, false)
	# 脚を出しているときは、機体の硬い点(腹は重心の 0.95 m 下。`f16_gear.gd`。空港 段階 3)が触れたら墜落する
	var belly := 0.95
	_scene.reset_to_start()
	_scene.flight.gear_down = true
	_scene.flight.pos = physics.surface_position(0.0, 6000.0, belly - 0.2)
	_scene.flight.vel = Vector3.ZERO
	_scene.flight.step(1.0 / 600.0)
	_expect("脚を出していて、腹が 0.2 m 地面に潜ると墜落する(理由は ground。重心はまだ地面の上)", _scene.flight.crashed and _scene.flight.crash_reason == "ground", true)
	_scene.flight.pos = physics.surface_position(0.0, 6000.0, -(gm + 0.3))
	_scene.flight.step(1.0 / 600.0)
	_expect("%.1f m を超えて潜ると墜落する" % gm, _scene.flight.crashed, true)
	# 判定の費用(毎ステップ)
	_scene.reset_to_start()
	var t0 := Time.get_ticks_usec()
	for k in 2000:
		col.segment_hit(cyl, base + Vector3(-500.0, 0.0, 0.0), base + Vector3(-497.5, 0.0, 0.0))
	var near_us := (Time.get_ticks_usec() - t0) / 2000.0
	t0 = Time.get_ticks_usec()
	for k in 2000:
		col.segment_hit(cyl, base + Vector3(0.0, 0.0, 0.0) + up * 20.0, base + Vector3(2.5, 0.0, 0.0) + up * 20.0)
	var in_us := (Time.get_ticks_usec() - t0) / 2000.0
	print("  segment_hit の費用: 建物から遠い %.1f µs、近い %.1f µs(1 ステップあたり)" % [near_us, in_us])
	_expect("判定の費用が 1 ステップ 200 µs 以内", maxf(near_us, in_us) < 200.0, true)


## ジョイスティック: 軸のアクション(joy_*)で、操縦桿・ペダル・スロットルのレバーが動く。
func _test_joystick() -> void:
	print("\n[ジョイスティック]")
	_scene.reset_to_start()
	_joy(_ia().JOY_AXIS_PITCH, 0.6)
	_run(0.2)
	print("  ピッチ軸 +0.6(引く): 操縦桿 %.2f" % _scene.stick_pitch)
	_expect("ピッチ軸を倒した量(遊びを除いて引き伸ばした値。0.6 → 約 0.55)が、操縦桿になる", absf(_scene.stick_pitch - 0.6) < 0.1, true)
	_joy(_ia().JOY_AXIS_PITCH, 0.0)
	_run(0.5)
	_joy(_ia().JOY_AXIS_ROLL, -1.0)
	_run(0.1)
	_expect("ロール軸 −1(左)で、操縦桿が左いっぱい", _scene.stick_roll < -0.9, true)
	_joy(_ia().JOY_AXIS_ROLL, 0.0)
	_joy(_ia().JOY_AXIS_YAW, 0.5)
	_run(0.1)
	_expect("ひねり軸 +0.5 で、ペダルが右へ", _scene.pedal > 0.3, true)
	_joy(_ia().JOY_AXIS_YAW, 0.0)
	_run(0.5)
	# スロットルのレバー: 動かすまでは使わない。押し込む(軸 −1)と全開、引ききる(+1)と 0
	var t0: float = _scene.throttle
	_joy(_ia().JOY_AXIS_THROTTLE, 0.0)
	_run(0.2)
	_expect("レバーを動かさない間は、スロットルが変わらない", absf(_scene.throttle - t0) < 0.001, true)
	_joy(_ia().JOY_AXIS_THROTTLE, -1.0)
	_run(0.2)
	_expect("レバーを押し込む(軸 −1)と、スロットル全開", absf(_scene.throttle - 1.0) < 0.01, true)
	_joy(_ia().JOY_AXIS_THROTTLE, 1.0)
	_run(0.2)
	_expect("レバーを引ききる(軸 +1)と、スロットル 0", absf(_scene.throttle) < 0.01, true)
	_expect("HUD にスロットルの割合が渡る(0)", _scene.hud.throttle, 0.0)
	_joy(_ia().JOY_AXIS_THROTTLE, -0.4)
	_run(0.2)
	_expect("HUD のスロットル = 0.5 × (1 − 軸) = 0.7", absf(_scene.hud.throttle - 0.7) < 0.01, true)
	# キーを押すと、レバーでなくキーが優先される
	_key(KEY_BRACKETRIGHT, true)
	_run(0.5)
	_key(KEY_BRACKETRIGHT, false)
	_run(0.1)
	_expect("[ でスロットルが下がる(0.7 → 下がる)", _scene.throttle < 0.55, true)
	_joy(_ia().JOY_AXIS_THROTTLE, 0.0)
	# レバーが中央以外で止まったまま場面に入っても、動かすまでは使わない(開始のスロットルのまま)
	_joy(_ia().JOY_AXIS_THROTTLE, -0.6)
	_scene.reset_to_start()
	var start_throttle: float = _scene.throttle
	_run(0.3)
	print("  レバー −0.6 で止まったまま開始: スロットル %.3f(開始 %.3f)" % [_scene.throttle, start_throttle])
	_expect("レバーが止まったままなら、開始のスロットルのまま", absf(_scene.throttle - start_throttle) < 0.001, true)
	# ゆっくり動かしても効く(基準からの差で見る。1 ステップの差は 0.0125 でも)
	for step in 40:
		_joy(_ia().JOY_AXIS_THROTTLE, -0.6 + 0.0125 * step)
		_run(1.0 / 60.0)
	_expect("ゆっくり動かしても(1 ステップ 0.0125 ずつ)レバーが効く", absf(_scene.throttle - 0.5 * (1.0 - (-0.6 + 0.0125 * 39))) < 0.01, true)
	_joy(_ia().JOY_AXIS_THROTTLE, 0.0)
	# レバーを使っていたなら、再スタート(墜落・撃墜の後など)で、レバーの今の位置を読む(2026-11-14。以前は開始のスロットルに戻って、
	# レバーと食い違った)
	_joy(_ia().JOY_AXIS_THROTTLE, 0.0)
	_scene.reset_to_start()
	_joy(_ia().JOY_AXIS_THROTTLE, -0.5)
	_run(0.2)
	_expect("レバーを動かすと、スロットルが 0.75 になる(再スタートの検査の前提)", absf(_scene.throttle - 0.75) < 0.01, true)
	_scene.flight.crashed = true
	_scene.flight.crash_reason = "ground"
	_run(3.5)                                 # RESTART_DELAY 3 s のあとで、reset_to_start が呼ばれる
	_expect("墜落から再スタートした", _scene.flight.crashed, false)
	print("  レバー −0.5 のまま墜落 → 再スタート: スロットル %.3f(レバーの値 0.75。開始 %.3f)" % [_scene.throttle, start_throttle])
	_expect("再スタートしても、レバーの位置(0.75)を読む(開始のスロットルに戻らない)", absf(_scene.throttle - 0.75) < 0.01, true)
	_expect("再スタートの直後から、飛行の側のスロットルも、レバーの位置", absf(_scene.flight.throttle - 0.75) < 0.01, true)
	_key(KEY_BRACKETRIGHT, true)                  # キーで動かしたあとは、キーが主(レバーは、また動かすまで使わない)
	_run(0.3)
	_key(KEY_BRACKETRIGHT, false)
	_scene.reset_to_start()
	_expect("キーで動かしたあとの再スタートは、開始のスロットル", absf(_scene.throttle - start_throttle) < 0.001, true)
	_run(0.3)
	_expect("(その後、レバーは動かすまで使わない)", absf(_scene.throttle - start_throttle) < 0.001, true)
	_joy(_ia().JOY_AXIS_THROTTLE, 0.0)
	_run(0.1)
	_joy(_ia().JOY_AXIS_THROTTLE, -0.5)
	_run(0.2)                                 # レバーが有効
	root.get_node("UiState").set_menu_open(true)
	_scene.reset_to_start()                   # メニューを開いている間は、入力を受けず、レバーが 0 に見える
	_expect("メニューを開いたままの再スタートは、レバーを読まず、開始のスロットル(偽の 0.5 にならない)", absf(_scene.throttle - start_throttle) < 0.001, true)
	root.get_node("UiState").set_menu_open(false)
	_joy(_ia().JOY_AXIS_THROTTLE, 0.0)
	# ジョイスティックが遊びの外でドリフトしていても、キーが効く
	_scene.reset_to_start()
	_joy(_ia().JOY_AXIS_PITCH, -0.3)           # 押す側へドリフト
	_key(KEY_DOWN, true)
	_run(1.0)
	_key(KEY_DOWN, false)
	print("  ドリフト −0.3 + K: 操縦桿 %.2f" % _scene.stick_pitch)
	_expect("ドリフト(−0.3)があっても、↓(引く)で操縦桿が + になる(キーが無視されない)", _scene.stick_pitch > 0.3, true)
	_joy(_ia().JOY_AXIS_PITCH, 0.0)


func _ia() -> Node:
	return root.get_node("InputActions")


func _joy_button(index: int, pressed: bool) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = index as JoyButton
	event.pressed = pressed
	Input.parse_input_event(event)
	Input.flush_buffered_events()


## ジョイスティックの軸のアクションを、検査用のデバイス番号(TEST_JOY_DEVICE)の擬似イベントだけに反応させる。
## JP: 実機のジョイスティックを接続していると、実機の軸の値(レバーの位置・ノイズ)が、注入した擬似の軸の値と
## 同じデバイスとして混ざり、スロットルのレバーの検査が揺れた(2026-11-03)。アクションの割り当てだけを検査用に付け替える
## (この検査の中だけ。アプリの割り当て `input_actions.gd` は変えない)。
func _isolate_from_real_joystick() -> void:
	var actions: Dictionary = _ia().JOY_BINDINGS
	for action in actions:
		for event in InputMap.action_get_events(action):
			if event is InputEventJoypadMotion:
				InputMap.action_erase_event(action, event)
		var motion := InputEventJoypadMotion.new()
		motion.device = TEST_JOY_DEVICE
		motion.axis = actions[action][0]
		motion.axis_value = actions[action][1]
		InputMap.action_add_event(action, motion)


func _joy(axis: int, value: float) -> void:
	var event := InputEventJoypadMotion.new()
	event.device = TEST_JOY_DEVICE
	event.axis = axis
	event.axis_value = value
	Input.parse_input_event(event)
	Input.flush_buffered_events()


## メニュー: 開いている間は飛行が止まる。current_scene 経由の「初期位置に戻す」。Esc でマウスを解放する。
func _test_menu() -> void:
	print("\n[メニューと Esc]")
	_scene.reset_to_start()
	var ui = root.get_node("UiState")
	var pos0: Vector3 = _scene.flight.pos
	ui.set_menu_open(true)
	_run(1.0)
	_expect("メニュー中は飛行が止まる", _scene.flight.pos.distance_to(pos0) < 0.001, true)
	ui.set_menu_open(false)
	_run(0.5)
	_expect("閉じると飛行が再開する", _scene.flight.pos.distance_to(pos0) > 10.0, true)
	# JP: current_scene を設定して、メニューの「初期位置に戻す」と同じ経路(menu_ui.gd の _on_reset)を通す
	current_scene = _scene
	_expect("場面が reset_to_start を持つ", current_scene.has_method("reset_to_start"), true)
	_scene.flight.pos = pos0 + Vector3(5000.0, 0.0, 0.0)
	current_scene.reset_to_start()
	_expect("初期位置に戻る", _scene.flight.pos.distance_to(pos0) < 0.01, true)
	# Esc: マウスを解放する
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_key(KEY_ESCAPE, true)
	_key(KEY_ESCAPE, false)
	print("  Esc の後のマウスモード = %d(0 = 見える、2 = 取り込み)" % Input.mouse_mode)
	_expect("Esc でマウスを解放する", Input.mouse_mode, Input.MOUSE_MODE_VISIBLE)


func _test_crash_restart() -> void:
	print("\n[墜落と再開]")
	_scene.reset_to_start()
	_scene.flight.pos = physics.surface_position(0.0, 6000.0, 0.5)
	_scene.flight.vel = -physics.up_at(_scene.flight.pos) * 80.0
	_run(2.0)
	_expect("地面へ向かうと墜落する", _scene.flight.crashed, true)
	_expect("HUD が CRASH を出す(脚を上げた地面への墜落は、理由つき: BELLY)", _scene.hud.mode_text, "CRASH BELLY")
	_run(_scene.RESTART_DELAY + 0.5)
	_expect("3 s 後に再開する(墜落でない)", _scene.flight.crashed, false)
	_expect("再開後の高度が開始の高度", absf(_alt() - _scene.START_ALTITUDE) < 5.0, true)


## メニューを開いたまま出発を何度も切り替えて、閉じても、スロットルがレバーの位置へ跳ばない(2026-11-27 user 報告: スロットルが操作できないことがある)。
## レバーが中央以外(全開 −1)で止まっていても、開始のスロットルのまま。キー([ ])が効く。
func _test_lever_after_menu_restart() -> void:
	print("\n[メニューを開いたままの出発の切り替えと、スロットルのレバー]")
	var ui = root.get_node("UiState")
	var start_before: int = ui.start_mode
	_joy(_ia().JOY_AXIS_THROTTLE, -1.0)
	_run(0.3)
	ui.set_menu_open(true)
	for m in [0, 1, 5, 0, 6, 2, 0]:
		ui.start_mode = m
		_scene._on_ui_changed()
	ui.set_menu_open(false)
	_run(0.3)
	_expect("メニューを閉じても、スロットルが、レバーの位置(全開)へ跳ばない", _scene.throttle < 0.2, true)
	var t0: float = _scene.throttle
	_key(KEY_BRACKETLEFT, true)
	_run(1.0)
	_key(KEY_BRACKETLEFT, false)
	_expect("[ キーで、スロットルが上がる", _scene.throttle > t0 + 0.2, true)
	_joy(_ia().JOY_AXIS_THROTTLE, 0.0)
	ui.start_mode = start_before
	_scene.reset_to_start()


func _key(keycode: Key, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = keycode
	event.pressed = pressed
	Input.parse_input_event(event)
	Input.flush_buffered_events()


func _expect(label: String, actual: Variant, expected: Variant) -> void:
	if actual != expected:
		_failed += 1
		print("  NG %s  (実際 %s / 期待 %s)" % [label, actual, expected])
	else:
		print("  OK %s" % label)


## 大きなビル(幅・奥行き約 50 m、高さ約 100 m)へ、いろいろな速度で飛び込んでもすり抜けない。ビル同士が重ならない。
func _test_big_buildings() -> void:
	print("\n[ビルの判定: 速度ごと]")
	var col = preload("res://scripts/colony_collision.gd")
	var cyl: PackedFloat32Array = _scene.props.colliders
	var n: int = cyl.size() / col.STRIDE
	var passed := 0
	var tried := 0
	for i in range(1, n, 3):
		var o: int = i * col.STRIDE
		var base := Vector3(cyl[o], cyl[o + 1], cyl[o + 2])
		var up := Vector3(cyl[o + 3], cyl[o + 4], cyl[o + 5])
		var radius: float = col.reach_radius(cyl, i)
		var height: float = cyl[o + 11]
		var fwd := Vector3(1.0, 0.0, 0.0)
		var fwd_h: Vector3 = (fwd - up * fwd.dot(up)).normalized()
		for speed in [100.0, 200.0, 330.0, 600.0]:
			_scene.reset_to_start()
			_scene.flight.pos = base + up * (height * 0.5) - fwd_h * (speed * 0.4 + radius + 20.0)
			_scene.flight.vel = fwd_h * speed
			_scene.flight.thrust_hold = true
			_run(1.2)
			tried += 1
			if _scene.flight.crashed and _scene.flight.crash_reason == "building":
				passed += 1
	print("  %d 通り中 %d 通りが衝突" % [tried, passed])
	_expect("どの速度でもビルの中心へ飛び込むと衝突する", passed, tried)
	_scene.reset_to_start()


## エアブレーキ: ON にすると、OFF より減速が強い。
func _test_airbrake() -> void:
	print("\n[エアブレーキ]")
	var speeds := []
	for on in [false, true]:
		_scene.reset_to_start()
		_scene.throttle = 0.0
		_key(KEY_H, on)
		_run(5.0)
		_expect("H を押している間だけ ON", _scene.flight.airbrake, on)
		_key(KEY_H, false)
		speeds.append((_scene.flight.vel as Vector3).length())
	print("  5 s 後の速度(OFF / ON) = %s" % [speeds])
	_expect("ON のほうが遅い(10 m/s 以上)", speeds[0] - speeds[1] > 10.0, true)
	_run(0.1)
	_expect("H を離すと OFF", _scene.flight.airbrake, false)
	# 開度: 全閉から全開まで 3 s(開くときも閉じるときも)。脚を出している間は、42°(開度 0.7)まで
	_scene.reset_to_start()
	_expect("出発時は全閉", _scene.flight.airbrake_pos, 0.0)
	_key(KEY_H, true)
	_run(1.5)
	_expect("H を 1.5 s 押すと、半分(開度 約 0.5)", absf(_scene.flight.airbrake_pos - 0.5) < 0.08, true)
	_run(2.5)
	_expect("合わせて 4 s 押すと、全開(1.0)", _scene.flight.airbrake_pos, 1.0)
	_key(KEY_H, false)
	_run(1.5)
	_expect("離して 1.5 s で、半分に戻る途中(開度 約 0.5)", absf(_scene.flight.airbrake_pos - 0.5) < 0.08, true)
	_run(2.0)
	_expect("離して 3.5 s で、全閉", _scene.flight.airbrake_pos, 0.0)
	_scene.flight.gear_down = true
	_key(KEY_H, true)
	_run(4.0)
	_expect("脚を出していると、全開にならず 0.7(42°)で止まる", absf(_scene.flight.airbrake_pos - 0.7) < 0.001, true)
	_key(KEY_H, false)
	_run(0.1)


## 脚(G)・フラップ(L): 切り替え・抗力・HUD・外観(空港 段階 2)。
func _test_gear_flaps() -> void:
	print("\n[脚(G)・フラップ(L)]")
	var ui = root.get_node("UiState")
	var old_visual: String = ui.aircraft_visual
	ui.aircraft_visual = ""                          # 自作のジェット機(利用者のモデルに依らない)
	_scene.reset_to_start()
	_scene.throttle = 0.0
	if not _scene.third_person:
		_scene.toggle_third_person()
	_run(0.2)
	_expect("最初は、脚が上がっていて、フラップも手動 OFF", [_scene.flight.gear_down, _scene.flight.alt_flaps], [false, false])
	_expect("追尾の外観に、脚のノードが 1 つあり、隠れている", _scene._own_gear.size() == 1 and not (_scene._own_gear[0] as Node3D).visible, true)
	_expect("HUD に、脚・フラップの表示が無い", [_scene.hud.gear_down, _scene.hud.flap_deg], [false, 0.0])
	_key(KEY_G, true)
	_key(KEY_G, false)
	_run(0.2)
	_expect("G で脚が下りる", _scene.flight.gear_down, true)
	_expect("脚の外観が見える(表示の切り替え)", (_scene._own_gear[0] as Node3D).visible, true)
	_expect("フラップは、すぐには下がらない(0.2 s で 3° 未満。動く速さ 8°/s)", _scene.flight.flap_pos > 0.0 and _scene.flight.flap_pos < 3.0, true)
	_run(4.0)
	_expect("HUD: 脚が下りた(GEAR)・フラップが目標まで下がる(約 150 m/s なら約 10〜13°)", _scene.hud.gear_down and absf(_scene.hud.flap_deg - _scene.flight.flap_pos) < 0.01 and _scene.hud.flap_deg > 7.0 and _scene.hud.flap_deg < 16.0, true)
	var fd: Dictionary = _scene.flight.flight_data()
	var vs_flaps: float = _scene._stall_speed(fd, 1.0)
	var flap_keep: float = _scene.flight.flap_pos
	_scene.flight.flap_pos = 0.0
	var vs_clean: float = _scene._stall_speed(fd, 1.0)
	_scene.flight.flap_pos = flap_keep
	_expect("失速速度の HUD は、フラップを下げると低くなる(CL_MAX が増える。%.1f → %.1f m/s)" % [vs_clean, vs_flaps], vs_flaps < vs_clean - 0.3, true)
	_expect("HUD の文字: GEAR と FLAP", _scene.hud.gear_text_for(true, false, 10.0), "GEAR FLAP 10")
	_expect("HUD の文字: 制限速度超過は GEAR!", _scene.hud.gear_text_for(true, true, 0.0), "GEAR!")
	_expect("HUD の文字: 何も無ければ空", _scene.hud.gear_text_for(false, false, 0.0), "")
	_key(KEY_G, true)
	_key(KEY_G, false)
	_run(0.2)
	_expect("もう一度 G で脚が上がる・外観も隠れる", not _scene.flight.gear_down and not (_scene._own_gear[0] as Node3D).visible, true)
	_run(4.0)
	_expect("脚を上げて少し待つと、フラップも戻る", _scene.flight.flap_pos == 0.0, true)
	_key(KEY_L, true)
	_key(KEY_L, false)
	_run(4.0)
	_expect("L で ALT FLAPS(脚が上がっていても、フラップが下がる)", _scene.flight.alt_flaps and _scene.hud.flap_deg > 5.0 and not _scene.hud.gear_down, true)
	_key(KEY_L, true)
	_key(KEY_L, false)
	_run(4.0)
	_expect("もう一度 L でフラップが戻る", not _scene.flight.alt_flaps and _scene.hud.flap_deg == 0.0, true)
	_key(KEY_G, true)
	_key(KEY_G, false)
	_scene.reset_to_start()
	_run(0.2)
	_expect("reset_to_start で、脚は上がる(外観も隠れる)", not _scene.flight.gear_down and not (_scene._own_gear[0] as Node3D).visible, true)
	ui.aircraft_visual = old_visual
	_scene.toggle_third_person()
	_scene.reset_to_start()


## 滑走路からの出発(メニューの「出発」。空港 段階 3): 空港のある陸を、合成して差し込む。
func _test_ground_start() -> void:
	print("\n[滑走路からの出発]")
	var ui = root.get_node("UiState")
	var Field = preload("res://scripts/terrain_field.gd")
	var TSet = preload("res://scripts/terrain_set.gd")
	var Airport = preload("res://scripts/airport.gd")
	var n := 60 * 12
	var h := PackedFloat32Array()
	h.resize(n)
	var fl := PackedByteArray()
	fl.resize(n)
	var field = Field.new()
	field.set_arrays(2, 60, 12, h, fl)
	var ap = Airport.new()
	ap.sector = 2
	ap.angle_deg = 120.0
	ap.axial_m = 6000.0
	field.airport = ap
	var ts = TSet.new()
	ts.add_field(field)
	var terrain_before = _scene.shell.terrain
	_scene.shell.terrain = ts
	var start_before: int = ui.start_mode
	ui.start_mode = 0
	_scene.reset_to_start()
	_expect("出発が「空中」なら、今までどおり(脚が上がり、速度 150 m/s)", [_scene.flight.gear_down, absf(_scene.flight.vel.length() - 150.0) < 1.0], [false, true])
	for mode in [1, 2, 3, 4]:
		ui.start_mode = mode
		_scene.reset_to_start()
		var name_rwy: String = ui.START_NAMES[mode]
		_expect("滑走路 %s: 脚を出し、接地して、静止" % name_rwy, [_scene.flight.gear_down, _scene.flight.wow, _scene.flight.vel.length() < 0.05, _scene.flight.crashed], [true, true, true, false])
		var local: Vector2 = ap.to_local(root.get_node("ColonyPhysics").angle_deg_at(_scene.flight.pos), _scene.flight.pos.x)
		var want: Dictionary = ap.start_pose(name_rwy)
		_expect("滑走路 %s: 位置が進入側の端から 80 m 内側(局所の s・t)" % name_rwy, absf(local.x - float(want["s"])) < 2.0 and absf(local.y - float(want["t"])) < 2.0, true)
		var nose: Vector3 = _scene.flight.to_world(Vector3.RIGHT, _scene.flight.basis)
		var want_dir: Vector3 = ap.start_world(name_rwy)["dir"]
		_expect("滑走路 %s: 機首が滑走路の向き(世界)" % name_rwy, nose.dot(want_dir) > 0.99, true)
		_run(5.0)
		_expect("滑走路 %s: 5 s 置いても、動かない・墜落しない" % name_rwy, [_scene.flight.vel.length() < 0.1, _scene.flight.crashed], [true, false])
	# 空港での補給(段階 4): 停止した時点で、弾薬・ミサイルが満タンに戻る。空中では戻らない
	ui.start_mode = 1
	_scene.reset_to_start()
	_scene.weapons.ammo = 100
	_scene.missile.count = 2
	_run(0.3)
	_expect("空港で停止すると、GUN・MSL が初期値に戻る", [_scene.weapons.ammo, _scene.missile.is_full()], [_scene.weapons.AMMO_MAX, true])
	ui.start_mode = 0
	_scene.reset_to_start()
	_scene.weapons.ammo = 100
	_scene.missile.count = 2
	_run(0.3)
	_expect("空中では補給しない", [_scene.weapons.ammo, _scene.missile.count], [100, 2])
	# 軸方向の 36 は +x 向き(HUD の方位 000)、18 は −x 向き(180)
	ui.start_mode = 1
	_scene.reset_to_start()
	_run(0.2)
	_expect("滑走路 36: HUD の方位が 000(+x 向き)", absf(fposmod(_scene.hud.heading_deg + 180.0, 360.0) - 180.0) < 2.0, true)
	ui.start_mode = 2
	_scene.reset_to_start()
	_run(0.2)
	_expect("滑走路 18: HUD の方位が 180", absf(_scene.hud.heading_deg - 180.0) < 2.0, true)
	ui.start_mode = 4
	_scene.reset_to_start()
	_run(0.2)
	_expect("滑走路 09: HUD の方位が 090(スピンワード向き)", absf(_scene.hud.heading_deg - 90.0) < 2.0, true)
	ui.start_mode = 3
	_scene.reset_to_start()
	_run(0.2)
	_expect("滑走路 27: HUD の方位が 270(アンチスピンワード向き)", absf(_scene.hud.heading_deg - 270.0) < 2.0, true)
	# 接地中は、G で脚を上げられない。浮いていれば、上げられる
	_key(KEY_G, true)
	_key(KEY_G, false)
	_run(0.2)
	_expect("接地中は、G を押しても脚が上がらない", [_scene.flight.gear_down, _scene.flight.crashed], [true, false])
	# 反転した空港でも、番号と HUD の方位が合う(36 = 000、18 = 180、09 = 090、27 = 270)
	ap.reverse = true
	for pair in [[1, 0.0], [2, 180.0], [4, 90.0], [3, 270.0]]:
		ui.start_mode = pair[0]
		_scene.reset_to_start()
		_run(0.2)
		_expect("反転した空港の滑走路 %s: HUD の方位が %03d" % [ui.START_NAMES[pair[0]], int(pair[1])], absf(wrapf(_scene.hud.heading_deg - pair[1], -180.0, 180.0)) < 2.0, true)
		_expect("反転した空港の滑走路 %s: 静止して、墜落しない" % ui.START_NAMES[pair[0]], [_scene.flight.vel.length() < 0.2, _scene.flight.crashed, _scene.flight.wow], [true, false, true])
	ap.reverse = false
	# 射撃練習(バルーン)と滑走路からの出発: バルーンは、滑走路の低空でなく、高度 300 m 付近に、軸方向へ並ぶ
	var mode_before: int = ui.game_mode
	ui.game_mode = 2
	for mode in [1, 3]:
		ui.start_mode = mode
		_scene.reset_to_start()
		var low := 1.0e9
		for tg in _scene.weapons.targets:
			low = minf(low, root.get_node("ColonyPhysics").altitude_at(tg["pos"]))
		_expect("射撃練習 + 滑走路 %s: バルーンが並ぶ(%d 個)・最も低くても 200 m 以上" % [ui.START_NAMES[mode], _scene.weapons.targets.size()], _scene.weapons.targets.size() > 0 and low > 200.0, true)
	# バルーンを撃破すると、その場に爆発の絵(火の玉と煙の 2 つ)が出る。もう消えているバルーンでは、出ない
	ui.game_mode = 2
	ui.start_mode = 0
	_scene.reset_to_start()
	if _scene.weapons.targets.size() > 0:
		var range_node: Node = _scene.game_range                        # 爆発の絵は、遊び場(game_range.gd)の子に出る(2026-12-03 に切り出した)
		var kids_before: int = range_node.get_child_count()
		_scene.weapons.targets[0]["alive"] = false
		_scene._refresh_balloons()
		_expect("バルーン撃破: 爆発のノードが 2 つ増え、バルーンは消える", [range_node.get_child_count() - kids_before, _scene._balloon_nodes[0].visible], [2, false])
		_scene._refresh_balloons()
		_expect("もう一度更新しても、爆発は増えない", range_node.get_child_count() - kids_before, 2)
	ui.game_mode = mode_before
	ui.start_mode = 1
	# 空港のある陸が無いとき(地形なし)は、空中のまま
	_scene.shell.terrain = null
	ui.start_mode = 1
	_scene.reset_to_start()
	_expect("空港の無い陸では、滑走路を選んでいても、空中の出発(脚は上がり、速度 150 m/s)", [_scene.flight.gear_down, absf(_scene.flight.vel.length() - 150.0) < 1.0], [false, true])
	_scene.shell.terrain = terrain_before
	ui.start_mode = start_before
	_scene.reset_to_start()


## ILS 風の進入(HUD): 脚を出すと NAV → ILS。2 つの空港の進入の、自動の切り替えと、I キーの手動(空港 段階 3)。
func _test_ils() -> void:
	print("\n[ILS 風の進入(HUD)]")
	var Field = preload("res://scripts/terrain_field.gd")
	var TSet = preload("res://scripts/terrain_set.gd")
	var Airport = preload("res://scripts/airport.gd")
	var physics = root.get_node("ColonyPhysics")
	var ts = TSet.new()
	var airports := []
	for spec in [[2, 120.0, 6000.0, "alpha"], [4, 240.0, -3000.0, "bravo"]]:
		var n := 60 * 12
		var h := PackedFloat32Array()
		h.resize(n)
		var fl := PackedByteArray()
		fl.resize(n)
		var field = Field.new()
		field.set_arrays(spec[0], 60, 12, h, fl)
		field.dir = "user://terrain/%s" % spec[3]
		var ap = Airport.new()
		ap.sector = spec[0]
		ap.angle_deg = spec[1]
		ap.axial_m = spec[2]
		field.airport = ap
		ts.add_field(field)
		airports.append(ap)
	var ui = root.get_node("UiState")
	var terrain_before = _scene.shell.terrain
	var start_before: int = ui.start_mode
	_scene.shell.terrain = ts
	ui.start_mode = 0
	_scene.reset_to_start()
	_scene.flight.gear_down = false
	_run(0.1)
	_expect("脚が上がっていれば NAV・指示器なし", [_scene.hud.mode_text, _scene.hud.ils_on, _scene.hud.aoa_on], ["NAV", false, false])
	_scene.flight.gear_down = true
	_scene.flight.throttle = 0.5
	var all: Array = ts.ils_approaches()
	_expect("2 つの空港で、進入が 6 つ(各 3 つ。09 は無い)", all.size(), 6)
	# 空港 alpha の 36 の最終進入(接地点の手前 4 km、グライドパス上)
	var ap_a := _find_ils(all, "36", "ALPHA")
	_place_on_final(ap_a, 4000.0)
	_run(0.1)
	_expect("alpha の 36 の最終進入: モードが ILS 36 ALPHA AUTO", _scene.hud.mode_text, "ILS 36 ALPHA AUTO")
	_expect("指示器が出る・横・縦のずれがほぼ 0・距離 約 4 km", _scene.hud.ils_on and absf(_scene.hud.ils_loc_dev) < 1.0 and absf(_scene.hud.ils_gs_dev) < 1.0 and absf(_scene.hud.ils_dist_m - 4000.0) < 300.0, true)
	_expect("AOA 指示器・垂直速度の値が HUD に渡る", [_scene.hud.aoa_on, absf(_scene.hud.aoa_deg - float(_scene.flight.flight_data()["alpha"])) < 0.01], [true, true])
	# 空港 bravo の 18 へ近づくと、自動で切り替わる
	var ap_b := _find_ils(all, "18", "BRAVO")
	_place_on_final(ap_b, 4000.0)
	_run(0.1)
	_expect("bravo の 18 へ近づくと、自動で ILS 18 BRAVO AUTO に切り替わる", _scene.hud.mode_text, "ILS 18 BRAVO AUTO")
	# どの進入からも外れた位置: ILS --
	_scene.flight.pos = physics.surface_position(0.0, -9000.0, 500.0)
	_run(0.1)
	_expect("どの進入の範囲でもなければ ILS --(指示器なし)", [_scene.hud.mode_text, _scene.hud.ils_on], ["ILS --", false])
	# 手動: I キー。近い順に 1 つずつ、最後は自動へ戻る
	_place_on_final(ap_a, 4000.0)
	_run(0.1)
	_key(KEY_I, true)
	_key(KEY_I, false)
	_run(0.1)
	_expect("I キーで手動(MAN)になる。最寄りの進入(alpha の 36)", _scene.hud.mode_text.ends_with("MAN") and _scene.hud.mode_text.begins_with("ILS 36 ALPHA"), true)
	for k in 5:
		_key(KEY_I, true)
		_key(KEY_I, false)
		_run(0.05)
	_expect("I キーを続けると、6 つ目まで進んで、MAN のまま", _scene.hud.mode_text.ends_with("MAN"), true)
	_key(KEY_I, true)
	_key(KEY_I, false)
	_run(0.1)
	_expect("もう一度で、自動(AUTO)へ戻る", _scene.hud.mode_text.ends_with("AUTO") or _scene.hud.mode_text == "ILS --", true)
	_scene.flight.gear_down = false
	_run(0.1)
	_expect("脚を上げると NAV に戻る", _scene.hud.mode_text, "NAV")
	# 墜落中は、ILS の針・AOA を出さない(直前のフレームの値を残さない)
	_scene.flight.gear_down = true
	_place_on_final(ap_a, 4000.0)
	_run(0.1)
	_expect("(前提)最終進入では、指示器と AOA が出る", [_scene.hud.ils_on, _scene.hud.aoa_on], [true, true])
	_scene.flight.crashed = true
	_run(0.2)
	_expect("墜落すると、モードは CRASH・ILS の針と AOA は消える", [_scene.hud.mode_text, _scene.hud.ils_on, _scene.hud.aoa_on], ["CRASH", false, false])
	# 滑走路からの出発: 空港が複数あるときは、屋外から乗った位置に近いほう
	var router = root.get_node("SceneRouter")
	var f16_start_before = router.f16_start
	ui.start_mode = 1
	router.f16_start = {"angle_deg": 240.0, "axial_m": -3000.0, "heading": 1.0}
	_scene.reset_to_start()
	_expect("屋外の位置が bravo(セクタ 4)の近くなら、bravo の滑走路から出る", absf(wrapf(physics.angle_deg_at(_scene.flight.pos) - 240.0, -180.0, 180.0)) < 10.0, true)
	router.f16_start = {"angle_deg": 120.0, "axial_m": 6000.0, "heading": 1.0}
	_scene.reset_to_start()
	_expect("屋外の位置が alpha(セクタ 2)の近くなら、alpha の滑走路から出る", absf(wrapf(physics.angle_deg_at(_scene.flight.pos) - 120.0, -180.0, 180.0)) < 10.0, true)
	router.f16_start = f16_start_before
	# 着陸の練習の補助(メニュー): 進入パスのリング(6 進入ぶん)・尻もち・沈下の緩和が、Flight と HUD に渡る(ui.cfg には保存しない: 変数を直接書く)
	ui.approach_rings = true
	ui.relaxed_tail = true
	ui.relaxed_sink = true
	_scene.reset_to_start()
	_expect("進入パスのリング: 6 進入ぶんのノードができる", [_scene._approach_nodes.size(), _scene._approach_nodes[0].size() > 20], [6, true])
	_expect("緩和が、Flight と HUD の VS テープに渡る", [_scene.flight.relaxed_tail, _scene.flight.hard_landing_sink, _scene.hud.sink_limit_ms], [true, 6.0, 6.0])
	# 円周方向(27)の ILS の範囲(メニュー 6 / 9 km): 27 だけが変わる(軸方向は 12 km のまま)。リングの遠端も、範囲に合わせる
	var circ_range := 0.0
	var axial_range := 0.0
	for ap in _scene._ils_all:
		if ap["kind"] == "circ":
			circ_range = ap["range"]
		else:
			axial_range = ap["range"]
	_expect("ILS の範囲(既定): 27 は 6 km・36 / 18 は 12 km", [circ_range, axial_range], [6000.0, 12000.0])
	ui.ils_range_circ = 1
	_scene._on_ui_changed()
	circ_range = 0.0
	for ap in _scene._ils_all:
		if ap["kind"] == "circ":
			circ_range = ap["range"]
		else:
			axial_range = ap["range"]
	_expect("ILS の範囲を 9 km にすると、27 だけ 9 km", [circ_range, axial_range], [9000.0, 12000.0])
	_expect("リングは、27 は 9 km まで・軸方向は 6 km まで", [ApproachRings.far_m({"kind": "circ", "range": 9000.0}), ApproachRings.far_m({"kind": "axial", "range": 12000.0})], [9000.0, 6000.0])
	ui.ils_range_circ = 0
	ui.approach_rings = false
	ui.relaxed_tail = false
	ui.relaxed_sink = false
	_scene.reset_to_start()
	_expect("既定(off)では、リングは作らず、通常の条件(4.5 m/s)", [_scene._approach_nodes.size(), _scene.flight.relaxed_tail, _scene.flight.hard_landing_sink], [0, false, 4.5])
	# 空港が無い陸では、脚を出しても NAV のまま(ILS は出ない)。AOA は出る
	var empty_set = TSet.new()
	var f_empty = Field.new()
	var n2 := 60 * 12
	var h2 := PackedFloat32Array()
	h2.resize(n2)
	var fl2 := PackedByteArray()
	fl2.resize(n2)
	f_empty.set_arrays(2, 60, 12, h2, fl2)
	empty_set.add_field(f_empty)
	_scene.shell.terrain = empty_set
	ui.start_mode = 0
	_scene.reset_to_start()
	_scene.flight.gear_down = true
	_run(0.1)
	_expect("空港の無い陸: 脚を出しても NAV(ILS は出ない)・AOA は出る", [_scene.hud.mode_text, _scene.hud.ils_on, _scene.hud.aoa_on], ["NAV", false, true])
	_scene.shell.terrain = terrain_before
	ui.start_mode = start_before
	_scene.reset_to_start()


## ILS 自動着陸のデモ(U キー): 開始の条件・操縦入力での解除・完了(空港 段階 3)。
func _test_autoland() -> void:
	print("\n[ILS 自動着陸のデモ(U)]")
	var Field = preload("res://scripts/terrain_field.gd")
	var TSet = preload("res://scripts/terrain_set.gd")
	var Airport = preload("res://scripts/airport.gd")
	var n := 60 * 12
	var h := PackedFloat32Array()
	h.resize(n)
	var fl := PackedByteArray()
	fl.resize(n)
	var field = Field.new()
	field.set_arrays(2, 60, 12, h, fl)
	field.dir = "user://terrain/alpha"
	var ap = Airport.new()
	ap.sector = 2
	ap.angle_deg = 120.0
	ap.axial_m = 6000.0
	field.airport = ap
	var ts = TSet.new()
	ts.add_field(field)
	var ui = root.get_node("UiState")
	var terrain_before = _scene.shell.terrain
	var start_before: int = ui.start_mode
	_scene.shell.terrain = ts
	ui.start_mode = 0
	_scene.reset_to_start()
	var all: Array = ts.ils_approaches()
	var ap36 := _find_ils(all, "36", "ALPHA")
	_key(KEY_U, true)
	_key(KEY_U, false)
	_run(0.1)
	_expect("進入の範囲外では、U を押しても始まらない(メッセージが出る)", [_scene._autoland == null, _scene._al_msg.begins_with("AUTOLAND: ILS")], [true, true])
	_scene.flight.gear_down = true
	_place_on_final(ap36, 4000.0)
	_run(0.1)
	_key(KEY_U, true)
	_key(KEY_U, false)
	_run(0.1)
	_expect("進入の範囲内で U を押すと、自動着陸が始まる(HUD: ILS 36 ... A/L APPROACH)", _scene._autoland != null and _scene.hud.mode_text.contains("A/L"), true)
	_run(1.0)
	_expect("動いている間は、スティック・ペダルの入力を、自動着陸が決める(スロットルを動かす)", _scene._autoland != null and absf(_scene.stick_pitch) <= 0.5, true)
	# 操縦入力で、その場で解除
	_key(KEY_UP, true)
	_run(0.1)
	_key(KEY_UP, false)
	_expect("スティック(↑)を押すと、その場で解除される", [_scene._autoland == null, _scene._al_msg.contains("解除")], [true, true])
	# 27(円周方向)の自動着陸は対象外(2026-11-26。手動で着陸できたため): ILS は出るが、U は断られる
	var ap27 := _find_ils(all, "27", "ALPHA")
	_place_on_final(ap27, 4000.0)
	_run(0.1)
	_key(KEY_U, true)
	_key(KEY_U, false)
	_run(0.1)
	_expect("27(円周方向)で U を押しても始まらない(手動で、のメッセージ)。ILS の指示器は出る", [_scene._autoland == null, _scene._al_msg.contains("手動で"), _scene.hud.ils_on], [true, true, true])
	# U の開始条件: 速すぎる(214 kt 超)・機首がコースから 15° を超えてずれている・近すぎる(2000 m 未満)と、始まらない(メッセージが出る)
	_scene.flight.gear_down = true
	_place_on_final(ap36, 4000.0)
	_scene.flight.vel = _scene.flight.vel.normalized() * 130.0
	_run(0.1)
	_key(KEY_U, true)
	_key(KEY_U, false)
	_run(0.1)
	_expect("速すぎると(130 m/s)、U は始まらない(速度を落として、のメッセージ)", [_scene._autoland == null, _scene._al_msg.contains("速度を落として")], [true, true])
	_place_on_final(ap36, 1800.0)
	_run(0.1)
	_key(KEY_U, true)
	_key(KEY_U, false)
	_run(0.1)
	_expect("近すぎると(1800 m)、U は始まらない(進入路に乗ってから、のメッセージ)", [_scene._autoland == null, _scene._al_msg.contains("進入路に乗って")], [true, true])
	_place_on_final(ap36, 4000.0)
	_scene.flight.basis = _scene.flight.basis.rotated(physics.up_at(_scene.flight.pos), deg_to_rad(25.0))
	_run(0.1)
	_key(KEY_U, true)
	_key(KEY_U, false)
	_run(0.1)
	_expect("機首がコースから 25° ずれていると、U は始まらない(機首をコースに、のメッセージ)", [_scene._autoland == null, _scene._al_msg.contains("機首をコース")], [true, true])
	# 出発の「最終進入」(36F / 18F / 27F): 脚・フラップを出し、進入速度で、パスの上に出る。ILS の指示器が出て、36 / 18 は U で自動着陸が始まる。27 は手動(U は断られる)
	for pair in [[5, "36", 80.0, true], [6, "18", 80.0, true], [7, "27", 55.0, false]]:
		ui.start_mode = pair[0]
		_scene.reset_to_start()
		_run(0.1)
		var dv: Dictionary = Airport.ils_deviation(_find_ils(all, pair[1], "ALPHA"), physics.angle_deg_at(_scene.flight.pos), _scene.flight.pos.x, physics.altitude_at(_scene.flight.pos))
		_expect("最終進入 %s: 脚・フラップを出し、進入速度 %.0f m/s・ILS の指示器が出る" % [pair[1], pair[2]], [_scene.flight.gear_down, _scene.flight.flap_pos > 15.0, absf(_scene.flight.vel.length() - pair[2]) < 3.0, _scene.hud.ils_on], [true, true, true, true])
		_expect("最終進入 %s: 針がほぼ中央(横 0.1° 以内・縦 0.1° 以内)・接地点の手前 3〜5 km" % pair[1], [absf(float(dv["loc_deg"])) < 0.1, absf(float(dv["gs_deg"])) < 0.1, float(dv["along"]) > 2900.0 and float(dv["along"]) < 5100.0], [true, true, true])
		_expect("最終進入 %s: 墜落していない" % pair[1], _scene.flight.crashed, false)
		_key(KEY_U, true)
		_key(KEY_U, false)
		_run(0.1)
		_expect("最終進入 %s: U で自動着陸が始まるのは %s" % [pair[1], pair[3]], _scene._autoland != null, pair[3])
		if _scene._autoland != null:
			_run(5.0)
			var dv5: Dictionary = Airport.ils_deviation(_find_ils(all, pair[1], "ALPHA"), physics.angle_deg_at(_scene.flight.pos), _scene.flight.pos.x, physics.altitude_at(_scene.flight.pos))
			_expect("最終進入 %s: 5 秒後も、墜落せず、コースに乗っている(横 5 m 以内・パスから縦 0.3° 以内・距離が縮んでいる)" % pair[1], [not _scene.flight.crashed, absf(float(dv5["lateral"])) < 5.0, absf(float(dv5["gs_deg"])) < 0.3, float(dv5["along"]) < float(dv["along"]) - 200.0], [true, true, true, true])
			_key(KEY_U, true)
			_key(KEY_U, false)
	# 機種ごとの最終進入(2026-12-19): 速さ = その機種の自動着陸の進入速度。U で始まり、5 秒後も墜落せずコースに乗っている
	var router = root.get_node("SceneRouter")
	for ac in ["f4ej", "a6m", "spad13"]:
		router.aircraft_type = ac
		_scene.fcs = null                                          # 機種ごとの FCS を作り直す(本来は、機種の切り替えで場面が読み込み直される)
		ui.start_mode = 5
		_scene.reset_to_start()
		_run(0.1)
		var v_app: float = _scene.Autoland.approach_speed(_scene.flight, false)
		_expect("最終進入 36(%s): 速さ = 進入速度 %.0f m/s・脚を出す・ILS の指示器が出る" % [ac, v_app], [absf(_scene.flight.vel.length() - v_app) < 3.0, _scene.flight.gear_down, _scene.hud.ils_on], [true, true, true])
		_key(KEY_U, true)
		_key(KEY_U, false)
		_run(0.1)
		_expect("最終進入 36(%s): U で自動着陸が始まる" % ac, _scene._autoland != null, true)
		_run(5.0)
		_expect("最終進入 36(%s): 5 秒後も、墜落していない" % ac, _scene.flight.crashed, false)
		_key(KEY_U, true)
		_key(KEY_U, false)
	# UH-1J の最終進入(2026-12-19): 交差点の手前 1.5 km・25 m/s・パスの下。U でヘリの自動着陸が始まり、近づいて、墜落しない
	router.aircraft_type = "uh1j"
	_scene.fcs = null
	for m in [5, 6, 7]:
		ui.start_mode = m
		_scene.reset_to_start()
		_run(0.1)
		var cr: Dictionary = _scene.shell.terrain.airports()[0].crossing()
		var pc: Vector3 = physics.surface_position(float(cr["angle"]), float(cr["axial"]), 1.0)
		var dist0: float = (Vector2(_scene.flight.pos.x - pc.x, 0.0) + Vector2(0.0, deg_to_rad(wrapf(physics.angle_deg_at(_scene.flight.pos) - float(cr["angle"]), -180.0, 180.0)) * physics.RADIUS)).length()
		var spd0: float = _scene.flight.vel.length()
		_expect("UH-1J 最終進入(開始 %d): 交差点の手前 1.5 km 前後(1.3〜1.7 km)・速さ 25 m/s 前後・高さ 100 m 以上・墜落していない(距離 %.0f m・速さ %.1f)" % [m, dist0, spd0], [dist0 > 1300.0, dist0 < 1700.0, absf(spd0 - 25.0) < 3.0, physics.altitude_at(_scene.flight.pos) > 100.0, not _scene.flight.crashed], [true, true, true, true, true])
		_key(KEY_U, true)
		_key(KEY_U, false)
		_run(0.1)
		_expect("UH-1J 最終進入(開始 %d): U でヘリの自動着陸が始まる" % m, _scene._autoland != null, true)
		_run(10.0)
		var dist1: float = (Vector2(_scene.flight.pos.x - pc.x, 0.0) + Vector2(0.0, deg_to_rad(wrapf(physics.angle_deg_at(_scene.flight.pos) - float(cr["angle"]), -180.0, 180.0)) * physics.RADIUS)).length()
		_expect("UH-1J 最終進入(開始 %d): 10 秒後も墜落せず、交差点に近づいている(%.0f m → %.0f m)" % [m, dist0, dist1], [not _scene.flight.crashed, dist1 < dist0 - 100.0], [true, true])
		_key(KEY_U, true)
		_key(KEY_U, false)
	router.aircraft_type = "f16"
	_scene.fcs = null
	ui.start_mode = 0
	_scene.reset_to_start()
	_scene.flight.gear_down = true                                 # 以降の検査は、脚を出して進入する
	# もう一度 U: 開始 → U で解除
	_place_on_final(ap36, 4000.0)
	_run(0.1)
	_key(KEY_U, true)
	_key(KEY_U, false)
	_run(0.1)
	_expect("(前提)もう一度、自動着陸が始まる", _scene._autoland != null, true)
	_key(KEY_U, true)
	_key(KEY_U, false)
	_run(0.1)
	_expect("もう一度 U で、解除される", _scene._autoland == null, true)
	# スロットルのキー・ブレーキでも解除
	for k in [[KEY_BRACKETLEFT, "スロットルのキー"], [KEY_B, "ホイールブレーキ"], [KEY_H, "エアブレーキ"], [KEY_COMMA, "ペダル"]]:
		_place_on_final(ap36, 4000.0)
		_run(0.1)
		_key(KEY_U, true)
		_key(KEY_U, false)
		_run(0.1)
		_key(k[0], true)
		_run(0.1)
		_key(k[0], false)
		_expect("%s の入力で、自動着陸が解除される" % k[1], _scene._autoland == null, true)
	# 墜落すると終わる
	_place_on_final(ap36, 4000.0)
	_run(0.1)
	_key(KEY_U, true)
	_key(KEY_U, false)
	_run(0.1)
	_scene.flight.crashed = true
	_run(0.1)
	_expect("墜落すると、自動着陸は終わる", _scene._autoland == null, true)
	_scene.shell.terrain = terrain_before
	ui.start_mode = start_before
	_scene.reset_to_start()


func _find_ils(all: Array, name: String, airport: String) -> Dictionary:
	for ap in all:
		if ap["name"] == name and ap["airport"] == airport:
			return ap
	return {}


## 進入 ap の、接地点の手前 along(m)・グライドパス上に、機体を置く(機首はコースの向き。速度 75 m/s)。
func _place_on_final(ap: Dictionary, along: float) -> void:
	var physics = root.get_node("ColonyPhysics")
	var d: Vector2 = ap["dir"]
	var angle: float = float(ap["td_angle"]) + rad_to_deg((-along * d.y) / 3000.0)
	var axial: float = float(ap["td_axial"]) - along * d.x
	var alt: float = along * tan(deg_to_rad(3.0))
	_scene.flight.pos = physics.surface_position(angle, axial, alt)
	var up: Vector3 = physics.up_at(_scene.flight.pos)
	var dirv: Vector3 = Vector3(d.x, 0.0, 0.0) if d.x != 0.0 else (physics.spinward_at(_scene.flight.pos) as Vector3).normalized() * d.y
	var right: Vector3 = dirv.cross(up).normalized()
	_scene.flight.basis = Basis(right, up, -dirv)
	_scene.flight.vel = dirv * 75.0


## 箱形の判定: 向きのある箱の、角の近く(円柱では抜けていた場所)にも当たる。かすめる位置は当たらない。
func _test_box_corner() -> void:
	print("\n[箱形の判定: 角と向き]")
	var col = preload("res://scripts/colony_collision.gd")
	var b := PackedFloat32Array()
	# 幅 50 m × 奥行き 30 m、高さ 100 m。幅の向きを +X に対して 45° 回す
	var ax := Vector3(1.0, 0.0, 1.0).normalized()
	col.append_building(b, Vector3.ZERO, Vector3.UP, ax, 50.0, 30.0, 100.0)
	var hw: float = 25.0 * col.WIDTH_SCALE
	var hd: float = 15.0 * col.WIDTH_SCALE
	var az := ax.cross(Vector3.UP)
	var up20 := Vector3.UP * 20.0
	var inner := ax * (hw - 1.0) + up20
	_expect("幅の向きの端の 1 m 内側を貫く線分が当たる", col.segment_hit(b, inner - az * 30.0, inner + az * 30.0), 0)
	var outer := ax * (hw + 1.0) + up20
	_expect("幅の向きの端から 1 m 外は当たらない", col.segment_hit(b, outer - az * 30.0, outer + az * 30.0), -1)
	var side := az * (hd + 1.0) + up20
	_expect("奥行きの向きの端から 1 m 外は当たらない", col.segment_hit(b, side - ax * 40.0, side + ax * 40.0), -1)
	var side_in := az * (hd - 1.0) + up20
	_expect("奥行きの向きの端から 1 m 内は当たる", col.segment_hit(b, side_in - ax * 40.0, side_in + ax * 40.0), 0)


## 建物の四隅の内側 0.5 m は当たり、外側 0.5 m は(その建物には)当たらない。見えている箱と判定の向きが合っているかを、実データで見る。
func _test_real_corners() -> void:
	print("\n[実データの四隅]")
	var col = preload("res://scripts/colony_collision.gd")
	var cyl: PackedFloat32Array = _scene.props.colliders
	var n: int = cyl.size() / col.STRIDE
	var bad_in := 0
	var bad_out := 0
	var bad_push := 0
	for i in n:
		var o: int = i * col.STRIDE
		var base := Vector3(cyl[o], cyl[o + 1], cyl[o + 2])
		var up := Vector3(cyl[o + 3], cyl[o + 4], cyl[o + 5])
		var ax := Vector3(cyl[o + 6], cyl[o + 7], cyl[o + 8])
		var az := ax.cross(up)
		var hw: float = cyl[o + 9]
		var hd: float = cyl[o + 10]
		var hh: float = cyl[o + 11]
		for sx in [-1.0, 1.0]:
			for sz in [-1.0, 1.0]:
				var c: Vector3 = base + ax * (sx * hw) + az * (sz * hd) + up * (hh * 0.5)
				var inward: Vector3 = -(ax * sx + az * sz).normalized() * 0.5
				if col.segment_hit(cyl, c + inward - up * 0.1, c + inward + up * 0.1) != i:
					bad_in += 1
				if col.segment_hit(cyl, c - inward - up * 0.1, c - inward + up * 0.1) == i:
					bad_out += 1
		# 墜落時の押し出し: 屋上近くの壁側・底近くの壁側のどちらも、見えている箱の外へ出る
		for y in [hh * 0.05, hh * 0.95]:
			var p: Vector3 = base + ax * (hw * 0.9) + up * y
			var q: Vector3 = col.push_out(cyl, i, p)
			var dq := q - base
			var inside_visible: bool = absf(dq.dot(ax)) < hw / col.WIDTH_SCALE and absf(dq.dot(az)) < hd / col.WIDTH_SCALE and dq.dot(up) < hh
			if inside_visible or dq.dot(up) < 0.0:
				bad_push += 1
	print("  %d 棟: 内側で外れ %d、外側で当たり %d、押し出し不良 %d" % [n, bad_in, bad_out, bad_push])
	_expect("四隅の内側 0.5 m は、その建物に当たる", bad_in, 0)
	_expect("四隅の外側 0.5 m は、その建物に当たらない", bad_out, 0)
	_expect("押し出しが、見えている箱の外・地面の上に出る", bad_push, 0)


## 見回し: HAT(Saitek Cyborg V.1 では十字キーのボタン 13 = 左、14 = 右、11 = 上、12 = 下)とキーで視線だけが動き、機体は動かない。離すと正面に戻る。
func _test_look() -> void:
	print("\n[見回し]")
	_scene.reset_to_start()
	var f = _scene.flight
	var cam: Camera3D = _scene.camera
	var frames := func(n: int) -> void:
		for k in n:
			_scene._process(DT)
	var forward: Vector3 = -f.basis.z
	var left: Vector3 = -f.basis.x
	var up: Vector3 = f.basis.y
	var pos0: Vector3 = f.pos
	var basis0: Basis = f.basis
	var look: Vector3
	for case in [[JOY_BUTTON_DPAD_LEFT, left, "左"], [JOY_BUTTON_DPAD_RIGHT, -left, "右"], [JOY_BUTTON_DPAD_DOWN, up, "下(首を後ろに引く = 上を見る)"], [JOY_BUTTON_DPAD_UP, -up, "上(下を見る)"]]:
		_joy_button(case[0], true)
		frames.call(60)
		look = -cam.global_transform.basis.z
		_expect("HAT %s で、その向きを 90° 見る" % case[2], look.dot(case[1]) > 0.99, true)
		_joy_button(case[0], false)
		frames.call(60)
		look = -cam.global_transform.basis.z
		_expect("HAT を離すと正面に戻る(%s)" % case[2], look.dot(forward) > 0.999, true)
	# JP: 見回し(_process)は飛行の状態に触らない。物理を進めていないので、姿勢・位置は保存した値のまま
	_expect("見回しで機体の姿勢・位置は変わらない", (f.pos - pos0).length() < 0.001 and f.basis.is_equal_approx(basis0), true)
	# 同時入力(左 + 上): 視線は 90° 以内に収まり、画面が裏返らない(カメラの上向きが機体の上半分を向く)
	_joy_button(JOY_BUTTON_DPAD_LEFT, true)
	_joy_button(JOY_BUTTON_DPAD_DOWN, true)
	frames.call(60)
	look = -cam.global_transform.basis.z
	_expect("左 + 上の同時入力で、真上を向く", look.dot(up) > 0.99, true)
	_joy_button(JOY_BUTTON_DPAD_LEFT, false)
	_joy_button(JOY_BUTTON_DPAD_DOWN, false)
	frames.call(60)
	# メニューを開いている間は、視線はその向きのまま止まる
	_joy_button(JOY_BUTTON_DPAD_LEFT, true)
	frames.call(60)
	var ui = root.get_node("UiState")
	ui.set_menu_open(true)
	frames.call(60)
	look = -cam.global_transform.basis.z
	_expect("メニューを開いても、視線はその向き(左 90°)のまま止まる", look.dot(left) > 0.99, true)
	ui.set_menu_open(false)
	_joy_button(JOY_BUTTON_DPAD_LEFT, false)
	frames.call(60)
	# キー: D = 右
	_key(KEY_D, true)
	frames.call(60)
	look = -cam.global_transform.basis.z
	_expect("D キーで右 90°", look.dot(-left) > 0.99, true)
	_key(KEY_D, false)
	frames.call(60)
	# HAT を押したまま再開しても、再開の直後は正面から始まる
	_joy_button(JOY_BUTTON_DPAD_LEFT, true)
	frames.call(60)
	_scene.reset_to_start()
	_expect("再開で視線が正面に戻る", _scene.look_yaw == 0.0 and _scene.look_pitch == 0.0, true)
	_joy_button(JOY_BUTTON_DPAD_LEFT, false)
	frames.call(60)


## 追尾視点のとき、マウスで見回せる(2026-11-21)。向きの計算は `apply_mouse_look` を直接呼んで確かめる
## (headless はマウスのキャプチャを持たないので、イベント経路は実機で)。キーを使うとマウスの向きは捨てる。
func _test_mouse_look() -> void:
	print("\n[F-16 のマウスの見回し(追尾視点)]")
	_scene.reset_to_start()
	if not _scene.third_person:
		_scene.toggle_third_person()
	_scene.apply_mouse_look(Vector2(100.0, -50.0))
	_look(0.5)
	_expect("マウスを右へ動かすと右を向く(yaw が負)", _scene.look_yaw < -10.0, true)
	_expect("マウスを上へ動かすと上を向く(pitch が正)", _scene.look_pitch > 5.0, true)
	_scene.apply_mouse_look(Vector2(-100000.0, 100000.0))
	_look(1.0)
	_expect("上下は 90° までで止まる", absf(_scene.look_pitch) <= 90.0 + 0.001, true)
	_expect("左右は制限なし(±180° に巻く)", absf(_scene.look_yaw) <= 180.0 + 0.001, true)
	_scene.toggle_third_person()
	_scene.toggle_third_person()                          # 視点を切り替えると、見回しは正面
	_expect("視点の切り替えで、見回しは正面に戻る", _scene.look_yaw == 0.0 and _scene.look_pitch == 0.0, true)
	_scene.apply_mouse_look(Vector2(-700.0, 0.0))         # 左へ約 120°。制限が 90° なら、ここで止まる
	_expect("左右は 90° を超えて回れる(%.0f°)" % _scene.look_yaw, _scene.look_yaw > 100.0, true)
	_scene.toggle_third_person()
	_look(1.0)
	_expect("正面へ戻る", absf(_scene.look_yaw) < 0.5 and absf(_scene.look_pitch) < 0.5, true)
	_scene.toggle_third_person()


## 見回しの更新(`_update_look`。描画フレームごと)を、秒数ぶん進める(`_run` は物理だけ)。
func _look(seconds: float) -> void:
	for i in int(seconds / 0.05):
		_scene._update_look(0.05)


## P でその場に静止(2026-11-21)。機体が動かず、速度が保たれ、解除で動き出す。静止中は敵機を止める。
func _test_hold() -> void:
	print("\n[F-16 の静止(P)]")
	_scene.reset_to_start()
	var ts = root.get_node("TimeState")
	_run(0.3)
	var pos0: Vector3 = _scene.flight.pos
	var vel0: Vector3 = _scene.flight.vel
	ts.set_hold(true)
	_run(1.0)
	_expect("静止中は、機体が動かない", _scene.flight.pos.distance_to(pos0) < 0.001, true)
	_expect("静止中は、速度が保たれる", _scene.flight.vel.distance_to(vel0) < 0.001, true)
	ts.set_hold(false)
	_run(0.5)
	_expect("解除すると、動き出す", _scene.flight.pos.distance_to(pos0) > 10.0, true)


## 追尾視点のホイール・ズーム(2026-11-21)。初期より引けず、寄ると外接球の外で止まる。
func _test_zoom() -> void:
	print("\n[F-16 の追尾視点のズーム]")
	_scene.reset_to_start()
	if not _scene.third_person:
		_scene.toggle_third_person()
	_expect("初期は 1.0", _scene.chase_zoom == 1.0, true)
	_scene.apply_zoom(-5)
	_zoom_step()
	_expect("引いても 1.0 を超えない", _scene.chase_zoom <= 1.0 + 0.0001, true)
	var base := Vector2(_scene.CHASE_UP, _scene.CHASE_BACK).length()
	var dist0: float = _scene.camera.global_position.distance_to(_scene._own_visual.global_position)
	_expect("初期のカメラ距離は CHASE の長さ(%.1f m)" % dist0, absf(dist0 - base) < 0.5, true)
	_scene.apply_zoom(1)
	_zoom_step()
	_expect("1 ノッチ寄ると 0.9 倍", absf(_scene.chase_zoom - 0.9) < 0.005, true)
	_scene.apply_zoom(100)
	_zoom_step()
	var min_dist: float = _scene.zoom_min_distance()
	var dist1: float = _scene.camera.global_position.distance_to(_scene._own_visual.global_position)
	_expect("寄りきると、限界の距離で止まる(%.1f m、限界 %.1f m)" % [dist1, min_dist], absf(dist1 - min_dist) < 0.5, true)
	var radius := float(_scene._own_visual.get_meta(&"radius", _scene.ZOOM_DEFAULT_RADIUS))
	_expect("最小でも、外接球の外(半径 %.1f m)で、めり込まない" % radius, dist1 > radius, true)
	_scene.apply_mouse_look(Vector2(300.0, 0.0))          # 見回しても、距離は同じ
	_zoom_step()
	var dist2: float = _scene.camera.global_position.distance_to(_scene._own_visual.global_position)
	_expect("見回しても、カメラの距離は同じ", absf(dist2 - dist1) < 0.1, true)
	_scene.toggle_third_person()
	_scene.toggle_third_person()
	_expect("V で切り替えても、距離は保たれる", _scene.chase_zoom < 0.9, true)
	_scene.reset_to_start()
	_expect("reset_to_start で 1.0 に戻る", _scene.chase_zoom == 1.0, true)
	# 静止(P)中も効く。メニュー中・一人称では効かない
	var ts = root.get_node("TimeState")
	ts.set_hold(true)
	_scene.apply_zoom(2)
	ts.set_hold(false)
	_expect("静止中も、ズームの目標は動く", _scene._zoom_target < 1.0, true)
	var before: float = _scene._zoom_target
	var ui = root.get_node("UiState")
	ui.set_menu_open(true)
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	_scene._unhandled_input(wheel)
	ui.set_menu_open(false)
	_expect("メニュー中は、ホイールで変わらない", _scene._zoom_target == before, true)
	_scene.toggle_third_person()                          # 一人称
	_scene._unhandled_input(wheel)
	_expect("一人称では、ホイールで変わらない", _scene._zoom_target == before, true)
	_scene.toggle_third_person()
	_scene._unhandled_input(wheel)
	_expect("追尾視点では、ホイールで寄る(アクション経由)", _scene._zoom_target < before, true)
	_scene.reset_to_start()


## ズームの追従(`_update_zoom`。描画フレームごと)を十分に進めて、カメラを置き直す。
func _zoom_step() -> void:
	for i in 40:
		_scene._update_zoom(0.05)
	_scene._update_view()
