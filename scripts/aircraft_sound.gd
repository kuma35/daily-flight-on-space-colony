extends Node
## The player's aircraft sounds: engine, afterburner, rotor, wind, stall horn, gear, touchdown and crash.
##
## JP: 自機の音(2026-12-05。`SPECS/sound.md`)。飛行の状態は**読むだけ**(飛行の計算は変えない)。
## 場面(`f16_scene.gd`)が、毎フレーム `update()` に状態を渡す。機体が変わる・最初からやり直すときは `setup()`・`reset()`。
## 音の表は `sound_profiles.gd`、機体ごとの選択は諸元の `"sound"`。
## `class_name` は付けない(`--script` の検査で認識されないため)。使う側は preload する。

const Profiles = preload("res://scripts/sound_profiles.gd")

## 失速警報: 速さが、失速速度 × これ未満で鳴り始め、× STALL_OFF を超えると止む(行き来でばたつかない)。
const STALL_ON := 1.2
const STALL_OFF := 1.25
## 風切りが最大になる速さ(m/s)。
const WIND_FULL := 250.0
## 接地の音が最大になる沈下の速さ(m/s)。
const TOUCH_FULL_SINK := 4.0
## 接地の音を鳴らす条件: この秒数以上、空中にいた・この沈下の速さ以上(地上の小さな跳ねで鳴らさない)。
const TOUCH_MIN_AIR_S := 0.5
const TOUCH_MIN_SINK := 0.3

var profile := {}                   # Profiles.of_spec の結果
var engine := {}                    # Profiles.ENGINES の 1 件
var _engine: Node
var _ab: Node
var _rotor: Node
var _wind: Node
var _horn: Node
var _spool := 0.0                   # エンジンの回転(0〜1。スロットルを時定数で追う)
var _stalling := false
var _was_wow := false
var _was_gear := false
var _was_crashed := false
var _air_time := 0.0                # 続けて空中にいる秒数
var _primed := false                # reset のあと、最初の update で前の状態を取るまで、変化の音を出さない


## 機体の諸元から、音を組み立てる(前のプレーヤーは捨てる)。
func setup(spec: Dictionary) -> void:
	for p in [_engine, _ab, _rotor, _wind, _horn]:
		if p != null:
			p.queue_free()
	profile = Profiles.of_spec(spec)
	engine = Profiles.ENGINES[str(profile["engine"])]
	_engine = SoundManager.make_loop(str(engine["loop"]), "engine", self)
	_ab = SoundManager.make_loop(str(Profiles.AFTERBURNER["loop"]), "engine", self) if bool(profile["afterburner"]) else null
	_rotor = SoundManager.make_loop(str(engine["rotor"]), "engine", self) if str(engine["rotor"]) != "" else null
	_wind = SoundManager.make_loop("wind", "wind", self)
	_horn = SoundManager.make_loop("stall_horn", "stall", self) if bool(profile["stall_horn"]) else null
	reset()


## 最初からやり直す(墜落の後・出発の選び直し)。ループを止め、次の update で状態を取り直す(脚・接地の音を出さない)。
func reset() -> void:
	for p in [_engine, _ab, _rotor, _wind, _horn]:
		SoundManager.set_loop_active(p, false)
	_spool = -1.0
	_stalling = false
	_primed = false


## 次の update で、脚・接地・墜落の「前の状態」を、いまの状態に合わせ直す(リプレイの出入りで、状態が飛んでも、脚・墜落の音を鳴らさない)。
func reprime() -> void:
	_primed = false


