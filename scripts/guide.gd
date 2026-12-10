extends CanvasLayer
## 案内役のセリフ表示。1st step では実体を持たず、画面下部のテキストのみで案内する。

## シーン開始時のセリフ。屋内・屋外でそれぞれ設定できるよう、
## インスタンス側から差し替えられるようにしてある。
@export_multiline var intro_line := "ここは僕の部屋…のはずなんだけど、なんだか様子が変だ。"

## 時間帯が変わったときの一言。昼夜はコロニー外部のミラーの開閉で作られる。
const PHASE_LINES := {
	TimeState.Phase.MORNING: "朝だ。ミラーが開いて、外から光が入ってきた。",
	TimeState.Phase.DAY: "陽が高いな。今日はどこまで行ってみようか。",
	TimeState.Phase.EVENING: "夕方だ。光がずいぶん傾いてきた。",
	TimeState.Phase.NIGHT: "ミラーが閉じた。コロニーの夜がきた。",
}

@onready var panel: Panel = $Panel
@onready var label: Label = $Panel/Label


func _ready() -> void:
	if OS.has_feature("android"):
		label.add_theme_font_size_override("font_size", 40)        # 画面が小さい(約 15×7cm)ので、大きくする
		panel.offset_top = -190.0
	TimeState.phase_changed.connect(_on_phase_changed)
	show_line(intro_line)


func _on_phase_changed(phase: TimeState.Phase) -> void:
	var line: String = PHASE_LINES.get(phase, "")
	if line != "":
		show_line(line)


func show_line(text: String) -> void:
	label.text = text
	panel.visible = true
