extends Node
## Sound effects: buses, WAV loading, one-shot voices and loop players (autoload SoundManager).
##
## JP: 効果音の要(2026-12-05。`SPECS/sound.md`)。
## - 音は `sounds/<名前>.wav`(`tools/gen_sfx.py` が作る)。Godot のインポートを通さず、`AudioStreamWAV.load_from_file()` で
##   実行時に読む(このプロジェクトは `.import` を追跡しない)。`user://sounds/<名前>.wav` があれば、そちらを優先(外部の素材への差し替え)。
## - 種類(KINDS)ごとにバスを作り、「効果音」のバス(SFX)へまとめる。F4 のメニューの ON/OFF は、バスのミュート(`UiState.sound_on`・`sound_kinds`)。
## - ループの音は `make_loop()` で作る(グループ `sfx_loop`)。メニューを開いている間(ゲームが止まる)と、P の静止の間は、まとめて一時停止する。
## - 単発の音は `play()`(2D)・`play_at()`(位置つき)。同時に鳴らす数に上限がある(Android の負荷)。足りなければ、いちばん古い音を止めて使う。
## - ファイルが無い・読めないときは、黙って鳴らさない(警告を 1 回だけ)。

## 種類(バス)の id と、メニューの表示名。並びがメニューの並び。
const KINDS := ["engine", "wind", "gun", "msl", "explosion", "ring", "stall", "gear", "crash", "enemy", "ui"]
const KIND_NAMES := {
	"engine": "エンジン", "wind": "風切り", "gun": "ゲームの GUN", "msl": "ゲームの MSL(シーカー・発射)",
	"explosion": "爆発", "ring": "リング通過", "stall": "失速警報", "gear": "脚・接地", "crash": "墜落",
	"enemy": "敵機", "ui": "UI(クリック・拒否)",
}
## 効果音全体をまとめるバス。
const SFX_BUS := "SFX"
const LOOP_GROUP := &"sfx_loop"
## 単発の音の同時発音数(2D・位置つき、それぞれ)。
const VOICES_2D := 8
const VOICES_3D := 6
## 位置つきの音の、聞こえる距離の目安(m)。この距離で約 −20 dB。
const UNIT_SIZE_3D := 120.0
const MAX_DISTANCE_3D := 6000.0
## 位置つきの音の、近くでの上限(dB)。既定の 3 dB だと、大きな爆発・敵機の音量の差が出ない。
const MAX_DB_3D := 12.0
## 一人称のときの、エンジンの音の低域通過の上限(Hz)。
const COCKPIT_CUTOFF_HZ := 2500.0

var _cache := {}                      # 名前 + ループか → AudioStreamWAV(null = 無い)
var _warned := {}
var _voices_2d: Array[AudioStreamPlayer] = []
var _voices_3d: Array[AudioStreamPlayer3D] = []
var _next_2d := 0
var _next_3d := 0
var _loops_paused := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS          # メニュー中・静止中も、一時停止の切り替えとクリック音を扱う
	_make_buses()
	for i in VOICES_2D:
		var p := AudioStreamPlayer.new()
		add_child(p)
		_voices_2d.append(p)
	for i in VOICES_3D:
		var p := AudioStreamPlayer3D.new()
		p.unit_size = UNIT_SIZE_3D
		p.max_distance = MAX_DISTANCE_3D
		p.max_db = MAX_DB_3D
		p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		p.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
		add_child(p)
		_voices_3d.append(p)
	UiState.changed.connect(apply_settings)
	apply_settings()


func _process(_delta: float) -> void:
	var pause := UiState.menu_open or TimeState.hold
	if pause != _loops_paused:
		_loops_paused = pause
		for p in get_tree().get_nodes_in_group(LOOP_GROUP):
			p.stream_paused = pause


## 種類のバスの名前。
static func bus_of(kind: String) -> String:
	return "SFX_" + kind


func _make_buses() -> void:
	if AudioServer.get_bus_index(SFX_BUS) < 0:
		AudioServer.add_bus()
		var i := AudioServer.bus_count - 1
		AudioServer.set_bus_name(i, SFX_BUS)
		AudioServer.set_bus_send(i, "Master")
	for kind in KINDS:
		var name := bus_of(kind)
		if AudioServer.get_bus_index(name) < 0:
			AudioServer.add_bus()
			var i := AudioServer.bus_count - 1
			AudioServer.set_bus_name(i, name)
			AudioServer.set_bus_send(i, SFX_BUS)
	# JP: 一人称(操縦席の中)では、エンジンの音を少しこもらせる(低域通過。`set_cockpit`)
	var eng := AudioServer.get_bus_index(bus_of("engine"))
	if AudioServer.get_bus_effect_count(eng) == 0:
		var lp := AudioEffectLowPassFilter.new()
		lp.cutoff_hz = COCKPIT_CUTOFF_HZ
		AudioServer.add_bus_effect(eng, lp)
		AudioServer.set_bus_effect_enabled(eng, 0, false)


## 一人称(操縦席の中)か。エンジンのバスの低域通過を入れる・切る。
func set_cockpit(inside: bool) -> void:
	var eng := AudioServer.get_bus_index(bus_of("engine"))
	if AudioServer.get_bus_effect_count(eng) > 0 and AudioServer.is_bus_effect_enabled(eng, 0) != inside:
		AudioServer.set_bus_effect_enabled(eng, 0, inside)


