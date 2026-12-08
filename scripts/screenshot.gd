extends Node
## スクリーンショット(2026-11-21。ユーザー指示)。F12 = そのまま、Alt+F12 = 画面の表示(メニュー・パネル・HUD など)を消して。
##
## JP: Autoload。全場面で効く(メニュー中・P の静止中も)。保存先は、ユーザーの Pictures フォルダの下の、ゲーム専用のフォルダ
## (`user://` の外。「実行時のファイルは res:// と user:// だけ」の例外。ユーザー指示。SPECS/principles.md)。
## ファイル名は `dfosc-<yyyymmdd>-<連番>.png`(連番は、同じ日付の最大の番号 + 1。欠番は埋めない)。同時に、クリップボードにも入れる
## (Godot 4.7 は画像をクリップボードへ入れる API が無いので、外部のコマンド wl-copy(Wayland)か xclip(X11)を呼ぶ。無ければ保存だけ)。
## キーは、物理キーのアクション `screenshot`(F12。修飾キーを無視する)に、押されたイベントの alt_pressed で、通常 / 消去を分ける。
## GNOME は PrtSc・Alt+PrtSc を先に受け取るので、使わない(ユーザー判断 2026-11-21)。

## ファイル名の頭(Daily Flight On Space Colony)。
const GAME_PREFIX := "dfosc"
## 保存の通知を出す秒数。
const TOAST_SECONDS := 3.0
## 通知の、画面の上端からの位置(px)。メニューのボタンの下。
const TOP_TOAST_Y := 70.0
## 同時に出す通知の最大数。
const MAX_TOASTS := 4

## 検査用: 保存先のフォルダを差し替える(空 = Pictures フォルダの下のゲーム専用のフォルダ)。
var dir_override := ""
## 検査用: false にすると、クリップボードへ入れない。
var clipboard_enabled := true
## true にすると、通知を出さない(書き出し R6 の別インスタンス。通知が動画に写らないように)。
var suppress_toast := false
## 最後に保存したファイル(空 = まだ無い、または失敗)。
var last_path := ""

var _busy := false
var _toast_layer: CanvasLayer
var _toast_box: VBoxContainer


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS          # 静止(P)中・メニュー中も撮れる


func _input(event: InputEvent) -> void:
	# JP: 物理キーのアクションは修飾キーを無視するので、Shift・Ctrl・Meta つきは除く(F-16 では Shift がミサイル。Alt だけが、消去の合図)
	if event is InputEventKey and event.is_action_pressed(&"screenshot") and not event.shift_pressed and not event.ctrl_pressed and not event.meta_pressed:
		get_viewport().set_input_as_handled()
		take(event.alt_pressed)


## 撮って保存する(クリップボードにも)。clean = true なら、画面の表示を消して撮る。保存したファイルを返す(失敗・暗転中・撮影中は "")。
func take(clean := false) -> String:
	if _busy or SceneRouter.busy:
		return ""
	_busy = true
	_clear_toast()
	var hidden := _hide_overlays() if clean else []
	if not clean and not UiState.replay_bar_in_capture:
		hidden.append_array(_hide_group(&"replay_bar"))      # リプレイの操作バーは、既定では写さない(メニューで写せる)
	# JP: 表示を消した画面が描かれるのを待ってから撮る(消さないときも、直前の描画を撮るために 1 回待つ)
	await get_tree().process_frame
	var image: Image = null
	if DisplayServer.get_name() != "headless":         # headless は描かない(信号が来ず、待つと戻らない。画像も取れず、エラーが出る)
		await _wait_post_draw()
		image = get_viewport().get_texture().get_image()
	_restore_overlays(hidden)
	var text := ""
	last_path = ""
	if image == null or image.is_empty():
		text = "スクリーンショット: 画面を取れなかった"
	else:
		var path := save_image(image)
		if path == "":
			text = "スクリーンショット: 保存できなかった(%s)" % screenshot_dir()
		else:
			last_path = path
			var copied := clipboard_enabled and copy_to_clipboard(path)
			text = "保存: %s%s" % [path, "(クリップボードにも)" if copied else "(クリップボードには入れられなかった)" if clipboard_enabled else ""]
	_show_toast(text)
	_busy = false
	return last_path


