extends Node3D
## F-16 の飛行の場面のルート。一人称(操縦席)の視点と HUD で、コロニー内を飛ぶ。
##
## JP: 運動方程式 F16Flight と制御則 F16FCS を物理ステップ(1/60 s)で回し、その状態をカメラと HUD に反映する。
## 操縦桿・ペダルはキーなので、押している間だけ目標へ動かし(STICK_RATE)、離すと中立へ戻す(STICK_RETURN)。
## 既定は一人称で、カメラは機体の位置・姿勢そのもの。V で追尾(三人称)に切り替えると、機体の外観(user://models/<名前>/ のモデル。
## 無ければ自作のジェット機)が見え、舵面(水平尾翼・エルロン・ラダー)が操縦に合わせて動く。HUD は Y で表示・非表示(2026-11-20)。
## 場面の起動: `godot4 --path . res://scenes/f16.tscn`(scene_router への組み込みは、後で決める)。

const Flight = preload("res://scripts/f16_flight.gd")
const FCS = preload("res://scripts/f16_fcs.gd")
const Visual = preload("res://scripts/aircraft_visual.gd")
const AircraftSpec = preload("res://scripts/aircraft_spec.gd")
const ReplayRecorder = preload("res://scripts/replay_recorder.gd")
const ReplayFile = preload("res://scripts/replay_file.gd")
const ReplayPlayer = preload("res://scripts/replay_player.gd")
const ReplayCamera = preload("res://scripts/replay_camera.gd")
const ReplayCameraTrack = preload("res://scripts/replay_camera_track.gd")
const ReplayBrowser = preload("res://scripts/replay_browser.gd")
const ReplayTimeline = preload("res://scripts/replay_timeline.gd")
const ReplayWorld = preload("res://scripts/replay_world.gd")
const ReplayDebrief = preload("res://scripts/replay_debrief.gd")
const AirportScript = preload("res://scripts/airport.gd")
const Autoland = preload("res://scripts/f16_autoland.gd")
const HeliAutoland = preload("res://scripts/heli_autoland.gd")
const TouchControlsScript = preload("res://scripts/android/touch_controls.gd")
const ApproachRings = preload("res://scripts/approach_rings.gd")

## 開始の状態: 軸方向の水平飛行の釣り合い(`f16_flight_check` の軸方向。高度 200 m、V=150 m/s)。
const START_ALTITUDE := 200.0
## 脚を出して静止したときの、重心の接地面からの高さ(m)。F-16 の値: 脚の高さ 1.9 m − 静的な沈み 約 0.16 m(`f16_gear.gd`)。機種ごとは `flight.WHEEL_Z - 0.16`(`_ground_start`)。
const GROUND_REST_ALTITUDE := 1.74
const START_SPEED := 150.0
const CHASE_GROUND_MARGIN := 0.3        # 追尾のカメラが、地面の上に保つ高さ(m)
const START_ALPHA := 2.19            # 度
const START_TRIM_DH := -2.03         # 度
const START_THRUST := 8960.0         # N

## 操縦桿・ペダルの動き(1 秒あたり。±1 が全開)。
const STICK_RATE := 2.0
const STICK_RETURN := 4.0
const THROTTLE_RATE := 0.4
## スロットルのレバーを、基準の位置からこれ(軸の値で 0〜2 の範囲)以上動かしたら、レバーを使う。
const LEVER_MOVED := 0.05
## 墜落の理由の表示("CRASH TAIL" など)。詳しい理由は flight.crash_reason・crash_detail。
func _crash_text() -> String:
	match flight.crash_reason:
		"hard_landing":
			return "CRASH HARD LDG"
		"building":
			return "CRASH BLDG"
		"end_wall":
			return "CRASH WALL"
		"ground":
			match flight.crash_detail:
				"tail":
					return "CRASH TAIL"
				"wing_l", "wing_r":
					return "CRASH SKID" if flight.ROTOR_RADIUS > 0.0 else "CRASH WINGTIP"
				"nose":
					return "CRASH NOSE"
				"belly", "cg":
					return "CRASH BELLY"
			return "CRASH GROUND"
	return "CRASH"


## 接地の沈下率の表示(HUD の単位。接地したとき、数秒。ハードランディングで墜落したときも、墜落の間は出す)。
func _update_touchdown_text() -> void:
	_td_time = maxf(_td_time - get_process_delta_time(), 0.0)
	var crash_td: bool = flight.crashed and flight.crash_reason == "hard_landing" and not _td_crash_shown
	var landed: bool = (flight.wow and not _was_wow) or crash_td
	_was_wow = flight.wow
	if crash_td:
		_td_crash_shown = true
	if not landed:
		return
	var sink: float = flight.touchdown_sink
	var limit: float = flight.hard_landing_sink
	if hud.units == 0:
		_td_text = "TD %d FPM (LIMIT %d)" % [roundi(sink * 196.85), roundi(limit * 196.85)]
	else:
		_td_text = "TD %.1f M/S (LIMIT %.1f)" % [sink, limit]
	_td_time = 6.0


## 自動着陸の記録(失敗の原因を、あとから調べるため。`user://autoland_log.txt` に、終わり(完了・解除・墜落)のたびに書く。0.5 秒ごと)。
## 記録の保存先(検査が、利用者の記録を上書きしないよう、差し替える)。
var al_log_path := "user://autoland_log.txt"
var _al_log := PackedStringArray()
var _al_log_t := 0.0
var _al_log_next := 0.0


func _al_log_begin(dev0: Dictionary) -> void:
	_al_log = PackedStringArray()
	_al_log_t = 0.0
	_al_log_next = 0.0
	var d: Dictionary = flight.flight_data()
	_al_log.append("autoland start: approach=%s along=%.0f lateral=%.0f loc=%.2f gs=%.2f speed=%.1f alt=%.0f heading=%.0f flap=%.1f throttle=%.2f gear=%s relaxed(tail,sink)=%s,%s" % [_al_approach["name"], float(dev0["along"]), float(dev0["lateral"]), float(dev0["loc_deg"]), float(dev0["gs_deg"]), flight.vel.length(), float(d["altitude"]), heading_deg(), flight.flap_pos, throttle, flight.gear_down, flight.relaxed_tail, flight.hard_landing_sink > 4.6])


func _al_log_step(dev: Dictionary, d: Dictionary, delta: float) -> void:
	_al_log_t += delta
	if _al_log_t < _al_log_next:
		return
	_al_log_next += 0.5
	_al_log.append("t=%.1f %s along=%.0f lat=%.0f agl=%.1f v=%.1f felt=%.2f alpha=%.1f bank=%.1f vs=%.1f thr=%.2f stick=%.2f/%.2f flap=%.1f wow=%s" % [_al_log_t, _autoland.phase, float(dev["along"]), float(dev["lateral"]), float(d["altitude"]), flight.vel.length(), float(d["felt_g"]), float(d["alpha"]), float(d["roll_deg"]), flight.vel.dot(ColonyPhysics.up_at(flight.pos)), throttle, stick_pitch, stick_roll, flight.flap_pos, flight.wow])


func _al_log_end(text: String) -> void:
	if _al_log.is_empty():
		return
	_al_log.append("end: %s crashed=%s reason=%s detail=%s" % [text, flight.crashed, flight.crash_reason, flight.crash_detail])
	var text_all := "\n".join(_al_log) + "\n"
	var f := FileAccess.open(al_log_path, FileAccess.WRITE)
	if f != null:
		f.store_string(text_all)
	if flight.crashed:                                           # 墜落した回は、次の試行で上書きされないよう、別に残す
		var fc := FileAccess.open(al_log_path.get_basename() + "_crash.txt", FileAccess.WRITE)
		if fc != null:
			fc.store_string(text_all)
	_al_log = PackedStringArray()


## 自動着陸を解除する、ジョイスティックの軸の大きさ(中心付近の小さな値・ノイズでは解除しない)。
const AUTOLAND_STICK_DEADZONE := 0.15
## 自動着陸を始められる条件(これより手前・ずれが大きいと、引き起こしが間に合わず墜落する)。接地点の手前の距離(m)・縦・横の針のずれ(度)。
const AUTOLAND_MIN_ALONG := 2000.0
const AUTOLAND_MAX_GS_DEV := 1.0
const AUTOLAND_MAX_LOC_DEV := 2.5
## 軸方向(36 / 18)の、始められる速さ(m/s。約 214 kt まで)と、コースとの向きの差(度)。`autoland_matrix_check.gd` の範囲と同じ。
## 円周方向(27)の自動着陸は中止(2026-11-26。手動で着陸できたため。`SPECS/airport.md`)。
## (F-16 の値。ほかの機種は、進入速度の比で掛ける: `Autoland.approach_speed`)
const AUTOLAND_MAX_SPEED := 110.0
const AUTOLAND_MAX_HEADING_DEV := 15.0
const MS_TO_KT := 1.943844
## ヘリの自動着陸(`heli_autoland.gd`。2026-12-19): 着陸帯(2 本の滑走路の交差点)から、始められる距離(m)の範囲と、高さの上限(進入角のパスの高さ + これ)。
const HELI_AUTOLAND_MAX_DIST := 5000.0
const HELI_AUTOLAND_MIN_DIST := 300.0
const HELI_AUTOLAND_MAX_ELEV_DEG := 10.0
const HELI_AUTOLAND_MIN_AGL := 10.0
## 見回しの最大の角度(度)と、視線が動く速さ(度/秒)。HAT は -1 / 0 / +1 の 3 値なので、速さで滑らかにつなぐ。
const LOOK_YAW_MAX := 90.0
const LOOK_PITCH_MAX := 90.0
## マウスの見回し(追尾視点のときだけ。2026-11-21 ユーザー指示)。1 ピクセルあたりの角度(度)。屋外のロボット・ビークルと同じ感度(0.003 rad)
const MOUSE_LOOK_DEG := 0.003 * 180.0 / PI
const LOOK_RATE := 400.0
## 墜落してから最初の状態に戻すまでの秒数。
const RESTART_DELAY := 3.0
## 屋外(ロボット・ビークルのいた場所)から乗るときの、出発の絶対高度(ft。HUD の既定の単位。床からの高さ)と、前方の地形の最も高い所の上の余裕(m)、
## 前方で地形を調べる距離(m)と間隔(m)。建物は高さ 72 m が最大なので、絶対高度 2000 ft(610 m)には届かない。
const SPAWN_ALTITUDE_FT := 2000.0
const SPAWN_TERRAIN_CLEARANCE := 100.0
const SPAWN_LOOKAHEAD := 3000.0
const SPAWN_LOOKAHEAD_STEP := 50.0
## 端の壁の手前この距離(m)以内で、壁のほうを向くなら、向きを反対にする(150 m/s で約 20 秒ぶん)。
const SPAWN_END_MARGIN := 3000.0
const FEET := 0.3048
## 進入パスのリングの輪の太さ(m。エアレースのリングと同じ。`game_range.gd`)。
const RING_TUBE := 1.5
## 進入パスのリング(練習用。メニューで出す)の色: 選んでいる進入(明るい)・ほかの進入(薄い)。
const APPROACH_RING_COLOR_SEL := Color(0.3, 1.0, 0.4, 0.9)
const APPROACH_RING_COLOR_OTHER := Color(0.3, 1.0, 0.4, 0.25)
## 被弾の演出: 赤いフラッシュの濃さと消える速さ(1/s)、暗転の秒数。
const FLASH_ALPHA := 0.45
const FLASH_FADE := 1.5
const BLACKOUT_TIME := 0.4
## ガンの砲口の位置(Godot の局所軸。機体の中心から。x = 右、y = 上、z = 後ろ。m。`flight.basis` で世界へ回す。機体軸(x 前・y 右・z 下)ではない)。F-16 の M61A1 は、左側の主翼の付け根の前(機首から約 5 m)。
## 曳光弾は、視点によらずここから出る(2026-12-11 に、三人称だけから変更。リプレイは弾の位置を記録するので、一人称で撮ったものが、追尾で見ると中心から出て見えたため)。モデルごとには合わせない。
## 2026-12-11: 外観モデル k_f16 の、砲口の楕円(胴体 Object_24 の左側)の前端に合わせた(user が Blender で指定)。全長 15.06 m に拡大(約 4.54 倍)・中心を原点にした値。
## 左 0.61 m・中心の下 0.52 m・前 2.63 m。以前は (-0.7, 0.0, -2.5)(近似)。
## 2026-12-11: 機体軸(x 前)と取り違えて (2.63, -0.61, 0.52) にしたら、右の翼の前縁から出た。この値が正しい。「風防のてっぺん」に見えたのは、一人称で撮ったリプレイの弾が中心から出ていたため(軸ではない)。
const GUN_MUZZLE_BODY := Vector3(-0.61, -0.52, -2.63)
## 追尾視点(三人称)のカメラの位置(機体の後方・上。m)。見回し(E X S D)は、機体のまわりを回る。
const CHASE_BACK := 26.0
const CHASE_UP := 5.0
## 空港での補給: 停止とみなす速さ(m/s)。`hud.parked` と同じ。
const RESUPPLY_SPEED := 0.5
# スピードブレーキの板の外観(外観の中心 = 原点。全長 15.06 m。機首 −Z)。F-16 の位置の近似(出典なし。見た目だけ)
const BRAKE_X := 0.83                 # 左右の組の、中心線からの横の距離(m。ノズルを挟む。水平尾翼の付け根の内側のフェアリング)
const BRAKE_Y := -0.80                # 組の中心の高さ(m。フェアリングの中心)
const BRAKE_Z_HINGE := 6.125          # 板の前縁 = 蝶番の位置(m。+Z = 後ろ。後縁は、フェアリングの後端 約 6.7 m のまま、長さを半分にしたぶん蝶番を後ろへ)
const BRAKE_LENGTH := 0.575           # 板の前後の長さ(m。2026-11-28 user 指示で、半分に)
const BRAKE_WIDTH := 0.36             # 板の横幅(m。フェアリングの厚さの内側に収める)
const BRAKE_HINGE_OFFSET := 0.12      # 蝶番の、組の中心からの上下の距離(m)。脚を出した 42° で、板の先がノズルの上端・下端(中心から約 0.5 m)に来る値: 0.575 × sin 42° ≒ 0.385、0.12 + 0.385 ≒ 0.5
const BRAKE_THICKNESS := 0.04         # 板の厚さ(m。薄い板)
const BRAKE_MAX_DEG := 60.0           # 全開の角度(各板。上の板は上へ、下の板は下へ。ワニ口)
## 追尾視点のズーム(マウスのホイール。2026-11-21 ユーザー指示)。1 ノッチで距離が ZOOM_STEP 倍(寄る = 縮む)。1.0(初期の距離)より遠くへは引けない。
## 寄る限界は、機体の外接球(AircraftVisual が控える radius)の外 + 余裕(ZOOM_MARGIN)、造形が粗いモデルは rig.json の chase_min_m 以上。目標値に、ZOOM_FOLLOW 秒の指数で追う。
const ZOOM_STEP := 0.9
const ZOOM_MARGIN := 1.15
const ZOOM_FOLLOW := 0.15
const ZOOM_DEFAULT_RADIUS := 8.5
## 被弾のフラッシュの強さ(1 回のダメージに比例。小さい連続の被弾でも赤くなる)。
const ENEMY_FLASH_MIN := 0.15
## 遊び場(ゲームモードの標的・ゲームの GUN・MSL。`game_range.gd`。2026-12-03 に切り出した)。
## 下の weapons・missile・race などは、遊び場のものを指す(検査と、ほかのスクリプトが読むため)。
const GameRange = preload("res://scripts/game_range.gd")
## 自機の音(エンジン・風切り・失速警報・脚・接地・墜落。`aircraft_sound.gd`。2026-12-05)。
const AircraftSound = preload("res://scripts/aircraft_sound.gd")
var aircraft_sound                     # AircraftSound
var game_range: GameRange
var weapons:
	get: return game_range.weapons
var missile:
	get: return game_range.missile
var race:
	get: return game_range.race
var _race_nodes:
	get: return game_range._race_nodes
var _balloon_nodes:
	get: return game_range._balloon_nodes
var _enemies:
	get: return game_range._enemies
var _tracers:
	get: return game_range._tracers
var _missile_trail:
	get: return game_range._missile_trail
var _missile_body:
	get: return game_range._missile_body
var enemy_model_loaded:
	get: return game_range.enemy_model_loaded

@onready var camera: Camera3D = $Camera
@onready var hud = $HudLayer/HudF16
@onready var hud_layer: CanvasLayer = $HudLayer
@onready var lighting = $Lighting
@onready var props = $ColonyProps
@onready var shell = $ColonyShell

var flight                            # F16Flight
var fcs                               # F16FCS
var _enemy_fcs = null                  # 敵機用の F-16 の FCS(自機が F-16 以外のとき)
var stick_pitch := 0.0                # +1 = 引く(ジョイスティック + キーのランプ)
var stick_roll := 0.0                 # +1 = 右
var pedal := 0.0                      # +1 = 右
var throttle := 0.0
var max_g := 1.0
var look_yaw := 0.0                   # 視線の向き(度)。+ = 左。機体は動かさない(カメラだけ)
var look_pitch := 0.0                 # 視線の仰角(度)。+ = 上
var _mouse_yaw := 0.0                 # マウスで向けた視線(度。yaw + = 左、pitch + = 上)。キー・HAT を使うと 0 に戻り、正面へ戻る
var _mouse_pitch := 0.0
var chase_zoom := 1.0                # 追尾視点のカメラ距離の倍率(1.0 = 初期)
var _zoom_target := 1.0
var _look_keys := false               # キー・HAT で見回している最中か(`_update_look` が更新)
var _crash_time := 0.0
## リプレイの記録(SPECS/replay.md R1)。物理ステップごとに capture し、10 秒ごとにファイルへ自動で追記(自動保存)。状態は読むだけ
var recorder = ReplayRecorder.new()
## 自動保存(SPECS/replay.md)。_auto_path = いま書いているファイル("" = まだ・使わない)。autosave_path_override = 検査・計測用(/dev/null でもよい。空なら既定の名前)
var autosave_path_override := ""
var _auto_path := ""
var _auto_failed := false
var _replay_path := ""                  # いま再生しているファイル("" = メモリ)
var _rec_key := ""                      # 記録中の「機体|ゲームモード」。変わったら、新しいファイルにする(R4。user 指示 2026-12-09)
## R4: 再生中の自機以外(敵機・MSL・弾・爆発・標的・リング)。_replay_range = 記録を描く人形の遊び場(GameRange の puppet)、
## _replay_world = 記録の補間、_replay_rec = いまのフレーム(補間済み)、_replay_texts = HUD のゲームの文字(フレームごと)
var _replay_range: GameRange = null
var _replay_world: ReplayWorld = null
var _replay_rec := PackedFloat32Array()
## 帯(再生中に 8。旧称デブリーフィング)。地面から見た経路(水色)と、慣性系から見た経路(橙)の帯。再生位置の DEBRIEF_SPAN 秒前から、いままで
const DEBRIEF_SPAN := 60.0
const DEBRIEF_STEP := 0.2
const DEBRIEF_WIDTH := 10.0
const DEBRIEF_THICK := 1.5
const DEBRIEF_FLOOR_COLOR := Color(0.35, 0.85, 1.0)
const DEBRIEF_INERTIAL_COLOR := Color(1.0, 0.6, 0.15)
var debrief_on := false
## 8 キーの状態: 0 = 消す、1 = 両方、2 = 地面から見た帯だけ、3 = 慣性系の帯だけ(2026-12-10 user 指示。2 本が機体の近くで重なって見にくいため)。
var debrief_mode := 0
const DEBRIEF_MODE_NAMES := ["消す", "両方", "地面から見た経路だけ", "慣性系の経路だけ"]
var _debrief_meshes: Array[MeshInstance3D] = []     # 帯の本体(0 = 地面、1 = 慣性系)。記録の点を通ったときだけ作り直す
var _debrief_heads: Array[MeshInstance3D] = []      # 先頭の最後の 1 区間と矢じり(同じ並び)。毎フレーム、補間した位置で作り直す(矢じりが跳ばないように)
var _debrief_body_t := -INF                          # 本体の最後の点の絶対時刻
var _debrief_text := ""
var _debrief_label: Label = null
var _debrief_drawn_t := -1.0
var _debrief_drawn_ms := 0                 # 最後に描き直した時刻(ms)。再生中は DEBRIEF_REDRAW_MS ごとに間引く(1 回 数 ms かかる)
const DEBRIEF_REDRAW_MS := 100
## 帯の先頭は、機体の後ろへ離す(機体が矢じりに埋まって見えるため。2026-12-10 user 指示)。矢じりの先が、機体の後端から DEBRIEF_GAP_M 後ろに来る。
const DEBRIEF_ARROW_LEN := 25.0
const DEBRIEF_GAP_M := 10.0
const DEBRIEF_TRAIL_MAX_S := 20.0           # 先頭を、これより前までは遡らない(秒)
const DEBRIEF_REVERSE_LEAD := 1.0            # 逆再生で本体を作り直すとき、いまより手前で止める秒
## リプレイの再生(R2)。再生中は、操縦・物理・武器を止め、記録した状態を機体に当てる(`_replay_physics`)。抜けると、入る前の状態から続ける
var replay_mode := false
var _replay: ReplayPlayer = null
var _replay_saved := {}                  # 入る前の状態(`REPLAY_FLIGHT_VARS` と場面の値)。抜けるときに戻す
var _replay_source := ""                 # 表示用: "メモリ" か、ファイル名
var _replay_ui: CanvasLayer = null
var _replay_panel: Control
var _replay_help: Control
var _replay_label: Label = null
var _legend_chips: Array = []                   # カメラの凡例のチップ(PanelContainer。番号順)
## 見回し(2026-12-10 user 指示): ON の間、マウス・E X S D で、いまのカメラの向きを変える(Free は、機体のまわりを回る)。編集中なら、トラックの見回しに記録する(書き出しにも効く)。
## OFF のときは、トラックに従っている間は、記録した見回しを再生する。2 キーの巡回で Free を選ぶと ON になり、Free から替えると OFF になる。
var _look_on := false
var _look_last_t := -1.0e9                      # 最後に記録した再生の時刻
var _look_dirty := false                        # 記録したが、まだファイルに書いていない
var _look_persist_ms := 0
## 地面に固定したカメラ(2026-12-10 user 指示): 手動で選んだ固定点の番号。飛行カメラ(F5)= 位置を決めるために、どこへでも飛ぶ(再生は止まる)。
var _cam_spot := 0
var _fly_on := false
var _fly_pos := Vector3.ZERO
var _fly_basis := Basis.IDENTITY
var _fly_speed := 100.0                         # m/s(ホイールで変える。Shift で 5 倍)
var _fly_resume := false                        # 飛行カメラに入る前に、再生していたか
var _fly_dyaw := 0.0                            # マウスの動き(度)。次のフレームで当てる
var _fly_dpitch := 0.0
var _tower_hidden := false                   # 固定カメラが管制塔の位置にあるとき、管制塔の建物を隠している
var _legend_shown := -1                         # いま枠を付けているチップの番号
var _replay_bar: Control = null                  # 時間軸(replay_timeline.gd)
var _replay_text_cache := ""
var _hud_hidden_by_replay := false       # 再生中の外観視点(三人称)で、HUD を隠しているか(user 指示 2026-12-06)
## リプレイのカメラワーク(R3)。_cam_kind = 手動の種類(replay_camera.gd)、_cam_zoom = 種類ごとのズーム(追尾は chase_zoom)、
## _cam_track = 作業用のカメラ・トラック(開いたとき、最新のトラックをコピーしたもの。最初に編集したとき、新しいファイルとして保存する)、
## _cam_track_path = その保存先("" = まだ作っていない = いじっていない)、_cam_edit_paused = 編集停止中(F11。トラックに従わず、操作を記録しない)
var _cam_kind := 1
# 標的を見るカメラ(9・0)の、追っている標的(`_tgt_cam_update`。2026-12-12)
var _tgt_id := -1                         # 追っている標的の番号(-1 = 無い)
var _tgt_hold_until := -1.0               # 撃破された標的の爆発が収まるまで待つ、終わりの時刻(再生の時刻。負 = 待っていない)
var _tgt_hold_pos := Vector3.ZERO         # 待つ間に見る、撃破された位置
var _tgt_last_t := 0.0                    # 前回の更新の時刻(シーク・巻き戻しの検出)
var _tgt_result := {}                     # このフレームの標的 {pos, vel}(無ければ空 = 標的が無い → 実効のカメラは Chase)
var _cam_eff_kind := 1                    # いま画面に出している種類(トラックに従っているときは、トラックの種類)
var _cam_zoom := {}
var _cam_track = ReplayCameraTrack.new()
var _cam_track_path := ""
var _cam_save_failed := false             # トラックの保存に失敗した通知を、1 度だけ出す
var _cam_edit_paused := false
var _cam_last_rec_zoom := -1.0            # 手動の見かけのズームが、これと違えば、キーにする(トラックが空の間)
var _browser = null                       # F7 の選択画面(replay_browser.gd)。開いている間だけ
var _browser_mouse_mode := Input.MOUSE_MODE_CAPTURED
var _cam_base_fov := 75.0
var _cam_len_scale := 1.0                 # 機体の全長 / 基準(ReplayCamera.BASE_LEN)
var _replay_last_step := 0.0              # 直近の物理ステップで進んだ再生の時間(s。補間の時刻に使う)
var _replay_cam_label: Label = null
var _rec_badge: Label = null              # 編集停止中の表示(左上。メニューのボタンの右)
var _hud_before_replay := true           # 隠す前の HUD の表示(戻すときに使う。隠している間に Y を押すと反転する)
## 再生中に上書きする F16Flight の変数(入る前に控え、抜けるときに戻す)
const REPLAY_FLIGHT_VARS := ["pos", "vel", "basis", "omega", "thrust", "throttle", "pitch", "roll", "yaw", "pitch_trim_dh", "flap_pos", "airbrake_pos",
	"gear_down", "wow", "crashed", "crash_reason", "crash_detail", "wheel_depth"]
