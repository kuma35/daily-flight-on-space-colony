extends SceneTree
## JP: 円筒の両端の壁(`colony_shell.gd` の `_build_end_caps`)の検査(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/end_cap_check.gd
##
## 高度(床からの高さ = 半径 3000 m − 軸からの距離)で色が決まる: 〜1300 m は森の緑、1300〜2500 m は岩肌の茶、2500 m 以上は灰(構造体)。
## 位置は x = ±15000(飛行の端の壁の衝突と同じ)、法線は円筒の内側向き。
## 描画はしない(色・位置の数値だけ)。

var ShellScript = null         # ColonyPhysics(Autoload)を使うので、preload でなく実行時に load する

var _failed := 0
var _shell: Node3D


func _initialize() -> void:
	ShellScript = load("res://scripts/colony_shell.gd")
	_shell = Node3D.new()
	_shell.set_script(ShellScript)
	root.add_child(_shell)


func _process(_delta: float) -> bool:
	_check()
	print("端の壁チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)
	return true


func _expect(label: String, got, want) -> void:
	var ok: bool = got == want
	if not ok:
		_failed += 1
	print("%s %s%s" % ["OK " if ok else "NG ", label, "" if ok else "  (got %s, want %s)" % [str(got), str(want)]])


func _close(a: Color, b: Color) -> bool:
	return absf(a.r - b.r) < 0.01 and absf(a.g - b.g) < 0.01 and absf(a.b - b.b) < 0.01


## 高度 altitude の帯の色。リングの半径の間(リング k と k + 1 の間)にある高度は、2 本のリングの色が同じなら、その色(同じ色の帯)。
func _band_color(arrays: Array, altitude: float) -> Color:
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var cols: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var row: int = ShellScript.END_CAP_SEGMENTS + 1
	var r := 3000.0 - altitude
	for k in verts.size() / row - 1:
		var r0 := Vector2(verts[k * row].y, verts[k * row].z).length()
		var r1 := Vector2(verts[(k + 1) * row].y, verts[(k + 1) * row].z).length()
		if r <= r0 and r >= r1 and not is_equal_approx(r0, r1) and _close(cols[k * row], cols[(k + 1) * row]):
			return cols[k * row]
	return Color(-1, -1, -1)


func _check() -> void:
	print("[両端の壁]")
	var plus: MeshInstance3D = _shell.get_node_or_null("EndCapPlus")
	var minus: MeshInstance3D = _shell.get_node_or_null("EndCapMinus")
	_expect("両端の壁(EndCapPlus / EndCapMinus)がある", plus != null and minus != null, true)
	if plus == null or minus == null:
		return
	var ap := plus.mesh.surface_get_arrays(0)
	var am := minus.mesh.surface_get_arrays(0)
	var vp: PackedVector3Array = ap[Mesh.ARRAY_VERTEX]
	var vm: PackedVector3Array = am[Mesh.ARRAY_VERTEX]
	var off: float = ShellScript.END_CAP_OFFSET
	_expect("位置は x = +15001 / −15001(端 ±15000 の 1 m 外。地形のスカートと重ならない)", [vp[0].x, vm[0].x], [15000.0 + off, -15000.0 - off])
	var np: PackedVector3Array = ap[Mesh.ARRAY_NORMAL]
	var nm: PackedVector3Array = am[Mesh.ARRAY_NORMAL]
	_expect("法線は、円筒の内側向き(+端は −X、−端は +X)", (np[0] - Vector3(-1, 0, 0)).length() < 1e-3 and (nm[0] - Vector3(1, 0, 0)).length() < 1e-3, true)
	var forest: Color = ShellScript.END_FOREST_COLOR
	var rock: Color = ShellScript.END_ROCK_COLOR
	var gray: Color = ShellScript.END_STRUCTURE_COLOR
	_expect("高度 700 m(森林限界の下)は森の緑", _close(_band_color(ap, 700.0), forest), true)
	_expect("高度 1250 m(森林限界の直前)も森の緑", _close(_band_color(ap, 1250.0), forest), true)
	_expect("高度 1350 m(森林限界の直後)は岩肌の茶", _close(_band_color(ap, 1350.0), rock), true)
	_expect("高度 2450 m(構造体の直前)も岩肌の茶", _close(_band_color(ap, 2450.0), rock), true)
	_expect("高度 2550 m 以上(2800 m)は灰色(構造体)", _close(_band_color(ap, 2550.0), gray) and _close(_band_color(ap, 2800.0), gray), true)
	_expect("森の緑は、緑が赤より強い", forest.g > forest.r and forest.g > forest.b, true)
	_expect("岩肌は、赤が青より強い(茶)", rock.r > rock.b, true)
	_expect("構造体は、ほぼ無彩色(灰色)", absf(gray.r - gray.g) < 0.05 and absf(gray.g - gray.b) < 0.05, true)
	_expect("境の高度: 森林限界 1300 m、構造体 2500 m", [ShellScript.FOREST_LINE_ALTITUDE, ShellScript.STRUCTURE_ALTITUDE], [1300.0, 2500.0])
	# 境目(同じ高度のリングを 2 本)で、色が変わる
	var colors: PackedColorArray = ap[Mesh.ARRAY_COLOR]
	var row: int = ShellScript.END_CAP_SEGMENTS + 1
	_expect("森林限界のリングの前後で、緑 → 茶に変わる", _close(colors[1 * row], forest) and _close(colors[2 * row], rock), true)
	_expect("構造体のリングの前後で、茶 → 灰に変わる", _close(colors[3 * row], rock) and _close(colors[4 * row], gray), true)
