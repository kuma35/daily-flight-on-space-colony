extends SceneTree
## Sound effects: WAV loading, per-aircraft profiles, engine/stall/crash logic, gun state machine, pause and the F4 menu.
##
## JP: 効果音(2026-12-05。`SPECS/sound.md`)を、画面なしで確かめる。音そのもの(聞こえ方)は、user が実機で確かめる。
##  0. 効果音の全体の既定は OFF
##  1. `sounds/` の全 WAV が `SoundManager.stream()` で読める。ループはループの設定(全長)になる。無い名前は null で、落ちない
##  2. 5 機の諸元の "sound" が、表(sound_profiles.gd)にある。失速警報は F-16・F-4EJ だけ
##  3. 自機の音: スロットルでエンジンのピッチが上がる。アフターバーナーは軍用推力を超えてから。失速の速さで警報(F-16 は鳴る・零戦は鳴らない)。
##     墜落でループが全部止まる。reset の直後は、脚・接地の音の判定を取り直す
##  4. ゲームの GUN: 撃ち始め → ループ → 離すと止まる。毎フレームの押し離しの連打のあとも、ループが残らない
##  5. メニューを開いている間・P の静止の間は、ループが一時停止。閉じると戻る
##  6. F4 のメニュー: 開閉、全体・種類の ON/OFF がバスのミュートと ui.cfg に入り、読み直しても戻る。全体 OFF で種類の項目が薄くなる
## 実行: godot4 --headless --path . --script res://tools/checks/sound_check.gd

## JP: SoundManager(autoload)を名前で使うスクリプトは、preload すると、autoload の名前が決まる前にコンパイルされて失敗する。実行時に load する
const Profiles = preload("res://scripts/sound_profiles.gd")
const AircraftSpec = preload("res://scripts/aircraft_spec.gd")
var AircraftSound
var GameRange
const CFG := "user://ui_sound_check.cfg"

var _failed := 0
var _frames := 0
var _ui
var _sm


