extends SceneTree
## JP: P キーのゲーム全体の一時停止の検査(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/pause_check.gd
##
## 次を確かめる:
##  1. P(`time_pause` アクション)で `get_tree().paused` が切り替わる。もう一度押すと再開する
##  2. 止まっている間、通常のノード(物理・_process)は進まない。`PROCESS_MODE_ALWAYS` のノード(時計の表示・メニュー)は動く
##  3. 止まっている間は、再開(P)のほかの時間の操作(T など)を受け付けない。時刻も進まない
##  4. 時間だけを止める `TimeState.paused`(検査・計測用)は、ゲームを止めない
##  5. 場面の切り替え(暗転。`SceneRouter.busy`)の最中は、P を受け付けない(黒い画面で固まらない)

var _failed := 0
var _normal: Node
var _always: Node
var _normal_count := 0
var _always_count := 0
var _phase := 0
var _hour_at_pause := 0.0


func _initialize() -> void:
	_normal = Node.new()
	_normal.set_script(_counter_script(false))
	root.add_child(_normal)
	_always = Node.new()
	_always.set_script(_counter_script(true))
	root.add_child(_always)


func _counter_script(always: bool) -> GDScript:
	var s := GDScript.new()
	s.source_code = "extends Node\nvar count := 0\nfunc _ready() -> void:\n\tprocess_mode = Node.PROCESS_MODE_ALWAYS if %s else Node.PROCESS_MODE_INHERIT\nfunc _process(_d: float) -> void:\n\tcount += 1\n" % ("true" if always else "false")
	s.reload()
	return s


func _press(action: StringName) -> void:
	var e := InputEventAction.new()
	e.action = action
	e.pressed = true
	Input.parse_input_event(e)
	var r := InputEventAction.new()
	r.action = action
	r.pressed = false
	Input.parse_input_event(r)


func _expect(label: String, got, want) -> void:
	var ok: bool = got == want
	if not ok:
		_failed += 1
	print("%s %s%s" % ["OK " if ok else "NG ", label, "" if ok else "  (got %s, want %s)" % [str(got), str(want)]])


func _process(_delta: float) -> bool:
	_phase_step()
	return false


func _phase_step() -> void:
	match _phase:
		0:
			_expect("最初は動いている", paused, false)
			_press(&"time_pause")
		1:
			pass                                       # 入力が届くのを 1 フレーム待つ
		2:
			_expect("P で一時停止(get_tree().paused)", paused, true)
			_expect("TimeState.game_paused も true", root.get_node("TimeState").game_paused, true)
			_normal_count = _normal.count
			_always_count = _always.count
			_hour_at_pause = root.get_node("TimeState").time_sec
			_press(&"time_next_phase")                 # T: 止まっている間は無視される
		3:
			pass
		4:
			pass
		5:
			_expect("止まっている間、通常のノードは進まない", _normal.count, _normal_count)
			_expect("止まっている間も、PROCESS_MODE_ALWAYS のノードは動く", _always.count > _always_count, true)
			_expect("止まっている間は、T(次の時間帯)を受け付けない。時刻も進まない", root.get_node("TimeState").time_sec, _hour_at_pause)
			_press(&"time_pause")
		6:
			pass
		7:
			_expect("もう一度 P で再開", paused, false)
			_expect("TimeState.game_paused も false", root.get_node("TimeState").game_paused, false)
			var n: int = _normal.count
			_normal_count = n
		8:
			_expect("再開したので、通常のノードがまた進む", _normal.count > _normal_count, true)
			var ts: Node = root.get_node("TimeState")
			ts.paused = true                           # 時間だけの停止(検査・計測用)
			_normal_count = _normal.count
		9:
			_expect("TimeState.paused(時間だけ)は、ゲームを止めない", paused, false)
			_expect("時間だけ止めても、通常のノードは進む", _normal.count > _normal_count, true)
			root.get_node("TimeState").paused = false
			root.get_node("SceneRouter").busy = true
			_press(&"time_pause")
		10:
			pass
		11:
			_expect("暗転中(SceneRouter.busy)の P は受け付けない", paused, false)
			root.get_node("SceneRouter").busy = false
			print("一時停止チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
			quit(0 if _failed == 0 else 1)
	_phase += 1