var _applied_mode := 0
var _applied_start := 0               # 適用した「出発」(UiState.start_mode)。変わったら、最初からやり直す
## ILS 風の進入(空港 段階 3。HUD の中の模擬)。全空港の進入の一覧(`TerrainSet.ils_approaches`)・選んでいる進入の番号(-1 = なし)・手動で選んだか(I キー。false = 自動)。
var _ils_all: Array = []
var _ils_sel := -1
var _ils_manual := false
var _approach_root: Node3D                 # 進入パスのリング(練習用)の親
var _approach_nodes: Array = []            # 進入ごとの Array[MeshInstance3D](_ils_all と同じ並び)
var _approach_mats: Array = []             # 進入ごとのマテリアル(共有。色を変える)
var _approach_sel_shown := -2              # 色に反映した、選択中の進入(変わったら、色を付け直す)
var _td_text := ""                         # 直近の接地の表示("TD ...")
var _td_time := 0.0
var _was_wow := false
var _td_crash_shown := false
## ILS 自動着陸のデモ(`f16_autoland.gd`。U キー)。動いていなければ null。動いている間の進入・開始時のレバーの位置・画面に出す短い文(と、残り秒)。
var _autoland = null
var _al_approach := {}
var _heli_pad := {}                       # ヘリの自動着陸の着陸帯(開始のときの空港の交差点。{"angle", "axial"})。動いていなければ空
var _al_lever0 := 0.0
var _al_msg := ""
var _al_msg_time := 0.0
var _al_parked := false               # 自動着陸が完了して停止したあと、操縦入力があるまで、全ブレーキ・スロットル 0 で保つ
var damage := 0.0                     # 被弾のダメージ(%)。挙動は変えない。100 % 以上で暗転して初期位置へ戻る
var _flash: ColorRect
var third_person := false             # 追尾視点(三人称)か。保存しない(起動のたびに一人称)
var _own_visual: Node3D               # 自機の外観(追尾視点のときだけ見える)
var _own_rig                          # AircraftRig(舵面を動かす。モデルに rig.json が無ければ null)
var _rotor_spin := 1.0                  # ヘリのロータの回転の割合(0 = 停止、1 = 全速)。地上でコレクティブ 0 になると、ゆっくり落ちて止まり、上げると上がる
const ROTOR_SPINDOWN_S := 15.0          # 全速から停止までの時間
const ROTOR_SPINUP_S := 4.0             # 停止から全速までの時間
var _own_rotors: Array = []              # ヘリのロータ [{spinner, axis, disc, angle, rps}](諸元の `rotors`)
var _own_prop_blades: Node3D = null      # プロペラの羽根(スロットル 0 のとき)
var _own_prop_disc: Node3D = null        # 外観の半透明の円盤(スロットルが 0 でないとき)
var _own_ground_level := false          # 地上では、外観を水平に見せる(諸元の `ground_visual_level`。外観の車輪と橇が水平な姿勢で作られている尾輪式の機体。物理の姿勢は 3 点姿勢のまま)
var _ground_level_blend := 0.0
var _own_visual_offset := Vector3.ZERO   # 外観の中心を、重心からずらす量(外観の局所。諸元の `visual_offset`)
var _own_gear_bottom := INF           # 外観の脚の最も低い点の高さ(外観の中心から。INF = 脚なし)
var _own_airbrake = null              # 外観のメッシュから切り出したエアブレーキ(AircraftAirbrake。あれば、下の _own_brakes(コードの板)は使わない)
var _own_brakes: Array = []           # スピードブレーキの板(左右 2 枚の蝶番ノード。外観の部品が無いので、コードで足す)
var _own_gear_up: Array = []          # 脚を上げたときだけ見えるノード(rig.json の patches。脚庫のくぼみを埋める板)
var _own_gear: Array = []             # 脚を出したときだけ見えるノード(自作のジェット機は「Gear」、モデルは rig.json の gear)。表示を切り替えるだけ
## いま乗っている機種(`AircraftSpec` の id)。メニューの機体のトグルが読む。
var aircraft_type := "f16"
var _own_visual_name := "\u0001"      # いま作ってある外観のフォルダ名(UiState.aircraft_visual と比べて、変わったら作り直す。最初は必ず作る)
var enemy_model_path := Visual.DEFAULT_MODEL      # 敵機の外観のファイル(無ければ自作のジェット機)。差し替えるときは、ここか user://models/enemy.glb(AircraftVisual)
var _black: ColorRect
var _blackout := 0                    # 0 なし、1 暗くしている、2 明るく戻している
# キー操作のランプ(押している間だけ目標へ動き、離すと中立へ戻る)。ジョイスティックの値と足し合わせて、操縦桿・ペダルにする
var _key_pitch := 0.0
var _key_roll := 0.0
var _key_pedal := 0.0
## スロットルのレバー(ジョイスティックの絶対位置)を使っているか。基準の位置から動かすと true、[ ] を押すと false
var _joy_throttle_active := false
var _joy_pending_rebase := false      # メニューを開いたまま再スタートした: メニューを閉じたあと、レバーの基準を取り直す
var _joy_pending_keep := false        # 同じ。レバーを使っていた(取り直したあとも、レバーを使う)
var _joy_throttle_base := 0.0         # 基準のレバー位置(場面に入ったとき、キーで動かしたとき)。ここから動いたら、レバーを使う
# 描画の補間用: 直前と現在の物理ステップの位置・姿勢。物理は 1/60 s 固定で、描画の周期とは合わないので、間を補う
var _prev_pos := Vector3.ZERO
var _prev_quat := Quaternion.IDENTITY


func _enter_tree() -> void:
	GravityState.set_source(GravityState.Source.COLONY)


func _exit_tree() -> void:
	_replay_clock_release()                         # 再生中のまま場面を出ても、時刻を戻す(TimeState は場面より長く生きる)
	if TimeState.driven_phase_jump.is_connected(_replay_clock_jump):
		TimeState.driven_phase_jump.disconnect(_replay_clock_jump)
	_autosave_close(true)
	GravityState.set_source(GravityState.Source.FIXED)


func _ready() -> void:
	if OS.has_feature("android"):
		_android_view_setup()
	TimeState.driven_phase_jump.connect(_replay_clock_jump)
	hud.vertical_fov_deg = camera.fov   # HUD の画角は、カメラの視野角(縦)と同じでないと、FPM とピッチスケールが景色からずれる
	_applied_mode = UiState.game_mode
	_applied_start = UiState.start_mode
	UiState.changed.connect(_on_ui_changed)
	_build_overlay()
	game_range = GameRange.new()
	game_range.name = "GameRange"
	game_range.hud = hud
	game_range.camera = camera
	game_range.terrain = shell.terrain if shell != null else null
	game_range.colliders = props.colliders
	game_range.enemy_model_path = enemy_model_path
	game_range.enemy_fcs_provider = _enemy_fcs_for_range
	game_range.on_player_hit = take_damage
	add_child(game_range)
	game_range.record_events = recorder.enabled          # 爆発を記録待ちに積む(R4。リプレイ機能の ON / OFF は _autosave_sync が合わせる)
	aircraft_sound = AircraftSound.new()
	aircraft_sound.name = "AircraftSound"
	add_child(aircraft_sound)
	reset_to_start()
	lighting.follow(camera)
	if SceneRouter.open_replay_browser_on_enter:              # 他の場面の F7 から来た: 場面の移動(暗転)が終わってから、選択画面を開く
		SceneRouter.open_replay_browser_on_enter = false
		SceneRouter.travelled.connect(func(_path: String) -> void: replay_browser_toggle(), CONNECT_ONE_SHOT)


## マウスのホイールか(クリックと違い、マウスを捕まえ直さない)。
func _is_wheel(event: InputEventMouseButton) -> bool:
	return event.button_index == MOUSE_BUTTON_WHEEL_UP or event.button_index == MOUSE_BUTTON_WHEEL_DOWN


## ホイールのイベントの、ノッチ数(タッチパッドなど、細かく刻むものは、1 未満の factor を送る)。
func _wheel_notches(event: InputEvent) -> float:
	if event is InputEventMouseButton and event.factor > 0.0:
		return event.factor
	return 1.0


## 追尾視点を寄る(notches > 0)・引く(< 0)。目標値だけ動かす(chase_zoom が追う)。範囲は _zoom_min() 〜 1.0。
func apply_zoom(notches: float) -> void:
	_zoom_target = clampf(_zoom_target * pow(ZOOM_STEP, notches), _zoom_min(), 1.0)


## 寄れる限界の倍率。カメラの距離(初期は sqrt(CHASE_UP² + CHASE_BACK²))が、外接球の外(半径 × ZOOM_MARGIN + near)になる値。
## rig.json の chase_min_m があれば、それをそのまま限界にする(造形が粗いモデルは大きく、外接球が余裕すぎるモデルは小さく)。
func zoom_min_distance() -> float:
	var radius := ZOOM_DEFAULT_RADIUS
	if _own_visual != null:
		if _own_visual.has_meta(&"chase_min_m"):
			return float(_own_visual.get_meta(&"chase_min_m"))          # rig.json の指定が、そのまま限界(大きくも小さくもできる。ユーザーが決める)
		radius = float(_own_visual.get_meta(&"radius", ZOOM_DEFAULT_RADIUS))
	return radius * ZOOM_MARGIN + camera.near


func _zoom_min() -> float:
	return clampf(zoom_min_distance() / Vector2(CHASE_UP, CHASE_BACK).length(), 0.05, 1.0)


## 倍率を、目標へ寄せる(描画フレームごと)。
func _update_zoom(delta: float) -> void:
	_zoom_target = clampf(_zoom_target, _zoom_min(), 1.0)                # 機体を替えて、限界が変わったとき
	if absf(chase_zoom - _zoom_target) < 0.0005:
		chase_zoom = _zoom_target
	else:
		chase_zoom = lerpf(chase_zoom, _zoom_target, 1.0 - exp(-delta / ZOOM_FOLLOW))


## マウスの動き(ピクセル)を、視線の目標に足す(追尾視点のとき。`_unhandled_input` から。検査も直接呼ぶ)。
## 左右は角度の制限なし(ビークルのマウスの見回しと同じ。回り続けられる。ユーザー指示 2026-11-21。値は ±180° に巻く)。上下は ±90°(真上・真下)まで。
## 向きは、遅れずに直接そろえる(キー・HAT のように LOOK_RATE で近づけると、巻いたときに逆回りする)。
func apply_mouse_look(relative: Vector2) -> void:
	if _look_keys:
		return                                   # キー・HAT で見回している間は、マウスを受けない(ガタつかない)
	_mouse_yaw = wrapf(look_yaw - relative.x * MOUSE_LOOK_DEG, -180.0, 180.0)       # いまの向きから足す(正面へ戻る途中でも、跳ばない)
	_mouse_pitch = clampf(look_pitch - relative.y * MOUSE_LOOK_DEG, -LOOK_PITCH_MAX, LOOK_PITCH_MAX)
	look_yaw = _mouse_yaw
	look_pitch = _mouse_pitch


## タッチ操作(Android)の見回し: 画面の中央(HUD のあたり)をなぞった指の動き(px)。追尾視点のときだけ効く。
## JP: Android では、タッチから作られるマウスの動き(DEVICE_ID_EMULATION)では見回さない。スティック・スロットルを
## 操作した指でも見回してしまうため(user 報告 2026-12-03)。範囲は touch_controls.gd の _look_rect。
func apply_touch_look(relative: Vector2) -> void:
	if third_person and UiState.accepts_input():
		apply_mouse_look(relative)


## タッチ操作(Android)のピンチ: ratio = 指の間の距離の比(今 / 前)。広がる(> 1)と寄る。追尾視点のときだけ効く。
func apply_touch_zoom(ratio: float) -> void:
	if third_person and UiState.accepts_input() and ratio > 0.0:
		_zoom_target = clampf(_zoom_target / ratio, _zoom_min(), 1.0)


