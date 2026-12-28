extends Node
## コース作成モード(屋外)。エアレースのリング・射撃練習のバルーンを、ゲームの中で置く。
##
## JP: メニューの「エアレースコース作成」(リング)・「バルーンコース作成」(バルーン)で入る(キーの割り当ては無い。2026-12-03 user 指示で、1 つの「コースを作る」と Tab の切り替えを、2 つの項目に分けた)。画面中央の照準(＋)で**地面のポイント**を狙い、右クリック(か Enter)で置く。
## 高さ・向きの既定は、**置く瞬間のビークル(か、ロボット)の高度と向き**:
##   高さ(agl。その地点の地面からの高さ)= ビークルの床からの高度 − 狙った地点の地面の高さ(`COURSE_MIN_AGL` = 15 m 未満は 15 m)、
##   方位 = いま見ている向き(カメラの前方を、その地点の水平面へ射影した方位。0 = +x、90 = スピンワード)、ピッチ = 0。
## 置く前に、M / N(高さ。10 m。押し続けると繰り返す)・U / I(方位。15°)・PageUp / PageDown(ピッチ。5°。リングのみ)で、既定からずらせる(置いたら 0 に戻る)。
## 置く種類は、入った項目で決まる(`kind`。モードの中では変えない)。K で、このモードで最後に置いた 1 つを取り消す。W = 保存して終了、Q = 取りやめ(このモードに入ってから変えたコースを、入った時点へ戻して終了。2026-12-03 user 指示で、エディットの各機能の終わり方を統一)。置く・取り消すたびに、`course.json` を書く(下)。
##
## 選択・編集(ユーザー要望 2026-11-19): 飛んでいる最中に、高さ・向きまで決めながら狙うのは難しいので、**置いたあとで直す**。Tab で「置く」⇔「選択・編集」を切り替える(`edit_mode`)。
## 選択・編集では、同じ種類の印だけ(リングのモードならリング、バルーンのモードならバルーン。2026-12-03 user 指示)を狙い、右クリック(か Enter)で選ぶ(もう一度で解除)。
## 選んだものを、M / N(高さ。10 m)・U / I(方位。15°)・PageUp / PageDown(ピッチ。5°。リングのみ)で直す(押すたびに保存)。K = 選んだものを削除(3 秒以内に 2 回)。狙っている印は黄、選んだ印は赤で囲み、選んだリングには、くぐる向きの矢印が出る。
##
## ファイル: 狙った地点のセクタの都市の `course.json`(形は `tools/plateau/course_editor.py` と同じ。角度 = セクタの中心から、軸方向、agl)。
## ライブラリ(`user://terrain_library/<都市>/`。正本)と、枠(`user://terrain/<都市>/`。ゲームが読む所)の両方へ、一時ファイル経由で書く。
## F-16 の場面は、乗るたびに地形(と `course.json`)を読み直すので、**ゲームを終了せずに、そのまま反映される**。
## `python3 tools/city.py <都市> course --pull` で、ライブラリの `course.json` を `tools/plateau/plans/<都市>_course.json`(git)へ書き戻す。
## ブラウザの編集ページ(`city.py <都市> course`)でも、同じファイルを直せる(並べ替え・途中への挿入・個別の削除は、そちら)。
##
## 屋外の場面(`colony_scene.gd`)が作って、`setup` で案内役と「いま操作している体」を返す関数を渡す。`class_name` は付けない(`--script` の検査で認識されないため)。
## 自動で読み込まれる ColonyPhysics・UiState は、`--script` の検査で解決できないので、ノードとして引く(`_phys`・`_auto`)。

const TerrainSetScript = preload("res://scripts/terrain_set.gd")

## 照準の線の長さ(m)。
const REACH := 3000.0
## 照準の線を進める刻み(m)。地面を横切る点は、そのあと二分法で詰める。
const MARCH_STEP := 15.0
## 地面からの高さの範囲(m)。`TerrainField.COURSE_MIN_AGL`・`course_editor.py` と同じ。
const MIN_AGL := 15.0
const MAX_AGL := 2000.0
const HEIGHT_STEP := 10.0
const YAW_STEP := 15.0
const PITCH_STEP := 5.0
const DEFAULT_RING_RADIUS := 10.0
const BALLOON_RADIUS := 12.0                       # f16_scene.gd の BALLOON_RADIUS と同じ(仮の姿の大きさ)
const BALLOON_MIN_ALT := 40.0                      # f16_scene.gd の BALLOON_CLEARANCE と同じ(バルーンの床からの高さの下限)
const CLEAR_ARM_MSEC := 5000

const KIND_RING := &"ring"
const KIND_BALLOON := &"balloon"

## ライブラリの置き場。検査が差し替えられるよう、変数にしてある。
var library_base := "user://terrain_library"

var active := false
var kind: StringName = KIND_RING
## Tab で切り替える「選択・編集」(false = 置く)。入るとき・種類を変えたときは、置くから。
var edit_mode := false

var _guide: Node
var _body_fn := Callable()
var _phys: Node
var _layer: CanvasLayer
var _label: Label
var _disc: MeshInstance3D
var _post: MeshInstance3D
var _ring_preview: MeshInstance3D
var _balloon_preview: MeshInstance3D
var _markers: Node3D
## 狙っている地点。{} = 無い。{pos, angle, axial, ground, field(TerrainField か null)}。
var _hit := {}
## 既定からのずれ。
var _agl_set := false                              # 高さを手で変えたか(変えたら、ビークルの高度に追従せず、_agl_val を使う)
var _agl_val := 0.0
var _off_yaw := 0.0
var _off_pitch := 0.0
## 地形のフォルダ(`field.dir`)→ ファイルの形のコース {version, city, ring_radius_m, rings, balloons}。モードに入るとき、枠の course.json から読む。
var _data := {}
var _last_field = null
## このモードで置いたもの(取り消す順)。[地形のフォルダ, リングか]。ブラウザの編集ページで作ったものは、ここからは消さない。
var _placed: Array = []
## すでにあるコースの印の一覧(選ぶ用)。{dir, ring(bool), index, pos(Vector3), normal(Vector3)}。`_rebuild_markers` が作る。
var _refs: Array = []
## 狙っている印(`_refs` の番号。無ければ -1)と、選んだ印({dir, ring, index}。無ければ {})。
var _aim_ref := -1
var _sel := {}
var _del_armed_at := -100000                      # 選んだものの削除の確認(K を 2 回)
var _last_edit_ms := 0                            # キーの繰り返しで、保存を連発しない
var _hl_aim: MeshInstance3D
var _hl_sel: MeshInstance3D
var _arrow: MeshInstance3D
var _arrow_tip: MeshInstance3D
var _frame := 0
var _clear_armed_at := -100000
var _snapshot := {}                                # 入った時点の各地形のコース(Q の取りやめで戻す)
var _clear_dir := ""


