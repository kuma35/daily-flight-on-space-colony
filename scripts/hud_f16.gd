@tool
extends Control
## F-16 style head-up display, drawn in 2D over the 3D view.
##
## JP: F-16 の HUD を参考にした飛行用の HUD(AIRCRAFT.md)。描くだけで、値は外から入れる。
## どう動かすか(どの値をどう計算して入れるか)はフライトモデルを作るときに決める。
##
## 入力はすべて SI(m/s・m・度)で受け取り、表示の単位は `units` で切り替える。
## 既定は F-16 と同じノット・フィート。色は `color_preset` で緑・アンバー・赤・任意色から選ぶ。
## 単位と色は、メニュー(`UiState`)で選んだ値が変わったときに、その値で上書きする(外から `units` `color_preset` を
## 入れても、メニューの値が変わらない限り保たれる)。
##
## 表示するもの:
## - 速度テープ(左)。下に `C`(較正対気速度の意。今は区別していない)と、単位(`kt(432km/h)` のように別の単位も括弧に)
## - 高度テープ(右)。**電波高度**のみ(コロニーでは気圧高度は模擬しない)。下に `R` と、単位(`ft(300m)`)
## - 方位テープ(上)。磁気方位は無いので、電波標識による方位を想定した値を入れる
## - ピッチスケール。正は実線、負は破線で外端が下がる。速度ベクトルを中心に左右に並ぶ
## - ベロシティベクタ(FPM、飛行経路マーカー)。機軸から見た速度の向き
## - ボアサイト(機軸の十字)
## - バンク角スケール(下)
## - モード・マッハ数(`Mach 0.35`)・G(現在値と開始から出た最大値。`1.0G(4.6G)`)・スロットル・失速速度(左下、上からこの順)
##
## ピッチスケールと速度ベクトルは景色と重なるように、3D カメラと同じ透視投影
## (縦の画角 `vertical_fov_deg` と tan)で置く。カメラの FOV を変えたらここも合わせる。
## そのためボアサイト(機軸)は**画面の中央**、つまりカメラの正面に置く。HUD の枠は
## ボアサイトが枠の上寄りに来るようにずらす(F-16 と同じく速度ベクトルが通常その下に来るため)。

enum Units { IMPERIAL, METRIC }
## 線と文字の色。CUSTOM のときは `custom_color` を使う。
enum ColorPreset { GREEN, AMBER, RED, CUSTOM }

const PRESET_COLORS := {
	ColorPreset.GREEN: Color(0.35, 1.0, 0.5, 0.95),
	ColorPreset.AMBER: Color(1.0, 0.75, 0.2, 0.95),
	ColorPreset.RED: Color(1.0, 0.3, 0.25, 0.95),
}

## ILS の指示器の満点(度。`airport.gd` の ILS_FULL_LOC_DEG・ILS_FULL_GS_DEG と同じ)と、AOA 指示器の進入の迎角の帯(度。F-16 の進入は 13°)。
const ILS_FULL_LOC_DEG := 2.5
const ILS_FULL_GS_DEG := 0.7
## AOA 指示器の進入の帯(度)。機種ごと(諸元の `aoa_band_low`・`aoa_band_high`。場面が書く)。既定は F-16。
var aoa_band_low := 11.0
var aoa_band_high := 15.0
## 接地の沈下速度の上限(m/s。`f16_gear.gd` の HARD_LANDING_SINK と同じ)と、ILS のグライドパスの角度(度。`airport.gd` の ILS_GLIDE_DEG と同じ)。VS のテープの許容範囲・目印に使う。
## (メニューで緩めたときは、場面が `sink_limit_ms` を書き換える)
var sink_limit_ms := 4.5
const ILS_GLIDE_DEG := 3.0
const MS_TO_KT := 1.943844
const M_TO_FT := 3.280840
const MS_TO_KMH := 3.6

@export var units: Units = Units.IMPERIAL
@export var color_preset: ColorPreset = ColorPreset.GREEN
@export var custom_color := Color(1.0, 1.0, 1.0, 0.95)
## 3D カメラの縦の画角(度)。ピッチスケールの間隔をこれに合わせる。
@export var vertical_fov_deg := 70.0
## HUD の枠の大きさ。画面の短辺に対する割合。
@export_range(0.3, 1.0) var hud_scale := 0.75