## Esc でマウスを解放し、クリックで取り直す(メニューのボタンを押すため)。メニューが開いている間は取り直さない。
## JP: 部屋・屋外では、これをプレイヤー・ビークルのコントローラが持つ。飛行の場面には無いので、ここで受ける。
func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and event.device == InputEvent.DEVICE_ID_EMULATION and OS.has_feature("android"):
		return                                   # タッチから作られたマウスの動き(Android)。見回しは apply_touch_look で受ける
	if event is InputEventMouseMotion and replay_mode and _fly_on and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and UiState.accepts_input():
		_fly_dyaw -= event.screen_relative.x * MOUSE_LOOK_DEG                          # 飛行カメラ: マウスで向きを変える
		_fly_dpitch -= event.screen_relative.y * MOUSE_LOOK_DEG
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and (third_person or (replay_mode and _look_on)) and UiState.accepts_input():
		# JP: 追尾視点のとき(再生中は、見回しが ON のとき)、マウスで機体のまわりを見回す(右へ動かすと右、上へ動かすと上)。キー・HAT が優先で、離すと正面へ戻る(マウスの向きも)
		apply_mouse_look(event.screen_relative)
		return
	if not UiState.accepts_input():
		return
	if (third_person or replay_mode) and event.is_action_pressed(&"zoom_in"):
		_zoom_input(_wheel_notches(event))
		return
	if (third_person or replay_mode) and event.is_action_pressed(&"zoom_out"):
		_zoom_input(-_wheel_notches(event))
		return
	if event.is_action_pressed(&"replay_toggle"):
		replay_toggle()
		return
	if event.is_action_pressed(&"replay_load"):
		replay_browser_toggle()
		return
	if replay_mode:
		# JP: 再生中は、操縦・脚・武器などの操作を受けない。再生の操作と、視点(V・C・Y・ホイール・マウス)だけ
		if _replay_input(event):
			return
		if not (event.is_action_pressed(&"toggle_view") or event.is_action_pressed(&"center_view") or event.is_action_pressed(&"toggle_hud")
				or event.is_action_pressed(&"menu_escape") or (event is InputEventMouseButton and event.pressed and not _is_wheel(event))):
			return
	if event.is_action_pressed(&"toggle_view"):
		toggle_third_person()
		if replay_mode and _replay != null and not _cam_following():
			_cam_kind = ReplayCamera.CHASE if third_person else ReplayCamera.COCKPIT      # 手動の種類を、V の結果に合わせる(トラックが空か編集停止中)
	elif event.is_action_pressed(&"center_view"):
		# JP: 見回し(マウス・タッチ)を正面へ戻す(C。Android の CENTER ボタン。user 指示 2026-12-03)。_update_look が LOOK_RATE で戻す
		_mouse_yaw = 0.0
		_mouse_pitch = 0.0
	elif event.is_action_pressed(&"toggle_hud"):
		if _hud_hidden_by_replay:
			_hud_before_replay = not _hud_before_replay          # 再生の外観視点で隠している間の Y は、戻したときの状態を変える
		else:
			hud_layer.visible = not hud_layer.visible
	elif event.is_action_pressed(&"gear_toggle"):
		if not flight.gear_fixed and not (flight.gear_down and flight.wow):           # 接地中は、脚を上げられない(実機の WOW スイッチ。上げると、腹が地面に触れて墜落する)
			flight.gear_down = not flight.gear_down         # 脚の上げ下げ(即時。アニメーションは無い)。外観・抗力・フラップが変わる
	elif event.is_action_pressed(&"ils_select"):
		if _autoland == null:                              # 自動着陸の間は、進入の選択を変えない(針と食い違うため)
			_ils_cycle()
	elif event.is_action_pressed(&"autoland"):
		_toggle_autoland()
	elif event.is_action_pressed(&"flaps_toggle"):
		flight.alt_flaps = not flight.alt_flaps            # フラップの手動の切り替え(実機の ALT FLAPS)
	elif event.is_action_pressed(&"target_next"):
		weapons.select_next(flight.pos)
	elif event.is_action_pressed(&"msl_select"):
		game_range.toggle_msl_kind()
	elif event.is_action_pressed(&"menu_escape"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event is InputEventMouseButton and event.pressed and not _is_wheel(event):
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


## F-16 から屋外へ出る(メニューの機体選択・Alt+1〜3)。初期位置へ戻さず、F-16 のいた位置(機首の向き)に、ビークル(as_robot なら、ロボット)で出る。
func leave_to_outdoor(as_robot: bool) -> void:
	if SceneRouter.busy:
		return
	replay_stop()                                  # 再生中は、入る前の位置へ戻してから出る(再生している位置に出ない)
	var forward: Vector3 = flight.to_world(Vector3.RIGHT, flight.basis)
	if as_robot:
		SceneRouter.go_outdoor_robot_at(flight.pos, forward)
	else:
		SceneRouter.go_outdoor_at(flight.pos, forward)


## 開発用の開始位置を使うか。検査は、false にして(add_child の前に)、利用者の dev.cfg に左右されないようにする。
var use_dev_cfg := true
const DEV_CFG := "user://dev.cfg"
var dev_cfg_path := DEV_CFG          # 検査が、利用者の dev.cfg を触らないよう、別の場所に差し替える


## 開始の位置・速度。既定は、足元(角度 0)・軸方向 0・高度 START_ALTITUDE・START_SPEED・+x 向き。
## JP: 開発用に、`user://dev.cfg` の [f16_start] で変えられる(個人の設定で、リポジトリに入れない):
##   angle_deg(角度。足元が 0、スピンワードが正)、axial_m(軸方向 m)、altitude_m(床からの高度 m)、speed_ms、heading(1 = +x 向き、-1 = -x 向き)。
## 地形の上空から始めて確かめるために使う(地形の陸は、セクタ 2 = 角度 120°)。
## エアレースのときは、位置・高度・向きをコースの出発が決める(dev.cfg・屋外から乗った位置より優先。速さは dev.cfg の speed_ms が残る)。
func _start_state() -> Dictionary:
	var start := {"angle": 0.0, "axial": 0.0, "altitude": START_ALTITUDE, "speed": flight.START_SPEED, "heading": 1.0}
	var cfg := ConfigFile.new()
	if use_dev_cfg and cfg.load(dev_cfg_path) == OK:
		start["angle"] = float(cfg.get_value("f16_start", "angle_deg", start["angle"]))
		start["axial"] = clampf(float(cfg.get_value("f16_start", "axial_m", start["axial"])), -14000.0, 14000.0)
		start["altitude"] = clampf(float(cfg.get_value("f16_start", "altitude_m", start["altitude"])), 1.0, ColonyPhysics.RADIUS - 100.0)
		start["speed"] = clampf(float(cfg.get_value("f16_start", "speed_ms", start["speed"])), 20.0, 600.0)
		start["heading"] = 1.0 if float(cfg.get_value("f16_start", "heading", start["heading"])) >= 0.0 else -1.0     # JP: 0 などは +x 向き(向きが零ベクトルになるのを防ぐ)
	# 屋外(ロボット・ビークルのいた場所)から乗ったときは、その場所の上空から(開発用の設定より優先)。高度は、絶対高度 2000 ft。
	# ただし、前方 3 km の地形の最も高い所の 100 m 上より低ければ、その高さにする(山へ突っ込まない)。
	var from_outdoor: Dictionary = SceneRouter.f16_start
	# エアレースのときは、コースの最初のリングの手前から(屋外から乗ったときの位置より優先)
	if race != null and not race.start.is_empty():
		var rs: Dictionary = race.start
		start["angle"] = rs["angle"]
		start["axial"] = rs["axial"]
		start["altitude"] = rs["altitude"]
		start["heading"] = rs["heading"]
		return _type_air_start_speed(start)
	var ground_start := _ground_start()                      # 滑走路からの出発(メニューの「出発」。空港のある陸のとき)。屋外から乗った位置より優先
	if not ground_start.is_empty():
		return ground_start
	var final_start := _final_start()                        # 最終進入からの出発(メニューの「出発」の 36F / 18F / 27F)。同上
	if not final_start.is_empty():
		return final_start
	if not from_outdoor.is_empty():
		start["angle"] = float(from_outdoor["angle_deg"])
		start["axial"] = clampf(float(from_outdoor["axial_m"]), -14000.0, 14000.0)
		start["heading"] = 1.0 if float(from_outdoor["heading"]) >= 0.0 else -1.0
		# 端の壁(軸方向 ±15000 m)の手前 SPAWN_END_MARGIN(m)以内で、壁のほうを向くなら、反対向きにする(150 m/s で数秒で壁に当たるため)
		if float(start["axial"]) * float(start["heading"]) > ColonyPhysics.LENGTH * 0.5 - SPAWN_END_MARGIN:
			start["heading"] = -float(start["heading"])
		start["speed"] = flight.START_SPEED                         # 速度は、dev.cfg の [f16_start] でなく、既定(屋外の位置が優先)
		start["altitude"] = spawn_altitude(start["angle"], start["axial"], start["heading"])
	return _type_air_start_speed(start)


## 空中の出発を、F-16 以外は機種に合わせる(user 指示 2026-12-03)。F-16 は、そのまま(既定・dev.cfg の速さ・START_ALPHA など)。
## JP: ヘリは、諸元の速さ(ホバー = 0)。dev.cfg の速さ(F-16 向けの 150 m/s など)は、ヘリの最高速度を超え、減速し続けるだけだった(user 報告)。
## そのほか(F-4EJ・零戦・SPAD XIII・ヘリ)は、印(`air_trim`)を付け、速さ・姿勢・推力は `_apply_air_trim` が、出発の地点の水平飛行の釣り合い(ヘリはホバー)で決める。
func _type_air_start_speed(start: Dictionary) -> Dictionary:
	if aircraft_type == AircraftSpec.DEFAULT_NAME:
		return start
	if flight.ROTOR_RADIUS > 0.0:
		start["speed"] = flight.START_SPEED
	start["air_trim"] = true
	return start


## 空中の出発(F-16 以外): その地点で、水平飛行で巡航できる最低限の速さ・ピッチ角で始める(フラップ無し。user 指示 2026-12-03)。
## JP: 速さは、1 G の失速速度(諸元の stall_cl_max)の AIR_TRIM_MARGIN 倍(釣り合いの迎角が、失速の手前に残る)。最大推力で足りなければ、5% ずつ上げる。
## その速さで、迎角(= ピッチ角。経路は水平)・推力・水平尾翼のトリムを、力の釣り合い(揚力 = 見かけの重力、推力 = 抗力)とモーメント 0 で解く。
## 見かけの重力は、遠心力 + コリオリ(`acceleration_at`。軸方向の向きならコリオリは 0)。脚は上げ、フラップは 0。
const AIR_TRIM_MARGIN := 1.2
## 解いた釣り合いのキャッシュ(キー: 機種・出発の地点と向き。値: v・alpha・dh・t)。再スタート(墜落・メニューの出発など)のたびに解き直さない(PC で約 8 ms。Android はもっと重い。user 指摘 2026-12-03)。
## JP: static なので、機種の切り替えで場面を作り直しても、ふつうは残る(キーに機種を含めるので、混ざらない。屋外を経てスクリプトが解放されると空に戻るが、1 回解き直すだけ)。
## 実行中に諸元(data/aircraft/*.json)を書き換えても、古い解が残る(開発時だけの注意。再起動で直る)。
static var _air_trim_cache := {}

func _apply_air_trim(fwd: Vector3, right: Vector3, up: Vector3, key: String) -> void:
	var p: Vector3 = flight.pos
	flight.gear_down = flight.gear_fixed
	flight.flap_pos = 0.0
	flight.pitch = 0.0
	flight.roll = 0.0
	flight.yaw = 0.0
	var rho: float = flight.air_density(p)
	var g: float = -ColonyPhysics.acceleration_at(p, fwd * 50.0).dot(up)
	if rho <= 0.0 or g <= 0.0:
		return
	var level := Basis(right, up, -fwd)
	if flight.ROTOR_RADIUS > 0.0:                                 # ヘリ: その場でホバー(推力 = その地点の重さ。諸元の start_thrust は床の重さで、高い所では上昇し続けた)。軽いので、キャッシュしない
		flight.vel = Vector3.ZERO
		flight.basis = level
		flight.thrust = flight.MASS * g
		throttle = _throttle_for_thrust(flight.thrust)
		flight.throttle = throttle
		return
	var sol: Dictionary = _air_trim_cache.get(key, {})
	if sol.is_empty():
		sol = _solve_air_trim(fwd, right, up, p, g, rho)
		_air_trim_cache[key] = sol
	flight.vel = fwd * float(sol["v"])
	flight.basis = Basis(right, deg_to_rad(float(sol["alpha"]))) * level
	flight.pitch_trim_dh = float(sol["dh"])
	flight.thrust = float(sol["t"])
	throttle = _throttle_for_thrust(flight.thrust)               # vel を入れた後に(プロペラ機の推力は、速さで変わる)
	flight.throttle = throttle


## 固定翼機の水平飛行の釣り合いを解く(`_apply_air_trim` が使う)。戻り値: {v(m/s)・alpha(度)・dh(度)・t(N)}。flight の状態を書き換えるので、呼んだ側が最後に入れ直す。
func _solve_air_trim(fwd: Vector3, right: Vector3, up: Vector3, p: Vector3, g: float, rho: float) -> Dictionary:
	var v := AIR_TRIM_MARGIN * sqrt(2.0 * flight.MASS * g / (rho * flight.WING_AREA * flight.STALL_CL_MAX))
	var level := Basis(right, up, -fwd)
	var alpha := 0.0
	var t := 0.0
	var dh := 0.0
	for attempt in 20:                                            # 推力が足りなければ、速さを 5% ずつ上げる(最後の試行は、上げずに、その速さの解を使う)
		if attempt > 0:
			v *= 1.05
		var vel := fwd * v
		flight.vel = vel
		flight.throttle = 1.0
		var t_max: float = flight.thrust_target(p)
		t = 0.0
		for it in 4:                                              # 回数は控えめに(1 回の評価で `_solve_trim_dh` が 24 回、空力を引く)
			var lo := -5.0
			var hi := 30.0
			for k in 20:
				alpha = 0.5 * (lo + hi)
				var net := _air_trim_net(p, vel, level, right, alpha, t)
				if net.dot(up) < 0.0:
					lo = alpha
				else:
					hi = alpha
			dh = flight.pitch_trim_dh
			var along := _air_trim_net(p, vel, level, right, alpha, t).dot(fwd)
			t = maxf(t - flight.MASS * along / cos(deg_to_rad(alpha)), 0.0)
		if t <= t_max:
			break
		t = minf(t, t_max)
	return {"v": v, "alpha": alpha, "dh": dh, "t": t}


## 迎角 alpha・推力 t(水平尾翼は、その迎角の釣り合い)のときの、見かけの加速度(m/s²。空力 + 推力 + 見かけの重力)。`_apply_air_trim` が使う。
func _air_trim_net(p: Vector3, vel: Vector3, level: Basis, right: Vector3, alpha: float, t: float) -> Vector3:
	var b := Basis(right, deg_to_rad(alpha)) * level
	flight.pitch_trim_dh = fcs._solve_trim_dh(flight, alpha, false)
	flight.thrust = t
	var info: Dictionary = flight.evaluate(p, vel, b, Vector3.ZERO)
	return flight.to_world(info["force"], b) / flight.MASS + ColonyPhysics.acceleration_at(p, vel)


## 滑走路からの出発(空港 段階 3): メニューの「出発」が滑走路 36 / 18 / 27 / 09 で、その番号の滑走路がある(空港を置いた陸が読まれている)とき。
## 脚を出し、スロットル 0、静止して、進入側の端から 80 m 内側に置く。無ければ、空の辞書(空中の出発)。
func _ground_start() -> Dictionary:
	var mode: int = UiState.start_mode
	var terrain = shell.terrain if shell != null else null
	if mode <= 0 or terrain == null:
		return {}
	var rwy: String = UiState.START_NAMES[mode]
	if rwy.ends_with("F"):                                  # 最終進入は `_final_start`
		return {}
	# 空港が複数あるときは、屋外から乗った位置(あれば)に最も近い空港。無ければ、セクタの小さい順で最初
	var from_outdoor: Dictionary = SceneRouter.f16_start
	var best := {}
	var best_d := INF
	for a in terrain.airports():
		var w: Dictionary = a.start_world(rwy)
		if w.is_empty():
			continue
		var d := 0.0
		if not from_outdoor.is_empty():
			var da: float = deg_to_rad(wrapf(float(w["angle"]) - float(from_outdoor["angle_deg"]), -180.0, 180.0)) * ColonyPhysics.RADIUS
			d = Vector2(da, float(w["axial"]) - float(from_outdoor["axial_m"])).length()
		if best.is_empty() or d < best_d:
			best_d = d
			best = {"angle": w["angle"], "axial": w["axial"], "altitude": flight.ground_rest_height() + float(terrain.surface_info(w["angle"], w["axial"])["lift"]),
				"speed": 0.0, "heading": 1.0, "fwd": w["dir"], "ground": true}
	return best


## 最終進入からの出発の、接地点の手前の距離(m)と速さ(m/s): 軸方向(36 / 18)は 5 km・80 m/s(自動着陸の進入速度)、円周方向(27)は 3 km・55 m/s(体感の重力が小さい向きの、釣り合いの速さ。手動の練習用)。
const FINAL_START_ALONG_AXIAL := 5000.0
const FINAL_START_ALONG_CIRC := 3000.0
const FINAL_START_SPEED_AXIAL := 80.0
const FINAL_START_SPEED_CIRC := 55.0
const FINAL_START_THROTTLE := 0.25
## ヘリの最終進入からの出発(2026-12-19 user 指示。U で自動着陸を、すぐ体験できる): 交差点の手前の距離(m)・そこの仰角(度。ヘリの進入角 9° より低い = パスの下から、パスへ乗る)・速さ(m/s)
const HELI_FINAL_DIST := 1500.0
const HELI_FINAL_ELEV_DEG := 7.0
const HELI_FINAL_SPEED := 25.0
## Android では、接地中の THR 0% で自動のホイールブレーキ(`_auto_wheel_brake`)
static var AUTO_WHEEL_BRAKE := OS.has_feature("android")


## 最終進入からの出発の速さ(m/s): その機種の自動着陸の進入速度(`Autoland.approach_speed`。F-16 は 80)。円周方向(27)は、その 55/80(手動の練習用)。
func _final_start_speed(circ: bool) -> float:
	var v_app: float = Autoland.approach_speed(flight, aircraft_type == AircraftSpec.DEFAULT_NAME)
	return v_app * (FINAL_START_SPEED_CIRC / FINAL_START_SPEED_AXIAL if circ else 1.0)


## 最終進入からの出発(メニューの「出発」が 36F / 18F / 27F で、その進入がある(空港を置いた陸が読まれている)とき)。
## 進入パス(3°)の上・コースの上・接地点の手前から、脚・フラップを出し、進入速度で、進む向きへ。無ければ、空の辞書。空港が複数あるときは、屋外から乗った位置に最も近い空港。
func _final_start() -> Dictionary:
	var heli: bool = flight != null and flight.ROTOR_RADIUS > 0.0   # ヘリは、固定翼の最終進入(速い・フラップ・脚)でなく、2 本の滑走路の交差点への、ヘリの進入(`HeliAutoland`)の手前から始める
	var mode: int = UiState.start_mode
	var terrain = shell.terrain if shell != null else null
	if mode <= 0 or terrain == null:
		return {}
	var name: String = UiState.START_NAMES[mode]
	if not name.ends_with("F"):
		return {}
	name = name.trim_suffix("F")
	var from_outdoor: Dictionary = SceneRouter.f16_start
	if heli:
		return _heli_final_start(name, terrain, from_outdoor)
	var best := {}
	var best_d := INF
	for ap in terrain.ils_approaches():
		if ap["name"] != name:
			continue
		var circ: bool = ap["kind"] == "circ"
		var along: float = FINAL_START_ALONG_CIRC if circ else FINAL_START_ALONG_AXIAL
		var p: Vector3 = ApproachRings.point_at(ColonyPhysics, ap, along, ApproachRings.glide_height(along))
		var d := 0.0
		if not from_outdoor.is_empty():
			var da: float = deg_to_rad(wrapf(ColonyPhysics.angle_deg_at(p) - float(from_outdoor["angle_deg"]), -180.0, 180.0)) * ColonyPhysics.RADIUS
			d = Vector2(da, p.x - float(from_outdoor["axial_m"])).length()
		if best.is_empty() or d < best_d:
			best_d = d
			var dir: Vector2 = ap["dir"]
			var fwd: Vector3 = Vector3(dir.x, 0.0, 0.0) if dir.x != 0.0 else (ColonyPhysics.spinward_at(p) as Vector3).normalized() * dir.y
			best = {"angle": ColonyPhysics.angle_deg_at(p), "axial": p.x, "altitude": ColonyPhysics.altitude_at(p), "speed": _final_start_speed(circ),
				"heading": signf(dir.x) if dir.x != 0.0 else 1.0, "fwd": fwd, "final": true}

	return best


## ヘリの最終進入からの出発: 進入 name(36 など)の向きで、2 本の滑走路の交差点の手前 HELI_FINAL_DIST(m)・仰角 HELI_FINAL_ELEV_DEG の高さから、交差点へ向かう(U でヘリの自動着陸 = `HeliAutoland`)。
## 空港が複数あるときは、屋外から乗った位置(あれば)に最も近い空港。
func _heli_final_start(name: String, terrain, from_outdoor: Dictionary) -> Dictionary:
	var best := {}
	var best_d := INF
	for a in terrain.airports():
		for ap in a.ils_approaches():
			if ap["name"] != name:
				continue
			var cr: Dictionary = a.crossing()
			var dir: Vector2 = ap["dir"]
			var pc: Vector3 = ColonyPhysics.surface_position(float(cr["angle"]), float(cr["axial"]), 1.0)
			var fwd: Vector3 = Vector3(dir.x, 0.0, 0.0) if dir.x != 0.0 else (ColonyPhysics.spinward_at(pc) as Vector3).normalized() * dir.y
			var p: Vector3 = pc - fwd * HELI_FINAL_DIST                        # 交差点から、進入の向きの手前(円周方向(27)は接線の 1.5 km なので、床に沿った距離は約 1.4 km)
			var angle: float = ColonyPhysics.angle_deg_at(p)
			var axial: float = p.x
			var d := 0.0
			if not from_outdoor.is_empty():
				var da: float = deg_to_rad(wrapf(angle - float(from_outdoor["angle_deg"]), -180.0, 180.0)) * ColonyPhysics.RADIUS
				d = Vector2(da, axial - float(from_outdoor["axial_m"])).length()
			if not best.is_empty() and d >= best_d:
				continue
			best_d = d
			best = {"angle": angle, "axial": axial, "altitude": HELI_FINAL_DIST * tan(deg_to_rad(HELI_FINAL_ELEV_DEG)), "speed": HELI_FINAL_SPEED,
				"heading": signf(dir.x) if dir.x != 0.0 else 1.0, "fwd": fwd, "final": true, "heli_final": true, "air_trim": true}
	return best


## 射撃練習のバルーンの並べ方に渡す出発の情報。滑走路からの出発(高度 1.7 m・円周方向の向き)だと、滑走路の上の低空や後ろに並ぶので、高度 300 m・軸方向の向きにする。
func _range_start(start: Dictionary) -> Dictionary:
	if not start.get("ground", false) and not start.get("final", false):
		return start
	var out := start.duplicate()
	out["altitude"] = 300.0
	var fwd: Vector3 = start["fwd"]
	out["heading"] = -1.0 if fwd.x < -0.5 else 1.0
	return out


## 出発の高度(m。床から)。絶対高度 2000 ft(609.6 m)。前方(heading の側)3 km の地形の最も高い所の SPAWN_TERRAIN_CLEARANCE 上より低ければ、その高さ。
func spawn_altitude(angle: float, axial: float, heading: float) -> float:
	var altitude := SPAWN_ALTITUDE_FT * FEET
	var terrain = shell.terrain if shell != null else null
	if terrain != null:
		var peak := 0.0
		var steps := int(SPAWN_LOOKAHEAD / SPAWN_LOOKAHEAD_STEP)
		for k in steps + 1:
			var ax := clampf(axial + signf(heading) * SPAWN_LOOKAHEAD_STEP * float(k), -14999.0, 14999.0)
			peak = maxf(peak, terrain.surface_altitude(angle, ax))
		altitude = maxf(altitude, peak + SPAWN_TERRAIN_CLEARANCE)
	return clampf(altitude, 1.0, ColonyPhysics.RADIUS - 100.0)


## 開始の状態に戻す(メニューの「初期位置に戻す」からも呼ばれる)。
func reset_to_start() -> void:
	if replay_mode:
		replay_stop(false)                         # 再スタートする(機体の選択・出発の変更など)ので、入る前の状態へは戻さない
	_split_recording_if_changed()
	recorder.mark_cut()                      # 位置が飛ぶので、次のフレームは不連続(補間しない)
	# JP: タッチ操作(Android)のトグル(A-BRK)は、再スタート(場面に入った時・墜落・出発の選択など)で OFF に戻す(user 指示 2026-12-03)。PC では group が空で何もしない
	get_tree().call_group(&"touch_controls", &"release_toggles")
	if _autoland != null:
		_al_log_end("RESET(最初からやり直し)")
	_autoland = null
	_al_parked = false
	_al_msg_time = 0.0
	game_range.setup_race(_start_sector())
	aircraft_type = SceneRouter.aircraft_type
	game_range.set_weapons_load(UiState.weapons_load_of(aircraft_type))     # ゲームの MSL・GUN の満載の数(機体ごと。F2)
	var type_spec := AircraftSpec.load_spec(aircraft_type)
	flight = Flight.new(ColonyPhysics, type_spec)
	aircraft_sound.setup(type_spec)                                      # 機体の音(諸元の "sound")。ループを止め、脚・接地の音を出さずに状態を取り直す
	game_range.set_gun_sound(str(aircraft_sound.profile["gun"]))
	hud.aoa_band_low = float(type_spec.get("aoa_band_low", 11.0))        # AOA 指示器の進入の帯(機種ごと。既定は F-16)
	hud.aoa_band_high = float(type_spec.get("aoa_band_high", 15.0))
	# JP: 迎角の表づくり(約 0.2 s)は最初の 1 回だけ。作り直すと、再開のたびに止まる
	if fcs == null:
		fcs = FCS.new()
		fcs.apply_spec(AircraftSpec.load_spec(aircraft_type))
	fcs.reset()
	fcs.prepare(flight)
	var start := _start_state()
	damage = 0.0
	_blackout = 0                         # 途中の暗転・フラッシュは解く(暗転の終わりの reset は、直後に _blackout = 2 へ進める)
	_black.color.a = 0.0
	_flash.color.a = 0.0
	game_range.setup_range(_range_start(start))
	var pos: Vector3 = ColonyPhysics.surface_position(start["angle"], start["axial"], start["altitude"])
	var up: Vector3 = ColonyPhysics.up_at(pos)
	_autoland = null
	_ils_all = shell.terrain.ils_approaches() if shell != null and shell.terrain != null else []
	_apply_ils_range()
	_ils_sel = -1
	_ils_manual = false
	_td_text = ""
	_td_time = 0.0
	_was_wow = false
	_td_crash_shown = false
	_apply_practice_options(true)
	var on_ground: bool = start.get("ground", false)
	var fwd: Vector3 = start.get("fwd", Vector3(signf(start["heading"]), 0.0, 0.0))
	fwd = (fwd - up * fwd.dot(up)).normalized()                  # 接地面に平行(円周方向の滑走路は、±x でなく、スピンワードの向き)
	var right := fwd.cross(up).normalized()
	flight.pos = pos
	flight.vel = fwd * start["speed"]
	flight.basis = Basis(right, deg_to_rad(flight.ground_pitch_deg if on_ground else flight.START_ALPHA)) * Basis(right, up, -fwd)
	flight.thrust = 0.0 if on_ground else flight.START_THRUST
	flight.gear_down = on_ground or flight.gear_fixed             # 滑走路からの出発は、脚を出して、静止(固定脚は、いつも出ている)
	flight.colliders = props.colliders       # 建物の判定のデータは、ColonyProps が作ったものをそのまま使う
	flight.terrain = shell.terrain           # 地形の高さの表(無ければ null = 平らな床)。ColonyShell が読み込んだものをそのまま使う
	flight.pitch_trim_dh = 0.0 if on_ground else flight.START_TRIM_DH
	throttle = 0.0 if on_ground else _throttle_for_thrust(flight.START_THRUST)
	flight.throttle = throttle
	if start.get("air_trim", false) and not on_ground:            # 空中の出発(F-16 以外): 水平飛行の釣り合い(ヘリはホバー)で始める
		_apply_air_trim(fwd, right, up, "%s|%.3f|%.3f|%.3f|%d" % [aircraft_type, float(start["angle"]) + 0.0, float(start["axial"]) + 0.0, float(start["altitude"]) + 0.0, int(signf(start["heading"]))])
	if start.get("heli_final", false):                            # ヘリの最終進入からの出発: ホバーの推力(`_apply_air_trim`)のまま、前進の速さと、少し機首下げ
		flight.vel = fwd * float(start["speed"])
		flight.basis = Basis(right, deg_to_rad(-4.0)) * Basis(right, up, -fwd)
	elif start.get("final", false):                               # 最終進入からの出発: 脚・フラップ最大・3° の降下・進入速度。スロットルは、進入速度を保つ値(自動着陸の試験と同じ)
		var glide := deg_to_rad(-AirportScript.ILS_GLIDE_DEG)
		flight.gear_down = true
		flight.flap_pos = flight.FLAP_MAX_DEG
		flight.vel = (fwd * cos(glide) + up * sin(glide)) * float(start["speed"])
		# 機首の角度: F-16 は 5°(従来)。ほかは、その機種の AOA 指示器の進入の帯の中央の迎角(速度ベクトルは 3° 下向き)
		var pitch0: float = 5.0 if aircraft_type == AircraftSpec.DEFAULT_NAME else 0.5 * (hud.aoa_band_low + hud.aoa_band_high) - AirportScript.ILS_GLIDE_DEG
		flight.basis = Basis(right, deg_to_rad(pitch0)) * Basis(right, up, -fwd)
		flight.pitch_trim_dh = 0.0
		throttle = FINAL_START_THROTTLE
		flight.throttle = throttle
		flight.thrust = flight.thrust_target(flight.pos)
	stick_pitch = 0.0
	stick_roll = 0.0
	pedal = 0.0
	_key_pitch = 0.0
	_key_roll = 0.0
	_key_pedal = 0.0
	max_g = 1.0
	_crash_time = 0.0
	look_yaw = 0.0
	_mouse_yaw = 0.0
	_mouse_pitch = 0.0
	look_pitch = 0.0
	chase_zoom = 1.0
	_zoom_target = 1.0
	# JP: レバーを使っていた(動かして、有効になっていた)なら、再スタート(墜落・撃墜・メニューの「初期位置に戻す」)の後も、
	# レバーの今の位置をそのまま読む。レバーの位置は、もう分かっている(接続しただけで位置が分からない、という最初の場面とは違う)。
	# 読まないと、レバーを高く押し込んだまま再開しても、開始のスロットルに戻って、レバーと食い違う(2026-11-14 ユーザーの報告)。
	# キーで動かしていたとき、まだ動かしていないとき、メニューを開いていて入力を受けないとき(レバーが 0 に見える)は、従来どおり。
	var keep_lever := _joy_throttle_active and UiState.accepts_input()
	# JP: メニューを開いたまま再スタート(出発の切り替え)すると、`_lever()` は 0(入力を受けない間は 0 に見える)なので、基準が 0 になり、
	# メニューを閉じた瞬間に、レバーの実際の位置が「動いた」ことになって、スロットルがレバーの位置へ跳ぶ(全開・アイドルへ。2026-11-27 user 報告)。
	# → 入力を受けるようになった最初の `_update_throttle` で、基準を取り直す(レバーを使っていたなら、使い続ける)
	_joy_pending_rebase = not UiState.accepts_input()
	_joy_pending_keep = _joy_throttle_active and _joy_pending_rebase
	_joy_throttle_active = keep_lever
	_joy_throttle_base = _lever()         # レバーが中央以外で止まっていても、動かすまでは使わない(keep_lever のときを除く)
	if keep_lever:
		throttle = clampf(0.5 * (1.0 - _joy_throttle_base), 0.0, 1.0)
		flight.throttle = throttle
	if on_ground:
		for k in 6:                                               # 接地の状態(wow)を、最初の 1 ステップ目から有効にする
			flight.step(1.0 / 60.0)
	_was_wow = flight.wow                                         # 出発時に接地している(滑走路)のを、「接地した」と表示しない
	_prev_pos = flight.pos
	_prev_quat = flight.basis.get_rotation_quaternion()
	_update_view()


func _physics_process(delta: float) -> void:
	# JP: メニューを開いている間は、飛行を止める(一時停止)。開いたまま墜落したり、再開の秒読みが進んだりしない
	if not UiState.accepts_input():
		return
	_prev_pos = flight.pos
	_prev_quat = flight.basis.get_rotation_quaternion()
	if replay_mode:
		_replay_physics(delta)
		return
	if TimeState.hold:
		# JP: P でその場に静止: 機体は動かさない(速度・重力・操作を無視。速度は保持)。弾・ミサイルは進める。
		# 敵機は止める(動けない自機が撃たれて、静止のまま被弾・再スタートしないように。止めておくと、狙う練習にもなる)
		game_range.advance_bullets(delta)
		game_range.step_missile(delta)
		return
	if flight.crashed:
		_crash_time += delta
		game_range.drop_seeker()
		if _autoland != null:
			_cancel_autoland("AUTOLAND 終了(墜落)")
		game_range.step_missile(delta)     # 飛んでいるミサイルは、墜落中も進める(空中で止めない)
		recorder.capture(delta, flight, TimeState.time_sec, _record_world)     # 墜落の様子も残す
		_autosave_tick()
		if _crash_time >= RESTART_DELAY:
			reset_to_start()
		return
	# JP: ジョイスティックは、倒した量(遊びを除いて 0〜1 に引き伸ばした値)を使い、キーの操作(中立へ戻るランプ)と足し合わせる。
	# どちらかが無視されない(ジョイスティックが遊びの外でドリフトしても、キーで操縦できる)。
	_key_pitch = _approach(_key_pitch, _axis(&"stick_push", &"stick_pull"), delta)
	_key_roll = _approach(_key_roll, _axis(&"stick_left", &"stick_right"), delta)
	_key_pedal = _approach(_key_pedal, _axis(&"pedal_left", &"pedal_right"), delta)
	# 感度(メニュー): ジョイスティックの軸だけ、中央付近を緩くする(UiState.shape_stick)。キーのランプには掛けない(掛けると出だしが遅れるだけ)
	stick_pitch = clampf(UiState.shape_stick(InputActions.joy_axis(&"joy_push", &"joy_pull")) + _key_pitch, -1.0, 1.0)
	stick_roll = clampf(UiState.shape_stick(InputActions.joy_axis(&"joy_left", &"joy_right")) + _key_roll, -1.0, 1.0)
	pedal = clampf(UiState.shape_stick(InputActions.joy_axis(&"joy_yaw_left", &"joy_yaw_right")) + _key_pedal, -1.0, 1.0)
	_update_throttle(delta)
	flight.airbrake = InputActions.pressed(&"airbrake") and flight.AIRBRAKE_CD > 0.0      # 押している間だけ ON(メニュー中は OFF)。エアブレーキの無い機種(零戦。諸元の airbrake_cd = 0)は、常に OFF
	flight.brake = maxf(1.0 if InputActions.pressed(&"wheel_brake") else 0.0, _auto_wheel_brake())     # ホイールブレーキ(B。押している間。Android は自動も)
	if _autoland != null:
		_step_autoland(delta)
	elif _al_parked:
		if _user_override():
			_al_parked = false
		else:
			throttle = 0.0
			flight.brake = 1.0
	flight.throttle = throttle
	fcs.heli_assist = UiState.heli_assist or _autoland != null        # ヘリの自動着陸は、補助ありの操縦の意味で出す(`heli_autoland.gd`)
	fcs.update(flight, stick_pitch, stick_roll, pedal, delta)
	var p_before: Vector3 = flight.pos
	flight.step(delta)
	_update_resupply()
	if not flight.crashed:
		game_range.race_update(p_before, flight.pos)
		var nose: Vector3 = flight.to_world(Vector3.RIGHT, flight.basis)
		game_range.step_fire(delta, flight.pos, flight.vel, nose, InputActions.pressed(&"fire_gun"), InputActions.pressed(&"fire_missile"),
			flight.basis * GUN_MUZZLE_BODY)      # 曳光弾は、視点によらず砲口から(描画だけ。リプレイに弾の位置が記録されるので、一人称で撮っても、追尾で見たとき砲口から出る)
	else:
		game_range.drop_seeker()
	game_range.advance_bullets(delta)
	game_range.step_missile(delta)
	game_range.step_enemies(delta, flight.pos, not flight.crashed)
	if flight.crashed and flight.crash_reason == "ground":
		_rest_on_ground()
	recorder.capture(delta, flight, TimeState.time_sec, _record_world)
	_autosave_tick()


## 記録の 1 フレームの、自機以外(R4): [game_range.snapshot(), HUD のゲームの文字]。recorder がフレームを取るときだけ呼ぶ。
func _record_world() -> Array:
	return [game_range.snapshot(), _game_hud_text()]


## HUD のゲームの文字: 1 行目 = エアレースの文字(無ければ空)、2 行目から = ゲームの行(GUN・MSL の数・DMG・撃墜数・MSL の結果)。
func _game_hud_text() -> String:
	var lines: PackedStringArray = game_range.hud_lines(game_range.weapons_text() + " DMG %d%%" % mini(floori(damage), 100))
	return game_range.race_text() + "\n" + "\n".join(lines)


## Android のみ: 接地中にスロットル 0% なら、ホイールブレーキを掛ける(ブレーキのボタンを置かないため。user 指示 2026-12-03)。戻り値はブレーキの量(0〜1)。
## JP: 着陸の直後の高速で全ブレーキを掛けると、機首が下がって接地し、墜落する(自動着陸の試験で発見)。自動着陸と同じく、
## 速さに応じて段階的に掛ける(Autoland.BRAKE_ZERO_ABOVE 以上で 0、BRAKE_FULL_BELOW 以下で全量)。
## ブレーキの無い機種(WHEEL_BRAKE 0)は、もともと効かない。自動着陸・駐機は、この後で上書きする。PC は変えない。
func _auto_wheel_brake() -> float:
	if not (AUTO_WHEEL_BRAKE and flight.wow and throttle < 0.005):
		return 0.0
	var speed: float = flight.vel.length()
	return clampf((Autoland.BRAKE_ZERO_ABOVE - speed) / (Autoland.BRAKE_ZERO_ABOVE - Autoland.BRAKE_FULL_BELOW), 0.0, 1.0)


## frames を再生する。2 フレーム未満なら断る。再生中でなければ、いまの状態を控える。
func replay_start(frames: PackedFloat64Array, header: Dictionary, source: String, world := [], texts := PackedStringArray()) -> bool:
	var player := ReplayPlayer.new()
	if not player.load_frames(frames, header, world, texts):
		_replay_notice("REPLAY: 記録がまだ無い", true)
		return false
	_fly_on = false                                        # 別の記録へ替える: 飛行カメラ・固定点の選択は、初めから(固定点の番号は、記録ごと)
	_cam_spot = 0
	if _cam_kind == ReplayCamera.FIXED:
		_cam_kind = ReplayCamera.CHASE
	_look_on = false                                       # 別の記録へ替える: 見回しは OFF から(終わりの記録は、替える前に置く = replay_open_file・replay_toggle)
	_look_dirty = false
	look_yaw = 0.0
	look_pitch = 0.0
	_mouse_yaw = 0.0
	_mouse_pitch = 0.0
	if not replay_mode:
		if _autoland != null:
			_cancel_autoland("AUTOLAND 解除(リプレイ)")
		_replay_saved = {"scene_throttle": throttle, "max_g": max_g, "crash_time": _crash_time, "prev_pos": _prev_pos, "prev_quat": _prev_quat,
			"was_wow": _was_wow, "td_time": _td_time, "td_text": _td_text, "td_crash_shown": _td_crash_shown, "rotor_spin": _rotor_spin, "ground_level_blend": _ground_level_blend}
		for v in REPLAY_FLIGHT_VARS:
			_replay_saved[v] = flight.get(v)
		game_range.drop_seeker()
		_replay_saved["third_person"] = third_person
		_replay_saved["chase_zoom"] = chase_zoom
		_replay_saved["zoom_target"] = _zoom_target
		_replay_saved["fov"] = camera.fov
		_replay_saved["clock_day"] = TimeState.day              # 再生中は、記録の時刻で空を替える。抜けたら、入る前の日・時刻へ戻す
		_replay_saved["clock_sec"] = TimeState.time_sec
		TimeState.driven = true
		_cam_base_fov = camera.fov
		ReplayCamera.physics = ColonyPhysics
		_cam_len_scale = clampf(float(AircraftSpec.load_spec(aircraft_type).get("length_m", ReplayCamera.BASE_LEN)) / ReplayCamera.BASE_LEN, 0.3, 3.0)
		_cam_kind = ReplayCamera.CHASE if third_person else ReplayCamera.COCKPIT
		_cam_eff_kind = _cam_kind
		_cam_zoom = {}
	_cam_edit_paused = false
	_replay = player
	_replay_source = source
	_replay_world_begin(player)
	replay_mode = true
	if debrief_on:
		_debrief_set(true, debrief_mode)                   # 別のファイルに替えた: まとめと帯を作り直す(状態は保つ)
	aircraft_sound.reprime()
	_ensure_replay_ui()
	_replay_ui.visible = true
	_replay_text_cache = ""
	_replay_physics(0.0)
	_replay_notice("REPLAY: 再生 %s(%s)。Space 再生/停止  ←→ 5 秒  F6 で戻る" % [source, ReplayPlayer.clock_text(player.duration)])
	return true


## 再生をやめる。restore = true なら、入る前の状態へ戻して操縦を続ける(false = 再スタートなど、戻さない)。
func replay_stop(restore := true) -> void:
	if not replay_mode:
		return
	_close_browser()
	_look_end()                                            # 見回しを終える(記録を書く)
	_fly_on = false
	_update_tower_hidden(false)
	replay_mode = false
	camera.fov = _replay_saved.get("fov", camera.fov)
	chase_zoom = _replay_saved.get("chase_zoom", chase_zoom)
	_zoom_target = _replay_saved.get("zoom_target", _zoom_target)
	if _replay_saved.has("third_person") and third_person != _replay_saved["third_person"]:
		toggle_third_person()
	if restore:
		for v in REPLAY_FLIGHT_VARS:
			flight.set(v, _replay_saved[v])
		throttle = _replay_saved["scene_throttle"]
		max_g = _replay_saved["max_g"]
		_crash_time = _replay_saved["crash_time"]
		_was_wow = _replay_saved["was_wow"]
		_td_time = _replay_saved["td_time"]
		_td_text = _replay_saved["td_text"]
		_td_crash_shown = _replay_saved["td_crash_shown"]
		_rotor_spin = _replay_saved["rotor_spin"]
		_ground_level_blend = _replay_saved["ground_level_blend"]
		_prev_pos = flight.pos
		_prev_quat = flight.basis.get_rotation_quaternion()
		recorder.mark_cut()
	_replay_clock_release()
	_replay_world_end()
	_debrief_set(false)
	_replay = null
	_replay_saved = {}
	aircraft_sound.reprime()                       # 脚・墜落の音が、状態の飛びで鳴らないように
	if _replay_ui != null:
		_replay_ui.visible = false


## 再生中の物理ステップ: 時刻を進め、その時刻の記録を機体に当てる(物理・操縦・武器は動かさない)。
func _replay_physics(delta: float) -> void:
	if _replay == null:
		return
	var before: float = _replay.time
	var jumped: bool = _replay.advance(delta)
	_replay_last_step = 0.0 if jumped else _replay.time - before
	_replay_apply(_replay.sample())
	_replay_world_step(jumped)
	if jumped:
		aircraft_sound.reprime()                   # シーク・不連続: 脚・墜落の状態が飛ぶので、その音を鳴らさない
		_prev_pos = flight.pos                     # 外観を補間しない
		_prev_quat = flight.basis.get_rotation_quaternion()
	_update_replay_ui()


## R4: 再生に入る: いまの遊び場を隠して音を止め、人形の遊び場で記録を描く。
func _replay_world_begin(player: ReplayPlayer) -> void:
	_replay_world = ReplayWorld.new(player.world)
	_replay_rec = PackedFloat32Array()
	if _replay_range == null:
		_replay_range = GameRange.new()
		_replay_range.name = "ReplayRange"
		_replay_range.puppet = true
		_replay_range.hud = hud
		_replay_range.camera = camera
		_replay_range.enemy_model_path = enemy_model_path
		add_child(_replay_range)
	_replay_range.puppet_clear()
	_replay_range.visible = true
	game_range.mute_for_replay()
	game_range.visible = false


## R4: 再生を抜ける: 人形を消し、いまの遊び場を戻す(状態は触っていないので、そのまま続く)。
func _replay_world_end() -> void:
	if _replay_range != null:
		_replay_range.puppet_clear()
		_replay_range.update_visuals()
		_replay_range.visible = false
	_replay_world = null
	_replay_rec = PackedFloat32Array()
	game_range.visible = true


## R4: いまの時刻の記録を、人形に当てる。順方向に越えたフレームの爆発を出す(シーク・巻き戻しでは出さない)。
func _replay_world_step(jumped: bool) -> void:
	if _replay_world == null or _replay_range == null:
		return
	if not _replay_world.has_data():
		if not _replay_rec.is_empty() or jumped:
			_replay_rec = PackedFloat32Array()
			_replay_range.puppet_clear()
		return
	var loc: Array = _replay.locate(_replay.time)
	_replay_rec = _replay_world.frame_at(loc)
	_replay_range.apply_snapshot(_replay_rec, _replay_world.trails_at(int(loc[0]), _replay.world[int(loc[0])]))
	for rec in _replay_world.frames_between(_replay.crossed_from, _replay.crossed_to):      # シーク・大きな跳びでは空
		_replay_range.play_events(rec)


## 再生中の HUD のゲームの文字(記録の値)。[エアレースの文字, 行の配列]。記録に無ければ空。
func _replay_hud_text() -> Array:
	if _replay == null or _replay.texts.is_empty():
		return ["", PackedStringArray()]
	var i := _replay.index_at(_replay.time)
	var parts: PackedStringArray = _replay.texts[i].split("\n")
	if parts.is_empty():
		return ["", PackedStringArray()]
	return [parts[0], parts.slice(1)]


## 帯の切り替え(再生中だけ): 消す → 両方 → 地面だけ → 慣性系だけ → 消す。
func debrief_toggle() -> void:
	if not replay_mode:
		_debrief_set(false)
		return
	_debrief_set(true, (debrief_mode + 1) % DEBRIEF_MODE_NAMES.size())


## mode = 1〜3 で表示(0 は消す)。on = false なら消す。
func _debrief_set(on: bool, mode := 1) -> void:
	debrief_mode = mode if (on and _replay != null) else 0
	debrief_on = debrief_mode != 0
	_debrief_drawn_t = -1.0
	_debrief_body_t = -INF
	if debrief_on and _debrief_meshes.is_empty():
		for _k in 2:
			_debrief_meshes.append(_debrief_make_mesh())
			_debrief_heads.append(_debrief_make_mesh())
	if debrief_on and _debrief_label == null:
		_ensure_replay_ui()
		_debrief_label = Label.new()
		_debrief_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_debrief_label.position = Vector2(24.0, 200.0)       # 左側(上は通知、下は HUD の文字)
		_debrief_label.add_theme_font_size_override("font_size", 15)
		_debrief_label.add_theme_color_override("font_outline_color", Color.BLACK)
		_debrief_label.add_theme_constant_override("outline_size", 5)
		_replay_ui.add_child(_debrief_label)                 # 操作バーと同じ層(撮影では、操作バーといっしょに隠れる)
	if debrief_on:
		_debrief_text = ReplayDebrief.stats_text(ReplayDebrief.stats(_replay.frames, ColonyPhysics), DEBRIEF_MODE_NAMES[debrief_mode])
		_debrief_label.text = _debrief_text
	for k in _debrief_meshes.size():
		(_debrief_meshes[k].mesh as ArrayMesh).clear_surfaces()
		(_debrief_heads[k].mesh as ArrayMesh).clear_surfaces()
		var shown := debrief_mode == 1 or debrief_mode == 2 + k        # k = 0(地面)は mode 1・2、k = 1(慣性系)は mode 1・3
		_debrief_meshes[k].visible = shown
		_debrief_heads[k].visible = shown
	if _debrief_label != null:
		_debrief_label.visible = debrief_on


func _debrief_make_mesh() -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = ArrayMesh.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.top_level = true
	mi.extra_cull_margin = 16384.0              # 原点にある空のメッシュとして、視錐台の外に切られないように
	add_child(mi)
	return mi


## 帯を描き直す。地面の帯は記録の位置。慣性系の帯は、慣性系の位置(Basis(AXIS, OMEGA·t)·p)で作り、
## いまのコロニーに重ねる回転 Basis(AXIS, −OMEGA·t_ref) を、毎フレーム、ノードの transform に当てる(描き直しを間引いても、回転は滑らか)。
## **本体**(記録の点まで)は、点を通ったときだけ(間引いて)作り直し、**先頭**(本体の最後の点から、いまの補間した位置まで + 矢じり)は毎フレーム作り直す
## (矢じりが、間引きの周期で跳ばないように。2026-12-10 user 指示)。時刻は描画の時刻(機体の表示と同じ)。
func _debrief_update() -> void:
	if _replay == null:
		_debrief_set(false)
		return
	var t_rel := _replay_render_time()
	var t0: float = _replay.frames[ReplayRecorder.F_T]
	var t_ref: float = t0 + t_rel
	var rot := Transform3D(Basis(ColonyPhysics.AXIS, -ColonyPhysics.OMEGA * t_ref), Vector3.ZERO)
	_debrief_meshes[1].transform = rot
	_debrief_heads[1].transform = rot
	# 帯の先頭 = 機体の後ろ(矢じりの先が、機体の後端から DEBRIEF_GAP_M 後ろ)。経路に沿って、補間して遡る(なめらか)
	var cur := _replay.sample_at(t_rel)
	var back_m := _cam_len_scale * ReplayCamera.BASE_LEN * 0.5 + DEBRIEF_GAP_M + DEBRIEF_ARROW_LEN
	var te: Dictionary = ReplayDebrief.trail_end(_replay.frames, t_ref, Vector3(cur[ReplayRecorder.F_POS], cur[ReplayRecorder.F_POS + 1], cur[ReplayRecorder.F_POS + 2]), back_m, DEBRIEF_TRAIL_MAX_S)
	if not bool(te["ok"]):
		_debrief_body_t = -INF                          # 機体がまだ、それだけ動いていない: 帯は無い
		for k in 2:
			(_debrief_meshes[k].mesh as ArrayMesh).clear_surfaces()
			(_debrief_heads[k].mesh as ArrayMesh).clear_surfaces()
		return
	var t_end: float = te["t"]
	var now := Time.get_ticks_msec()
	var behind := t_end < _debrief_body_t - 1e-6                     # 逆再生・少し戻した
	var far := absf(t_end - _debrief_body_t) >= 1.0 or _debrief_body_t == -INF      # シークなどの大きな跳び: すぐ作り直す
	if far or ((behind or t_end - _debrief_body_t >= DEBRIEF_STEP) and now - _debrief_drawn_ms >= DEBRIEF_REDRAW_MS):
		_debrief_drawn_ms = now
		_debrief_drawn_t = _replay.time
		# 逆再生のときは、本体を、いまより DEBRIEF_REVERSE_LEAD 秒だけ手前で止める(間引いている間、先頭が本体の手前に出て消えないように)
		_debrief_build_body(t_end - (DEBRIEF_REVERSE_LEAD if behind and not far else 0.0))
	_debrief_build_head(t_end - t0, t_end)


## 本体: t_ref の DEBRIEF_SPAN 秒前から、最後の記録の点まで。矢じりは、不連続で切れた区間の終わりだけ(最後の区間の先は、先頭が持つ)。
func _debrief_build_body(t_ref: float) -> void:
	var segs: Array = ReplayDebrief.ribbons(_replay.frames, t_ref - DEBRIEF_SPAN, t_ref, DEBRIEF_STEP)
	var want_floor := debrief_mode == 1 or debrief_mode == 2          # 隠れている側は作らない
	var want_in := debrief_mode == 1 or debrief_mode == 3
	var floor_m := PackedVector3Array()
	var floor_c := PackedColorArray()
	var in_m := PackedVector3Array()
	var in_c := PackedColorArray()
	for i in segs.size():
		var seg: Array = segs[i]
		var arrow := i < segs.size() - 1
		if want_floor:
			var a: Dictionary = ReplayDebrief.ribbon_mesh(seg, DEBRIEF_WIDTH, DEBRIEF_THICK, DEBRIEF_FLOOR_COLOR, DEBRIEF_ARROW_LEN, 2.2, -1.0, arrow)
			floor_m.append_array(a["verts"])
			floor_c.append_array(a["colors"])
		if want_in:
			# 慣性系の絶対の位置(t_ref = 0)。矢じりは、地面の帯の矢じりと同じ場所に重なるので、厚くして面がちらつかないようにする
			var b: Dictionary = ReplayDebrief.ribbon_mesh(ReplayDebrief.to_inertial(seg, 0.0, ColonyPhysics.AXIS, ColonyPhysics.OMEGA),
				DEBRIEF_WIDTH, DEBRIEF_THICK, DEBRIEF_INERTIAL_COLOR, DEBRIEF_ARROW_LEN, 2.2, DEBRIEF_THICK * 2.0, arrow)
			in_m.append_array(b["verts"])
			in_c.append_array(b["colors"])
	_debrief_body_t = float((segs[segs.size() - 1] as Array)[(segs[segs.size() - 1] as Array).size() - 1]["t"]) if not segs.is_empty() else t_ref - 1.0e-3
	_debrief_draw(_debrief_meshes[0].mesh as ArrayMesh, floor_m, floor_c)
	_debrief_draw(_debrief_meshes[1].mesh as ArrayMesh, in_m, in_c)


## 先頭: 本体の最後の点から、t_ref(帯の先頭の時刻 = 機体の後ろ)の補間した位置まで + 矢じり。一人称(Cockpit)では矢じりを描かない(目の前に来て邪魔。user の報告 2026-12-10)。
func _debrief_build_head(t_rel: float, t_ref: float) -> void:
	var floor_m := PackedVector3Array()
	var floor_c := PackedColorArray()
	var in_m := PackedVector3Array()
	var in_c := PackedColorArray()
	if t_ref >= _debrief_body_t:
		var arrow := not ReplayCamera.at_own_eye(_cam_eff_kind)
		var head := _replay.sample_at(t_rel)
		head[ReplayRecorder.F_T] = t_ref                          # sample_at は時刻を補間しない(直前のフレームの時刻のまま)。範囲の判定に使うので、いまに合わせる
		var segs: Array = ReplayDebrief.ribbons(_replay.frames, _debrief_body_t, t_ref, DEBRIEF_STEP, head)
		for seg in segs:
			if debrief_mode == 1 or debrief_mode == 2:
				var a: Dictionary = ReplayDebrief.ribbon_mesh(seg, DEBRIEF_WIDTH, DEBRIEF_THICK, DEBRIEF_FLOOR_COLOR, DEBRIEF_ARROW_LEN, 2.2, -1.0, arrow)
				floor_m.append_array(a["verts"])
				floor_c.append_array(a["colors"])
			if debrief_mode == 1 or debrief_mode == 3:
				var b: Dictionary = ReplayDebrief.ribbon_mesh(ReplayDebrief.to_inertial(seg, 0.0, ColonyPhysics.AXIS, ColonyPhysics.OMEGA),
					DEBRIEF_WIDTH, DEBRIEF_THICK, DEBRIEF_INERTIAL_COLOR, DEBRIEF_ARROW_LEN, 2.2, DEBRIEF_THICK * 2.0, arrow)
				in_m.append_array(b["verts"])
				in_c.append_array(b["colors"])
	_debrief_draw(_debrief_heads[0].mesh as ArrayMesh, floor_m, floor_c)
	_debrief_draw(_debrief_heads[1].mesh as ArrayMesh, in_m, in_c)


## 三角形の配列を、メッシュに入れ直す(頂点を 1 つずつ足さず、配列のまま渡す)。
func _debrief_draw(am: ArrayMesh, v: PackedVector3Array, c: PackedColorArray) -> void:
	am.clear_surfaces()
	if v.is_empty():
		return
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_COLOR] = c
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)


