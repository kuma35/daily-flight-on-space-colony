extends Node
## ホームの選択モード・建物の表示/非表示の選択モード・建物のめり込みの調節モード(屋外)。画面中央の照準で建物を狙い、右クリック(または Enter)で選ぶ。
##
## JP(表示/非表示 = HIDE): 狙った建物を、右クリック(か Enter)で、非表示 ⇔ 表示に切り替える(`ColonyProps.toggle_hidden`。保存する)。連続して選べる(W = 保存して終了、Q = 取りやめ。下の「終わり方」)。
## モードの間は、非表示の建物の位置に青い半透明の箱が出る(再表示のため)。照準は、非表示にした建物も拾う(`pick_colliders` は原本)。
## JP(めり込み = SINK。2026-12-03 に HIDE から独立。user 指示): 底の高さの調節(丘・斜面の建物のめり込み・浮き):
## J = 基準の切り替え(中心 → フットプリントの最低・平均・最高 → 周囲の平均・最高)、
## M / N = 1 m 上げる・下げる(押し続けると繰り返す。地形の高さの範囲の中だけ。前の Shift の 5 m 刻みは、連続して押せば足りるので廃止)、
## K = 元に戻す。非表示の建物は狙えない(見えないので)。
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

## モード。HOME = ホームを選ぶ(選ぶと屋内で試す)、HIDE = 建物の表示/非表示を切り替える、
## COLLIDER = LOD2 の建物の衝突判定を、複数の箱に分ける(`ColonyProps.split_collider`。2026-11-21)、
## SINK = 建物を地形にめり込ませる(底の高さを調節する。2026-12-03)。
enum Mode { HOME, HIDE, COLLIDER, SINK }

var active := false
var mode := Mode.HOME
## 終わり方(2026-12-03 user 指示。エディットの各機能で統一): W = 保存して終了(変更は、そのたびに保存済み)、
## Q = 取りやめ(このモードに入ってから変えた建物を、入った時点の状態へ戻して終了)、K = 1 つずつ戻す(モードごと。下)。
## 入った時点の状態は、建物ごとに、最初に変える直前に控える(`_remember`)。
var _orig := {}                         # 建物の番号 -> 入った時点の状態(HIDE = 非表示か、SINK = [調節量, 基準]、COLLIDER = 分割の記録)
var _hide_undo: Array[int] = []         # HIDE の K(直前の切り替えを戻す)の順

var _props: Node
var _guide: Node
var _layer: CanvasLayer
var _label: Label
var _cross: Label
var _box: MeshInstance3D
## 分割した建物の、判定の箱を重ねて見せる(橙。COLLIDER モードで、狙っている建物)。必要な数だけ作る。
var _extra_boxes: Array = []
var _prism_node: MeshInstance3D                 # 橙の凸多角柱(輪郭方式)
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
	UiScale.fit_label(_label)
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
	if _props != null and _props.has_method("collider_markers_visible"):
		_props.collider_markers_visible(on and m == Mode.COLLIDER)       # 分割した建物の判定の箱を、緑で見せる
	_set_extra_boxes([])
	_layer.visible = on
	_box.visible = false
	_hit = -1
	if on:
		_orig.clear()
		_hide_undo.clear()
	set_process(on)
	if on:
		_show_hit()                              # 最初の数フレームも、文字が空にならないように
	if _guide != null and on:
		if m == Mode.COLLIDER:
			_guide.show_line("LOD2 の衝突判定: 照準を LOD2 の建物に合わせて、右クリック(か Enter)で、複数の箱に分割(もう一度で元の 1 つの箱)。緑の箱 = 分割した建物。U / I = 方式(段で分割 → 内接長方形 → 輪郭の凸多角柱)、J = 細かさ、M / N = 外周の寄せ(0.5 m)、K = 元に戻す。W = 保存して終了 / Q = 取りやめ(このモードで変えた分を戻して終了)。")
		elif m == Mode.HIDE:
			_guide.show_line("建物の表示・非表示: 照準を建物に合わせて、右クリック(か Enter)で切り替え。青い箱 = 非表示の建物。K = 直前の切り替えを戻す。W = 保存して終了 / Q = 取りやめ(このモードで変えた分を戻して終了)。")
		elif m == Mode.SINK:
			_guide.show_line("建物を地形にめり込ませる: 照準を建物に合わせて、M / N = 底を 1 m 上げる・下げる(押し続けると繰り返す)、J = 基準の切り替え、K = その建物を元に戻す。W = 保存して終了 / Q = 取りやめ(このモードで変えた分を戻して終了)。")
		else:
			_guide.show_line("ホームを選ぶ: 照準を建物に合わせて、右クリック(か Enter)。Q(か W)でやめる。")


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
	if _hit >= 0 and _props.has_method("primary_of"):
		_hit = _props.primary_of(_hit)                   # 分割した建物の、判定の箱に当たったら、元の建物の番号に直す
	_show_hit()