@export_group("Flight data (SI)")
## 対気速度 (m/s)。
@export var airspeed := 120.0
## 絶対高度 (m)。地面レベル(高度 0 = 内壁の床。地形では、基準にした川の水面)からの高さ。高度テープに出す。
## JP: 本物は気圧高度だが、コロニー内の気圧では正確な値は出ないので、地面レベルからの幾何学的な高さを使う。
@export var altitude := 300.0
## 電波高度 (m)。真下の地面(地形があれば、その表面)からの高さ。高度テープの下に `AR 999` の枠囲みで出す。
@export var radar_altitude := 300.0
## 方位 (度, 0〜360)。
@export var heading_deg := 0.0
## ピッチ角 (度, 機首上げが正)。
@export var pitch_deg := 0.0
## ロール角 (度, 右翼下げが正)。
@export var roll_deg := 0.0
## 機軸(ボアサイト)から見た速度ベクトルの向き (度)。x は右、y は上が正。
@export var fpm_offset_deg := Vector2(0, -3)
@export var g_load := 1.0
@export var max_g := 1.0
## 進む向き(コロニーに対する速度の円周方向): "SW"(スピンワード)・"ASW"(アンチスピンワード)・""(不明。表示しない)。G の後ろに出す(2026-12-05 user 指示)。
@export var spin_dir := ""
@export var mach := 0.35
@export var mode_text := "NAV"
## エアレースの表示(例: "RING 3/20")。空なら表示しない。
@export var race_text := ""
## 武器・標的・ダメージの表示行(例: "GUN 511"、"BALLOON 3/12"、"DMG 10%")。上から順に、RING の次の行から並べる。
@export var extra_lines := PackedStringArray()
## 着弾予想点(CCIP)の、機軸からの角度(度。x = 右、y = 上)と種類(0 = どこにも当たらない寿命の終点、1 = 標的、2 = 建物・地形)。
@export var ccip_on := false
@export var ccip_deg := Vector2.ZERO
@export var ccip_kind := 0
## 選んでいる標的(TD ボックス)の、機軸からの角度(度)、距離(m)、接近速度(m/s。近づくとき正)。
@export var td_on := false
@export var td_deg := Vector2.ZERO
@export var td_range_m := 0.0
@export var td_closure_ms := 0.0
## 選んでいない、ほかの標的(敵機)の、機軸からの角度(度)。小さいひし形で描く。画面の外・後ろのものは、枠の縁に矢印で向きを示す。
@export var marker_deg := PackedVector2Array()
## ミサイルのシーカー: 円(捕捉できる範囲。中心 seeker_center_deg・半径 seeker_radius_deg。度)と、追っている標的のひし形(seeker_deg)。
## seeker_state: 0 = 捕捉なし、1 = 追っている(ひし形が点滅)、2 = ロック(ひし形が点灯し、円の下に LOCK)。
## seeker_ready = 今、発射できる(ロックしていて、前の発が飛んでいない)。false のロックは、LOCK の文字を出さない。
@export var seeker_on := false
@export var seeker_center_deg := Vector2.ZERO
@export var seeker_radius_deg := 10.0
@export var seeker_state := 0
@export var seeker_deg := Vector2.ZERO
@export var seeker_ready := false
## レーダー画面(平面表示。自機が中心、機首が上): 点の一覧(x = 右、y = 前。m。z = 種類: 0 探知、1 選択中、2 シーカーが追っている)、
## 画面の半径が表す距離(m)、探知する範囲の半角(度。扇の線を描く)。radar_corner: 0 = 画面の右下、1 = 左下。
@export var radar_on := false
@export var radar_contacts := PackedVector3Array()
@export var radar_range_m := 10000.0
@export var radar_half_angle_deg := 60.0
@export_range(0, 1) var radar_corner := 0
## レーダーの中心(px)。x が負なら radar_corner の隅(Android は、右上のボタンの空きへ。f16_scene.gd の _android_view_setup)
@export var radar_center := Vector2(-1.0, -1.0)
## スロットルの位置(0〜1)。パーセントで表示する。
@export_range(0.0, 1.0) var throttle := 0.0

## 失速速度 (m/s)。0 以下なら表示しない。
@export var stall_speed := 0.0
## エアブレーキが効いているか(ボタンを押している間だけ true)。
@export var airbrake := false
## 脚が下りているか(GEAR)・脚の制限速度を超えているか(GEAR!)・後縁フラップの下げ角(度。0 なら出さない)。
@export var gear_down := false
@export var gear_warn := false
@export var flap_deg := 0.0
## ホイールブレーキを押している(WB)・駐機の保持(PARK。停止して、スロットルがアイドル)。
@export var wheel_brake := false
@export var parked := false
## ILS 風の進入の指示器(脚を出しているとき。空港 段階 3)。ils_on = 指示器を出す(進入が範囲内)、ils_loc_dev = 横のずれ角(度。コースの右が正)、ils_gs_dev = 縦のずれ(度。グライドパスの上が正)、ils_dist_m = 接地点までの距離(m)。
@export var ils_on := false
@export var ils_loc_dev := 0.0
@export var ils_gs_dev := 0.0
@export var ils_dist_m := 0.0
## 垂直速度(m/s。上昇が正。ILS のとき表示)・迎角(度)・AOA 指示器を出すか(脚を出しているとき)。
@export var vs_ms := 0.0
@export var aoa_deg := 0.0
@export var aoa_on := false
## ヘリの表示(FPM・Mach・AOA を出さない。THR は COL。VS は常に出す)。
@export var heli := false
## ヘリの横方向の速さ(m/s。右が正)。ヘリのとき、速度テープの下に `LAT +3` の形で出す(`airspeed` は、ヘリでは機首方向の符号つきの値)
@export var lateral_speed := 0.0
## ヘリの速度を符号つき(機首方向の成分 + LAT)で出すか。false なら、全体の速さ(大きさ)
@export var heli_signed := true
## 屋外のロボット・ビークル(ゲームの GUN・MSL を ON にしたとき。2026-12-03): 機体は傾かない(ピッチ・バンクは固定)。
## ピッチスケールは視線のピッチ(場面が pitch_deg に入れる)、速度ベクトル・バンク角・Mach・G・THR・VS・AOA は出さない
@export var ground := false

var _font: Font
var hud_color := Color()  # 今描いている色。color_preset から決める
var _s := 0.0          # HUD の枠の一辺 (px)
var _seen_ui_color := -1   # 前回に読んだ UiState の値(変わったものだけ上書きするため)
var _seen_ui_units := -1
var _rect := Rect2()   # HUD の枠
var _bore := Vector2() # ボアサイトの位置
var _focal := 1.0      # 投影の焦点距離 (px)。角度 a の点は中央から focal * tan(a) 離れる
var _lw := 2.0         # 線の太さ
## Android(画面が物理的に約 15×7cm)で、文字・線を何倍にするか(2026-12-03 user 指示: 小さくて読めない)。PC は 1。
const ANDROID_FONT_SCALE := 1.7
const ANDROID_LINE_SCALE := 1.4
var _fs := 16          # 文字の大きさ
## 文字の大きさの下限(px。論理画面)。1920x1080 のときの値(2026-12-23。小さい窓でも同じ大きさにする。SPECS/ui-scale.md)。
const MIN_FONT := 19.0
const MIN_FONT_ANDROID := 11.0             # Android は以前のまま(このあと ANDROID_FONT_SCALE を掛ける)
## 小さい画面の配置(2026-12-23): 左下の数値の行は、画面の下端から上へ積み、速度テープの左に収める。AOA の目盛りは上へ移す。
const SMALL_MARGIN := 16.0                 # 画面の端からの余白
const SMALL_COLUMN_W := 320.0              # 数値の行の幅の上限(超える行は折り返す)
const SMALL_AOA_TOP := 0.22                # AOA の目盛りの上端・下端(画面の高さに対する割合)
const SMALL_AOA_BOTTOM := 0.50
var record_text_rects := false             # 検査用: true の間、描いた文字の枠を text_rects に残す
var text_rects: Array[Rect2] = []


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	# JP: 色と単位はメニュー(UiState)で選ぶ。生成の順序に依らないよう、HUD 自身が読む。
	# エディタでは(@tool)、Autoload の UiState が動いていないので読まない
	if Engine.is_editor_hint():
		return
	_apply_ui_settings(true)
	UiState.changed.connect(_apply_ui_settings)


