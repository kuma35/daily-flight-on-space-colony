extends SceneTree
## JP: エンドの山(`end_mountain.gd`。`user://endcap/south/` のデータ)の検査と描画の確認。
## 画面のあるセッションで実行する(headless は描画できない):
##
##   DISPLAY=:0 godot4 --path . --script res://tools/checks/end_mountain_render_check.gd --resolution 1280x720
##
## 数値(データ・メッシュ・高度)を確かめたあと、南の端を見る絵を `user://end_mountain_*.png` に保存する。
## データが無ければ、何もせず OK(エンドは今までの平らな壁のまま)。

const EndMountainScript = preload("res://scripts/end_mountain.gd")
const Flight = preload("res://scripts/f16_flight.gd")

var _failed := 0
var _frames := 0
var _camera: Camera3D
var _physics
var _shell
var _shots := [
	["south_from_sector2", 120.0, -9000.0, 600.0, 120.0, -15000.0, 1200.0],
	["south_from_sector0", 0.0, -10500.0, 800.0, 0.0, -15000.0, 1200.0],
	["south_wide_from_axis", 120.0, -6000.0, 2500.0, 120.0, -15000.0, 1000.0],
	["south_top_from_axis", 120.0, -9000.0, 2900.0, 120.0, -15000.0, 100.0],
]


func _expect(label: String, ok: bool, detail := "") -> void:
	if not ok:
		_failed += 1
	print("%s %s%s" % ["OK " if ok else "NG ", label, "" if ok else "  (%s)" % detail])


