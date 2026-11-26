extends SceneTree
## JP: 場面(既定 res://scenes/f16.tscn)の読み込み時間を、段階ごとに測る(起動・E/B の切り替えの暗転の長さの調査。2026-11-11)。
## 描画する(GPU へのアップロードを含む)ので、画面のあるセッションで実行する。
##
##   LOAD_SCENE=res://scenes/colony.tscn DISPLAY=:0 godot4 --path . --script res://tools/checks/load_time.gd --resolution 1280x720
##
## 段階ごとの時間は、`scripts/load_timer.gd`(環境変数 LOAD_TIMING が立っていれば出す。この検査が立てる)。
## 最後に、最初の描画までの時間(場面を足してから、3 フレーム後)も出す。

const LoadTimer = preload("res://scripts/load_timer.gd")
var _t0 := 0
var _frames := 0


func _initialize() -> void:
	root.get_node("UiState").start_mode = 0                      # 利用者の ui.cfg の「出発」(滑走路)に依らない(空中の出発で検査する)
	OS.set_environment("LOAD_TIMING", "1")
	root.get_node("UiState").cfg_path = "user://ui_check.cfg"
	var path := OS.get_environment("LOAD_SCENE") if OS.get_environment("LOAD_SCENE") != "" else "res://scenes/f16.tscn"
	LoadTimer._on = true
	LoadTimer.start(path)
	var packed: PackedScene = load(path)
	LoadTimer.mark("PackedScene の読み込み")
	var scene := packed.instantiate()
	LoadTimer.mark("instantiate")
	_t0 = Time.get_ticks_msec()
	root.add_child(scene)                       # _ready が走る(重い処理)
	LoadTimer.mark("add_child(_ready 全体)")


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames == 3:
		LoadTimer.mark("最初の 3 フレーム(描画・GPU へのアップロード)")
		print("[読み込み] 場面を足してから 3 フレーム後まで: %d ms" % (Time.get_ticks_msec() - _t0))
		DirAccess.remove_absolute(ProjectSettings.globalize_path("user://ui_check.cfg"))
		quit()
	return false