## メニューの値で、単位と色を上書きする。force = false のときは、メニューの値が前回から変わったものだけ
## (メニューの別の項目を触っただけで、外から入れた `units` `color_preset` が戻らないように)。
func _apply_ui_settings(force := false) -> void:
	if force or UiState.hud_color_preset != _seen_ui_color:
		color_preset = UiState.hud_color_preset as ColorPreset
	if force or UiState.hud_units != _seen_ui_units:
		units = UiState.hud_units as Units
	_seen_ui_color = UiState.hud_color_preset
	_seen_ui_units = UiState.hud_units


## 速度テープの下に出す単位の文字。主単位と、括弧の中に別の単位の値(例: `kt(999km/h)`、`km/h(999kt)`)。
func speed_unit_text() -> String:
	if units == Units.IMPERIAL:
		return "kt(%dkm/h)" % roundi(airspeed * MS_TO_KMH)
	return "km/h(%dkt)" % roundi(airspeed * MS_TO_KT)


## 高度テープの下に出す単位の文字(例: `ft(999m)`、`m(999ft)`)。
func altitude_unit_text() -> String:
	if units == Units.IMPERIAL:
		return "ft(%dm)" % roundi(altitude)
	return "m(%dft)" % roundi(altitude * M_TO_FT)


func _process(_delta: float) -> void:
	queue_redraw()


func _draw() -> void:
	_font = get_theme_default_font()
	hud_color = PRESET_COLORS.get(color_preset, custom_color)
	_s = minf(size.x, size.y) * hud_scale
	# ボアサイトは画面の中央(カメラの正面)。枠はボアサイトが上から 42% の位置に来るよう置く。
	_bore = size * 0.5
	_rect = Rect2(Vector2(_bore.x - _s * 0.5, _bore.y - _s * 0.42), Vector2(_s, _s))
	_focal = size.y * 0.5 / tan(deg_to_rad(vertical_fov_deg) * 0.5)
	var on_android := OS.has_feature("android")
	_lw = maxf(1.5, _s / 420.0) * (ANDROID_LINE_SCALE if on_android else 1.0)
	_fs = int(maxf(MIN_FONT_ANDROID if on_android else MIN_FONT, _s / 42.0) * (ANDROID_FONT_SCALE if on_android else 1.0))
	text_rects.clear()

	var fpm := _bore if heli or ground else _fpm_position()
	_draw_pitch_ladder(fpm)
	_draw_boresight()
	if not heli and not ground:
		_draw_fpm(fpm)
	_draw_ccip()
	_draw_markers()
	_draw_td_box()
	_draw_seeker()
	_draw_radar()
	_draw_speed_tape()
	_draw_altitude_tape()
	_draw_heading_tape()
	if not ground:
		_draw_bank_scale()
	_draw_data_block()
	if ground:
		return
	if ils_on:
		_draw_ils(fpm)
	if heli:
		_draw_vs()
	elif aoa_on:
		_draw_vs()
		_draw_aoa()


# --- ピッチスケールと速度ベクトル -----------------------------------------

func _fpm_position() -> Vector2:
	var p := _bore + Vector2(_project(fpm_offset_deg.x), -_project(fpm_offset_deg.y))
	# JP: 枠からはみ出す場合は枠の内側に留める(F-16 では留めた上で X を重ねる。未実装)。
	var inner := _rect.grow(-_s * 0.06)
	return p.clamp(inner.position, inner.end)


func _draw_pitch_ladder(fpm: Vector2) -> void:
	var recording := record_text_rects
	record_text_rects = false              # 回転した座標で描くので、検査の枠には数えない
	var roll := deg_to_rad(roll_deg)
	# ピッチスケールは速度ベクトルを左右の中心にして並ぶ。回転後の座標系での x を求める。
	var center_x := (fpm - _bore).rotated(roll).x
	var gap := _s * 0.05
	var w := _s * 0.11
	var tip := _s * 0.02
	# 描いてよい範囲。左右のテープの内側、方位テープの下からバンク角スケールの上まで。
	var clip := Rect2(_rect.position + Vector2(_s * 0.24, _s * 0.1), Vector2(_s * 0.52, _s * 0.72))

	draw_set_transform(_bore, -roll)
	for a in range(-90, 91, 5):
		if absf(a - pitch_deg) > 80.0:
			continue
		var y := -_project(a - pitch_deg)
		var mid := Vector2(center_x, y)
		# JP: 線の両端が範囲に収まるものだけ描く(テープに重なって読みにくくなるため)。
		var reach := Vector2(gap + w + _s * 0.05, 0)
		if not (clip.has_point(_bore + (mid - reach).rotated(-roll)) and clip.has_point(_bore + (mid + reach).rotated(-roll))):
			continue
		if a == 0:
			for side in [-1.0, 1.0]:
				draw_line(mid + Vector2(gap * side, 0), mid + Vector2((gap + w * 2.2) * side, 0), hud_color, _lw, true)
			continue
		var drop := 0.0
		if a < 0:
			# JP: 負のピッチは外端が下がる(角度の半分だけ傾ける)。背面でも上下を見分けるため。
			drop = w * tan(deg_to_rad(absf(a) * 0.5))
		for side in [-1.0, 1.0]:
			var inner := mid + Vector2(gap * side, 0)
			var outer := mid + Vector2((gap + w) * side, drop)
			if a > 0:
				draw_line(inner, outer, hud_color, _lw, true)
				# 外端の爪は水平線の方(下)を向く。
				draw_line(outer, outer + Vector2(0, tip), hud_color, _lw, true)
			else:
				draw_dashed_line(inner, outer, hud_color, _lw, _s * 0.018, true, true)
				draw_line(outer, outer - Vector2(0, tip), hud_color, _lw, true)
			var label_pos := outer + Vector2(side * _s * 0.035, 0)
			_text(label_pos, str(absi(a)), HORIZONTAL_ALIGNMENT_CENTER)
	draw_set_transform(Vector2.ZERO, 0.0)
	record_text_rects = recording


