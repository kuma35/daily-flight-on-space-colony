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

const DT := 1.0 / 60.0
## 検査が注入する擬似のジョイスティック(軸)のデバイス番号。実機は 0 などなので、混ざらない(2026-11-03)。
const TEST_JOY_DEVICE := 9

var _failed := 0
var _scene: Node3D
var physics: Node


func _process(_delta: float) -> bool:
	physics = root.get_node("ColonyPhysics")
	root.get_node("UiState").cfg_path = "user://ui_check.cfg"      # 利用者の保存(ui.cfg)を触らない
	root.get_node("UiState").stick_feel = 0                       # 軸の対応を見る検査なので、感度は標準(入力をそのまま。感度の検査は stick_feel_check)
	_isolate_from_real_joystick()
	_scene = load("res://scenes/f16.tscn").instantiate()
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
	_test_look()
	_test_joystick()
	_test_menu()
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


## 端の壁・墜落時のカメラ位置・再開の速さ。
func _test_limits() -> void:
	print("\n[端の壁・墜落時の位置・再開の速さ]")
	for sign in [1.0, -1.0]:
		_scene.reset_to_start()
		_scene.flight.pos.x = sign * (physics.LENGTH * 0.5 - 20.0)
		_scene.flight.vel = Vector3(sign * 150.0, 0.0, 0.0)
		_run(1.0)
		var label := "+X 端" if sign > 0.0 else "−X 端"
		print("  %s: 墜落=%s 理由=%s x=%.1f" % [label, _scene.flight.crashed, _scene.flight.crash_reason, _scene.flight.pos.x])
		_expect("%sの壁に当たると墜落する" % label, _scene.flight.crashed, true)
		_expect("%s: 理由が end_wall" % label, _scene.flight.crash_reason, "end_wall")
		_expect("%s: 位置が壁の手前に戻る" % label, absf(_scene.flight.pos.x) < physics.LENGTH * 0.5, true)
	# 壁の手前では墜落しない(判定が早すぎない)
	_scene.reset_to_start()
	_scene.flight.pos.x = physics.LENGTH * 0.5 - 200.0
	_scene.flight.vel = Vector3(150.0, 0.0, 0.0)
	_run(0.5)
	_expect("壁の 200 m 手前から 0.5 s では墜落しない", _scene.flight.crashed, false)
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
	# 地面: GROUND_MARGIN だけ潜るまでは墜落しない(0 なら、触れるまで)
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
	_expect("HUD が CRASH を出す", _scene.hud.mode_text, "CRASH")
	_run(_scene.RESTART_DELAY + 0.5)
	_expect("3 s 後に再開する(墜落でない)", _scene.flight.crashed, false)
	_expect("再開後の高度が開始の高度", absf(_alt() - _scene.START_ALTITUDE) < 5.0, true)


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