## 照準の判定に使う箱。HIDE は原本(非表示の建物も拾う)、HOME は今の判定(非表示の建物は、見えないので拾わない)。
func _boxes() -> PackedFloat32Array:
	return _props.pick_colliders if mode == Mode.HIDE else _props.colliders


## 狙っている建物の、枠と文字。表示・非表示のモードでは、どの状態でも、最後に「終了は E」を出す(ユーザー指示 2026-11-17)。
func _show_hit() -> void:
	_set_hit_text()
	if mode != Mode.HOME:
		_label.text += "\n【W = 保存して終了 / Q = 取りやめ(このモードで変えた分を戻して終了)】"


func _set_hit_text() -> void:
	if _hit < 0:
		_box.visible = false
		_set_extra_boxes([])
		_label.text = {Mode.HIDE: "建物の表示・非表示", Mode.COLLIDER: "LOD2 の衝突判定", Mode.SINK: "建物を地形にめり込ませる"}.get(mode, "ホームを選ぶ") + "(狙っている建物は無い)"
		return
	var c: PackedFloat32Array = _props.pick_colliders      # 枠は、原本で描く(分割した建物の元の箱は、いまの判定では遠くへ動かしてあることがある)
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
		_set_extra_boxes([])
		return
	if mode == Mode.COLLIDER:
		_set_collider_text(row_info, hw * 2.0, hd * 2.0, h)
		return
	if mode == Mode.HIDE and _props.is_zone_hidden(_hit):
		_label.text = "%s の %d 番  端の山・空港の範囲にあるので、自動で隠している(選べない。山の範囲は、メニューで山を非表示にすると出る)" % [row_info[0], int(row_info[1])]
		_set_extra_boxes([])
		return
	if mode == Mode.HIDE:
		var hid: bool = _props.is_hidden(_hit)
		_label.text = "%s の %d 番  約 %.0f x %.0f m、高さ約 %.0f m  [%s]\n右クリック(か Enter)で%s / Q でやめる  (非表示 %d 棟)" % [
			row_info[0], int(row_info[1]), hw * 2.0, hd * 2.0, h,
			"非表示中" if hid else "表示中", "表示に戻す" if hid else "非表示にする", _props.hidden_count()]
		_label.text = _label.text.replace(" / Q でやめる", " / K = 直前に戻す")
		return
	if mode == Mode.SINK:
		var span: Vector2 = _props.offset_range(_hit)
		_label.text = "%s の %d 番  約 %.0f x %.0f m、高さ約 %.0f m\n底 %+.1f m(基準: %s。範囲 %+.1f 〜 %+.1f m)  J = 基準 / M・N = 上下 1 m / K = 戻す" % [
			row_info[0], int(row_info[1]), hw * 2.0, hd * 2.0, h,
			_props.offset_of(_hit), _props.REF_NAMES[_props.offset_ref(_hit)], span.x, span.y]
		return
	if h < HomeLocation.WINDOW_TOP + 0.5:
		_label.text = "%s の %d 番  高さ約 %.0f m: 低すぎて選べない" % [row_info[0], int(row_info[1]), h]
		return
	var fits := minf(hw, hd) * 2.0 >= HomeLocation.ROOM_SIZE
	_label.text = "%s の %d 番  約 %.0f x %.0f m、高さ約 %.0f m  %s\n右クリック(か Enter)で選ぶ / Q でやめる" % [
		row_info[0], int(row_info[1]), hw * 2.0, hd * 2.0, h,
		"部屋が入る" if fits else "部屋が入らない(はみ出す。選べる)"]


