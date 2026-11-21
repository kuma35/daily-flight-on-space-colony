extends SceneTree
## JP: P キー(その場に静止 = ホールド。2026-11-21 に、ゲーム全体の一時停止から変更)の検査(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/pause_check.gd
##
## 次を確かめる:
##  1. P(`time_pause` アクション)で `TimeState.hold` が切り替わる。`get_tree().paused` は動かさない(物理・メニュー・見回しは止まらない)
##  2. 静止中も、時間は進む。T(次の時間帯)も受け付ける
##  3. 時間だけを止める `TimeState.paused`(検査・計測用)は、静止と別
##  4. 場面の切り替え(暗転。`SceneRouter.busy`)の最中は、P を受け付けない
##  5. 屋外のビークルが、静止中は動かず(速度は保持)、解除すると、保持した速度で動き出す

var _failed := 0
var _normal: Node
var _always: Node
var _normal_count := 0
var _always_count := 0
var _phase := 0
var _hour_at_pause := 0.0
var _vehicle: CharacterBody3D
var _vehicle_pos := Vector3.ZERO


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
			_expect("最初は静止していない", root.get_node("TimeState").hold, false)
			_press(&"time_pause")
		1:
			pass                                       # 入力が届くのを 1 フレーム待つ
		2:
			_expect("P で静止(TimeState.hold)", root.get_node("TimeState").hold, true)
			_expect("get_tree().paused は動かさない", paused, false)
			_normal_count = _normal.count
			_hour_at_pause = root.get_node("TimeState").time_sec
			_press(&"time_next_phase")                 # T: 静止中でも受け付ける(時間は静止と別)
		3:
			pass
		4:
			pass
		5:
			_expect("静止中も、通常のノードは進む", _normal.count > _normal_count, true)
			_expect("静止中も、時間は進む(T も効く)", root.get_node("TimeState").time_sec != _hour_at_pause, true)
			_press(&"time_pause")
		6:
			pass
		7:
			_expect("もう一度 P で解除", root.get_node("TimeState").hold, false)
			var ts: Node = root.get_node("TimeState")
			ts.paused = true                           # 時間だけの停止(検査・計測用)
			_normal_count = _normal.count
		8:
			_expect("TimeState.paused(時間だけ)は、静止(hold)と別", root.get_node("TimeState").paused and not root.get_node("TimeState").hold, true)
			root.get_node("TimeState").paused = false
			root.get_node("SceneRouter").busy = true
			_press(&"time_pause")
		9:
			pass
		10:
			_expect("暗転中(SceneRouter.busy)の P は受け付けない", root.get_node("TimeState").hold, false)
			root.get_node("SceneRouter").busy = false
			change_scene_to_file("res://scenes/main.tscn")
		40:
			root.get_node("SceneRouter").go_outdoor()
		_:
			if _phase > 40:
				_world_stage()
				return
	_phase += 1


var _stage := 0
var _stage_frames := 0


## 屋外の場面の検査。場面の読み込みは、フレーム数でなく、`SceneRouter.busy` が false になるのを待つ。
func _world_stage() -> void:
	var router: Node = root.get_node("SceneRouter")
	var ts: Node = root.get_node("TimeState")
	_stage_frames += 1
	match _stage:
		0:
			if router.busy or current_scene == null or current_scene.get_node_or_null("Vehicle") == null or _stage_frames < 30:
				return
			_vehicle = current_scene.get_node("Vehicle")
			_vehicle.velocity = _vehicle.global_transform.basis.z * -30.0
			_vehicle_pos = _vehicle.global_position
			ts.set_hold(true)
			_expect("静止にすると、マウスカーソルが出る", Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, true)
			_stage_frames = 0
			_stage = 1
		1:
			if _stage_frames < 30:
				return
			var moved: float = _vehicle.global_position.distance_to(_vehicle_pos)
			_expect("静止中、ビークルは動かない(動いた %.3f m)" % moved, moved < 0.01, true)
			_expect("静止中、速度は保持される(%.1f m/s)" % _vehicle.velocity.length(), _vehicle.velocity.length() > 20.0, true)
			ts.set_hold(false)
			_stage_frames = 0
			_stage = 2
		2:
			if _stage_frames < 30:
				return
			var moved2: float = _vehicle.global_position.distance_to(_vehicle_pos)
			_expect("解除すると、動き出す(動いた %.1f m)" % moved2, moved2 > 1.0, true)
			ts.set_hold(true)                      # 静止のまま、場面を移る(屋内へ)
			router.go_indoor()
			_stage_frames = 0
			_stage = 3
		3:
			if router.busy or _stage_frames < 30:
				return
			_expect("場面を移ると、静止は解ける", ts.hold, false)
			print("静止(P)チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
			quit(0 if _failed == 0 else 1)
