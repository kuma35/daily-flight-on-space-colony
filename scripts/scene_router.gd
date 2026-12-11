extends Node
## 屋内と屋外のシーンを行き来する Autoload シングルトン。
##
## JP: 部屋(main.tscn)とコロニー内部(colony.tscn)は別シーンで、ドアで切り替える
## (元プロジェクトの SPEC.md 8.13)。TimeState / GravityState / ColonyPhysics は Autoload なので、
## 時刻はシーンをまたいで保たれる。
##
## 暗転用の CanvasLayer は自分で持つ。Autoload なのでシーンが入れ替わっても消えない。

signal travelled(scene_path: String)

const HomeLocation := preload("res://scripts/home_location.gd")

const INDOOR_SCENE := "res://scenes/main.tscn"
const OUTDOOR_SCENE := "res://scenes/colony.tscn"
const F16_SCENE := "res://scenes/f16.tscn"

## 暗転にかける秒数(片道)。
const FADE_TIME := 0.35

## 屋外へ出る位置。部屋の真上の空中。
## JP: 出口は描画せず `E` の切り替えだけにしたので、外へ出た瞬間から
## **ビークルに乗って部屋の上空に浮いている**状態で始める。
## 高度はコロニーの広がりが見えて、なお家が見分けられるあたりに取った。
const OUTDOOR_SPAWN_ANGLE := 0.0
const OUTDOOR_SPAWN_AXIAL := 0.0
const OUTDOOR_SPAWN_ALTITUDE := 120.0
## 屋内へ入る位置。部屋の中央寄り。
const INDOOR_SPAWN := Vector3(0.0, 0.0, 3.0)
## 屋内へ入る向き。窓(南の壁。部屋の +Z)のほうを向く(Godot の前方は -Z なので、Y 軸まわりに 180°)。
const INDOOR_SPAWN_BASIS := Basis(Vector3.UP, PI)

var _fade: ColorRect
## 読み込み中の表示(暗転の上。進捗の文字と進捗バー)。`loading_begin` / `loading_progress` / `loading_end`(`load_timer.gd` の `progress` が呼ぶ)。
var _loading_panel: Control
var _loading_label: Label
var _loading_bar: ProgressBar
var _loading_shown_ms := 0
var _loading_last_draw_ms := 0
## 進捗の描き直しの最小の間隔(ms)。描き直しは、その場で 1 フレームを描くので、頻繁にやると、読み込みが遅くなる。
const LOADING_REDRAW_MS := 100
var busy := false
## メニューの機体の切り替え(ロボット・ビークル・F-16・屋内)で場面を移したとき、移ったあとに ✈ の機体の枠を開いた状態(一時停止)から始める。
## JP: 切り替えのあとで、出現位置などを設定してから始めたいため(user 指示 2026-11-26)。メニュー(`menu_ui.gd`)が立て、移った先のメニューが消す。
var reopen_aircraft_menu := false
## F-16 の場面へ入ったあと、リプレイの選択画面(F7)を開くか。
## JP: ロボット・ビークル・屋内で F7 を押したとき立てる。f16_scene.gd が、場面の移動が終わったあとで開き、下ろす(SPECS/replay.md)。
var open_replay_browser_on_enter := false
var _home := {}
var _home_loaded := false

## 開発用の設定ファイル(`[f16_start]` と、屋外の開始位置 `[outdoor_start]`)。検査が差し替えられるよう、変数にしてある。リポジトリには入れない。
static var dev_cfg_path := "user://dev.cfg"
var _dev_start := {}
var _dev_start_loaded := false
## 開発用の屋外の開始を、もう使ったか(最初の 1 回だけ。屋内へ `E` で戻ったあとは、通常どおり)。
var dev_start_used := false


func _ready() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 128
	add_child(layer)

	_fade = ColorRect.new()
	_fade.color = Color(0, 0, 0, 0)
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	_fade.visible = false
	layer.add_child(_fade)
	_make_loading_panel(layer)
	# JP: 起動時も、読み込み(最初の場面。地形・LOD2 など数秒)の間、進捗を出す。最初の描画の数フレーム後に消す
	loading_begin("起動中")
	_end_startup_loading()


