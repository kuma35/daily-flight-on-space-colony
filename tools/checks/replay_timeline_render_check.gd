extends SceneTree
## JP: リプレイの時間軸(replay_timeline.gd)を実際に描いて、PNG に撮る(画面が要る。headless は不可)。目で見て確かめるための検査。
##
##   DISPLAY=:0 godot4 --path . --script res://tools/checks/replay_timeline_render_check.gd -- <出力フォルダの絶対パス>
##
## 場合: (a) 全部 O (b) O と手動の混在 (c) 編集停止中 (d) トラックなし (e) 狭い幅 + 書き出しの区間。

const Timeline = preload("res://scripts/replay_timeline.gd")

var _frames := 0
var _out := ""
var _tl: Control
var _case := 0
var _w := 640

const AUTO_KEYS := [[0.0, 1], [9.0, 4], [18.0, 2], [21.0, 5], [30.0, 3], [39.0, 5], [48.0, 1], [57.0, 4]]


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	_out = args[0] if args.size() > 0 else ProjectSettings.globalize_path("user://timeline_check")
	DirAccess.make_dir_recursive_absolute(_out)
	var bg := ColorRect.new()
	bg.color = Color(0.25, 0.3, 0.35)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(bg)
	_tl = Timeline.new()
	_tl.position = Vector2(20.0, 20.0)
	_tl.size = Vector2(_w, 22.0)
	root.add_child(_tl)


func _keys(auto_from: int, extra: Array) -> Array:
	var out: Array = []
	for i in AUTO_KEYS.size():
		out.append({"t": AUTO_KEYS[i][0], "kind": AUTO_KEYS[i][1], "dist": 1.0, "blend": 1.0, "auto": true})
	for e in extra:
		out = out.filter(func(k): return absf(float(k["t"]) - float(e[0])) > 0.01)
		out.append({"t": e[0], "kind": e[1], "dist": 1.0, "blend": 1.0})
	out.sort_custom(func(a, b): return float(a["t"]) < float(b["t"]))
	return out


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames % 4 != 0:
		return false
	match _case:
		0:
			_tl.set_state(66.0, 25.0, _keys(0, []), -1.0, -1.0, false, 1)
		1:
			_tl.set_state(66.0, 33.0, _keys(0, [[26.0, 3], [43.0, 6]]), -1.0, -1.0, false, 3)
		2:
			_tl.set_state(66.0, 33.0, _keys(0, [[26.0, 3]]), -1.0, -1.0, true, 3)
		3:
			_tl.set_state(66.0, 10.0, [], -1.0, -1.0, false, 1)
		4:
			_tl.size = Vector2(220.0, 22.0)
			_tl.set_state(66.0, 40.0, _keys(0, [[26.0, 3]]), 12.0, 50.0, false, 3)
		_:
			quit()
			return true
	if _frames % 8 == 0:
		var img := root.get_texture().get_image()
		img.crop(700, 70)
		img.save_png(_out.path_join("timeline_%d.png" % _case))
		print("saved timeline_%d.png" % _case)
		_case += 1
	return false
