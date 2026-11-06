extends SceneTree
## JP: 操縦の感度(UiState.shape_stick と保存)を確かめる(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/stick_feel_check.gd

var _failed := 0


func _process(_delta: float) -> bool:
	var ui = root.get_node("UiState")
	ui.cfg_path = "user://stick_feel_check.cfg"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(ui.cfg_path))
	# 既定: 新しく作った UiState(ファイルを読む前の値)。Autoload は起動時に本物の ui.cfg を読み終えているので、別に作って確かめる
	var fresh = load("res://scripts/ui_state.gd").new()
	_expect("ファイルが無いときの既定は「やや低」(1)", [fresh.stick_feel, fresh.DEFAULT_STICK_FEEL], [1, 1])
	fresh.free()
	ui.set_stick_feel(0)
	_expect("標準: 入力をそのまま(0.5 → 0.5)", ui.shape_stick(0.5), 0.5)
	_expect("標準: 全開は 1", ui.shape_stick(1.0), 1.0)
	ui.set_stick_feel(1)
	_expect("やや低: 全開は 1(舵の最大は変わらない)", ui.shape_stick(1.0), 1.0)
	_expect("やや低: 中央付近は小さい(0.5 → 0.25 + 0.0625 = 0.3125)", absf(ui.shape_stick(0.5) - 0.3125) < 1e-6, true)
	_expect("やや低: 25 % の倒しは、標準の約半分(0.25 → 0.133)", absf(ui.shape_stick(0.25) - 0.1328125) < 1e-6, true)
	ui.set_stick_feel(3)
	_expect("最低: 全開は 1(舵の最大は、どの感度でも変えない)", absf(ui.shape_stick(1.0) - 1.0) < 1e-6, true)
	_expect("最低: 中央付近は更に小さい(0.25 → 約 0.05。標準の 0.25 の 5 分の 1)", ui.shape_stick(0.25) < 0.06, true)
	for k in 4:
		ui.set_stick_feel(k)
		_expect("感度 %d: 全開は 1" % k, absf(ui.shape_stick(1.0) - 1.0) < 1e-6, true)
	ui.set_stick_feel(3)
	_expect("符号を保つ(−0.5)", ui.shape_stick(-0.5) < 0.0 and absf(ui.shape_stick(-0.5)) == absf(ui.shape_stick(0.5)), true)
	_expect("範囲外の入力は ±1 へ丸める", ui.shape_stick(3.0), ui.shape_stick(1.0))
	var prev := -1.0
	var monotonic := true
	for k in 21:
		var y: float = ui.shape_stick(float(k) / 20.0)
		if y < prev:
			monotonic = false
		prev = y
	_expect("入力が増えれば出力も増える(単調)", monotonic, true)
	ui.set_stick_feel(99)
	_expect("範囲外の種類は最後へ丸める", ui.stick_feel, 3)
	ui.set_stick_feel(2)
	ui.stick_feel = 0
	ui._ready()
	_expect("保存した感度を読み込める", ui.stick_feel, 2)
	ui.set_stick_feel(0)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(ui.cfg_path))
	print("\n操縦の感度のチェック: %s" % ("OK" if _failed == 0 else "NG(%d)" % _failed))
	quit(_failed)
	return true


func _expect(label: String, got, want) -> void:
	var ok: bool = got == want
	if typeof(got) == TYPE_FLOAT and typeof(want) == TYPE_FLOAT:
		ok = absf(got - want) < 1e-6
	print("  %s %s  (%s)" % ["OK" if ok else "NG", label, str(got)])
	if not ok:
		_failed += 1