## 読み込み中の表示を作る(中央の文字と、進捗バー。暗転(_fade)の上)。
func _make_loading_panel(layer: CanvasLayer) -> void:
	_loading_panel = Control.new()
	_loading_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	_loading_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_loading_panel.visible = false
	var back := ColorRect.new()                         # 暗転を使わない起動時でも、背景が黒になるように
	back.color = Color(0, 0, 0, 1)
	back.set_anchors_preset(Control.PRESET_FULL_RECT)
	back.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_loading_panel.add_child(back)
	# JP: ダイアログ風のパネル(枠つき)。見出し + 進捗の文字 + 進捗バー
	# JP: Android(画面が約 15×7cm)では、メニューと同じく 2.2 倍にする(`menu_ui.gd` の ANDROID_SCALE。user 指示 2026-12-03)
	var k := 2.2 if OS.has_feature("android") else 1.0
	var dialog := PanelContainer.new()
	dialog.set_anchors_preset(Control.PRESET_CENTER)
	dialog.custom_minimum_size = Vector2(640, 0) * k
	dialog.position = Vector2(-320, -60) * k
	if k != 1.0:
		var t := Theme.new()
		t.default_font_size = int(16 * k)
		dialog.theme = t
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.09, 0.10, 0.12, 1.0)
	style.border_color = Color(0.45, 0.50, 0.58, 1.0)
	style.set_border_width_all(2)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(18 * k)
	dialog.add_theme_stylebox_override("panel", style)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", int(10 * k))
	var title := Label.new()
	title.text = "読み込み中"
	title.add_theme_font_size_override("font_size", int(20 * k))
	box.add_child(title)
	_loading_label = Label.new()
	_loading_label.text = "…"
	_loading_label.add_theme_color_override("font_color", Color(0.78, 0.82, 0.88))
	box.add_child(_loading_label)
	_loading_bar = ProgressBar.new()
	_loading_bar.min_value = 0.0
	_loading_bar.max_value = 1.0
	_loading_bar.show_percentage = false
	_loading_bar.custom_minimum_size = Vector2(600, 14) * k
	box.add_child(_loading_bar)
	dialog.add_child(box)
	_loading_panel.add_child(dialog)
	layer.add_child(_loading_panel)


## 読み込み中の表示を出す(title = 最初の文字)。
func loading_begin(title: String) -> void:
	_loading_shown_ms = Time.get_ticks_msec()
	_loading_last_draw_ms = _loading_shown_ms
	_loading_label.text = title
	_loading_bar.value = 0.0
	_loading_panel.visible = true
	# JP: 読み込み中は、3D の描画を止める(表示パネルだけを描く。描き直しが速くなる。途中の場面を描く無駄も省ける)
	get_tree().root.disable_3d = true
	RenderingServer.force_draw(true)


## 進捗(文字と 0〜1)を更新し、その場で描き直す(重い処理の途中でも、画面が更新される)。表示中でなければ何もしない。
func loading_progress(text: String, fraction: float) -> void:
	if _loading_panel == null or not _loading_panel.visible:
		return
	_loading_label.text = "%s  (%d%%)" % [text, int(clampf(fraction, 0.0, 1.0) * 100.0)]
	_loading_bar.value = clampf(fraction, 0.0, 1.0)
	var now := Time.get_ticks_msec()
	if now - _loading_last_draw_ms < LOADING_REDRAW_MS:
		return
	_loading_last_draw_ms = now
	RenderingServer.force_draw(true)


## 場面が重い構築を「表示を描いてから」行うために、読み込み中の表示を消さないでおく数(`loading_holds += 1` → 構築 → `-= 1`)。
var loading_holds := 0


## 読み込み中の表示を消す。3D の描画を戻したあと、数フレームは表示を残す(戻した最初の描画は、GPU へのアップロードで 1 秒以上止まる。
## その間、表示が消えて黒い画面のまま待たされないよう、止まっている間も前のフレームの表示が見えるようにする)。呼び出し側は await してよい。
func loading_end() -> void:
	while loading_holds > 0:                      # 場面が、自分の重い構築を数フレーム遅らせている間は、表示を保つ(`indoor_scene.gd`)
		await get_tree().process_frame
	if _loading_panel != null and _loading_panel.visible:
		_loading_label.text = "描画の準備中…  (100%)"
		_loading_bar.value = 1.0
	get_tree().root.disable_3d = false
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame
	if _loading_panel != null:
		_loading_panel.visible = false


