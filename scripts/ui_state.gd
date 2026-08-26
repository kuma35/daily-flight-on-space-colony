extends Node
## UI の表示設定を持つ Autoload シングルトン。
##
## JP: 操作説明とメッセージの表示ON/OFFは、シーンを行き来しても保たれてほしいので
## ここに置く。gravity_state.gd / time_state.gd と同じく状態管理だけを担当し、
## 見た目の処理(実際にノードを隠す)は menu_ui.gd が受け持つ。

signal changed

## 操作説明UI(画面上部)を表示するか。
var help_visible := true
## 案内役のメッセージ(画面下部)を表示するか。
var messages_visible := true

## メニューを開いているか。
## JP: 開いている間はマウスカーソルを出すので、ゲーム側の操作を止める必要がある。
## 各コントローラはこれを見て入力を無視する。
var menu_open := false


func set_help_visible(value: bool) -> void:
	help_visible = value
	changed.emit()


func set_messages_visible(value: bool) -> void:
	messages_visible = value
	changed.emit()


func set_menu_open(value: bool) -> void:
	menu_open = value


## 操作入力を受け付けてよいか。メニューを開いている間は false。
func accepts_input() -> bool:
	return not menu_open