## 記録の 1 フレームを、機体の状態に当てる。動翼は、`surfaces()` が記録の値になるように、指令の変数を逆算する(HUD の G・迎角が、記録のときと同じ計算になる)。
func _replay_apply(fr: PackedFloat64Array) -> void:
	var R = ReplayRecorder
	flight.pos = Vector3(fr[R.F_POS], fr[R.F_POS + 1], fr[R.F_POS + 2])
	flight.basis = Basis(Quaternion(fr[R.F_QUAT], fr[R.F_QUAT + 1], fr[R.F_QUAT + 2], fr[R.F_QUAT + 3]).normalized())
	flight.vel = Vector3(fr[R.F_VEL], fr[R.F_VEL + 1], fr[R.F_VEL + 2])
	flight.omega = Vector3(fr[R.F_OMEGA], fr[R.F_OMEGA + 1], fr[R.F_OMEGA + 2])
	flight.thrust = fr[R.F_THRUST]
	flight.throttle = fr[R.F_THROTTLE]
	throttle = fr[R.F_THROTTLE]
	flight.flap_pos = fr[R.F_FLAP]
	flight.airbrake_pos = fr[R.F_BRAKE]
	flight.wheel_depth = fr[R.F_WHEEL]
	var flags := int(fr[R.F_FLAGS])
	flight.gear_down = (flags & R.FLAG_GEAR) != 0
	flight.wow = (flags & R.FLAG_WOW) != 0
	flight.crashed = (flags & R.FLAG_CRASHED) != 0
	if flight.crashed:
		var reason: String = R.crash_reason_of(flags)
		flight.crash_reason = reason if reason != "" else "ground"
		flight.crash_detail = ""
	else:
		flight.crash_reason = ""
		flight.crash_detail = ""
	flight.pitch = 0.0
	flight.pitch_trim_dh = fr[R.F_DH]
	flight.roll = -fr[R.F_DA] / flight.DA_MAX
	flight.yaw = -fr[R.F_DR] / (flight.DR_MAX * (flight.RUDDER_GROUND_GAIN if flight.wow else 1.0))
	TimeState.set_driven_clock(fr[R.F_CLOCK] + _cam_track.clock_offset)      # 記録した時刻(トラックのずらしつき)。空・時計が、それに替わる


## 再生の時刻(TimeState)を、入る前に戻す。再生中でなければ何もしない。
func _replay_clock_release() -> void:
	if TimeState.driven and _replay_saved.has("clock_sec"):
		TimeState.release_driven_clock(int(_replay_saved["clock_day"]), float(_replay_saved["clock_sec"]))
	elif TimeState.driven and replay_mode:
		TimeState.driven = false


## 再生中の T: いま表示している時刻から、次の時間帯の先頭(5・9・16・19 時。夜からは翌朝 5 時)へ、時刻をずらす。ずらしはトラックに保存し(書き出しにも効く)、リプレイ全体に掛かる。
func _replay_clock_jump() -> void:
	if not replay_mode or _replay == null:
		return
	if _replay_path == "":
		_replay_notice("REPLAY: メモリの再生では、時刻のずらしを保存できない(ファイルの再生で)", true)
		return
	if _cam_edit_paused:
		_replay_notice("REPLAY: 編集停止中(F11 で解除)", true)
		return
	var h := TimeState.hour_float()
	var next: float = TimeState.PHASE_STARTS[0] + 24.0
	for start: float in TimeState.PHASE_STARTS:
		if start > h:
			next = start
			break
	_cam_track.shift_clock(roundf((next - h) * 3600.0) + 1.0)          # 整数秒に丸めて +1 秒(浮動小数の丸めで、境目の手前に止まらないように)
	_cam_touched()
	_replay_apply(_replay.sample())                    # 時刻だけ当て直す(_replay_physics だと、補間の歩幅が 0 になって 1 フレーム カクつく)
	_update_replay_ui()
	_replay_notice("REPLAY: 時刻 %02d:%02d(記録より +%.1f 時間)" % [TimeState.hour(), TimeState.minute(), _cam_track.clock_offset / 3600.0])


# --- リプレイのカメラワーク(R3) ---------------------------------------------------

## 再生中のホイール。トラックに従っている間は、いまのカメラの距離(画角)を変え、その時刻のキーに入れる。トラックが空の間は、手動のズーム(追尾は従来のズーム)を変え、キーにする。編集停止中は、手動のズームを変えるだけ(記録しない)。
func _zoom_input(notches: float) -> void:
	if not replay_mode:
		apply_zoom(notches)
		return
	if _fly_on:
		_fly_speed = clampf(_fly_speed * pow(1.25, notches), 5.0, 5000.0)       # 飛行カメラ: ホイール = 速さ
		_replay_notice("REPLAY: 飛行カメラの速さ %d m/s(Shift で 5 倍)" % int(_fly_speed))
		return
	if _cam_following():
		var kind := _cam_shown_kind()
		var lim: Vector2 = Vector2(_zoom_min(), 1.0) if ReplayCamera.is_chase_like(kind) else ReplayCamera.zoom_limits(kind)     # Chase(と、左右の斜め後ろ)は従来のズームの範囲(F11 で手動へ移っても飛ばない)
		var cur := float(_cam_track.evaluate(_replay.time)["dist"])
		_cam_track.set_zoom(_replay.time, kind, clampf(cur * pow(ZOOM_STEP, notches), lim.x, lim.y))
		_cam_touched()
		return
	if ReplayCamera.is_chase_like(_cam_kind):
		apply_zoom(notches)
	else:
		var lim2: Vector2 = ReplayCamera.zoom_limits(_cam_kind)
		_cam_zoom[_cam_kind] = clampf(_cam_zoom_of(_cam_kind) * pow(ZOOM_STEP, notches), lim2.x, lim2.y)
	if not _cam_edit_paused:
		_cam_seed_track()
		var z := _zoom_target if ReplayCamera.is_chase_like(_cam_kind) else _cam_zoom_of(_cam_kind)
		_cam_track.set_zoom(_replay.time, _cam_kind, z)
		_cam_touched()


func _cam_zoom_of(kind: int) -> float:
	return chase_zoom if ReplayCamera.is_chase_like(kind) else float(_cam_zoom.get(kind, 1.0))      # Chase 系は、距離を共有する(2 で替えても、距離が飛ばない)


func _cam_sync_third(want: bool) -> void:
	if want != third_person:
		toggle_third_person()


## 再生の時刻(描画の補間に合わせる: 物理の 1 ステップ前と今の間)
func _replay_render_time() -> float:
	var f := clampf(Engine.get_physics_interpolation_fraction(), 0.0, 1.0)
	return maxf(_replay.time - (1.0 - f) * _replay_last_step, 0.0)


func _cam_fov(zoom: float) -> float:
	return rad_to_deg(2.0 * atan(tan(deg_to_rad(_cam_base_fov) * 0.5) * zoom))


