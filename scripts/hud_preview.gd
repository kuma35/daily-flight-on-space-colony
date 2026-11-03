extends Node3D
## Preview scene that sways the HUD and a 3D camera through some attitudes.
##
## JP: HUD(scenes/hud_f16.tscn)の見た目を確かめるためのプレビュー。フライトモデルが
## まだ無いので、ピッチ・ロール・方位・速度・高度を時間でゆっくり揺らすだけ。
## 3D カメラも同じ姿勢に傾けるので、HUD の水平線が景色の地平線に重なって見える。
## `U` で単位(ノット/フィート ⇄ km/h/m)、`K` で色(緑→アンバー→赤→白)を切り替え、`Esc` で終了。
##
##   godot4 --path . res://scenes/hud_preview.tscn

@onready var _camera: Camera3D = $Camera3D
@onready var _hud: Control = $HudLayer/HudF16

var _t := 0.0


func _ready() -> void:
	_hud.vertical_fov_deg = _camera.fov


func _process(delta: float) -> void:
	_t += delta
	var pitch := 15.0 * sin(_t * 0.4)
	var roll := 40.0 * sin(_t * 0.27)
	var heading := fposmod(_t * 8.0, 360.0)
	# JP: Godot の回転順は YXZ(ヨー→ピッチ→ロール)。右翼下げを正とするので Z は符号を反転する。
	_camera.rotation_degrees = Vector3(pitch, -heading, -roll)
	_hud.pitch_deg = pitch
	_hud.roll_deg = roll
	_hud.heading_deg = heading
	_hud.airspeed = 140.0 + 40.0 * sin(_t * 0.3)
	_hud.radar_altitude = 400.0 + 300.0 * sin(_t * 0.2)
	_hud.altitude = _hud.radar_altitude + 250.0
	_hud.fpm_offset_deg = Vector2(2.0 * sin(_t * 0.5), -3.0 + 1.5 * sin(_t * 0.35))
	_hud.g_load = 1.0 + 0.8 * absf(sin(_t * 0.27))
	_hud.max_g = maxf(_hud.max_g, _hud.g_load)
	_hud.mach = _hud.airspeed / 340.0


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode == KEY_U:
			_hud.units = 1 - _hud.units
		elif event.physical_keycode == KEY_K:
			_hud.color_preset = (_hud.color_preset + 1) % 4
		elif event.physical_keycode == KEY_ESCAPE:
			get_tree().quit()