func _draw_boresight() -> void:
	var r := _s * 0.018
	draw_line(_bore + Vector2(-r, 0), _bore + Vector2(r, 0), hud_color, _lw, true)
	draw_line(_bore + Vector2(0, -r), _bore + Vector2(0, r), hud_color, _lw, true)


func _draw_fpm(p: Vector2) -> void:
	var r := _s * 0.016
	draw_arc(p, r, 0.0, TAU, 20, hud_color, _lw, true)
	draw_line(p + Vector2(r, 0), p + Vector2(r * 2.4, 0), hud_color, _lw, true)
	draw_line(p - Vector2(r, 0), p - Vector2(r * 2.4, 0), hud_color, _lw, true)
	draw_line(p - Vector2(0, r), p - Vector2(0, r * 1.9), hud_color, _lw, true)


## 着弾予想点(CCIP): 今撃った弾が、実際に当たる所。標的に重ねれば当たる。標的か建物・地形に当たるときは、円と中心の点。
## どこにも当たらないときは、円だけ。枠からはみ出すときは描かない。
func _draw_ccip() -> void:
	if not ccip_on:
		return
	var p := _bore + Vector2(_project(clampf(ccip_deg.x, -80.0, 80.0)), -_project(clampf(ccip_deg.y, -80.0, 80.0)))
	if not _rect.grow(-_s * 0.06).has_point(p):
		return                                   # 枠の外では描かない(縁に貼り付くと、狙いに見えてしまう)
	var r := _s * 0.012
	draw_arc(p, r, 0.0, TAU, 16, hud_color, _lw, true)
	if ccip_kind != 0:
		draw_circle(p, maxf(1.5, _s * 0.003), hud_color)


## 選んでいない標的の目印(敵機がどこにいるか分かるように)。見える向きのものは、小さなひし形。枠の外・後ろは、枠の縁の矢印(外へ向く三角)。
func _draw_markers() -> void:
	var inner := _rect.grow(-_s * 0.06)
	var r := _s * 0.012
	for a in marker_deg:
		var raw := Vector2(_project(clampf(a.x, -85.0, 85.0)), -_project(clampf(a.y, -85.0, 85.0)))
		var p := _bore + raw
		if inner.has_point(p):
			var pts := PackedVector2Array([p + Vector2(0, -r), p + Vector2(r, 0), p + Vector2(0, r), p + Vector2(-r, 0), p + Vector2(0, -r)])
			draw_polyline(pts, hud_color, _lw, true)
		else:
			var q := p.clamp(inner.position, inner.end)
			var dir := (p - _bore).normalized() if (p - _bore).length() > 0.001 else Vector2(0.0, 1.0)
			var side := dir.orthogonal()
			var tri := PackedVector2Array([q + dir * r * 1.2, q - dir * r * 0.8 + side * r, q - dir * r * 0.8 - side * r])
			draw_colored_polygon(tri, hud_color)


## 距離の文字(近いときは細かく): IMPERIAL は 0.5 NM 未満なら ft、METRIC は 1 km 未満なら m。
func range_text(meters: float) -> String:
	if units == Units.IMPERIAL:
		if meters < 926.0:
			return "%dft" % roundi(meters * M_TO_FT)
		return "%.1fNM" % (meters / 1852.0)
	if meters < 1000.0:
		return "%dm" % roundi(meters)
	return "%.1fkm" % (meters / 1000.0)


## 選んでいる標的のボックス(TD ボックス。F-16 のターゲット指定ボックス)と、距離・接近速度。
## 画面の外(後ろを含む)にあるときは、枠の縁に寄せ、ボックスを小さくする。距離は、単位が IMPERIAL なら NM、METRIC なら km。
func _draw_td_box() -> void:
	if not td_on:
		return
	var raw := Vector2(_project(clampf(td_deg.x, -85.0, 85.0)), -_project(clampf(td_deg.y, -85.0, 85.0)))
	var p := _bore + raw
	var inner := _rect.grow(-_s * 0.06)
	var clamped := not inner.has_point(p)
	p = p.clamp(inner.position, inner.end)
	var h := _s * (0.02 if clamped else 0.035)
	draw_rect(Rect2(p - Vector2(h, h), Vector2(h, h) * 2.0), hud_color, false, _lw)
	var imperial := units == Units.IMPERIAL
	var vc := td_closure_ms * (MS_TO_KT if imperial else MS_TO_KMH)
	_text(p + Vector2(0, h + _fs * 0.9), "R " + range_text(td_range_m), HORIZONTAL_ALIGNMENT_CENTER)
	_text(p + Vector2(0, h + _fs * 2.1), "Vc %d" % roundi(vc), HORIZONTAL_ALIGNMENT_CENTER)


## ミサイルのシーカー。円 = 捕捉できる範囲(機首のまわり)。追っている標的に、ひし形(ロックの前は点滅)。ロックして撃てるとき、円の下に LOCK。
func _draw_seeker() -> void:
	if not seeker_on:
		return
	var inner := _rect.grow(-_s * 0.06)
	var c := _bore + Vector2(_project(clampf(seeker_center_deg.x, -85.0, 85.0)), -_project(clampf(seeker_center_deg.y, -85.0, 85.0)))
	var r := _project(seeker_radius_deg)
	if inner.has_point(c):
		draw_arc(c, r, 0.0, TAU, 48, Color(hud_color, hud_color.a * 0.55), _lw, true)
		if seeker_state == 2 and seeker_ready:
			_text(c + Vector2(0, r + _fs * 0.9), "LOCK", HORIZONTAL_ALIGNMENT_CENTER)
	if seeker_state == 0:
		return
	if seeker_state == 1 and (Time.get_ticks_msec() / 125) % 2 == 0:
		return                                   # 追っている間は、4 Hz で点滅
	var p := _bore + Vector2(_project(clampf(seeker_deg.x, -85.0, 85.0)), -_project(clampf(seeker_deg.y, -85.0, 85.0)))
	if not inner.has_point(p):
		return
	var d := _s * 0.05
	draw_polyline(PackedVector2Array([p + Vector2(0, -d), p + Vector2(d, 0), p + Vector2(0, d), p + Vector2(-d, 0), p + Vector2(0, -d)]), hud_color, _lw, true)