## 描画が終わるのを待つ(`frame_post_draw`)。最小化中・隠れている間など、描かれないと信号が来ないので、1 秒で見切る(戻らなくならない。表示も戻せる)。
func _wait_post_draw() -> void:
	var done := [false]
	RenderingServer.frame_post_draw.connect(func() -> void: done[0] = true, CONNECT_ONE_SHOT)
	var deadline := Time.get_ticks_msec() + 1000
	while not done[0] and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame


## 保存先のフォルダ。Pictures フォルダの下の、ゲーム名のフォルダ(Pictures が分からなければ、user:// の下)。
func screenshot_dir() -> String:
	if dir_override != "":
		return dir_override
	var pictures := OS.get_system_dir(OS.SYSTEM_DIR_PICTURES)
	if pictures == "" or pictures == OS.get_environment("HOME"):         # Pictures が設定されていない環境は、ホームそのものを返すことがある(ホームの直下に作らない)
		return ProjectSettings.globalize_path("user://screenshots")
	return pictures.path_join(str(ProjectSettings.get_setting("application/config/name", "Daily Flight on Space Colony")))


## 次に保存するファイル名(フォルダの下)。同じ日付の最大の連番 + 1。日付は date(`Time.get_date_dict_from_system()` の形)。
func next_path(dir: String, date: Dictionary) -> String:
	var prefix := "%s-%04d%02d%02d-" % [GAME_PREFIX, int(date["year"]), int(date["month"]), int(date["day"])]
	var biggest := 0
	for f in DirAccess.get_files_at(dir):
		if f.begins_with(prefix) and f.ends_with(".png"):
			var n := f.trim_prefix(prefix).trim_suffix(".png")
			if n.is_valid_int():
				biggest = maxi(biggest, n.to_int())
	return dir.path_join("%s%d.png" % [prefix, biggest + 1])


## 画像を、次の連番のファイルに PNG で保存する。フォルダが無ければ作る。保存したパス(失敗は "")。
func save_image(image: Image) -> String:
	var dir := screenshot_dir()
	if DirAccess.make_dir_recursive_absolute(dir) != OK:
		return ""
	var path := next_path(dir, Time.get_date_dict_from_system())
	if image.save_png(path) != OK:
		return ""
	return path


## クリップボードへ入れるシェルの命令(検査のため分けてある)。ファイルは `$SHOT`(`run_with_path` が、環境変数で渡す)。
## 標準出力・エラーを閉じるのは、wl-copy・xclip が、クリップボードを保つために残るプロセスを作り、出力の管が閉じないと、呼び出しが戻らなくなるのを防ぐため。
func clipboard_script(tool: String) -> String:
	match tool:
		"wl-copy":
			return "command -v wl-copy >/dev/null 2>&1 && wl-copy --type image/png < $SHOT >/dev/null 2>&1"
		"xclip":
			return "command -v xclip >/dev/null 2>&1 && xclip -selection clipboard -t image/png -i $SHOT >/dev/null 2>&1"
	return ""


## シェルの命令を、ファイルのパスつきで実行する(戻り値は終了コード)。命令の中の `$SHOT` が、パス。
## JP: **パスは、環境変数 DFOSC_SHOT で渡す**(2026-11-21。critic の指摘と実測)。Godot の OS.execute は、引数を二重引用符で包んだ命令行を、外側のシェルへ
## 通すため、(1)`-c` の命令の後ろの位置引数($1)は使えず(落ちる)、(2)パスを命令に埋め込むと、`` ` `` `$` `"` を含むパスで、命令が実行・展開・壊れる。
## 命令の中の `$` は、外側のシェルに展開されないよう `\$` にする。展開は、内側のシェルが、IFS を空にして(分割しない)、glob を切って(`set -f`)行う。
## 出力の配列は渡さない(渡すと、残留プロセスの管が閉じず、戻らなくなることがある)。
func run_with_path(command: String, path: String) -> int:
	OS.set_environment("DFOSC_SHOT", path)
	var script := "set -f; IFS=; " + command.replace("$SHOT", "\\$DFOSC_SHOT")
	var code := OS.execute("sh", ["-c", script])
	OS.unset_environment("DFOSC_SHOT")
	return code


