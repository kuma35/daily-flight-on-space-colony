extends Node3D
## 時刻に応じて部屋と窓外の光を変えるビュー側の処理。room.tscn のルートに付ける。
## TimeState が持つ時刻を読むだけで、時間そのものは操作しない。
##
## 昼夜はコロニー外部のミラーの開閉で作られる設定なので、
## 夜間は太陽光を完全に切り、室内の人工照明(天井灯)に切り替える。

## 南中時の太陽高度(度)。真上まで上げると窓から光が入らなくなるので抑えている。
const SUN_MAX_ALTITUDE_DEG := 62.0
## 日の出・日の入り時の方位の振れ幅(度)。0 が真南、正が東寄り。
const SUN_AZIMUTH_DEG := 55.0
## 天井灯の基準の明るさ。キーフレームの ceiling 倍率を掛けて使う。
const CEILING_BASE_ENERGY := 4.0

## 屋外(colony.tscn)の霧の濃さ。窓の外に本物のコロニーを置いたとき(`set_world`)、これに揃える。
const OUTDOOR_FOG_DENSITY := 5e-05

## 時刻ごとの光のキーフレーム。屋外シーンと色調を揃えるため共有している。
const LightKeys := preload("res://scripts/light_keys.gd")

@onready var sun: DirectionalLight3D = $SunLight
@onready var ceiling_light: OmniLight3D = $CeilingLight
@onready var environment: Environment = $WorldEnvironment.environment
# 型注釈を付けていないのは意図的。colony_view.gd に class_name を付けて静的型で受けると、
# グローバルクラスのキャッシュが未生成の初回起動でパースエラーになるため。
@onready var colony_view = $ColonyView

## 本物のコロニー(地形つき)を窓の外に置いたとき(`set_world`)の、シェルと小物。無ければ、簡易な景色(colony_view)。
var _world_shell
var _world_props


func _ready() -> void:
	_apply(TimeState.hour_float())


## 窓の外の景色を、本物のコロニー(`ColonyShell` と `ColonyProps`。地形つき)に差し替える。簡易な景色(ColonyView)は捨てる。
func set_world(shell, props) -> void:
	_world_shell = shell
	_world_props = props
	environment.fog_density = OUTDOOR_FOG_DENSITY                # 窓の外の本物のコロニーは、屋外と同じ霧の濃さで見せる(部屋の霧は、簡易な景色用に濃い)
	if colony_view != null:
		colony_view.queue_free()
		colony_view = null
	_apply(TimeState.hour_float())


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

	var ceiling: float = light["ceiling"]
	ceiling_light.visible = ceiling > 0.0
	if ceiling_light.visible:
		ceiling_light.light_energy = CEILING_BASE_ENERGY * ceiling

	environment.ambient_light_color = light["ambient"]
	environment.ambient_light_energy = light["ambient_energy"]
	environment.background_color = light["background"]
	# 遠景を空の色に溶かして 6km スケールの奥行きを出す。
	environment.fog_light_color = LightKeys.fog_color(light)

	# 向かいの採光窓はミラーが開いている間だけ光る
	if _world_shell != null:
		_world_shell.set_window_glow(light["window"], light["sun_color"])
		_world_shell.set_street_lights(1.0 - light["window"])
		if _world_props != null:
			_world_props.set_building_glow(1.0 - light["window"])        # 夜は建物を少し明るくする(屋外と同じ)
	elif colony_view != null:
		colony_view.set_window_glow(light["window"], light["sun_color"])


## 太陽の向き。南東の低い位置から昇り、南(+Z)を最高高度で通って南西へ沈む。
## 窓は南壁(+Z)にあるので、この軌道だと一日を通して窓から光が差し込み、
## 床に落ちる光の帯が朝夕は奥まで伸び、正午は窓の足元に縮む。
## 真東から真西の軌道にすると朝夕の光が南壁と平行になり窓に入らないため、
## 方位を南寄りに振っている(ミラー式なので採光の向きは設定で決められる)。
func _sun_basis(h: float) -> Basis:
	var t := clampf(
		inverse_lerp(TimeState.SUNRISE_HOUR, TimeState.SUNSET_HOUR, h), 0.0, 1.0
	)
	var azimuth := lerpf(
		deg_to_rad(SUN_AZIMUTH_DEG), -deg_to_rad(SUN_AZIMUTH_DEG), t
	)
	var altitude := sin(t * PI) * deg_to_rad(SUN_MAX_ALTITUDE_DEG)
	var sun_position := Vector3(
		sin(azimuth) * cos(altitude), sin(altitude), cos(azimuth) * cos(altitude)
	)
	# DirectionalLight3D は -Z 方向へ光を出すので、太陽から部屋へ向かう向きに合わせる
	return Basis.looking_at(-sun_position, Vector3.UP)