## COLLIDER モードの文字と枠。分割した建物は、判定の箱を全部、橙で重ねる(元の 1 つの箱の枠は消す)。
func _set_collider_text(row_info: Array, w: float, d: float, h: float) -> void:
	if not _props.can_split(_hit):
		_label.text = "%s の %d 番: LOD2 の建物ではないので、衝突判定は分けられない(約 %.0f x %.0f m、高さ約 %.0f m)" % [row_info[0], int(row_info[1]), w, d, h]
		_set_extra_boxes([])
		return
	var info: Dictionary = _props.split_info(_hit)
	if info.is_empty():
		_set_extra_boxes([])
		_label.text = "%s の %d 番  約 %.0f x %.0f m、高さ約 %.0f m  [衝突判定: 1 つの箱]\n右クリック(か Enter)で、複数の箱に分割  (分割した建物 %d 棟)" % [
			row_info[0], int(row_info[1]), w, d, h, _props.split_count()]
		return
	var xfs: Array = _props.split_box_transforms(_hit)
	var nbox: int = _props.split_box_count(_hit)
	_box.visible = nbox == 0                            # 分割の箱を使っていない(非表示・詳細 OFF)ときは、元の 1 つの箱の枠
	_set_extra_boxes(xfs)
	_set_prism_mesh(_props.split_prism_mesh(_hit))
	var method := int(info.get("method", 0))
	var cover := "、底面の被覆率 %.0f %%" % (float(info.coverage) * 100.0) if info.has("coverage") else ""
	_label.text = "%s の %d 番  [衝突判定: %s %d 個(細かさ %s、外周の寄せ %.1f m%s)]\n右クリック(か Enter)で元の 1 つの箱へ  U・I = 方式(段で分割 → 内接長方形 → 輪郭の凸多角柱) / J = 細かさ / M・N = 外周の寄せ ±0.5 m / K = 元に戻す  (分割した建物 %d 棟)" % [
		row_info[0], int(row_info[1]), _props.METHOD_NAMES[method], nbox if nbox > 0 else info.boxes.size(), _props.preset_name(method, int(info.preset)), float(info.inset), cover, _props.split_count()]


## 橙の凸多角柱(押し出した形)を出す。null なら隠す。
func _set_prism_mesh(mesh: ArrayMesh) -> void:
	if _prism_node == null:
		_prism_node = MeshInstance3D.new()
		_prism_node.material_override = _box.material_override
		_prism_node.top_level = true
		_prism_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_prism_node)
	_prism_node.visible = mesh != null
	_prism_node.mesh = mesh


## 橙の箱を、transforms の数だけ出す(足りなければ作る。余りは隠す)。
func _set_extra_boxes(transforms: Array) -> void:
	if transforms.is_empty() and _prism_node != null:
		_prism_node.visible = false                    # 箱を出さない(消す)ときは、凸多角柱も隠す(出すときは、呼ぶ側が後で出す)
	while _extra_boxes.size() < transforms.size():
		var mi := MeshInstance3D.new()
		mi.mesh = _box.mesh
		mi.material_override = _box.material_override
		mi.top_level = true
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
		_extra_boxes.append(mi)
	for i in _extra_boxes.size():
		var mi: MeshInstance3D = _extra_boxes[i]
		mi.visible = i < transforms.size()
		if mi.visible:
			mi.global_transform = transforms[i]


