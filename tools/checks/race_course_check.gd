extends SceneTree
## JP: 都市ごとのコース(`course.json`。リング・バルーン)の読み込みと、リングの向き・通過・出発を確かめる(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/race_course_check.gd
##
## 確かめること:
##  1. TerrainField.load_course: 絶対の角度への変換・範囲への丸め・壊れたファイル・ファイル無し
##  2. 複数のコース: セクタごとのコースを全部つくる。「次のリング」はコースごとに 1 つ。通過数は合計
##  3. リングの向き: 方位 0 = +x、90 = スピンワード。ピッチ 90 に近いと上向き。決めた向きにくぐると数え、逆は数えない
##  4. セクタを変えても、同じ帯の位置(角度の差・軸方向)なら、床からの同じ高さに来る
##  5. 出発: 最初のリングの手前(法線の軸方向の向きで決まる)。地形が高ければ、その上
##  6. 地形のコースが無ければ、今までの既定のコース(仮)へ戻る

const Race = preload("res://scripts/air_race.gd")
const FieldScript = preload("res://scripts/terrain_field.gd")

var _failed := 0
var physics: Node


class StubTerrain:
	extends RefCounted
	var list: Array = []
	var alt := 0.0

	func courses() -> Array:
		return list

	func surface_altitude(_a: float, _x: float) -> float:
		return alt


func _expect(label: String, ok: bool, got = null) -> void:
	print("  %s %s%s" % ["OK" if ok else "NG", label, "" if got == null else "  (%s)" % str(got)])
	if not ok:
		_failed += 1


func _process(_delta: float) -> bool:
	physics = root.get_node("ColonyPhysics")
	_test_load()
	_test_set()
	_test_courses()
	_test_orientation()
	_test_sector_shift()
	_test_start()
	_test_fallback()
	for d in ["user://race_course_check", "user://race_course_check_set/a", "user://race_course_check_set/b", "user://race_course_check_set"]:
		for fn in DirAccess.get_files_at(d):
			DirAccess.remove_absolute(d.path_join(fn))
		DirAccess.remove_absolute(d)
	print("\nコースのチェック: %s" % ("OK" if _failed == 0 else "NG(%d)" % _failed))
	quit(_failed)
	return true