## 毎フレームの更新。s は状態:
##   throttle(0〜1)・mil_throttle・speed(m/s)・sink(沈下の速さ m/s。下向きが +)・wow(接地)・gear_down・gear_fixed・
##   crashed・stall_speed(0 = 失速の判定なし)・airbrake(0〜1)・flap(0〜1)・rotor_spin(0〜1。ヘリ)・cockpit(一人称)。
func update(delta: float, s: Dictionary) -> void:
	var crashed: bool = s["crashed"]
	if not _primed:
		_primed = true
		_was_wow = s["wow"]
		_was_gear = s["gear_down"]
		_was_crashed = crashed
		_air_time = 0.0
	# 墜落: 衝撃と爆発。ループは止める
	if crashed and not _was_crashed:
		SoundManager.play("crash", "crash")
		SoundManager.play("explosion_large", "crash", -3.0)
	_was_crashed = crashed
	if crashed:
		for p in [_engine, _ab, _rotor, _wind, _horn]:
			SoundManager.set_loop_active(p, false)
		_was_wow = s["wow"]
		_was_gear = s["gear_down"]
		return
	SoundManager.set_cockpit(bool(s["cockpit"]))
	_update_engine(delta, s)
	_update_wind(s)
	_update_horn(s)
	# 脚の出し入れ(固定脚は鳴らさない)
	var gear: bool = s["gear_down"]
	if gear != _was_gear and not bool(s["gear_fixed"]):
		SoundManager.play("gear_move", "gear", -6.0)
	_was_gear = gear
	# 接地(空中 → 接地の瞬間。沈下の速さで音量)
	var wow: bool = s["wow"]
	_air_time = 0.0 if _was_wow else _air_time + delta
	if wow and not _was_wow and _air_time >= TOUCH_MIN_AIR_S and float(s["sink"]) >= TOUCH_MIN_SINK:
		var k := clampf(float(s["sink"]) / TOUCH_FULL_SINK, 0.15, 1.0)
		var touch := "skid_touch" if str(profile.get("touch", "")) == "skid" else "touchdown"
		SoundManager.play(touch, "gear", SoundManager.gain_db(k))
	_was_wow = wow


func _update_engine(delta: float, s: Dictionary) -> void:
	var thr := clampf(float(s["throttle"]), 0.0, 1.0)
	if _spool < 0.0:
		_spool = thr                                  # やり直し直後は、いまのスロットルから(出発の推力)
	else:
		_spool = lerpf(_spool, thr, 1.0 - exp(-delta / float(engine["spool"])))
	var spin := clampf(float(s.get("rotor_spin", 1.0)), 0.0, 1.0)
	var pr: Vector2 = engine["pitch"]
	var dr: Vector2 = engine["db"]
	if _rotor != null:
		# JP: ヘリ: タービンはロータとほぼ一定の回転(ガバナー)。コレクティブで少しだけ変わる。止まりかけは、回転の割合で下げる
		SoundManager.set_loop_active(_engine, spin > 0.02)
		SoundManager.set_loop_active(_rotor, spin > 0.02)
		_engine.pitch_scale = maxf(0.05, lerpf(pr.x, pr.y, _spool) * lerpf(0.4, 1.0, spin))
		_engine.volume_db = lerpf(dr.x, dr.y, _spool) + SoundManager.gain_db(spin)
		_rotor.pitch_scale = maxf(0.05, lerpf(0.3, 1.0, spin))
		_rotor.volume_db = lerpf(-12.0, -3.0, _spool) + SoundManager.gain_db(spin)
	else:
		SoundManager.set_loop_active(_engine, true)
		_engine.pitch_scale = lerpf(pr.x, pr.y, _spool)
		_engine.volume_db = lerpf(dr.x, dr.y, _spool)
	if _ab != null:
		var mil := float(s["mil_throttle"])
		var k := clampf((_spool - mil) / maxf(1.0 - mil, 0.01), 0.0, 1.0)
		SoundManager.set_loop_active(_ab, k > 0.02)
		var ab_db: Vector2 = Profiles.AFTERBURNER["db"]
		_ab.volume_db = lerpf(ab_db.x, ab_db.y, k)


func _update_wind(s: Dictionary) -> void:
	var v := float(s["speed"])
	var drag := 1.0 + 0.5 * float(s["airbrake"]) + 0.3 * (1.0 if s["gear_down"] else 0.0) + 0.2 * float(s["flap"])
	var g := clampf(pow(v / WIND_FULL, 2.0) * drag, 0.0, 1.3)
	SoundManager.set_loop_active(_wind, v > 5.0)
	_wind.volume_db = SoundManager.gain_db(g * 0.6) + (0.0 if s["cockpit"] else 2.0)
	_wind.pitch_scale = 0.7 + 0.6 * clampf(v / 300.0, 0.0, 1.0)


func _update_horn(s: Dictionary) -> void:
	if _horn == null:
		return
	var vs := float(s["stall_speed"])
	var v := float(s["speed"])
	if vs <= 0.0 or bool(s["wow"]):
		_stalling = false
	elif _stalling:
		_stalling = v < vs * STALL_OFF
	else:
		_stalling = v < vs * STALL_ON
	SoundManager.set_loop_active(_horn, _stalling)
	_horn.volume_db = -8.0


## 鳴らしているループの名前(検査用)。
func active_loops() -> PackedStringArray:
	var out := PackedStringArray()
	for p in [_engine, _ab, _rotor, _wind, _horn]:
		if SoundManager.loop_active(p):
			out.append(String(p.name))
	return out
