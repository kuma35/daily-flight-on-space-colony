extends SceneTree
## JP: コース作成モード(メニューの「コースを作る」。`scripts/course_maker.gd`)の検査(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/course_make_check.gd
##
##  1. normalize: 範囲への丸め・壊れた要素の破棄(`tools/plateau/course_editor.py` の normalize と同じ)。Python が使えれば、同じ入力で結果を突き合わせる
##  2. ground_hit: 平らな床・丘・始点が地面の中・届かない、のそれぞれで、地面へのレイが正しい点を返す(合成の地形)
##  3. 往復: ファイルの値 → `TerrainField.load_course` → `world_pos`・`ring_normal` が、置いた位置・向きに戻る。`heading_of` は `ring_normal` の逆
##  4. 置く・取り消す・全て消す: 実際の TerrainSet(一時フォルダ)で、ファイル(ライブラリと枠)が書かれ、読み直した地形(`field.course`)に反映される。
##     書けないとき(枠が無い)は、置かない。枠がライブラリへのリンクのとき(2 回目以降)も、同じ内容になる
##  5. 既定の高さ・向き: ビークルの高度にそろう(地面が高ければ agl は小さく、15 m 以上)。向き = カメラの前方の方位

const MakerScript = preload("res://scripts/course_maker.gd")
const FieldScript = preload("res://scripts/terrain_field.gd")
const SetScript = preload("res://scripts/terrain_set.gd")

const BASE := "user://course_make_check"

var _failed := 0
var phys: Node


func _expect(label: String, ok: bool, got = null) -> void:
	print("  %s %s%s" % ["OK" if ok else "NG", label, "" if got == null else "  (%s)" % str(got)])
	if not ok:
		_failed += 1


func _tab() -> InputEventAction:
	var e := InputEventAction.new()
	e.action = &"course_kind"
	e.pressed = true
	return e


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	phys = root.get_node("ColonyPhysics")
	_test_normalize()
	_test_ground_hit()
	_test_roundtrip()
	await _test_place_undo_clear()
	_cleanup(BASE)
	print("\nコース作成チェック: %s" % ("OK" if _failed == 0 else "NG(%d)" % _failed))
	quit(0 if _failed == 0 else 1)


# --- 補助 ------------------------------------------------------------------------------------------------------

class StubTerrain:
	extends RefCounted
	## 平らな床(0 m)に、角度 a0 付近の丘(高さ hill_h、半径 hill_r(度))を足した地形。
	var hill_angle := 0.0
	var hill_h := 0.0
	var hill_r := 2.0
	var phys: Node

	func surface_altitude(angle: float, _axial: float) -> float:
		return hill_h * maxf(0.0, 1.0 - absf(angle - hill_angle) / hill_r) if hill_h > 0.0 else 0.0

	func surface_at(pos: Vector3) -> float:
		return surface_altitude(phys.angle_deg_at(pos), pos.x)


func _cleanup(d: String) -> void:
	for sub in DirAccess.get_directories_at(d):
		_cleanup(d.path_join(sub))
	for fn in DirAccess.get_files_at(d):
		DirAccess.remove_absolute(d.path_join(fn))
	DirAccess.remove_absolute(d)


