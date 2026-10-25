extends Node3D
## 屋内(部屋)シーンのルート。
##
## JP: 重力が固定であることを宣言し、屋外への遷移を取り持つ。
## colony_scene.gd と対になる。

func _enter_tree() -> void:
	GravityState.set_source(GravityState.Source.FIXED)


func _unhandled_key_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo:
		return
	if not UiState.accepts_input():
		return
	# JP: 部屋の出口は描画しない方針なので、場所を問わず E だけで外へ出る。
	# 外へ出るとビークルに乗って部屋の上空に現れる(元プロジェクトの SPEC.md 8.13)。
	if event.physical_keycode == KEY_E and not SceneRouter.busy:
		SceneRouter.go_outdoor()


## 初期位置に戻す(メニューの「初期位置に戻す」から呼ばれる)。
## JP: 屋内の初期位置は部屋の中央寄り。重力も通常に戻す。
func reset_to_start() -> void:
	var player: CharacterBody3D = $Player
	player.global_transform = Transform3D(Basis.IDENTITY, SceneRouter.INDOOR_SPAWN)
	player.velocity = Vector3.ZERO
	player.center_view()
	GravityState.set_mode(GravityState.GravityMode.NORMAL)
	$GuideUI.show_line("部屋の真ん中に戻った。")