## 案内役と、いま操作している体(ビークルかロボット)を返す関数を渡す。phys は検査用(無ければ /root/ColonyPhysics)。
func setup(guide: Node, body_fn: Callable, phys: Node = null) -> void:
	_guide = guide
	_body_fn = body_fn
	_phys = phys
	_layer = CanvasLayer.new()
	_layer.layer = 20
	_layer.visible = false
	add_child(_layer)
	var cross := Label.new()
	cross.text = "＋"
	cross.add_theme_font_size_override("font_size", 32)
	cross.add_theme_color_override("font_color", Color(1.0, 0.9, 0.3))
	cross.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	cross.add_theme_constant_override("outline_size", 6)
	cross.set_anchors_preset(Control.PRESET_CENTER)
	cross.grow_horizontal = Control.GROW_DIRECTION_BOTH
	cross.grow_vertical = Control.GROW_DIRECTION_BOTH
	cross.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_layer.add_child(cross)
	_label = Label.new()
	_label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)           # 操作説明(上)・ガイド文(下)と重ならない、下寄り
	_label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_label.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_label.offset_bottom = -130.0
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.add_theme_font_size_override("font_size", 20)
	_label.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	_label.add_theme_constant_override("outline_size", 6)
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_layer.add_child(_label)
	UiScale.fit_label(_label)
	_markers = Node3D.new()
	_markers.top_level = true
	_markers.visible = false
	add_child(_markers)
	_disc = _make_mesh(_cylinder(6.0, 0.6), Color(1.0, 0.55, 0.1, 0.6))
	_post = _make_mesh(_cylinder(0.4, 1.0), Color(1.0, 0.55, 0.1, 0.5))
	_ring_preview = _make_mesh(_torus(DEFAULT_RING_RADIUS), Color(1.0, 0.55, 0.1, 0.7))
	_balloon_preview = _make_mesh(_sphere(BALLOON_RADIUS), Color(1.0, 0.55, 0.1, 0.5))
	_hl_aim = _make_mesh(_sphere(1.0), Color(1.0, 0.9, 0.2, 0.3))                       # 狙っている印(黄)。大きさは、置くとき距離に応じて決める
	_hl_sel = _make_mesh(_sphere(1.0), Color(1.0, 0.2, 0.2, 0.4))                       # 選んだ印(赤)
	_arrow = _make_mesh(_cylinder(1.0, 1.0), Color(1.0, 0.9, 0.2, 0.9))                 # 選んだリングの、くぐる向きの矢印(軸と先)
	_arrow_tip = _make_mesh(_sphere(1.0), Color(1.0, 0.9, 0.2, 0.95))
	set_process(false)


