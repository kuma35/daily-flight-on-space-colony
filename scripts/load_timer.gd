extends RefCounted
## Stage timer for scene loading (prints only when the environment variable LOAD_TIMING is set, or on Android).
##
## JP: 場面の読み込み(起動・E/B の切り替えの暗転)の、段階ごとの時間を測る(2026-11-11)。環境変数 `LOAD_TIMING` があるときだけ、
## 標準出力に出す(通常は何もしない)。`mark("ラベル")` で、前の mark からの経過(ms)を出す。
## `class_name` は付けない(`--script` の検査で認識されないため)。

static var _last := 0
static var _first := 0
static var _on := OS.get_environment("LOAD_TIMING") != "" or OS.has_feature("android")


## 計測の表示をするか(`LOAD_TIMING` があるとき・Android)。読み込みの診断の print を、これで絞る(2026-12-05 user 指示: 通常は端末に出さない)。
static func enabled() -> bool:
	return _on


## 計測を始める(これまでの経過を 0 に戻す)。
static func start(label := "") -> void:
	_first = Time.get_ticks_msec()
	_last = _first
	if _on and label != "":
		print("[読み込み] 開始: ", label)


## 読み込み中の表示(暗転の上の文字と進捗バー)を更新する(`scene_router.gd` の `loading_progress`。表示中でなければ何もしない)。
## 重い処理の途中で呼ぶと、その場で画面が描き直される(fraction = 0〜1)。
static func progress(text: String, fraction: float) -> void:
	var loop := Engine.get_main_loop()
	if loop is SceneTree:
		var router: Node = (loop as SceneTree).root.get_node_or_null("SceneRouter")
		if router != null and router.has_method("loading_progress"):
			router.loading_progress(text, fraction)


## 前の mark(または start)からの経過を出す。
static func mark(label: String) -> void:
	var now := Time.get_ticks_msec()
	if _on:
		print("[読み込み] %6d ms  %s(累計 %d ms、メモリ %d MB、ピーク %d MB)" % [now - _last, label, now - _first,
				OS.get_static_memory_usage() / 1048576, OS.get_static_memory_peak_usage() / 1048576])
	_last = now