## 起動時の表示を、最初の場面が描かれてから消す(`_ready` の最後に呼ばれ、場面の読み込みが終わったあと、数フレーム待つ)。
func _end_startup_loading() -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	# JP: 起動直後に _travel が始まっていたら、表示の持ち主は _travel(そちらが消す)。ここでは消さない
	if not busy:
		await loading_end()


## 屋内の建物(`home_location.gd`。`user://home.cfg`)。無ければ空(今までの部屋)。最初に読んだものを保つ。
func home() -> Dictionary:
	if previewing:
		return _preview_home
	if not _home_loaded:
		if not _home_startup_read:
			_home_startup = HomeLocation.read_values()            # 起動時の値を、初期値・リセット値として持つ(ホームが無効でも、そのまま)
			_home_startup_read = true
		_home = HomeLocation.home_from_values(ColonyPhysics, HomeLocation.read_values())
		_home_loaded = true
	return _home


## 起動時に読んだ `home.cfg` の値(初期値・リセット値)。ホームが無効(地形が無いなど)でも、読んだ値のまま持つ。
var _home_startup := {}
var _home_startup_read := false
## ホーム選択の試行中(屋内の部屋を、選んだ建物の仮の設定で見ている間)。`home()` は試行中の値を返す。
var previewing := false
var preview_values := {}
var _preview_history: Array = []        # 試行の調節の履歴([値, ホーム])。K で 1 つずつ戻す
var _preview_home := {}
## 屋外の場面へ出たら、すぐホームの選択モードにする(屋内のメニューから「ホームを選ぶ」を押したとき)。
var home_select_pending := false
## ホームの選択で屋内へ入る直前の、屋外の位置・向き(`colony_scene.gd` の `capture_pose`)。試行の取消で、ここへ戻って選択モードを続ける。
var home_select_return := {}


## 起動時の値(空 = 設定ファイルが無かった)。`home()` を一度呼んでから読む。
func home_startup_values() -> Dictionary:
	home()
	return _home_startup


## 建物(地形のフォルダ名 terrain の buildings.f32 の行 row)を、仮のホームにして試行を始める。初期値は、最上階・向き 0°。
## 作れなければ(低すぎる建物など)false。屋内へ移るのは呼び出し側(`go_indoor`)。
func begin_preview(terrain: String, row: int) -> bool:
	home()                                                  # 起動時の値を先に読んでおく
	var values := {"terrain": terrain, "building": row, "window_yaw_deg": 0.0, "floor_mode": "top", "window_below_roof_m": 2.0}
	var cur := HomeLocation.read_values()
	if str(cur.get("terrain", "")) == terrain and int(cur.get("building", -1)) == row:
		values = cur                                        # 今のホームの建物を選び直すときは、今の向き・階から始める
	var h := HomeLocation.home_from_values(ColonyPhysics, values)
	if h.is_empty():                                        # 最上階の部屋が作れない低い建物は、1 階
		values["floor_mode"] = "level"
		values["floor_m"] = 0.0
		h = HomeLocation.home_from_values(ColonyPhysics, values)
	if h.is_empty():
		return false
	preview_values = values
	_preview_home = h
	_preview_history.clear()
	previewing = true
	return true


## 試行中の値を、向き dyaw(度)・床 dfloor(m)だけ動かす。新しいホームの情報を返す(部屋の座標系の変換などが変わる)。
func preview_adjust(dyaw: float, dfloor: float) -> Dictionary:
	if not previewing:
		return {}
	var values := preview_values.duplicate()
	values["window_yaw_deg"] = wrapf(float(values["window_yaw_deg"]) + dyaw, -180.0, 180.0)
	if dfloor != 0.0:
		values["floor_mode"] = "level"
		values["floor_m"] = float(_preview_home.floor_offset) + dfloor
	var h := HomeLocation.home_from_values(ColonyPhysics, values)
	if h.is_empty():
		return _preview_home
	if values["floor_mode"] == "level":
		values["floor_m"] = h.floor_offset                  # クランプ後の値を持つ
	_preview_history.append([preview_values, _preview_home])
	preview_values = values
	_preview_home = h
	return h