## F4 のメニューの ON/OFF を、バスのミュートに反映する。
func apply_settings() -> void:
	AudioServer.set_bus_mute(AudioServer.get_bus_index(SFX_BUS), not UiState.sound_on)
	for kind in KINDS:
		AudioServer.set_bus_mute(AudioServer.get_bus_index(bus_of(kind)), not UiState.sound_kind_on(kind))


## 鳴るか(全体と、その種類の両方が ON)。
func is_audible(kind: String) -> bool:
	return UiState.sound_on and UiState.sound_kind_on(kind)


## 名前の音を読む(キャッシュ)。無ければ null。loop = ループにする(全長を繰り返す)。
func stream(sound_name: String, loop := false) -> AudioStreamWAV:
	var key := sound_name + ("#loop" if loop else "")
	if _cache.has(key):
		return _cache[key]
	var s: AudioStreamWAV = null
	for path in ["user://sounds/%s.wav" % sound_name, "res://sounds/%s.wav" % sound_name]:
		if FileAccess.file_exists(path):
			s = AudioStreamWAV.load_from_file(path, {"compress/mode": 0})
			if s != null:
				break
	# JP: 書き出した版(Android の APK など)は、エディタが取り込んだ版だけが入り、生の WAV は入らない(`--import` で `.import` ができるため)。
	# その場合は、取り込んだリソースを読む。ループの設定を共有のリソースに書かないよう、複製する
	var res_path := "res://sounds/%s.wav" % sound_name
	if s == null and ResourceLoader.exists(res_path):
		var r := ResourceLoader.load(res_path) as AudioStreamWAV
		if r != null:
			s = r.duplicate() as AudioStreamWAV
	if s == null:
		if not _warned.has(sound_name):
			_warned[sound_name] = true
			push_warning("効果音が無い・読めない: %s" % sound_name)
	elif loop:
		s.loop_mode = AudioStreamWAV.LOOP_FORWARD
		s.loop_begin = 0
		s.loop_end = int(round(s.get_length() * s.mix_rate))
	_cache[key] = s
	return s


## 単発の音を鳴らす(2D)。鳴らした AudioStreamPlayer(鳴らさなければ null)。
func play(sound_name: String, kind: String, volume_db := 0.0, pitch := 1.0) -> AudioStreamPlayer:
	if not is_audible(kind):
		return null
	var s := stream(sound_name)
	if s == null:
		return null
	var p := _free_voice_2d()
	p.stream = s
	p.bus = bus_of(kind)
	p.volume_db = volume_db
	p.pitch_scale = pitch
	p.play()
	return p


## 単発の音を、位置 at で鳴らす(距離で小さくなる。聞き手はいまのカメラ)。
func play_at(sound_name: String, kind: String, at: Vector3, volume_db := 0.0, pitch := 1.0) -> AudioStreamPlayer3D:
	if not is_audible(kind):
		return null
	var s := stream(sound_name)
	if s == null:
		return null
	var p := _free_voice_3d()
	p.stream = s
	p.bus = bus_of(kind)
	p.volume_db = volume_db
	p.pitch_scale = pitch
	p.global_position = at
	p.play()
	return p


func _free_voice_2d() -> AudioStreamPlayer:
	for p in _voices_2d:
		if not p.playing:
			return p
	var p := _voices_2d[_next_2d]          # 全部鳴っている: 順に回して、古いものから止めて使う
	_next_2d = (_next_2d + 1) % _voices_2d.size()
	p.stop()
	return p


func _free_voice_3d() -> AudioStreamPlayer3D:
	for p in _voices_3d:
		if not p.playing:
			return p
	var p := _voices_3d[_next_3d]
	_next_3d = (_next_3d + 1) % _voices_3d.size()
	p.stop()
	return p


## ループの音のプレーヤーを作って parent の下に置く(まだ鳴らさない)。音が無ければ、stream が null のプレーヤー(鳴らない)。
## 鳴らす・止めるは、呼んだ側が `play()`・`stop()`(または `set_loop_active`)で。
func make_loop(sound_name: String, kind: String, parent: Node, positional := false) -> Node:
	var p: Node
	if positional:
		var p3 := AudioStreamPlayer3D.new()
		p3.unit_size = UNIT_SIZE_3D
		p3.max_distance = MAX_DISTANCE_3D
		p3.max_db = MAX_DB_3D
		p3.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		p3.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
		p = p3
	else:
		p = AudioStreamPlayer.new()
	p.name = "Loop_" + sound_name
	p.stream = stream(sound_name, true)
	p.bus = bus_of(kind)
	p.add_to_group(LOOP_GROUP)
	parent.add_child(p)
	p.stream_paused = _loops_paused
	return p


## ループのプレーヤーを、鳴らす(active)・止める。すでにその状態なら何もしない。
## JP: 状態はメタ `active` で持つ(一時停止中の `playing` の値に頼らない)。鳴らし始めは、いまの一時停止の状態に合わせる。
func set_loop_active(p: Node, active: bool) -> void:
	if p == null or p.stream == null:
		return
	if active == bool(p.get_meta(&"active", false)):
		return
	p.set_meta(&"active", active)
	if active:
		p.play()
		p.stream_paused = _loops_paused
	else:
		p.stop()


## ループのプレーヤーが鳴らす状態か(一時停止中も true)。
static func loop_active(p: Node) -> bool:
	return p != null and bool(p.get_meta(&"active", false))


## 音量の比(0〜1)を dB に(0 は無音の −80 dB)。
static func gain_db(gain: float) -> float:
	return linear_to_db(gain) if gain > 0.0001 else -80.0