## レーダー画面(アーケード風の平面表示)。画面の隅(HUD の枠の外)に置く。円の外の点は、縁に寄せる。
func _draw_radar() -> void:
	if not radar_on:
		return
	var r := minf(size.x, size.y) * 0.11
	var margin := r * 0.25
	var c := Vector2(size.x - r - margin if radar_corner == 0 else r + margin, size.y - r - margin)
	if radar_center.x >= 0.0:
		c = radar_center
	var dim := Color(hud_color, hud_color.a * 0.5)
	draw_circle(c, r, Color(0.0, 0.0, 0.0, 0.35))
	draw_arc(c, r, 0.0, TAU, 48, hud_color, _lw, true)
	draw_arc(c, r * 0.5, 0.0, TAU, 32, dim, 1.0, true)
	# 探知する範囲(前方の扇)の線
	for side in [-1.0, 1.0]:
		draw_line(c, c + Vector2(0, -r).rotated(deg_to_rad(radar_half_angle_deg) * side), dim, 1.0, true)
	# 自機(上向きの三角)
	var a := r * 0.07
	draw_colored_polygon(PackedVector2Array([c + Vector2(0, -a * 1.4), c + Vector2(a, a), c + Vector2(-a, a)]), hud_color)
	var h := maxf(2.5, r * 0.045)
	for k in radar_contacts:
		var v := Vector2(k.x, -k.y) / maxf(radar_range_m, 1.0) * r
		if v.length() > r - h:
			v = v.normalized() * (r - h)
		var p := c + v
		var outside: bool = k.z >= 10.0          # 探知する範囲(扇)の外(後方など)。位置だけ、薄い空き四角で出す
		var kind: float = k.z - (10.0 if outside else 0.0)
		if outside:
			draw_rect(Rect2(p - Vector2(h, h), Vector2(h, h) * 2.0), dim, false, 1.0)
			continue
		if kind >= 1.5:
			draw_polyline(PackedVector2Array([p + Vector2(0, -h * 2.0), p + Vector2(h * 2.0, 0), p + Vector2(0, h * 2.0), p + Vector2(-h * 2.0, 0), p + Vector2(0, -h * 2.0)]), hud_color, _lw, true)
		elif kind >= 0.5:
			draw_rect(Rect2(p - Vector2(h, h) * 1.8, Vector2(h, h) * 3.6), hud_color, false, _lw)
		draw_rect(Rect2(p - Vector2(h, h), Vector2(h, h) * 2.0), hud_color, true)
	_text(c + Vector2(0, -r - _fs * 0.8), range_text(radar_range_m), HORIZONTAL_ALIGNMENT_CENTER)


# --- テープ -----------------------------------------------------------------

func _draw_speed_tape() -> void:
	var value: float
	var minor: float
	var major: float
	var span: float
	if units == Units.IMPERIAL:
		value = airspeed * MS_TO_KT
		minor = 10.0
		major = 50.0
		span = 120.0
	else:
		value = airspeed * MS_TO_KMH
		minor = 20.0
		major = 100.0
		span = 240.0
	var x := _rect.position.x + _s * 0.17
	_draw_tape(Vector2(x, _rect.position.y + _s * 0.5), value, minor, major, span, -1.0, heli and heli_signed)
	_text(Vector2(x - _s * 0.05, _rect.position.y + _s * 0.78), "C", HORIZONTAL_ALIGNMENT_CENTER)
	_text(Vector2(x, _rect.position.y + _s * 0.78 + _fs * 1.9), speed_unit_text(), HORIZONTAL_ALIGNMENT_CENTER)
	if heli and heli_signed:
		var lat := lateral_speed * (MS_TO_KT if units == Units.IMPERIAL else MS_TO_KMH)
		_text(Vector2(x, _rect.position.y + _s * 0.78 + _fs * 3.4), "LAT %+d" % roundi(lat), HORIZONTAL_ALIGNMENT_CENTER)


func _draw_altitude_tape() -> void:
	var value: float
	var minor: float
	var major: float
	var span: float
	if units == Units.IMPERIAL:
		value = altitude * M_TO_FT
		minor = 100.0
		major = 500.0
		span = 1200.0
	else:
		value = altitude
		minor = 50.0
		major = 200.0
		span = 480.0
	var x := _rect.end.x - _s * 0.17
	_draw_tape(Vector2(x, _rect.position.y + _s * 0.5), value, minor, major, span, 1.0)
	# 電波高度: テープの下に `AR 999` を枠で囲んで出す(主単位。imperial = ft、metric = m)。その下に、絶対高度の単位の文字
	var radar_value := maxf(radar_altitude, 0.0) * (M_TO_FT if units == Units.IMPERIAL else 1.0)
	var radar_label := "AR %d" % roundi(radar_value)
	var ralt_center := Vector2(x, _rect.position.y + _s * 0.78)
	var label_w := _font.get_string_size(radar_label, HORIZONTAL_ALIGNMENT_LEFT, -1, _fs).x
	var radar_box := Rect2(ralt_center - Vector2(label_w + _fs, _fs * 1.6) * 0.5, Vector2(label_w + _fs, _fs * 1.6))
	draw_rect(radar_box, hud_color, false, _lw, true)
	_text(ralt_center, radar_label, HORIZONTAL_ALIGNMENT_CENTER)
	_text(Vector2(x, _rect.position.y + _s * 0.78 + _fs * 1.9), altitude_unit_text(), HORIZONTAL_ALIGNMENT_CENTER)