func _write(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()


# --- 1 ---------------------------------------------------------------------------------------------------------

func _test_normalize() -> void:
	print("-- 1. normalize --")
	var raw := '{"ring_radius_m": 500, "rings": [{"angle_deg": 99, "axial_m": 99999, "agl_m": -3, "heading_deg": 190, "pitch_deg": 200}, 5, {"angle_deg": null, "axial_m": "x"}], "balloons": [{"angle_deg": 1, "axial_m": 2.04, "agl_m": 3000}]}'
	var n: Dictionary = MakerScript.normalize(JSON.parse_string(raw), "t")
	_expect("リング 2・バルーン 1(数でない要素は捨てる)", n["rings"].size() == 2 and n["balloons"].size() == 1, [n["rings"].size(), n["balloons"].size()])
	_expect("半径は 100 に丸める", float(n["ring_radius_m"]) == 100.0)
	var r0: Dictionary = n["rings"][0]
	_expect("角度 ±30・軸方向 ±14500・高さ 15〜2000・ピッチ ±80・方位は -180〜180", float(r0["angle_deg"]) == 30.0 and float(r0["axial_m"]) == 14500.0 and float(r0["agl_m"]) == 15.0 and float(r0["pitch_deg"]) == 80.0 and float(r0["heading_deg"]) == -170.0, r0)
	_expect("バルーンの高さは 2000 に丸める・軸方向は 0.1 m 単位", float(n["balloons"][0]["agl_m"]) == 2000.0 and float(n["balloons"][0]["axial_m"]) == 2.0, n["balloons"][0])
	_expect("壊れた JSON(辞書でない)は、空のコース", MakerScript.normalize(5)["rings"].is_empty())
	# Python(course_editor.py の normalize)と同じ結果か(python3 があれば)
	var tmp := BASE.path_join("normalize_in.json")
	_write(tmp, raw)
	var py := "import sys,json; sys.path.insert(0,'tools/plateau'); import course_editor as c; print(json.dumps(c.normalize(json.load(open(sys.argv[1])),'t'),sort_keys=True))"
	var out: Array = []
	var code := OS.execute("python3", ["-I", "-c", py, ProjectSettings.globalize_path(tmp)], out, true)
	if code != 0 or out.is_empty():
		print("  -- python3 が使えない(または course_editor.py が読めない)ので、突き合わせは飛ばす(終了コード %d: %s)" % [code, str(out).right(300)])
		return
	var want = JSON.parse_string(str(out[0]))
	var mine = JSON.parse_string(JSON.stringify(n))                                      # 数を同じ型(float)にそろえてから比べる
	var same: bool = want != null and JSON.stringify(want, "", true) == JSON.stringify(mine, "", true)
	_expect("Python の normalize と同じ結果", same, "" if same else [str(out[0]).substr(0, 200), JSON.stringify(n, "", true).substr(0, 200)])


# --- 2 ---------------------------------------------------------------------------------------------------------

func _test_ground_hit() -> void:
	print("-- 2. 地面へのレイ --")
	var t := StubTerrain.new()
	t.phys = phys
	var p0: Vector3 = phys.surface_position(0.0, 0.0, 300.0)                    # 足元の真上 300 m
	var down: Vector3 = (phys.surface_position(0.0, 0.0, 0.0) - p0).normalized()   # 真下
	var h: Dictionary = MakerScript.ground_hit(phys, t, p0, down)
	_expect("平らな床: 真下 300 m で当たる(高さ 0)", not h.is_empty() and absf(phys.altitude_at(h["pos"])) < 0.05 and absf(float(h["ground"])) < 1e-6, h.get("ground"))
	_expect("当たった点の角度・軸方向", not h.is_empty() and absf(float(h["angle"])) < 0.01 and absf(float(h["axial"])) < 0.1)
	t.hill_angle = 0.0
	t.hill_h = 80.0
	t.hill_r = 3.0
	var h2: Dictionary = MakerScript.ground_hit(phys, t, p0, down)
	_expect("丘の頂上(80 m)の真上から: 高さ 80 m で当たる", not h2.is_empty() and absf(phys.altitude_at(h2["pos"]) - 80.0) < 0.2 and absf(float(h2["ground"]) - 80.0) < 0.2, [h2.get("ground")])
	var short: Dictionary = MakerScript.ground_hit(phys, t, p0, down, 100.0)
	_expect("届かなければ {}", short.is_empty())
	var inside: Vector3 = phys.surface_position(0.0, 0.0, 40.0)
	_expect("始点がすでに地面の中なら {}", MakerScript.ground_hit(phys, t, inside, down).is_empty())
	var slant: Vector3 = (phys.surface_position(1.0, 400.0, 0.0) - p0).normalized()
	var h3: Dictionary = MakerScript.ground_hit(phys, t, p0, slant)
	_expect("斜めのレイでも、地面(丘の斜面)の上の点を返す", not h3.is_empty() and absf(phys.altitude_at(h3["pos"]) - float(h3["ground"])) < 0.2, h3.get("ground"))
	_expect("地形なし(null)は {}", MakerScript.ground_hit(phys, null, p0, down).is_empty())


# --- 3 ---------------------------------------------------------------------------------------------------------

func _test_roundtrip() -> void:
	print("-- 3. ファイル ⇔ 世界の往復 --")
	var t := StubTerrain.new()
	t.phys = phys
	t.hill_angle = 118.0
	t.hill_h = 60.0
	t.hill_r = 4.0
	var rel := -2.5
	var angle := 120.0 + rel
	var axial := 1234.5
	var agl := 90.0
	var wp: Vector3 = MakerScript.world_pos(phys, t, angle, axial, agl)
	_expect("世界の位置の高さ = 地面 + agl", absf(phys.altitude_at(wp) - (t.surface_altitude(angle, axial) + agl)) < 0.01)
	var alt: float = phys.altitude_at(wp)
	for hd in [0.0, 37.0, 90.0, -120.0, 180.0]:
		for pt in [0.0, 25.0, -40.0]:
			var n: Vector3 = MakerScript.ring_normal(phys, wp, angle, axial, alt, hd, pt)
			var back: float = MakerScript.heading_of(phys, wp, angle, axial, alt, n, Vector3.RIGHT)
			var ok: bool = absf(wrapf(back - hd, -180.0, 180.0)) < 0.01
			if not ok:
				_expect("heading_of は ring_normal の逆(方位 %.0f・ピッチ %.0f)" % [hd, pt], false, back)
				return
	_expect("heading_of は ring_normal の逆(方位 5 通り × ピッチ 3 通り)", true)
	_expect("真上を向くと水平成分が無いので、fallback の向きを使う", absf(MakerScript.heading_of(phys, wp, angle, axial, alt, phys.up_at(wp), Vector3.RIGHT)) < 0.01)
	# ファイル → TerrainField.load_course(絶対の角度)→ 同じ位置
	var d := BASE.path_join("rt")
	var e: Dictionary = MakerScript.make_entry(rel, axial, agl, 37.0, 25.0, true)
	_write(d.path_join("course.json"), JSON.stringify({"ring_radius_m": 10.0, "rings": [e], "balloons": []}))
	var f = FieldScript.new()
	f.sector = 2
	var c: Dictionary = f.load_course(d)
	var r: Dictionary = c["rings"][0]
	var wp2: Vector3 = MakerScript.world_pos(phys, t, float(r["angle"]), float(r["axial"]), float(r["agl"]))
	_expect("load_course 経由で、元の世界の位置に戻る", wp2.distance_to(wp) < 0.2, wp2.distance_to(wp))
	var n1: Vector3 = MakerScript.ring_normal(phys, wp, angle, axial, alt, 37.0, 25.0)
	var n2: Vector3 = MakerScript.ring_normal(phys, wp2, float(r["angle"]), float(r["axial"]), phys.altitude_at(wp2), float(r["heading"]), float(r["pitch"]))
	_expect("リングの法線も戻る(0.1° 以内)", rad_to_deg(n1.angle_to(n2)) < 0.1, rad_to_deg(n1.angle_to(n2)))


# --- 4・5 ------------------------------------------------------------------------------------------------------

func _make_terrain(base: String, name: String, sector: int) -> void:
	var d := base.path_join(name)
	DirAccess.make_dir_recursive_absolute(d)
	var meta := {"sector": sector, "sector_degrees": 60.0, "radius_m": 3000.0, "length_m": 30000.0, "cell_m": 10.0, "axial_cells": 2, "angle_cells": 2}
	_write(d.path_join("meta.json"), JSON.stringify(meta))
	var f := FileAccess.open(d.path_join("height.f32"), FileAccess.WRITE)
	f.store_buffer(PackedFloat32Array([0.0, 0.0, 0.0, 0.0]).to_byte_array())
	f.close()
	f = FileAccess.open(d.path_join("flags.u8"), FileAccess.WRITE)
	f.store_buffer(PackedByteArray([0, 0, 0, 0]))
	f.close()


class FakeBody:
	extends Node3D


func _test_place_undo_clear() -> void:
	print("-- 4・5. 置く・取り消す・全て消す --")
	var slot_base := BASE.path_join("terrain")
	var lib_base := BASE.path_join("library")
	_make_terrain(slot_base, "cityA", 0)
	DirAccess.make_dir_recursive_absolute(lib_base.path_join("cityA"))             # ライブラリ(正本)
	var ts = SetScript.new()
	_expect("地形(セクタ 0)を読める", ts.load_base(slot_base))
	phys.terrain = ts
	var body := FakeBody.new()
	root.add_child(body)
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.current = true
	var maker = MakerScript.new()
	root.add_child(maker)
	maker.library_base = lib_base
	maker.setup(null, func() -> Node: return body, phys)
	# 体(ビークル): 足元の真上 250 m、+x(軸方向)を向く。カメラは真下を見る
	body.global_position = phys.surface_position(0.0, 500.0, 250.0)
	var up: Vector3 = phys.up_at(body.global_position)
	body.global_transform = Transform3D(Basis.looking_at(Vector3.RIGHT, up), body.global_position)
	cam.global_transform = Transform3D(Basis.looking_at(-up, Vector3.RIGHT), body.global_position)
	maker.set_active(true)
	await process_frame
	maker._update_hit()
	_expect("真下の地面を狙える(角度 0°・軸方向 500 m)", not maker._hit.is_empty() and absf(float(maker._hit["angle"])) < 0.01 and absf(float(maker._hit["axial"]) - 500.0) < 1.0 and maker._hit["field"] != null)
	var v: Dictionary = maker._preview_values()
	_expect("既定の高さ = ビークルの高度(250 m)− 地面(0 m)", absf(float(v["agl"]) - 250.0) < 0.5, v.get("agl"))
	# 向き: カメラを +x(軸方向)へ向けると、方位 0
	cam.global_transform = Transform3D(Basis.looking_at(Vector3.RIGHT, up), body.global_position + up * 0.0)
	maker._update_hit()
	maker.nudge_yaw(0.0)
	cam.global_transform = Transform3D(Basis.looking_at((Vector3.RIGHT - up * 0.5).normalized(), up), body.global_position)
	maker._update_hit()
	v = maker._preview_values()
	_expect("方位の既定 = 見ている向き(+x → 0°)", absf(float(v["heading"])) < 1.0, v.get("heading"))
	maker.nudge_yaw(30.0)
	maker.nudge_height(-100.0)
	maker.nudge_pitch(10.0)
	v = maker._preview_values()
	_expect("ずれ: 方位 +30°・高さ −100 m・ピッチ +10°", absf(float(v["heading"]) - 30.0) < 1.0 and absf(float(v["agl"]) - 150.0) < 1.0 and absf(float(v["pitch"]) - 10.0) < 0.01, v)
	# 高さの下限(15 m)
	maker.nudge_height(-1000.0)
	_expect("高さは 15 m 未満にならない", absf(float(maker._preview_values()["agl"]) - 15.0) < 0.01)
	maker.nudge_height(5000.0)
	_expect("高さは 2000 m を超えない・戻すキーがすぐ効く(範囲の外へ溜めない)", absf(float(maker._preview_values()["agl"]) - 2000.0) < 0.01)
	maker.nudge_height(-10.0)
	_expect("上限から 10 m 戻すと 1990 m", absf(float(maker._preview_values()["agl"]) - 1990.0) < 0.01)
	maker._agl_set = true
	maker._agl_val = 150.0
	maker._off_yaw = 30.0
	maker._off_pitch = 10.0
	# 置く
	_expect("リングを置ける", maker.place())
	var lib_file: String = lib_base.path_join("cityA/course.json")
	var slot_file: String = slot_base.path_join("cityA/course.json")
	_expect("ライブラリと枠の両方に course.json が書かれる", FileAccess.file_exists(lib_file) and FileAccess.file_exists(slot_file))
	var saved: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(slot_file))
	_expect("リング 1 つ(方位 30°・ピッチ 10°・高さ 150 m・都市名 cityA)", saved["rings"].size() == 1 and absf(float(saved["rings"][0]["heading_deg"]) - 30.0) < 1.0 and absf(float(saved["rings"][0]["agl_m"]) - 150.0) < 1.0 and saved["city"] == "cityA", saved)
	_expect("置くと、ずれは 0 に戻る(高さは、ビークルの高度に追従に戻る)", not maker._agl_set and maker._off_yaw == 0.0 and maker._off_pitch == 0.0)
	var field = ts.field_for_sector(0)
	_expect("読み直した地形(field.course)に反映される(F-16 の場面が、そのまま使える)", field.course.has("rings") and field.course["rings"].size() == 1, field.course)
	_expect("TerrainSet.courses() にも出る", ts.courses().size() == 1)
	maker.set_kind(MakerScript.KIND_BALLOON)
	_expect("バルーンを置ける", maker.place())
	_expect("バルーン 1・リング 1", field.course["balloons"].size() == 1 and field.course["rings"].size() == 1)
	maker.set_kind(MakerScript.KIND_RING)
	_expect("2 つ目のリング", maker.place() and field.course["rings"].size() == 2)
	# 枠がライブラリと同じ内容のとき(リンクを模す: 枠の中身 = ライブラリの中身)
	_expect("枠とライブラリの内容が同じ", FileAccess.get_file_as_string(lib_file) == FileAccess.get_file_as_string(slot_file))
	# 取り消す
	_expect("リングを取り消せる(2 → 1)", maker.undo() and field.course["rings"].size() == 1)
	maker.set_kind(MakerScript.KIND_BALLOON)
	_expect("バルーンを取り消せる(置いた順。種類を切り替えなくても、最後に置いたものから)(1 → 0)", maker.undo() and field.course["balloons"].size() == 0)
	_expect("最初のリングも取り消せる(1 → 0)", maker.undo() and field.course["rings"].size() == 0)
	_expect("このモードで置いたものが無ければ false", not maker.undo())
	# ブラウザの編集ページで、ファイルが変わった(外部のリング 1 つ)あとに置いても、外部のものは消えない。取り消しも、外部のものは消さない
	_write(lib_file, JSON.stringify({"version": 1, "ring_radius_m": 10.0, "rings": [{"angle_deg": 2.0, "axial_m": 50.0, "agl_m": 80.0, "heading_deg": 0.0, "pitch_deg": 0.0}], "balloons": []}))
	maker.set_kind(MakerScript.KIND_RING)
	_expect("外部で変わったファイルの上に置いても、外部のリングが残る(2 個)", maker.place() and field.course["rings"].size() == 2)
	_expect("取り消しは、置いたものだけ(外部のリングは残る)", maker.undo() and field.course["rings"].size() == 1 and absf(float(field.course["rings"][0]["axial"]) - 50.0) < 0.01)
	# 選択・編集: 置いたものを狙って選び、高さ・方位・ピッチを直し、削除する
	var ext := {"version": 1, "ring_radius_m": 10.0, "rings": [{"angle_deg": 2.0, "axial_m": 50.0, "agl_m": 80.0, "heading_deg": 0.0, "pitch_deg": 0.0}], "balloons": [{"angle_deg": -2.0, "axial_m": 300.0, "agl_m": 120.0}]}
	_write(lib_file, JSON.stringify(ext))
	_write(slot_file, JSON.stringify(ext))
	field.course = field.load_course(field.dir)
	maker._load_all()
	maker._rebuild_markers()
	_expect("印の一覧(リング 1・バルーン 1)", maker._refs.size() == 2 and bool(maker._refs[0]["ring"]) and not bool(maker._refs[1]["ring"]))
	# 2026-12-03: リング・バルーンはメニューで分けた。Tab = 置く ⇔ 選択・編集。選択・編集では、同じ種類の印だけを選べる
	var ball_pos0: Vector3 = maker._refs[1]["pos"]
	maker.set_kind(MakerScript.KIND_RING)
	maker._input(_tab())
	_expect("Tab で選択・編集になる", maker.edit_mode)
	cam.global_transform = Transform3D(Basis.looking_at((ball_pos0 - body.global_position).normalized(), up), body.global_position)
	maker._update_hit()
	_expect("リングのモードの選択・編集では、バルーンの印を狙えない", maker._aim_ref == -1, maker._aim_ref)
	var ring_pos: Vector3 = maker._refs[0]["pos"]
	cam.global_transform = Transform3D(Basis.looking_at((ring_pos - body.global_position).normalized(), up), body.global_position)
	maker._update_hit()
	_expect("リングの印を狙える(狙い印 = 0 番)", maker._aim_ref == 0, maker._aim_ref)
	_expect("右クリック(place)で、選ぶ", maker.place() and not maker._sel.is_empty() and bool(maker._sel["ring"]) and int(maker._sel["index"]) == 0)
	_expect("選んだ印を狙って、もう一度で解除", maker.place() == false and maker._sel.is_empty())
	maker.place()
	maker.nudge_height(10.0)
	_expect("M で高さ +10 m(ファイルに保存・地形にも反映)", absf(float(field.course["rings"][0]["agl"]) - 90.0) < 0.01 and absf(float(JSON.parse_string(FileAccess.get_file_as_string(lib_file))["rings"][0]["agl_m"]) - 90.0) < 0.01)
	maker.nudge_yaw(15.0)
	maker.nudge_pitch(5.0)
	_expect("U / O で方位 +15°・PageUp でピッチ +5°", absf(float(field.course["rings"][0]["heading"]) - 15.0) < 0.01 and absf(float(field.course["rings"][0]["pitch"]) - 5.0) < 0.01, field.course["rings"][0])
	for _i in range(300):
		maker.nudge_height(10.0)
	_expect("高さは 2000 m を超えない", absf(float(field.course["rings"][0]["agl"]) - 2000.0) < 0.01)
	_expect("外部のバルーンは、そのまま", field.course["balloons"].size() == 1 and absf(float(field.course["balloons"][0]["agl"]) - 120.0) < 0.01)
	_expect("画面に、選んだ印の赤い囲みと矢印が出る", maker._hl_sel.visible and maker._arrow.visible and maker._arrow_tip.visible)
	# バルーンを選ぶ(バルーンのモード): ピッチ・方位は効かず、高さだけ
	maker.set_kind(MakerScript.KIND_BALLOON)
	maker.set_edit(true)
	var ball_pos: Vector3 = maker._refs[1]["pos"]
	cam.global_transform = Transform3D(Basis.looking_at((ball_pos - body.global_position).normalized(), up), body.global_position)
	maker._update_hit()
	_expect("バルーンの印を狙える(1 番)", maker._aim_ref == 1, maker._aim_ref)
	maker.place()
	maker.nudge_pitch(5.0)
	maker.nudge_yaw(15.0)
	maker.nudge_height(-20.0)
	_expect("バルーンは、高さだけ直る(120 → 100 m)・矢印は出ない", absf(float(field.course["balloons"][0]["agl"]) - 100.0) < 0.01 and not maker._arrow.visible and field.course["balloons"].size() == 1)
	_expect("K(undo)の 1 回目は、削除の確認だけ(消えない)", not maker.undo() and field.course["balloons"].size() == 1 and not maker._sel.is_empty())
	_expect("2 回目で、選んだバルーンを削除", maker.undo() and field.course["balloons"].is_empty() and maker._sel.is_empty() and field.course["rings"].size() == 1)
	_expect("何も選んでいないと、直せない(false)", not maker.edit_selected(10.0, 0.0, 0.0) and not maker.undo())
	# ファイルが、選んだあとに変わった(編集ページで、前のリングが消えて、番号がずれた)ら、別のものを直さない
	maker.set_kind(MakerScript.KIND_RING)
	maker.set_edit(true)
	var two := {"version": 1, "ring_radius_m": 10.0, "rings": [{"angle_deg": -1.0, "axial_m": -50.0, "agl_m": 60.0, "heading_deg": 0.0, "pitch_deg": 0.0}, {"angle_deg": 2.0, "axial_m": 50.0, "agl_m": 80.0, "heading_deg": 0.0, "pitch_deg": 0.0}], "balloons": []}
	_write(lib_file, JSON.stringify(two))
	_write(slot_file, JSON.stringify(two))
	maker._load_all()
	maker._rebuild_markers()
	var p1: Vector3 = maker._refs[1]["pos"]
	cam.global_transform = Transform3D(Basis.looking_at((p1 - body.global_position).normalized(), up), body.global_position)
	maker._update_hit()
	maker.place()
	_expect("2 番のリングを選ぶ", not maker._sel.is_empty() and int(maker._sel["index"]) == 1)
	var shifted := {"version": 1, "ring_radius_m": 10.0, "rings": [{"angle_deg": 5.0, "axial_m": 700.0, "agl_m": 333.0, "heading_deg": 0.0, "pitch_deg": 0.0}, {"angle_deg": 6.0, "axial_m": 800.0, "agl_m": 444.0, "heading_deg": 0.0, "pitch_deg": 0.0}], "balloons": []}
	_write(lib_file, JSON.stringify(shifted))                                    # 編集ページが、1 番を消して、別の 2 つにした(番号 1 の中身が変わった)
	_write(slot_file, JSON.stringify(shifted))
	_expect("中身が変わっていたら、直さない(false)・選択を外す", not maker.edit_selected(10.0, 0.0, 0.0) and maker._sel.is_empty() and absf(float(JSON.parse_string(FileAccess.get_file_as_string(lib_file))["rings"][1]["agl_m"]) - 444.0) < 0.01)
	# 削除したあとの、リングのモードの K(undo)が、別のものを消さない
	maker.set_kind(MakerScript.KIND_RING)
	var before_n: int = JSON.parse_string(FileAccess.get_file_as_string(lib_file))["rings"].size()
	maker._placed = [[str(field.dir), true]]
	_write(lib_file, JSON.stringify(two))
	_write(slot_file, JSON.stringify(two))
	maker._load_all()
	maker._rebuild_markers()
	maker.set_kind(MakerScript.KIND_RING)
	maker.set_edit(true)
	maker._sel = {"dir": str(field.dir), "ring": true, "index": 1, "snap": (JSON.parse_string(FileAccess.get_file_as_string(lib_file))["rings"][1] as Dictionary).duplicate()}
	var snap_item: Dictionary = MakerScript.normalize(JSON.parse_string(FileAccess.get_file_as_string(lib_file)))["rings"][1]
	maker._sel["snap"] = snap_item
	maker.delete_selected()
	_expect("削除の確認(1 回目)", MakerScript.normalize(JSON.parse_string(FileAccess.get_file_as_string(lib_file)))["rings"].size() == 2)
	_expect("削除(2 回目)で、履歴からも外れる", maker.delete_selected() and maker._placed.is_empty())
	maker.set_edit(false)
	_expect("Tab をもう一度で、置くに戻る(選択も外れる)", not maker.edit_mode and maker._sel.is_empty())
	_expect("リングのモードの K は、履歴が空なら何も消さない(ファイルの 1 つ目は残る)", not maker.undo() and JSON.parse_string(FileAccess.get_file_as_string(lib_file))["rings"].size() == 1, before_n)
	# 元に戻す(以降の検査: リング 1 つ・置くモード)
	_write(lib_file, JSON.stringify(ext))
	_write(slot_file, JSON.stringify(ext))
	field.course = field.load_course(field.dir)
	maker._load_all()
	maker._rebuild_markers()
	maker.set_kind(MakerScript.KIND_RING)
	cam.global_transform = Transform3D(Basis.looking_at((Vector3.RIGHT - up * 0.5).normalized(), up), body.global_position)
	maker._update_hit()
	# 終わり方(2026-12-03): Q = 取りやめ(入った時点のコースへ戻す)、W = 保存して終了
	maker.set_active(false)
	maker.set_active(true)
	cam.global_transform = Transform3D(Basis.looking_at((Vector3.RIGHT - up * 0.5).normalized(), up), body.global_position)
	maker._update_hit()
	var n_in: int = field.course["rings"].size()
	maker.place()
	maker.place()
	var qe := InputEventAction.new()
	qe.action = &"home_cancel"
	qe.pressed = true
	maker._input(qe)
	_expect("Q で、置いた 2 つを戻して終える(リング %d)" % field.course["rings"].size(), field.course["rings"].size() == n_in and not maker.active)
	maker.set_active(true)
	maker._update_hit()
	maker.place()
	var we := InputEventAction.new()
	we.action = &"home_confirm"
	we.pressed = true
	maker._input(we)
	_expect("W で、置いたまま終える(リング %d)" % field.course["rings"].size(), field.course["rings"].size() == n_in + 1 and not maker.active)
	_write(lib_file, JSON.stringify(ext))                         # 元に戻す(リング 1 つ)
	_write(slot_file, JSON.stringify(ext))
	field.course = field.load_course(field.dir)
	maker.set_active(true)
	cam.global_transform = Transform3D(Basis.looking_at((Vector3.RIGHT - up * 0.5).normalized(), up), body.global_position)
	maker._update_hit()
	# 全て消す(2 回押し)
	_expect("1 回目は確認だけ(消さない)", not maker.request_clear() and field.course["rings"].size() == 1)
	_expect("2 回目で、いまいるセクタのコースを消す", maker.request_clear() and field.course.get("rings", []).is_empty())
	# 書けないとき: ライブラリのフォルダが無い・枠のフォルダが書けない → 置かない
	maker.set_kind(MakerScript.KIND_RING)
	var before := FileAccess.get_file_as_string(slot_file)
	field.dir = BASE.path_join("terrain/no_such_dir")                                  # 枠が無い(書けない)
	maker._data[field.dir] = MakerScript.normalize(null, "no_such_dir")
	maker._hit["field"] = field
	var placed: bool = maker.place()
	_expect("書けないときは、置かない(false)・データも増えない", not placed and maker._data[field.dir]["rings"].is_empty())
	field.dir = slot_base.path_join("cityA")
	_expect("元の枠のファイルは、そのまま", FileAccess.get_file_as_string(slot_file) == before)
	maker.set_active(false)
	_expect("モードを終えると、印・照準が消える", not maker._markers.visible)
	phys.terrain = null
	maker.queue_free()
	body.queue_free()
	cam.queue_free()