## ファイルを、クリップボードへ画像として入れる。Wayland なら wl-copy、だめなら xclip。入れられたら true。
func copy_to_clipboard(path: String) -> bool:
	var tools := ["wl-copy", "xclip"] if OS.get_environment("WAYLAND_DISPLAY") != "" else ["xclip", "wl-copy"]
	for tool in tools:
		if run_with_path(clipboard_script(tool), path) == 0:
			return true
	return false


# --- 画面の表示を消す(Alt+F12) -----------------------------------------------

## 全 CanvasLayer(メニュー・操作説明・メッセージ・HUD・時計・パネル)を非表示にして、元の状態を返す。
## 場面の暗転・読み込み表示(SceneRouter の下)と、自分の通知は除く。
func _hide_overlays() -> Array:
	var hidden := []
	for layer in _canvas_layers(get_tree().root):
		hidden.append([layer, layer.visible])
		layer.visible = false
	return hidden


## グループ group の表示物(CanvasLayer・Control)を隠して、元の状態を返す(_restore_overlays で戻す)。
func _hide_group(group: StringName) -> Array:
	var hidden := []
	for n in get_tree().get_nodes_in_group(group):
		if (n is CanvasLayer or n is CanvasItem) and n.visible:
			hidden.append([n, true])
			n.visible = false
	return hidden


func _restore_overlays(hidden: Array) -> void:
	for entry in hidden:
		# JP: 隠している間に、ほかが表示を変えた(Y・F3 など)なら、その新しい値を残す(巻き戻さない)
		if is_instance_valid(entry[0]) and not entry[0].visible:
			entry[0].visible = entry[1]


func _canvas_layers(node: Node) -> Array:
	var out := []
	if node is CanvasLayer and node != _toast_layer:
		out.append(node)
	for child in node.get_children():
		if child == SceneRouter or child == self:
			continue
		out.append_array(_canvas_layers(child))
	return out


# --- 通知 -------------------------------------------------------------------

## 左上の通知(メニューのボタンの次の行。TOAST_SECONDS 秒。操作説明に重なってよい)。F12 の保存・リプレイの保存など、全部ここに出す。
## 同時に複数あるときは、縦に積む(先に出たものが上、後のものがその下。重ならない)。MAX_TOASTS 件を超えたら、古いものから消す。
## HUD の行と違い、地面の色に紛れず、画面の外へも出ない。左下だと、操縦中の目線から遠いので、上に出す(user 指示 2026-12-06)。
func notify(text: String) -> void:
	_show_toast(text)


func _show_toast(text: String) -> void:
	if suppress_toast:
		return
	if _toast_layer == null or not is_instance_valid(_toast_layer):
		_toast_layer = CanvasLayer.new()
		_toast_layer.layer = 100
		_toast_box = VBoxContainer.new()
		_toast_box.position = Vector2(20.0, TOP_TOAST_Y)    # メニューのボタン(高さ約 40 px。上から 20 px)の次の行
		_toast_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_toast_box.add_theme_constant_override("separation", 6)
		_toast_layer.add_child(_toast_box)
		add_child(_toast_layer)
	while _toast_box.get_child_count() >= MAX_TOASTS:
		var old := _toast_box.get_child(0)
		_toast_box.remove_child(old)
		old.queue_free()
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var label := Label.new()
	label.text = text
	panel.add_child(label)
	_toast_box.add_child(panel)
	await get_tree().create_timer(TOAST_SECONDS).timeout
	if is_instance_valid(panel):
		panel.queue_free()


## 通知を全部消す(撮影の前。通知が写らないように)。
func _clear_toast() -> void:
	if _toast_layer != null and is_instance_valid(_toast_layer):
		_toast_layer.queue_free()
	_toast_layer = null
	_toast_box = null
