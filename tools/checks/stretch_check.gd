extends "res://tools/checks/f16_render_check.gd"
## JP: 画面サイズのストレッチ(project.godot: 1920x1080 基準・canvas_items・expand)の確認。
## 飛行の場面(f16_render_check と同じ)を、指定した大きさのウィンドウで描いて、PNG と報告 1 行を出す。
##
##   DISPLAY=:0 godot4 --path . --script res://tools/checks/stretch_check.gd -- 1280x720 [出力フォルダ]
##   Godot.exe --path game --script res://tools/checks/stretch_check.gd -- max C:\dfsc-results\run1
##
## 引数 1: 「幅x高さ」(ウィンドウ化してその大きさにする。画面より大きい指定は、画面に収まるよう切り詰められる)、
##         または max(project.godot の最大化のまま)。引数 2: 出力フォルダ(絶対パス。省略は user://)。
## 出力: stretch_<引数1>.png と、stretch_report.txt への追記 1 行
##   (窓の実寸・論理画面の大きさ・拡大率)。論理画面は、窓が 16:9 なら 1920x1080、縦長なら縦が、横長なら横が広がる。
## 描画するので headless では動かない。

var _tag := "max"
var _out := "user://"
var _size := Vector2i.ZERO


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() >= 1:
		_tag = args[0].to_lower()
	if args.size() >= 2:
		_out = args[1].rstrip("/\\") + "/"
		DirAccess.make_dir_recursive_absolute(_out)
	if _tag != "max":
		var p := _tag.split("x")
		if p.size() != 2:
			push_error("引数 1 は「幅x高さ」か max: " + _tag)
			quit(1)
			return
		_size = Vector2i(int(p[0]), int(p[1]))
	super._initialize()


func _process(_delta: float) -> bool:
	# 起動直後は最大化が戻るので、少し待ってからウィンドウ化する
	if _size != Vector2i.ZERO and Engine.get_process_frames() == 5:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		DisplayServer.window_set_size(_size)
	return false


func _grab(i: int) -> void:
	if i != 0:
		return
	var image: Image = root.get_texture().get_image()
	var png := _out + "stretch_%s.png" % _tag
	image.save_png(png)
	var line := "%s: 要求=%s 窓=%s 論理画面=%s 拡大率=%s 画像=%s" % [
		_tag, _tag, DisplayServer.window_get_size(), root.get_visible_rect().size,
		root.get_final_transform().get_scale(), image.get_size()]
	var f := FileAccess.open(_out + "stretch_report.txt", FileAccess.READ_WRITE if FileAccess.file_exists(_out + "stretch_report.txt") else FileAccess.WRITE)
	if f == null:
		push_error("報告を書けない: " + _out)
	else:
		f.seek_end()
		f.store_line(line)
		f.close()
	print(line)
	print("保存: ", ProjectSettings.globalize_path(png))
	# JP: 画面の 1 px が論理の何倍か(SPECS/ui-scale.md)。大きい窓は 1920x1080 との比、小さい窓は 1(推奨最小 1024x768 未満はその比)
	var w := Vector2(root.size)
	var base := minf(w.x / 1920.0, w.y / 1080.0)
	var want := base if base >= 1.0 else maxf(base, minf(1.0, minf(w.x / 1024.0, w.y / 768.0)))
	var got: float = root.get_final_transform().get_scale().x
	print("拡大率の合否: %s(期待 %.3f、実際 %.3f)" % ["OK" if absf(got - want) < 0.005 else "NG", want, got])