## 試行中の値を `home.cfg` に保存して、ホームにする。書けなければ false(試行は続く)。
func commit_preview() -> bool:
	if not previewing:
		return false
	if not HomeLocation.save_values(preview_values):
		return false
	_home = _preview_home
	_home_loaded = true
	previewing = false
	home_select_return = {}
	return true


## 試行の直前の調節(向き・階)を 1 つ戻す(K。2026-12-03 user 指示)。戻すものが無ければ、今の値のまま。
func preview_undo() -> Dictionary:
	if not previewing or _preview_history.is_empty():
		return _preview_home
	var last: Array = _preview_history.pop_back()
	preview_values = last[0]
	_preview_home = last[1]
	return _preview_home


## 試行をやめる(元のホームのまま)。部屋の作り直しは、呼び出し側(`go_indoor`)。
func cancel_preview() -> void:
	previewing = false


## ホームを、起動時に読んだ値へ戻して、`home.cfg` も書き戻す。書けなければ false。
func reset_home_to_startup() -> bool:
	var startup := home_startup_values()
	previewing = false
	home_select_return = {}
	if HomeLocation.read_values() == startup:
		_home_loaded = false                                # すでに同じ(ファイルを書き直さない。手書きのコメントを残す)
		return true
	if not HomeLocation.save_values(startup):
		return false
	_home_loaded = false                                    # 次の `home()` で、ファイルから読み直す
	return true


## 開発用の屋外の開始位置(`user://dev.cfg` の `[outdoor_start]`)。`enabled = true` のときだけ、{angle_deg, axial_m, heading_deg} を返す。無ければ空。
##   [outdoor_start]
##   enabled=true
##   angle_deg=1.05        ; 円周方向の角度(度。0 = 倉敷のセクタの中心。スピンワードが正)
##   axial_m=-4980.0       ; 軸方向の位置(m)
##   heading_deg=180.0     ; ロボットの向き(0 = +軸方向、90 = スピンワード側、180 = −軸方向)
## ゲームを起動すると、屋内を飛ばして、屋外のこの位置に**ロボット**が立った状態で始まる(登れない崖の確認など)。
func dev_outdoor_start() -> Dictionary:
	if not _dev_start_loaded:
		_dev_start_loaded = true
		var cfg := ConfigFile.new()
		var loaded := cfg.load(dev_cfg_path) == OK
		var enabled = cfg.get_value("outdoor_start", "enabled", false) if loaded else false
		# JP: 手で `enabled="true"`(引用符つき)と書いても動くよう、文字列も受ける(`bool("true")` はエラーになる)
		var on: bool = enabled == true or str(enabled).to_lower() == "true"
		if loaded and on:
			_dev_start = {
				"angle_deg": float(cfg.get_value("outdoor_start", "angle_deg", 0.0)),
				"axial_m": clampf(float(cfg.get_value("outdoor_start", "axial_m", 0.0)), -ColonyPhysics.LENGTH * 0.5 + 1.0, ColonyPhysics.LENGTH * 0.5 - 1.0),
				"heading_deg": float(cfg.get_value("outdoor_start", "heading_deg", 0.0)),
			}
	return _dev_start


## 開発用の屋外の開始位置から、ロボットが立つ変換(地面の高さの上。向き heading_deg)。
## surface_transform の yaw の正は、反スピンワード側へ回すので、heading(正 = スピンワード側)の符号を反転して渡す。
func dev_outdoor_robot_transform() -> Transform3D:
	var d := dev_outdoor_start()
	var pos := ColonyPhysics.surface_position(d.angle_deg, d.axial_m)
	return ColonyPhysics.surface_transform(d.angle_deg, d.axial_m, ColonyPhysics.ground_height_at(pos), -d.heading_deg)


## 開発用の屋外の開始: 屋外の場面へ、ロボットが立った状態で出る。
func go_outdoor_dev() -> void:
	_travel(OUTDOOR_SCENE, func(scene: Node) -> void: scene.spawn_robot(dev_outdoor_robot_transform()))


