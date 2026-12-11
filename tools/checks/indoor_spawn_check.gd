extends SceneTree
## JP: 屋内の初期の向き(窓 = 部屋の +Z のほうを向く)の検査(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/indoor_spawn_check.gd
##
## 確かめること:
##  1. main.tscn を読んだ直後の Player が、窓(+Z)を向いている(前方 = -basis.z)
##  2. SceneRouter._spawn_indoor(部屋へ入ったとき)でも、窓を向く
##  3. reset_to_start(メニューの「初期位置に戻す」)でも、窓を向く

var _scene: Node
var _frames := 0
var _failed := 0


func _ok(cond: bool, msg: String) -> void:
	if not cond:
		_failed += 1
		print("NG: ", msg)


func _forward() -> Vector3:
	return -(_scene.get_node("Player") as Node3D).global_transform.basis.z


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames == 1:
		_scene = load("res://scenes/main.tscn").instantiate()
		root.add_child(_scene)
		var router: Node = root.get_node("SceneRouter")
		var p: Node3D = _scene.get_node("Player")
		_ok(_forward().dot(Vector3.BACK) > 0.99, "読み込み直後に窓(+Z)を向く(%s)" % str(_forward()))
		p.global_transform = Transform3D(Basis.IDENTITY, Vector3.ZERO)            # わざと逆を向ける
		router._spawn_indoor(_scene)
		_ok(_forward().dot(Vector3.BACK) > 0.99, "_spawn_indoor で窓を向く(%s)" % str(_forward()))
		p.global_transform = Transform3D(Basis.IDENTITY, Vector3.ZERO)
		_scene.reset_to_start()
		_ok(_forward().dot(Vector3.BACK) > 0.99, "reset_to_start で窓を向く(%s)" % str(_forward()))
		_ok(p.global_position.distance_to(router.INDOOR_SPAWN) < 0.01, "位置は INDOOR_SPAWN")
		print("OK" if _failed == 0 else "NG %d 件" % _failed)
		quit(1 if _failed > 0 else 0)
		return true
	return false