## 縦の目盛りテープ。anchor は目盛り線の付け根の中央。outward は数字を置く側(-1 左, 1 右)。
## 目盛りは中央へ向けて伸び、現在値は外側の箱に出す。
func _draw_tape(anchor: Vector2, value: float, minor: float, major: float, span: float, outward: float, allow_negative := false) -> void:
	var height := _s * 0.42
	var px_per_unit := height / span
	var box_h := _fs * 1.6
	var first := floorf((value - span * 0.5) / minor) * minor
	var v := first
	while v <= value + span * 0.5:
		var y := anchor.y - (v - value) * px_per_unit
		if absf(y - anchor.y) <= height * 0.5 and (allow_negative or v >= 0.0):
			var is_major := is_zero_approx(fmod(v, major))
			var tick_len := _s * (0.025 if is_major else 0.014)
			draw_line(Vector2(anchor.x, y), Vector2(anchor.x - outward * tick_len, y), hud_color, _lw, true)
			# 箱に隠れる数字は描かない。
			if is_major and absf(y - anchor.y) > box_h * 0.8:
				_text(Vector2(anchor.x + outward * _s * 0.045, y), str(int(v)), HORIZONTAL_ALIGNMENT_CENTER)
		v += minor
	# 現在値の箱と、目盛りを指す三角。
	var box_w := _s * 0.085
	var box_center := Vector2(anchor.x + outward * (_s * 0.012 + box_w * 0.5), anchor.y)
	var box := Rect2(box_center - Vector2(box_w, box_h) * 0.5, Vector2(box_w, box_h))
	draw_rect(box, hud_color, false, _lw, true)
	draw_line(Vector2(anchor.x, anchor.y), Vector2(anchor.x + outward * _s * 0.012, anchor.y - _s * 0.008), hud_color, _lw, true)
	draw_line(Vector2(anchor.x, anchor.y), Vector2(anchor.x + outward * _s * 0.012, anchor.y + _s * 0.008), hud_color, _lw, true)
	_text(box_center, str(int(round(value))), HORIZONTAL_ALIGNMENT_CENTER)


func _draw_heading_tape() -> void:
	var y := _rect.position.y + _s * 0.06
	var half_w := _s * 0.2
	var span := 50.0
	var px_per_deg := half_w * 2.0 / span
	var first := floorf((heading_deg - span * 0.5) / 5.0) * 5.0
	var h := first
	while h <= heading_deg + span * 0.5:
		var x := size.x * 0.5 + (h - heading_deg) * px_per_deg
		if absf(x - size.x * 0.5) <= half_w:
			var is_major := is_zero_approx(fmod(h, 10.0))
			var tick_len := _s * (0.02 if is_major else 0.011)
			draw_line(Vector2(x, y), Vector2(x, y + tick_len), hud_color, _lw, true)
			if is_major:
				var label := int(round(fposmod(h, 360.0) / 10.0)) % 36
				_text(Vector2(x, y - _fs * 0.7), "%02d" % label, HORIZONTAL_ALIGNMENT_CENTER)
		h += 5.0
	# 中央の指標(下から上を指す三角)。
	var c := Vector2(size.x * 0.5, y + _s * 0.035)
	draw_line(c, c + Vector2(-_s * 0.01, _s * 0.015), hud_color, _lw, true)
	draw_line(c, c + Vector2(_s * 0.01, _s * 0.015), hud_color, _lw, true)


func _draw_bank_scale() -> void:
	var center := Vector2(size.x * 0.5, _rect.end.y - _s * 0.2)
	var r := _s * 0.11
	for a in [-60, -45, -30, -20, -10, 0, 10, 20, 30, 45, 60]:
		# 画面の角度は +X から時計回り。真下が 90 度。
		var dir := Vector2.RIGHT.rotated(deg_to_rad(90.0 + a))
		var tick_len := _s * (0.025 if a % 30 == 0 else 0.014)
		draw_line(center + dir * r, center + dir * (r + tick_len), hud_color, _lw, true)
	# 指針は「地面の方向」を指す。ピッチスケールと同じ向きに回るので、右へ傾くと右へ動く。
	var p_dir := Vector2.RIGHT.rotated(deg_to_rad(90.0 - roll_deg))
	var p := center + p_dir * (r - _s * 0.005)
	var side := p_dir.orthogonal() * _s * 0.01
	draw_line(p, p - p_dir * _s * 0.02 + side, hud_color, _lw, true)
	draw_line(p, p - p_dir * _s * 0.02 - side, hud_color, _lw, true)


## 小さい画面の配置にするか。開発用に、環境変数 HUD_LAYOUT=full / small で固定できる(見比べる用)。
func small_layout() -> bool:
	if Engine.is_editor_hint():
		return false                        # エディタでは UiScale(tool でない)を呼べない
	match OS.get_environment("HUD_LAYOUT"):
		"small": return true
		"full": return false
	return UiScale.is_small()


## 左下の数値の行(上から順)。空の文字列は、通常の配置で空ける行(小さい画面では詰める)。
func _data_lines() -> PackedStringArray:
	var out := PackedStringArray([mode_text])
	if ground:                                                   # 屋外: 飛行の値(Mach・G・THR・STL・脚)は出さない。レースと GUN・MSL の行だけ
		if race_text != "":
			out.append(race_text)
		out.append_array(extra_lines)
		return out
	if not heli:
		out.append("Mach %.2f" % mach)
	else:
		out.append("")
	# G は現在値(開始から出た最大値)の形: 1.0G(4.6G)
	out.append("%.1fG(%.1fG)%s" % [g_load, max_g, (" " + spin_dir) if spin_dir != "" else ""])
	out.append(("COL %d%%" if heli else "THR %d%%") % roundi(throttle * 100.0) + (" BRK" if airbrake and small_layout() else ""))
	if stall_speed > 0.0:
		var vs := stall_speed * (MS_TO_KT if units == Units.IMPERIAL else MS_TO_KMH)
		out.append("STL %d%s" % [roundi(vs), "kt" if units == Units.IMPERIAL else "km/h"])
	else:
		out.append("")
	var gear_text := gear_text_for(gear_down, gear_warn, flap_deg, wheel_brake, parked)
	if gear_text != "":                                          # 脚・フラップは、STL の下の 1 行(横に並べると、小さい窓や km/h 表示で重なる)
		out.append(gear_text)
	if race_text != "":
		out.append(race_text)
	out.append_array(extra_lines)
	return out