## 屋外へ出るときの出現の位置(ビークルで、屋内の建物の上空。建物が無ければ今までの、部屋の上空)。
func outdoor_spawn_transform() -> Transform3D:
	var h := home()
	if h.is_empty():
		return ColonyPhysics.surface_transform(OUTDOOR_SPAWN_ANGLE, OUTDOOR_SPAWN_AXIAL, OUTDOOR_SPAWN_ALTITUDE)
	return ColonyPhysics.surface_transform(h.angle_deg, h.axial, h.floor_h + OUTDOOR_SPAWN_ALTITUDE)


## 屋外へ出る。部屋の上空に、ビークルに乗った状態で現れる。
func go_outdoor() -> void:
	_travel(OUTDOOR_SCENE, _spawn_outdoor)


## 屋内から、ロボットで屋外へ出る。ホームの建物があれば、その位置の地面に立つ(`go_outdoor_robot_at`)。
## ホームが無い(地形なしの lite など)ときは、床の高さに立たず、ビークルと同じ高さ(建物の屋根より上)に現れて、落ちる(ロボットは頑丈。2026-11-29)。
func go_outdoor_robot_from_indoor() -> void:
	if home().is_empty():
		_travel(OUTDOOR_SCENE, func(scene: Node) -> void: scene.spawn_robot(outdoor_spawn_transform()))
		return
	go_outdoor_robot_at(outdoor_spawn_transform().origin, Vector3.RIGHT)


## 屋外へ出る(F-16 から降りるとき): 初期位置ではなく、その位置(pos。機首の向き forward)に、ビークルに乗った状態で現れる。
## 地面・建物にめり込まないよう、高度は地面の高さ+2 m 以上にする。端の壁の中には入らない。
func go_outdoor_at(pos: Vector3, forward: Vector3) -> void:
	_travel(OUTDOOR_SCENE, func(scene: Node) -> void: scene.spawn_in_vehicle(outdoor_transform_at(pos, forward)))


## 屋外へ出る(機体選択でロボットを選んだとき): pos・forward の地面に、ロボットが立った状態で現れる。ビークルは、その横の地面に置かれる。
func go_outdoor_robot_at(pos: Vector3, forward: Vector3) -> void:
	_travel(OUTDOOR_SCENE, func(scene: Node) -> void:
		var t := outdoor_transform_at(pos, forward)
		var axial := t.origin.x
		var angle := ColonyPhysics.angle_deg_at(t.origin)
		var ground := ColonyPhysics.ground_height_at(ColonyPhysics.surface_position(angle, axial, 0.0))
		var stand := ColonyPhysics.surface_transform(angle, axial, ground)
		scene.spawn_robot(Transform3D(t.basis, stand.origin)))


## go_outdoor_at の出現の変換(検査のため分けてある)。
func outdoor_transform_at(pos: Vector3, forward: Vector3) -> Transform3D:
	var axial := clampf(pos.x, -ColonyPhysics.LENGTH * 0.5 + 1.0, ColonyPhysics.LENGTH * 0.5 - 1.0)
	var angle := ColonyPhysics.angle_deg_at(pos)
	var ground_pos := ColonyPhysics.surface_position(angle, axial, 0.0)
	var altitude := maxf(ColonyPhysics.RADIUS - ColonyPhysics.radius_at(pos), ColonyPhysics.ground_height_at(ground_pos) + 2.0)
	var place := ColonyPhysics.surface_transform(angle, axial, altitude)
	var up := ColonyPhysics.up_at(place.origin)
	var fwd := forward - up * forward.dot(up)                  # 水平な成分だけ
	if fwd.length() < 0.01:
		return place                                           # ほぼ真上・真下を向いていたら、既定の向き
	fwd = fwd.normalized()
	return Transform3D(Basis(fwd.cross(up), up, -fwd).orthonormalized(), place.origin)


