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
## 日中の霞の色。湿潤な空気の白さ。
const HAZE_COLOR := Color(0.92, 0.94, 0.96)
## 霞をどれだけ白へ寄せるか。ミラーが開いている度合いに比例させる。
const DAYTIME_HAZE := 0.28

## 時刻ごとの光のキーフレーム。hour の昇順に並べ、線形補間して使う。
## 末尾の 24.0 は 0.0 と同じ値にして日をまたぐ補間をつなぐ。
## sun_energy が 0 の区間がミラーを閉じている時間帯にあたる。
const LIGHT_KEYS := [
	{
		"hour": 0.0,  # 深夜
		"sun_energy": 0.0, "sun_color": Color(0.5, 0.6, 0.9),
		"ambient": Color(0.30, 0.31, 0.34), "ambient_energy": 0.32,
		"background": Color(0.02, 0.03, 0.06), "ceiling": 1.0, "window": 0.0,
	},
	{
		"hour": 5.5,  # 夜明け前。ミラーが開く直前
		"sun_energy": 0.0, "sun_color": Color(1.0, 0.60, 0.40),
		"ambient": Color(0.34, 0.38, 0.44), "ambient_energy": 0.34,
		"background": Color(0.12, 0.14, 0.21), "ceiling": 1.0, "window": 0.05,
	},
	{
		"hour": 6.5,  # 朝。ミラーが開ききった直後
		"sun_energy": 1.1, "sun_color": Color(1.0, 0.88, 0.76),
		"ambient": Color(0.60, 0.65, 0.70), "ambient_energy": 0.46,
		"background": Color(0.80, 0.78, 0.74), "ceiling": 0.35, "window": 0.9,
	},
	{
		"hour": 12.0,  # 正午
		"sun_energy": 1.6, "sun_color": Color(1.0, 0.97, 0.92),
		"ambient": Color(0.82, 0.86, 0.92), "ambient_energy": 0.60,
		"background": Color(0.62, 0.74, 0.83), "ceiling": 0.0, "window": 1.0,
	},
	{
		"hour": 17.0,  # 夕方
		"sun_energy": 1.2, "sun_color": Color(1.0, 0.86, 0.70),
		"ambient": Color(0.76, 0.75, 0.74), "ambient_energy": 0.50,
		"background": Color(0.82, 0.70, 0.63), "ceiling": 0.15, "window": 0.85,
	},
	{
		"hour": 18.5,  # 日没後。ミラーが閉じきった直後
		"sun_energy": 0.0, "sun_color": Color(1.0, 0.50, 0.35),
		"ambient": Color(0.36, 0.37, 0.42), "ambient_energy": 0.36,
		"background": Color(0.17, 0.16, 0.23), "ceiling": 1.0, "window": 0.05,
	},
	{
		"hour": 24.0,  # 0.0 と同値。日をまたぐ補間用
		"sun_energy": 0.0, "sun_color": Color(0.5, 0.6, 0.9),
		"ambient": Color(0.30, 0.31, 0.34), "ambient_energy": 0.32,
		"background": Color(0.02, 0.03, 0.06), "ceiling": 1.0, "window": 0.0,
	},
]

@onready var sun: DirectionalLight3D = $SunLight
@onready var ceiling_light: OmniLight3D = $CeilingLight
@onready var environment: Environment = $WorldEnvironment.environment
# 型注釈を付けていないのは意図的。colony_view.gd に class_name を付けて静的型で受けると、
# グローバルクラスのキャッシュが未生成の初回起動でパースエラーになるため。
@onready var colony_view = $ColonyView


func _ready() -> void:
	_apply(TimeState.hour_float())


func _process(_delta: float) -> void:
	# 太陽の角度も色も連続的に変わるので、分単位のシグナルではなく毎フレーム反映する
	_apply(TimeState.hour_float())


func _apply(h: float) -> void:
	var light := _sample(h)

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
	# 日中は湿った空気の白い霞に寄せ、夜は空の色のまま暗く沈ませる。
	var background: Color = light["background"]
	var haze: float = light["window"] * DAYTIME_HAZE
	environment.fog_light_color = background.lerp(HAZE_COLOR, haze)

	# 向かいの採光窓はミラーが開いている間だけ光る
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


## 時刻 h をはさむ2つのキーフレームを線形補間する。
func _sample(h: float) -> Dictionary:
	var index := 0
	for i in range(LIGHT_KEYS.size() - 1):
		if h >= LIGHT_KEYS[i]["hour"] and h <= LIGHT_KEYS[i + 1]["hour"]:
			index = i
			break
	var a: Dictionary = LIGHT_KEYS[index]
	var b: Dictionary = LIGHT_KEYS[index + 1]
	var a_hour: float = a["hour"]
	var b_hour: float = b["hour"]
	var t := inverse_lerp(a_hour, b_hour, clampf(h, a_hour, b_hour))
	var a_sun: Color = a["sun_color"]
	var a_ambient: Color = a["ambient"]
	var a_background: Color = a["background"]
	return {
		"sun_energy": lerpf(a["sun_energy"], b["sun_energy"], t),
		"sun_color": a_sun.lerp(b["sun_color"], t),
		"ambient": a_ambient.lerp(b["ambient"], t),
		"ambient_energy": lerpf(a["ambient_energy"], b["ambient_energy"], t),
		"background": a_background.lerp(b["background"], t),
		"ceiling": lerpf(a["ceiling"], b["ceiling"], t),
		"window": lerpf(a["window"], b["window"], t),
	}