## ズームのうち、画角に掛かる分(距離でズームする種類は 1.0)。
func _cam_fov_zoom(kind: int, zoom: float) -> float:
	return zoom if ReplayCamera.zooms_by_fov(kind) else 1.0


## 種類 kind のカメラの位置・向き。zoom = その種類のズーム。with_look = 見回し(手動のとき)を重ねる。
func _rig_transform(kind: int, zoom: float, pos: Vector3, q: Quaternion, t: float, with_look: bool, spot := 0) -> Transform3D:
	var scale := zoom if ReplayCamera.is_chase_like(kind) else (1.0 if ReplayCamera.zooms_by_fov(kind) else zoom) * _cam_len_scale
	var lk := _look_now(t)
	var tgt := _replay_target(pos) if (kind == ReplayCamera.FROM_TARGET or kind == ReplayCamera.TO_TARGET) else {}
	var xf: Transform3D = ReplayCamera.compute(kind, pos, Basis(q), t, scale, _replay, CHASE_UP, CHASE_BACK, lk.x, lk.y, _cam_track.spot_pos(spot), tgt.get("pos", Vector3.INF), tgt.get("vel", Vector3.ZERO))
	if not ReplayCamera.at_own_eye(kind) and kind != ReplayCamera.FIXED:       # 固定点は、持ち上げない(屋上・低い位置を許す)
		var h: float = flight.Gear.height_above_surface_at(flight, xf.origin)
		if h < CHASE_GROUND_MARGIN:
			xf.origin += ColonyPhysics.up_at(xf.origin) * (CHASE_GROUND_MARGIN - h)
			if kind == ReplayCamera.FROM_TARGET and tgt.has("pos"):          # 持ち上げたら、自機への向きを直す(向きは、持ち上げる前の位置から決めたため)
				xf = ReplayCamera.look(xf.origin, pos, ColonyPhysics.up_at(xf.origin))
	if with_look and kind != ReplayCamera.FREE and (kind > ReplayCamera.CHASE or _cam_following()):       # Free は、見回しで機体のまわりを回る(compute 済み)。ほかは、その場の首振り
		xf.basis = xf.basis * Basis(Vector3.UP, deg_to_rad(lk.x)) * Basis(Vector3.RIGHT, deg_to_rad(lk.y))
	return xf


## 再生中に、標的を見るカメラ(9・0)が使う標的 {pos, vel}。`_tgt_cam_update` が、フレームごとに決めた結果。無ければ空。
func _replay_target(_own: Vector3) -> Dictionary:
	return _tgt_result


## 追う標的の状態を、1 フレーム進める(再生時刻 t。`_apply_replay_camera` の最初に毎フレーム)。
## 規則(user 決定 2026-12-12): 追っている標的が生きている間は追い続ける。記録の選択が別の生きている標的に変わったら(手動・撃破以外の自動)、即座にそちらへ。
## 選択が無くても、追っている標的を保つ(最も近い標的の選び直しで、カメラが跳ばない)。追っている標的が撃破されたら、爆発が収まるまで(敵機 2.2 s・バルーン 0.9 s)、
## 撃破された位置で待ってから、次(選択 → 最も近い生きている標的)へ。生きている標的が無ければ、結果は空(実効のカメラは Chase)。
func _tgt_cam_update(own: Vector3, t: float) -> void:
	if _replay_range == null:
		_tgt_cam_reset()
		_tgt_last_t = t
		return
	if t < _tgt_last_t - 0.001 or t - _tgt_last_t > 1.0:          # シーク・巻き戻し・先頭へ: 状態を捨てる
		_tgt_cam_reset()
	_tgt_last_t = t
	var w = _replay_range.weapons
	var tg: Array = w.targets
	var sel: int = w.selected
	if _tgt_id >= tg.size():
		_tgt_cam_reset()
	if _tgt_id >= 0:
		if bool(tg[_tgt_id].get("alive", false)):
			_tgt_hold_until = -1.0
			if sel >= 0 and sel != _tgt_id and sel < tg.size() and bool(tg[sel].get("alive", false)):
				_tgt_id = sel                                               # 手動・撃破以外の自動の変更: 即座に
		elif _tgt_hold_until < 0.0:                                         # 生きていたのが、撃破された: その位置で待つ
			_tgt_hold_pos = tg[_tgt_id]["pos"]
			var wait := GameRange.EXPLOSION_WAIT_BALLOON if bool(tg[_tgt_id].get("balloon", false)) else GameRange.EXPLOSION_WAIT_ENEMY
			_tgt_hold_until = t + wait
		elif t >= _tgt_hold_until:                                          # 待ち終えた: 次へ
			_tgt_id = -1
			_tgt_hold_until = -1.0
	if _tgt_id < 0:
		if sel >= 0 and sel < tg.size() and bool(tg[sel].get("alive", false)):
			_tgt_id = sel
		else:
			var best_d := INF
			for i in tg.size():
				if bool(tg[i].get("alive", false)):
					var d := own.distance_squared_to(tg[i]["pos"])
					if d < best_d:
						best_d = d
						_tgt_id = i
	if _tgt_id < 0:
		_tgt_result = {}
	elif bool(tg[_tgt_id].get("alive", false)):
		var dt := GameRange.puppet_render_dt()                              # 描かれている標的の機体と同じ時刻へ外挿する(`_puppet_update_enemies`)。しないと、カメラと機体が、のこぎり状にずれる
		var tv: Vector3 = tg[_tgt_id].get("vel", Vector3.ZERO)
		_tgt_result = {"pos": tg[_tgt_id]["pos"] + tv * dt, "vel": tv}
	else:
		_tgt_result = {"pos": _tgt_hold_pos, "vel": Vector3.ZERO}           # 待っている間: 撃破された位置


func _tgt_cam_reset() -> void:
	_tgt_id = -1
	_tgt_hold_until = -1.0
	_tgt_result = {}


## 画面に出す種類: 標的を見るカメラ(9・0)で、標的が無ければ Chase(2)。トラックのキーは変えない。
func _tgt_cam_kind(kind: int) -> int:
	if (kind == ReplayCamera.FROM_TARGET or kind == ReplayCamera.TO_TARGET) and _tgt_result.is_empty():
		return ReplayCamera.CHASE
	return kind


## いまの見回し(yaw, pitch。度): 見回し ON のとき、またはトラックに従っていないとき(手動)は、操作中の値。トラックに従っているときは、トラックの記録(t = 再生の時刻)。
func _look_now(t: float) -> Vector2:
	if _look_on or not _cam_following():
		return Vector2(look_yaw, look_pitch)
	return _cam_track.look_at(t)


## 見回しを始める: いまの向きから(跳ばない)。編集中なら、トラックを用意する(空なら、いまのカメラのキーを置く)。
func _look_begin() -> void:
	if _look_on or _replay == null:
		return
	var cur := _look_now(_replay.time)
	_look_on = true
	look_yaw = cur.x
	look_pitch = cur.y
	_mouse_yaw = cur.x
	_mouse_pitch = cur.y
	_look_last_t = -1.0e9
	if not _cam_edit_paused:
		_cam_seed_track()


## 見回しを終える: 編集中なら、いまの向きから正面へ、LOOK_EASE_S 秒かけて戻す記録を置く。
func _look_end() -> void:
	if not _look_on:
		return
	_look_on = false
	if _replay != null and not _cam_edit_paused:
		_cam_track.end_look(_replay.time, look_yaw, look_pitch)
		_look_dirty = true
		_look_flush(true)
	look_yaw = 0.0
	look_pitch = 0.0
	_mouse_yaw = 0.0
	_mouse_pitch = 0.0


## 見回しを、キーの間隔(LOOK_STEP)ごとにトラックへ記録する(ON で、編集中のとき)。止まっていても、同じ向きを置く(先の古い記録を上書きするため)。
func _look_record() -> void:
	if not _look_on or _cam_edit_paused or _replay == null:
		return
	var t: float = _replay.time
	if absf(t - _look_last_t) < ReplayCameraTrack.LOOK_STEP:
		return
	_look_last_t = t
	_cam_track.set_look(t, look_yaw, look_pitch)
	_look_dirty = true
	_look_flush(false)


## 記録した見回しを、ファイルに書く(動いている間は 3 秒に 1 回まで。トラック全体を書き直すため。force = すぐ)。
func _look_flush(force: bool) -> void:
	if not _look_dirty:
		return
	var now := Time.get_ticks_msec()
	if not force and now - _look_persist_ms < 3000:
		return
	_look_persist_ms = now
	_look_dirty = false
	_cam_touched()


## 見回しキー(;): ON ⇔ OFF。
func _look_toggle() -> void:
	if _look_on:
		_look_end()
		_replay_notice("REPLAY: 見回し OFF(正面へ戻る。ここまでの向きはトラックに記録した)")
	else:
		_look_begin()
		_replay_notice("REPLAY: 見回し ON(マウス・E X S D。Free は機体のまわりを回る。編集中はトラックに記録する)" if not _cam_edit_paused else "REPLAY: 見回し ON(編集停止中なので記録しない)")


## 再生中のカメラ(`_update_view` から)。トラックに従う: トラックの種類(切り替えの間は、前の種類となめらかに混ぜる)。手動: 選んだ種類(追尾・一人称は従来の視点)。
func _apply_replay_camera(pos: Vector3, q: Quaternion) -> void:
	if _replay == null:
		return
	_look_record()
	var t := _replay_render_time()
	_tgt_cam_update(pos, t)
	if _fly_on:
		_fly_update()
		return
	if _cam_following():
		var ev: Dictionary = _cam_track.evaluate(t)
		var kind := _tgt_cam_kind(int(ev["kind"]))
		var dist := float(ev["dist"]) if kind == int(ev["kind"]) else 1.0            # 標的が無くて Chase に替えたときは、標準の距離
		_cam_eff_kind = kind
		_cam_sync_third(not ReplayCamera.at_own_eye(kind))
		var xf := _rig_transform(kind, dist, pos, q, t, true, int(ev["spot"]))
		var fz := _cam_fov_zoom(kind, dist)
		var mix := float(ev["mix"])
		var fk := _tgt_cam_kind(int(ev["from_kind"]))                                   # 混ぜる元の種類も、標的が無ければ Chase に替える(カットか混ぜるかの判定も、実際に映す種類で)
		var fdist := float(ev["from_dist"]) if fk == int(ev["from_kind"]) else 1.0
		if mix < 1.0 and not ReplayCamera.cuts_instead_of_blending(fk, kind):          # 一人称との切り替えはカット(混ぜると、機体の内部が写る)
			xf = ReplayCamera.blend(_rig_transform(fk, fdist, pos, q, t, true, int(ev["from_spot"])), xf, mix)
			fz = lerpf(_cam_fov_zoom(fk, fdist), fz, mix)
		camera.global_transform = xf
		camera.fov = _cam_fov(fz)
		_update_tower_hidden(kind == ReplayCamera.FIXED)
		return
	var mk := _tgt_cam_kind(_cam_kind)
	_cam_eff_kind = mk
	if _cam_kind == ReplayCamera.FROM_TARGET or _cam_kind == ReplayCamera.TO_TARGET:
		_cam_sync_third(not ReplayCamera.at_own_eye(mk))                      # 標的が戻ったとき・無くなったとき、自機の外観を出し入れする(手動でも毎フレーム)
	var z := _cam_zoom_of(_cam_kind) if mk == _cam_kind else 1.0
	camera.fov = _cam_fov(_cam_fov_zoom(mk, z))
	if mk > ReplayCamera.CHASE:
		camera.global_transform = _rig_transform(mk, z, pos, q, t, true, _cam_spot)
	elif mk != _cam_kind:
		camera.global_transform = _rig_transform(mk, z, pos, q, t, true, _cam_spot)           # 標的が無くて Chase に替えた(手動の Chase は、別の経路で置かれる)
	_update_tower_hidden(_cam_kind == ReplayCamera.FIXED)


## トラックに従って映しているか(編集停止中でなく、トラックにキーがある)。
func _cam_following() -> bool:
	return not _cam_edit_paused and not _cam_track.is_empty()


## 画面に出している種類(トラックに従っているときは、トラックの種類。それ以外は、手動で選んだ種類)。
func _cam_shown_kind() -> int:
	return int(_cam_track.evaluate(_replay.time)["kind"]) if _cam_following() else _cam_kind


## 画面に出している距離(画角)の倍率。
func _cam_shown_zoom() -> float:
	if _cam_following():
		return float(_cam_track.evaluate(_replay.time)["dist"])
	return _cam_zoom_of(_cam_kind)


## 画面に出している固定点の番号(FIXED のとき)。
func _cam_shown_spot() -> int:
	return int(_cam_track.evaluate(_replay.time)["spot"]) if _cam_following() else _cam_spot


## トラックが空なら、いまの映像のカメラを先頭(0 秒)のキーにする(これまでの見え方を、編集のあとも保つ)。
func _cam_seed_track() -> void:
	if _cam_track.is_empty():
		var k := _cam_shown_kind()
		_cam_track.set_key(0.0, k, _cam_shown_zoom(), 0.0, 1.0, _cam_shown_spot())


## 作業用トラックを編集した: 初めてなら新しいファイルにして、保存する(いじらなければ、ファイルは作らない)。
func _cam_touched() -> void:
	_cam_track_persist()


## 数字キー 1〜7 でカメラを直接選ぶ。Alt つき(機体選択)は無視。選んだら true。2 は押すたびに Chase → 左斜め後ろ → 右斜め後ろ。
func _replay_cam_direct(event: InputEvent) -> bool:
	if event is InputEventKey and (event as InputEventKey).alt_pressed:
		return false
	for i in ReplayCamera.KEY_COUNT:
		if event.is_action_pressed(StringName("replay_cam_%d" % (i + 1))):
			_cam_select(ReplayCamera.next_chase(_cam_shown_kind()) if i == ReplayCamera.CHASE else i)
			return true
	return false


## カメラを選ぶ。編集中は、その時刻のキーになる(以後のトラックが変わる)。編集停止中は、見るだけ。
func _cam_select(kind: int, spot := -1) -> void:
	var prev := _cam_shown_kind()
	var prev_zoom := _cam_shown_zoom()
	var prev_spot := _cam_shown_spot()
	var sp := spot if spot >= 0 else _cam_spot
	if kind == ReplayCamera.FIXED:
		_cam_spot = sp
	_cam_kind = kind                                      # 手動の表示(トラックが空か、編集停止中のときに使う)の種類
	if prev == ReplayCamera.FREE and kind != ReplayCamera.FREE:
		_look_end()                                       # Free を離れる: 見回しを終える(正面へ戻す)
	if kind == prev and (kind != ReplayCamera.FIXED or sp == prev_spot) and not _cam_edit_paused and not _cam_track.is_empty():
		return                                            # 同じカメラ(固定点なら、同じ置き場所): キーを足さない
	_cam_sync_third(not ReplayCamera.at_own_eye(kind))
	var to_free := kind == ReplayCamera.FREE and prev != ReplayCamera.FREE       # Free を選ぶ: 見回しが ON(マウスで機体のまわりを回る)。視点の切り替えと、トラックの種まきのあとに始める
	if _cam_edit_paused:
		if to_free:
			_look_begin()
		return
	if _cam_track.is_empty():
		_cam_track.set_key(0.0, prev, prev_zoom, 0.0, 1.0, prev_spot)
	_cam_track.set_key(_replay.time, kind, _cam_zoom_of(kind), ReplayCameraTrack.DEFAULT_BLEND, 1.0, sp)
	_cam_touched()
	if to_free:
		_look_begin()


