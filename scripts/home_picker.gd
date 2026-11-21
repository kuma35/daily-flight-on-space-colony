extends Node
## ホームの選択モード・建物の表示/非表示の選択モード(屋外)。画面中央の照準で建物を狙い、右クリック(または Enter)で選ぶ。
##
## JP(表示/非表示 = HIDE): 狙った建物を、右クリック(か Enter)で、非表示 ⇔ 表示に切り替える(`ColonyProps.toggle_hidden`。保存する)。連続して選べる(Q か O でやめる)。
## モードの間は、非表示の建物の位置に青い半透明の箱が出る(再表示のため)。照準は、非表示にした建物も拾う(`pick_colliders` は原本)。
## 底の高さの調節(丘・斜面の建物のめり込み・浮き): J = 基準の切り替え(中心 → フットプリントの最低・平均・最高 → 周囲の平均・最高)、
## M / N = 1 m 上げる・下げる(Shift で 5 m。地形の高さの範囲の中だけ)、K = 元に戻す。非表示の建物は調節できない。
##
## JP: メニューの「ホームを選ぶ」で入る(キーの割り当ては無い)。照準の線(カメラの中央から REACH m)に最初に当たる建物の箱
## (`ColonyProps.colliders`。`collider_rows` で、どの地形の何番かが分かる)を、枠で強調する。選ぶと、その建物の部屋へ、仮の設定で入る
## (`SceneRouter.begin_preview` → 屋内の試行。決定で `home.cfg` に保存、取消で元に戻る)。
## 右クリックは、各コントローラの「クリックでマウスを捕まえ直す」より先(`_input`)で受けて消費する。マウスは捕まえたまま。
## 屋外の場面(`colony_scene.gd`)が作って、`setup` で ColonyProps と案内役を渡す。`class_name` は付けない(`--script` の検査で認識されないため)。

const Collision = preload("res://scripts/colony_collision.gd")
const HomeLocation = preload("res://scripts/home_location.gd")

## 照準の線の長さ(m)。
const REACH := 3000.0

## モード。HOME = ホームを選ぶ(選ぶと屋内で試す)、HIDE = 建物の表示/非表示を切り替える。
enum Mode { HOME, HIDE }

var active := false
var mode := Mode.HOME

var _props: Node
var _guide: Node
var _layer: CanvasLayer
var _label: Label
var _cross: Label
var _box: MeshInstance3D
## 狙っている建物(`colliders` の番号。無ければ -1)。
var _hit := -1
var _frame := 0


func setup(props: Node, guide: Node) -> void:
	_props = props
	_guide = guide
	_layer = CanvasLayer.new()
	_layer.layer = 20
	_layer.visible = false
	add_child(_layer)
	_cross = Label.new()
	_cross.text = "＋"
	_cross.add_theme_font_size_override("font_size", 32)
	_cross.add_theme_color_override("font_color", Color(1.0, 0.9, 0.3))
	_cross.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	_cross.add_theme_constant_override("outline_size", 6)
	_cross.set_anchors_preset(Control.PRESET_CENTER)
	_cross.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_cross.grow_vertical = Control.GROW_DIRECTION_BOTH
	_cross.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_layer.add_child(_cross)
	_label = Label.new()
	_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_label.position.y = 190.0
	_label.add_theme_font_size_override("font_size", 20)
	_label.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	_label.add_theme_constant_override("outline_size", 6)
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_layer.add_child(_label)
	_box = MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3.ONE
	_box.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.55, 0.1, 0.5)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_box.material_override = mat
	_box.top_level = true
	_box.visible = false
	_box.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_box)
	set_process(false)


## 選択モードを入れる・終える。別のモードが入っているときは、そちらへ切り替える。
func toggle(m := Mode.HOME) -> void:
	if active and mode != m:
		set_active(false)
	set_active(not active, m)