func _write(dir: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	var f := FileAccess.open(dir.path_join("course.json"), FileAccess.WRITE)
	f.store_string(text)
	f.close()


func _course(sector: int, rings: Array, balloons := []) -> Dictionary:
	return {"sector": sector, "ring_radius": 10.0, "rings": rings, "balloons": balloons}


func _ring(angle: float, axial: float, agl := 100.0, heading := 0.0, pitch := 0.0) -> Dictionary:
	return {"angle": angle, "axial": axial, "agl": agl, "heading": heading, "pitch": pitch}


func _test_load() -> void:
	print("-- 読み込み --")
	var d := "user://race_course_check"
	var f = FieldScript.new()
	f.sector = 2
	_expect("ファイルが無ければ空", f.load_course(d + "_none").is_empty())
	_write(d, '{"ring_radius_m": 12, "rings": [{"angle_deg": -5, "axial_m": 100, "agl_m": 50, "heading_deg": 30, "pitch_deg": 10}, {"angle_deg": 99, "axial_m": 99999, "agl_m": -3, "pitch_deg": 200}, 5], "balloons": [{"angle_deg": 1, "axial_m": 2, "agl_m": 3}]}')
	var c: Dictionary = f.load_course(d)
	_expect("リングは 2 つ(数字でない要素は捨てる)・バルーンは 1 つ", c["rings"].size() == 2 and c["balloons"].size() == 1, [c["rings"].size(), c["balloons"].size()])
	_expect("角度は、セクタの中心(120°)を足した絶対の値", absf(float(c["rings"][0]["angle"]) - 115.0) < 1e-6, c["rings"][0]["angle"])
	_expect("範囲外は丸める(角度 ±30°・軸方向 ±14500・高さ 15 以上・ピッチ ±80)", absf(float(c["rings"][1]["angle"]) - 149.99) < 1e-6 and float(c["rings"][1]["axial"]) == 14500.0 and float(c["rings"][1]["agl"]) == 15.0 and float(c["rings"][1]["pitch"]) == 80.0)
	_expect("リングの半径", float(c["ring_radius"]) == 12.0)
	_write(d, '{"ring_radius_m": [1], "rings": [{"angle_deg": null, "axial_m": "x", "heading_deg": 1e999}]}')
	var c2: Dictionary = f.load_course(d)
	_expect("型が違う値(null・配列・文字列・無限大)は既定値になり、止まらない", c2["rings"].size() == 1 and float(c2["ring_radius"]) == 10.0 and float(c2["rings"][0]["heading"]) == 0.0 and float(c2["rings"][0]["angle"]) == 120.0, c2)
	_write(d, "これはJSONでない")
	_expect("壊れたファイルは空", f.load_course(d).is_empty())


## 実際の TerrainSet(フォルダの meta.json + course.json)から、コースを集める。
func _test_set() -> void:
	print("-- TerrainSet のフォルダから --")
	var base := "user://race_course_check_set"
	for item in [["b", 4], ["a", 0]]:
		var d: String = base.path_join(item[0])
		DirAccess.make_dir_recursive_absolute(d)
		var meta := {"sector": item[1], "sector_degrees": 60.0, "radius_m": 3000.0, "length_m": 30000.0, "cell_m": 10.0, "axial_cells": 2, "angle_cells": 2}
		var f := FileAccess.open(d.path_join("meta.json"), FileAccess.WRITE)
		f.store_string(JSON.stringify(meta))
		f.close()
		var hb := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]).to_byte_array()
		f = FileAccess.open(d.path_join("height.f32"), FileAccess.WRITE)
		f.store_buffer(hb)
		f.close()
		f = FileAccess.open(d.path_join("flags.u8"), FileAccess.WRITE)
		f.store_buffer(PackedByteArray([0, 0, 0, 0]))
		f.close()
		_write(d, '{"rings": [{"angle_deg": 0, "axial_m": 100, "agl_m": 80}], "balloons": [{"angle_deg": 1, "axial_m": 200, "agl_m": 60}]}')
	var ts = load("res://scripts/terrain_set.gd").new()
	_expect("フォルダから 2 枚読める", ts.load_base(base))
	var cs: Array = ts.courses()
	_expect("コースはセクタの小さい順(0, 4)", cs.size() == 2 and int(cs[0]["sector"]) == 0 and int(cs[1]["sector"]) == 4, cs.size())
	_expect("セクタ 4 のコースの角度は、240° を足した絶対値", absf(float(cs[1]["rings"][0]["angle"]) - 240.0) < 1e-6)
	var r = Race.new()
	r.load_default(physics, ts)
	_expect("load_default は、都市のコースを使う", r.course_name == "city_courses" and r.total() == 2, [r.course_name, r.total()])


func _test_courses() -> void:
	print("-- 複数のコース --")
	var st := StubTerrain.new()
	st.list = [_course(0, [_ring(0.0, -1000.0), _ring(0.0, 0.0)]), _course(4, [_ring(240.0, 500.0), _ring(240.0, 1500.0), _ring(240.0, 2500.0)])]
	var r = Race.new()
	r.build_courses(st.list, physics, st)
	_expect("リングは 5 つ・コースは 2 つ", r.total() == 5 and r.course_count == 2, [r.total(), r.course_count])
	_expect("次のリングはコースごと([0, 2])", r.next_indices() == [0, 2], r.next_indices())
	# コース 1 のリング 2 を、法線(+x)の向きに通す
	var ring: Dictionary = r.rings[2]
	var n: Vector3 = ring["normal"]
	_expect("通過 1", r.update(ring["pos"] - n * 5.0, ring["pos"] + n * 5.0) == 1)
	_expect("次のリングは [0, 3]", r.next_indices() == [0, 3], r.next_indices())
	_expect("通過数は合計", r.passed == 1 and r.remaining() == 4)


