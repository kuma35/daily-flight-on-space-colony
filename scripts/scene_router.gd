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

var _fade: ColorRect
var busy := false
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


## 屋内の建物(`home_location.gd`。`user://home.cfg`)。無ければ空(今までの部屋)。最初に読んだものを保つ。
func home() -> Dictionary:
	if not _home_loaded:
		_home = HomeLocation.load_home(ColonyPhysics)
		_home_loaded = true
	return _home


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


## 屋外へ出る(F-16 から降りるとき): 初期位置ではなく、その位置(pos。機首の向き forward)に、ビークルに乗った状態で現れる。
## 地面・建物にめり込まないよう、高度は地面の高さ+2 m 以上にする。端の壁の中には入らない。
func go_outdoor_at(pos: Vector3, forward: Vector3) -> void:
	_travel(OUTDOOR_SCENE, func(scene: Node) -> void: scene.spawn_in_vehicle(outdoor_transform_at(pos, forward)))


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


## 屋内へ入る。部屋の中に立つ。
func go_indoor() -> void:
	_travel(INDOOR_SCENE, _spawn_indoor)


## F-16 の出発の位置(屋外から乗るとき、ロボット・ビークルのいた場所の上空)。空なら、飛行の場面の既定(`dev.cfg` の `[f16_start]` か、足元・軸方向 0)。
## {angle_deg, axial_m, heading(1 = +軸方向、-1 = −軸方向)}。高度は、飛行の場面が決める(絶対高度 2000 ft。地形・建物と干渉しない高さ)。
var f16_start := {}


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


func _spawn_indoor(scene: Node) -> void:
	var player := scene.get_node_or_null("Player")
	if player == null:
		return
	player.global_transform = Transform3D(Basis.IDENTITY, INDOOR_SPAWN)
	player.velocity = Vector3.ZERO


## シーンを差し替え、読み込み後に on_ready を呼ぶ。
## JP: 出現のさせ方はシーンごとに違う(屋外はビークルごと空中、屋内はロボットが床に立つ)ので、
## ルーター側は「差し替えて暗転を戻す」ことだけを受け持つ。
func _travel(path: String, on_ready: Callable) -> void:
	if busy:
		return
	busy = true
	await _fade_to(1.0)

	get_tree().change_scene_to_file(path)
	# JP: change_scene_to_file は遅延実行なので、current_scene が入れ替わるまで待つ。
	await get_tree().process_frame
	await get_tree().process_frame

	var scene := get_tree().current_scene
	if scene != null:
		on_ready.call(scene)

	travelled.emit(path)
	await _fade_to(0.0)
	busy = false


func _fade_to(alpha: float) -> void:
	_fade.visible = true
	var tween := create_tween()
	tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)         # 一時停止中でも、暗転は止まらない(止まると、黒い画面で固まる)
	tween.tween_property(_fade, "color:a", alpha, FADE_TIME)
	await tween.finished
	_fade.visible = alpha > 0.0