func set_active(on: bool, m := Mode.HOME) -> void:
	if on == active:
		return
	active = on
	mode = m
	if _props != null and _props.has_method("hidden_markers_visible"):
		_props.hidden_markers_visible(on and m == Mode.HIDE)
	_layer.visible = on
	_box.visible = false
	_hit = -1
	set_process(on)
	if on:
		_show_hit()                              # 最初の数フレームも、文字が空にならないように
	if _guide != null and on:
		if m == Mode.HIDE:
			_guide.show_line("建物の表示・非表示: 照準を建物に合わせて、右クリック(か Enter)で切り替え。青い箱 = 非表示の建物。底の高さ: J = 基準の切り替え、M / N = 上げる・下げる(Shift で 5 m)、K = 戻す。Q か O でやめる。")
		else:
			_guide.show_line("ホームを選ぶ: 照準を建物に合わせて、右クリック(か Enter)。Q か O でやめる。")


func _process(_delta: float) -> void:
	if not active:
		return
	_frame += 1
	if _frame % 3 != 0:                                      # 全棟の判定は、棟数に比例して重い(6000 棟で約 3 ms)ので、3 フレームに 1 回
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null or _props == null:
		return
	var center := get_viewport().get_visible_rect().size * 0.5
	var p0 := cam.project_ray_origin(center)
	var p1 := p0 + cam.project_ray_normal(center) * REACH
	var r: Array = Collision.segment_hit_nearest(_boxes(), p0, p1)
	_hit = int(r[0])
	_show_hit()


## 照準の判定に使う箱。HIDE は原本(非表示の建物も拾う)、HOME は今の判定(非表示の建物は、見えないので拾わない)。
func _boxes() -> PackedFloat32Array:
	return _props.pick_colliders if mode == Mode.HIDE else _props.colliders


## 狙っている建物の、枠と文字。表示・非表示のモードでは、どの状態でも、最後に「終了は E」を出す(ユーザー指示 2026-11-17)。
func _show_hit() -> void:
	_set_hit_text()
	if mode == Mode.HIDE:
		_label.text += "\n【終了は O】(Q でも可)"


func _set_hit_text() -> void:
	if _hit < 0:
		_box.visible = false
		_label.text = "建物の表示・非表示(狙っている建物は無い)" if mode == Mode.HIDE else "ホームを選ぶ(狙っている建物は無い)"
		return
	var c: PackedFloat32Array = _boxes()
	var o := _hit * Collision.STRIDE
	var base := Vector3(c[o], c[o + 1], c[o + 2])
	var up := Vector3(c[o + 3], c[o + 4], c[o + 5])
	var ax := Vector3(c[o + 6], c[o + 7], c[o + 8])
	var az := ax.cross(up)
	var hw := c[o + 9] / Collision.WIDTH_SCALE
	var hd := c[o + 10] / Collision.WIDTH_SCALE
	var h := c[o + 11]
	_box.global_transform = Transform3D(Basis(ax * (hw * 2.0 + 1.0), up * (h + 1.0), az * (hd * 2.0 + 1.0)), base + up * (h * 0.5))
	_box.visible = true
	var row_info: Array = _props.collider_rows[_hit]
	if int(row_info[1]) < 0:
		_label.text = "この建物は選べない(地形の建物ではない)"
		return
	if mode == Mode.HIDE:
		var hid: bool = _props.is_hidden(_hit)
		_label.text = "%s の %d 番  約 %.0f x %.0f m、高さ約 %.0f m  [%s]\n右クリック(か Enter)で%s / Q か O でやめる  (非表示 %d 棟)" % [
			row_info[0], int(row_info[1]), hw * 2.0, hd * 2.0, h,
			"非表示中" if hid else "表示中", "表示に戻す" if hid else "非表示にする", _props.hidden_count()]
		if not hid:
			var span: Vector2 = _props.offset_range(_hit)
			_label.text += "\n底 %+.1f m(基準: %s。範囲 %+.1f 〜 %+.1f m)  J = 基準 / M・N = 上下(Shift 5 m) / K = 戻す" % [
				_props.offset_of(_hit), _props.REF_NAMES[_props.offset_ref(_hit)], span.x, span.y]
		return
	if h < HomeLocation.WINDOW_TOP + 0.5:
		_label.text = "%s の %d 番  高さ約 %.0f m: 低すぎて選べない" % [row_info[0], int(row_info[1]), h]
		return
	var fits := minf(hw, hd) * 2.0 >= HomeLocation.ROOM_SIZE
	_label.text = "%s の %d 番  約 %.0f x %.0f m、高さ約 %.0f m  %s\n右クリック(か Enter)で選ぶ / Q か O でやめる" % [
		row_info[0], int(row_info[1]), hw * 2.0, hd * 2.0, h,
		"部屋が入る" if fits else "部屋が入らない(はみ出す。選べる)"]


