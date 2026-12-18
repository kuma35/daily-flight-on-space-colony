extends SceneTree
## JP: 自機の外観(舵面の対応表 rig.json・機体のフォルダ・追尾視点)を確かめる(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/aircraft_rig_check.gd
##
## **モデルのファイルは要らない**(リポジトリに入れないため)。検査の中で、箱で作った機体を .glb に書き出して使う。
## 確かめること:
##  1. 機体のフォルダが無い・名前が空・不正な名前のときは、自作のジェット機へ戻る(loaded = false)
##  2. フォルダのモデルと rig.json を読め、舵面が舵角の向きに回る(水平尾翼・エルロン・ラダー。TE 上げ・右、符号)
##  3. 部品が見つからない・rig.json が壊れていても落ちない(警告のみ)。rig.json が無いモデルは静止
##  4. 向き(yaw_deg)で、機首が -Z になる。選べる機体の一覧。UiState の保存と、不正な名前の拒否
##  4b. 型の違う rig.json・同じ部品の重複・モデルの置き場が無い(既定)ときの一覧・ui.cfg の不正な名前の拒否
##  5. F-16 の場面で、V で追尾視点(外観が出る・カメラが後方)、もう一度で一人称(外観が隠れる)。Y で HUD の表示・非表示

const Visual = preload("res://scripts/aircraft_visual.gd")
const BASE := "user://__rig_check"

var _failed := 0


func _process(_delta: float) -> bool:
	var ui = root.get_node("UiState")
	ui.cfg_path = "user://ui_check.cfg"                    # 利用者の保存(ui.cfg)を触らない
	var saved_dir: String = Visual.models_dir
	Visual.models_dir = BASE.path_join("models")
	_clean()
	_make_models()
	_test_fallback()
	_test_rig()
	_test_broken()
	_test_list_and_ui(ui)
	_test_robust(ui)
	await _test_scene(ui)
	Visual.models_dir = saved_dir
	_clean()
	print("機体の外観チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)
	return true


## 箱で作った機体(機首 +Z、左 = +X。glTF の標準の向き)を .glb で書き出す。
func _make_models() -> void:
	var model := Node3D.new()
	model.name = "Model"
	_box(model, "fuselage", Vector3(0.4, 0.4, 3.0), Vector3(0, 0, 0))
	_box(model, "stab_r", Vector3(0.5, 0.05, 0.4), Vector3(-0.45, 0, -1.3))     # 右(-X)の水平尾翼。前縁 = 原点、後縁 = -Z 側
	_box(model, "stab_l", Vector3(0.5, 0.05, 0.4), Vector3(0.45, 0, -1.3))
	_box(model, "ail_l", Vector3(0.5, 0.03, 0.2), Vector3(0.8, 0.0, -0.6))
	_box(model, "ail_r", Vector3(0.5, 0.03, 0.2), Vector3(-0.8, 0.0, -0.6))
	_box(model, "rudder", Vector3(0.03, 0.4, 0.3), Vector3(0, 0.5, -1.2))
	_box(model, "gear", Vector3(0.1, 0.3, 0.1), Vector3(0, -0.4, 0.3))
	_box(model, "wheel", Vector3(0.1, 0.2, 0.1), Vector3(0.3, -0.4, -0.2))             # 脚(rig.json の gear。脚を出したときだけ見える)
	_box(model, "gear_door", Vector3(0.2, 0.02, 0.4), Vector3(-0.3, -0.25, -0.2))
	_box(model, "hatch", Vector3(0.2, 0.02, 0.4), Vector3(0.3, -0.25, 0.4))            # 脚庫の扉(rig.json の source = gear_up で、脚を上げると閉じる)
	_write(model, "test")
	_write(model, "norig")
	var f := FileAccess.open(Visual.model_dir("test").path_join("rig.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify({
		"yaw_deg": 180,
		"surfaces": [
			{"nodes": ["stab_r", "stab_l"], "pivot": "node_origin", "axis": [1, 0, 0], "source": "dh", "gain": -1.0, "max_deg": 30},
			{"nodes": ["ail_l"], "pivot": [0.8, 0.0, -0.5], "axis": [1, 0, 0], "source": "da", "gain": 1.0, "also": [{"source": "flap", "gain": -1.0}, 5]},
			{"nodes": ["ail_r"], "pivot": [-0.8, 0.0, -0.5], "axis": [1, 0, 0], "source": "da", "gain": -1.0},
			{"nodes": ["rudder"], "pivot": [0, 0.5, -1.05], "axis": [0, 1, 0], "source": "dr", "gain": -1.0},
			{"nodes": ["no_such_part"], "axis": [1, 0, 0], "source": "lef"},
			{"nodes": ["hatch"], "pivot": [0.3, -0.25, 0.4], "axis": [0, 0, 1], "source": "gear_up", "gain": -90.0},
		],
		"patches": [
			{"name": "fill", "y": -0.3, "polygon": [[0, 0], [1, 0], [1, 1], [0.5, 0.4], [0, 1]], "material_from": "gear_door", "uv": [0.4, 0.9], "color": [0.5, 0.5, 0.5, 1]},
			{"name": "bad", "polygon": [[0, 0], [1, 0]]},
			{"name": "ramp", "strip": [[[0, 0, 0], [1, 0, 0], [2, 0.1, 0]], [[0, 0, 1], [1, 0.2, 1], [2, 0.1, 1]]], "material_from": "gear_door"},
			{"name": "bad_strip", "strip": [[[0, 0, 0], [1, 0, 0]], [[0, 0, 1]]]},
		],
		"hide": ["gear", "no_such_gear"],
		"gear": ["wheel", "gear_door", "no_such_wheel", "gear"],
	}))
	f.close()
	model.free()


