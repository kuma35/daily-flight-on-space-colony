extends Node3D
## 屋外(コロニー内部)の時刻連動照明。
##
## JP: 屋内(sky_lighting.gd)と同じキーフレームを使い、色調を揃える(元プロジェクトの SPEC.md 8.14)。
## 違うのは太陽の向きの決め方で、コロニーの中では光は採光窓から
## 中心軸方向に向かって降りてくる。
##
## **太陽光の向きは操縦中の機体に追従させる。** 内壁を一周すると「下」の向きが
## 一周ぶん回るので、向きを固定すると半周した先で光が地面の裏から差すことになる。
## 実際には採光窓が円周に3本走っていて、内壁のどこにいても頭上から光が届く。
## DirectionalLight3D 1灯でそれを近似するため、機体の位置での「上」を基準に向きを組み立てる。

const LightKeys := preload("res://scripts/light_keys.gd")

## 朝夕の光の傾き(度)。円周方向に振る。0 なら真上から。
const SUN_TILT_DEG := 55.0

@onready var sun: DirectionalLight3D = $SunLight

## 光の基準にする機体。コロニーシーンのルートが乗り換えのたびに差し替える。
var _follow: Node3D
var _environment: Environment
# 型注釈を付けていないのは意図的。sky_lighting.gd と同じ理由(class_name を避けている)。
var _shell
var _props


func _ready() -> void:
	var scene := get_parent()
	_environment = scene.get_node("WorldEnvironment").environment
	_shell = scene.get_node("ColonyShell")
	_props = scene.get_node_or_null("ColonyProps")
	# 設定「影」(0 = 描かない)。影が無いときは、影の地図(ディレクショナル・シャドウ・アトラス)も最小にして、メモリを節約する
	var shadows: bool = GameSettings.get_value("shadows") >= 0.5
	sun.shadow_enabled = shadows
	if not shadows:
		RenderingServer.directional_shadow_atlas_set_size(256, false)
	_apply(TimeState.hour_float())


## 太陽の向きの基準にする機体を差し替える。
func follow(body: Node3D) -> void:
	_follow = body


func _process(_delta: float) -> void:
	# 太陽の角度も色も連続的に変わるので、分単位のシグナルではなく毎フレーム反映する
	_apply(TimeState.hour_float())


func _apply(h: float) -> void:
	var light := LightKeys.sample(h)

	var sun_energy: float = light["sun_energy"]
	sun.visible = sun_energy > 0.0
	if sun.visible:
		sun.light_energy = sun_energy
		sun.light_color = light["sun_color"]
		var sun_transform := sun.transform
		sun_transform.basis = _sun_basis(h)
		sun.transform = sun_transform

	_environment.ambient_light_color = light["ambient"]
	_environment.ambient_light_energy = light["ambient_energy"]
	_environment.background_color = light["background"]
	_environment.fog_light_color = LightKeys.fog_color(light)

	# 採光窓はミラーが開いている間だけ光る。夜は街明かりだけが残る。
	_shell.set_window_glow(light["window"], light["sun_color"])
	_shell.set_street_lights(1.0 - light["window"])
	# 夜は、地形の建物を少し明るくする(夜の風景が寂しいため。昼と同じ明るさでもよい。後で調整する)。
	if _props != null:
		_props.set_building_glow(1.0 - light["window"])


## 太陽の向き。頭上の採光窓から差し、朝夕は円周方向に傾く。
## JP: 機体の位置での「上」を、円筒軸(X)まわりに傾けて太陽の方向とする。
## 正の回転はスピンワード側へ倒れるので、朝はスピンワード側の窓から、
## 夕方はアンチスピンワード側の窓から差すことになる。
func _sun_basis(h: float) -> Basis:
	var pivot := _follow.global_position if _follow != null else Vector3(0.0, 0.0, -ColonyPhysics.RADIUS)
	var up := ColonyPhysics.up_at(pivot)

	var t := clampf(
		inverse_lerp(TimeState.SUNRISE_HOUR, TimeState.SUNSET_HOUR, h), 0.0, 1.0
	)
	var tilt := lerpf(deg_to_rad(SUN_TILT_DEG), -deg_to_rad(SUN_TILT_DEG), t)
	var sun_direction := up.rotated(Vector3(1.0, 0.0, 0.0), tilt)

	# DirectionalLight3D は -Z 方向へ光を出すので、太陽から地面へ向かう向きに合わせる。
	# 上向きヒントは円筒軸。sun_direction は必ず YZ 平面にあるので平行にならない。
	return Basis.looking_at(-sun_direction, Vector3(1.0, 0.0, 0.0))
