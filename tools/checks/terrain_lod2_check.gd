extends SceneTree
## JP: 地形の建物の LOD2 差し替え(scripts/terrain_lod2.gd と colony_props.gd)の検査(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/terrain_lod2_check.gd
##
## 1. 合成したデータの読み込み(正しい・行がずれている・壊れたメッシュ・無い)と、置く変換
## 2. 利用者のデータ(user://terrain/kurashiki/lod2/)があれば、全棟が表の行と合い、メッシュの大きさ・位置が箱と大きく違わない
## 3. 飛行の場面で、「建物の詳細(LOD2)」の切り替え(詳細版 ↔ 箱)が効く(利用者のデータがあるときだけ)
## `class_name` は `--script` では認識されないので、preload を使う。

const Buildings = preload("res://scripts/terrain_buildings.gd")
const Lod2 = preload("res://scripts/terrain_lod2.gd")
const DIR := "user://terrain_lod2_check"

var _failed := 0
var _physics: Node
var _scene: Node
var _frames := 0


func _initialize() -> void:
	root.get_node("UiState").start_mode = 0                      # 利用者の ui.cfg の「出発」(滑走路)に依らない(空中の出発で検査する)
	_physics = root.get_node("ColonyPhysics")
	_test_synthetic()
	_test_user_data()
	if _has_user_lod2():
		root.get_node("UiState").cfg_path = "user://ui_check.cfg"      # 利用者の保存(ui.cfg)を触らない
		_scene = load("res://scenes/f16.tscn").instantiate()
		root.add_child(_scene)
	else:
		_finish()


func _expect(label: String, got, want) -> void:
	var ok: bool = got == want
	if not ok:
		_failed += 1
	print("%s %s%s" % ["OK " if ok else "NG ", label, "" if ok else "  (got %s, want %s)" % [str(got), str(want)]])


func _has_user_lod2() -> bool:
	return FileAccess.file_exists("user://terrain/kurashiki/lod2/lod2.json") and FileAccess.file_exists("user://terrain/kurashiki/buildings.f32")


func _table(rows: PackedFloat32Array):
	var t = Buildings.new()
	t.set_data(rows)
	return t


func _write(name: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR))
	var f := FileAccess.open(DIR.path_join(name), FileAccess.WRITE)
	f.store_string(text)
	f.close()


func _cleanup() -> void:
	for n in ["lod2.json"]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(DIR.path_join(n)))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(DIR))


func _building(row: int, a: float, width: float, positions: Array) -> Dictionary:
	return {"name": "t%d" % row, "row": row, "a": a, "width": width, "depth": 10.0, "height": 20.0, "theta": 0.0,
		"parts": [{"image": "", "positions": positions, "uvs": [0, 0, 1, 0, 0, 1], "indices": [0, 1, 2]}]}


func _building_sink(row: int, a: float, width: float, positions: Array, sink) -> Dictionary:
	var b := _building(row, a, width, positions)
	b["sink_m"] = sink
	return b