func _make_mesh(mesh: Mesh, color: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _material(color)
	mi.top_level = true
	mi.visible = false
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	return mi


func _material(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return mat


func _cylinder(radius: float, height: float) -> CylinderMesh:
	var m := CylinderMesh.new()
	m.top_radius = radius
	m.bottom_radius = radius
	m.height = height
	m.radial_segments = 16
	m.rings = 1
	return m


func _torus(radius: float) -> TorusMesh:
	var m := TorusMesh.new()
	m.inner_radius = maxf(radius - 1.0, 0.5)
	m.outer_radius = radius + 1.0
	m.rings = 48
	m.ring_segments = 8
	return m


func _sphere(radius: float) -> SphereMesh:
	var m := SphereMesh.new()
	m.radius = radius
	m.height = radius * 2.0
	m.radial_segments = 16
	m.rings = 8
	return m


# --- 自動で読み込まれるノード(検査でも解決できるよう、ノードとして引く) ---------------------------------------

func _physics_node() -> Node:
	if _phys == null:
		_phys = get_node("/root/ColonyPhysics")
	return _phys


func _auto(node_name: String) -> Node:
	return get_node_or_null("/root/" + node_name)


func _terrain():
	return _physics_node().terrain


# --- 純粋な計算(検査が、そのまま呼べる) ---------------------------------------------------------------------

## 数を範囲に収める(`course_editor.py` の `_num`)。
static func num(v, lo: float, hi: float, default: float) -> float:
	if typeof(v) != TYPE_FLOAT and typeof(v) != TYPE_INT:
		if typeof(v) == TYPE_STRING and str(v).is_valid_float():
			v = float(v)
		else:
			return default
	var x := float(v)
	if is_nan(x):
		return default
	return clampf(x, lo, hi)


## 読んだ JSON を、範囲に収めた形にする(`course_editor.py` の `normalize`)。壊れた要素は捨てる。
static func normalize(obj, city := "") -> Dictionary:
	var out := {"version": 1, "city": city, "ring_radius_m": DEFAULT_RING_RADIUS, "rings": [], "balloons": []}
	if typeof(obj) != TYPE_DICTIONARY:
		return out
	out["ring_radius_m"] = num(obj.get("ring_radius_m"), 3.0, 100.0, DEFAULT_RING_RADIUS)
	for k in ["rings", "balloons"]:
		var src = obj.get(k, [])
		if typeof(src) != TYPE_ARRAY:
			continue
		for e in src:
			if typeof(e) != TYPE_DICTIONARY:
				continue
			var item := {"angle_deg": snappedf(num(e.get("angle_deg"), -30.0, 30.0, 0.0), 0.0001),
					"axial_m": snappedf(num(e.get("axial_m"), -14500.0, 14500.0, 0.0), 0.1),
					"agl_m": snappedf(num(e.get("agl_m"), MIN_AGL, MAX_AGL, 100.0), 0.1)}
			if k == "rings":
				item["heading_deg"] = snappedf(wrapf(num(e.get("heading_deg"), -1.0e6, 1.0e6, 0.0), -180.0, 180.0), 0.1)
				item["pitch_deg"] = snappedf(num(e.get("pitch_deg"), -80.0, 80.0, 0.0), 0.1)
			out[k].append(item)
	return out


## 始点 p0・向き dir(単位ベクトル)の線が、地形の地面(`terrain.surface_at`)へ最初に当たる点。当たらなければ {}。
## 戻り値: {pos, angle(絶対の度), axial, ground(地面の高さ。床から)}。始点がすでに地面の中なら {}。
static func ground_hit(phys: Node, terrain, p0: Vector3, dir: Vector3, reach: float = REACH, step: float = MARCH_STEP) -> Dictionary:
	if terrain == null:
		return {}
	var f0: float = phys.altitude_at(p0) - terrain.surface_at(p0)
	if f0 <= 0.0:
		return {}
	var t_prev := 0.0
	var t := step
	while t <= reach + step:
		var tt := minf(t, reach)
		var p := p0 + dir * tt
		if phys.altitude_at(p) - terrain.surface_at(p) <= 0.0:
			var lo := t_prev
			var hi := tt
			for _i in range(24):
				var mid := (lo + hi) * 0.5
				if phys.altitude_at(p0 + dir * mid) - terrain.surface_at(p0 + dir * mid) <= 0.0:
					hi = mid
				else:
					lo = mid
			var pos := p0 + dir * hi
			if absf(pos.x) > phys.LENGTH * 0.5:        # 半球の面には置けない(コースの軸方向は円筒の中だけ)
				return {}
			return {"pos": pos, "angle": phys.angle_deg_at(pos), "axial": pos.x, "ground": terrain.surface_at(pos)}
		t_prev = tt
		if tt >= reach:
			break
		t += step
	return {}


## リング・バルーンの世界の位置(`air_race.gd` の `build_courses` と同じ式)。agl は、見える地面(`surface_altitude`)からの高さ。
static func world_pos(phys: Node, terrain, angle: float, axial: float, agl: float, min_alt := 1.0) -> Vector3:
	var ground: float = terrain.surface_altitude(angle, axial) if terrain != null else 0.0
	var alt := clampf(ground + agl, min_alt, phys.RADIUS - 100.0)
	return phys.surface_position(angle, axial, alt)


## リングの法線(くぐる向き)。`air_race.gd` の `build_courses` と同じ式。
static func ring_normal(phys: Node, pos: Vector3, angle: float, axial: float, alt: float, heading_deg: float, pitch_deg: float) -> Vector3:
	var up: Vector3 = phys.up_at(pos)
	var tang: Vector3 = (phys.surface_position(angle + 0.01, axial, alt) - pos).normalized()
	var h := deg_to_rad(heading_deg)
	var p := deg_to_rad(pitch_deg)
	var flat := Vector3.RIGHT * cos(h) + tang * sin(h)
	return (flat * cos(p) + up * sin(p)).normalized()


## 向き dir(世界)の方位(度。0 = +x、90 = スピンワード)を、位置 pos の水平面で求める(`ring_normal` の逆)。水平成分がほぼ無ければ fallback を使う。
static func heading_of(phys: Node, pos: Vector3, angle: float, axial: float, alt: float, dir: Vector3, fallback: Vector3) -> float:
	var up: Vector3 = phys.up_at(pos)
	var tang: Vector3 = (phys.surface_position(angle + 0.01, axial, alt) - pos).normalized()
	var flat := dir - up * dir.dot(up)
	if flat.length() < 0.1:
		flat = fallback - up * fallback.dot(up)
	return rad_to_deg(atan2(flat.dot(tang), flat.dot(Vector3.RIGHT)))


## 世界の位置・向きから、ファイルの 1 件分を作る。agl は、地面からの高さ(MIN_AGL〜MAX_AGL に収める)。rel_deg = セクタの中心からの角度。
static func make_entry(rel_deg: float, axial: float, agl: float, heading_deg: float, pitch_deg: float, ring: bool) -> Dictionary:
	var e := {"angle_deg": snappedf(clampf(rel_deg, -30.0, 30.0), 0.0001), "axial_m": snappedf(clampf(axial, -14500.0, 14500.0), 0.1),
			"agl_m": snappedf(clampf(agl, MIN_AGL, MAX_AGL), 0.1)}
	if ring:
		e["heading_deg"] = snappedf(wrapf(heading_deg, -180.0, 180.0), 0.1)
		e["pitch_deg"] = snappedf(clampf(pitch_deg, -80.0, 80.0), 0.1)
	return e


# --- モード --------------------------------------------------------------------------------------------------

func toggle() -> void:
	set_active(not active)


## メニューの項目から: 種類 k のモードを入れる・終える。別の種類のモードの最中なら、それを終えて(保存済み)、k で入り直す。
func toggle_kind(k: StringName) -> void:
	if active and kind == k:
		set_active(false)
		return
	if active:
		set_active(false)
	kind = k
	set_active(true)


func set_active(on: bool) -> void:
	if on == active:
		return
	active = on
	_layer.visible = on
	_markers.visible = on
	_hit = {}
	_sel = {}
	_aim_ref = -1
	_clear_hide_previews()
	_hide_edit_visuals()
	set_process(on)
	if on:
		_del_armed_at = -100000
		edit_mode = false
		_load_all()
		_snapshot = _data.duplicate(true)
		_rebuild_markers()
		_agl_set = false
		_off_yaw = 0.0
		_off_pitch = 0.0
		_placed.clear()
		_update_hit()
		_show_info()
		if _guide != null:
			_guide.show_line("%s: 照準を地面に合わせて、右クリック(か Enter)で置く。高さ・向きの既定は、いまのビークルの高度・向き。M / N = 高さ%s、K = 直前に戻す。Tab = 選択・編集(置いた印を選んで、同じキーで直す。K = 削除)。W = 保存して終了 / Q = 取りやめ(このモードで変えた分を戻して終了)。" % [mode_name(), "、U / I = 方位、PageUp / PageDown = ピッチ" if kind == KIND_RING else ""])


## モードの名前(メニューの項目と同じ)。
func mode_name() -> String:
	return "エアレースコース作成" if kind == KIND_RING else "バルーンコース作成"


## 枠(ゲームが読む所)の各地形の course.json を読む。無ければ空のコース。
func _load_all() -> void:
	_data.clear()
	var terrain = _terrain()
	if terrain == null:
		return
	for f in terrain.fields:
		_data[f.dir] = _read_course(f)


## 地形 f の course.json を読む(ライブラリが正本なので、あればそちら。無ければ枠)。無い・壊れているときは空のコース。
func _read_course(f) -> Dictionary:
	var lib: String = library_base.path_join(f.dir.get_file()).path_join("course.json")
	var p: String = lib if FileAccess.file_exists(lib) else f.dir.path_join("course.json")
	var obj = null
	if FileAccess.file_exists(p):
		obj = JSON.parse_string(FileAccess.get_file_as_string(p))
	return normalize(obj, f.dir.get_file())


func _process(_delta: float) -> void:
	if not active:
		return
	_frame += 1
	if _frame % 3 != 0:
		return
	_update_hit()
	_show_info()


## 狙っている地点と、置く予定の姿(円盤・柱・リング・バルーン)を更新する。
func _update_hit() -> void:
	_hit = {}
	var cam := get_viewport().get_camera_3d()
	var terrain = _terrain()
	_scale_markers(cam)
	_clear_hide_previews()
	if edit_mode:                                                               # 選択・編集: 地面でなく、同じ種類の印を狙う
		_update_edit_view(cam)
		return
	_hide_edit_visuals()
	_aim_ref = -1
	if cam != null and terrain != null:
		var center := get_viewport().get_visible_rect().size * 0.5
		var p0 := cam.project_ray_origin(center)
		_hit = ground_hit(_physics_node(), terrain, p0, cam.project_ray_normal(center))
		if not _hit.is_empty():
			_hit["field"] = terrain.field_for_sector(TerrainSetScript.sector_at(float(_hit["angle"])))
	if _hit.is_empty():
		return
	var phys := _physics_node()
	var pos: Vector3 = _hit["pos"]
	var up: Vector3 = phys.up_at(pos)
	var dist := cam.global_position.distance_to(pos) if cam != null else 0.0
	var vis := clampf(dist / 250.0, 1.0, 12.0)                              # 遠くでも見えるよう、距離に応じて太くする(見やすさだけ。位置は変えない)
	_disc.global_transform = Transform3D(_basis_up(up) * Basis.from_scale(Vector3(vis, 1.0, vis)), pos + up * 0.3)
	_disc.visible = true
	if _hit["field"] == null:
		return
	var v := _preview_values()
	var wp: Vector3 = world_pos(phys, _terrain(), float(_hit["angle"]), float(_hit["axial"]), float(v["agl"]), 1.0 if kind == KIND_RING else BALLOON_MIN_ALT)
	var ground_pos: Vector3 = pos
	var h := ground_pos.distance_to(wp)
	_post.mesh.height = maxf(h, 0.1)
	_post.global_transform = Transform3D(_basis_up(up) * Basis.from_scale(Vector3(vis, 1.0, vis)), ground_pos.lerp(wp, 0.5))
	_post.visible = true
	if kind == KIND_RING:
		var alt: float = phys.altitude_at(wp)
		var n := ring_normal(phys, wp, float(_hit["angle"]), float(_hit["axial"]), alt, float(v["heading"]), float(v["pitch"]))
		_ring_preview.global_transform = Transform3D(_basis_up(n) * Basis.from_scale(Vector3.ONE * vis), wp)
		_ring_preview.visible = true
	else:
		_balloon_preview.global_transform = Transform3D(Basis.from_scale(Vector3.ONE * vis), wp)
		_balloon_preview.visible = true


## すでにあるコースの印を、カメラからの距離に応じて太くする(遠くでも見えるように。見やすさだけ)。番号は、距離によらず同じ大きさで出す。
func _scale_markers(cam: Camera3D) -> void:
	if cam == null:
		return
	for m in _markers.get_children():
		if m is MeshInstance3D:
			var s := clampf(cam.global_position.distance_to(m.global_position) / 250.0, 1.0, 12.0)
			m.global_transform = Transform3D(m.global_transform.basis.orthonormalized() * Basis.from_scale(Vector3.ONE * s), m.global_position)


## 選択・編集の見た目(狙っている印・選んだ印・矢印)を隠す。
func _hide_edit_visuals() -> void:
	for n in [_hl_aim, _hl_sel, _arrow, _arrow_tip]:
		if n != null:
			n.visible = false


## 照準の線に近い、いまの種類の印(すでにあるコース。リングのモードならリングだけ)のうち、手前のものを狙い印にする。許容 = 線から max(20 m, 距離の 3 %)。戻り値は `_refs` の番号(無ければ -1)。
func pick_marker(p0: Vector3, dir: Vector3) -> int:
	var best := -1
	var best_t := INF
	for i in range(_refs.size()):
		if bool(_refs[i]["ring"]) != (kind == KIND_RING):
			continue
		var v: Vector3 = (_refs[i]["pos"] as Vector3) - p0
		var t := v.dot(dir)
		if t < 0.0 or t > REACH * 1.5:
			continue
		var perp := (v - dir * t).length()
		if perp <= maxf(20.0, t * 0.03) and t < best_t:
			best = i
			best_t = t
	return best


func _update_edit_view(cam: Camera3D) -> void:
	_aim_ref = -1
	_hide_edit_visuals()
	if cam == null:
		return
	var center := get_viewport().get_visible_rect().size * 0.5
	var p0 := cam.project_ray_origin(center)
	_aim_ref = pick_marker(p0, cam.project_ray_normal(center))
	if _aim_ref >= 0:
		var pos: Vector3 = _refs[_aim_ref]["pos"]
		var r := maxf(18.0, cam.global_position.distance_to(pos) * 0.02)
		_hl_aim.global_transform = Transform3D(Basis.from_scale(Vector3.ONE * r), pos)
		_hl_aim.visible = true
	var si := _sel_index()
	if si >= 0:
		var rf: Dictionary = _refs[si]
		var pos2: Vector3 = rf["pos"]
		var dist := cam.global_position.distance_to(pos2)
		var r2 := maxf(22.0, dist * 0.025)
		_hl_sel.global_transform = Transform3D(Basis.from_scale(Vector3.ONE * r2), pos2)
		_hl_sel.visible = true
		if bool(rf["ring"]):
			var n: Vector3 = rf["normal"]
			var length := maxf(80.0, dist * 0.12)
			var rad := maxf(1.0, dist * 0.004)
			var b := _basis_up(n) * Basis.from_scale(Vector3(rad, length, rad))
			_arrow.global_transform = Transform3D(b, pos2 + n * (length * 0.5))
			_arrow.visible = true
			_arrow_tip.global_transform = Transform3D(Basis.from_scale(Vector3.ONE * rad * 3.0), pos2 + n * length)
			_arrow_tip.visible = true


## 選んだ印の `_refs` の番号(無ければ -1)。
func _sel_index() -> int:
	if _sel.is_empty():
		return -1
	for i in range(_refs.size()):
		var r: Dictionary = _refs[i]
		if str(r["dir"]) == str(_sel["dir"]) and bool(r["ring"]) == bool(_sel["ring"]) and int(r["index"]) == int(_sel["index"]):
			return i
	return -1


## 狙っている印を選ぶ(選んだものをもう一度狙って押すと解除。印を狙っていなければ解除)。選んだら true。
func _pick_select() -> bool:
	if _aim_ref < 0:
		if not _sel.is_empty():
			_sel = {}
			_update_hit()
			_show_info()
		return false
	var r: Dictionary = _refs[_aim_ref]
	var d: Dictionary = _data.get(str(r["dir"]), {})
	var items: Array = d.get("rings" if bool(r["ring"]) else "balloons", [])
	var snap: Dictionary = (items[int(r["index"])] as Dictionary).duplicate() if int(r["index"]) < items.size() else {}
	var now := {"dir": r["dir"], "ring": r["ring"], "index": r["index"], "snap": snap}       # snap = 選んだときの中身(番号がずれて、別のものを直す・消すのを防ぐ)
	_sel = {} if (not _sel.is_empty() and _sel_index() == _aim_ref) else now
	_del_armed_at = -100000                                                 # 選び直したら、削除の確認は無効(別のものが確認なしで消えないように)
	_update_hit()
	_show_info()
	return not _sel.is_empty()


## 選んだ印の高さ(m)・方位(度)・ピッチ(度)を、増減して保存する。直せたら true。
func edit_selected(d_agl: float, d_yaw: float, d_pitch: float) -> bool:
	if _sel.is_empty():
		_say("直すものを選んでいない(印を狙って、右クリックか Enter)。")
		return false
	var f = _field_of(str(_sel["dir"]))
	if f == null:
		return false
	var before: Dictionary = _data.get(f.dir, {})
	_data[f.dir] = _read_course(f)                                          # ファイルの最新を元にする
	var ring := bool(_sel["ring"])
	var arr: Array = _data[f.dir]["rings" if ring else "balloons"]
	var idx := int(_sel["index"])
	if idx < 0 or idx >= arr.size():
		_sel = {}
		_say("選んだものが、もうファイルに無い(編集ページで消えた?)。")
		return false
	var old: Dictionary = arr[idx]
	if not _same_item(old, _sel.get("snap", {})):                           # ファイルが変わって、番号の指す相手が違う(編集ページの削除・並べ替えなど)
		_sel = {}
		_load_all()
		_rebuild_markers()
		_update_hit()
		_say("ファイルが変わっていて、選んだものが見つからない。選び直す。")
		return false
	var item: Dictionary = old.duplicate()
	item["agl_m"] = snappedf(clampf(float(old["agl_m"]) + d_agl, MIN_AGL, MAX_AGL), 0.1)
	if ring:
		item["heading_deg"] = snappedf(wrapf(float(old["heading_deg"]) + d_yaw, -180.0, 180.0), 0.1)
		item["pitch_deg"] = snappedf(clampf(float(old["pitch_deg"]) + d_pitch, -80.0, 80.0), 0.1)
	if _same_item(old, item):
		return true                                                          # 変わらない(バルーンの方位・ピッチ、上限・下限)。保存しない
	arr[idx] = item
	if not _save(f):
		arr[idx] = old
		if not before.is_empty():
			_data[f.dir] = before
		_say("course.json を書けなかったので、直さなかった。")
		return false
	_sel["snap"] = item.duplicate()
	_rebuild_markers()
	_update_hit()
	_show_info()
	return true


## 選んだ印を削除する。削除したら true。
func delete_selected() -> bool:
	if _sel.is_empty():
		_say("削除するものを選んでいない。")
		return false
	var f = _field_of(str(_sel["dir"]))
	if f == null:
		return false
	var before: Dictionary = _data.get(f.dir, {})
	_data[f.dir] = _read_course(f)
	var ring := bool(_sel["ring"])
	var arr: Array = _data[f.dir]["rings" if ring else "balloons"]
	var idx := int(_sel["index"])
	if idx < 0 or idx >= arr.size():
		_sel = {}
		_say("選んだものが、もうファイルに無い。")
		return false
	if not _same_item(arr[idx], _sel.get("snap", {})):
		_sel = {}
		_load_all()
		_rebuild_markers()
		_update_hit()
		_say("ファイルが変わっていて、選んだものが見つからない。選び直す。")
		return false
	var now_ms := Time.get_ticks_msec()
	if now_ms - _del_armed_at > 3000:                                       # 1 回目は、確認だけ(誤操作で、ブラウザで作ったものまで消えないように)
		_del_armed_at = now_ms
		_say("選んだ%sを削除する。3 秒以内にもう一度 K で実行。" % ("リング" if ring else "バルーン"))
		return false
	_del_armed_at = -100000
	var removed = arr[idx]
	arr.remove_at(idx)
	if not _save(f):
		arr.insert(idx, removed)
		if not before.is_empty():
			_data[f.dir] = before
		_say("course.json を書けなかったので、削除しなかった。")
		return false
	_sel = {}
	for k in range(_placed.size() - 1, -1, -1):                              # 「置いたもの」の履歴から、削除したぶんを外す(リングのモードの K が、別のものを消さないように)
		if str(_placed[k][0]) == str(f.dir) and bool(_placed[k][1]) == ring:
			_placed.remove_at(k)
			break
	_say("%sを削除した。" % ("リング" if ring else "バルーン"))
	_rebuild_markers()
	_update_hit()
	_show_info()
	return true


## 2 つの 1 件分(ファイルの形)が同じか。
static func _same_item(a, b) -> bool:
	return typeof(a) == TYPE_DICTIONARY and typeof(b) == TYPE_DICTIONARY and (a as Dictionary).hash() == (b as Dictionary).hash()


func _field_of(dir: String):
	var terrain = _terrain()
	if terrain == null:
		return null
	for fd in terrain.fields:
		if str(fd.dir) == dir:
			return fd
	return null


func _clear_hide_previews() -> void:
	for n in [_disc, _post, _ring_preview, _balloon_preview]:
		if n != null:
			n.visible = false


## y 軸が up を向く基底。
static func _basis_up(up: Vector3) -> Basis:
	var ref := Vector3.RIGHT if absf(up.dot(Vector3.RIGHT)) < 0.9 else Vector3.FORWARD
	var x := ref.cross(up).normalized()
	var z := x.cross(up).normalized()
	return Basis(x, up, z)


## 置く予定の値(既定 + ずれ)。agl・heading・pitch。狙っている地点が無いときは空。
func _preview_values() -> Dictionary:
	if _hit.is_empty():
		return {}
	var phys := _physics_node()
	var body = _body_fn.call() if _body_fn.is_valid() else null
	var angle: float = _hit["angle"]
	var axial: float = _hit["axial"]
	var body_alt := 0.0
	var fwd := Vector3.RIGHT
	if body != null:
		body_alt = phys.altitude_at(body.global_position)
		fwd = -body.global_transform.basis.z
	var agl := clampf(body_alt - float(_hit["ground"]), MIN_AGL, MAX_AGL)         # 既定: ビークルの高度(床から)にそろえる
	var alt := clampf(float(_hit["ground"]) + agl, 1.0, phys.RADIUS - 100.0)
	var pos: Vector3 = phys.surface_position(angle, axial, alt)
	var cam := get_viewport().get_camera_3d()
	var look: Vector3 = -cam.global_transform.basis.z if cam != null else fwd
	var heading := heading_of(phys, pos, angle, axial, alt, look, fwd)
	return {"agl": clampf(_agl_val, MIN_AGL, MAX_AGL) if _agl_set else agl, "heading": wrapf(heading + _off_yaw, -180.0, 180.0), "pitch": clampf(_off_pitch, -80.0, 80.0)}


func _show_info() -> void:
	var counts := ""
	var total_r := 0
	var total_b := 0
	for d in _data.values():
		total_r += d["rings"].size()
		total_b += d["balloons"].size()
	counts = "リング %d・バルーン %d" % [total_r, total_b]
	var title := "%s【%s】  (%s)" % [mode_name(), "選択・編集" if edit_mode else "置く", counts]
	var ring_keys := " / U・I = 方位 / PgUp・PgDn = ピッチ" if kind == KIND_RING else ""          # バルーンは向きを持たない
	if edit_mode:
		_label.text = title + "\n" + _edit_info() + "\n右クリック(か Enter)= 選ぶ・解除 / M・N = 高さ%s / K = 削除 / Tab = 置くへ\n【W = 保存して終了 / Q = 取りやめ(このモードで変えた分を戻して終了)】" % ring_keys
		return
	if _hit.is_empty():
		_label.text = title + "\n地面を狙っていない(照準を地面へ)\n【W = 保存して終了 / Q = 取りやめ(このモードで変えた分を戻して終了)】"
		return
	var f = _hit["field"]
	if f == null:
		_label.text = title + "\nこのセクタには地形が無いので、置けない(陸のセクタの地面を狙う)\n【W = 保存して終了 / Q = 取りやめ(このモードで変えた分を戻して終了)】"
		return
	var v := _preview_values()
	var rel: float = f.relative_deg(float(_hit["angle"]))
	var line := "%s  地点 角度 %+.2f°・軸方向 %.0f m  地面 %.0f m\n高さ(地面から)%.0f m(%.0f ft)" % [
		str(f.dir.get_file()), rel, float(_hit["axial"]), float(_hit["ground"]), float(v["agl"]), float(v["agl"]) / 0.3048]
	if kind == KIND_RING:
		line += "  方位 %.0f°  ピッチ %+.0f°  (%d 個目)" % [float(v["heading"]), float(v["pitch"]), _data[f.dir]["rings"].size() + 1]
	else:
		line += "  (%d 個目)" % [_data[f.dir]["balloons"].size() + 1]
	_label.text = title + "\n" + line + "\n右クリック(か Enter)で置く / M・N = 高さ%s / K = 直前に戻す / Tab = 選択・編集\n【W = 保存して終了 / Q = 取りやめ(このモードで変えた分を戻して終了)】" % ring_keys


## 選択・編集の情報(選んだ印の値と、狙っている印)。
func _edit_info() -> String:
	var text := ""
	var si := _sel_index()
	if si >= 0:
		var r: Dictionary = _refs[si]
		var d: Dictionary = _data.get(str(r["dir"]), {})
		var arr: Array = d.get("rings" if bool(r["ring"]) else "balloons", [])
		if int(r["index"]) < arr.size():
			var it: Dictionary = arr[int(r["index"])]
			text = "選択中: %s %d(%s)  高さ %.0f m(%.0f ft)" % ["リング" if bool(r["ring"]) else "バルーン", int(r["index"]) + 1, str(r["dir"]).get_file(), float(it["agl_m"]), float(it["agl_m"]) / 0.3048]
			if bool(r["ring"]):
				text += "  方位 %.0f°  ピッチ %+.0f°" % [float(it["heading_deg"]), float(it["pitch_deg"])]
	else:
		text = "選択なし(%sの印を狙って、右クリックで選ぶ)" % ("リング" if kind == KIND_RING else "バルーン")
	if _aim_ref >= 0:
		var a: Dictionary = _refs[_aim_ref]
		text += "\n狙っている印: %s %d" % ["リング" if bool(a["ring"]) else "バルーン", int(a["index"]) + 1]
	else:
		text += "\n狙っている印: 無し"
	return text


# --- 入力 ------------------------------------------------------------------------------------------------------

func _input(event: InputEvent) -> void:
	if not active:
		return
	var ui := _auto("UiState")
	var router := _auto("SceneRouter")
	if ui != null and not ui.accepts_input():
		return
	if router != null and router.busy:
		return
	if event is InputEventMouseButton and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		return                                   # マウスを放しているときの右クリックは、捕まえ直しに流す
	if event.is_action_pressed(&"home_cancel"):          # Q = 取りやめ(このモードで変えた分を戻して終了)
		get_viewport().set_input_as_handled()
		var n := revert_all()
		set_active(false)
		if n != 0:
			_say("取りやめた(%d 地形のコースを元に戻した)。" % n if n > 0 else "取りやめたが、course.json を書けず、元に戻せない地形があった。")
	elif event.is_action_pressed(&"home_confirm"):       # W = 保存して終了(置く・消すたびに保存済み)
		get_viewport().set_input_as_handled()
		set_active(false)
		_say("保存して終えた。")
	elif event.is_action_pressed(&"home_pick"):
		get_viewport().set_input_as_handled()
		place()
	elif event.is_action_pressed(&"course_kind"):
		get_viewport().set_input_as_handled()
		set_edit(not edit_mode)
	elif event.is_action_pressed(&"bldg_reset"):
		get_viewport().set_input_as_handled()
		undo()
	elif event.is_action_pressed(&"bldg_raise", true) or event.is_action_pressed(&"bldg_lower", true):
		get_viewport().set_input_as_handled()
		if edit_mode and not _edit_repeat_ok():
			return
		nudge_height(HEIGHT_STEP if event.is_action_pressed(&"bldg_raise", true) else -HEIGHT_STEP)
	elif event.is_action_pressed(&"home_yaw_left", true) or event.is_action_pressed(&"home_yaw_right", true):
		get_viewport().set_input_as_handled()
		if edit_mode and not _edit_repeat_ok():
			return
		nudge_yaw(YAW_STEP if event.is_action_pressed(&"home_yaw_right", true) else -YAW_STEP)
	elif event.is_action_pressed(&"course_pitch_up", true) or event.is_action_pressed(&"course_pitch_down", true):
		get_viewport().set_input_as_handled()
		if edit_mode and not _edit_repeat_ok():
			return
		nudge_pitch(PITCH_STEP if event.is_action_pressed(&"course_pitch_up", true) else -PITCH_STEP)


## 選んだものを直すとき、キーの繰り返しの保存を、0.08 秒おきにする(1 回ごとにファイル 2 つを書き、印を作り直すので)。
func _edit_repeat_ok() -> bool:
	var now := Time.get_ticks_msec()
	if now - _last_edit_ms < 80:
		return false
	_last_edit_ms = now
	return true


## Tab: 置く ⇔ 選択・編集。置くへ戻るときは、選択を外す。
func set_edit(on: bool) -> void:
	_del_armed_at = -100000
	if not on:
		_sel = {}
		_hide_edit_visuals()
	edit_mode = on
	_update_hit()
	_show_info()


## 種類を変える(検査用。ふだんは `toggle_kind` で入るときに決まる)。選択は外し、置くに戻す。
func set_kind(k: StringName) -> void:
	_del_armed_at = -100000
	_sel = {}
	_hide_edit_visuals()
	edit_mode = false
	kind = k
	_update_hit()
	_show_info()


func nudge_height(d: float) -> void:
	if edit_mode:
		edit_selected(d, 0.0, 0.0)
		return
	var v := _preview_values()
	if v.is_empty():
		return
	_agl_val = clampf(float(v["agl"]) + d, MIN_AGL, MAX_AGL)
	_agl_set = true
	_update_hit()
	_show_info()


func nudge_yaw(d: float) -> void:
	if edit_mode:
		edit_selected(0.0, d, 0.0)
		return
	_off_yaw = wrapf(_off_yaw + d, -180.0, 180.0)
	_update_hit()
	_show_info()


func nudge_pitch(d: float) -> void:
	if edit_mode:
		edit_selected(0.0, 0.0, d)
		return
	if kind == KIND_RING:
		_off_pitch = clampf(_off_pitch + d, -80.0, 80.0)
	_update_hit()
	_show_info()


## 狙っている地点に、いまの種類を置く。置けたら true。
func place() -> bool:
	if edit_mode:
		return _pick_select()
	if _hit.is_empty():
		_say("地面を狙っていないので、置けない。")
		return false
	var f = _hit["field"]
	if f == null:
		_say("このセクタには地形が無いので、置けない。")
		return false
	var v := _preview_values()
	var ring := kind == KIND_RING
	var e := make_entry(f.relative_deg(float(_hit["angle"])), float(_hit["axial"]), float(v["agl"]), float(v["heading"]), float(v["pitch"]), ring)
	var before: Dictionary = _data.get(f.dir, {})
	_data[f.dir] = _read_course(f)                                          # ブラウザの編集ページなどで、ファイルが変わっていても、上書きで消さない
	var arr: Array = _data[f.dir]["rings" if ring else "balloons"]
	arr.append(e)
	if not _save(f):
		arr.pop_back()
		if not before.is_empty() and not FileAccess.file_exists(f.dir.path_join("course.json")):
			_data[f.dir] = before
		_say("course.json を書けなかったので、置かなかった。")
		return false
	_last_field = f
	var saved: Array = _read_course(f)["rings" if ring else "balloons"]
	_placed.append([f.dir, ring, (saved.back() as Dictionary).duplicate() if not saved.is_empty() else {}])   # 3 つ目 = 置いた中身(取り消すとき、末尾が自分のものか照合する)
	_agl_set = false
	_off_yaw = 0.0
	_off_pitch = 0.0
	_rebuild_markers()
	_update_hit()
	_show_info()
	return true


## 選択・編集では、選んだものを削除(2 回押し)。置くでは、このモードで最後に置いた 1 つ(リングかバルーン)を取り消す。ブラウザの編集ページで作ったものは、消さない。取り消せたら true。
func undo() -> bool:
	if edit_mode:
		return delete_selected()
	if _placed.is_empty():
		_say("このモードで置いたものが無いので、取り消せない(それ以外は、編集ページで消す)。")
		return false
	var last: Array = _placed.back()
	var terrain = _terrain()
	var f = null
	if terrain != null:
		for fd in terrain.fields:
			if fd.dir == str(last[0]):
				f = fd
	if f == null:
		_placed.pop_back()
		return false
	var ring: bool = bool(last[1])
	var before: Dictionary = _data.get(f.dir, {})
	_data[f.dir] = _read_course(f)                                          # ファイルの最新を元にする
	var arr: Array = _data[f.dir]["rings" if ring else "balloons"]
	if arr.is_empty():
		_placed.pop_back()
		_say("取り消すものが、もうファイルに無い。")
		return false
	if not _same_item(arr.back(), last[2]):                                 # 末尾が、置いたものでない(編集ページが追加・並べ替えした)
		_placed.pop_back()
		_say("末尾が、このモードで置いたものと違うので、取り消さなかった(編集ページで消す)。")
		return false
	var item = arr.pop_back()
	if not _save(f):
		arr.append(item)
		if not before.is_empty():
			_data[f.dir] = before
		_say("course.json を書けなかったので、取り消さなかった。")
		return false
	_placed.pop_back()
	_say("%sを取り消した。" % ("リング" if ring else "バルーン"))
	_rebuild_markers()
	_update_hit()
	_show_info()
	return true


## メニューの「コースを全て消す」。1 回目は、確認の案内だけ。5 秒以内にもう一度で、いまいるセクタ(体の真下)のコースを消す。消したら true。
func request_clear() -> bool:
	var terrain = _terrain()
	var body = _body_fn.call() if _body_fn.is_valid() else null
	if terrain == null or body == null:
		return false
	var f = terrain.field_for_sector(TerrainSetScript.sector_at(_physics_node().angle_deg_at(body.global_position)))
	if f == null:
		_say("いまいるセクタには地形が無いので、消すコースが無い。")
		return false
	var d: Dictionary = _read_course(f)                                     # ファイルの最新を元にする
	_data[f.dir] = d
	var n: int = d["rings"].size() + d["balloons"].size()
	var now := Time.get_ticks_msec()
	if _clear_dir != f.dir or now - _clear_armed_at > CLEAR_ARM_MSEC:
		_clear_dir = f.dir
		_clear_armed_at = now
		_say("%s のコース(リング %d・バルーン %d)を消す。5 秒以内にもう一度「コースを全て消す」を押すと実行。" % [f.dir.get_file(), d["rings"].size(), d["balloons"].size()])
		return false
	_clear_armed_at = -100000
	_placed = _placed.filter(func(x) -> bool: return str(x[0]) != str(f.dir))
	var saved_r: Array = d["rings"].duplicate()
	var saved_b: Array = d["balloons"].duplicate()
	d["rings"].clear()
	d["balloons"].clear()
	_data[f.dir] = d
	if not _save(f):
		d["rings"].append_array(saved_r)
		d["balloons"].append_array(saved_b)
		_say("course.json を書けなかったので、消さなかった。")
		return false
	_say("%s のコース(%d 件)を消した。" % [f.dir.get_file(), n])
	if active:
		_rebuild_markers()
		_update_hit()
		_show_info()
	return true


func _say(text: String) -> void:
	if _guide != null:
		_guide.show_line(text)


# --- 保存 ------------------------------------------------------------------------------------------------------

## 地形 f のコースを、ライブラリ(正本)と枠へ書く。両方に書けたら true。ゲームの地形(`f.course`)も、読み直す。
func _save(f) -> bool:
	var d: Dictionary = _data[f.dir]
	d["city"] = f.dir.get_file()
	var text := JSON.stringify(d, " ") + "\n"
	var lib_dir: String = library_base.path_join(f.dir.get_file())
	var lib_file := lib_dir.path_join("course.json")
	var had_lib := FileAccess.file_exists(lib_file)
	var old_lib := FileAccess.get_file_as_string(lib_file) if had_lib else ""
	var wrote_lib := false
	if DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(lib_dir)):
		if not write_atomic(lib_file, text):
			return false
		wrote_lib = true
	var slot: String = f.dir.path_join("course.json")
	if not (FileAccess.file_exists(slot) and FileAccess.get_file_as_string(slot) == text):       # 枠がライブラリへのリンクなら、すでに同じ(書かない)
		if not write_atomic(slot, text):
			if wrote_lib:                                                    # 正本と枠が食い違わないよう、ライブラリを元に戻す
				if had_lib:
					write_atomic(lib_file, old_lib)
				else:
					DirAccess.remove_absolute(ProjectSettings.globalize_path(lib_file))
			return false
	f.course = f.load_course(f.dir)
	return true


## このモードに入った時点のコースへ戻す(Q の取りやめ)。戻り値 = 戻した地形の数(書けない地形があれば −1)。
func revert_all() -> int:
	var terrain = _terrain()
	if terrain == null:
		return 0
	var n := 0
	var failed := false
	for f in terrain.fields:
		if not _snapshot.has(f.dir):
			continue
		var now: Dictionary = _read_course(f)                              # ファイルの最新と比べる
		if now == _snapshot[f.dir]:
			continue
		_data[f.dir] = (_snapshot[f.dir] as Dictionary).duplicate(true)
		if _save(f):
			n += 1
		else:
			_data[f.dir] = now
			failed = true
	_snapshot.clear()
	_placed.clear()
	_rebuild_markers()
	return -1 if failed else n


## 一時ファイルへ書いてから置き換える(途中で止まっても、空のファイル・半端なファイルを残さない)。リンクは、実ファイルに置き換わる。
static func write_atomic(path: String, text: String) -> bool:
	var tmp := path + ".tmp"
	var fa := FileAccess.open(tmp, FileAccess.WRITE)
	if fa == null:
		return false
	fa.store_string(text)
	fa.close()
	var err := DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(path))
	if err != OK:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
		return false
	return true


