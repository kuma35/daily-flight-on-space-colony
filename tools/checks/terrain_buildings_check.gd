extends SceneTree
## JP: 地形のセクタの建物(scripts/terrain_buildings.gd と colony_props.gd の積み込み)の検査(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/terrain_buildings_check.gd
##
## 合成した表で、次を確かめる:
##  1. 読み込み(正しいファイル・大きさが 1 棟の倍数でない・無い)
##  2. 配置(底の中心 = surface_position、向き = 軸方向 / yaw 90° でスピンワード方向、奥行きの向き = right × up)
##  3. 判定への積み込み(箱の真上から突っ込むと当たる・横を通ると当たらない)
## 利用者のデータ(user://terrain/okutama/buildings.f32)があれば、全棟が有限で、地面の上にあることも確かめる。
## `class_name` は、`--script` では認識されないので、preload を使う。

const Buildings = preload("res://scripts/terrain_buildings.gd")
const Collision = preload("res://scripts/colony_collision.gd")
const DIR := "user://terrain_buildings_check"

var _failed := 0
var _physics: Node


func _initialize() -> void:
	_physics = root.get_node("ColonyPhysics")
	_test_load()
	_test_strip_match()
	_test_placement()
	_test_collision()
	_test_user_data()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(DIR.path_join("buildings.json")))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(DIR.path_join("buildings.f32")))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(DIR))
	print("建物チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)


func _expect(label: String, got, want) -> void:
	var ok: bool = got == want
	if not ok:
		_failed += 1
	print("%s %s%s" % ["OK " if ok else "NG ", label, "" if ok else "  (got %s, want %s)" % [str(got), str(want)]])


## [a, θ, 床の高さ, 幅, 奥行き, 高さ, yaw, 番号, 段差]
func _rows() -> PackedFloat32Array:
	return PackedFloat32Array([
		0.0, 0.0, 100.0, 20.0, 10.0, 30.0, 0.0, 0.0, 0.0,
		500.0, 2.0, 50.0, 12.0, 8.0, 15.0, 90.0, 1.0, 9.0,
	])


func _write(bytes: PackedByteArray) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR))
	var f := FileAccess.open(DIR.path_join("buildings.f32"), FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()


func _test_load() -> void:
	print("\n[読み込み]")
	var t = Buildings.new()
	_expect("ファイルが無い → false", t.load(DIR), false)
	_write(_rows().to_byte_array())
	_expect("正しいファイル → true", t.load(DIR), true)
	_expect("棟数 2", t.count(), 2)
	var bad := _rows().to_byte_array()
	bad.resize(bad.size() - 4)
	_write(bad)
	var t2 = Buildings.new()
	_expect("大きさが 1 棟の倍数でない → false(警告が出る)", t2.load(DIR), false)
	_expect("失敗したときは棟数 0", t2.count(), 0)


func _test_strip_match() -> void:
	print("\n[帯との整合(buildings.json)]")
	var meta := {"bearing_deg": 69.5, "k_m": 0.0, "zero_elevation_m": 224.0, "strip_center_grid_m": [100.0, 200.0]}
	_write(_rows().to_byte_array())
	var jp := DIR.path_join("buildings.json")
	var f := FileAccess.open(jp, FileAccess.WRITE)
	f.store_string(JSON.stringify(meta))
	f.close()
	_expect("同じ帯 → true", Buildings.new().load(DIR, meta), true)
	var other := meta.duplicate(true)
	other["k_m"] = 100.0
	_expect("k が違う帯 → false(警告が出る)", Buildings.new().load(DIR, other), false)
	other = meta.duplicate(true)
	other["strip_center_grid_m"] = [100.0, 300.0]
	_expect("中心が違う帯 → false", Buildings.new().load(DIR, other), false)
	_expect("地形の meta が空なら確かめない → true", Buildings.new().load(DIR, {}), true)
	# 片ごとの帯(strip_pieces.py): pieces で照合する
	var pm := {"bearing_deg": 180.0, "k_m": 0.0, "zero_elevation_m": 4.0,
		"pieces": [{"piece_east": 14400.0, "y_top": 11100.0}, {"piece_east": 11400.0, "y_top": 16600.0}, {"piece_east": 8400.0, "y_top": 12200.0}]}
	var f2 := FileAccess.open(jp, FileAccess.WRITE)
	f2.store_string(JSON.stringify(pm))
	f2.close()
	_expect("片ごとの帯: 同じ片 → true", Buildings.new().load(DIR, pm), true)
	var pm2 := pm.duplicate(true)
	pm2["pieces"][1]["y_top"] = 17600.0
	_expect("片ごとの帯: 片の北端が違う → false(警告が出る)", Buildings.new().load(DIR, pm2), false)
	_expect("片ごとの帯と、1 本の帯の地形 meta → false", Buildings.new().load(DIR, meta), false)
	var f3 := FileAccess.open(jp, FileAccess.WRITE)
	f3.store_string(JSON.stringify({"bearing_deg": 180.0, "k_m": 0.0, "zero_elevation_m": 4.0, "pieces": [1, 2, 3]}))
	f3.close()
	_expect("pieces の中身が壊れている → false(実行時エラーにならない)", Buildings.new().load(DIR, pm), false)
	# 区間つきの帯(strip_segments.py): segments で照合する
	var sg := {"bearing_deg": 122.0, "k_m": 0.0, "zero_elevation_m": 9.0,
		"segments": [{"center_grid_m": [12609.7, 10671.9], "bearing_deg": 122.0, "length_m": 15000.0}, {"center_grid_m": [4579.4, 14798.7], "bearing_deg": 90.0, "length_m": 10000.0}]}
	var f4 := FileAccess.open(jp, FileAccess.WRITE)
	f4.store_string(JSON.stringify(sg))
	f4.close()
	_expect("区間つきの帯: 同じ区間 → true", Buildings.new().load(DIR, sg), true)
	var sg2 := sg.duplicate(true)
	sg2["segments"][1]["bearing_deg"] = 91.0
	_expect("区間つきの帯: 区間の向きが違う → false(警告が出る)", Buildings.new().load(DIR, sg2), false)
	sg2 = sg.duplicate(true)
	sg2["segments"][0]["length_m"] = 12000.0
	_expect("区間つきの帯: 区間の長さが違う → false", Buildings.new().load(DIR, sg2), false)
	_expect("区間つきの帯と、1 本の帯の地形 meta → false", Buildings.new().load(DIR, meta), false)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(jp))
	_expect("buildings.json が無ければ確かめない → true", Buildings.new().load(DIR, other), true)


