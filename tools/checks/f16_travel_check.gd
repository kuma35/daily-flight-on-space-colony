extends SceneTree
## JP: 屋外 ⇄ F-16 の行き来を、実際のキー(Alt+4 = F-16、Alt+3 = ビークル)で確かめる(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/f16_travel_check.gd
##
## 屋外へ出る → Alt+4 で F-16 → Alt+3 で屋外へ戻る → もう一度 Alt+4。✈ メニューを開かずに切り替わる(移った先でもメニューは閉じたまま)ことも見る。場面の名前、重力ソース、
## F-16 が開始の状態で飛んでいること、屋外でビークルに乗った状態で現れることを見る。

## 段階。各段階は、条件(場面の名前と、ルーターが暗転中でないこと)が揃うまで待つ。待つ上限(フレーム数)を超えたら NG。
## JP: フレーム数だけで待つと、実時間の暗転(0.35 s × 2)に対してフレームが速い環境で、キーが捨てられる。
const STAGES := ["start", "to_f16", "to_outdoor", "to_f16_again", "finish"]
const MAX_WAIT_FRAMES := 3000

var _stage := 0
var _wait := 0
var _failed := 0


func _process(_delta: float) -> bool:
	root.get_node("UiState").start_mode = 0                      # 利用者の ui.cfg の「出発」(滑走路)に依らない(空中の出発で検査する)
	var router = root.get_node("SceneRouter")
	var gs = root.get_node("GravityState")
	_wait += 1
	if _wait > MAX_WAIT_FRAMES:
		print("  NG 待ちの上限を超えた(段階 %s、場面 %s)" % [STAGES[mini(_stage, STAGES.size() - 1)], _name()])
		print("F-16 行き来チェック: NG")
		quit(1)
		return true
	if router.busy or current_scene == null and _stage > 0:
		return false
	match STAGES[_stage]:
		"start":
			router.go_outdoor()
			_advance()
		"to_f16":
			if _name() != "Colony":
				return false
			_expect("屋外の場面", _name(), "Colony")
			_key(KEY_4, true)
			_advance()
		"to_outdoor":
			if _name() != "F16Scene":
				return false
			_expect("Alt+4 で F-16 の場面", _name(), "F16Scene")
			_expect("メニューは開かない(移った先でも閉じたまま)", root.get_node("UiState").menu_open, false)
			_expect("F-16 の重力ソースがコロニー", gs.source, gs.Source.COLONY)
			var f = current_scene.flight
			_expect("F-16 が飛んでいる(墜落していない)", f.crashed, false)
			_expect("F-16 の速度が開始の速度", absf((f.vel as Vector3).length() - current_scene.START_SPEED) < 1.0, true)
			_expect("カメラが現在のカメラ", current_scene.camera.current, true)
			_expect("建物の判定のデータが場面に渡っている", (f.colliders as PackedFloat32Array).size() > 0, true)
			_leave_pos = f.pos
			_key(KEY_3, true)
			_advance()
		"to_f16_again":
			if _name() != "Colony":
				return false
			_expect("Alt+3 で屋外へ戻る", _name(), "Colony")
			_expect("メニューは開かない", root.get_node("UiState").menu_open, false)
			_expect("屋外ではビークルに乗って現れる", current_scene.riding, true)
			var vp: Vector3 = current_scene.vehicle.global_position
			# JP: 初期位置(部屋の上空)ではなく、F-16 のいた位置(軸方向 数十 m 以内。高度は地面より上へ補正されうる)
			_expect("F-16 を降りた位置は、初期位置に戻らない(軸方向が F-16 の位置)", absf(vp.x - _leave_pos.x) < 30.0, true)
			_expect("屋外の重力ソースがコロニー", gs.source, gs.Source.COLONY)
			_key(KEY_4, true)
			_advance()
		"finish":
			if _name() != "F16Scene":
				return false
			_expect("もう一度 Alt+4 で F-16(2 回目)", _name(), "F16Scene")
			_expect("2 回目も飛んでいる", current_scene.flight.crashed, false)
			print("F-16 行き来チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
			quit(0 if _failed == 0 else 1)
			return true
	return false


var _leave_pos := Vector3.ZERO


func _advance() -> void:
	_stage += 1
	_wait = 0


func _name() -> String:
	return current_scene.name if current_scene != null else "(なし)"


func _key(keycode: Key, alt := false) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.physical_keycode = keycode
		event.alt_pressed = alt
		event.pressed = pressed
		Input.parse_input_event(event)
		Input.flush_buffered_events()


func _expect(label: String, actual: Variant, expected: Variant) -> void:
	if actual != expected:
		_failed += 1
		print("  NG %s  (実際 %s / 期待 %s)" % [label, actual, expected])
	else:
		print("  OK %s" % label)