## F8: 固定カメラ。押すたびに、登録した固定点を巡回する(固定点が無ければ、管制塔を登録して選ぶ。無ければ、いまの位置)。Shift = いまの位置を登録、Ctrl = 管制塔を登録。
func _fixed_press(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key != null and key.ctrl_pressed:
		_register_tower()
	elif key != null and key.shift_pressed:
		_register_here()
	elif _cam_track.spots.is_empty():
		if not _register_tower():
			_register_here()
	else:
		var n: int = _cam_track.spots.size()
		var spot := (_cam_shown_spot() + 1) % n if _cam_shown_kind() == ReplayCamera.FIXED else clampi(_cam_spot, 0, n - 1)
		_cam_select(ReplayCamera.FIXED, spot)
		_replay_notice("REPLAY: 固定カメラ %d / %d" % [spot + 1, n])


## 管制塔(いちばん近い空港。機体の位置から)の、管制室の高さを、固定点に登録して選ぶ。空港が無ければ false。
func _register_tower() -> bool:
	var terrain = shell.terrain if shell != null else null
	if terrain == null:
		_replay_notice("REPLAY: この地形には空港が無いので、管制塔は登録できない", true)
		return false
	var best := Vector3.ZERO
	var best_d := INF
	for a in terrain.airports():
		var p: Vector3 = a.tower_eye()
		var d := p.distance_to(flight.pos)
		if d < best_d:
			best_d = d
			best = p
	if best_d == INF:
		_replay_notice("REPLAY: この地形には空港が無いので、管制塔は登録できない", true)
		return false
	_register_spot(best, "管制塔")
	return true


## いまのカメラの位置(飛行カメラなら、その位置)を、固定点に登録して選ぶ。
func _register_here() -> void:
	_register_spot(_fly_pos if _fly_on else camera.global_position, "いまの位置")


func _register_spot(p: Vector3, what: String) -> void:
	if _cam_edit_paused:
		_replay_notice("REPLAY: 編集停止中は、固定点を登録できない(F11 で再開)", true)
		return
	var i: int = _cam_track.add_spot(p)
	if i < 0:
		_replay_notice("REPLAY: 固定点がいっぱい(%d 個)" % ReplayCameraTrack.SPOT_MAX, true)
		return
	_fly_end()
	_cam_select(ReplayCamera.FIXED, i)
	_cam_touched()
	_replay_notice("REPLAY: 固定点 %d を登録(%s)。F8 で巡回" % [i + 1, what])


## F5: 飛行カメラ ON / OFF。ON の間は、再生を止め、マウス + W A S D(前後左右)+ E Q(上下)+ ホイール(速さ)+ Shift(5 倍)で、どこへでも飛ぶ。位置を決めたら、Shift+F8 で固定点にする。
func _fly_toggle() -> void:
	if _fly_on:
		_fly_end()
		_replay_notice("REPLAY: 飛行カメラ OFF")
		return
	if _replay == null:
		return
	_look_end()
	_cam_sync_third(true)
	_fly_pos = camera.global_position
	_fly_basis = camera.global_basis.orthonormalized()
	_fly_resume = _replay.playing
	_replay.playing = false
	_fly_dyaw = 0.0
	_fly_dpitch = 0.0
	_fly_on = true
	_update_tower_hidden(false)
	_replay_notice("REPLAY: 飛行カメラ ON(再生は止まる。マウス・W A S D・E Q・ホイール = 速さ・Shift = 5 倍。Shift+F8 で、ここを固定点に登録)")


func _fly_end() -> void:
	if not _fly_on:
		return
	_fly_on = false
	if _replay != null:
		_replay.playing = _fly_resume


func _fly_update() -> void:
	var dt := get_process_delta_time()
	var up: Vector3 = ColonyPhysics.up_at(_fly_pos)
	if up.length() < 0.5:
		up = _fly_basis.y
	if _fly_dyaw != 0.0:
		_fly_basis = Basis(up, deg_to_rad(_fly_dyaw)) * _fly_basis                  # 左右: その場の上向きのまわり
	if _fly_dpitch != 0.0:
		var pitched := _fly_basis * Basis(Vector3.RIGHT, deg_to_rad(_fly_dpitch))   # 上下: カメラの右向きのまわり
		if absf((-pitched.z).dot(up)) < 0.995:                                      # 真上・真下を越えない(越えると、向きが反転する)
			_fly_basis = pitched
	_fly_dyaw = 0.0
	_fly_dpitch = 0.0
	var fwd := -_fly_basis.z
	if absf(fwd.dot(up)) < 0.98:                                                    # 水平を保つ(場所で上向きが変わっても、傾かない)
		var r := fwd.cross(up).normalized()
		_fly_basis = Basis(r, r.cross(fwd).normalized(), -fwd).orthonormalized()
	if UiState.accepts_input():
		var mv := Vector3(Input.get_axis(&"replay_fly_left", &"replay_fly_right"), 0.0, Input.get_axis(&"replay_fly_fwd", &"replay_fly_back"))
		var vert := Input.get_axis(&"replay_fly_down", &"replay_fly_up")
		var sp := _fly_speed * (5.0 if Input.is_action_pressed(&"replay_fly_fast") else 1.0)
		_fly_pos += (_fly_basis * mv + up * vert) * sp * dt
	camera.global_transform = Transform3D(_fly_basis, _fly_pos)
	camera.fov = _cam_fov(1.0)


## 固定カメラが管制塔の中(管制室の位置)にあるとき、その管制塔の建物を隠す(視界をふさぐため。2026-12-10 user 指示)。on = 固定カメラを映している。
## 外れたとき・リプレイを出たときは、戻す。判定は、カメラが管制塔の目の位置(`tower_eye`)から 30 m 以内。
func _update_tower_hidden(on: bool) -> void:
	var terrain = shell.terrain if shell != null else null
	if terrain == null:
		return
	for a in terrain.airports():
		var hide := on and camera.global_position.distance_to(a.tower_eye()) < 30.0
		var root := shell.get_node_or_null("Airport%d" % a.sector)
		if root == null:
			continue
		for n in root.find_children("Tower*", "MeshInstance3D", false, false):
			(n as MeshInstance3D).visible = not hide
		if hide:
			_tower_hidden = true
	if not on:
		_tower_hidden = false


## F11: 編集停止中(カメラ操作を見るだけにして、記録しない)⇔ 編集中。
func _cam_pause_toggle() -> void:
	if _cam_edit_paused:
		_cam_edit_paused = false
		_replay_notice("REPLAY: 編集を再開(カメラ操作はトラックに記録される)")
		return
	_look_end()                                           # 見回し ON のまま止めない: 終わりの記録を置いて、ファイルに書く(手動の見回しは、正面から)
	if _cam_following():                                  # 停止した瞬間の映像から、手動で続ける
		_cam_kind = _cam_shown_kind()
		_cam_spot = _cam_shown_spot()
		var z := _cam_shown_zoom()
		if ReplayCamera.is_chase_like(_cam_kind):
			_zoom_target = clampf(z, _zoom_min(), 1.0)
			chase_zoom = _zoom_target
		else:
			_cam_zoom[_cam_kind] = z
	_cam_edit_paused = true
	_replay_notice("REPLAY: 編集停止中。カメラ操作はトラックに記録されない(F11 で解除)")


## O: 自動のカット割りで、作業用トラックのキーを置き換える(元のトラックは、コピーなので変わらない)。
func _cam_auto() -> void:
	if _cam_edit_paused:
		_replay_notice("REPLAY: 編集停止中(F11 で解除)", true)
		return
	var keys: Array = ReplayCameraTrack.generate(_replay)
	if keys.is_empty():
		_replay_notice("REPLAY: 自動のカメラを作れない(記録が短い)", true)
		return
	_cam_track.keys = keys
	_cam_track.looks.clear()                              # R は、手動のキーも見回しも、全部置き換える
	_cam_touched()
	_replay_notice("REPLAY: 自動のカメラ %d カット" % keys.size())


## Delete: いまの時刻より後のキーを消す(後ろのカット割りをやり直す)。
func _cam_clear() -> void:
	if _cam_edit_paused:
		_replay_notice("REPLAY: 編集停止中(F11 で解除)", true)
		return
	var gone := _cam_track.take_after(_replay.time).size()
	if gone == 0:
		_replay_notice("REPLAY: これより後ろにキーは無い", true)
		return
	_cam_touched()
	_replay_notice("REPLAY: これより後ろのキーを %d 個消した" % gone)


## 書き出し(R6。別インスタンス `replay_export.gd`)用: 再生中のプレーヤー(再生中でなければ null)。
func replay_player() -> ReplayPlayer:
	return _replay


## 書き出し用: 時刻 t へ移って止め、動画に写らない表示(メニュー・操作説明・時計・通知)を消す。操作バーは、設定(UiState.replay_bar_in_capture)のとおり。
func replay_export_prepare(t: float) -> void:
	if _replay == null:
		return
	_replay.playing = false
	_replay.seek(t)
	_replay_physics(0.0)
	for node_name in ["ClockUI", "HelpUIF16", "MenuUI"]:
		var n := get_node_or_null(node_name)
		if n != null and "visible" in n:
			n.visible = false
	if _replay_ui != null and not UiState.replay_bar_in_capture:
		_replay_ui.visible = false
	for n in get_tree().get_nodes_in_group(&"guide_ui"):
		if "visible" in n:
			n.visible = false


## 書き出し用: 再生を始める(`replay_export_prepare` のあと)。
func replay_export_play() -> void:
	if _replay != null:
		_replay.playing = true


## I = イン点・O = アウト点・Backspace = 区間を消す(書き出し R6)。受けたら true。編集停止中は変えない(トラックの編集だから)。
func _replay_mark_input(event: InputEvent) -> bool:
	if event is InputEventKey and (event as InputEventKey).alt_pressed:
		return false
	var which := ""
	if event.is_action_pressed(&"replay_mark_in"):
		which = "in"
	elif event.is_action_pressed(&"replay_mark_out"):
		which = "out"
	elif event.is_action_pressed(&"replay_mark_clear"):
		which = "clear"
	else:
		return false
	if _replay_path == "":
		_replay_notice("REPLAY: メモリの再生では、書き出しの区間を保存できない(ファイルの再生で)", true)
		return true
	if _cam_edit_paused:
		_replay_notice("REPLAY: 編集停止中(F11 で解除)", true)
		return true
	var t: float = _replay.time
	if which == "in":
		_cam_seed_track()
		_cam_track.in_t = t
		if _cam_track.out_t >= 0.0 and _cam_track.out_t < t:
			_cam_track.out_t = -1.0                       # イン > アウトにならないよう、アウトを外す
	elif which == "out":
		_cam_seed_track()
		_cam_track.out_t = t
		if _cam_track.in_t > t:
			_cam_track.in_t = -1.0
	else:
		if _cam_track.in_t < 0.0 and _cam_track.out_t < 0.0:
			_replay_notice("REPLAY: 区間は指定していない", true)
			return true
		_cam_track.in_t = -1.0
		_cam_track.out_t = -1.0
	_cam_touched()
	_replay_notice("REPLAY: 書き出しの区間 %s" % _mark_text())
	return true


## 書き出しの区間の表示("12.0 s – 48.5 s"。未指定の端は「先頭」「末尾」)。
func _mark_text() -> String:
	var a := "先頭" if _cam_track.in_t < 0.0 else "%.1f s" % _cam_track.in_t
	var b := "末尾" if _cam_track.out_t < 0.0 else "%.1f s" % _cam_track.out_t
	return "%s – %s" % [a, b]


## 再生中の外観視点(三人称)では、HUD を消す(機体を見るため)。自機から標的を見るカメラ(0)も消す(HUD は機首の前方が中央の絵で、向きが合わない)。一人称・再生を抜けたときは、元の表示へ戻す。
func _update_replay_hud() -> void:
	var hide := replay_mode and (third_person or _cam_eff_kind == ReplayCamera.TO_TARGET)
	if hide == _hud_hidden_by_replay:
		return
	_hud_hidden_by_replay = hide
	if hide:
		_hud_before_replay = hud_layer.visible
		hud_layer.visible = false
	else:
		hud_layer.visible = _hud_before_replay


## 再生中の操作(Space・← →・Home・End)。受けたら true。
func _replay_input(event: InputEvent) -> bool:
	if _replay == null:
		return false
	if event.is_action_pressed(&"replay_play"):
		if _fly_on:
			_fly_resume = not _fly_resume                      # 飛行カメラの間は再生を止めたまま。Space は、OFF にしたときの状態を替える
			_replay_notice("REPLAY: 飛行カメラを OFF にすると、再生%s" % ("する" if _fly_resume else "しない(停止のまま)"))
		else:
			_replay.toggle_play()
	elif event.is_action_pressed(&"replay_back"):
		_replay.seek_by(-ReplayPlayer.SEEK_S)
	elif event.is_action_pressed(&"replay_fwd"):
		_replay.seek_by(ReplayPlayer.SEEK_S)
	elif event.is_action_pressed(&"replay_home"):
		_replay.seek(0.0)
	elif event.is_action_pressed(&"replay_end"):
		_replay.seek(_replay.duration)
	elif _replay_cam_direct(event):
		pass
	elif event.is_action_pressed(&"replay_cam_from_target") and not (event is InputEventKey and (event as InputEventKey).alt_pressed):
		_cam_select(ReplayCamera.FROM_TARGET)
	elif event.is_action_pressed(&"replay_cam_to_target") and not (event is InputEventKey and (event as InputEventKey).alt_pressed):
		_cam_select(ReplayCamera.TO_TARGET)
	elif event.is_action_pressed(&"replay_cam_fixed"):
		_fixed_press(event)
	elif event.is_action_pressed(&"replay_fly"):
		_fly_toggle()
	elif event.is_action_pressed(&"replay_cam_pause"):
		_cam_pause_toggle()
	elif event.is_action_pressed(&"replay_look"):
		_look_toggle()
	elif event.is_action_pressed(&"replay_cam_auto"):
		_cam_auto()
	elif event.is_action_pressed(&"replay_cam_clear"):
		_cam_clear()
	elif _replay_mark_input(event):
		pass
	elif event.is_action_pressed(&"replay_debrief") and not (event is InputEventKey and (event as InputEventKey).alt_pressed):     # Alt+8 は機体の選択
		debrief_toggle()
	else:
		return false
	_replay_physics(0.0)                          # 止まっていても、シークを、すぐ画面に出す
	return true


func _ensure_replay_ui() -> void:
	if _replay_ui != null:
		return
	_replay_ui = CanvasLayer.new()
	_replay_ui.layer = 90
	_replay_ui.add_to_group(&"replay_bar")          # スクリーンショット・録画に、既定では写さない(Screenshot._hide_group。メニューで写せる)
	var panel := PanelContainer.new()
	panel.anchor_left = 0.5
	panel.anchor_right = 0.5
	panel.offset_left = -330.0                     # 画面の上の中央(下の左側は HUD の文字、左上はメニューと通知で、重なる)
	panel.offset_right = 330.0
	panel.offset_top = 16.0
	panel.offset_bottom = 140.0
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_replay_label = Label.new()
	_replay_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_replay_cam_label = Label.new()
	_replay_cam_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_replay_bar = ReplayTimeline.new()
	var help := Label.new()
	help.mouse_filter = Control.MOUSE_FILTER_IGNORE
	help.text = "Space 再生/停止  ←→ 5 秒  Home/End 先頭/末尾  F6 終了  F7 リプレイ選択\n1〜7 カメラ(2 は押すたびに Chase → 左斜め後ろ → 右斜め後ろ → Free = 機体のまわりを回る)  ; 見回し ON / OFF(マウス。トラックに記録)  ホイール ズーム  F8 固定カメラ(Shift = いまの位置を登録 / Ctrl = 管制塔)  9 標的から自機を見る / 0 自機から標的を見る(選んでいる標的。撃破は爆発が収まるまで待つ。標的が無ければ Chase)  F5 飛行カメラ  R 自動(Round)  Del いまより後を消す  F11 編集停止 ⇔ 再開  I / O 書き出しのイン / アウト  BS 区間を消す  8 帯\n操作はトラックに記録される(編集停止中は記録しない)\n時間軸: 色 = カメラ、R = 自動、数字 = 手動。R は手動のキーも含め全部置き換える"
	help.add_theme_font_size_override("font_size", 13)
	help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART     # 折り返す(長い 1 行が最小幅を押し広げ、パネルが画面の右へはみ出さないように)
	help.custom_minimum_size = Vector2(640.0, 0.0)
	box.add_child(_replay_label)
	box.add_child(_replay_cam_label)
	box.add_child(_replay_bar)
	box.add_child(_make_camera_legend())
	box.add_child(help)
	panel.add_child(box)
	_replay_ui.add_child(panel)
	_rec_badge = Label.new()                             # 記録中は、左上に赤く出す(操作バーと同じ層。撮影では、操作バーといっしょに隠れる)
	_rec_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rec_badge.position = Vector2(250.0, 24.0)
	_rec_badge.add_theme_color_override("font_color", Color(1.0, 0.25, 0.25))
	_rec_badge.add_theme_font_size_override("font_size", 22)
	_rec_badge.add_theme_color_override("font_outline_color", Color.BLACK)
	_rec_badge.add_theme_constant_override("outline_size", 6)
	_rec_badge.visible = false
	_replay_ui.add_child(_rec_badge)
	add_child(_replay_ui)
	_replay_panel = panel
	_replay_help = help
	UiScale.changed.connect(_layout_replay_ui)
	UiState.changed.connect(_layout_replay_ui)
	_layout_replay_ui()


## 小さい画面では、操作バーを左上のボタンの下へ下げ、キーの説明は、操作説明を ON にしたときだけ出す。
func _layout_replay_ui() -> void:
	var small: bool = UiScale.is_small()
	_replay_panel.offset_top = 66.0 if small else 16.0
	_replay_panel.offset_bottom = _replay_panel.offset_top + 124.0
	_replay_help.visible = UiState.help_shown() if small else true


func _update_replay_ui() -> void:
	if _replay_label == null or _replay == null:
		return
	var text := "REPLAY %s  %s  %s / %s" % [_replay_source, "PLAY" if _replay.playing else "PAUSE", ReplayPlayer.clock_text(_replay.time), ReplayPlayer.clock_text(_replay.duration)]
	if text != _replay_text_cache:
		_replay_text_cache = text
		_replay_label.text = text
	var state := "PAUSED" if _cam_edit_paused else ("TRACK %d" % _cam_track.keys.size() if not _cam_track.is_empty() else "TRACK 0")
	if _rec_badge != null:
		_rec_badge.visible = _cam_edit_paused
		if _cam_edit_paused:
			_rec_badge.text = "■ 編集停止中  F11 で解除"
	var mark_text := "" if (_cam_track.in_t < 0.0 and _cam_track.out_t < 0.0) else "  区間 %s" % _mark_text()
	var cam_text := "CAM %s  zoom %s  %s%s" % [_cam_origin_text(), ("%.2f" % _cam_shown_zoom()).rstrip("0").rstrip("."), state, mark_text]
	if _replay_cam_label.text != cam_text:
		_replay_cam_label.text = cam_text
	if _legend_shown != _cam_eff_kind and not _legend_chips.is_empty():
		for i in _legend_chips.size():
			(_legend_chips[i] as PanelContainer).add_theme_stylebox_override("panel", _legend_style(_legend_kind(i), i == ReplayCamera.chip_of(_cam_eff_kind)))
		var chase_chip := _legend_chips[ReplayCamera.CHASE] as PanelContainer          # 2 のチップには、いまの Chase 系の名前を出す
		(chase_chip.get_child(0) as Label).text = "2 %s" % ReplayCamera.name_of(_cam_eff_kind if ReplayCamera.in_chase_group(_cam_eff_kind) else ReplayCamera.CHASE)
		_legend_shown = _cam_eff_kind
	var rng_in: float = _cam_track.in_t
	var rng_out: float = _cam_track.out_t
	_replay_bar.set_state(_replay.duration, _replay.time, _cam_track.keys, rng_in, rng_out, _cam_edit_paused, _cam_kind)


## カメラの凡例: 番号 + 名前を、時間軸と同じ背景色のチップで 1 行に並べる(user のメモ 2026-12-09)。いま映しているカメラのチップは、枠を付ける(`_update_replay_ui`)。
func _make_camera_legend() -> HBoxContainer:
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 4)
	_legend_chips.clear()
	_legend_shown = -1
	for i in ReplayCamera.KEY_COUNT + 3:                     # 数字キー 1〜7 のあとに、F8 Fixed・9 From Tgt・0 To Tgt
		var chip := PanelContainer.new()
		chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		chip.add_theme_stylebox_override("panel", _legend_style(_legend_kind(i), false))
		var label := Label.new()
		label.text = ("%d %s" % [i + 1, ReplayCamera.name_of(i)]) if i < ReplayCamera.KEY_COUNT else ("%s %s" % [ReplayCamera.key_text(_legend_kind(i)), ReplayCamera.name_of(_legend_kind(i))])
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		label.add_theme_font_size_override("font_size", 12)
		chip.add_child(label)
		row.add_child(chip)
		_legend_chips.append(chip)
	return row


## 凡例のチップ i の、カメラの種類(7 = Fixed、8 = From Tgt、9 = To Tgt)。
func _legend_kind(i: int) -> int:
	if i == ReplayCamera.KEY_COUNT:
		return ReplayCamera.FIXED
	if i == ReplayCamera.KEY_COUNT + 1:
		return ReplayCamera.FROM_TARGET
	if i == ReplayCamera.KEY_COUNT + 2:
		return ReplayCamera.TO_TARGET
	return i


func _legend_style(kind: int, active: bool) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	if kind == ReplayCamera.CHASE and ReplayCamera.in_chase_group(_cam_eff_kind):
		kind = _cam_eff_kind                              # 2 のチップは、いまの Chase 系の色(時間軸の帯と合わせる)
	sb.bg_color = ReplayTimeline.COLORS[clampi(kind, 0, ReplayTimeline.COLORS.size() - 1)]
	sb.set_content_margin_all(2.0)
	sb.content_margin_left = 6.0
	sb.content_margin_right = 6.0
	if active:
		sb.set_border_width_all(2)
		sb.border_color = Color.WHITE
	return sb


## 「CAM」行の、いまのカメラの由来つきの名前。R 由来のカット = 「R·Chase (R のカット 3/8)」、手動 = 「手動 3·Lead」(トラックに従っていないときも手動)。
func _cam_origin_text() -> String:
	var kind := _cam_eff_kind
	if _cam_following():
		var ev: Dictionary = _cam_track.evaluate(_replay.time)
		kind = int(ev["kind"])                                # 種類・由来・番号を、同じ時刻の評価で揃える
		if bool(ev["auto"]):
			return "R·%s (R のカット %d/%d)%s" % [ReplayCamera.name_of(kind), _cam_track.auto_ordinal(int(ev["index"])), _cam_track.auto_count(), "  見回し ON" if _look_on else ""]
	var nm := ReplayCamera.name_of(kind) + ((" %d" % (_cam_shown_spot() + 1)) if kind == ReplayCamera.FIXED else "")
	return "手動 %s·%s%s%s" % [ReplayCamera.key_text(kind), nm, "  見回し ON" if _look_on else "", "  飛行カメラ ON(F5)" if _fly_on else ""]


## 空港での補給(空港 段階 4。2026-11-28 ユーザー指示): 空港の敷地(舗装・芝)で、接地して停止した(速さ < 0.5 m/s)時点で、弾薬(GUN)・ミサイル(MSL)の数が初期値に戻る。
## 外観・表示の変更は無い(HUD の数字だけ)。標的は生き返らせない。ゲームモードを問わない。空港の外の地面・空中・墜落中は、補給しない。
func _update_resupply() -> void:
	if flight.crashed or not flight.wow or flight.vel.length() >= RESUPPLY_SPEED:
		return
	if weapons.ammo >= weapons.ammo_max and missile.is_full():
		return
	if str(flight.Gear.surface_at(flight, flight.pos)["kind"]) == "ground":
		return                                           # 空港の敷地の外
	weapons.resupply()
	missile.resupply()


## レバーの位置(−1〜+1。押し込む(出力を上げる)側が −1)。ジョイスティックが無ければ 0。
func _lever() -> float:
	return InputActions.joy_axis(&"joy_slider_up", &"joy_slider_down")


## スロットル。キー([ ])は、押している間だけ動かす。ジョイスティックのレバーは、動かしたら、その位置をそのまま使う。
## JP: レバーは絶対位置の軸。接続しただけでは位置が分からない(最初は 0 を報告する機種がある)ので、基準の位置から
## LEVER_MOVED 以上動くまでは使わない。基準は、場面に入ったとき(reset_to_start)と、キーで動かしたときの位置。
## 1 ステップごとの差でなく、基準からの差で見るので、ゆっくり動かしても効く。
func _update_throttle(delta: float) -> void:
	var keys := _axis(&"throttle_down", &"throttle_up")
	var lever := _lever()
	if _joy_pending_rebase:
		_joy_pending_rebase = false
		_joy_throttle_base = lever
		_joy_throttle_active = _joy_pending_keep
		_joy_pending_keep = false
	if keys != 0.0:
		_joy_throttle_active = false
		_joy_throttle_base = lever
		throttle = clampf(throttle + keys * THROTTLE_RATE * delta, 0.0, 1.0)
		return
	if absf(lever - _joy_throttle_base) > LEVER_MOVED:
		_joy_throttle_active = true
	if _joy_throttle_active:
		throttle = clampf(0.5 * (1.0 - lever), 0.0, 1.0)


func _process(delta: float) -> void:
	_al_msg_time = maxf(_al_msg_time - delta, 0.0)
	_update_replay_hud()
	_update_look(delta)
	_update_zoom(delta)
	_update_view()
	_update_overlay(delta)
	if debrief_on:
		_debrief_update()
	if replay_mode and _replay_range != null:
		_replay_range.update_visuals(not flight.crashed)
	else:
		game_range.update_visuals(not flight.crashed)


## 見回し。HAT(十字キーのボタン)とキー(E X S D)の入力を、視線の目標の角度にして、LOOK_RATE の速さで近づける。離すと正面に戻る。
## JP: 右が +、上が + の入力を、視線では 左が +(Basis の Y 軸まわりの正)にするので、符号を反転している。
func _update_look(delta: float) -> void:
	# JP: メニューを開いている間は、視線もその向きのまま止める(飛行の一時停止と同じ扱い)
	if not UiState.accepts_input():
		return
	var x := clampf(InputActions.joy_axis(&"joy_look_left", &"joy_look_right") + _axis(&"look_left", &"look_right"), -1.0, 1.0)
	var y := clampf(InputActions.joy_axis(&"joy_look_down", &"joy_look_up") + _axis(&"look_down", &"look_up"), -1.0, 1.0)
	_look_keys = x != 0.0 or y != 0.0
	if _look_keys:
		_mouse_yaw = 0.0                         # キー・HAT を使ったら、マウスの向きは捨てる(離すと正面へ戻る)
		_mouse_pitch = 0.0
	var target_yaw := -x * LOOK_YAW_MAX if x != 0.0 else _mouse_yaw
	var target_pitch := y * LOOK_PITCH_MAX if y != 0.0 else _mouse_pitch
	look_yaw = move_toward(look_yaw, target_yaw, LOOK_RATE * delta)
	look_pitch = move_toward(look_pitch, target_pitch, LOOK_RATE * delta)


## 墜落した位置を、地面の少し上へ戻す(そのままだと、地面の下から見ることになる)。
func _rest_on_ground() -> void:
	var radial: Vector3 = ColonyPhysics.radial_at(flight.pos)
	# JP: 地形があるときは、床でなく地面(地形の高さ + 0.5 m)の上へ戻す。山腹で墜落して、地形の中から見続けないため
	var rest_alt: float = flight.ground_height() + 0.5
	if radial.length() > 1.0 and ColonyPhysics.altitude_at(flight.pos) < rest_alt:
		var r := radial.normalized() * (ColonyPhysics.RADIUS - rest_alt)
		flight.pos = Vector3(flight.pos.x, r.y, r.z)


## 追尾視点(三人称)と一人称を切り替える。切り替えると、自機の外観を出す・隠す。
func toggle_third_person() -> void:
	third_person = not third_person
	if not (replay_mode and _look_on):   # 再生の見回し(;)の最中は、向きを保つ(トラックが一人称と追尾の境を越えても、操作中の向きが跳ばない)
		_mouse_yaw = 0.0                 # 視点を切り替えたら、見回しは正面にする(一人称で、後ろ向きの視線が残らないように)
		_mouse_pitch = 0.0
		look_yaw = 0.0
		look_pitch = 0.0
	if third_person:
		_refresh_own_visual()            # 初めて追尾視点にしたときに、モデルを読む(一人称のままなら読まない)
	if _own_visual != null:
		_own_visual.visible = third_person


## 自機の外観を、UiState.aircraft_visual に合わせて作り直す(追尾視点のときだけ。変わったときだけ。空 = 自作のジェット機)。
## JP: 一人称では読まない(場面に入るたびに、重いモデルを読んで止まらないため)。追尾視点にしたときに読む。
## JP: モデルはリポジトリに入れない(user://models/<名前>/)。消した・読めないときは、自作のジェット機へ戻る。
func _refresh_own_visual() -> void:
	if not third_person:
		return
	var name_now: String = UiState.aircraft_visual
	if aircraft_type != AircraftSpec.DEFAULT_NAME:                   # 追加の機種は、その機種の外観(諸元の `visual`)。無ければ自作のジェット機
		name_now = String(AircraftSpec.load_spec(aircraft_type).get("visual", ""))
	if name_now == _own_visual_name and _own_visual != null:
		return
	_own_visual_name = name_now
	if _own_visual != null:
		_own_visual.queue_free()
		_own_visual = null
	_own_rig = null
	_own_gear = []
	_own_gear_up = []
	_own_brakes = []
	_own_airbrake = null
	var length: float = float(AircraftSpec.load_spec(aircraft_type).get("length_m", Visual.TARGET_LENGTH))
	var made: Dictionary = Visual.create_rigged(name_now, length)
	_own_visual = made["node"]
	_own_rig = made["rig"]
	_own_gear = made["gear"]
	_own_gear_up = made.get("gear_up", [])
	_own_gear_bottom = float(made.get("gear_bottom_y", INF))
	_own_visual_offset = Vector3.ZERO
	var spec_v: Dictionary = AircraftSpec.load_spec(aircraft_type)
	_own_ground_level = spec_v.get("ground_visual_level", false) == true and flight.ground_pitch_deg > 0.0
	_ground_level_blend = 1.0 if flight.wow else 0.0                    # 地上で始めて V を押したとき、水平から機首上げへ回って見えないように
	if spec_v.has("visual_offset"):                          # 外観の中心が重心とずれる機種: 外観を、その分だけ動かす(脚の底をそろえる移動はしない)。外観に無い主脚は、車輪の位置に足す
		var vo: Array = spec_v["visual_offset"]
		_own_visual_offset = Vector3(0.0, -float(vo[1]), -float(vo[0]))
		_own_gear_bottom = INF
		if spec_v.has("gear_draw"):
			var ws := []
			for w in flight.wheels:
				ws.append(w)
			var drawn: Node3D = Visual.add_drawn_gear(_own_visual, ws, spec_v["gear_draw"], Vector2(float(vo[0]), float(vo[1])))
			var gl: Array = _own_gear.duplicate()
			gl.append(drawn)
			_own_gear = gl
	_own_rotors = []
	_rotor_spin = 1.0
	_own_prop_blades = null
	_own_prop_disc = null
	if spec_v.has("prop") and spec_v.has("visual_offset"):    # プロペラ機: スロットル 0 のときだけ、羽根(3 枚)を見せ、外観の半透明の円盤は隠す
		var pr: Dictionary = spec_v["prop"]
		var vo2: Array = spec_v["visual_offset"]
		var hub: Array = pr["hub"]
		var made_p: Dictionary = Visual.add_prop_blades(_own_visual, Vector2(float(hub[0]), float(hub[1])), float(pr["diameter_m"]), int(pr["blades"]), Vector2(float(vo2[0]), float(vo2[1])), float(pr.get("angle_deg", 0.0)), _prop_color(pr))
		_own_prop_blades = made_p["blades"]
		_own_prop_disc = made_p["disc"]
	if spec_v.has("rotors") and spec_v.has("visual_offset"):      # ヘリ: 主ロータ・テールロータの羽根(回る)と、半透明の円盤(速く回るとき)
		var vo3: Array = spec_v["visual_offset"]
		for rc in spec_v["rotors"]:
			var hub3: Array = rc["hub"]
			var made_r: Dictionary = Visual.add_rotor(_own_visual, Vector3(float(hub3[0]), float(hub3[1]), float(hub3[2])), float(rc["diameter_m"]), int(rc["blades"]),
				String(rc["axis"]), float(rc.get("chord_m", 0.4)), _prop_color(rc), Vector2(float(vo3[0]), float(vo3[1])))
			made_r["angle"] = 0.0
			made_r["rps"] = float(rc.get("rps", 5.0))
			_own_rotors.append(made_r)
	_own_visual.name = "OwnVisual"
	_own_visual.visible = third_person
	_own_airbrake = made.get("airbrake")
	if aircraft_type == AircraftSpec.DEFAULT_NAME and _own_airbrake == null:    # 板の動きは F-16 だけ(F-4EJ は抗力と HUD の表示だけ。零戦はエアブレーキ無し。user 指示 2026-11-30)。モデルに切り出せる板が無いときは、コードで足す板
		_add_airbrake_plates(_own_visual)
	elif aircraft_type != AircraftSpec.DEFAULT_NAME:
		_own_airbrake = null
	add_child(_own_visual)


## 諸元の `prop` の `color`([r, g, b])。無ければ、機体と同じ色(`Color(-1, 0, 0)` = 指定なし)。
func _prop_color(pr: Dictionary) -> Color:
	var c = pr.get("color", null)
	if typeof(c) == TYPE_ARRAY and c.size() == 3:
		return Color(float(c[0]), float(c[1]), float(c[2]))
	return Color(-1.0, 0.0, 0.0)


## スピードブレーキの外観: ノズルの左右に 1 組ずつ、上下 2 枚(計 4 枚)の「ワニ口」。前縁が蝶番で、後縁が上下に開く(F-16 の実機。user の説明)。
## モデル(k_f16 など)に専用の部品が無いので、全モデル共通でコードで足す。閉じている間は隠す(胴体に収まる)。位置・大きさは k_f16 の頂点の実測 + 近似(出典なし。見た目だけ)。
func _add_airbrake_plates(holder: Node3D) -> void:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.62, 0.64, 0.67)
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	for side in [-1.0, 1.0]:
		for up in [1.0, -1.0]:                           # 上の板・下の板
			# 上の板は、組の上半分(蝶番は、その上の前縁)、下の板は、下半分(蝶番は、その下の前縁)。閉じると合わさって 1 枚。開くと蝶番を中心に上と下へ開き、真ん中には何も無い
			var hinge := Node3D.new()                    # 蝶番(前縁の外側の辺)。機首 = −Z なので、板は +Z(後ろ)へ伸びる
			hinge.position = Vector3(side * BRAKE_X, BRAKE_Y + up * BRAKE_HINGE_OFFSET, BRAKE_Z_HINGE)
			hinge.visible = false
			hinge.set_meta(&"up", up)
			var plate := MeshInstance3D.new()
			var box := BoxMesh.new()
			box.size = Vector3(BRAKE_WIDTH, BRAKE_THICKNESS, BRAKE_LENGTH)
			plate.mesh = box
			plate.material_override = mat
			plate.position = Vector3(0.0, 0.0, BRAKE_LENGTH * 0.5)      # 蝶番から後ろへ(薄い板)
			hinge.add_child(plate)
			holder.add_child(hinge)
			_own_brakes.append(hinge)