func _box(parent: Node3D, node_name: String, size: Vector3, pos: Vector3) -> void:
	var m := MeshInstance3D.new()
	m.name = node_name
	var bm := BoxMesh.new()
	bm.size = size
	m.mesh = bm
	m.position = pos
	parent.add_child(m)
	m.owner = parent


func _write(model: Node3D, folder: String) -> void:
	var dir := BASE.path_join("models").path_join(folder)
	DirAccess.make_dir_recursive_absolute(dir)
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	var err := doc.append_from_scene(model, st)
	if err == OK:
		err = doc.write_to_filesystem(st, dir.path_join("model.glb"))
	_expect("検査用の機体を書き出せる(%s)" % folder, err, OK)


func _clean() -> void:
	_rm(BASE)


func _rm(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for d in DirAccess.get_directories_at(path):
		_rm(path.path_join(d))
	for f in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(f))
	DirAccess.remove_absolute(path)


func _test_fallback() -> void:
	print("\n[フォルダが無い・名前が空・不正]")
	for n in ["", "no_such_folder", "../test", "a/b", ".hidden", "x:y"]:
		var made: Dictionary = Visual.create_rigged(n)
		_expect("名前 '%s' は自作のジェット機" % n, made["loaded"], false)
		_expect("名前 '%s': 舵面の操作盤は無い" % n, made["rig"], null)
		var gear: Array = made["gear"]
		_expect("名前 '%s': 脚(Gear)が 1 つあり、最初は隠れている(空港 段階 2)" % n, gear.size() == 1 and not (gear[0] as Node3D).visible and (gear[0] as Node3D).get_child_count() > 0, true)
		var plain: Node3D = Visual.builtin_jet()
		_expect("名前 '%s': 脚を足しても、機体の位置・大きさは、脚なしと同じ(隠した脚を含めて中心を決めると 0.6 m ずれる)" % n, absf((made["node"] as Node3D).get_child(0).position.y - plain.get_child(0).position.y) < 1e-4 and absf((made["node"] as Node3D).get_child(0).scale.x - plain.get_child(0).scale.x) < 1e-6, true)
		plain.free()
		_expect("名前 '%s': 脚は、機体の下に、3 つ以上の部品がある" % n, (gear[0] as Node3D).get_child_count() >= 3 and (gear[0] as Node3D).get_parent() == (made["node"] as Node3D).get_child(0), true)
		(made["node"] as Node).free()


func _model_of(made: Dictionary) -> Node3D:
	return (made["node"] as Node3D).get_child(0) as Node3D


func _find(root_node: Node, n: String) -> Node3D:
	return root_node.find_child(n, true, false) as Node3D