func _input(event: InputEvent) -> void:
	if not active or not UiState.accepts_input() or SceneRouter.busy:
		return
	if event is InputEventMouseButton and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		return                                   # マウスを放しているときの右クリックは、捕まえ直しに流す
	if event.is_action_pressed(&"home_cancel"):       # Q = 取りやめ(このモードで変えた分を戻して終了)
		get_viewport().set_input_as_handled()
		var n := revert_all()
		set_active(false)
		if _guide != null and n != 0:
			_guide.show_line("取りやめた(%d 棟を元に戻した)。" % n if n > 0 else "取りやめたが、元に戻せない建物があった(記録を書けない)。")
	elif event.is_action_pressed(&"home_confirm"):    # W = 保存して終了(変更は、そのたびに保存済み)
		get_viewport().set_input_as_handled()
		var changed := _orig.size()
		set_active(false)
		if _guide != null and changed > 0:
			_guide.show_line("保存して終えた(%d 棟)。" % changed)
	elif mode == Mode.HIDE and event.is_action_pressed(&"bldg_reset"):
		get_viewport().set_input_as_handled()
		_undo_hide()
	elif event.is_action_pressed(&"home_pick"):
		get_viewport().set_input_as_handled()
		_pick()
	elif mode == Mode.SINK and (event.is_action_pressed(&"bldg_align") or event.is_action_pressed(&"bldg_reset")
			or event.is_action_pressed(&"bldg_raise", true) or event.is_action_pressed(&"bldg_lower", true)):
		get_viewport().set_input_as_handled()
		_adjust(event)
	elif mode == Mode.COLLIDER and (event.is_action_pressed(&"bldg_align") or event.is_action_pressed(&"bldg_reset")
			or event.is_action_pressed(&"bldg_raise") or event.is_action_pressed(&"bldg_lower")
			or event.is_action_pressed(&"home_yaw_left") or event.is_action_pressed(&"home_yaw_right")):
		get_viewport().set_input_as_handled()
		_adjust_collider(event)


## 狙っている建物の底の高さを調節する(J / M / N / K)。M / N は押し続けると繰り返す。
func _adjust(event: InputEvent) -> void:
	if _hit < 0 or int(_props.collider_rows[_hit][1]) < 0:
		return
	if _props.is_hidden(_hit):
		if _guide != null:
			_guide.show_line("非表示の建物の底は、調節できない(先に表示に戻す)。")
		return
	var step := 1.0
	_remember(_hit)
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


## 狙っている建物の衝突判定の分割を調整する(J = 細かさ、M / N = 外周の寄せ ±0.5 m、K = 元に戻す)。分割していない建物は、何もしない。
func _adjust_collider(event: InputEvent) -> void:
	if _hit < 0 or not _props.can_split(_hit):
		return
	var info: Dictionary = _props.split_info(_hit)
	if info.is_empty():
		return
	_remember(_hit)
	var ok := true
	var method := int(info.get("method", 0))
	if event.is_action_pressed(&"bldg_align"):
		ok = _props.split_collider(_hit, (int(info.preset) + 1) % _props.preset_count(method))
		if not ok:
			ok = _props.split_collider(_hit, 0)                      # 次の細かさが取れなければ、最初の細かさへ戻る
	elif event.is_action_pressed(&"home_yaw_left") or event.is_action_pressed(&"home_yaw_right"):
		ok = false                                                  # 方式を替える(その方式の最初の細かさから、分け直す)。取れない方式は飛ばして、次の方式へ
		for step in range(1, _props.METHOD_NAMES.size()):
			ok = _props.split_collider(_hit, -1, -1.0, (method + step) % _props.METHOD_NAMES.size())
			if ok:
				break
	elif event.is_action_pressed(&"bldg_reset"):
		ok = _props.reset_split(_hit)
	elif event.is_action_pressed(&"bldg_raise"):
		ok = _props.set_split_inset(_hit, float(info.inset) + 0.5)
	else:
		ok = _props.set_split_inset(_hit, float(info.inset) - 0.5)
	if not ok and _guide != null:
		_guide.show_line("衝突判定を変えられなかった(記録 lod2_colliders.cfg を書けない、または屋根が取れない)。")
	_show_hit()


