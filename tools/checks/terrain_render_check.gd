extends SceneTree
## JP: 地形(奥多摩の帯。user://terrain/okutama)を実際に描いて PNG に保存する。目で確かめる用。
##
##   DISPLAY=:0 godot4 --path . --script res://tools/checks/terrain_render_check.gd --resolution 1000x600
##
## 専用の user://dev_terrain_check.cfg に開始位置を書き(利用者の dev.cfg は触らない)、終わったら消す。
## 保存先: user://terrain_render_<番号>.png。地形のデータが無いときは何もしない。

const DEV_CFG := "user://dev_terrain_check.cfg"    # 利用者の dev.cfg は触らない専用のファイル
var SHOTS := [
	# [ラベル, 角度(度), 軸方向(m), 高度(m), 向き]
	["谷の入口を東へ", 105.0, -6000.0, 900.0, 1],
	["湖の上空(奥多摩の地形を軸の始め側へ 11 km ずらしたあとの位置)", 120.0, -12500.0, 1400.0, 1],
	["帯の端(壁)へ", 120.0, 11000.0, 900.0, 1],
	["地形の外(隣の陸。いまは倉敷の上)", 0.0, 0.0, 600.0, 1],
	["端の壁(+x 端を、軸の近くから正面に。緑・茶・灰の帯)", 120.0, 0.0, 2600.0, 1],
	["セクタの縁(+30°側)", 147.0, -2000.0, 300.0, 1],
	["セクタの縁(-30°側)", 93.0, -2000.0, 300.0, 1],
]

# JP: 撮るまでに待つフレーム数。読み込み中の画面(進捗バー)が出ているうちは撮れないので、環境変数 TERRAIN_FRAMES で延ばせる(既定 20)
var _shot_frame := 20
var _frames := 0
var _index := 0
var _scene: Node


func _initialize() -> void:
	root.get_node("UiState").start_mode = 0                      # 利用者の ui.cfg の「出発」(滑走路)に依らない(空中の出発で検査する)
	if OS.get_environment("TERRAIN_FRAMES") != "":
		_shot_frame = int(OS.get_environment("TERRAIN_FRAMES"))
	var any := false
	for n in ["okutama", "kurashiki", "toyohashi"]:
		any = any or FileAccess.file_exists("user://terrain/%s/meta.json" % n)
	if not any:
		print("地形のデータが無いので、飛ばす")
		quit()
		return
	# JP: 環境変数 TERRAIN_SHOTS(JSON の配列 [[ラベル, 角度, 軸方向, 高度, 向き], ...])があれば、その視点だけを撮る(場所を指定した確認用)
	var env_shots := OS.get_environment("TERRAIN_SHOTS")
	if env_shots != "":
		var parsed = JSON.parse_string(env_shots)
		if parsed is Array and not parsed.is_empty():
			SHOTS = parsed
			_start_shot()
			return
	_add_building_shot()
	# 倉敷(セクタ 0)・豊橋(セクタ 4)があれば、片ごとに視点を足す(軸方向 −10 km / 0 / +10 km が片の中心)
	for city in [["kurashiki", 0.0, "倉敷"], ["toyohashi", 240.0, "豊橋"]]:
		if FileAccess.file_exists("user://terrain/%s/meta.json" % city[0]):
			for ax in [-10000.0, 0.0, 10000.0]:
				SHOTS.append(["%s(軸方向 %d km)" % [city[2], int(ax / 1000.0)], city[1], ax - 1500.0, 500.0, 1])
			var bytes := FileAccess.get_file_as_bytes("user://terrain/%s/buildings.f32" % city[0])
			if bytes.size() >= 36 and bytes.size() % 36 == 0:
				var v := bytes.to_float32_array()
				var best := 0
				for i in v.size() / 9:
					if v[i * 9 + 5] > v[best * 9 + 5]:
						best = i
				var o := best * 9
				SHOTS.append(["%s(最も高い建物の手前)" % city[2], city[1] + v[o + 1], v[o] - 250.0, v[o + 2] + 100.0, 1])
	_start_shot()


## 建物のデータがあれば、いちばん高い建物の手前の上空からの視点を足す(建物の見た目の確認)。
func _add_building_shot() -> void:
	var bytes := FileAccess.get_file_as_bytes("user://terrain/okutama/buildings.f32")
	if bytes.size() == 0 or bytes.size() % 36 != 0:
		return
	var v := bytes.to_float32_array()
	var best := 0
	for i in v.size() / 9:
		if v[i * 9 + 5] > v[best * 9 + 5]:
			best = i
	var o := best * 9
	SHOTS.append(["建物(最も高い 1 棟の手前)", 120.0 + v[o + 1], v[o] - 250.0, v[o + 2] + 120.0, 1])
	SHOTS.append(["建物(真上から)", 120.0 + v[o + 1], v[o], v[o + 2] + 400.0, 1])


func _start_shot() -> void:
	var s: Array = SHOTS[_index]
	var cfg := ConfigFile.new()
	cfg.set_value("f16_start", "angle_deg", s[1])
	cfg.set_value("f16_start", "axial_m", s[2])
	cfg.set_value("f16_start", "altitude_m", s[3])
	cfg.set_value("f16_start", "heading", s[4])
	cfg.save(DEV_CFG)
	_scene = load("res://scenes/f16.tscn").instantiate()
	_scene.dev_cfg_path = DEV_CFG
	root.add_child(_scene)
	_frames = 0


func _physics_process(_delta: float) -> bool:
	_frames += 1
	if _frames == _shot_frame and _scene != null:
		var image: Image = root.get_texture().get_image()
		var path := "user://terrain_render_%d.png" % _index
		image.save_png(path)
		print("保存(%s): %s" % [SHOTS[_index][0], ProjectSettings.globalize_path(path)])
		_scene.queue_free()
		_scene = null
	elif _frames == _shot_frame + 2:
		_index += 1
		if _index >= SHOTS.size():
			_finish()
		else:
			_start_shot()
	return false


func _finish() -> void:
	DirAccess.remove_absolute(ProjectSettings.globalize_path(DEV_CFG))
	quit()
