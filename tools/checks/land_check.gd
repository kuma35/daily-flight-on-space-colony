extends SceneTree
## JP: 河を歩いて渡れないこと、橋の上だけ渡れることを確かめる使い捨てスクリプト。
## 実際の歩行と同じように少しずつ動かして境界の振る舞いを見る。

var _scene: Node3D
var _player: CharacterBody3D
var _cp
var _frames := 0
var _case := 0
var _step := 0


func _initialize() -> void:
	_scene = load("res://scenes/colony.tscn").instantiate()
	root.add_child(_scene)
	_player = _scene.get_node("Player")
	_cp = root.get_node("ColonyPhysics")


func _physics_process(_delta: float) -> bool:
	_frames += 1
	if _frames < 5:
		return false

	match _case:
		0:
			_run_angle_walk("[1] 橋から離れた場所(x=500)で河へ歩く", 500.0, 0.0, "岸(θ=30)で止まるはず")
		1:
			_run_angle_walk("[2] 橋の上(x=0)で河へ歩く", 0.0, 0.0, "渡れるはず(θ が 30 を越える)")
		2:
			_run_angle_walk("[3] 高度50mで河の上を飛ぶ", 500.0, 50.0, "止められないはず")
		3:
			_run_axial_walk()
		_:
			quit()
	return false


## θ を少しずつ増やして河へ踏み込ませる。
func _run_angle_walk(label: String, axial: float, altitude: float, expectation: String) -> void:
	if _step == 0:
		print("\n%s — %s" % [label, expectation])
		_player.global_position = _cp.surface_position(29.5, axial, altitude)
		_player.velocity = Vector3.ZERO
	elif _step <= 40:
		var pos: Vector3 = _player.global_position
		var deg: float = _cp.angle_deg_at(pos)
		var height: float = _cp.altitude_at(pos)
		_player.global_position = _cp.surface_position(deg + 0.1, pos.x, height)
	else:
		var pos: Vector3 = _player.global_position
		print("  40歩ぶん進めた結果: θ=%.2f 度  x=%.2f  高度=%.1f m" % [
			_cp.angle_deg_at(pos), pos.x, _cp.altitude_at(pos)])
		_case += 1
		_step = -1
	_step += 1


## 橋の上から横へ外れさせる。
func _run_axial_walk() -> void:
	if _step == 0:
		print("\n[4] 橋の中央(θ=60)から横へ外れる — 橋の幅 x=±4 で止まるはず")
		_player.global_position = _cp.surface_position(60.0, 0.0)
		_player.velocity = Vector3.ZERO
	elif _step <= 40:
		_player.global_position.x += 0.5
	else:
		var pos: Vector3 = _player.global_position
		print("  40歩ぶん横へ動かした結果: θ=%.2f 度  x=%.2f" % [_cp.angle_deg_at(pos), pos.x])
		_case += 1
		_step = -1
	_step += 1