func _test_orientation() -> void:
	print("-- リングの向き --")
	var st := StubTerrain.new()
	st.list = [_course(0, [_ring(0.0, 0.0, 100.0, 0.0, 0.0), _ring(0.0, 100.0, 100.0, 90.0, 0.0), _ring(0.0, 200.0, 100.0, 0.0, 60.0)])]
	var r = Race.new()
	r.build_courses(st.list, physics, st)
	var n0: Vector3 = r.rings[0]["normal"]
	_expect("方位 0 = +x", n0.distance_to(Vector3.RIGHT) < 1e-4, n0)
	var n1: Vector3 = r.rings[1]["normal"]
	var spin: Vector3 = (physics.surface_position(0.01, 100.0, 100.0) - physics.surface_position(0.0, 100.0, 100.0)).normalized()
	_expect("方位 90 = スピンワード(角度が増える向き)", n1.distance_to(spin) < 1e-4, n1)
	var n2: Vector3 = r.rings[2]["normal"]
	var up: Vector3 = physics.up_at(r.rings[2]["pos"])
	_expect("ピッチ 60 = 上へ 60°", absf(n2.dot(up) - sin(deg_to_rad(60.0))) < 1e-4 and n2.x > 0.4, n2)
	var p: Vector3 = r.rings[0]["pos"]
	_expect("正しい向きでくぐると数える", r.update(p - n0 * 3.0, p + n0 * 3.0) == 1)
	var r2 = Race.new()
	r2.build_courses(st.list, physics, st)
	_expect("逆向きは数えない", r2.update(p + n0 * 3.0, p - n0 * 3.0) == 0)
	_expect("輪の外を通ると数えない", r2.update(p - n0 * 3.0 + Vector3(0, 0, 30), p + n0 * 3.0 + Vector3(0, 0, 30)) == 0)


func _test_sector_shift() -> void:
	print("-- セクタを変えても同じ高さ --")
	var st := StubTerrain.new()
	st.alt = 250.0
	var a = Race.new()
	a.build_courses([_course(0, [_ring(10.0, 300.0, 120.0)])], physics, st)
	var b = Race.new()
	b.build_courses([_course(4, [_ring(250.0, 300.0, 120.0)])], physics, st)
	var ra: float = sqrt(pow(a.rings[0]["pos"].y, 2) + pow(a.rings[0]["pos"].z, 2))
	var rb: float = sqrt(pow(b.rings[0]["pos"].y, 2) + pow(b.rings[0]["pos"].z, 2))
	_expect("中心軸からの距離が同じ(3000 - 250 - 120)", absf(ra - rb) < 1e-3 and absf(ra - (physics.RADIUS - 370.0)) < 1e-3, [ra, rb])


func _test_start() -> void:
	print("-- 出発 --")
	var st := StubTerrain.new()
	st.alt = 400.0
	var r = Race.new()
	r.build_courses([_course(0, [_ring(0.0, 1000.0, 50.0)])], physics, st)
	_expect("+x 向きのリングなら +x 向き・600 m 手前", float(r.start["heading"]) == 1.0 and absf(float(r.start["axial"]) - 400.0) < 1e-6, r.start)
	_expect("地形の上 100 m より下げない(400 + 100)", float(r.start["altitude"]) >= 500.0, r.start["altitude"])
	var r2 = Race.new()
	r2.build_courses([_course(0, [_ring(0.0, 1000.0, 50.0, 180.0)])], physics, st)
	_expect("-x 向きのリングなら -x 向き・手前は +x 側", float(r2.start["heading"]) == -1.0 and absf(float(r2.start["axial"]) - 1600.0) < 1e-6, r2.start)
	var r3 = Race.new()
	r3.build_courses([_course(0, [_ring(0.0, 0.0)]), _course(4, [_ring(240.0, 0.0)])], physics, st, 4)
	_expect("希望のセクタ(4)のコースから出る", absf(float(r3.start["angle"]) - 240.0) < 1e-6, r3.start)


func _test_fallback() -> void:
	print("-- 設定が無いとき --")
	var st := StubTerrain.new()
	var r = Race.new()
	r.load_default(physics, st)
	_expect("地形のコースが無ければ仮のコース", r.course_name == "sample_line" or r.total() > 0, r.course_name)
