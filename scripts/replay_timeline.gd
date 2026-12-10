extends Control
## Replay camera timeline: colored bands per camera cut, playhead, in/out range, origin labels (R = auto, digit = manual).
##
## JP: リプレイの操作バーの時間軸(SPECS/replay.md R3。user のメモ 2026-12-08。図解アーティファクト「リプレイのカメラ・トラック 図解」の模型と同じ見かた)。
## 横軸 = 0〜duration。トラックのキーごとに、カメラ別の色の帯を描き、帯に由来のラベルを書く: O 由来のカットは「R」、手動で選んだカットはカメラ番号(1〜7)。
## 帯の幅に合わせて、入る最初のラベルを選ぶ: 「R Chase」→「R 2」→「R」(手動は「3 Lead」→「3」)→ なし(色だけ)。
## 再生ヘッド(縦線)・書き出しの区間(イン/アウト。区間の外は暗く)。トラックが空 = 手動の 1 本の帯、編集停止中(F11)= 帯を暗くして「停止中」。
## 描くだけで、マウスは受けない。状態は `set_state` で渡す(毎フレーム呼んでよい。変わったときだけ描き直す)。

const Cam = preload("res://scripts/replay_camera.gd")

## カメラ別の色(Cockpit・Chase・Broad・Lead・Oval・Orbit・Fly-by・Chase L・Chase R・Free・Fixed・(11 は空き)・From Tgt・To Tgt)。図解アーティファクトと同じ(12・13 は 2026-12-11 に足した)。
const COLORS := [Color("8a8a85"), Color("2b5fd9"), Color("1f9d6b"), Color("d98a1f"), Color("a24bd1"), Color("d9402b"), Color("128aa3"), Color("5b86e0"), Color("1c428f"), Color("c24f8a"), Color("e0b020"), Color("555555"), Color("e8607a"), Color("7a4fd0")]
const BAR_HEIGHT := 22.0
const FONT_SIZE := 12
const PAD := 4.0                         # 帯の中の、ラベルの左の余白(px)

var _duration := 1.0
var _time := 0.0
var _keys: Array = []
var _in_t := -1.0
var _out_t := -1.0
var _paused := false
var _manual_kind := Cam.CHASE
var _sig := ""                           # 前回の状態の署名(変わらなければ描き直さない)