## ホームの試行を取消して、屋外の、選ぶ直前の位置へ戻り、選択モードを続ける(`home_select_return` が空なら、ふつうに屋外へ出る)。
func go_outdoor_restore() -> void:
	var pose := home_select_return
	home_select_return = {}
	if pose.is_empty():
		home_select_pending = true
		go_outdoor()
		return
	_travel(OUTDOOR_SCENE, func(scene: Node) -> void:
		scene.restore_pose(pose)
		scene.toggle_home_select())


## 屋内へ入る。部屋の中に立つ。
func go_indoor() -> void:
	_travel(INDOOR_SCENE, _spawn_indoor)


## F-16 の出発の位置(屋外から乗るとき、ロボット・ビークルのいた場所の上空)。空なら、飛行の場面の既定(`dev.cfg` の `[f16_start]` か、足元・軸方向 0)。
## {angle_deg, axial_m, heading(1 = +軸方向、-1 = −軸方向)}。高度は、飛行の場面が決める(絶対高度 2000 ft。地形・建物と干渉しない高さ)。
var f16_start := {}
## 飛行の場面で乗る機種(`AircraftSpec` の id。"f16" か、追加の機種)。メニューが、場面を開く前に決める。
var aircraft_type := "f16"


## F-16 に乗る。飛行の場面は、自分で出発の状態を作る(f16_scene.gd の reset_to_start)ので、出現の処理は無い。
## start が空でなければ、その位置の上空から始める(`f16_start`)。
func go_f16(start := {}) -> void:
	f16_start = start
	_travel(F16_SCENE, func(_scene: Node) -> void: pass)


## 屋外から F-16 に乗る: ロボット・ビークルのいた場所(pos)の上空から、forward(その向き)の軸方向の側へ向かって始める。
func go_f16_from(pos: Vector3, forward: Vector3) -> void:
	go_f16({
		"angle_deg": ColonyPhysics.angle_deg_at(pos), "axial_m": pos.x,
		"heading": 1.0 if forward.x >= 0.0 else -1.0,
	})


func _spawn_outdoor(scene: Node) -> void:
	scene.spawn_in_vehicle(outdoor_spawn_transform())
	if home_select_pending:
		home_select_pending = false
		if scene.has_method("toggle_home_select"):
			scene.toggle_home_select()


func _spawn_indoor(scene: Node) -> void:
	var player := scene.get_node_or_null("Player")
	if player == null:
		return
	player.global_transform = Transform3D(INDOOR_SPAWN_BASIS, INDOOR_SPAWN)
	player.velocity = Vector3.ZERO


## シーンを差し替え、読み込み後に on_ready を呼ぶ。
## JP: 出現のさせ方はシーンごとに違う(屋外はビークルごと空中、屋内はロボットが床に立つ)ので、
## ルーター側は「差し替えて暗転を戻す」ことだけを受け持つ。
func _travel(path: String, on_ready: Callable) -> void:
	if busy:
		return
	busy = true
	TimeState.hold = false           # P の静止は、場面を移ったら解く(新しい場面が静止のまま始まらないように。マウスは、新しい場面が取る)
	await _fade_to(1.0)

	# JP: 暗転したら、読み込み中の表示を出し、1 フレーム描いてから、場面を差し替える(差し替えは同期で、数秒かかることがある。その間、画面は更新できない
	#     が、読み込みの途中で `loading_progress`(`LoadTimer.progress`)が、その場で描き直す)
	loading_begin("読み込み中…")
	await get_tree().process_frame
	var err := get_tree().change_scene_to_file(path)
	if err != OK:
		push_error("場面を読み込めない: %s (%d)" % [path, err])
		await loading_end()
		await _fade_to(0.0)
		busy = false
		return
	# JP: change_scene_to_file は遅延実行なので、current_scene が入れ替わるまで待つ。
	await get_tree().process_frame
	await get_tree().process_frame

	var scene := get_tree().current_scene
	if scene != null:
		on_ready.call(scene)

	travelled.emit(path)
	await loading_end()
	await _fade_to(0.0)
	busy = false


func _fade_to(alpha: float) -> void:
	_fade.visible = true
	var tween := create_tween()
	tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)         # 一時停止中でも、暗転は止まらない(止まると、黒い画面で固まる)
	tween.tween_property(_fade, "color:a", alpha, FADE_TIME)
	await tween.finished
	_fade.visible = alpha > 0.0
