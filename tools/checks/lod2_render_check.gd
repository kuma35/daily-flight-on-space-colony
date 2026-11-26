extends SceneTree
## JP: 倉敷の LOD2 の建物(user://terrain/kurashiki/lod2/)を、飛行の場面で実際に描いて PNG に保存する。目で確かめる用。
##
##   DISPLAY=:0 godot4 --path . --script res://tools/checks/lod2_render_check.gd --resolution 1000x600
##
## 建物ごとに、斜め上から 1 枚(詳細版)。最後に、1 棟だけ「建物の詳細(LOD2)」を OFF(箱)にした 1 枚。
## 保存先: user://lod2_render_<番号>.png。データが無いときは何もしない。利用者の ui.cfg・dev.cfg は触らない。

const Buildings = preload("res://scripts/terrain_buildings.gd")
const Lod2 = preload("res://scripts/terrain_lod2.gd")
const DEV_CFG := "user://dev_lod2_check.cfg"

var _table
var _lod2
var _shots: Array = []          # [ラベル, 建物の添字, 詳細 ON か]
var _index := 0
var _frames := 0
var _scene: Node
var _cam: Camera3D
var _physics: Node
var _dist_scale := 1.0


func _initialize() -> void:
	root.get_node("UiState").start_mode = 0                      # 利用者の ui.cfg の「出発」(滑走路)に依らない(空中の出発で検査する)
	if not FileAccess.file_exists("user://terrain/kurashiki/lod2/lod2.json"):
		print("LOD2 のデータが無いので、飛ばす")
		quit()
		return
	root.get_node("UiState").cfg_path = "user://ui_check.cfg"
	_physics = root.get_node("ColonyPhysics")
	_table = Buildings.new()
	_table.load("user://terrain/kurashiki")
	_lod2 = Lod2.new()
	_lod2.load("user://terrain/kurashiki/lod2", _table)
	var night_only := OS.get_environment("LOD2_NIGHT_ONLY") != ""      # 夜の 2 枚だけ撮る(発光の調整用)
	var only := OS.get_environment("LOD2_ONLY")                          # 名前に、この文字列を含む建物だけ撮る(地形の確認用。例: 阿智神社)
	_dist_scale = float(OS.get_environment("LOD2_DIST_SCALE")) if OS.get_environment("LOD2_DIST_SCALE") != "" else 1.0
	for i in _lod2.count():
		if not night_only and (only == "" or only in _lod2.buildings[i].name):
			_shots.append([_lod2.buildings[i].name, i, true])
	for i in _lod2.count():
		if _lod2.buildings[i].name == "倉敷市立美術館" and not night_only and only == "":
			_shots.append(["倉敷市立美術館(箱に戻した)", i, false])
	# 夜(発光の色が、箱とそろっているかを見る。隣の箱も写る)。時刻は 0 時に固定して撮る
	for i in _lod2.count():
		if _lod2.buildings[i].name in ["天満屋倉敷店", "倉敷市立美術館"] and only == "":
			_shots.append(["%s(夜)" % _lod2.buildings[i].name, i, true, true])
	# 開始位置は、最初の建物の手前(あとで動かす自機は、画面に入らない)
	var b: Dictionary = _lod2.buildings[0]
	var o: int = int(b.row) * _table.STRIDE
	var cfg := ConfigFile.new()
	cfg.set_value("f16_start", "angle_deg", _table.data[o + 1])
	cfg.set_value("f16_start", "axial_m", _table.data[o] - 600.0)
	cfg.set_value("f16_start", "altitude_m", _table.data[o + 2] + 300.0)
	cfg.set_value("f16_start", "heading", 1)
	cfg.save(DEV_CFG)
	_scene = load("res://scenes/f16.tscn").instantiate()
	_scene.dev_cfg_path = DEV_CFG
	root.add_child(_scene)
	_cam = Camera3D.new()
	_cam.far = 20000.0
	_cam.fov = 60.0
	root.add_child(_cam)


func _physics_process(_delta: float) -> bool:
	if _index >= _shots.size():
		return false
	_frames += 1
	if _frames == 5:
		_aim()
	elif _frames == _shot_frame():
		var image: Image = root.get_texture().get_image()
		var path := "user://lod2_render_%d.png" % _index
		image.save_png(path)
		print("保存(%s): %s" % [_shots[_index][0], ProjectSettings.globalize_path(path)])
		_index += 1
		_frames = 4
		if _index >= _shots.size():
			_finish()
	return false


## 撮るフレーム。夜は、照明が夜になりきるまで待つ(時刻を変えた直後は、昼夜の途中の明るさ)。
func _shot_frame() -> int:
	var s: Array = _shots[_index]
	return 90 if s.size() > 3 and s[3] else 25


func _aim() -> void:
	var s: Array = _shots[_index]
	root.get_node("UiState").set_building_detail(s[2])
	if s.size() > 3 and s[3]:
		root.get_node("TimeState").set_hour(0.0)
		root.get_node("TimeState").time_scale = 0.0
	var b: Dictionary = _lod2.buildings[s[1]]
	var o: int = int(b.row) * _table.STRIDE
	var tf: Transform3D = _physics.surface_transform(_table.data[o + 1], _table.data[o], _table.data[o + 2])
	var big := maxf(_table.data[o + 3], _table.data[o + 4])
	var h: float = _table.data[o + 5]
	var dist := (big * 1.5 + 40.0) * _dist_scale
	var target: Vector3 = tf.origin + tf.basis.y * (h * 0.4)
	var along: Vector3 = -tf.basis.z
	_cam.global_position = target + tf.basis.y * (h + dist * 0.5) + tf.basis.x * (dist * 0.5) - along * (dist * 0.8)
	_cam.look_at(target, tf.basis.y)
	_cam.current = true


func _finish() -> void:
	DirAccess.remove_absolute(ProjectSettings.globalize_path(DEV_CFG))
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://ui_check.cfg"))
	quit()