func _init() -> void:
	custom_minimum_size = Vector2(0.0, BAR_HEIGHT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


## 状態を渡す。keys = トラックのキー(`replay_camera_track.gd`)。manual_kind = 手動のカメラの種類(トラックが空・編集停止中のときの帯)。
func set_state(duration: float, time: float, keys: Array, in_t: float, out_t: float, paused: bool, manual_kind: int) -> void:
	var sig := "%.3f|%.2f|%d|%.2f|%.2f|%s|%d|%d|%d" % [duration, time, keys.size(), in_t, out_t, paused, manual_kind, int(size.x), keys.hash() if not keys.is_empty() else 0]
	if sig == _sig:
		return
	_sig = sig
	_duration = maxf(duration, 0.001)
	_time = time
	_keys = keys
	_in_t = in_t
	_out_t = out_t
	_paused = paused
	_manual_kind = manual_kind
	queue_redraw()


## 帯のラベルの候補(長い順)。auto = O 由来。
static func label_candidates(kind: int, auto: bool) -> PackedStringArray:
	var n := Cam.key_text(kind)
	var name := Cam.name_of(kind)
	if auto:
		return PackedStringArray(["R %s" % name, "R %s" % n, "R"])
	return PackedStringArray(["%s %s" % [n, name], n])


## 幅 width(px)の帯に入るラベル(入らなければ "")。font_width = 文字列の幅(px)を返す関数。
static func pick_label(kind: int, auto: bool, width: float, font_width: Callable) -> String:
	for c in label_candidates(kind, auto):
		if float(font_width.call(c)) + PAD * 2.0 <= width:
			return c
	return ""


func _draw() -> void:
	var w := size.x
	var h := minf(size.y, BAR_HEIGHT) if size.y > 0.0 else BAR_HEIGHT
	var font := ThemeDB.fallback_font
	var fw := func(text: String) -> float: return font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE).x
	var dim := 0.35 if _paused else 1.0                       # 編集停止中は、トラックに従わないので、帯を暗くする
	draw_rect(Rect2(0.0, 0.0, w, h), Color(0.1, 0.1, 0.1, 0.8))
	var manual := "手動 %s %s" % [Cam.key_text(_manual_kind), Cam.name_of(_manual_kind)]
	if _keys.is_empty():                                        # トラックが無い: 手動のカメラの 1 本の帯
		var col: Color = COLORS[clampi(_manual_kind, 0, COLORS.size() - 1)]
		draw_rect(Rect2(0.0, 0.0, w, h), Color(col, 0.35 if _paused else 0.55))
		draw_string(font, Vector2(PAD, h - 6.0), ("編集停止中  " if _paused else "トラックなし  ") + manual, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE, Color.WHITE)
	else:
		_draw_bands(w, h, font, fw, dim)
		if _paused:                                              # 停止中は、トラックに従わない(帯は暗く。映しているのは手動のカメラ)
			var label := "編集停止中  " + manual
			draw_rect(Rect2(0.0, 2.0, float(fw.call(label)) + PAD * 2.0, h - 4.0), Color(0.0, 0.0, 0.0, 0.7))      # 帯のラベルと重ならないよう、下地を敷く
			draw_string(font, Vector2(PAD, h - 6.0), label, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE, Color.WHITE)
	_draw_range(w, h)
	var x := clampf(_time / _duration, 0.0, 1.0) * w                    # 再生ヘッド(白い縁取りの黒い線)
	draw_line(Vector2(x, -2.0), Vector2(x, h + 2.0), Color.WHITE, 4.0)
	draw_line(Vector2(x, -2.0), Vector2(x, h + 2.0), Color.BLACK, 2.0)


func _draw_bands(w: float, h: float, font: Font, fw: Callable, dim: float) -> void:
	for i in _keys.size():
		var k: Dictionary = _keys[i]
		var a := clampf(float(k["t"]) / _duration, 0.0, 1.0) * w
		var b := (clampf(float(_keys[i + 1]["t"]) / _duration, 0.0, 1.0) if i + 1 < _keys.size() else 1.0) * w
		if b <= a:
			continue
		var kind := clampi(int(k["kind"]), 0, COLORS.size() - 1)
		draw_rect(Rect2(a, 0.0, b - a, h), Color(COLORS[kind], dim))
		draw_line(Vector2(b, 0.0), Vector2(b, h), Color(0.1, 0.1, 0.1), 2.0)            # 帯の境目(細い帯が続いても、切れ目が見える)
		var text := pick_label(kind, bool(k.get("auto", false)), b - a, fw)
		if text != "":
			draw_string(font, Vector2(a + PAD, h - 6.0), text, HORIZONTAL_ALIGNMENT_LEFT, b - a - PAD, FONT_SIZE, Color(1, 1, 1, dim))


## 書き出しの区間: 外を暗く、イン・アウトに三角の印。
func _draw_range(w: float, h: float) -> void:
	if _in_t < 0.0 and _out_t < 0.0:
		return
	var a := (clampf(_in_t, 0.0, _duration) / _duration if _in_t >= 0.0 else 0.0) * w
	var b := (clampf(_out_t, 0.0, _duration) / _duration if _out_t >= 0.0 else 1.0) * w
	if a > 0.0:
		draw_rect(Rect2(0.0, 0.0, a, h), Color(0, 0, 0, 0.55))
	if b < w:
		draw_rect(Rect2(b, 0.0, w - b, h), Color(0, 0, 0, 0.55))
	var mark := Color(1.0, 0.85, 0.2)
	if _in_t >= 0.0:
		draw_colored_polygon(PackedVector2Array([Vector2(a, 0.0), Vector2(a + 7.0, 0.0), Vector2(a, 8.0)]), mark)
	if _out_t >= 0.0:
		draw_colored_polygon(PackedVector2Array([Vector2(b, 0.0), Vector2(b - 7.0, 0.0), Vector2(b, 8.0)]), mark)
