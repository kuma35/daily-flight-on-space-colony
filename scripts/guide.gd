extends CanvasLayer
## 案内役のセリフ表示。1st step では実体を持たず、画面下部のテキストのみで案内する。

const INTRO_LINE := "ここは僕の部屋…のはずなんだけど、なんだか様子が変だ。"

const GRAVITY_LINES := {
	GravityState.GravityMode.NORMAL: "重力が戻った。地面をしっかり歩ける。",
	GravityState.GravityMode.LOW: "体が軽い…低重力になったみたいだ。",
	GravityState.GravityMode.ZERO: "うわっ、体が浮く！無重力だ！",
}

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
	GravityState.gravity_changed.connect(_on_gravity_changed)
	TimeState.phase_changed.connect(_on_phase_changed)
	show_line(INTRO_LINE)


func _on_gravity_changed(_gravity_vector: Vector3) -> void:
	var line: String = GRAVITY_LINES.get(GravityState.current_mode, "")
	if line != "":
		show_line(line)


func _on_phase_changed(phase: TimeState.Phase) -> void:
	var line: String = PHASE_LINES.get(phase, "")
	if line != "":
		show_line(line)


func show_line(text: String) -> void:
	label.text = text
	panel.visible = true
