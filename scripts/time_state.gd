extends Node
## ゲーム内時間を管理する Autoload シングルトン。
## 時刻の保持と進行のみを担当し、見た目(照明・UI)の処理は持たない。
## 昼夜はコロニー外部のミラーの開閉で作られる設定のため、
## 日の出・日の入りに相当するのは SUNRISE_HOUR / SUNSET_HOUR のミラー開閉時刻。

signal time_changed(day: int, hour: int, minute: int)
signal phase_changed(phase: Phase)
signal day_changed(day: int)

## 時間帯。境界は PHASE_STARTS を参照。
enum Phase { MORNING, DAY, EVENING, NIGHT }

const SECONDS_PER_DAY := 86400.0
## 実時間1秒あたりに進むゲーム内秒数。60 = 実時間24分でゲーム内1日。
const BASE_TIME_RATE := 60.0
const START_DAY := 1
const START_HOUR := 7.0
## ミラーの開閉時刻(日の出・日の入りに相当)
const SUNRISE_HOUR := 6.0
const SUNSET_HOUR := 18.0
## 各時間帯の開始時刻。Phase の宣言順(MORNING/DAY/EVENING/NIGHT)と対応する。
const PHASE_STARTS := [5.0, 9.0, 16.0, 19.0]
## デバッグ用の時間倍率の段階
const SCALE_STEPS := [1.0, 4.0, 16.0, 60.0]

var day: int = START_DAY
var time_sec: float = START_HOUR * 3600.0
## 時間だけを止めるか(昼夜の進行。検査・計測が、ゲームを止めずに時刻を固定するのに使う)。
var paused: bool = false
## その場に静止(ホールド。P キー。2026-11-21 から。以前は `get_tree().paused` のゲーム全体の一時停止)。
## ロボット・ビークル・F-16 が、速度・重力を無視してその場に留まる(速度の表示・保持している速度はそのまま。解除すると、元の速度で動き出す)。
## 時間の経過(昼夜・時計)・見回し・メニュー・選択モード・敵や弾は止めない。コース作成などの、精密な狙いのため。各コントローラが見て、動きの更新を飛ばす。
var hold: bool = false
var time_scale: float = 1.0

var _scale_index: int = 0
var _mouse_was_captured := true      # 静止にする前に、マウスを捕まえていたか
var _last_minute: int = -1
var _phase: Phase = Phase.NIGHT


func _ready() -> void:
	# JP: (以前の、ゲーム全体の一時停止の名残。いまの P は静止で、木は止めない。変えても害はないので、そのまま)
	process_mode = Node.PROCESS_MODE_ALWAYS
	_phase = phase_at_hour(hour_float())
	_last_minute = minute()


func _process(delta: float) -> void:
	if paused:
		return
	advance(delta * BASE_TIME_RATE * time_scale)


func _unhandled_input(event: InputEvent) -> void:
	if not UiState.accepts_input():
		return
	if event.is_action_pressed(&"time_pause"):
		if not SceneRouter.busy:                       # 場面の切り替え(暗転)の最中は、切り替えない
			set_hold(not hold)
	elif event.is_action_pressed(&"time_slower"):
		_shift_scale(-1)
	elif event.is_action_pressed(&"time_faster"):
		_shift_scale(1)
	elif event.is_action_pressed(&"time_next_phase"):
		jump_to_next_phase()


## その場に静止する / 解除する(P キー)。
## 静止中は、マウスカーソルを出す(ユーザー指示 2026-11-21。マウスによる見回しは効かなくなる。キー E X S D・HAT は効く)。解除したら、メニューを開いていなければ、キャプチャに戻す。
func set_hold(value: bool) -> void:
	if value == hold:
		return
	hold = value
	if value:
		_mouse_was_captured = Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif _mouse_was_captured:                 # 静止の前に Esc で解放していたなら、解除でも勝手に取らない
		_recapture_mouse()


## 解除したあと、マウスをキャプチャに戻す。1 フレーム空けて、いったん解放 → キャプチャの順にする
## (キーボードの P だけで戻すと、見回しが効かないままになることがあった。ユーザー報告 2026-11-21。原因は未確認で、メニューを閉じる経路と同じ手順に寄せた)。
func _recapture_mouse() -> void:
	if UiState.menu_open:
		return
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	await get_tree().process_frame
	if not hold and not UiState.menu_open:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


## 指定したゲーム内秒数だけ時間を進める。日付の繰り上がりもここで処理する。
func advance(seconds: float) -> void:
	time_sec += seconds
	while time_sec >= SECONDS_PER_DAY:
		time_sec -= SECONDS_PER_DAY
		day += 1
		day_changed.emit(day)
	_notify()


## 同じ日の指定時刻へ移動する(デバッグ用)。
func set_hour(h: float) -> void:
	time_sec = fposmod(h, 24.0) * 3600.0
	_notify()


## 次の時間帯の先頭へ飛ぶ。夜(19時以降)からは翌日の朝へ繰り越す。
func jump_to_next_phase() -> void:
	var h := hour_float()
	for start: float in PHASE_STARTS:
		if start > h:
			set_hour(start)
			return
	day += 1
	day_changed.emit(day)
	set_hour(PHASE_STARTS[0])


func hour_float() -> float:
	return time_sec / 3600.0


func hour() -> int:
	return int(time_sec / 3600.0)


func minute() -> int:
	return int(time_sec / 60.0) % 60


func current_phase() -> Phase:
	return _phase


func phase_at_hour(h: float) -> Phase:
	if h < PHASE_STARTS[0] or h >= PHASE_STARTS[3]:
		return Phase.NIGHT
	if h < PHASE_STARTS[1]:
		return Phase.MORNING
	if h < PHASE_STARTS[2]:
		return Phase.DAY
	return Phase.EVENING


## ミラーが開いている(外光が入る)時間帯かどうか。
func is_daylight() -> bool:
	var h := hour_float()
	return h >= SUNRISE_HOUR and h < SUNSET_HOUR


func _shift_scale(step: int) -> void:
	_scale_index = clampi(_scale_index + step, 0, SCALE_STEPS.size() - 1)
	time_scale = SCALE_STEPS[_scale_index]


## 変化があったぶんだけシグナルを発火する。時刻は「分」が変わった時のみ。
func _notify() -> void:
	var m := minute()
	if m != _last_minute:
		_last_minute = m
		time_changed.emit(day, hour(), m)
	var p := phase_at_hour(hour_float())
	if p != _phase:
		_phase = p
		phase_changed.emit(p)