## 小さい画面の数値の行: 空の行を詰め、幅を超える行は空白で折り返して、下端から積む。
func _draw_data_block_small() -> void:
	# 右端は速度テープの目盛りの数字の手前
	var right := _rect.position.x + _s * 0.17 - _s * 0.09 - SMALL_MARGIN * 0.5
	var left := maxf(SMALL_MARGIN, right - SMALL_COLUMN_W)
	var rows := PackedStringArray()
	for line in _data_lines():
		if line == "":
			continue
		var row := ""
		for word in line.replace("DMG ", "DMG\u00a0").split(" "):       # "DMG 100%" は割らない
			var next := word if row == "" else row + " " + word
			if row != "" and _font.get_string_size(next, HORIZONTAL_ALIGNMENT_LEFT, -1, _fs).x > right - left:
				rows.append(row)
				row = "  " + word
			else:
				row = next
		rows.append(row)
	var step := _fs * 1.25
	var y := size.y - SMALL_MARGIN - step * float(rows.size() - 1)
	for i in rows.size():
		_text(Vector2(left, y + step * float(i)), rows[i], HORIZONTAL_ALIGNMENT_LEFT)


func _draw_data_block() -> void:
	if small_layout():
		_draw_data_block_small()
		return
	var left := _rect.position.x + _s * 0.06
	# 速度・高度テープの下の単位ラベル(0.78s + 1.9·fs)と重ならないよう、画面が小さくて文字が相対的に大きいときは下へずらす
	var y := _rect.position.y + maxf(_s * 0.84, _s * 0.78 + _fs * 2.8)
	var step := _fs * 1.3
	if OS.has_feature("android"):
		y = minf(y, size.y - step * 7.5 - 150.0)          # 文字が大きいので、下の行が画面の外へ出ないよう、全体を上げる
		left = 300.0                              # 速度の単位ラベル・迎角の目盛りと重ならないよう、スロットルの右(画面の左寄り)へ
	var rows := _data_lines()
	# 行が下へ出るとき(低い窓・行が多い)は、行間を文字の 1.05 倍まで詰める
	if not OS.has_feature("android") and rows.size() > 1:
		step = clampf((size.y - _fs * 0.8 - y) / float(rows.size() - 1), _fs * 1.05, step)
	for i in rows.size():
		if rows[i] != "":
			_text(Vector2(left, y + step * float(i)), rows[i], HORIZONTAL_ALIGNMENT_LEFT)
	if airbrake and not ground:
		_text(Vector2(left + _s * 0.16, y + step * 3.0), "BRK", HORIZONTAL_ALIGNMENT_LEFT)


## 脚・フラップ・ブレーキの表示。脚が下りていれば "GEAR"(制限速度超過は "GEAR!")、フラップが下がっていれば " FLAP 20"、駐機の保持なら " PARK"、ブレーキを押していれば " WB"。何も無ければ ""。
static func gear_text_for(down: bool, warn: bool, flap: float, brake := false, park := false) -> String:
	var t := ""
	if down:
		t = "GEAR!" if warn else "GEAR"
	if flap >= 1.0:
		t += (" " if t != "" else "") + "FLAP %d" % roundi(flap)
	if park:
		t += (" " if t != "" else "") + "PARK"
	elif brake:
		t += (" " if t != "" else "") + "WB"
	return t


## 機軸から角度 deg だけ離れた方向が、画面の中央から何 px 離れて見えるか。
func _project(deg: float) -> float:
	return _focal * tan(deg_to_rad(deg))


# --- ILS 風の進入の指示器・垂直速度・AOA(脚を出しているとき。空港 段階 3) -------------------

## ILS の十字: 縦の針(横のずれ)と横の針(縦のずれ)。FPM(速度ベクトル)を中心に、針の交点を出す。針の交点が FPM に重なれば、コース・グライドパス上。
## 針は、「進む先」を示す(右へずれていれば、針は左。高ければ、針は下)。満点(横 ±2.5°・縦 ±0.7°)を超えたら、端で止める。
func _draw_ils(fpm: Vector2) -> void:
	var full := _s * 0.12
	var dx := clampf(-ils_loc_dev / ILS_FULL_LOC_DEG, -1.0, 1.0) * full
	var dy := clampf(ils_gs_dev / ILS_FULL_GS_DEG, -1.0, 1.0) * full
	var c := fpm + Vector2(dx, dy)
	draw_line(Vector2(c.x, fpm.y - full * 1.15), Vector2(c.x, fpm.y + full * 1.15), hud_color, _lw * 1.5, true)      # 縦の針(横のずれ)
	draw_line(Vector2(fpm.x - full * 1.15, c.y), Vector2(fpm.x + full * 1.15, c.y), hud_color, _lw * 1.5, true)      # 横の針(縦のずれ)
	for k in [-1.0, -0.5, 0.5, 1.0]:                                                                                 # 満点の目盛り(横・縦)
		draw_line(fpm + Vector2(k * full, -_s * 0.008), fpm + Vector2(k * full, _s * 0.008), hud_color, _lw, true)
		draw_line(fpm + Vector2(-_s * 0.008, k * full), fpm + Vector2(_s * 0.008, k * full), hud_color, _lw, true)
	var dist_text := "D %.1f%s" % [ils_dist_m / (1852.0 if units == Units.IMPERIAL else 1000.0), "nm" if units == Units.IMPERIAL else "km"]
	_text(fpm + Vector2(0.0, full * 1.15 + _fs * 1.4), dist_text, HORIZONTAL_ALIGNMENT_CENTER)