func _input(event: InputEvent) -> void:
	if not active or not UiState.accepts_input() or SceneRouter.busy:
		return
	if event is InputEventMouseButton and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED and not TimeState.hold:
		return                                   # マウスを放しているときの右クリックは、捕まえ直しに流す
	if event.is_action_pressed(&"home_cancel") or event.is_action_pressed(&"enter_exit"):       # Q か O でやめる(O は、ふだんの「部屋へ戻る」より先に受ける。屋内の試行の取消と同じ)
		set_active(false)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed(&"home_pick"):
		get_viewport().set_input_as_handled()
		_pick()
	elif mode == Mode.HIDE and (event.is_action_pressed(&"bldg_align") or event.is_action_pressed(&"bldg_reset")
			or event.is_action_pressed(&"bldg_raise", true) or event.is_action_pressed(&"bldg_lower", true)):
		get_viewport().set_input_as_handled()
		_adjust(event)


## 狙っている建物の底の高さを調節する(J / M / N / K)。M / N は押し続けると繰り返す。
func _adjust(event: InputEvent) -> void:
	if _hit < 0 or int(_props.collider_rows[_hit][1]) < 0:
		return
	if _props.is_hidden(_hit):
		if _guide != null:
			_guide.show_line("非表示の建物の底は、調節できない(先に表示に戻す)。")
		return
	var step := 5.0 if Input.is_action_pressed(&"boost") else 1.0
	var ok := true
	if event.is_action_pressed(&"bldg_align"):
		ok = _props.cycle_reference(_hit)
	elif event.is_action_pressed(&"bldg_reset"):
		ok = _props.reset_offset(_hit)
	elif event.is_action_pressed(&"bldg_raise", true):
		ok = _props.nudge_offset(_hit, step)
	else:
		ok = _props.nudge_offset(_hit, -step)
	if not ok and _guide != null:
		_guide.show_line("底の高さを変えられなかった(記録 hidden_buildings.cfg を書けない、または地形の高さが取れない)。")
	_show_hit()


func _pick() -> void:
	if _hit < 0:
		return
	var row_info: Array = _props.collider_rows[_hit]
	if int(row_info[1]) < 0:
		return
	if mode == Mode.HIDE:
		var before: bool = _props.is_hidden(_hit)
		if _props.toggle_hidden(_hit) == before and _guide != null:
			_guide.show_line("非表示の記録(hidden_buildings.cfg)を書けなかったので、切り替えなかった。")
		_show_hit()
		return
	if not SceneRouter.begin_preview(str(row_info[0]), int(row_info[1])):
		if _guide != null:
			_guide.show_line("この建物は、部屋にできない(低すぎる、または地形のデータが読めない)。")
		return
	SceneRouter.home_select_return = get_parent().capture_pose()      # 屋内で取消したら、この位置へ戻る(近くの別の建物を選び直せる)
	set_active(false)
	SceneRouter.go_indoor()