func _initialize() -> void:
	_ui = root.get_node("UiState")
	_sm = root.get_node("SoundManager")
	_ui.cfg_path = CFG                                              # 利用者の保存(ui.cfg)を触らない
	_ui.set_sound_on(true)
	_ui.sound_kinds.clear()
	_ui.set_menu_open(false)


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames < 3:
		return false
	_run()
	print("効果音のチェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(CFG))
	quit(0 if _failed == 0 else 1)
	return true


func _expect(label: String, ok: bool) -> void:
	print(("  OK  " if ok else "  NG  ") + label)
	if not ok:
		_failed += 1


func _state(over := {}) -> Dictionary:
	var s := {"throttle": 0.0, "mil_throttle": 0.77, "speed": 150.0, "sink": 0.0, "wow": false, "gear_down": false, "gear_fixed": false,
		"crashed": false, "stall_speed": 60.0, "airbrake": 0.0, "flap": 0.0, "rotor_spin": 1.0, "cockpit": true}
	for k in over:
		s[k] = over[k]
	return s


func _run() -> void:
	AircraftSound = load("res://scripts/aircraft_sound.gd")
	GameRange = load("res://scripts/game_range.gd")
	# 0. 既定(2026-12-05 user 指示: 全体の既定は OFF)
	# JP: [sound] の無い cfg を書き、UiState の読み込み(_ready)を通す
	var cf0 := ConfigFile.new()
	cf0.set_value("ui", "messages_visible", true)
	cf0.set_value("sound_kinds", "wind", false)
	cf0.save(CFG)
	_ui.sound_on = true
	_ui._ready()
	_expect("全体の既定は OFF(ui.cfg に [sound] が無いとき。種類の値は読む)", _ui.SOUND_ON_DEFAULT == false
		and _ui.sound_on == false and not _ui.sound_kind_on("wind"))
	_ui.sound_kinds.clear()
	_ui.set_sound_on(true)
	# 1. WAV
	var names := PackedStringArray()
	for f in DirAccess.get_files_at("res://sounds/"):
		if f.ends_with(".wav"):
			names.append(f.get_basename())
	_expect("sounds/ に WAV がある(%d 件)" % names.size(), names.size() >= 30)
	var all_ok := true
	for n in names:
		var s: AudioStreamWAV = _sm.stream(n)
		all_ok = all_ok and s != null and s.get_length() > 0.0
	_expect("全 WAV が読める", all_ok)
	var lp: AudioStreamWAV = _sm.stream("jet_f16", true)
	_expect("ループの音: loop_mode = FORWARD・loop_end = 全長", lp != null and lp.loop_mode == AudioStreamWAV.LOOP_FORWARD
		and lp.loop_end == int(round(lp.get_length() * lp.mix_rate)) and lp.loop_end > 1000)
	_expect("単発の音は、ループにしない", _sm.stream("jet_f16").loop_mode == AudioStreamWAV.LOOP_DISABLED)
	_expect("無い名前: null(落ちない)・play も null", _sm.stream("__no_such_sound__") == null and _sm.play("__no_such_sound__", "ui") == null)

	# 2. 諸元
	var horn := {}
	for id in ["f16", "f4ej", "a6m", "spad13", "uh1j"]:
		var spec: Dictionary = AircraftSpec.load_spec(id)
		_expect("%s: 諸元に \"sound\" がある" % id, spec.has("sound"))
		var p: Dictionary = Profiles.of_spec(spec)
		var e: Dictionary = Profiles.ENGINES[str(p["engine"])]
		_expect("%s: エンジン・GUN の音のファイルがある" % id, _sm.stream(str(e["loop"])) != null and _sm.stream(str(Profiles.GUNS[str(p["gun"])]["loop"])) != null)
		horn[id] = bool(p["stall_horn"])
	_expect("失速警報は F-16・F-4EJ だけ", horn == {"f16": true, "f4ej": true, "a6m": false, "spad13": false, "uh1j": false})

	# 3. 自機の音
	var snd = AircraftSound.new()
	root.add_child(snd)
	snd.setup(AircraftSpec.load_spec("f16"))
	snd.update(0.016, _state({"throttle": 0.0}))
	var eng: Node = snd._engine
	var p_idle: float = eng.pitch_scale
	for i in 300:
		snd.update(0.016, _state({"throttle": 0.7}))
	var p_mil: float = eng.pitch_scale
	_expect("スロットルでピッチが上がる(%.2f → %.2f)" % [p_idle, p_mil], p_mil > p_idle + 0.2)
	_expect("軍用推力以下: アフターバーナーは鳴らない", not "Loop_afterburner" in snd.active_loops())
	for i in 300:
		snd.update(0.016, _state({"throttle": 1.0}))
	_expect("全開: アフターバーナーが鳴る", "Loop_afterburner" in snd.active_loops())
	_expect("速い: 失速警報は鳴らない", not "Loop_stall_horn" in snd.active_loops())
	snd.update(0.016, _state({"throttle": 1.0, "speed": 65.0}))
	_expect("失速速度 × 1.2 未満: 失速警報(F-16)", "Loop_stall_horn" in snd.active_loops())
	snd.update(0.016, _state({"throttle": 1.0, "speed": 73.0}))
	_expect("× 1.2〜1.25 の間は鳴り続ける(ばたつかない)", "Loop_stall_horn" in snd.active_loops())
	snd.update(0.016, _state({"throttle": 1.0, "speed": 80.0}))
	_expect("× 1.25 を超えると止む", not "Loop_stall_horn" in snd.active_loops())
	snd.update(0.016, _state({"throttle": 1.0, "speed": 40.0, "crashed": true}))
	_expect("墜落: ループが全部止まる", snd.active_loops().is_empty())
	snd.setup(AircraftSpec.load_spec("a6m"))
	for i in 10:
		snd.update(0.016, _state({"throttle": 0.5, "speed": 40.0}))
	_expect("零戦: 失速の速さでも警報は鳴らない・エンジンは鳴る", not "Loop_stall_horn" in snd.active_loops() and "Loop_radial_a6m" in snd.active_loops())
	snd.setup(AircraftSpec.load_spec("uh1j"))
	for i in 10:
		snd.update(0.016, _state({"throttle": 0.5, "speed": 0.0, "stall_speed": 0.0}))
	_expect("UH-1J: タービンとロータが鳴る・風切りは止まっている", "Loop_turbine_uh1j" in snd.active_loops() and "Loop_rotor_uh1j" in snd.active_loops()
		and not "Loop_wind" in snd.active_loops())
	snd.update(0.016, _state({"throttle": 0.0, "speed": 0.0, "stall_speed": 0.0, "rotor_spin": 0.0, "wow": true}))
	_expect("UH-1J: ロータが止まると、タービン・ロータも止む", snd.active_loops().is_empty())
	snd.queue_free()

	# 4. ゲームの GUN
	var gr = GameRange.new()
	root.add_child(gr)
	gr.set_gun_sound("m61")
	gr._update_gun_sound(0.016, true)
	var start_on: bool = gr._gun_start_player != null
	for i in 30:
		gr._update_gun_sound(0.016, true)
	_expect("撃ち始めの音 → 0.25 秒後にループ", start_on and _sm.loop_active(gr._gun_loop))
	gr._update_gun_sound(0.016, false)
	_expect("離すとループが止まる", not _sm.loop_active(gr._gun_loop))
	for i in 40:
		gr._update_gun_sound(0.016, i % 2 == 0)
	gr._update_gun_sound(0.016, false)
	_expect("連打のあとも、ループが残らない", not _sm.loop_active(gr._gun_loop) and not gr._gun_firing)

	# 5. 一時停止
	for i in 30:
		gr._update_gun_sound(0.016, true)
	_ui.set_menu_open(true)
	_sm._process(0.0)
	_expect("メニュー中: ループが一時停止", gr._gun_loop.stream_paused)
	_ui.set_menu_open(false)
	_sm._process(0.0)
	_expect("閉じると戻る", not gr._gun_loop.stream_paused)
	var ts = root.get_node("TimeState")
	ts.hold = true
	_sm._process(0.0)
	_expect("P の静止中: ループが一時停止", gr._gun_loop.stream_paused)
	ts.hold = false
	_sm._process(0.0)
	_sm.set_loop_active(gr._seek_track, true)                     # 標的を捉えて、シーカーが鳴っている状態
	gr.clear()
	_expect("clear()(屋外で OFF): GUN・シーカーのループが止まる", not _sm.loop_active(gr._gun_loop) and not _sm.loop_active(gr._seek_track))
	gr.queue_free()

	# 6. F4 のメニュー
	var menu = load("res://scenes/menu_ui.tscn").instantiate()
	root.add_child(menu)
	var ev := InputEventAction.new()
	ev.action = &"menu_sound"
	ev.pressed = true
	menu._unhandled_input(ev)
	_expect("F4: 音の枠が開く(ボタンもある)", menu.sound_panel.visible and menu.sound_button != null and _ui.menu_open)
	_expect("種類ごとの項目が全部ある(%d)" % _sm.KINDS.size(), menu._sound_kind_checks.size() == _sm.KINDS.size())
	menu._sound_kind_checks["gun"].button_pressed = false
	_expect("GUN を OFF: GUN のバスがミュート", AudioServer.is_bus_mute(AudioServer.get_bus_index("SFX_gun")) and not _ui.sound_kind_on("gun"))
	menu._sound_all_check.button_pressed = false
	_expect("全体 OFF: SFX のバスがミュート・種類の項目が薄い(値は保つ)", AudioServer.is_bus_mute(AudioServer.get_bus_index("SFX"))
		and menu._sound_kind_checks["engine"].disabled and menu._sound_kind_checks["engine"].button_pressed)
	_expect("全体 OFF: is_audible は false・play は鳴らさない", not _sm.is_audible("engine") and _sm.play("ui_click", "ui") == null)
	var cf := ConfigFile.new()
	_expect("ui.cfg に保存される", cf.load(CFG) == OK and cf.get_value("sound", "on", true) == false and cf.get_value("sound_kinds", "gun", true) == false)
	menu._unhandled_input(ev)
	_expect("F4 をもう一度: 閉じる", not menu.sound_panel.visible and not _ui.menu_open)
	_ui.set_sound_on(true)
	_ui.set_sound_kind("gun", true)
	_expect("ON に戻すと、ミュートが解ける", not AudioServer.is_bus_mute(AudioServer.get_bus_index("SFX")) and not AudioServer.is_bus_mute(AudioServer.get_bus_index("SFX_gun")))
	menu.queue_free()