func _test_synthetic() -> void:
	print("\n[合成データ]")
	var table = _table(PackedFloat32Array([
		0.0, 0.0, 100.0, 20.0, 10.0, 30.0, 0.0, 0.0, 0.0,
		500.0, 2.0, 50.0, 12.0, 8.0, 15.0, 90.0, 1.0, 9.0,
	]))
	var tri := [0, 0, 0, 5, 0, 0, 0, 5, 0]
	var data := {"version": 1, "buildings": [
		_building(1, 500.0, 12.0, tri),            # 合う
		_building(0, 3.0, 20.0, tri),              # a が 3 m ずれている → 捨てる
		_building(7, 0.0, 20.0, tri),              # 行が無い → 捨てる
		_building(0, 0.0, 20.0, [0, 0, 0, 5, 0]),  # 頂点が足りない → 捨てる
	]}
	_write("lod2.json", JSON.stringify(data))
	var l = Lod2.new()
	_expect("読み込める", l.load(DIR, table), true)
	_expect("合う 1 棟だけ残る", l.count(), 1)
	_expect("差し替える行", l.rows.has(1) and l.rows.size() == 1, true)
	_expect("画像のない部品は、テクスチャ無し(ゲームは箱と同じ材質で描く)", l.buildings[0].parts[0].texture == null, true)
	var tf: Transform3D = l.transform_of(_physics, 0.0, table, l.buildings[0])
	_expect("置く位置 = 箱の底の中心の、箱と同じ量(段差 9 m → SINK_MIN〜SINK_MAX に丸めて %.0f m)下" % minf(9.0, Buildings.SINK_MAX), tf.origin.distance_to(_physics.surface_position(2.0, 500.0, 50.0 - minf(9.0, Buildings.SINK_MAX))) < 0.01, true)
	var box_tf: Transform3D = _physics.surface_transform(2.0, 500.0, 50.0)
	_expect("向きは箱と同じ座標系(x = スピンワード、z = −軸方向)", tf.basis.is_equal_approx(box_tf.basis), true)
	# 個別調整 sink_m: 上書き・範囲(0〜40 m)に丸める・数値でないものは無視(規則の値)
	var adj := {"version": 1, "buildings": [
		_building_sink(1, 500.0, 12.0, tri, 5.0),
	]}
	_write("lod2.json", JSON.stringify(adj))
	var la = Lod2.new()
	la.load(DIR, table)
	_expect("sink_m = 5 は、そのまま使う(規則の値 6 m ではなく)", is_equal_approx(la.sink_for(table, 1), 5.0), true)
	var tfa: Transform3D = la.transform_of(_physics, 0.0, table, la.buildings[0])
	_expect("sink_m の位置: 床の 5 m 下", tfa.origin.distance_to(_physics.surface_position(2.0, 500.0, 50.0 - 5.0)) < 0.01, true)
	_write("lod2.json", JSON.stringify({"version": 1, "buildings": [_building_sink(1, 500.0, 12.0, tri, 100.0)]}))
	var lb = Lod2.new()
	lb.load(DIR, table)
	_expect("sink_m = 100 は、上限 40 m に丸める", is_equal_approx(lb.sink_for(table, 1), Lod2.SINK_M_MAX), true)
	_write("lod2.json", JSON.stringify({"version": 1, "buildings": [_building_sink(1, 500.0, 12.0, tri, "abc")]}))
	var lc = Lod2.new()
	lc.load(DIR, table)
	_expect("sink_m が数値でない → 無視して、規則の値(段差 9 → %.0f m)" % minf(9.0, Buildings.SINK_MAX), is_equal_approx(lc.sink_for(table, 1), minf(9.0, Buildings.SINK_MAX)), true)
	_test_image_paths(table, tri)
	_write("lod2.json", "壊れている")
	_expect("壊れた JSON → false", Lod2.new().load(DIR, table), false)
	_cleanup()
	_expect("ファイルが無い → false", Lod2.new().load(DIR, table), false)


## 画像のパス: 市ごとのサブフォルダ(`toyohashi/tex0001.png`)・平らな名前(旧い形)を読める。`..`・絶対パスで、lod2/ の外の画像を読まない。
func _test_image_paths(table, tri: Array) -> void:
	print("\n[画像のパス(市ごとのサブフォルダ)]")
	_expect("safe_rel: サブフォルダはそのまま", Lod2.safe_rel("toyohashi/tex0001.jpg"), "toyohashi/tex0001.jpg")
	_expect("safe_rel: 平らな名前はそのまま", Lod2.safe_rel("tex0001.jpg"), "tex0001.jpg")
	_expect("safe_rel: .. は捨てる(外へ出られない)", Lod2.safe_rel("../x.jpg"), "x.jpg")
	_expect("safe_rel: 途中の .. と . と空も捨てる", Lod2.safe_rel("a/../b//./c.jpg"), "a/b/c.jpg")
	_expect("safe_rel: 絶対パスはファイル名だけ", Lod2.safe_rel("/etc/passwd.jpg"), "passwd.jpg")
	_expect("safe_rel: ドライブ名・バックスラッシュはファイル名だけ", Lod2.safe_rel("C:\\x\\y.jpg"), "y.jpg")
	var img := Image.create(4, 4, false, Image.FORMAT_RGB8)
	img.fill(Color(1, 0, 0))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR.path_join("sub")))
	img.save_png(DIR.path_join("sub/tex0001.png"))
	img.save_png(DIR.path_join("tex0002.png"))
	img.save_png("user://evil_lod2_check.png")                         # lod2/ の外(DIR の 1 つ上)にある画像
	var parts := []
	for im in ["sub/tex0001.png", "tex0002.png", "../evil_lod2_check.png"]:
		parts.append({"image": im, "positions": tri, "uvs": [0, 0, 1, 0, 0, 1], "indices": [0, 1, 2]})
	var b := _building(1, 500.0, 12.0, tri)
	b["parts"] = parts
	_write("lod2.json", JSON.stringify({"version": 1, "buildings": [b]}))
	var l = Lod2.new()
	_expect("画像つきの建物を読める", l.load(DIR, table), true)
	var p0 = l.buildings[0].parts
	_expect("サブフォルダの画像(sub/tex0001.png)を読める", p0[0].texture != null, true)
	_expect("平らな名前の画像(tex0002.png。旧い形)を読める", p0[1].texture != null, true)
	_expect("../ で lod2/ の外の画像は読まない", p0[2].texture == null, true)
	for f in ["sub/tex0001.png", "tex0002.png"]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(DIR.path_join(f)))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(DIR.path_join("sub")))
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://evil_lod2_check.png"))


