extends SceneTree
## JP: GameSettings の保存・読み込み・範囲の丸めを確かめる(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/settings_check.gd

const TEST_PATH := "user://settings_check.cfg"

var _failed := 0


## JP: _initialize の間は Autoload がまだ木に入っていない(get_tree() が null)ので、
## ビューポートへの反映を確かめるために最初のフレームで実行する。
func _process(_delta: float) -> bool:
	var settings = root.get_node("GameSettings")
	settings.path = TEST_PATH
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TEST_PATH))

	settings.load_settings()
	_expect("ファイルが無いときは既定値", settings.get_value("render_scale"), 1.0)

	settings.set_value("render_scale", 0.5)
	_expect("設定が反映される", settings.get_value("render_scale"), 0.5)
	_expect("ビューポートに反映される", root.scaling_3d_scale, 0.5)

	settings.set_value("render_scale", 5.0)
	_expect("上限へ丸める", settings.get_value("render_scale"), 1.0)
	settings.set_value("render_scale", 0.0)
	_expect("下限へ丸める", settings.get_value("render_scale"), 0.25)

	settings.set_value("render_scale", 0.75)
	_expect("保存できる", settings.save_settings(), OK)
	settings.set_value("render_scale", 1.0)
	settings.load_settings()
	_expect("保存した値を読み込める", settings.get_value("render_scale"), 0.75)

	# JP: int は float として丸める。NaN と数値でない値は既定値に戻る。
	settings.set_value("render_scale", 0)
	_expect("int の 0 は下限へ丸める", settings.get_value("render_scale"), 0.25)
	settings.set_value("render_scale", NAN)
	_expect("NaN は既定値", settings.get_value("render_scale"), 1.0)

	# JP: ファイルが手で書き換えられて型が違う場合も既定値に戻る。
	var file := ConfigFile.new()
	file.set_value("quality", "render_scale", "abc")
	file.save(TEST_PATH)
	settings.load_settings()
	_expect("型が違うときは既定値", settings.get_value("render_scale"), 1.0)

	DirAccess.remove_absolute(ProjectSettings.globalize_path(TEST_PATH))
	settings.path = settings.PATH
	settings.load_settings()
	print("設定チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)
	return true


func _expect(label: String, actual: Variant, expected: Variant) -> void:
	var ok: bool = is_equal_approx(actual, expected) if actual is float else actual == expected
	if not ok:
		_failed += 1
	print("  %s %s  (実際 %s / 期待 %s)" % ["OK" if ok else "NG", label, actual, expected])