func _test_placement() -> void:
	print("\n[配置]")
	var t = Buildings.new()
	t.set_data(_rows())
	var center := 120.0
	var p: Dictionary = t.placement(_physics, center, 0)
	var want: Vector3 = _physics.surface_position(center, 0.0, 100.0)
	_expect("底の中心は surface_position(中心 + θ, a, 床の高さ)", (p.base - want).length() < 1e-3, true)
	_expect("上向きは中心軸の側", (p.up as Vector3).dot(Vector3(0, -p.base.y, -p.base.z).normalized()) > 0.99, true)
	_expect("yaw 0: 幅の向きは軸方向(+X)", (p.right - Vector3.RIGHT).length() < 1e-5, true)
	var spin: Vector3 = (_physics.surface_position(center + 0.01, 0.0, 100.0) - _physics.surface_position(center, 0.0, 100.0)).normalized()
	_expect("yaw 0: 奥行きの向きは円周方向(スピンワード)", (p.depth_dir as Vector3).dot(spin) > 0.999, true)
	_expect("奥行きの向きは right × up", (p.depth_dir - (p.right as Vector3).cross(p.up)).length() < 1e-5, true)
	_expect("大きさ(幅 20・奥行き 10・高さ 30)", [p.width, p.depth, p.height], [20.0, 10.0, 30.0])
	_expect("段差 0 → 下へ延ばす量は最小の 1 m", p.sink, 1.0)
	var q: Dictionary = t.placement(_physics, center, 1)
	var spin2: Vector3 = (_physics.surface_position(center + 2.01, 500.0, 50.0) - _physics.surface_position(center + 2.0, 500.0, 50.0)).normalized()
	_expect("yaw 90°: 幅の向きはスピンワード(角度が増える向き)", (q.right as Vector3).dot(spin2) > 0.999, true)
	_expect("段差 9 m → 下へ延ばす量は、そのまま 9 m(SINK_MAX = 15 m 以内)", q.sink, 9.0)
	_expect("SINK_MAX は 15 m(2026-11-10。案 4。元は 6 m)", t.SINK_MAX, 15.0)
	t.data[1 * t.STRIDE + 8] = 40.0
	var q2: Dictionary = t.placement(_physics, 0.0, 1)
	_expect("段差 40 m → 下へ延ばす量は、上限の 15 m", q2.sink, 15.0)


func _test_collision() -> void:
	print("\n[判定への積み込み]")
	var t = Buildings.new()
	t.set_data(_rows())
	var colliders := PackedFloat32Array()
	var p: Dictionary = t.placement(_physics, 120.0, 0)
	Collision.append_building(colliders, p.base, p.up, p.right, p.width, p.depth, p.height)
	_expect("1 棟の個数が STRIDE", colliders.size(), Collision.STRIDE)
	var up: Vector3 = p.up
	var top: Vector3 = p.base + up * 40.0
	var inside: Vector3 = p.base + up * 5.0
	_expect("真上から箱の中へ突っ込むと当たる", Collision.segment_hit(colliders, top, inside), 0)
	var aside: Vector3 = (p.right as Vector3) * 60.0
	_expect("箱の横 60 m を通ると当たらない", Collision.segment_hit(colliders, top + aside, inside + aside), -1)


func _test_user_data() -> void:
	print("\n[利用者のデータ]")
	var field = load("res://scripts/terrain_field.gd").new()
	var t = Buildings.new()
	if not field.load("user://terrain/okutama") or not t.load("user://terrain/okutama", field.meta):
		print("利用者の地形・建物のデータが無いので、飛ばす")
		return
	var center: float = field.center_deg()
	var ok_finite := true
	var worst := 0.0
	var bad_flag := 0
	for i in t.count():
		var p: Dictionary = t.placement(_physics, center, i)
		for k in ["base", "up", "right"]:
			var v: Vector3 = p[k]
			ok_finite = ok_finite and is_finite(v.x) and is_finite(v.y) and is_finite(v.z)
		var o := i * Buildings.STRIDE
		var ground: float = field.ground_altitude(center + t.data[o + 1], t.data[o])
		worst = maxf(worst, absf(ground - t.data[o + 2]))
		var f: int = field.flags_at(center + t.data[o + 1], t.data[o])
		if (f & Field_COVERED) == 0 or (f & (Field_CUT | Field_LAKE | Field_RIVER)) != 0:
			bad_flag += 1
	_expect("全棟 %d が有限" % t.count(), ok_finite, true)
	print("床の高さと地形の高さの差の最大: %.2f m" % worst)
	_expect("床の高さが地形(補間)と 6 m 以内で合う", worst <= 6.0, true)
	_expect("全棟の中心が、被覆の中で切り抜き・水でない", bad_flag, 0)


const Field_COVERED := 1
const Field_CUT := 2
const Field_LAKE := 4
const Field_RIVER := 8