func _update_airbrake_plates() -> void:
	if _own_airbrake != null:
		_own_airbrake.set_open(flight.airbrake_pos)
		return
	# 開度・動く速さ・脚を出したときの上限(42°)は、物理の側(`F16Flight.airbrake_pos`)が持つ。外観は、それを角度にするだけ
	for hinge: Node3D in _own_brakes:
		hinge.visible = flight.airbrake_pos > 0.01
		# X 軸まわりの正の回転は、後縁(+Z)を下げる。上の板は負(後縁が上へ)、下の板は正
		hinge.basis = Basis(Vector3.RIGHT, -float(hinge.get_meta(&"up")) * deg_to_rad(BRAKE_MAX_DEG) * flight.airbrake_pos)


## 水平尾翼・エルロン・ラダー・前縁フラップ・スピードブレーキを、いまの舵角に合わせる(追尾視点のときだけ)。
func _apply_own_rig(alpha_deg: float) -> void:
	if not _own_rotors.is_empty():                     # ヘリ: 地上でコレクティブ 0 のときは、ゆっくり(羽根が見える)。それ以外は、速く回って、半透明の円盤が出る
		var dt := get_process_delta_time()
		for rt in _own_rotors:
			rt["angle"] = fposmod(float(rt["angle"]) + TAU * float(rt["rps"]) * _rotor_spin * dt, TAU)
			(rt["spinner"] as Node3D).basis = Basis(rt["axis"] as Vector3, float(rt["angle"]))
			(rt["disc"] as Node3D).visible = _rotor_spin > 0.35        # 速いときだけ、半透明の円盤(遅いと羽根が見える)
	if _own_prop_blades != null:
		var idle: bool = flight.throttle < 0.02
		_own_prop_blades.visible = idle
		if is_instance_valid(_own_prop_disc):
			_own_prop_disc.visible = not idle
	for g in _own_gear:                                  # 脚を出したときだけ見える部品(着陸時の外観)。表示の切り替えだけ
		if is_instance_valid(g) and (g as Node3D).visible != flight.gear_down:
			(g as Node3D).visible = flight.gear_down
	for g in _own_gear_up:                               # 脚を上げたときだけ見える部品(脚庫のくぼみを埋める板)
		if is_instance_valid(g) and (g as Node3D).visible == flight.gear_down:
			(g as Node3D).visible = not flight.gear_down
	if _own_rig == null:
		return
	var s: Dictionary = flight.surfaces()
	s["lef"] = flight.lef_deflection(alpha_deg)
	s["flap"] = flight.flap_pos
	s["airbrake"] = flight.airbrake_pos
	s["gear_up"] = 0.0 if flight.gear_down else 1.0       # 脚を上げたら 1(rig.json の source = gear_up。扉を閉じる静止した姿。アニメーションは無い)
	_own_rig.apply(s)


## ILS 自動着陸のデモ(U キー)。開始: ILS の進入が範囲に入っている(指示器が出ている)とき。脚が上がっていれば、下ろす。
## 動いている間: 操縦入力(スティック・ペダル・スロットルのキー・レバー・ホイールブレーキ・エアブレーキ)があれば、その場で解除する。完了(停止)で終わる。
func _toggle_autoland() -> void:
	if _autoland != null:
		_cancel_autoland("AUTOLAND 解除")
		return
	if flight.crashed:
		return
	if flight.ROTOR_RADIUS > 0.0:                                  # ヘリ: ILS でなく、着陸帯(滑走路の交差点)へ降りる
		_start_heli_autoland()
		return
	if not hud.ils_on or _ils_sel < 0 or _ils_sel >= _ils_all.size():
		_say_autoland("AUTOLAND: ILS の進入が範囲に入っていない(脚を出して、進入路へ)", true)
		return
	_al_approach = _ils_all[_ils_sel]
	if _al_approach["kind"] == "circ":
		_say_autoland("AUTOLAND: %s(円周方向)は手動で(自動着陸は対象外)" % _al_approach["name"], true)
		return
	var dev0: Dictionary = AirportScript.ils_deviation(_al_approach, ColonyPhysics.angle_deg_at(flight.pos), flight.pos.x, float(flight.flight_data()["altitude_abs"]))
	if float(dev0["along"]) < AUTOLAND_MIN_ALONG or absf(float(dev0["gs_deg"])) > AUTOLAND_MAX_GS_DEV or absf(float(dev0["loc_deg"])) > AUTOLAND_MAX_LOC_DEV:
		_say_autoland("AUTOLAND: 進入路に乗ってから(接地点の手前 %d m 以上・針がほぼ中央)" % int(AUTOLAND_MIN_ALONG), true)
		return
	var speed_now: float = flight.vel.length()
	var v_base: float = Autoland.approach_speed(flight, aircraft_type == AircraftSpec.DEFAULT_NAME)       # 進入速度(m/s。1 G)。F-16 は 80
	var speed_max: float = AUTOLAND_MAX_SPEED * v_base / Autoland.APPROACH_SPEED
	if speed_now > speed_max:
		_say_autoland("AUTOLAND: 速度を落としてから(%d kt 以下。いま %d kt)" % [int(speed_max * MS_TO_KT), int(speed_now * MS_TO_KT)], true)
		return
	if absf(wrapf(heading_deg() - float(_al_approach["heading"]), -180.0, 180.0)) > AUTOLAND_MAX_HEADING_DEV:
		_say_autoland("AUTOLAND: 機首をコースに向けてから(%d° 以内)" % int(AUTOLAND_MAX_HEADING_DEV), true)
		return
	_al_parked = false
	flight.gear_down = true
	_al_log_begin(dev0)
	_autoland = Autoland.new()
	_autoland.reset(throttle, flight, fcs.direct, v_base)
	_al_lever0 = _lever()
	_say_autoland("AUTOLAND 開始(ILS %s)。操縦入力で解除" % _al_approach["name"])


## 自動着陸が終わったとき、レバーを使っていても、スロットルがレバーの位置へ跳ばないようにする(レバーを動かすまで、今のスロットルを保つ)。
func _release_lever() -> void:
	_joy_throttle_active = false
	_joy_throttle_base = _lever()


## Android の画面に合わせる(user 指示 2026-12-03。試して、だめなら戻す):
## JP: 視野角: カメラの視野角は縦で固定(70°)なので、横長の画面(2.25:1)では横が約 115° に広がり、追尾視点で左右の端が
## 大きく歪んだ。横を PC(16:9)の約 102° にそろえる(縦は約 58° になる)。
## レーダー: 右下だとスティックと重なるので、右上のボタンの枠の空き(3 段目の左の 2 つ)の中央へ移す(ボタンと少し重なる)。
func _android_view_setup() -> void:
	var vs: Vector2 = get_viewport().get_visible_rect().size
	var aspect: float = vs.x / maxf(vs.y, 1.0)
	var pc_half_h: float = tan(deg_to_rad(camera.fov * 0.5)) * 16.0 / 9.0      # PC(16:9)の横の半角の tan
	if aspect > 16.0 / 9.0:
		camera.fov = rad_to_deg(2.0 * atan(pc_half_h / aspect))
	hud.radar_center = TouchControlsScript.radar_center(vs)


## 自動着陸の最中か(Android のタッチ操作の ILS-AUTO のボタンを、点灯させる。`touch_controls.gd`)。
func autoland_active() -> bool:
	return _autoland != null

# --- 自動保存(飛行は常に記録し、CHUNK_FRAMES(10 秒)ごとにファイルへ追記する) ---------------------

## 設定(UiState.replay_enabled)と記録の状態を合わせる。切ったら、書き残しを出して、ファイルを閉じる(次に ON にすると、新しいファイル)。
func _autosave_sync() -> void:
	var want: bool = UiState.replay_enabled
	if recorder.enabled == want:
		return
	if not want:
		_autosave_close()
		recorder.keep_pending = false
		game_range.drop_recorded_events()
	recorder.enabled = want
	game_range.record_events = want
	_auto_failed = false
	if want:
		recorder.mark_cut()                      # OFF の間の位置の飛びを、補間しない(新しいファイルの先頭も不連続)


## 機体かゲームモードが変わったら、記録を新しいファイルに分ける(R4。user 指示 2026-12-09: 1 ファイル = 1 機体・1 ゲームモード)。
## いまのファイルを閉じ(短ければ消える)、メモリの記録も捨てる。次の _autosave_tick が新しいファイルを始める。出発の変更・墜落の再スタートでは分けない。
func _split_recording_if_changed() -> void:
	var key := "%s|%d" % [SceneRouter.aircraft_type, int(UiState.game_mode)]
	if _rec_key != "" and key != _rec_key:
		_autosave_close()
		recorder.clear()
		game_range.drop_recorded_events()
	_rec_key = key


## 自動保存のファイルを閉じる: 書き残しを出して、記録が短ければ(UiState.replay_min_seconds)ファイルを消す。いま再生しているファイルは消さない。
## leaving = 場面を出る(終了を含む)とき。再生中のファイルでも消す(もう読まない。2026-12-11 user 指示。F6 で見たまま終了すると、残っていた)。
func _autosave_close(leaving := false) -> void:
	_autosave_flush()
	var path := _auto_path
	_auto_path = ""
	if path != "" and (leaving or not (replay_mode and _replay_path == path)) and ReplayExport.source_path() != path:         # 書き出し中のファイルは消さない。再生中のファイルは、場面を出るときだけ消す
		ReplayFile.discard_if_short(path, float(UiState.replay_min_seconds))


func _autosave_tick() -> void:
	_autosave_sync()
	if not recorder.enabled or _auto_failed:
		return
	if _auto_path == "":
		_autosave_start()
		if _auto_path == "":
			return
	if recorder.pending_count() >= ReplayFile.CHUNK_FRAMES:
		_autosave_flush()


func _autosave_start() -> void:
	if autosave_path_override == "" and (DisplayServer.get_name() == "headless" or UiState.cfg_path != "user://ui.cfg"):
		_auto_failed = true                                  # 検査(headless・検査用の設定)では、利用者の本物の user://replays に書かない・掃除しない
		recorder.keep_pending = false
		return
	var terrain = shell.terrain if shell != null else null
	var header: Dictionary = ReplayFile.make_header(aircraft_type, terrain, PackedFloat64Array(), int(UiState.game_mode))
	var path: String = autosave_path_override if autosave_path_override != "" else ReplayFile.default_path()
	var err: int = ReplayFile.begin(path, header)
	if err != OK:
		_auto_failed = true
		_replay_notice("REPLAY: 自動保存を始められない(%s)。記録はメモリだけ(F6 で再生できる)" % error_string(err), true)
		recorder.keep_pending = false
		return
	_auto_path = path
	recorder.keep_pending = true
	if autosave_path_override == "":
		ReplayFile.prune(ReplayFile.LIMIT_BYTES, path)         # 合計が上限(100 MB)を超えていたら、古いものから消す


## 溜まったフレームを、ファイルへ追記する。失敗しても飛行は続け、通知は 1 度だけ出す。
func _autosave_flush() -> void:
	if _auto_path == "" or recorder.pending_count() == 0:
		return
	var err: int = ReplayFile.append_chunk(_auto_path, recorder.take_pending(), recorder.take_pending_world())
	if err != OK and not _auto_failed:
		_auto_failed = true
		recorder.keep_pending = false
		_replay_notice("REPLAY: 保存に失敗(%s)。以後の記録はファイルに書かない" % error_string(err), true)


## F6: いまの飛行の記録を再生する。ファイルへ書いてあれば、そのファイルを(カメラ・トラックもそこへ保存できる)。書けていなければ、メモリを。
func replay_toggle() -> void:
	if replay_mode:
		replay_stop()
		return
	if not UiState.replay_enabled:
		_replay_notice("REPLAY: リプレイ機能が OFF(F1 のメニューで ON にできる)", true)
		return
	_autosave_flush()
	if not _auto_failed and _auto_path != "" and _auto_path != ReplayFile.NULL_SINK and FileAccess.file_exists(_auto_path):
		if replay_open_file(_auto_path):
			return
	_replay_path = ""
	_look_end()
	_cam_track = ReplayCameraTrack.new()                      # 前のファイルのカット割りを持ち越さない(メモリ再生は、保存しない)
	_cam_track_path = ""
	var wf: Array = recorder.world_frames()
	replay_start(recorder.frames(), {"aircraft": aircraft_type}, "メモリ", wf[0], wf[1])


## F7: リプレイの選択画面を開く(もう一度で閉じる)。開いている間は、飛行・再生を止め、マウスを出す。
func replay_browser_toggle() -> void:
	if _browser != null:
		_browser.close()
		return
	if not UiState.replay_enabled:
		_replay_notice("REPLAY: リプレイ機能が OFF(F1 のメニューで ON にできる)", true)
		return
	_autosave_flush()
	_look_end()                                            # 見回し ON のまま開かない(書き出しは、ファイルのトラックを読む。終わりの記録を置いて書く)
	_browser = ReplayBrowser.new()
	_browser.current_path = _replay_path
	_browser.protected_paths = [_auto_path, ReplayExport.source_path()]       # 記録中・書き出し中は、F7 から消せない(再生中は current_path)
	_browser.play_requested.connect(_on_browser_play)
	_browser.export_requested.connect(_on_browser_export)
	_browser.track_deleted.connect(_on_browser_track_deleted)
	_browser.closed.connect(_on_browser_closed)
	_browser_mouse_mode = Input.mouse_mode
	add_child(_browser)
	UiState.set_menu_open(true)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _close_browser() -> void:
	if _browser != null:
		_browser.close()


func _on_browser_closed() -> void:
	_browser = null
	UiState.set_menu_open(false)
	Input.mouse_mode = _browser_mouse_mode
	if _cam_track_path != "":                             # ブラウザで、いまのトラックのコメントを直したかもしれない
		_cam_track.comment = str(ReplayFile.track_info(_cam_track_path)["comment"])


func _on_browser_play(path: String, track_path: String) -> void:
	_close_browser()
	replay_open_file(path, "", track_path)


## F7 の「書き出し」: 別インスタンスで動画にする(R6)。始められたら、選択画面を閉じて飛行・再生へ戻る(書き出しは裏で進む)。
func _on_browser_export(path: String, track_path: String) -> void:
	var err: String = ReplayExport.start(path, track_path)
	if err != "":
		_replay_notice("書き出せない: %s" % err, true)
		return
	_close_browser()
	_replay_notice("書き出しを始めた(別の窓で描く。終わると通知が出る。区間はトラックのイン/アウト)")


func _on_browser_track_deleted(path: String) -> void:
	if path == _cam_track_path:
		_cam_track_path = ""                              # 消えたファイルへ、書き戻さない(次の編集で、新しく作る)


## ファイルを開いて再生する。開けたら true。label = 通知の先頭に付ける(何番目か)。
## track_path = 使うカメラ・トラック("" = そのファイルの最新)。その内容をコピーして作業用にする(最初に編集するまで、新しいファイルは作らない)。
func replay_open_file(path: String, label := "", track_path := "") -> bool:
	_look_end()                                            # 再生中なら、いまのトラックに、見回しの終わりを置く(読めなくて断ったときも、終える)
	var r: Dictionary = ReplayFile.load_file(path)
	if not bool(r["ok"]):
		_replay_notice("REPLAY: 読めない(%s)" % str(r["error"]), true)
		return false
	var header: Dictionary = r["header"]
	if str(header.get("aircraft", "")) != aircraft_type:
		_replay_notice("REPLAY: 機体が違う(記録 %s、いま %s)。F2 で機体を合わせてから" % [str(header.get("aircraft", "?")), aircraft_type], true)
		return false
	var terrain = shell.terrain if shell != null else null
	var warn: PackedStringArray = ReplayFile.compare(header, terrain)
	if not warn.is_empty():
		_replay_notice("REPLAY: 注意 %s%s(表示が崩れる恐れ)" % [warn[0], "" if warn.size() == 1 else " ほか %d 件" % (warn.size() - 1)])
	var old_track = _cam_track
	var old_track_path := _cam_track_path
	var old_path := _replay_path
	_cam_track = ReplayCameraTrack.new()
	var tracks: Array = ReplayFile.track_files(path)
	var use := track_path if track_path != "" else (str(tracks[0]) if not tracks.is_empty() else "")
	if use != "":
		_cam_track.load_file(use)                        # 最新(または選んだ)トラックのコピーが、作業用になる
	_cam_track_path = ""
	_replay_path = path
	if not replay_start(r["frames"], header, label + path.get_file(), r["world"], r["texts"]):
		_cam_track = old_track                           # 断られたら、いまの再生の状態を変えない
		_cam_track_path = old_track_path
		_replay_path = old_path
		return false
	return true


## 作業用のカメラ・トラックを、再生中のファイルの横へ保存する。最初の保存で、新しいファイル(`<名前>.dfrp.<日時>.cam`)にする。メモリの再生では保存しない。
func _cam_track_persist() -> void:
	if _replay_path == "":
		return
	if _cam_track_path == "":
		_cam_track_path = ReplayFile.new_track_path(_replay_path)
	var err: int = _cam_track.save(_cam_track_path)
	if err != OK and not _cam_save_failed:
		_cam_save_failed = true
		_replay_notice("REPLAY: カメラ・トラックを保存できない(%s)" % error_string(err), true)


## リプレイの通知は、左上の通知(Screenshot.notify)に出す。HUD の行は、地面の色に紛れ、他の行が増えると画面の外へ出るため(user の実機で見えなかった。2026-12-06)。
func _replay_notice(text: String, refused := false) -> void:
	Screenshot.notify(text)
	if refused:
		SoundManager.play("ui_deny", "ui", -6.0)


## refused = 断った(自動着陸を始めない)。断る音を鳴らす。
func _say_autoland(text: String, refused := false) -> void:
	_al_msg = text
	_al_msg_time = 5.0
	if refused:
		SoundManager.play("ui_deny", "ui", -6.0)


func _cancel_autoland(text: String) -> void:
	_al_log_end(text)
	_autoland = null
	_release_lever()
	_say_autoland(text)


## 自動着陸の 1 ステップ(`_physics_process` から。操縦入力をここで上書きする)。
func _step_autoland(delta: float) -> void:
	if flight.crashed or _user_override() or not flight.gear_down:
		_cancel_autoland("AUTOLAND 解除(操縦入力)" if not flight.crashed else "AUTOLAND 終了(墜落)")
		return
	if flight.ROTOR_RADIUS > 0.0:
		_step_heli_autoland(delta)
		return
	var d: Dictionary = flight.flight_data()
	var dev: Dictionary = AirportScript.ils_deviation(_al_approach, ColonyPhysics.angle_deg_at(flight.pos), flight.pos.x, float(d["altitude_abs"]))
	var vs: float = flight.vel.dot(ColonyPhysics.up_at(flight.pos))
	var done: bool = _autoland.update(dev, float(_al_approach["heading"]), heading_deg(), float(d["roll_deg"]), vs, flight.vel.length(), float(d["altitude"]), flight.wow, float(d["felt_g"]), delta, float(d["pitch_deg"]), flight.omega)
	var course_d: Vector2 = _al_approach["dir"]                  # 接地の直前の姿勢合わせ(バンク 0°・機首を滑走路へ。主脚の左右を同時に接地させる)
	var course_v := Vector3(course_d.x, 0.0, 0.0) if course_d.x != 0.0 else (ColonyPhysics.spinward_at(flight.pos) as Vector3).normalized() * course_d.y
	_autoland.align_attitude(flight, ColonyPhysics.up_at(flight.pos), course_v, float(d["altitude"]), delta)
	stick_pitch = _autoland.stick_pitch
	stick_roll = _autoland.stick_roll
	pedal = _autoland.pedal
	throttle = _autoland.throttle
	flight.brake = _autoland.brake
	flight.airbrake = _autoland.airbrake
	_al_log_step(dev, d, delta)
	if done:
		_al_log_end("DONE")
		_autoland = null
		_al_parked = true
		_release_lever()
		_say_autoland("AUTOLAND 完了(停止)")


## ヘリの着陸帯(最も近い空港の、2 本の滑走路の交差点)までの位置: {"rel": Vector2(軸方向, スピンワード。着陸帯から見た自機の位置 m)、"pad": {"angle", "axial"}}。空港が無ければ空。
func _heli_pad_rel() -> Dictionary:
	var angle: float = ColonyPhysics.angle_deg_at(flight.pos)
	if _autoland != null and not _heli_pad.is_empty():            # 自動着陸の最中は、開始のときの着陸帯に固定(空港が複数あっても、途中で入れ替えない)
		return {"rel": Vector2(flight.pos.x - float(_heli_pad["axial"]), deg_to_rad(wrapf(angle - float(_heli_pad["angle"]), -180.0, 180.0)) * AirportScript.RADIUS), "pad": _heli_pad}
	if shell == null or shell.terrain == null:
		return {}
	var best := {}
	var best_d := 1.0e12
	for ap in shell.terrain.airports():
		var pad: Dictionary = ap.crossing()
		var rel := Vector2(flight.pos.x - float(pad["axial"]), deg_to_rad(wrapf(angle - float(pad["angle"]), -180.0, 180.0)) * AirportScript.RADIUS)
		if rel.length() < best_d:
			best_d = rel.length()
			best = {"rel": rel, "pad": pad}
	return best


## 機体の水平の速度: (軸方向, スピンワード)(m/s)。
func _heli_vel_h() -> Vector2:
	var spinward: Vector3 = ColonyPhysics.spinward_at(flight.pos)
	var v_spin := 0.0
	if spinward.length_squared() > 0.5:
		v_spin = flight.vel.dot(spinward.normalized())
	return Vector2(flight.vel.x, v_spin)


## ヘリの自動着陸を始める(U)。着陸帯が 5 km 以内・300 m 以上離れている・進入角で降りられる高さ(高すぎない)が条件。
func _start_heli_autoland() -> void:
	var info: Dictionary = _heli_pad_rel()
	if info.is_empty():
		_say_autoland("AUTOLAND: 空港が無い(着陸帯は、空港の滑走路の交差点)", true)
		return
	var rel: Vector2 = info["rel"]
	var dist: float = rel.length()
	if dist > HELI_AUTOLAND_MAX_DIST:
		_say_autoland("AUTOLAND: 着陸帯(滑走路の交差点)まで %d m 以内に(いま %d m)" % [int(HELI_AUTOLAND_MAX_DIST), int(dist)], true)
		return
	if dist < HELI_AUTOLAND_MIN_DIST:
		_say_autoland("AUTOLAND: 着陸帯から %d m 以上離れてから(進入角で降りるため。いま %d m)" % [int(HELI_AUTOLAND_MIN_DIST), int(dist)], true)
		return
	var d: Dictionary = flight.flight_data()
	var agl: float = float(d["altitude"])
	if flight.wow or agl < HELI_AUTOLAND_MIN_AGL:
		_say_autoland("AUTOLAND: 高度 %d m 以上に上がってから(地上・低空では始めない)" % int(HELI_AUTOLAND_MIN_AGL), true)
		return
	if agl > HeliAutoland.HOVER_AGL + dist * tan(deg_to_rad(HELI_AUTOLAND_MAX_ELEV_DEG)):
		_say_autoland("AUTOLAND: 高すぎる(進入角 %d° で降りられる高さまで下げてから)" % int(HeliAutoland.GLIDE_DEG), true)
		return
	var thr_hover: float = flight.MASS * ColonyPhysics.SURFACE_GRAVITY / flight.ROTOR_THRUST_MAX
	_al_parked = false
	_heli_pad = info["pad"]
	_autoland = HeliAutoland.new()
	_autoland.reset(rel, agl, thr_hover, throttle)
	_al_approach = {"name": "PAD(交差点)", "kind": "pad", "heading": _autoland.course}
	_al_log_begin({"along": dist, "lateral": 0.0, "loc_deg": 0.0, "gs_deg": 0.0})
	_al_lever0 = _lever()
	_say_autoland("AUTOLAND 開始(着陸帯 = 滑走路の交差点。進入角 %d°)。操縦入力で解除" % int(HeliAutoland.GLIDE_DEG))


## ヘリの自動着陸の 1 ステップ。
func _step_heli_autoland(delta: float) -> void:
	var info: Dictionary = _heli_pad_rel()
	if info.is_empty():
		_cancel_autoland("AUTOLAND 解除(着陸帯が無い)")
		return
	var d: Dictionary = flight.flight_data()
	var vs: float = flight.vel.dot(ColonyPhysics.up_at(flight.pos))
	var rel: Vector2 = info["rel"]
	var done: bool = _autoland.update(rel, _heli_vel_h(), heading_deg(), float(d["pitch_deg"]), float(d["roll_deg"]), float(d["altitude"]), vs, flight.wow, float(d["felt_g"]), delta)
	stick_pitch = _autoland.stick_pitch
	stick_roll = _autoland.stick_roll
	pedal = _autoland.pedal
	throttle = _autoland.throttle
	var c := Vector2(cos(deg_to_rad(_autoland.course)), sin(deg_to_rad(_autoland.course)))
	_al_log_step({"along": -rel.dot(c), "lateral": rel.dot(Vector2(-c.y, c.x))}, d, delta)
	if done:
		_al_log_end("DONE")
		_autoland = null
		_al_parked = true
		_release_lever()
		_say_autoland("AUTOLAND 完了(着陸)")