func _pick() -> void:
	if _hit < 0:
		return
	var row_info: Array = _props.collider_rows[_hit]
	if int(row_info[1]) < 0:
		return
	if mode == Mode.COLLIDER:
		if not _props.can_split(_hit):
			return
		_remember(_hit)
		var ok: bool = _props.reset_split(_hit) if _props.is_split(_hit) else _props.split_collider(_hit)
		if not ok and _guide != null:
			_guide.show_line("衝突判定を分けられなかった(屋根が取れない、または記録 lod2_colliders.cfg を書けない)。")
		_show_hit()
		return
	if mode == Mode.SINK:
		return                                   # めり込みの調節は、キー(J M N K)だけ。右クリックでは何もしない
	if mode == Mode.HIDE:
		if _props.is_zone_hidden(_hit):
			if _guide != null:
				_guide.show_line("端の山・空港の範囲の建物は、自動で隠している(山の範囲は、メニューで山を非表示にすると出る)。")
			return
		var before: bool = _props.is_hidden(_hit)
		_remember(_hit)
		if _props.toggle_hidden(_hit) == before:
			if _guide != null:
				_guide.show_line("非表示の記録(hidden_buildings.cfg)を書けなかったので、切り替えなかった。")
		else:
			_hide_undo.append(_hit)
		_show_hit()
		return
	if not SceneRouter.begin_preview(str(row_info[0]), int(row_info[1])):
		if _guide != null:
			_guide.show_line("この建物は、部屋にできない(低すぎる、または地形のデータが読めない)。")
		return
	SceneRouter.home_select_return = get_parent().capture_pose()      # 屋内で取消したら、この位置へ戻る(近くの別の建物を選び直せる)
	set_active(false)
	SceneRouter.go_indoor()


# --- 終わり方(W = 保存して終了・Q = 取りやめ・K = 1 つずつ戻す) -----------------------------------------

## 建物 ci の、入った時点の状態を控える(最初に変える直前だけ)。
func _remember(ci: int) -> void:
	if ci < 0 or _props == null:
		return
	if mode == Mode.COLLIDER:
		ci = _props.primary_of(ci)
	if _orig.has(ci):
		return
	match mode:
		Mode.HIDE:
			_orig[ci] = _props.is_hidden(ci)
		Mode.SINK:
			_orig[ci] = [_props.offset_of(ci), _props.offset_ref(ci)]
		Mode.COLLIDER:
			_orig[ci] = (_props.split_info(ci) as Dictionary).duplicate(true)


## このモードで変えた建物を、入った時点の状態へ戻す(Q)。戻り値 = 戻した棟数(戻せない建物があれば −1)。
func revert_all() -> int:
	var n := 0
	var failed := false
	for ci in _orig.keys():
		var o = _orig[ci]
		var ok := true
		var changed := false
		match mode:
			Mode.HIDE:
				changed = _props.is_hidden(ci) != bool(o)
				if changed:
					ok = _props.toggle_hidden(ci) == bool(o)
			Mode.SINK:
				changed = _props.offset_of(ci) != float(o[0]) or _props.offset_ref(ci) != int(o[1])
				if changed:
					ok = _props.change_offset(ci, float(o[0]), int(o[1]))
			Mode.COLLIDER:
				changed = _props.split_info(ci) != o
				if changed:
					ok = _props.restore_split(ci, o)
		if changed:
			n += 1
		failed = failed or not ok
	_orig.clear()
	_hide_undo.clear()
	return -1 if failed else n


## HIDE の K: 直前の切り替えを戻す。
func _undo_hide() -> void:
	if _hide_undo.is_empty():
		if _guide != null:
			_guide.show_line("戻す切り替えは無い。")
		return
	var ci: int = _hide_undo.pop_back()
	var before: bool = _props.is_hidden(ci)
	if _props.toggle_hidden(ci) == before and _guide != null:
		_guide.show_line("非表示の記録(hidden_buildings.cfg)を書けなかったので、戻せなかった。")
	_show_hit()

