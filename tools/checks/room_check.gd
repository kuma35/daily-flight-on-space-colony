extends SceneTree
## JP: 屋内(main.tscn)が Phase 2 から退行していないか確かめる使い捨てスクリプト。
## 重力で床に落ち着くか、Space で上昇するか、無重力で漂うかを見る。

var _player: CharacterBody3D
var _frames := 0
var _stage := 0
var _gs


func _initialize() -> void:
	var main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	_player = main.get_node("Player")
	_gs = root.get_node("GravityState")
	print("Autoload: GravityState=%s ColonyPhysics=%s" % [
		root.has_node("GravityState"), root.has_node("ColonyPhysics")])
	print("初期位置 %s" % _player.global_position)


func _physics_process(_delta: float) -> bool:
	_frames += 1
	if _frames == 60:
		print("[1] 重力で落ち着いた高さ y=%.3f (期待 0.000)  接地=%s" % [
			_player.global_position.y, _player.on_ground])
		print("    上方向=%s  機体のY軸=%s" % [
			_gs.get_up(_player.global_position), _player.global_transform.basis.y])
	elif _frames == 61:
		_player.velocity += Vector3.UP * 5.0
	elif _frames == 90:
		print("[2] 上向き初速を与えた後の高さ y=%.3f (0 より大きいはず)" % _player.global_position.y)
	elif _frames == 150:
		print("[3] 落ちて戻った高さ y=%.3f (期待 0.000)" % _player.global_position.y)
		_gs.gravity_vector = Vector3.ZERO                    # 無重力(切り替えは削除済み。ここは直接入れる)
		_player.velocity = Vector3(0, 1.0, 0)
	elif _frames == 210:
		print("[4] 無重力で1秒漂った高さ y=%.3f (慣性で 1.0 前後のはず)  weightless=%s" % [
			_player.global_position.y, _gs.is_weightless()])
		quit()
	return false
