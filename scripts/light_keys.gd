extends RefCounted
## Time-of-day lighting keyframes shared by the indoor and outdoor scenes.
##
## JP: 時刻ごとの光のキーフレームと、その補間。
## 屋内(sky_lighting.gd)と屋外(colony_lighting.gd)で同じ色調を使うために切り出した。
## Phase 2 で調整した色をそのまま持ってきている(元プロジェクトの SPEC.md 7.5)。
##
## class_name は付けない。グローバルクラスのキャッシュが未生成の初回起動で
## パースエラーになることがあるため、利用側は preload して使う。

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

## 日中の霞の色。湿潤な空気の白さ。
const HAZE_COLOR := Color(0.92, 0.94, 0.96)
## 霞をどれだけ白へ寄せるか。ミラーが開いている度合いに比例させる。
const DAYTIME_HAZE := 0.28

## 互換レンダラー(`--compat` = gl_compatibility)のときだけ掛ける係数(2026-12-15)。
## JP: 互換レンダラーは昼が白っぽく見える(user 報告)ので、太陽・環境光の強さと霞を弱める。
## 値は仮。user が実機で見て調整する。1.0 で無効(Vulkan 系は影響しない)。
## 開発用に、環境変数 COMPAT_LIGHT_SCALE / COMPAT_HAZE_SCALE で上書きできる(試すときだけ)。
const COMPAT_LIGHT_SCALE := 0.5
const COMPAT_HAZE_SCALE := 0.3


static func _scale(name: String, default_value: float) -> float:
	var v := OS.get_environment(name)
	return v.to_float() if v.is_valid_float() else default_value


## 互換レンダラーで動いているか。
static func is_compat() -> bool:
	return RenderingServer.get_current_rendering_method() == "gl_compatibility"


## 時刻 h をはさむ2つのキーフレームを線形補間する。
static func sample(h: float) -> Dictionary:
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
	var k := _scale("COMPAT_LIGHT_SCALE", COMPAT_LIGHT_SCALE) if is_compat() else 1.0
	return {
		"sun_energy": lerpf(a["sun_energy"], b["sun_energy"], t) * k,
		"sun_color": a_sun.lerp(b["sun_color"], t),
		"ambient": a_ambient.lerp(b["ambient"], t),
		"ambient_energy": lerpf(a["ambient_energy"], b["ambient_energy"], t) * k,
		"background": a_background.lerp(b["background"], t),
		"ceiling": lerpf(a["ceiling"], b["ceiling"], t),
		"window": lerpf(a["window"], b["window"], t),
	}


## 霧の色。日中は白い霞へ寄せ、夜は空の色のまま暗く沈ませる。
static func fog_color(light: Dictionary) -> Color:
	var background: Color = light["background"]
	var haze := DAYTIME_HAZE * (_scale("COMPAT_HAZE_SCALE", COMPAT_HAZE_SCALE) if is_compat() else 1.0)
	return background.lerp(HAZE_COLOR, light["window"] * haze)