func _test_user_data() -> void:
	print("\n[利用者のデータ(倉敷)]")
	if not _has_user_lod2():
		print("(無いので飛ばす)")
		return
	var table = Buildings.new()
	_expect("表を読める", table.load("user://terrain/kurashiki"), true)
	var l = Lod2.new()
	_expect("LOD2 を読める", l.load("user://terrain/kurashiki/lod2", table), true)
	var parsed = JSON.parse_string(FileAccess.get_file_as_string("user://terrain/kurashiki/lod2/lod2.json"))
	_expect("lod2.json の全棟が表の行と合う(捨てられていない)", l.count(), parsed["buildings"].size())
	for b in l.buildings:
		var o: int = int(b.row) * table.STRIDE
		var w: float = table.data[o + 3]
		var d: float = table.data[o + 4]
		var h: float = table.data[o + 5]
		var lo := Vector3(INF, INF, INF)
		var hi := Vector3(-INF, -INF, -INF)
		var finite := true
		for p in b.parts:
			var arr: Array = p.mesh.surface_get_arrays(0)
			for v in arr[Mesh.ARRAY_VERTEX]:
				finite = finite and is_finite(v.x) and is_finite(v.y) and is_finite(v.z)
				lo = lo.min(v)
				hi = hi.max(v)
		var c := (lo + hi) * 0.5
		var ext := hi - lo
		var big := maxf(w, d)
		var glow_ok := true
		for p in b.parts:
			glow_ok = glow_ok and ((p.texture == null) == (p.glow == null))
		_expect("%s: 画像のある部品には、発光用(明暗だけ)のテクスチャがある" % b.name, glow_ok, true)
		_expect("%s: 頂点が有限" % b.name, finite, true)
		_expect("%s: 底が 0(最も低い点)" % b.name, absf(lo.y) < 0.01, true)
		_expect("%s: 水平の中心が箱の中心の近く(%.1f, %.1f m)" % [b.name, c.x, c.z], absf(c.x) < big * 0.4 + 3.0 and absf(c.z) < big * 0.4 + 3.0, true)
		_expect("%s: 水平の広がりが箱と大きく違わない(%.0f×%.0f m、箱 %.0f×%.0f)" % [b.name, ext.x, ext.z, w, d], maxf(ext.x, ext.z) < (w + d) * 1.2 + 5.0 and maxf(ext.x, ext.z) > big * 0.5, true)
		_expect("%s: 高さが箱と大きく違わない(%.1f m、箱 %.1f)" % [b.name, ext.y, h], absf(ext.y - h) < h * 0.4 + 3.0, true)


func _physics_process(_delta: float) -> bool:
	if _scene == null:
		return false
	_frames += 1
	if _frames == 10:
		_test_toggle()
		_finish()
	return false


func _test_toggle() -> void:
	print("\n[切り替え(飛行の場面)]")
	var ui: Node = root.get_node("UiState")
	var nodes: Array = _scene.find_children("Sector*_Lod2", "Node3D", true, false)
	var boxes: Array = _scene.find_children("Sector*_Lod2Boxes", "MultiMeshInstance3D", true, false)
	_expect("詳細版のノードがある(倉敷の LOD2)", nodes.size() >= 1, true)
	_expect("箱のノードがある(同じ建物の箱)", boxes.size() >= 1, true)
	ui.set_building_detail(true)
	_expect("ON: 詳細版が見える", nodes[0].visible, true)
	_expect("ON: 箱は隠れる", boxes[0].visible, false)
	ui.set_building_detail(false)
	_expect("OFF: 詳細版は隠れる", nodes[0].visible, false)
	_expect("OFF: 箱が見える", boxes[0].visible, true)
	ui.set_building_detail(true)
	_expect("ON に戻す: 詳細版が見える", nodes[0].visible, true)
	var inst: MultiMesh = boxes[0].multimesh
	_expect("箱の数 = 詳細版の建物数", inst.instance_count, nodes[0].get_child_count())


func _finish() -> void:
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://ui_check.cfg"))
	print("LOD2 チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)
