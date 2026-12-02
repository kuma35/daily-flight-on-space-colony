extends CanvasLayer
## 現在のゲーム内時刻を画面に表示する。表示専用で、時間の操作はしない。
##
## 表示の更新は毎フレーム行う。TimeState の time_changed は時間が止まっている間は
## 発火しないため、一時停止や倍率変更の表示がシグナル購読だけでは追従できないため。
## 文字列が変わった時だけ Label に代入している。

@onready var label: Label = $Panel/Margin/Label


func _ready() -> void:
	# JP: (以前の、ゲーム全体の一時停止の名残。そのまま)
	process_mode = Node.PROCESS_MODE_ALWAYS
	if OS.has_feature("android"):
		label.add_theme_font_size_override("font_size", 40)        # 画面が小さい(約 15×7cm)ので、大きくする


func _process(_delta: float) -> void:
	var text := _format()
	if text != label.text:
		label.text = text


func _format() -> String:
	var line := "%d日目  %02d:%02d" % [TimeState.day, TimeState.hour(), TimeState.minute()]
	var mark := ""
	if TimeState.paused:
		mark = "一時停止"
	elif TimeState.hold:
		mark = "静止中(P で解除)"
	elif TimeState.time_scale > 1.0:
		mark = "x%d" % int(TimeState.time_scale)
	if mark != "":
		line += "\n" + mark
	return line
