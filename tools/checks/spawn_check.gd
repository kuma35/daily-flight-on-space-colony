extends SceneTree
## JP: 屋外へ出たときの状態を確かめる使い捨てスクリプト。
## 部屋の上空に、ビークルに乗って飛行モードで現れること。真下に自分の家があること。
## godot4 --headless --script res://tools/checks/spawn_check.gd --path .

var _router
var _cp
var _frames := 0


func _initialize() -> void:
	_router = root.get_node("SceneRouter")
	_cp = root.get_node("ColonyPhysics")
	change_scene_to_file("res://scenes/main.tscn")


func _physics_process(_delta: float) -> bool:
	_frames += 1
	if _frames == 30:
		_router.go_outdoor()
		return false
	if _frames != 150:
		return false

	var scene: Node = current_scene
	var vehicle: CharacterBody3D = scene.get_node("Vehicle")
	var player: CharacterBody3D = scene.get_node("Player")
	var home: Node3D = scene.get_node("ColonyProps/Home")
	var pos: Vector3 = vehicle.global_position

	print("屋外へ出た直後")
	print("  搭乗中=%s (期待 true)  モード=%s (期待 飛行)" % [scene.riding, vehicle.mode_name()])
	print("  ロボットは非表示=%s  操縦対象から外れている=%s" % [not player.visible, not player.active])
	print("  高度=%.1f m (期待 %.1f)  θ=%.3f 度  x=%.1f" % [
		_cp.altitude_at(pos), _router.OUTDOOR_SPAWN_ALTITUDE, _cp.angle_deg_at(pos), pos.x])
	print("  基底の行列式: ビークル %.3f / 家 %.3f (どちらも 1.000 なら向きが正しい)" % [
		vehicle.global_transform.basis.determinant(),
		home.global_transform.basis.determinant()])
	print("  ホバリングで高度が保たれているか: 速度 %.3f m/s" % vehicle.velocity.length())

	# JP: 真下に自分の家があることを確認する。
	# 内壁自体はコライダを持たないので、家の屋根に当たるかどうかで見る。
	var down: Vector3 = -_cp.up_at(pos)
	var space := vehicle.get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(pos, pos + down * 200.0)
	query.exclude = [vehicle.get_rid()]
	var hit := space.intersect_ray(query)
	print("  真下へレイを飛ばす: %s" % (
		"%s / %s に当たった" % [hit["collider"].get_parent().name, hit["collider"].name]
		if hit else "何にも当たらない"))
	quit()
	return false