func _initialize() -> void:
	var ui0 = root.get_node("UiState")
	ui0.cfg_path = "user://ui_check.cfg"                     # 利用者の ui.cfg は書き換えない。読んだ値(利用者が山を OFF にしていても)は、検査では ON にする
	ui0.end_mountain = true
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
			print("エンドの山チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
			quit(0 if _failed == 0 else 1)
	return false


func _numbers() -> void:
	var em = _shell.end_mountains.get("south")
	if em == null:
		print("南のエンドの山のデータが無い(user://endcap/south)。数値の検査は飛ばす")
		return
	print("[エンドの山(南)]")
	_expect("meta の寸法と height.f32 が合う", em.heights.size() == em.n_phi * em.n_d)
	var mi: MeshInstance3D = _shell.get_node_or_null("EndMountainSouth")
	_expect("メッシュ(EndMountainSouth)がある", mi != null)
	if mi != null:
		var arr := mi.mesh.surface_get_arrays(0)
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var lo := INF
		var hi := -INF
		var rmin := INF
		for p in v:
			lo = minf(lo, p.x)
			hi = maxf(hi, p.x)
			rmin = minf(rmin, Vector2(p.y, p.z).length())
		print("  頂点 %d、三角形 %d、x %.0f〜%.0f、軸からの最短距離 %.0f m" % [v.size(), (arr[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3, lo, hi, rmin])
		_expect("南の端(x = −15000)から、内側へ向かう", absf(lo + 15000.0) < 0.5 and hi > -15000.0 + 2000.0)
		_expect("山頂の高度は、高さ H(2500 m)で、軸から約 500 m", absf(rmin - (3000.0 - em.meta["height_m"])) < 5.0)
	_expect("端の d = 0 の高度は、全方位で山頂(≒ H)", absf(em.altitude_at(10.0, 0.0) - em.meta["height_m"]) < 5.0 and absf(em.altitude_at(200.0, 0.0) - em.meta["height_m"]) < 5.0)
	_expect("d の最大より遠くは 0", em.altitude_at(120.0, em.meta["d_max_m"] + 100.0) == 0.0)
	# 向き: face の陸(セクタ)の方位の面が、その陸の角度に来る。ρ = 麓の半径の半分の点(d = k·ρ)の高度で、θ ごとの違いを見る
	var face: Dictionary = em.meta["face"]
	var phi_face: float = float(face["sector"]) * 60.0
	var d_mid: float = em.k * em.meta["rho_f_mean_m"] * 0.5
	var theta_face: float = float(face["azimuth_deg"])
	_expect("φ = θ + phi0(φ0 = セクタ × 60° − 方位)", absf(fposmod(phi_face - theta_face - em.phi0_deg, 360.0)) < 1e-6 or absf(fposmod(phi_face - theta_face - em.phi0_deg, 360.0) - 360.0) < 1e-6)
	# 衝突・歩行の地面(`terrain_set.gd` の ground_altitude / surface_altitude)に、山が入っている
	var ts = _shell.terrain
	if ts == null:
		print("  陸の地形が無いので、衝突の検査は飛ばす")
	else:
		var d1: float = em.k * em.meta["rho_f_mean_m"] * 0.4
		var want: float = em.altitude_at(phi_face, d1)
		_expect("衝突の地面(ground_altitude)に山が入る(南の端から d = %.0f m で %.0f m)" % [d1, want], ts.ground_altitude(phi_face, -15000.0 + d1) >= want - 0.01 and want > 100.0, "ground %.1f" % ts.ground_altitude(phi_face, -15000.0 + d1))
		_expect("見える地面(surface_altitude)にも入る", ts.surface_altitude(phi_face, -15000.0 + d1) >= want - 0.01)
		var pos: Vector3 = _physics.surface_position(phi_face, -15000.0 + d1, want - 5.0)
		_expect("山の中の点は、ColonyPhysics の地面の高さより下", _physics.altitude_at(pos) < _physics.ground_height_at(pos))
		var pos2: Vector3 = _physics.surface_position(phi_face, -15000.0 + d1, want + 50.0)
		_expect("山の上 50 m の点は、地面の上", _physics.altitude_at(pos2) > _physics.ground_height_at(pos2))
		_expect("端から遠い(山の範囲の外)は、山の分が足されない", ts.mountain_altitude(phi_face, -15000.0 + em.meta["d_max_m"] + 500.0) == 0.0)
		# F-16 が、山の斜面へ向かって飛ぶと、地面(ground)で墜落する。山の無い所(端から遠い)では墜落しない
		var f = Flight.new(_physics)
		f.terrain = ts
		var start_d: float = 2000.0
		var a_start: float = ts.ground_altitude(phi_face, -15000.0 + start_d)
		f.pos = _physics.surface_position(phi_face, -15000.0 + start_d, a_start + 300.0)
		f.vel = Vector3(-120.0, 0.0, 0.0)
		f.basis = Basis.IDENTITY
		f.aero_enabled = false
		f.thrust_enabled = false
		var steps := 0
		while not f.crashed and steps < 4000:
			f.step(0.02)
			steps += 1
		var hit_angle: float = _physics.angle_deg_at(f.pos)
		_expect("山の斜面へ向かうと、地面(ground)で墜落する(%d 歩・x = %.0f m。端の壁ではない)" % [steps, f.pos.x], f.crashed and f.crash_reason == "ground" and f.pos.x > -14990.0, "reason=%s x=%.0f" % [f.crash_reason, f.pos.x])
		_expect("墜落した所は、山の範囲(高度 > 10 m)", ts.mountain_altitude(hit_angle, f.pos.x) > 10.0, "mountain %.1f" % ts.mountain_altitude(hit_angle, f.pos.x))
		# 山の範囲の建物は、自動で隠れる(記録・数には入らない。戻せない)
		var props = _shell.get_parent().get_node_or_null("ColonyProps")
		if props != null:
			var zh: int = props._zone_hidden.size()
			print("  山の範囲で自動に隠した建物: %d 棟(非表示の記録の数 %d)" % [zh, props.hidden_count()])
			_expect("山の範囲の建物は、非表示の数(ユーザーの記録)に入らない", props.hidden_count() == props._hidden.size() - zh)
			if zh > 0:
				var ci: int = props._zone_hidden.keys()[0]
				_expect("隠した建物は、表示に戻せない(toggle_hidden は変えない)", props.toggle_hidden(ci) == true and props.is_hidden(ci))
				props.set_building_hidden(ci, false)
				_expect("set_building_hidden(false) でも戻らない", props.is_hidden(ci))
		_toggle_check(em, ts, props_node_of())
	print("  face: セクタ %d に方位 %.0f° の面。d = %.0f m の高度: 面の向き %.0f m、反対側 %.0f m" % [face["sector"], theta_face, d_mid, em.altitude_at(phi_face, d_mid), em.altitude_at(phi_face + 180.0, d_mid)])


func props_node_of():
	return _shell.get_parent().get_node_or_null("ColonyProps")


## メニューの「端の山を表示」: OFF で、山を描かず・衝突せず、陸は原本の高さ、山の範囲の建物が出る。ON で、元に戻る。
func _toggle_check(em, ts, props) -> void:
	var ui = root.get_node("UiState")
	ui.cfg_path = "user://ui_check.cfg"                      # 利用者の ui.cfg は触らない
	var mi: MeshInstance3D = _shell.get_node("EndMountainSouth")
	var d1: float = em.k * em.meta["rho_f_mean_m"] * 0.4
	var phi: float = float(em.meta["face"]["sector"]) * 60.0
	var zone_n: int = props._zone_hidden.size() if props != null else 0
	var f0 = ts.fields[0]
	var merged_differs: bool = f0.heights != f0.heights_original
	ui.set_end_mountain(false)
	_expect("OFF: 山のメッシュが隠れる", not mi.visible)
	_expect("OFF: 山の高度は 0(衝突しない)", ts.mountain_altitude(phi, -15000.0 + d1) == 0.0 and ts.mountain_active == false)
	_expect("OFF: 山の範囲は無い", not ts.in_mountain_zone(phi, -15000.0 + d1))
	var all_orig := true
	for f in ts.fields:
		all_orig = all_orig and f.heights == f.heights_original
	_expect("OFF: 陸の高さは、原本に戻る", all_orig)
	if props != null:
		_expect("OFF: 山の範囲の建物が出る(自動で隠した建物 %d → 0)" % zone_n, props._zone_hidden.is_empty())
	ui.set_end_mountain(true)
	_expect("ON: 山のメッシュが出る", mi.visible and ts.mountain_active)
	_expect("ON: 山の高度が戻る", ts.mountain_altitude(phi, -15000.0 + d1) > 100.0)
	if props != null:
		_expect("ON: 山の範囲の建物が、また隠れる(%d 棟)" % zone_n, props._zone_hidden.size() == zone_n)
	_expect("ON: 陸の高さは、沈めた高さに戻る(原本と違う陸が少なくとも 1 つ)", merged_differs and f0.heights == f0.heights_merged)
	# ユーザーが自分で隠した建物が山の範囲にあっても、「全部戻す」で山の中に出ない(自動で隠し直す)
	if props != null and zone_n > 0:
		var HiddenScript = load("res://scripts/hidden_buildings.gd")
		var old_path: String = HiddenScript.path
		HiddenScript.path = "user://hidden_check.cfg"
		var ci: int = props._zone_hidden.keys()[0]
		ui.set_end_mountain(false)
		_expect("(前提)山 OFF で、範囲の建物が出ている", not props.is_hidden(ci))
		props.toggle_hidden(ci)                              # ユーザーが隠す
		ui.set_end_mountain(true)
		_expect("山 ON: ユーザーが隠した建物は、自動の印を付けず、隠れたまま", props.is_hidden(ci) and not props.is_zone_hidden(ci))
		props.show_all_hidden()
		_expect("「全部戻す」のあと、山の範囲の建物は、また自動で隠れる", props.is_hidden(ci) and props.is_zone_hidden(ci))
		_expect("自動で隠した建物は、非表示の数に入らない", props.hidden_count() == 0 or props.hidden_count() == props._hidden.size() - props._zone_hidden.size())
		HiddenScript.path = old_path
		DirAccess.remove_absolute(ProjectSettings.globalize_path("user://hidden_check.cfg"))
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://ui_check.cfg"))


func _aim(s: Array) -> void:
	var pos = _physics.surface_position(s[1], s[2], s[3])
	_camera.global_position = pos
	_camera.look_at(_physics.surface_position(s[4], s[5], s[6]), _physics.up_at(pos))
	_camera.current = true


func _save(idx: int) -> void:
	var image: Image = root.get_texture().get_image()
	var path := "user://end_mountain_%s.png" % _shots[idx][0]
	image.save_png(path)
	print("  保存: %s" % ProjectSettings.globalize_path(path))