## 垂直速度(VS)のテープ(実機の VVI と同様に、ピッチスケールと高度テープの間。2026-11-26 user 指示)。
## 目盛り: imperial = ±2000 ft/min(500 ごと)、metric = ±10 m/s(2.5 ごと)。三角 = 現在の VS。太い線 = **許容される降下速度の範囲**(接地の沈下速度の上限 `AOA_...`/`SINK_LIMIT_MS`
## = 4.5 m/s まで。超えて接地するとハードランディング)。◁ = ILS のグライドパス(3°)を保つ降下速度(速度 × sin 3°。ILS の進入のとき)。数値は下に(10 ft/min・0.1 m/s 単位)。
func _draw_vs() -> void:
	var imperial := units == Units.IMPERIAL
	var unit_k := 196.85 if imperial else 1.0                     # m/s → 表示の単位
	var full := 2000.0 if imperial else 10.0                      # 目盛りの端(± 表示の単位)
	var x := _rect.end.x - _s * 0.255
	var cy := _rect.position.y + _s * 0.5
	var half_h := _s * 0.21
	var y_of := func(v: float) -> float: return cy - clampf(v * unit_k, -full, full) / full * half_h
	draw_line(Vector2(x, cy - half_h), Vector2(x, cy + half_h), hud_color, _lw, true)
	for k in range(-4, 5):
		var tick_v: float = float(k) * full / 4.0
		var major := (k % 2 == 0)
		var ty: float = cy - tick_v / full * half_h
		draw_line(Vector2(x - _s * (0.012 if major else 0.007), ty), Vector2(x, ty), hud_color, _lw, true)
		if major and k != 0:
			_text(Vector2(x - _s * 0.018, ty + _fs * 0.35), "%d" % absi(roundi(tick_v / (1000.0 if imperial else 1.0))), HORIZONTAL_ALIGNMENT_RIGHT)
	_text(Vector2(x - _s * 0.018, cy + _fs * 0.35), "0", HORIZONTAL_ALIGNMENT_RIGHT)
	# 許容される降下速度(接地の沈下速度の上限まで): 0 から −SINK_LIMIT_MS
	draw_line(Vector2(x + _s * 0.008, y_of.call(0.0)), Vector2(x + _s * 0.008, y_of.call(-sink_limit_ms)), hud_color, _lw * 3.0, true)
	if ils_on:                                                      # ILS のグライドパス(3°)を保つ降下速度
		var gy: float = y_of.call(-airspeed * sin(deg_to_rad(ILS_GLIDE_DEG)))
		draw_line(Vector2(x + _s * 0.016, gy), Vector2(x + _s * 0.034, gy - _s * 0.008), hud_color, _lw, true)
		draw_line(Vector2(x + _s * 0.016, gy), Vector2(x + _s * 0.034, gy + _s * 0.008), hud_color, _lw, true)
	var py: float = y_of.call(vs_ms)
	var tri := PackedVector2Array([Vector2(x + _s * 0.004, py), Vector2(x + _s * 0.026, py - _s * 0.011), Vector2(x + _s * 0.026, py + _s * 0.011)])
	draw_colored_polygon(tri, hud_color)
	var text: String
	if imperial:
		text = "%d" % (roundi(vs_ms * 196.85 / 10.0) * 10)
	else:
		text = "%.1f" % vs_ms
	_text(Vector2(x, cy + half_h + _fs * 1.6), "VS " + text, HORIZONTAL_ALIGNMENT_CENTER)


## AOA 指示器: 画面の左下の縦の目盛り(0〜25°)。進入の迎角(13°。帯 11〜15°)を太く。いまの迎角を、右側の三角と数値で。
func _draw_aoa() -> void:
	var gx := maxf(_s * 0.04, _rect.position.x - _s * 0.10)
	var small := small_layout()                    # 小さい画面は、左下の数値の行と重ならないように上へ
	var top := size.y * (SMALL_AOA_TOP if small else 0.52)
	var bottom := size.y * (SMALL_AOA_BOTTOM if small else 0.90)
	var h := bottom - top
	var a_max := 25.0
	draw_line(Vector2(gx, top), Vector2(gx, bottom), hud_color, _lw, true)
	for a in [0.0, 5.0, 10.0, 15.0, 20.0, 25.0]:
		var y: float = bottom - float(a) / a_max * h
		draw_line(Vector2(gx - _s * 0.012, y), Vector2(gx + _s * 0.012, y), hud_color, _lw, true)
		_text(Vector2(gx - _s * 0.05, y + _fs * 0.35), "%d" % a, HORIZONTAL_ALIGNMENT_RIGHT)
	var y_lo := bottom - aoa_band_low / a_max * h
	var y_hi := bottom - aoa_band_high / a_max * h
	draw_line(Vector2(gx + _s * 0.012, y_lo), Vector2(gx + _s * 0.012, y_hi), hud_color, _lw * 3.0, true)             # 進入の迎角の帯(11〜15°)
	var ay := bottom - clampf(aoa_deg, 0.0, a_max) / a_max * h
	var tri := PackedVector2Array([Vector2(gx + _s * 0.02, ay), Vector2(gx + _s * 0.045, ay - _s * 0.013), Vector2(gx + _s * 0.045, ay + _s * 0.013)])
	draw_colored_polygon(tri, hud_color)
	_text(Vector2(gx, top - _fs * 0.8), "AOA %.1f" % aoa_deg, HORIZONTAL_ALIGNMENT_CENTER)


# --- 文字 -------------------------------------------------------------------

## pos を基準に文字を置く。縦は pos.y が文字の中心になるように合わせる。
func _text(pos: Vector2, text: String, align: HorizontalAlignment) -> void:
	var w := _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, _fs).x
	var x := pos.x
	if align == HORIZONTAL_ALIGNMENT_CENTER:
		x -= w * 0.5
	elif align == HORIZONTAL_ALIGNMENT_RIGHT:
		x -= w
	var baseline := pos.y + (_font.get_ascent(_fs) - _font.get_descent(_fs)) * 0.5
	if record_text_rects:
		text_rects.append(Rect2(Vector2(x, baseline - _font.get_ascent(_fs)), Vector2(w, _font.get_height(_fs))))
	draw_string(_font, Vector2(x, baseline), text, HORIZONTAL_ALIGNMENT_LEFT, -1, _fs, hud_color)