func _test_rig() -> void:
	print("\n[舵面の回転]")
	var made: Dictionary = Visual.create_rigged("test")
	_expect("フォルダのモデルを読めた", made["loaded"], true)
	var rig = made["rig"]
	_expect("rig がある", rig != null, true)
	var model := _model_of(made)
	# 向き: モデルの +Z(機首)が、ゲームの約束(-Z)になる
	var nose: Vector3 = model.basis * Vector3(0, 0, 1)
	_expect("yaw_deg 180: 機首(+Z)が -Z を向く", nose.z < -0.99, true)
	_expect("全長が 15.06 m に合う", absf(_length(made["node"]) - Visual.TARGET_LENGTH) < 0.1, true)
	var gear := _find(model, "gear")
	_expect("hide: 脚が隠れる", gear.visible, false)
	var wheel := _find(model, "wheel")
	var door := _find(model, "gear_door")
	_expect("gear: 脚(車輪・扉)は、最初は隠れている", not wheel.visible and not door.visible, true)
	_expect("gear: made[gear] に 3 つ(見つからない 1 つは警告で無視。hide にもある 1 つは gear として扱う)", (made["gear"] as Array).size(), 3)
	_expect("hide と gear の重複は警告に出る", Array(rig.warnings).filter(func(w): return w.contains("hide にもある")).size(), 1)
	_expect("also の壊れた要素は警告に出る", Array(rig.warnings).filter(func(w): return w.contains("also の指定が壊れている")).size(), 1)
	# patches: 脚を上げたときだけ見える板(脚庫のくぼみを埋める)。壊れた 1 枚は、警告して無視
	_expect("patches: 板は 2 枚(平ら 1 + 帯 1。壊れた 2 枚は無視)", rig.gear_up_nodes.size(), 2)
	_expect("patches: 壊れた指定は警告に出る", Array(rig.warnings).filter(func(w): return w.contains("polygon が 3 点以上")).size(), 1)
	var fill: MeshInstance3D = rig.gear_up_nodes[0]
	_expect("patches: 最初(脚が上がった姿)は見える", fill.visible, true)
	_expect("patches: 凹んだ輪郭を、三角形にできる(5 点 → 3 枚)", (fill.mesh as ArrayMesh).surface_get_arrays(0)[Mesh.ARRAY_INDEX].size(), 9)
	_expect("patches: 材質を借りて、両面を描く", fill.mesh.surface_get_material(0) is BaseMaterial3D and (fill.mesh.surface_get_material(0) as BaseMaterial3D).cull_mode == BaseMaterial3D.CULL_DISABLED, true)
	rig.set_gear(true)
	var ramp: MeshInstance3D = rig.gear_up_nodes[1]
	_expect("patches: strip は、3 点 × 2 本 = 四角 2 つ = 三角 4 枚", (ramp.mesh as ArrayMesh).surface_get_arrays(0)[Mesh.ARRAY_INDEX].size(), 12)
	_expect("patches: strip の法線は下向き", ((ramp.mesh as ArrayMesh).surface_get_arrays(0)[Mesh.ARRAY_NORMAL] as PackedVector3Array)[1].y <= 0.0, true)
	_expect("patches: set_gear(true) で隠れる", fill.visible, false)
	_expect("set_gear(true): 脚が見える", wheel.visible and door.visible, true)
	_expect("set_gear(true): hide にも書いた部品は、gear として見える(重複は警告して、gear を優先)", gear.visible, true)
	rig.set_gear(false)
	_expect("set_gear(false): また隠れる", not wheel.visible and not door.visible and not gear.visible, true)
	_expect("patches: set_gear(false) でまた見える", fill.visible, true)
	_expect("舵面は 5 つ(見つからない 1 つは無視)", rig.surfaces.size(), 5)
	_expect("見つからない部品は警告に出る(舵面・hide・gear)", rig.warnings.size() >= 3, true)
	# 水平尾翼: dh = -25(引く)で TE 上げ(後縁 = -Z 側が +Y へ)。gain -1 なので回転 +25°
	rig.apply({"gear_up": 0.0})
	var hatch: Node3D = _find(model, "hatch").get_parent()
	_expect("gear_up = 0(脚を出す): 扉は元の向き", hatch.basis.is_equal_approx(Basis.IDENTITY), true)
	rig.apply({"gear_up": 1.0})
	_expect("gear_up = 1(脚を上げる): 扉が Z 軸まわりに -90° 回る", (hatch.basis * Vector3(1, 0, 0)).is_equal_approx(Vector3(0, -1, 0)), true)
	rig.apply({"dh": -25.0})
	var stab: Node3D = _find(model, "stab_r").get_parent()
	var te_up: Vector3 = stab.basis * Vector3(0, 0, -1)
	_expect("dh = -25(引く): 水平尾翼の後縁が上がる", te_up.y > 0.4, true)
	_expect("dh = -25: 回転は約 25°", absf(rad_to_deg(asin(te_up.y)) - 25.0) < 0.5, true)
	rig.apply({"dh": -90.0})
	te_up = stab.basis * Vector3(0, 0, -1)
	_expect("max_deg 30: 範囲に収まる", absf(rad_to_deg(asin(te_up.y)) - 30.0) < 0.5, true)
	_expect("左右の水平尾翼は同じ向き", _find(model, "stab_l").get_parent().basis.is_equal_approx(stab.basis), true)
	# エルロン: da < 0 = 右ロール → 右が TE 上げ、左が TE 下げ
	rig.apply({"da": -20.0})
	var ail_r: Node3D = _find(model, "ail_r").get_parent()
	var ail_l: Node3D = _find(model, "ail_l").get_parent()
	_expect("右ロール(da = -20): 右エルロンの後縁が上がる", (ail_r.basis * Vector3(0, 0, -1)).y > 0.3, true)
	_expect("右ロール(da = -20): 左エルロンの後縁が下がる", (ail_l.basis * Vector3(0, 0, -1)).y < -0.3, true)
	# ラダー: dr < 0 = 右ペダル → 後縁が右(-X)へ
	rig.apply({"dr": -25.0})
	var rud: Node3D = _find(model, "rudder").get_parent()
	_expect("右ペダル(dr = -25): ラダーの後縁が右(-X)へ", (rud.basis * Vector3(0, 0, -1)).x < -0.3, true)
	# also: 同じ部品に flap を足す(フラッペロン。左エルロン ail_l は、da gain +1 に、flap gain −1)。da = 0 で flap = 15 → 回転 −15°(後縁が下がる)
	rig.apply({"da": 0.0, "flap": 15.0})
	_expect("also: flap = 15 で、左エルロンの後縁が下がる(約 15°)", absf(rad_to_deg(asin(-(ail_l.basis * Vector3(0, 0, -1)).y)) - 15.0) < 0.5, true)
	rig.apply({"da": -10.0, "flap": 15.0})
	_expect("also: da と flap は足し算(−10 − 15 = −25° → 後縁が約 25° 下がる)", absf(rad_to_deg(asin(-(ail_l.basis * Vector3(0, 0, -1)).y)) - 25.0) < 0.5, true)
	rig.apply({"dh": 0.0, "da": 0.0, "dr": 0.0, "flap": 0.0})
	_expect("0 に戻すと、元の姿勢", stab.basis.is_equal_approx(Basis.IDENTITY) and rud.basis.is_equal_approx(Basis.IDENTITY), true)
	_expect("値が無いキーは無視(落ちない)", (func() -> bool:
		rig.apply({"unknown": 1.0})
		return true).call(), true)
	(made["node"] as Node).free()


