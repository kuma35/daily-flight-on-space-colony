extends SceneTree
## JP: 開発用の屋外の開始位置(`user://dev.cfg` の `[outdoor_start]`)と、登れない崖の検査(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/cliff_start_check.gd
##
## 倉敷の片のつなぎ目の崖(軸方向 −5000 m、角度 約 1°。低い側 約 98 m、高い側 約 206 m。30 m で約 108 m の段差)を使う。要:
## 利用者の地形(user://terrain/kurashiki)。無ければ飛ばす。専用の設定ファイル(user://dev_cliff_check.cfg)を使い、利用者の dev.cfg は触らない。
##  1. 設定から、ロボットの立つ位置・向き(heading 180° = −軸方向)が、書いたとおりになる(地面の高さの上、崖のほうを向く)
##  2. その位置から、前進を押し続けると、崖の手前で止まる(崖の上へ登らない)。高さが、崖の下の地面のまま
##  3. 後ろへ下がれる(止まっただけで、はまっていない)
## `class_name` は、`--script` では認識されないので、実行時に load する。

const CFG := "user://dev_cliff_check.cfg"

var _failed := 0
var _phase := 0
var _frames := 0
var _pframes := 0          # 物理のフレームの数(_physics_process)
var _scene: Node
var _router: Node
var _phys: Node
var _start_axial := 0.0
var _stop_axial := 0.0


func _expect(label: String, got, want) -> void:
	var ok: bool = got == want
	if not ok:
		_failed += 1
	print("%s %s%s" % ["OK " if ok else "NG ", label, "" if ok else "  (got %s, want %s)" % [str(got), str(want)]])


func _process(_delta: float) -> bool:
	_frames += 1
	_router = root.get_node("SceneRouter")
	_phys = root.get_node("ColonyPhysics")
	if _phase == 0:
		if not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path("user://terrain/kurashiki")):
			print("倉敷の地形のデータが無いので、飛ばす")
			quit()
			return true
		var f := FileAccess.open(CFG, FileAccess.WRITE)
		f.store_string("[outdoor_start]\nenabled=true\nangle_deg=1.05\naxial_m=-4980.0\nheading_deg=180.0\n")
		f.close()
		_router.dev_cfg_path = CFG
		_router._dev_start_loaded = false
		_scene = load("res://scenes/colony.tscn").instantiate()
		root.add_child(_scene)
		_phase = 1
		_frames = 0
	elif _phase == 1 and _frames > 5:
		_start()
	return false


func _start() -> void:
	print("[開発用の屋外の開始位置]")
	var d: Dictionary = _router.dev_outdoor_start()
	_expect("設定が読める(角度 1.05°、軸方向 −4980 m、向き 180°)", [d.get("angle_deg"), d.get("axial_m"), d.get("heading_deg")], [1.05, -4980.0, 180.0])
	var t: Transform3D = _router.dev_outdoor_robot_transform()
	_scene.spawn_robot(t)
	var player: CharacterBody3D = _scene.get_node("Player")
	_expect("ロボットが操縦の対象(ビークルに乗っていない)", _scene.riding, false)
	var pos := player.global_position
	_start_axial = pos.x
	var ground: float = _phys.ground_height_at(pos)
	_expect("ロボットは、地面の高さ(%.1f m)の上に立つ" % ground, absf(_phys.altitude_at(pos) - ground) < 0.2 and ground > 50.0, true)
	var forward := -player.global_transform.basis.z
	_expect("向き 180° = −軸方向(前方の X 成分が負)", forward.x < -0.99, true)
	var spin: Vector3 = _phys.spinward_at(pos)
	var t90: Transform3D = _router_transform_for_heading(90.0)
	_expect("向き 90° = スピンワード側", (-t90.basis.z).dot(spin) > 0.99, true)
	Input.action_press(&"move_forward")
	_phase = 2
	_pframes = 0


func _router_transform_for_heading(heading: float) -> Transform3D:
	var pos: Vector3 = _phys.surface_position(1.05, -4980.0)
	return _phys.surface_transform(1.05, -4980.0, _phys.ground_height_at(pos), -heading)


func _physics_process(_delta: float) -> bool:
	if _phase == 2:
		_pframes += 1
		if _pframes >= 600:                                           # 10 秒(4 m/s なら 40 m 進む。崖まで 20〜30 m)
			var player: Node3D = _scene.get_node("Player")
			Input.action_release(&"move_forward")
			_stop_axial = player.global_position.x
			var alt: float = _phys.altitude_at(player.global_position)
			var ground: float = _phys.ground_height_at(player.global_position)
			print("  10 秒後: 軸方向 %.1f m(出発 %.1f m)、高度 %.1f m、地面 %.1f m" % [_stop_axial, _start_axial, alt, ground])
			_expect("崖の手前で止まる(軸方向 −5025 m の崖の高い側へ入らない)", _stop_axial > -5026.0 and _stop_axial < -4990.0, true)
			_expect("崖の上(約 206 m)へ登っていない(高度 < 150 m)", alt < 150.0, true)
			Input.action_press(&"move_back")
			_phase = 3
			_pframes = 0
	elif _phase == 3:
		_pframes += 1
		if _pframes >= 180:
			Input.action_release(&"move_back")
			var player2: Node3D = _scene.get_node("Player")
			_expect("後ろへ下がれる(はまっていない。軸方向が +側へ戻る)", player2.global_position.x > _stop_axial + 3.0, true)
			DirAccess.remove_absolute(ProjectSettings.globalize_path(CFG))
			print("崖の開始位置チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
			quit(0 if _failed == 0 else 1)
			_phase = 4
	return false
