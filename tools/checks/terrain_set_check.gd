extends SceneTree
## JP: 複数の陸の地形(scripts/terrain_set.gd)の検査(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/terrain_set_check.gd
##
## 合成した 2 枚(セクタ 0 とセクタ 4)で、次を確かめる:
##  1. セクタの判定(`sector_at`。角度の巻き戻し・境界)
##  2. 地面の高さが、角度のセクタの地形から引かれる(どの地形にも入らない所は 0)
##  3. セクタの重複は、後のものを読まない(`load_base` の経路は、フォルダが要るので、ここでは `add_field` で作る)
##  4. 地形が無いフォルダでは false(エラーなし)
## `class_name` は、`--script` では認識されないので、preload を使う。

const FieldScript = preload("res://scripts/terrain_field.gd")
const SetScript = preload("res://scripts/terrain_set.gd")

var _failed := 0


func _initialize() -> void:
	var set = SetScript.new()
	set.add_field(_field(0, 100.0))
	set.add_field(_field(4, 50.0))
	print("[セクタの判定]")
	_expect("角度 0 → セクタ 0", SetScript.sector_at(0.0), 0)
	_expect("角度 29.9 → セクタ 0、30.1 → セクタ 1", [SetScript.sector_at(29.9), SetScript.sector_at(30.1)], [0, 1])
	_expect("角度 -29.9 → セクタ 0、-30.1 → セクタ 5", [SetScript.sector_at(-29.9), SetScript.sector_at(-30.1)], [0, 5])
	_expect("角度 240 → セクタ 4、360 + 240 → セクタ 4(巻き戻し)", [SetScript.sector_at(240.0), SetScript.sector_at(600.0)], [4, 4])
	print("\n[地面の高さ]")
	_expect("セクタ 0 の中(角度 0、軸方向 0)は 100 m", set.ground_altitude(0.0, 0.0), 100.0)
	_expect("セクタ 4 の中(角度 240)は 50 m", set.ground_altitude(240.0, 0.0), 50.0)
	_expect("地形のないセクタ 2(角度 120)は 0", set.ground_altitude(120.0, 0.0), 0.0)
	_expect("窓のセクタ 1(角度 60)は 0", set.ground_altitude(60.0, 0.0), 0.0)
	var physics: Node = root.get_node("ColonyPhysics")
	_expect("世界座標から(セクタ 4 の位置)も 50 m", absf(set.ground_at(physics.surface_position(240.0, 100.0, 10.0)) - 50.0) < 1e-3, true)
	_expect("has_sector / field_for_sector", [set.has_sector(0), set.has_sector(2), set.has_sector(4), set.field_for_sector(2) == null], [true, false, true, true])
	print("\n[読み込み]")
	var empty = SetScript.new()
	_expect("フォルダが無ければ false(エラーなし)", empty.load_base("user://terrain/__none__"), false)
	_expect("フォルダはあるが地形が無ければ false", empty.load_base("res://tools"), false)
	print("地形セットチェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)


## 軸方向 60 セル・角度 12 セルで、一様な高さ h の地形。
func _field(sector: int, h: float):
	var n := 60 * 12
	var heights := PackedFloat32Array()
	var flags := PackedByteArray()
	heights.resize(n)
	flags.resize(n)
	for i in n:
		heights[i] = h
		flags[i] = FieldScript.FLAG_COVERED
	var f = FieldScript.new()
	f.set_arrays(sector, 60, 12, heights, flags)
	return f


func _expect(label: String, got, want) -> void:
	var ok: bool = got == want
	if not ok:
		_failed += 1
	print("%s %s%s" % ["OK " if ok else "NG ", label, "" if ok else "  (got %s, want %s)" % [str(got), str(want)]])
