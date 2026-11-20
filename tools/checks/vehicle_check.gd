extends SceneTree
## JP: ビークルの挙動を確かめる使い捨てスクリプト。
## 上昇でスピンワードへ流れるか、走行方向で体感重力が変わるか、乗り換えが働くかを見る。

var _scene: Node3D
var _vehicle: CharacterBody3D
var _player: CharacterBody3D
var _cp
var _frames := 0
var _climb_start: Vector3


func _initialize() -> void:
	_scene = load("res://scenes/colony.tscn").instantiate()
	root.add_child(_scene)
	_vehicle = _scene.get_node("Vehicle")
	_player = _scene.get_node("Player")
	_cp = root.get_node("ColonyPhysics")


func _physics_process(_delta: float) -> bool:
	_frames += 1
	match _frames:
		5:
			print("初期: riding=%s  player.active=%s  vehicle.active=%s" % [
				_scene.riding, _player.active, _vehicle.active])
			_scene._toggle_ride()
			print("G 相当を1回: riding=%s  player.visible=%s  vehicle.active=%s" % [
				_scene.riding, _player.visible, _vehicle.active])

		10:
			print("\n-- 走行モードでの体感重力 --")
			var pos: Vector3 = _vehicle.global_position
			var spin: Vector3 = _cp.spinward_at(pos)
			for kmh in [108.0, 0.0, -108.0]:
				print("  %+7.0f km/h  %.2f G" % [
					kmh, _cp.felt_gravity(pos, spin * (kmh / 3.6))])

		20:
			print("\n-- 上昇時のコリオリ流れ --")
			_vehicle.toggle_mode()
			_vehicle.global_position = _cp.surface_position(0.0, 0.0, 300.0)
			_vehicle.velocity = _cp.up_at(_vehicle.global_position) * 10.0
			_climb_start = _vehicle.global_position
			print("  モード=%s  高度300mから 10 m/s で上昇開始" % _vehicle.mode_name())

		140:
			var pos: Vector3 = _vehicle.global_position
			var spin: Vector3 = _cp.spinward_at(_climb_start)
			var moved := pos - _climb_start
			print("  2秒後: 高度 %.1f m  スピンワード方向へ %+.2f m (正なら期待通り)" % [
				_cp.altitude_at(pos), moved.dot(spin)])
			print("  速度 %.1f m/s  体感重力 %.2f G" % [
				_vehicle.velocity.length(), _cp.felt_gravity(pos, _vehicle.velocity)])

		145:
			print("\n-- 空中でも降りられるか(2026-11-21 から制限なし) --")
			print("  can_dismount() = %s (期待 false。着陸していない)" % _vehicle.can_dismount())
			_scene._toggle_ride()
			print("  G を押すと riding=%s (期待 false。空中でも降りる)" % _scene.riding)
			_scene._toggle_ride()
			print("  もう一度 G で riding=%s (期待 true。離れていても乗れる)" % _scene.riding)
			# JP: 着陸させてから降りる。
			_vehicle.global_position = _cp.surface_position(0.0, 0.0, 0.0)
			_vehicle.velocity = Vector3.ZERO

		150:
			print("\n-- 着陸後の降車 --")
			print("  can_dismount() = %s (期待 true)" % _vehicle.can_dismount())
			_scene._toggle_ride()
			print("  riding=%s (期待 false)  モード=%s (期待 走行)" % [
				_scene.riding, _vehicle.mode_name()])
			print("  ロボットの位置 r=%.3f  車体との距離 %.2f m" % [
				_cp.radius_at(_player.global_position),
				_player.global_position.distance_to(_vehicle.global_position)])
			quit()
	return false
