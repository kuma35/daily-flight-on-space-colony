extends SceneTree
## JP: 両端の半球と、貼った山(手元の `user://endcap/south/` と陸の地形)の検査と描画の確認。
## 画面のあるセッションで実行する(headless は描画できない):
##
##   DISPLAY=:0 godot4 --path . --script res://tools/checks/end_mountain_render_check.gd --resolution 1280x720
##
## 数値(描画の面と衝突の高さ・山の ON/OFF・飛行の墜落)を確かめたあと、絵を `user://end_mountain_*.png` に保存する。
## 山のデータが無ければ、山の項目は飛ばす。

const Flight = preload("res://scripts/f16_flight.gd")

var _failed := 0
var _frames := 0
var _camera: Camera3D
var _physics
var _shell
var _ui
## [名前, 視点の角度・軸方向・高度, 注視点の角度・軸方向・高度, 山を表示]
var _shots := [
	["south_from_sector2", 120.0, -10000.0, 600.0, 120.0, -18000.0, 2000.0, true],
	["south_from_sector0", 0.0, -11000.0, 800.0, 0.0, -18000.0, 2000.0, true],
	["south_wide_from_axis", 120.0, -8000.0, 2800.0, 120.0, -18000.0, 2900.0, true],
	["south_rim_sector2", 120.0, -14200.0, 900.0, 135.0, -15300.0, 100.0, true],
	["south_rim_sector0", 0.0, -14300.0, 200.0, 0.0, -15500.0, 0.0, true],
	["south_inside", 90.0, -16000.0, 1500.0, 200.0, -16800.0, 800.0, true],
	["north_from_axis", 0.0, 9000.0, 2000.0, 0.0, 18000.0, 2500.0, true],
	["north_rim_sector0", 0.0, 14300.0, 400.0, 0.0, 15500.0, 100.0, true],
	["south_off", 120.0, -10000.0, 600.0, 120.0, -18000.0, 2000.0, false],
]


func _expect(label: String, ok: bool, detail := "") -> void:
	if not ok:
		_failed += 1
	print("%s %s%s" % ["OK " if ok else "NG ", label, "" if ok else "  (%s)" % detail])


func _initialize() -> void:
	_ui = root.get_node("UiState")
	_ui.cfg_path = "user://ui_check.cfg"                     # 利用者の ui.cfg は書き換えない。検査では山を ON にする
	_ui.end_mountain = true
	var scene = load("res://scenes/colony.tscn").instantiate()
	root.add_child(scene)
	_physics = root.get_node("ColonyPhysics")
	_shell = scene.get_node("ColonyShell")
	_camera = Camera3D.new()
	_camera.far = 40000.0
	_camera.fov = 70.0
	root.add_child(_camera)