## 操縦入力があるか(自動着陸を、その場で解除する)。キー・ジョイスティックのスティック・ペダル・スロットルのキー・レバーの動き・ブレーキ。
func _user_override() -> bool:
	if _axis(&"stick_push", &"stick_pull") != 0.0 or _axis(&"stick_left", &"stick_right") != 0.0 or _axis(&"pedal_left", &"pedal_right") != 0.0:
		return true
	if _axis(&"throttle_down", &"throttle_up") != 0.0:
		return true
	if absf(InputActions.joy_axis(&"joy_push", &"joy_pull")) > AUTOLAND_STICK_DEADZONE or absf(InputActions.joy_axis(&"joy_left", &"joy_right")) > AUTOLAND_STICK_DEADZONE:
		return true
	if absf(InputActions.joy_axis(&"joy_yaw_left", &"joy_yaw_right")) > AUTOLAND_STICK_DEADZONE:
		return true
	if absf(_lever() - _al_lever0) > LEVER_MOVED:
		return true
	return InputActions.pressed(&"wheel_brake") or InputActions.pressed(&"airbrake")


## ILS 風の進入(HUD の中の模擬。空港 段階 3)。脚を出していると、HUD は NAV から ILS になる。進入(36 / 18 / 27)の自動の選択と、偏差・VS・AOA の値を HUD に渡す。
## 自動: 範囲に入った進入(横のずれ角が最小)を選び、範囲から外れるまで保つ(別の空港に近づいて、そちらの範囲に入れば、今のが外れたときに切り替わる)。
## 手動(I キー): 近い順に 1 つずつ。範囲外でも、選んだままにする(`ILS 36 -- MAN` と出る)。戻り値 = HUD のモードの文字("NAV" か "ILS ...")。
func _update_ils(d: Dictionary) -> String:
	hud.ils_on = false
	hud.vs_ms = flight.vel.dot(ColonyPhysics.up_at(flight.pos))
	hud.aoa_deg = float(d["alpha"])
	hud.aoa_on = flight.gear_down
	if flight.ROTOR_RADIUS > 0.0:                              # ヘリ: ILS・AOA 指示器は出さない(VS は HUD が出す)
		hud.aoa_on = false
		return "NAV"
	if not flight.gear_down or _ils_all.is_empty():           # 空港が無い陸では、ILS は出ない(NAV のまま)
		return "NAV"
	var angle: float = ColonyPhysics.angle_deg_at(flight.pos)
	var devs: Array = []
	for ap in _ils_all:
		devs.append(AirportScript.ils_deviation(ap, angle, flight.pos.x, float(d["altitude_abs"])))
	var heading: float = hud.heading_deg
	if not _ils_manual:
		if _ils_sel < 0 or _ils_sel >= _ils_all.size() or not AirportScript.ils_in_capture(_ils_all[_ils_sel], devs[_ils_sel], heading):
			_ils_sel = -1
			var best := INF
			for i in _ils_all.size():
				if AirportScript.ils_in_capture(_ils_all[i], devs[i], heading) and absf(float(devs[i]["loc_deg"])) < best:
					best = absf(float(devs[i]["loc_deg"]))
					_ils_sel = i
	if _ils_sel < 0 or _ils_sel >= _ils_all.size():
		return "ILS --"
	var sel: Dictionary = _ils_all[_ils_sel]
	var dev: Dictionary = devs[_ils_sel]
	var tag := "MAN" if _ils_manual else "AUTO"
	var in_range: bool = float(dev["along"]) >= AirportScript.ILS_MIN_ALONG and float(dev["along"]) <= float(sel["range"])
	if not in_range or (_ils_manual and absf(float(dev["loc_deg"])) > 60.0):
		return "ILS %s %s -- %s" % [sel["name"], sel["airport"], tag]
	hud.ils_on = true
	hud.ils_loc_dev = float(dev["loc_deg"])
	hud.ils_gs_dev = float(dev["gs_deg"])
	hud.ils_dist_m = float(dev["along"])
	return "ILS %s %s %s" % [sel["name"], sel["airport"], tag]


## I キー: ILS の進入の選択。自動 → 近い順に手動で 1 つずつ → 自動。
func _ils_cycle() -> void:
	if _ils_all.is_empty():
		return
	var angle: float = ColonyPhysics.angle_deg_at(flight.pos)
	var order: Array = range(_ils_all.size())
	var dist := {}
	for i in _ils_all.size():
		var dv: Dictionary = AirportScript.ils_deviation(_ils_all[i], angle, flight.pos.x, 0.0)
		dist[i] = Vector2(float(dv["along"]), float(dv["lateral"])).length()          # 接地点までの、床に沿った距離
	order.sort_custom(func(a, b): return dist[a] < dist[b])
	if not _ils_manual:
		_ils_manual = true
		_ils_sel = order[0]
		return
	var idx: int = order.find(_ils_sel) + 1
	if idx >= order.size():
		_ils_manual = false
		_ils_sel = -1
	else:
		_ils_sel = order[idx]


## カメラと HUD を、機体の状態に合わせる。
## JP: カメラは、直前と現在の物理ステップの間を補う(150 m/s では 1 ステップで 2.5 m 進み、描画の周期と合わないと、ガクつく)。
func _update_view() -> void:
	var t := clampf(Engine.get_physics_interpolation_fraction(), 0.0, 1.0)
	var q: Quaternion = _prev_quat.slerp(flight.basis.get_rotation_quaternion(), t)
	# JP: 視線のずれは、機体の姿勢の上に重ねる(先に機体の上向きまわりに首を振り、次にその向きの右向きまわりに上下)
	var look := Basis(Vector3.UP, deg_to_rad(look_yaw)) * Basis(Vector3.RIGHT, deg_to_rad(look_pitch))
	var pos := _prev_pos.lerp(flight.pos, t)
	if third_person:
		# JP: 追尾: 見回しの向きに合わせて、機体のまわりを回る(機体の局所で、後ろ = +z、上 = +y)。HUD は機体の向きの前方が画面中央の約束なので、見回さない間は合う
		var cam_basis := Basis(q) * look
		var cam_pos: Vector3 = pos + cam_basis * Vector3(0.0, CHASE_UP, CHASE_BACK) * chase_zoom
		# JP: 追尾のカメラは、地面(舗装・芝の重ね高さを含む)より下へ潜らない。潜りそうなら、その場の上向きへ持ち上げる(見回しの向きは、そのまま)
		var cam_h: float = flight.Gear.height_above_surface_at(flight, cam_pos)
		if cam_h < CHASE_GROUND_MARGIN:
			cam_pos += ColonyPhysics.up_at(cam_pos) * (CHASE_GROUND_MARGIN - cam_h)
		camera.global_transform = Transform3D(cam_basis, cam_pos)
		# 脚を出しているときは、外観の脚の底が、実際に接地した車輪の位置(重心の WHEEL_Z − 沈み の下)に来るよう、外観を上下に動かす(外観の中心 = 重心でなく、脚を含めた形の中心。沈み込んで見えるのを防ぐ)
		var gear_shift := 0.0
		if flight.gear_down and _own_gear_bottom < 1.0e8:
			gear_shift = -(flight.WHEEL_Z - flight.wheel_depth) - _own_gear_bottom
		elif flight.gear_fixed and flight.ROTOR_RADIUS > 0.0:     # ヘリ(スキッド): 外観は、潰れも凹みもしない。ばねの沈み(wheel_depth)の分だけ外観を上げて、スキッドを接地面に「置く」(外観の底 = 車輪の位置 = WHEEL_Z)
			gear_shift = flight.wheel_depth
		var vis_local := Transform3D(Basis.IDENTITY, Vector3(0.0, gear_shift, 0.0) + _own_visual_offset)
		if _own_ground_level:                                  # 地上(接地中)は、主脚の接地点のまわりに、機首を下げて、外観を水平に見せる(橇の先端と車輪が、そろって地面に着く)。離陸すると、ゆっくり元の機首上げに戻る
			_ground_level_blend = move_toward(_ground_level_blend, 1.0 if flight.wow else 0.0, 2.0 * get_process_delta_time())
			var pb: Vector3 = flight.ground_pivot_body()
			var pivot := Vector3(0.0, -pb.z, -pb.x)                # 機体軸 → 外観の局所(x 前 → −Z、z 下 → −Y)
			var rv := Basis(Vector3.RIGHT, -deg_to_rad(flight.ground_pitch_deg) * _ground_level_blend)
			vis_local = Transform3D(rv, pivot - rv * pivot) * vis_local
		_own_visual.transform = Transform3D(Basis(q), pos) * vis_local
	else:
		camera.global_transform = Transform3D(Basis(q) * look, pos)
	if replay_mode:
		_apply_replay_camera(pos, q)
	var d: Dictionary = flight.flight_data()
	if flight.ROTOR_RADIUS > 0.0:                                      # ヘリのロータの回転の割合は、視点(一人称・追尾)・外観の有無を問わず毎フレーム更新する(音も使う)
		var rotor_idle: bool = flight.wow and flight.throttle < 0.02 and flight.vel.length() < 1.0
		_rotor_spin = move_toward(_rotor_spin, 0.0 if rotor_idle else 1.0, get_process_delta_time() / (ROTOR_SPINDOWN_S if rotor_idle else ROTOR_SPINUP_S))
	if third_person:
		_apply_own_rig(float(d["alpha"]))
		_update_airbrake_plates()
	var g: float = fcs.measured_load(flight, d)
	max_g = maxf(max_g, g)
	hud.airspeed = d["speed"]
	hud.altitude = d["altitude_abs"]
	hud.radar_altitude = d["altitude"]
	hud.heading_deg = heading_deg()
	hud.pitch_deg = d["pitch_deg"]
	hud.roll_deg = d["roll_deg"]
	hud.fpm_offset_deg = _fpm_offset()
	hud.g_load = g
	hud.max_g = max_g
	hud.spin_dir = spin_dir()
	hud.mach = d["mach"]
	hud.throttle = throttle
	hud.airbrake = flight.airbrake
	hud.gear_down = flight.gear_down
	hud.gear_warn = flight.gear_overspeed(float(d["speed"]))
	hud.flap_deg = flight.flap_pos
	hud.wheel_brake = flight.brake > 0.5 and flight.WHEEL_BRAKE > 0.0
	hud.parked = flight.WHEEL_BRAKE > 0.0 and flight.wow and flight.vel.length() < 0.5 and flight.throttle < 0.1
	hud.heli = flight.ROTOR_RADIUS > 0.0
	hud.heli_signed = UiState.heli_signed_speed
	if hud.heli and hud.heli_signed:                                   # ヘリ: 速度テープは機首方向の成分(後進は負)。横方向は、テープの下に別に出す
		hud.airspeed = d["vx_body"]
		hud.lateral_speed = d["vy_body"]
	hud.stall_speed = 0.0 if hud.heli else _stall_speed(d, g)
	_update_sound(d)
	var ils_mode := _update_ils(d)
	if _autoland != null:
		ils_mode = "ILS %s A/L %s" % [_al_approach["name"], _autoland.phase]
	if _approach_sel_shown != _ils_sel:
		_refresh_approach_colors()
	hud.mode_text = _crash_text() if flight.crashed else ils_mode      # 理由は flight.crash_reason。脚を出していれば ILS(進入の選択つき)、上げていれば NAV(自動着陸中は A/L とフェーズ)
	if flight.crashed:
		hud.ils_on = false
		hud.aoa_on = false
	var lines: PackedStringArray
	if replay_mode:
		var rt: Array = _replay_hud_text()                 # 記録の値(R4)
		hud.race_text = rt[0]
		lines = rt[1]
		if lines.is_empty():                               # 形式 3 の記録(文字なし): 以前どおり、いまの遊び場の行
			lines = game_range.hud_lines(game_range.weapons_text() + " DMG %d%%" % mini(floori(damage), 100))
	else:
		hud.race_text = game_range.race_text()
		lines = game_range.hud_lines(game_range.weapons_text() + " DMG %d%%" % mini(floori(damage), 100))
	if _al_msg_time > 0.0:
		lines.append(_al_msg)
	if not replay_mode:
		_update_touchdown_text()                  # 再生中は出さない(数値が操縦中の touchdown_sink のままで、記録の値でない)
	if _td_time > 0.0:
		lines.append(_td_text)
	hud.extra_lines = lines
	# 着弾予想点・標的の枠・シーカー・レーダー: HUD は機軸に固定。見回しの角度を足して、景色の中の標的に重ねる
	var gr: GameRange = _replay_range if replay_mode and _replay_range != null else game_range      # 再生中は、記録を描く人形(照準・標的の枠・シーカー・レーダーも記録の値)
	gr.update_hud(flight.pos, flight.vel, flight.to_world(Vector3.RIGHT, flight.basis), flight.basis, look_yaw, look_pitch, not flight.crashed)


## 失速速度 (m/s) の概算。表示用で、精度より計算の軽さを優先する(式 1 つ)。
## JP: V = √(2·m·g0·n / (ρ·S·CL_MAX))。n は翼が支える荷重(G0 = 9.81 を単位とした揚力 / 重量)で、引くと上がる。
## n の下限は、地球の 1G ではなく、今の位置の体感重力(felt_g。回転軸に近いほど小さい)。
## 水平飛行で支えるべき揚力が、局所の体感重力に比例するため。軸付近(無重力)では 0 に近づく。
## 空気の密度 ρ は flight_data の値(コロニーの遠心力による気圧の変化は小さく、そのまま使う)。
## CL_MAX は迎角制限(25°)付近の概算の固定値(1.6)に、後縁フラップの揚力(FLAP_CL × 下げ角の割合)を足す。マッハの影響は無視する。

## 自機の音へ、いまの状態を渡す(読むだけ。`aircraft_sound.gd`)。
func _update_sound(d: Dictionary) -> void:
	aircraft_sound.update(get_process_delta_time(), {
		"throttle": flight.throttle, "mil_throttle": flight.MIL_THROTTLE, "speed": float(d["speed"]),
		"sink": -flight.vel.dot(ColonyPhysics.up_at(flight.pos)), "wow": flight.wow,
		"gear_down": flight.gear_down, "gear_fixed": flight.gear_fixed, "crashed": flight.crashed,
		"stall_speed": hud.stall_speed, "airbrake": flight.airbrake_pos,
		"flap": flight.flap_pos / maxf(flight.FLAP_MAX_DEG, 0.001), "rotor_spin": _rotor_spin if flight.ROTOR_RADIUS > 0.0 else 1.0,
		"cockpit": not third_person,
	})


func _stall_speed(d: Dictionary, load_g: float) -> float:
	var rho: float = d["rho"]
	if rho <= 0.0:
		return 0.0
	var n := maxf(load_g, float(d["felt_g"]))
	var cl_max: float = flight.STALL_CL_MAX + flight.FLAP_CL * flight.flap_pos / maxf(flight.FLAP_MAX_DEG, 0.001)
	return sqrt(2.0 * flight.MASS * ColonyPhysics.SURFACE_GRAVITY * n / (rho * flight.WING_AREA * cl_max))


## 機首の方位(度、0〜360)。0° = 軸方向(+X)、90° = その右(局所の水平面で、軸方向から上を見て右へ回る向き)。
func heading_deg() -> float:
	var up: Vector3 = ColonyPhysics.up_at(flight.pos)
	var axial := Vector3(1.0, 0.0, 0.0)
	var right := axial.cross(up).normalized()
	var fwd: Vector3 = flight.to_world(Vector3.RIGHT, flight.basis)
	return fposmod(rad_to_deg(atan2(fwd.dot(right), fwd.dot(axial))), 360.0)


## `spin_dir()` で、向きを出す最小の円周方向の速さ(m/s)。
const SPIN_DIR_MIN := 1.0


## 進む向き(HUD の G の後ろ): コロニーに対する速度の円周方向の成分が、スピンワード向き(HUD の方位 090 の向き)なら "SW"、
## 逆なら "ASW"。その成分が SPIN_DIR_MIN(m/s)未満(止まっている・ほぼ軸方向に進む)か、中心軸の上(向きが決まらない)なら ""(表示しない)。
## JP: 2026-12-05 user 指示。スピンワードへ進むと体感重力が増え、アンチスピンワードでは減る(コリオリ)ので、G の読みの手がかりにする。
func spin_dir() -> String:
	var spinward: Vector3 = ColonyPhysics.spinward_at(flight.pos)         # heading_deg() の 090 の向き。中心軸の上では ZERO
	if spinward.length_squared() < 0.5:
		return ""
	var v: float = flight.vel.dot(spinward.normalized())
	if absf(v) < SPIN_DIR_MIN:
		return ""
	return "SW" if v > 0.0 else "ASW"


## 速度ベクトルの、機首(ボアサイト)からのずれ(度。x = 右、y = 上)。HUD の FPM の位置になる。
func _fpm_offset() -> Vector2:
	var vc: Vector3 = flight.basis.inverse() * flight.vel      # カメラの座標: x = 右、y = 上、z = 後ろ
	if vc.length() < 1.0:
		return Vector2.ZERO
	return Vector2(rad_to_deg(atan2(vc.x, -vc.z)), rad_to_deg(atan2(vc.y, -vc.z)))


func _axis(negative: StringName, positive: StringName) -> float:
	return float(InputActions.pressed(positive)) - float(InputActions.pressed(negative))


func _approach(value: float, target: float, delta: float) -> float:
	var rate := STICK_RATE if target != 0.0 else STICK_RETURN
	return move_toward(value, target, rate * delta)


## 推力(N)になるスロットルの位置を、二分探索で求める。
func _throttle_for_thrust(thrust: float) -> float:
	var lo := 0.0
	var hi := 1.0
	for k in 30:
		var mid := 0.5 * (lo + hi)
		flight.throttle = mid
		if flight.thrust_target(flight.pos) < thrust:
			lo = mid
		else:
			hi = mid
	return 0.5 * (lo + hi)


# --- エアレース -------------------------------------------------------------

## メニューでモードが変わったら、最初からやり直す(モードの切り替えで、リングが出る・消える)。
func _on_ui_changed() -> void:
	_refresh_own_visual()
	_apply_practice_options()
	game_range.apply_weapons_load(UiState.weapons_load_of(aircraft_type))
	if UiState.game_mode != _applied_mode or UiState.start_mode != _applied_start:
		_applied_mode = UiState.game_mode
		_applied_start = UiState.start_mode
		reset_to_start()


## 着陸の練習の補助(メニュー)を反映する: 尻もち・沈下の緩和(Flight と HUD の VS テープ)、進入パスのリング。
## force = リングを必ず作り直す(最初からやり直すとき)。そうでなければ、リングの on/off が変わったときだけ(関係のない設定の変更で、作り直さない)。
func _apply_practice_options(force := false) -> void:
	var range_changed := _apply_ils_range()
	force = force or range_changed
	if flight != null:
		flight.relaxed_tail = UiState.relaxed_tail
		flight.hard_landing_sink = flight.HARD_LANDING_SINK_RELAXED if UiState.relaxed_sink else flight.HARD_LANDING_SINK
		if hud != null:
			hud.sink_limit_ms = flight.hard_landing_sink
	var want: bool = UiState.approach_rings and not _ils_all.is_empty()
	if force or want != (_approach_root != null):
		_setup_approach_rings()


## 円周方向(27)の ILS の範囲を、メニューの値にする(`_ils_all` の kind が circ の進入)。変わったら true。
func _apply_ils_range() -> bool:
	var changed := false
	for ap in _ils_all:
		if ap["kind"] == "circ" and float(ap["range"]) != UiState.ils_range_circ_m():
			ap["range"] = UiState.ils_range_circ_m()
			changed = true
	return changed


## 進入パスのリングを作り直す(メニューで off、または空港の無い陸なら、作らない)。
func _setup_approach_rings() -> void:
	if _approach_root != null:
		_approach_root.queue_free()
		_approach_root = null
	_approach_nodes.clear()
	_approach_mats.clear()
	_approach_sel_shown = -2
	if not UiState.approach_rings or _ils_all.is_empty():
		return
	_approach_root = Node3D.new()
	_approach_root.name = "ApproachRings"
	add_child(_approach_root)
	var torus := TorusMesh.new()                                   # メッシュは全リングで共有。マテリアルは進入ごと(色が 2 種類)
	torus.inner_radius = ApproachRings.RADIUS_M
	torus.outer_radius = ApproachRings.RADIUS_M + 2.0 * RING_TUBE
	torus.rings = 24
	torus.ring_segments = 8
	for ap in _ils_all:
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_approach_mats.append(mat)
		var nodes: Array = []
		for ring in ApproachRings.build(ColonyPhysics, ap):
			var mi := MeshInstance3D.new()
			mi.mesh = torus
			mi.material_override = mat
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			var y: Vector3 = ring["normal"]
			var x := y.cross(ColonyPhysics.up_at(ring["pos"]))
			if x.length() < 0.01:
				x = y.cross(Vector3.RIGHT)
			x = x.normalized()
			mi.transform = Transform3D(Basis(x, y, x.cross(y)), ring["pos"])
			_approach_root.add_child(mi)
			nodes.append(mi)
		_approach_nodes.append(nodes)
	_refresh_approach_colors()


## 選んでいる進入のリングを明るく、ほかを薄く(選択が変わったときだけ)。
func _refresh_approach_colors() -> void:
	_approach_sel_shown = _ils_sel
	for i in _approach_mats.size():
		(_approach_mats[i] as StandardMaterial3D).albedo_color = APPROACH_RING_COLOR_SEL if i == _ils_sel else APPROACH_RING_COLOR_OTHER


## 出発の希望のセクタ(屋外から乗った位置のセクタ。無ければ -1)。コースが複数あるとき、その都市のコースから出る。
func _start_sector() -> int:
	var o: Dictionary = SceneRouter.f16_start
	if o.is_empty():
		return -1
	return int(floor(wrapf(float(o["angle_deg"]) + 30.0, 0.0, 360.0) / 60.0)) % 6


# --- ガン・標的・被弾 -------------------------------------------------------

## 敵機(F-16)の FCS(遊び場が、対戦の敵機を作るときに呼ぶ)。自機が F-16 なら自機の FCS を共有し、ほかの機種なら F-16 用を別に作る
## (自機の FCS は、その機種の空力・上限で作った迎角の表なので、共有しない)。
func _enemy_fcs_for_range():
	if aircraft_type == AircraftSpec.DEFAULT_NAME:
		return fcs
	if _enemy_fcs == null:
		_enemy_fcs = FCS.new()
		_enemy_fcs.prepare(Flight.new(ColonyPhysics))
	return _enemy_fcs


## 検査が呼ぶ(遊び場へ委ねる)。
func _refresh_balloons() -> void:
	game_range.refresh_balloons()


func _update_enemy_visuals() -> void:
	game_range.update_enemy_visuals()


func _update_missile_visual() -> void:
	game_range.update_missile_visual()


## 被弾。ダメージを足し、赤くフラッシュする。100 % 以上で暗転 → 初期位置へ戻す(挙動は変えない)。
func take_damage(percent: float) -> void:
	damage += percent
	# 1 回のダメージが大きいほど濃く(敵機の連射のような小さいダメージでも、最低限は赤くなる)
	_flash.color.a = maxf(_flash.color.a, clampf(ENEMY_FLASH_MIN + percent * 0.3, ENEMY_FLASH_MIN, FLASH_ALPHA))
	if damage >= 100.0 and _blackout == 0:
		_blackout = 1


## 画面全体の赤いフラッシュと暗転。HUD より手前、メニュー(layer 10)より奥。
func _build_overlay() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 5
	add_child(layer)
	_flash = ColorRect.new()
	_flash.color = Color(1.0, 0.0, 0.0, 0.0)
	_black = ColorRect.new()
	_black.color = Color(0.0, 0.0, 0.0, 0.0)
	for r in [_flash, _black]:
		r.set_anchors_preset(Control.PRESET_FULL_RECT)
		r.mouse_filter = Control.MOUSE_FILTER_IGNORE
		layer.add_child(r)


## 設定値(GameSettings。無ければ既定)。見た目の倍率と、敵機のダメージに使う。
func _visual_scale(key: String) -> float:
	var gs := get_node_or_null("/root/GameSettings")
	return float(gs.get_value(key)) if gs != null else float(GameSettings.ITEMS[key]["default"])


func _update_overlay(delta: float) -> void:
	_flash.color.a = move_toward(_flash.color.a, 0.0, FLASH_FADE * delta)
	if not UiState.accepts_input():
		return                                # メニュー中は暗転も止める(飛行が止まっているのに機体が戻らない)
	if damage >= 100.0 and _blackout != 1:
		_blackout = 1                         # 明るく戻している間に 100 % に達しても、もう一度暗転する
	if _blackout == 1:
		_black.color.a = move_toward(_black.color.a, 1.0, delta / BLACKOUT_TIME)
		if _black.color.a >= 1.0:
			reset_to_start()          # ダメージは 0 %、弾も満タン
			_black.color.a = 1.0      # reset_to_start が暗転を解くので、暗いまま明るく戻す段へ
			_blackout = 2
	elif _blackout == 2:
		_black.color.a = move_toward(_black.color.a, 0.0, delta / BLACKOUT_TIME)
		if _black.color.a <= 0.0:
			_blackout = 0


# --- 敵機(対戦モード) ------------------------------------------------------