func _length(holder: Node3D) -> float:
	var box := Visual._bounds(holder, Transform3D.IDENTITY)
	return box.size.z


func _test_broken() -> void:
	print("\n[壊れた rig.json・rig.json 無し]")
	var made: Dictionary = Visual.create_rigged("norig")
	_expect("rig.json が無くても、モデルは出る", made["loaded"], true)
	_expect("rig.json が無い: 舵面は動かない(rig = null)", made["rig"], null)
	(made["node"] as Node).free()
	var f := FileAccess.open(Visual.model_dir("norig").path_join("rig.json"), FileAccess.WRITE)
	f.store_string("{ これは JSON ではない")
	f.close()
	made = Visual.create_rigged("norig")
	_expect("壊れた rig.json でも、モデルは出る(落ちない)", made["loaded"], true)
	_expect("壊れた rig.json: rig = null", made["rig"], null)
	(made["node"] as Node).free()
	f = FileAccess.open(Visual.model_dir("norig").path_join("rig.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify({"surfaces": [{"nodes": "stab_r"}, {"nodes": ["stab_r"], "axis": [0, 0, 0]}, 5]}))
	f.close()
	made = Visual.create_rigged("norig")
	_expect("指定が壊れた舵面は無視される", made["rig"] != null and made["rig"].surfaces.size() == 0, true)
	(made["node"] as Node).free()


func _test_list_and_ui(ui) -> void:
	print("\n[機体の一覧と UiState]")
	var names := Visual.list_models()
	_expect("一覧に test と norig がある(名前順)", names, PackedStringArray(["norig", "test"]))
	ui.set_aircraft_visual("test")
	_expect("UiState に機体の名前を保存できる", ui.aircraft_visual, "test")
	var cfg := ConfigFile.new()
	_expect("ui_check.cfg に書かれた", cfg.load("user://ui_check.cfg") == OK and str(cfg.get_value("ui", "aircraft_visual", "")) == "test", true)
	ui.set_aircraft_visual("../etc")
	_expect("不正な名前は空(自作)になる", ui.aircraft_visual, "")
	ui.set_aircraft_visual("")


func _test_robust(ui) -> void:
	print("\n[型の違う rig.json・重複・置き場が無い・不正な保存値]")
	var rig_path := Visual.model_dir("norig").path_join("rig.json")
	var f := FileAccess.open(rig_path, FileAccess.WRITE)
	f.store_string(JSON.stringify({
		"yaw_deg": [1],
		"surfaces": [
			{"nodes": ["stab_r"], "axis": [1, 0, 0], "max_deg": {}, "gain": "x", "pivot": [{}, 0, 0]},
			{"nodes": ["stab_r"], "axis": [[1], 0, 0]},
			{"nodes": ["ail_l"], "axis": [1, 0, 0], "source": "da"},
			{"nodes": ["ail_l"], "axis": [1, 0, 0], "source": "dh"},
		],
		"hide": [5],
	}))
	f.close()
	var made: Dictionary = Visual.create_rigged("norig")
	_expect("型の違う rig.json でも、落ちずにモデルが出る", made["loaded"], true)
	var rig = made["rig"]
	_expect("型の違う値は、既定値にして続く(舵面が作られる)", rig != null and rig.surfaces.size() >= 1, true)
	_expect("同じ部品を 2 つの舵面に書くと、後のものは警告して無視", rig.warnings.size() >= 1, true)
	var n_ail := 0
	for s in rig.surfaces:
		if s.pivot.name == "Pivot_ail_l":
			n_ail += 1
	_expect("同じ部品(ail_l)の舵面は 1 つだけ", n_ail, 1)
	rig.apply({"dh": 5.0, "da": 5.0})                      # 型が違っても落ちない
	(made["node"] as Node).free()
	DirAccess.remove_absolute(rig_path)
	# 置き場が無いときの一覧(既定の状態。エラーを出さない)
	var saved: String = Visual.models_dir
	Visual.models_dir = BASE.path_join("no_such_models_dir")
	_expect("モデルの置き場が無いときは、空の一覧", Visual.list_models().size(), 0)
	Visual.models_dir = saved
	# ui.cfg の不正な名前は、読み込み時に空へ丸める
	var cfg := ConfigFile.new()
	cfg.set_value("ui", "aircraft_visual", "../etc")
	cfg.save("user://ui_check.cfg")
	ui._ready()
	_expect("ui.cfg の不正な機体名は空に丸める", ui.aircraft_visual, "")
	cfg.set_value("ui", "aircraft_visual", "test")
	cfg.save("user://ui_check.cfg")
	ui._ready()
	_expect("ui.cfg の正しい機体名は読める", ui.aircraft_visual, "test")
	cfg.set_value("ui", "aircraft_visual", "")
	cfg.save("user://ui_check.cfg")
	ui._ready()
	_expect("ui.cfg に空(自作)が保存されていれば、空のまま(既定に戻らない)", ui.aircraft_visual, "")
	cfg.erase_section_key("ui", "aircraft_visual")
	cfg.save("user://ui_check.cfg")
	ui._ready()
	_expect("ui.cfg に項目が無ければ、既定(DEFAULT_AIRCRAFT_VISUAL)", ui.aircraft_visual, ui.DEFAULT_AIRCRAFT_VISUAL)
	var made_default: Dictionary = Visual.create_rigged(ui.aircraft_visual)
	_expect("既定の名前のフォルダが無い環境では、自作のジェット機(落ちない)", made_default["loaded"], false)
	(made_default["node"] as Node).free()
	ui.set_aircraft_visual("")


func _test_scene(ui) -> void:
	print("\n[F-16 の場面: 追尾視点・HUD の切り替え]")
	ui.set_aircraft_visual("test")
	var scene: Node3D = load("res://scenes/f16.tscn").instantiate()
	scene.use_dev_cfg = false
	scene.get_node("ColonyShell").terrain_dir = "user://terrain/__none__"
	root.add_child(scene)
	_expect("起動時は一人称", scene.third_person, false)
	_expect("一人称のうちは、外観のモデルを読まない(場面に入るたびに止まらない)", scene._own_visual, null)
	for k in 30:
		scene._physics_process(1.0 / 60.0)
	scene._process(1.0 / 60.0)
	_press(scene, &"toggle_view")
	_expect("V で追尾視点になる", scene.third_person, true)
	_expect("追尾視点にすると、外観を読んで見える", scene._own_visual != null and scene._own_visual.visible, true)
	_expect("外観はフォルダのモデル(舵面あり)", scene._own_rig != null, true)
	scene._process(1.0 / 60.0)
	var to_cam: Vector3 = scene.camera.global_position - scene.flight.pos
	var back: Vector3 = scene.flight.basis.z                          # 機体の後ろ(+z)
	_expect("カメラが機体の後方にある", to_cam.normalized().dot(back) > 0.9, true)
	# JP: カメラと外観は、直前と現在の物理ステップの間を補う(150 m/s で 1 ステップ 2.5 m)ので、flight.pos とは最大でその分ずれる
	_expect("カメラまでの距離は約 26 m(補間のずれ 3 m 以内)", absf(to_cam.length() - sqrt(26.0 * 26.0 + 5.0 * 5.0)) < 3.0, true)
	_expect("外観が機体の位置にある(補間のずれ 3 m 以内)", (scene._own_visual.global_position - scene.flight.pos).length() < 3.0, true)
	_expect("外観とカメラの相対位置は、補間に依らず一定", absf((scene.camera.global_position - scene._own_visual.global_position).length() - sqrt(26.0 * 26.0 + 5.0 * 5.0)) < 0.01, true)
	_expect("カメラの向きは機体と同じ(HUD が合う。補間のずれ 3° 以内)", scene.camera.global_basis.get_rotation_quaternion().angle_to(scene.flight.basis.get_rotation_quaternion()) < deg_to_rad(3.0), true)
	# 操縦桿を引くと、水平尾翼が動く
	scene.flight.pitch = 1.0
	scene._process(1.0 / 60.0)
	var stab: Node3D = scene._own_visual.find_child("stab_r", true, false).get_parent()
	_expect("引くと、水平尾翼が回る", not stab.basis.is_equal_approx(Basis.IDENTITY), true)
	scene.flight.pitch = 0.0
	_press(scene, &"toggle_hud")
	_expect("Y で HUD が消える", scene.hud_layer.visible, false)
	_press(scene, &"toggle_hud")
	_expect("もう一度で HUD が出る", scene.hud_layer.visible, true)
	_press(scene, &"toggle_view")
	_expect("もう一度 V で一人称に戻る", scene.third_person, false)
	_expect("外観が隠れる", scene._own_visual.visible, false)
	_press(scene, &"toggle_view")                          # 追尾視点へ(以下は追尾視点のとき)
	# メニューの選択肢(F-16 の場面)
	var menu = scene.get_node("MenuUI")
	current_scene = scene                                  # メニューは、現在の場面(F-16)に toggle_third_person があるときだけ、この行を出す
	menu._show_panel(1)                                    # 機体の枠(F2)。F-16 の場面なので F-16 の項目が出る
	_expect("機体の枠に「自機の外観」が出る", menu.aircraft_row.is_visible_in_tree(), true)
	_expect("選択肢は 自作 + 2 機(norig・test)", menu.aircraft_option.item_count, 3)
	_expect("選んでいる機体(test)が選ばれている", str(menu.aircraft_option.get_item_metadata(menu.aircraft_option.selected)), "test")
	menu._on_aircraft_selected(1)                          # norig(名前順で 1 番目)
	_expect("メニューで選ぶと UiState が変わる", ui.aircraft_visual, "norig")
	menu._show_panel(-1)
	current_scene = null
	_expect("追尾視点のあいだは、すぐ作り直す", scene._own_visual_name, "norig")
	_expect("rig.json の無いモデルは、舵面なし", scene._own_rig, null)
	# 一人称のあいだに選んだ機体は、追尾視点にしたときに反映される
	_press(scene, &"toggle_view")
	ui.set_aircraft_visual("test")
	_expect("一人称のあいだは、読み込まない(名前は変わらない)", scene._own_visual_name, "norig")
	_press(scene, &"toggle_view")
	_expect("追尾視点にすると、選んだ機体になる", scene._own_visual_name, "test" if scene._own_rig != null else "")
	ui.set_aircraft_visual("")
	_expect("空 = 自作のジェット機", scene._own_visual_name, "")
	scene.queue_free()
	await process_frame


func _press(scene: Node, action: StringName) -> void:
	var ev := InputEventAction.new()
	ev.action = action
	ev.pressed = true
	scene._unhandled_input(ev)


func _expect(label: String, actual: Variant, expected: Variant) -> void:
	if actual != expected:
		_failed += 1
		print("  NG %s  (実際 %s / 期待 %s)" % [label, actual, expected])
	else:
		print("  OK %s" % label)
