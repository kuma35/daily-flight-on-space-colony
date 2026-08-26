extends SceneTree
## JP: 屋外の太陽の向きを確かめる使い捨てスクリプト。
## 内壁のどこにいても頭上から光が来るか、朝夕に円周方向へ傾くかを見る。

var _scene: Node3D
var _player: CharacterBody3D
var _sun: DirectionalLight3D
var _cp
var _ts
var _frames := 0


func _initialize() -> void:
	_scene = load("res://scenes/colony.tscn").instantiate()
	root.add_child(_scene)
	_player = _scene.get_node("Player")
	_sun = _scene.get_node("Lighting/SunLight")
	_cp = root.get_node("ColonyPhysics")
	_ts = root.get_node("TimeState")


func _physics_process(_delta: float) -> bool:
	_frames += 1
	if _frames < 5:
		return false
	_ts.paused = true

	print("-- 正午。内壁を一周しても頭上から差すか --")
	_ts.set_hour(12.0)
	for deg in [0.0, 90.0, 180.0, 270.0]:
		_player.global_position = _cp.surface_position(deg, 0.0)
		_probe("  θ=%6.1f度" % deg)

	print("\n-- 同じ場所(θ=0)で時刻を変える --")
	_player.global_position = _cp.surface_position(0.0, 0.0)
	for h in [7.0, 12.0, 17.0]:
		_ts.set_hour(h)
		_probe("  %4.1f 時" % h)

	quit()
	return false


func _probe(label: String) -> void:
	# JP: _process をこの場で走らせて太陽の向きを更新させる。
	_scene.get_node("Lighting")._apply(_ts.hour_float())
	var pos: Vector3 = _player.global_position
	var up: Vector3 = _cp.up_at(pos)
	var spinward: Vector3 = _cp.spinward_at(pos)
	# DirectionalLight3D は -Z へ光を出す。地面へ向かう向き = -up が理想。
	var ray: Vector3 = -_sun.global_transform.basis.z
	print("%s 光の向きと真下のずれ = %5.1f 度  スピンワード成分 %+.2f  可視=%s" % [
		label, rad_to_deg(ray.angle_to(-up)), ray.dot(spinward), _sun.visible])
