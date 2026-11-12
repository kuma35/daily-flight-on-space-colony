extends CanvasLayer
## クレジット画面。
##
## JP: `res://CREDITS.md`(出典の正本。リポジトリの根)を読んで表示する。別ページで Godot のライセンス全文
## (`Engine.get_license_text()`)を表示する。文面はここに書かない(正本を `CREDITS.md` の 1 つにするため)。
## 開閉はメニューのボタンと、アクション `menu_escape` だけ(キー直書きはしない。割り当ては input_actions.gd の表)。
## エクスポートするときは、`CREDITS.md` を「非リソースのファイルを含める」フィルタに足す(`SPECS/terrain-license.md` の「実装メモ(2026-11-12)」)。

signal closed

const CREDITS_PATH := "res://CREDITS.md"

@onready var body: RichTextLabel = $Panel/Margin/Items/Body
@onready var title_label: Label = $Panel/Margin/Items/Header/TitleLabel
@onready var credits_button: Button = $Panel/Margin/Items/Header/CreditsButton
@onready var godot_button: Button = $Panel/Margin/Items/Header/GodotButton
@onready var close_button: Button = $Panel/Margin/Items/Header/CloseButton


func _ready() -> void:
	# JP: ゲーム全体の一時停止中も操作できる(メニューと同じ)。
	process_mode = Node.PROCESS_MODE_ALWAYS
	credits_button.pressed.connect(show_credits)
	godot_button.pressed.connect(show_godot_license)
	close_button.pressed.connect(close)
	visible = false


## 画面を開いて、出典のページを出す。
func open() -> void:
	visible = true
	show_credits()


func close() -> void:
	if not visible:
		return
	visible = false
	closed.emit()


func show_credits() -> void:
	title_label.text = "クレジット"
	body.text = read_credits()
	body.scroll_to_line(0)


func show_godot_license() -> void:
	title_label.text = "Godot Engine のライセンス"
	body.text = godot_license_text()
	body.scroll_to_line(0)


## Godot のライセンス文(本体の MIT と、サードパーティの著作権表示・ライセンス文)。
## `Engine.get_license_text()` は本体だけなので、`get_copyright_info()` / `get_license_info()` も足す。
static func godot_license_text() -> String:
	var t := Engine.get_license_text() + "\n\n"
	t += "==== Third-party components ====\n\n"
	for comp in Engine.get_copyright_info():
		t += "* %s\n" % str(comp.get("name", "?"))
		for part in comp.get("parts", []):
			t += "    Files: %s\n" % ", ".join(part.get("files", PackedStringArray()))
			for c in part.get("copyright", PackedStringArray()):
				t += "    Copyright: %s\n" % c
			t += "    License: %s\n" % str(part.get("license", "?"))
	t += "\n==== License texts ====\n\n"
	var infos: Dictionary = Engine.get_license_info()
	for name in infos:
		t += "---- %s ----\n%s\n\n" % [name, str(infos[name])]
	return t


## CREDITS.md を読む。読めないときは、その旨の文を返す(画面は空にしない)。
static func read_credits() -> String:
	var f := FileAccess.open(CREDITS_PATH, FileAccess.READ)
	if f == null:
		return "クレジットのファイルが読めません: %s" % CREDITS_PATH
	return f.get_as_text()


func _unhandled_input(event: InputEvent) -> void:
	if visible and event.is_action_pressed(&"menu_escape"):
		close()
		get_viewport().set_input_as_handled()