func _physics_process(_delta: float) -> bool:
	_frames += 1
	if _frames == 5:
		_numbers()
	var step := 40
	if _frames >= 30 and (_frames - 30) % step == 0:
		var idx := (_frames - 30) / step
		if idx > 0:
			_save(idx - 1)
		if idx < _shots.size():
			_aim(_shots[idx])
		else:
			DirAccess.remove_absolute(ProjectSettings.globalize_path("user://ui_check.cfg"))
			print("端の半球の描画チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
			quit(0 if _failed == 0 else 1)
	return false


## 山の帯の三角形の重心から、面の内側(空間)へ 3 m の点は空中、外側へ 3 m の点は地中、と判定されるか。違った点の割合を返す。
func _mismatch(ts) -> Dictionary:
	var mesh: ArrayMesh = _shell.get_node("EndDomeMinus").mesh
	var arr := mesh.surface_get_arrays(0)
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var total := 0
	var wrong := 0
	var center := Vector3(-15000.0, 0.0, 0.0)
	for t in range(0, idx.size(), 3 * 5):
		var p := (v[idx[t]] + v[idx[t + 1]] + v[idx[t + 2]]) / 3.0
		var n := (v[idx[t + 1]] - v[idx[t]]).cross(v[idx[t + 2]] - v[idx[t]])
		if p.x > -15010.0 or n.length() < 1e-3:
			continue
		n = n.normalized() * (3.0 if n.dot(center - p) > 0.0 else -3.0)
		for q: Array in [[p + n, false], [p - n, true]]:
			total += 1
			var at: Vector3 = q[0]
			if (_physics.altitude_at(at) <= ts.ground_at(at)) != q[1]:
				wrong += 1
	return {"total": total, "wrong": wrong}


func _numbers() -> void:
	var ts = _shell.terrain
	if ts == null or not ts.domes.has(-1) or ts.domes[-1].mountain == null:
		print("陸の地形か南の山のデータが無い。数値の検査は飛ばす")
		return
	var m := _mismatch(ts)
	var rate: float = 100.0 * m["wrong"] / m["total"]
	print("  面の前後 3 m の空中・地中の判定: %d 点のうち違い %d 点(%.2f%%)" % [m["total"], m["wrong"], rate])
	_expect("描画の面と衝突が一致する(違いが 1%% 以内)", rate < 1.0, "%.2f%%" % rate)
	var lowest := 0.0
	var highest_near_rim := 0.0
	for angle in 360:
		for dx in range(0, 2900, 50):
			lowest = minf(lowest, ts.ground_altitude(float(angle), -15000.0 - dx))
			if dx <= 100:
				highest_near_rim = maxf(highest_near_rim, ts.ground_altitude(float(angle), -15000.0 - dx))
	print("  南の半球の一番低い地面: %.0f m(床より下の谷)、陸の端の近くの一番高い地面: %.0f m" % [lowest, highest_near_rim])
	# F-16 が、陸の端を越えて半球の斜面へ向かうと墜落する
	var f = Flight.new(_physics)
	f.terrain = ts
	f.pos = _physics.surface_position(120.0, -14000.0, 800.0)
	f.vel = Vector3(-150.0, 0.0, 0.0)
	f.basis = Basis.IDENTITY
	f.aero_enabled = false
	f.thrust_enabled = false
	var steps := 0
	while not f.crashed and steps < 4000:
		f.step(0.02)
		steps += 1
	_expect("陸の端を越えて飛び、半球の斜面で墜落する(x = %.0f m)" % f.pos.x, f.crashed and f.crash_reason == "end_wall" and f.pos.x < -15000.0, "reason=%s x=%.0f" % [f.crash_reason, f.pos.x])
	# メニューの「端の山を表示」
	var d1 := -17000.0                                       # 陸の端の高さが残らない深さ
	var bump: float = 0.0
	for angle in 360:
		bump = maxf(bump, absf(ts.ground_altitude(float(angle), d1) - _physics.floor_altitude(d1)))
	_expect("ON: 山の凹凸がある", bump > 30.0, "%.1f" % bump)
	var t0 := Time.get_ticks_msec()
	_ui.set_end_mountain(false)
	var off_ms := Time.get_ticks_msec() - t0
	bump = 0.0
	for angle in 360:
		bump = maxf(bump, absf(ts.ground_altitude(float(angle), d1) - _physics.floor_altitude(d1)))
	_expect("OFF: 凹凸の無い球面", bump < 1.0, "%.1f" % bump)
	_ui.set_end_mountain(true)
	print("  山の表示の切り替え: %d ms" % off_ms)


func _aim(s: Array) -> void:
	_ui.set_end_mountain(s[7])
	var pos = _physics.surface_position(s[1], s[2], s[3])
	_camera.global_position = pos
	_camera.look_at(_physics.surface_position(s[4], s[5], s[6]), _physics.up_at(pos))
	_camera.current = true


func _save(idx: int) -> void:
	var image: Image = root.get_texture().get_image()
	var path := "user://end_mountain_%s.png" % _shots[idx][0]
	image.save_png(path)
	print("  保存: %s  fps %d、描画 %d 三角形" % [ProjectSettings.globalize_path(path), Engine.get_frames_per_second(), Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)])