# --- 既存のコースの印 -------------------------------------------------------------------------------------------

## すでにあるコースを、青い印(リング = 円環と番号、バルーン = 球)で出す。
func _rebuild_markers() -> void:
	for c in _markers.get_children():
		c.queue_free()
	_refs.clear()
	var terrain = _terrain()
	var phys := _physics_node()
	if terrain == null:
		return
	var ring_mat := _material(Color(0.3, 0.6, 1.0, 0.75))
	var ball_mat := _material(Color(0.3, 0.6, 1.0, 0.45))
	for f in terrain.fields:
		if not _data.has(f.dir):
			continue
		var d: Dictionary = _data[f.dir]
		var i := 0
		for r in d["rings"]:
			i += 1
			var angle: float = f.center_deg() + float(r["angle_deg"])
			var axial: float = r["axial_m"]
			var wp := world_pos(phys, terrain, angle, axial, float(r["agl_m"]))
			var n := ring_normal(phys, wp, angle, axial, phys.altitude_at(wp), float(r["heading_deg"]), float(r["pitch_deg"]))
			_refs.append({"dir": f.dir, "ring": true, "index": i - 1, "pos": wp, "normal": n})
			var mi := MeshInstance3D.new()
			mi.mesh = _torus(float(d["ring_radius_m"]))
			mi.material_override = ring_mat
			mi.top_level = true
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_markers.add_child(mi)
			mi.global_transform = Transform3D(_basis_up(n), wp)
			var lb := Label3D.new()
			lb.text = str(i)
			lb.billboard = BaseMaterial3D.BILLBOARD_ENABLED
			lb.no_depth_test = true
			lb.font_size = 48
			lb.fixed_size = true
			lb.pixel_size = 0.0012
			lb.modulate = Color(0.6, 0.85, 1.0)
			lb.outline_size = 16
			lb.top_level = true
			_markers.add_child(lb)
			lb.global_position = wp
		var bi := 0
		for b in d["balloons"]:
			var angle2: float = f.center_deg() + float(b["angle_deg"])
			var wp2 := world_pos(phys, terrain, angle2, float(b["axial_m"]), float(b["agl_m"]), BALLOON_MIN_ALT)
			_refs.append({"dir": f.dir, "ring": false, "index": bi, "pos": wp2, "normal": Vector3.ZERO})
			bi += 1
			var sm := MeshInstance3D.new()
			sm.mesh = _sphere(BALLOON_RADIUS)
			sm.material_override = ball_mat
			sm.top_level = true
			sm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_markers.add_child(sm)
			sm.global_position = wp2


## 検査・描画用: 読んだコース(地形のフォルダ → ファイルの形)。
func data() -> Dictionary:
	return _data
