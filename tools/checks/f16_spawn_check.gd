extends SceneTree
## JP: 屋外(ロボット・ビークルのいた場所)から F-16 に乗ったときの出発位置の検査(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/f16_spawn_check.gd
##
## 飛行の場面の出発(`SceneRouter.f16_start` を設定して、f16.tscn を作る):
##  1. その場所(角度・軸方向)の上空
##  2. 絶対高度は 2000 ft(609.6 m)以上。前方 3 km の地形の最も高い所の 100 m 以上上
##  3. 向き(heading の符号)
##  4. 3 秒(約 450 m 先まで)飛んでも、墜落しない
## 検査する場所: 倉敷の崖の手前、倉敷の市街地(建物の上空)、奥多摩の山(前方に高い地形)、奥多摩の湖の上、地形の外(窓のセクタ)。
## 利用者の地形が無ければ、地形の高さの確認は飛ばす(絶対高度だけ確かめる)。

const FEET := 0.3048
const PLACES := [
	["倉敷の崖の手前", 1.05, -4980.0, -1.0],
	["倉敷の市街地(建物の上空)", -9.45, 6224.0, 1.0],
	["奥多摩の山(前方に高い地形)", 112.07, -3935.0, 1.0],
	["奥多摩の湖の上(低い所)", 120.0, -1500.0, 1.0],
	["地形の外(窓のセクタ 1)", 60.0, 0.0, 1.0],
]

var _failed := 0
var _phase := 0
var _frames := 0
var _index := 0
var _scene: Node
var _router: Node
var _phys: Node


func _expect(label: String, got, want) -> void:
	var ok: bool = got == want
	if not ok:
		_failed += 1
	print("%s %s%s" % ["OK " if ok else "NG ", label, "" if ok else "  (got %s, want %s)" % [str(got), str(want)]])


func _process(_delta: float) -> bool:
	root.get_node("UiState").start_mode = 0                      # 利用者の ui.cfg の「出発」(滑走路)に依らない(空中の出発で検査する)
	_router = root.get_node("SceneRouter")
	_phys = root.get_node("ColonyPhysics")
	_frames += 1
	if _phase == 0:
		_phase = 1
	elif _phase == 1:
		_start_place()
	elif _phase == 2 and _frames > 2:
		_check_place()
	elif _phase == 3 and _frames > 200:
		_after_flight()
	return false


func _start_place() -> void:
	if _index >= PLACES.size():
		_router.f16_start = {}
		print("F-16 出発位置チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
		quit(0 if _failed == 0 else 1)
		return
	var p: Array = PLACES[_index]
	_router.f16_start = {"angle_deg": p[1], "axial_m": p[2], "heading": p[3]}
	_scene = load("res://scenes/f16.tscn").instantiate()
	_scene.use_dev_cfg = false
	root.add_child(_scene)
	_phase = 2
	_frames = 0


func _check_place() -> void:
	var p: Array = PLACES[_index]
	print("[%s]" % p[0])
	var f = _scene.flight
	var angle: float = _phys.angle_deg_at(f.pos)
	var d: float = absf(wrapf(angle - float(p[1]), -180.0, 180.0))
	_expect("出発の角度・軸方向が、その場所(角度 %.2f°・軸方向 %.0f m。出発から数フレームは進んでよい。headless は、物理が遅れを取り戻すので、200 m 以内)" % [p[1], p[2]], d < 0.2 and absf(f.pos.x - float(p[2])) < 200.0, true)
	var alt: float = _phys.altitude_at(f.pos)
	_expect("絶対高度が 2000 ft(609.6 m)以上(%.1f m = %.0f ft。数フレームで 10 m は下がってよい)" % [alt, alt / FEET], alt >= 2000.0 * FEET - 10.0, true)
	var terrain = _scene.shell.terrain
	var peak := 0.0
	if terrain != null:
		for k in 61:
			peak = maxf(peak, terrain.surface_altitude(angle, clampf(f.pos.x + signf(float(p[3])) * 50.0 * k, -14999.0, 14999.0)))
		_expect("前方 3 km の地形の最も高い所(%.0f m)の 100 m 以上上" % peak, alt >= peak + 100.0 - 10.0, true)
	_expect("向き: 速度の X 成分の符号が heading と同じ", signf(f.vel.x) == signf(float(p[3])), true)
	_phase = 3
	_frames = 0


func _after_flight() -> void:
	var f = _scene.flight
	_expect("3 秒(約 450 m)飛んでも墜落しない(%s)" % (f.crash_reason if f.crashed else "飛行中"), f.crashed, false)
	_scene.queue_free()
	_index += 1
	_phase = 1
	_frames = 0
