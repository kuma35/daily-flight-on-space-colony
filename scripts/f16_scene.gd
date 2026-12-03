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
const Race = preload("res://scripts/air_race.gd")
const Weapons = preload("res://scripts/f16_weapons.gd")
const Missile = preload("res://scripts/f16_missile.gd")
const Radar = preload("res://scripts/f16_radar.gd")
const Enemy = preload("res://scripts/enemy_f16.gd")
const Visual = preload("res://scripts/aircraft_visual.gd")
const AircraftSpec = preload("res://scripts/aircraft_spec.gd")
const AirportScript = preload("res://scripts/airport.gd")
const Autoland = preload("res://scripts/f16_autoland.gd")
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
const AUTOLAND_MAX_SPEED := 110.0
const AUTOLAND_MAX_HEADING_DEV := 15.0
const MS_TO_KT := 1.943844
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
## エアレースのリングの色(次に通るリングは明るく、そのほかは暗く)と、輪の太さ(m)。
const RING_COLOR_NEXT := Color(1.0, 0.85, 0.1)
const RING_COLOR_OTHER := Color(0.2, 0.8, 1.0)
const RING_TUBE := 1.5
## 進入パスのリング(練習用。メニューで出す)の色: 選んでいる進入(明るい)・ほかの進入(薄い)。
const APPROACH_RING_COLOR_SEL := Color(0.3, 1.0, 0.4, 0.9)
const APPROACH_RING_COLOR_OTHER := Color(0.3, 1.0, 0.4, 0.25)
## 射撃練習のバルーン: 数、出発点からの最初の距離(m)と間隔(m)、半径(m)、耐久(弾の数。ガン 1 発 = 1)。
const BALLOON_COUNT := 12
const BALLOON_FIRST := 700.0
const BALLOON_SPACING := 350.0
const BALLOON_BURST := 0.75          # バルーン撃破の爆発の大きさ(バルーンの半径 × explosion_scale × これ。敵機の爆発より小さい)
const BALLOON_RADIUS := 12.0          # 2026-11-06 に 6 m から 2 倍(ユーザー指示)
const BALLOON_HEALTH := 20.0
## バルーンを置く、地面(地形)からの最低の高さ(m)。
const BALLOON_CLEARANCE := 40.0
## 被弾の演出: 赤いフラッシュの濃さと消える速さ(1/s)、暗転の秒数。
const FLASH_ALPHA := 0.45
const FLASH_FADE := 1.5
const BLACKOUT_TIME := 0.4
## 曳光弾の描画: 色、尾の長さ(弾の速度 × この秒数 = 約 35 m)。
const TRACER_COLOR := Color(1.0, 0.85, 0.35)
const TRACER_TAIL := 0.03
## ガンの砲口の位置(機体の座標。機体の中心から。x = 右、y = 上、z = 後ろ。m)。F-16 の M61A1 は、左側の主翼の付け根の前(機首から約 5 m)。
## 三人称視点のときだけ、曳光弾がここから出る(一人称では、カメラ = 機体の中心から)。外観モデルの大きさ(全長 15.06 m)に対する近似で、モデルごとには合わせない。
const GUN_MUZZLE_BODY := Vector3(-0.7, 0.0, -2.5)
## ミサイルの描画: 軌跡(煙)の色。
const MISSILE_TRAIL_COLOR := Color(0.92, 0.92, 0.92)
## ミサイルの絵(見た目だけ。当たり判定は変えない): 実物の寸法(m)。倍率は GameSettings の missile_scale(既定 8)。
const MISSILE_BODY := Vector3(0.25, 0.25, 3.0)
## 煙は、発射した位置からこの距離(m)より先の分だけ描く(自機の目の前を覆わず、軌跡を目で追いやすいように)。
const SMOKE_START_DIST := 200.0
## 爆発(敵機の撃墜)の基準の半径(m)。倍率は GameSettings の explosion_scale。
const EXPLOSION_RADIUS := 30.0
## 煙の幅(m)の、先頭と末尾の値(に、GameSettings の smoke_scale を掛ける)。末尾は薄く消える。
const SMOKE_WIDTH_HEAD := 0.5
const SMOKE_WIDTH_TAIL := 1.6
## 敵機の当たり判定の半径(m。機体の全長の約半分)。被弾のフラッシュの強さ(1 回のダメージに比例。小さい連続の被弾でも赤くなる)。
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
const ENEMY_RADIUS := 8.0
const ENEMY_FLASH_MIN := 0.15
## 敵機の物理は、このステップ数に 1 回(dt はその倍)進める。敵機 1 機が 1 ステップで約 1.5 ms かかり(計測)、60 Hz で 3 機を回すと重いため。
## 30 Hz(2)にした(20 Hz でも結果は変わらなかったが、動きのなめらかさと、F16Flight.step の「1/60 s 以下」の約束に近づけるため)。
## 機ごとに回す番をずらして、負荷を均す。外観は、描画のたびに、位置・姿勢を外挿する(_update_enemy_visuals)。
const ENEMY_STEP_EVERY := 2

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
var race                              # AirRace(エアレースのモードのとき)。通常飛行では null
var _race_nodes: Array[MeshInstance3D] = []
var _rings_root: Node3D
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
var _al_lever0 := 0.0
var _al_msg := ""
var _al_msg_time := 0.0
var _al_parked := false               # 自動着陸が完了して停止したあと、操縦入力があるまで、全ブレーキ・スロットル 0 で保つ
var weapons                           # F16Weapons(ガンと標的)
var damage := 0.0                     # 被弾のダメージ(%)。挙動は変えない。100 % 以上で暗転して初期位置へ戻る
var _balloon_nodes: Array[MeshInstance3D] = []
var _balloons_root: Node3D
var _flash: ColorRect
var _tracers: MeshInstance3D
var missile                           # F16Missile(シーカー・発射・飛行)
var _missile_held := false            # 発射のボタンを押し続けているか(押した瞬間だけ発射する)
var _missile_trail: MeshInstance3D
var _smoke_texture: ImageTexture
var _missile_body: MeshInstance3D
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
var _own_gear: Array = []             # 脚を出したときだけ見えるノード(自作のジェット機は「Gear」、モデルは rig.json の gear)。表示を切り替えるだけ
## いま乗っている機種(`AircraftSpec` の id)。メニューの機体のトグルが読む。
var aircraft_type := "f16"
var _own_visual_name := "\u0001"      # いま作ってある外観のフォルダ名(UiState.aircraft_visual と比べて、変わったら作り直す。最初は必ず作る)
var enemy_model_path := Visual.DEFAULT_MODEL      # 敵機の外観のファイル(無ければ自作のジェット機)。差し替えるときは、ここか user://models/enemy.glb(AircraftVisual)
var _enemies: Array = []                           # EnemyF16(対戦モードのとき)
var _enemies_root: Node3D
var _enemy_tick := 0
var _enemy_template: Node3D                        # 読み込んだ外観(複製して使う)
var enemy_model_loaded := false                    # ファイルのモデルを読めたか(false = 自作のジェット機)
var _aim_body := Vector3.ZERO         # 着弾予想点を調べたときの、機体の座標での向き(x = 右、y = 上、z = 後ろ)
var _aim_serial_seen := -1
var _balloon_sel_shown := -2         # 色を付けた(選択中の)バルーンの番号。変わったら塗り直す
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
	if _enemy_template != null:
		_enemy_template.free()
		_enemy_template = null
	GravityState.set_source(GravityState.Source.FIXED)


func _ready() -> void:
	if OS.has_feature("android"):
		_android_view_setup()
	hud.vertical_fov_deg = camera.fov   # HUD の画角は、カメラの視野角(縦)と同じでないと、FPM とピッチスケールが景色からずれる
	_applied_mode = UiState.game_mode
	_applied_start = UiState.start_mode
	UiState.changed.connect(_on_ui_changed)
	_build_overlay()
	_build_tracers()
	reset_to_start()
	lighting.follow(camera)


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
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and third_person and UiState.accepts_input():
		# JP: 追尾視点のとき、マウスで機体のまわりを見回す(右へ動かすと右、上へ動かすと上)。キー・HAT が優先で、離すと正面へ戻る(マウスの向きも)
		apply_mouse_look(event.relative)
		return
	if not UiState.accepts_input():
		return
	if third_person and event.is_action_pressed(&"zoom_in"):
		apply_zoom(_wheel_notches(event))
		return
	if third_person and event.is_action_pressed(&"zoom_out"):
		apply_zoom(-_wheel_notches(event))
		return
	if event.is_action_pressed(&"toggle_view"):
		toggle_third_person()
	elif event.is_action_pressed(&"center_view"):
		# JP: 見回し(マウス・タッチ)を正面へ戻す(C。Android の CENTER ボタン。user 指示 2026-12-03)。_update_look が LOOK_RATE で戻す
		_mouse_yaw = 0.0
		_mouse_pitch = 0.0
	elif event.is_action_pressed(&"toggle_hud"):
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
	elif event.is_action_pressed(&"debug_hit_gun") and OS.is_debug_build():
		take_damage(_visual_scale("enemy_gun_damage"))
	elif event.is_action_pressed(&"debug_hit_missile") and OS.is_debug_build():
		take_damage(_visual_scale("enemy_missile_damage"))
	elif event.is_action_pressed(&"menu_escape"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event is InputEventMouseButton and event.pressed and not _is_wheel(event):
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


## F-16 から屋外へ出る(メニューの機体選択・Alt+1〜3)。初期位置へ戻さず、F-16 のいた位置(機首の向き)に、ビークル(as_robot なら、ロボット)で出る。
func leave_to_outdoor(as_robot: bool) -> void:
	if SceneRouter.busy:
		return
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
## Android では、接地中の THR 0% で自動のホイールブレーキ(`_auto_wheel_brake`)
static var AUTO_WHEEL_BRAKE := OS.has_feature("android")


## 最終進入からの出発(メニューの「出発」が 36F / 18F / 27F で、その進入がある(空港を置いた陸が読まれている)とき)。
## 進入パス(3°)の上・コースの上・接地点の手前から、脚・フラップを出し、進入速度で、進む向きへ。無ければ、空の辞書。空港が複数あるときは、屋外から乗った位置に最も近い空港。
func _final_start() -> Dictionary:
	if flight != null and flight.ROTOR_RADIUS > 0.0:           # ヘリには、固定翼の最終進入(速い・フラップ・脚)の出発は合わない
		return {}
	var mode: int = UiState.start_mode
	var terrain = shell.terrain if shell != null else null
	if mode <= 0 or terrain == null:
		return {}
	var name: String = UiState.START_NAMES[mode]
	if not name.ends_with("F"):
		return {}
	name = name.trim_suffix("F")
	var from_outdoor: Dictionary = SceneRouter.f16_start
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
			best = {"angle": ColonyPhysics.angle_deg_at(p), "axial": p.x, "altitude": ColonyPhysics.altitude_at(p), "speed": FINAL_START_SPEED_CIRC if circ else FINAL_START_SPEED_AXIAL,
				"heading": signf(dir.x) if dir.x != 0.0 else 1.0, "fwd": fwd, "final": true}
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
	# JP: タッチ操作(Android)のトグル(A-BRK)は、再スタート(場面に入った時・墜落・出発の選択など)で OFF に戻す(user 指示 2026-12-03)。PC では group が空で何もしない
	get_tree().call_group(&"touch_controls", &"release_toggles")
	if _autoland != null:
		_al_log_end("RESET(最初からやり直し)")
	_autoland = null
	_al_parked = false
	_al_msg_time = 0.0
	_setup_race()
	aircraft_type = SceneRouter.aircraft_type
	var type_spec := AircraftSpec.load_spec(aircraft_type)
	flight = Flight.new(ColonyPhysics, type_spec)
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
	if weapons == null:
		weapons = Weapons.new()
	if missile == null:
		missile = Missile.new()
	_missile_held = false
	_setup_range(_range_start(start))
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
	if start.get("final", false):                                 # 最終進入からの出発: 脚・フラップ最大・3° の降下・進入速度。スロットルは、進入速度を保つ値(自動着陸の試験と同じ)
		var glide := deg_to_rad(-AirportScript.ILS_GLIDE_DEG)
		flight.gear_down = true
		flight.flap_pos = flight.FLAP_MAX_DEG
		flight.vel = (fwd * cos(glide) + up * sin(glide)) * float(start["speed"])
		flight.basis = Basis(right, deg_to_rad(5.0)) * Basis(right, up, -fwd)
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
	if TimeState.hold:
		# JP: P でその場に静止: 機体は動かさない(速度・重力・操作を無視。速度は保持)。弾・ミサイルは進める。
		# 敵機は止める(動けない自機が撃たれて、静止のまま被弾・再スタートしないように。止めておくと、狙う練習にもなる)
		weapons.advance_bullets(delta, ColonyPhysics)
		if missile.step(delta, weapons.targets, ColonyPhysics, flight.terrain, flight.colliders) > 0:
			_refresh_balloons()
		return
	if flight.crashed:
		_crash_time += delta
		missile.drop_seeker()
		if _autoland != null:
			_cancel_autoland("AUTOLAND 終了(墜落)")
		if missile.step(delta, weapons.targets, ColonyPhysics, flight.terrain, flight.colliders) > 0:     # 飛んでいるミサイルは、墜落中も進める(空中で止めない)
			_refresh_balloons()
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
	fcs.heli_assist = UiState.heli_assist
	fcs.update(flight, stick_pitch, stick_roll, pedal, delta)
	var p_before: Vector3 = flight.pos
	flight.step(delta)
	_update_resupply()
	if race != null and not flight.crashed:
		if race.update(p_before, flight.pos) > 0:
			_refresh_rings()
	if not flight.crashed:
		var nose: Vector3 = flight.to_world(Vector3.RIGHT, flight.basis)
		weapons.muzzle_world = flight.basis * GUN_MUZZLE_BODY if third_person else Vector3.ZERO      # 三人称のとき、曳光弾は砲口から(描画だけ)
		var broke: int = weapons.step(delta, InputActions.pressed(&"fire_gun"), flight.pos, flight.vel, nose, ColonyPhysics, flight.terrain, flight.colliders)
		if broke > 0:
			_refresh_balloons()
		# ミサイル: シーカーの捕捉と、発射(押した瞬間だけ。ロックしているときだけ撃てる)
		missile.update_seeker(delta, flight.pos, nose, weapons.targets, weapons.selected)
		var want_missile: bool = InputActions.pressed(&"fire_missile")
		if want_missile and not _missile_held:
			missile.fire(flight.pos, flight.vel, nose)
		_missile_held = want_missile
	else:
		missile.drop_seeker()
	weapons.advance_bullets(delta, ColonyPhysics)
	if missile.step(delta, weapons.targets, ColonyPhysics, flight.terrain, flight.colliders) > 0:
		_refresh_balloons()
	_step_enemies(delta)
	if flight.crashed and flight.crash_reason == "ground":
		_rest_on_ground()


## Android のみ: 接地中にスロットル 0% なら、ホイールブレーキを掛ける(ブレーキのボタンを置かないため。user 指示 2026-12-03)。戻り値はブレーキの量(0〜1)。
## JP: 着陸の直後の高速で全ブレーキを掛けると、機首が下がって接地し、墜落する(自動着陸の試験で発見)。自動着陸と同じく、
## 速さに応じて段階的に掛ける(Autoland.BRAKE_ZERO_ABOVE 以上で 0、BRAKE_FULL_BELOW 以下で全量)。
## ブレーキの無い機種(WHEEL_BRAKE 0)は、もともと効かない。自動着陸・駐機は、この後で上書きする。PC は変えない。
func _auto_wheel_brake() -> float:
	if not (AUTO_WHEEL_BRAKE and flight.wow and throttle < 0.005):
		return 0.0
	var speed: float = flight.vel.length()
	return clampf((Autoland.BRAKE_ZERO_ABOVE - speed) / (Autoland.BRAKE_ZERO_ABOVE - Autoland.BRAKE_FULL_BELOW), 0.0, 1.0)


## 空港での補給(空港 段階 4。2026-11-28 ユーザー指示): 空港の敷地(舗装・芝)で、接地して停止した(速さ < 0.5 m/s)時点で、弾薬(GUN)・ミサイル(MSL)の数が初期値に戻る。
## 外観・表示の変更は無い(HUD の数字だけ)。標的は生き返らせない。ゲームモードを問わない。空港の外の地面・空中・墜落中は、補給しない。
func _update_resupply() -> void:
	if flight.crashed or not flight.wow or flight.vel.length() >= RESUPPLY_SPEED:
		return
	if weapons.ammo >= weapons.AMMO_MAX and missile.count >= missile.COUNT_MAX:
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
	_update_enemy_visuals()
	_update_look(delta)
	_update_zoom(delta)
	_update_view()
	_update_overlay(delta)
	_update_tracers()
	_update_missile_visual()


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
	_mouse_yaw = 0.0                     # 視点を切り替えたら、見回しは正面にする(一人称で、後ろ向きの視線が残らないように)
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
	_own_brakes = []
	_own_airbrake = null
	var length: float = float(AircraftSpec.load_spec(aircraft_type).get("length_m", Visual.TARGET_LENGTH))
	var made: Dictionary = Visual.create_rigged(name_now, length)
	_own_visual = made["node"]
	_own_rig = made["rig"]
	_own_gear = made["gear"]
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
	if _own_rig == null:
		return
	var s: Dictionary = flight.surfaces()
	s["lef"] = flight.lef_deflection(alpha_deg)
	s["flap"] = flight.flap_pos
	s["airbrake"] = flight.airbrake_pos
	_own_rig.apply(s)


## ILS 自動着陸のデモ(U キー)。開始: ILS の進入が範囲に入っている(指示器が出ている)とき。脚が上がっていれば、下ろす。
## 動いている間: 操縦入力(スティック・ペダル・スロットルのキー・レバー・ホイールブレーキ・エアブレーキ)があれば、その場で解除する。完了(停止)で終わる。
func _toggle_autoland() -> void:
	if _autoland != null:
		_cancel_autoland("AUTOLAND 解除")
		return
	if flight.crashed:
		return
	if aircraft_type != AircraftSpec.DEFAULT_NAME:
		_say_autoland("AUTOLAND: この機種は手動で(自動着陸は F-16 だけ。ILS の針は使える)")
		return
	if not hud.ils_on or _ils_sel < 0 or _ils_sel >= _ils_all.size():
		_say_autoland("AUTOLAND: ILS の進入が範囲に入っていない(脚を出して、進入路へ)")
		return
	_al_approach = _ils_all[_ils_sel]
	if _al_approach["kind"] == "circ":
		_say_autoland("AUTOLAND: %s(円周方向)は手動で(自動着陸は対象外)" % _al_approach["name"])
		return
	var dev0: Dictionary = AirportScript.ils_deviation(_al_approach, ColonyPhysics.angle_deg_at(flight.pos), flight.pos.x, float(flight.flight_data()["altitude_abs"]))
	if float(dev0["along"]) < AUTOLAND_MIN_ALONG or absf(float(dev0["gs_deg"])) > AUTOLAND_MAX_GS_DEV or absf(float(dev0["loc_deg"])) > AUTOLAND_MAX_LOC_DEV:
		_say_autoland("AUTOLAND: 進入路に乗ってから(接地点の手前 %d m 以上・針がほぼ中央)" % int(AUTOLAND_MIN_ALONG))
		return
	var speed_now: float = flight.vel.length()
	if speed_now > AUTOLAND_MAX_SPEED:
		_say_autoland("AUTOLAND: 速度を落としてから(%d kt 以下。いま %d kt)" % [int(AUTOLAND_MAX_SPEED * MS_TO_KT), int(speed_now * MS_TO_KT)])
		return
	if absf(wrapf(heading_deg() - float(_al_approach["heading"]), -180.0, 180.0)) > AUTOLAND_MAX_HEADING_DEV:
		_say_autoland("AUTOLAND: 機首をコースに向けてから(%d° 以内)" % int(AUTOLAND_MAX_HEADING_DEV))
		return
	_al_parked = false
	flight.gear_down = true
	_al_log_begin(dev0)
	_autoland = Autoland.new()
	_autoland.reset(throttle)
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


func _say_autoland(text: String) -> void:
	_al_msg = text
	_al_msg_time = 5.0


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
	var d: Dictionary = flight.flight_data()
	var dev: Dictionary = AirportScript.ils_deviation(_al_approach, ColonyPhysics.angle_deg_at(flight.pos), flight.pos.x, float(d["altitude_abs"]))
	var vs: float = flight.vel.dot(ColonyPhysics.up_at(flight.pos))
	var done: bool = _autoland.update(dev, float(_al_approach["heading"]), heading_deg(), float(d["roll_deg"]), vs, flight.vel.length(), float(d["altitude"]), flight.wow, float(d["felt_g"]), delta, float(d["pitch_deg"]))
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
	var d: Dictionary = flight.flight_data()
	if not _own_rotors.is_empty():                                     # ヘリのロータの回転の割合は、視点(一人称・追尾)を問わず毎フレーム更新する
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
	var ils_mode := _update_ils(d)
	if _autoland != null:
		ils_mode = "ILS %s A/L %s" % [_al_approach["name"], _autoland.phase]
	if _approach_sel_shown != _ils_sel:
		_refresh_approach_colors()
	hud.mode_text = _crash_text() if flight.crashed else ils_mode      # 理由は flight.crash_reason。脚を出していれば ILS(進入の選択つき)、上げていれば NAV(自動着陸中は A/L とフェーズ)
	if flight.crashed:
		hud.ils_on = false
		hud.aoa_on = false
	hud.race_text = "RING %d/%d" % [race.passed, race.total()] if race != null else ""
	var lines := PackedStringArray(["GUN %d MSL %d DMG %d%%" % [weapons.ammo, missile.count, mini(floori(damage), 100)]])
	if UiState.game_mode == UiState.GameMode.VERSUS:
		lines.append("ENEMY %d/%d" % [weapons.targets.size() - weapons.alive_count(), weapons.targets.size()])    # 撃墜数/全数(BALLOON と同じ)
	elif not weapons.targets.is_empty():
		lines.append("BALLOON %d/%d" % [weapons.targets.size() - weapons.alive_count(), weapons.targets.size()])
	if missile.flying:
		lines.append("MSL FLY" if missile.guided else "MSL LOST")
	elif missile.result != "":
		lines.append("MSL " + missile.result)
	if _al_msg_time > 0.0:
		lines.append(_al_msg)
	_update_touchdown_text()
	if _td_time > 0.0:
		lines.append(_td_text)
	hud.extra_lines = lines
	_update_sight_hud()


## 失速速度 (m/s) の概算。表示用で、精度より計算の軽さを優先する(式 1 つ)。
## JP: V = √(2·m·g0·n / (ρ·S·CL_MAX))。n は翼が支える荷重(G0 = 9.81 を単位とした揚力 / 重量)で、引くと上がる。
## n の下限は、地球の 1G ではなく、今の位置の体感重力(felt_g。回転軸に近いほど小さい)。
## 水平飛行で支えるべき揚力が、局所の体感重力に比例するため。軸付近(無重力)では 0 に近づく。
## 空気の密度 ρ は flight_data の値(コロニーの遠心力による気圧の変化は小さく、そのまま使う)。
## CL_MAX は迎角制限(25°)付近の概算の固定値(1.6)に、後縁フラップの揚力(FLAP_CL × 下げ角の割合)を足す。マッハの影響は無視する。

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


## モードに合わせて、リングを作り直す(通常飛行なら消す)。reset_to_start の先頭で呼ぶ。
func _setup_race() -> void:
	for n in _race_nodes:
		n.queue_free()
	_race_nodes.clear()
	race = null
	if UiState.game_mode != UiState.GameMode.AIR_RACE:
		return
	race = Race.new()
	race.load_default(ColonyPhysics, shell.terrain if shell != null else null, _start_sector())
	if _rings_root == null:
		_rings_root = Node3D.new()
		_rings_root.name = "Rings"
		add_child(_rings_root)
	for ring in race.rings:
		var mi := MeshInstance3D.new()
		var torus := TorusMesh.new()
		torus.inner_radius = race.radius                       # 輪の内側の穴 = 通過と判定する半径(輪に触れて見えるのに通過、を避ける)
		torus.outer_radius = race.radius + 2.0 * RING_TUBE
		torus.rings = 24
		torus.ring_segments = 8
		mi.mesh = torus
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var y: Vector3 = ring["normal"]
		var x := y.cross(Vector3.UP)
		if x.length() < 0.01:
			x = y.cross(Vector3.RIGHT)
		x = x.normalized()
		mi.transform = Transform3D(Basis(x, y, x.cross(y)), ring["pos"])
		_rings_root.add_child(mi)
		_race_nodes.append(mi)
	_refresh_rings()


## 出発の希望のセクタ(屋外から乗った位置のセクタ。無ければ -1)。コースが複数あるとき、その都市のコースから出る。
func _start_sector() -> int:
	var o: Dictionary = SceneRouter.f16_start
	if o.is_empty():
		return -1
	return int(floor(wrapf(float(o["angle_deg"]) + 30.0, 0.0, 360.0) / 60.0)) % 6


## 通過したリングを消し、次に通るリングを明るくする。
func _refresh_rings() -> void:
	var nxt: Array = race.next_indices()
	for i in _race_nodes.size():
		var alive: bool = race.rings[i]["alive"]
		_race_nodes[i].visible = alive
		var mat := _race_nodes[i].material_override as StandardMaterial3D
		mat.albedo_color = RING_COLOR_NEXT if i in nxt else RING_COLOR_OTHER


# --- ガン・標的・被弾 -------------------------------------------------------

## 射撃練習のバルーンを作り直す(射撃練習でなければ消す)。出発点の前方に、少しずつずらして並べる。
func _setup_range(start: Dictionary) -> void:
	for n in _balloon_nodes:
		n.queue_free()
	_balloon_nodes.clear()
	for e in _enemies:
		if e.visual != null:
			e.visual.queue_free()
	_enemies.clear()
	weapons.targets.clear()
	weapons.reset()
	missile.reset()                       # 標的を作り直すので、飛んでいるミサイルと捕捉も消す
	if UiState.game_mode == UiState.GameMode.VERSUS:
		_spawn_enemies()
		return
	if UiState.game_mode != UiState.GameMode.GUNNERY:
		return
	if _balloons_root == null:
		_balloons_root = Node3D.new()
		_balloons_root.name = "Balloons"
		add_child(_balloons_root)
	var spots: Array[Vector3] = _course_balloon_spots()
	if spots.is_empty():
		spots = _default_balloon_spots(start)
	for pos in spots:
		weapons.add_target(pos, BALLOON_RADIUS, BALLOON_HEALTH)
		var mi := MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = BALLOON_RADIUS
		sphere.height = BALLOON_RADIUS * 2.0
		sphere.radial_segments = 16
		sphere.rings = 8
		mi.mesh = sphere
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = RING_COLOR_OTHER           # エアレースのリングと同じ色
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.position = pos
		_balloons_root.add_child(mi)
		_balloon_nodes.append(mi)


## 都市ごとの設定(course.json)のバルーンの位置(全都市ぶん)。無ければ空。高さは、地面の高さ + agl。
func _course_balloon_spots() -> Array[Vector3]:
	var out: Array[Vector3] = []
	if shell == null or shell.terrain == null:
		return out
	for c in shell.terrain.courses():
		for b in c["balloons"]:
			var alt: float = clampf(shell.terrain.surface_altitude(float(b["angle"]), float(b["axial"])) + float(b["agl"]), BALLOON_CLEARANCE, ColonyPhysics.RADIUS - 100.0)
			out.append(ColonyPhysics.surface_position(float(b["angle"]), float(b["axial"]), alt))
	return out


## 設定が無いときの既定の配置: 出発点の前方に、少しずつずらして並べる。
func _default_balloon_spots(start: Dictionary) -> Array[Vector3]:
	var out: Array[Vector3] = []
	var heading: float = float(start["heading"])
	for k in BALLOON_COUNT:
		var d := BALLOON_FIRST + BALLOON_SPACING * float(k)
		var axial := float(start["axial"]) + heading * d
		if absf(axial) > 14500.0:
			break                                                   # 端の壁の手前まで(重ならないよう、はみ出す分は置かない)
		var da := 1.2 * sin(float(k) * 1.7)                         # 角度のずれ(度。1° ≒ 52 m)
		var dz := 30.0 * sin(float(k) * 2.3 + 1.0)                  # 高度のずれ(m)
		var angle := float(start["angle"]) + da
		var alt := float(start["altitude"]) + dz
		if shell != null and shell.terrain != null:
			alt = maxf(alt, shell.terrain.surface_altitude(angle, axial) + BALLOON_CLEARANCE)     # 山の中に置かない
		alt = maxf(alt, BALLOON_CLEARANCE)
		out.append(ColonyPhysics.surface_position(angle, axial, alt))
	return out


func _refresh_balloons() -> void:
	for i in _balloon_nodes.size():
		var alive: bool = weapons.targets[i]["alive"]
		if _balloon_nodes[i].visible and not alive:
			_spawn_explosion(_balloon_nodes[i].global_position, _visual_scale("explosion_scale") * BALLOON_RADIUS * BALLOON_BURST)     # 撃破した瞬間(見えていたものが消える)だけ
		_balloon_nodes[i].visible = alive
	_balloon_sel_shown = -2
	_color_balloons()


## 選んでいるバルーンを、「次に通るリング」と同じ黄色にする(ほかはリングの色)。選択が変わったときだけ塗り直す。
func _color_balloons() -> void:
	if weapons.selected == _balloon_sel_shown:
		return
	_balloon_sel_shown = weapons.selected
	for i in _balloon_nodes.size():
		var mat := _balloon_nodes[i].material_override as StandardMaterial3D
		mat.albedo_color = RING_COLOR_NEXT if i == weapons.selected else RING_COLOR_OTHER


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


func _build_tracers() -> void:
	_tracers = _make_line_node(TRACER_COLOR)
	_missile_trail = _make_line_node(MISSILE_TRAIL_COLOR)
	(_missile_trail.material_override as StandardMaterial3D).vertex_color_use_as_albedo = true
	(_missile_trail.material_override as StandardMaterial3D).transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	(_missile_trail.material_override as StandardMaterial3D).cull_mode = BaseMaterial3D.CULL_DISABLED
	(_missile_trail.material_override as StandardMaterial3D).albedo_texture = _make_smoke_texture()
	_missile_body = _make_box_node(MISSILE_BODY, Color(0.95, 0.95, 0.95))


## 煙の帯に貼る、まだらな半透明のテクスチャ(小さい。ノイズ × 帯の縁へ薄れる)。処理は起動時に 1 回だけ。
func _make_smoke_texture() -> ImageTexture:
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.07
	noise.seed = 7
	var w := 32
	var h := 64
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		for x in w:
			var u := (float(x) + 0.5) / float(w) * 2.0 - 1.0          # 帯の幅方向 -1〜1
			var edge := clampf(1.0 - absf(u), 0.0, 1.0)
			var n := noise.get_noise_2d(float(x), float(y)) * 0.5 + 0.5
			var a := clampf((n * 2.2 - 0.3) * sqrt(edge) * 1.5, 0.0, 1.0)
			img.set_pixel(x, y, Color(1.0, 1.0, 1.0, a))
	return ImageTexture.create_from_image(img)


## 見た目だけの箱(陰影なし・影なし)。毎フレーム、位置・向き・大きさを置き直す。
func _make_box_node(box_size: Vector3, color: Color) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = box_size
	node.mesh = box
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	node.material_override = mat
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.top_level = true
	node.visible = false
	add_child(node)
	return node


## 設定値(GameSettings。無ければ既定)。見た目の倍率と、敵機のダメージに使う。
func _visual_scale(key: String) -> float:
	var gs := get_node_or_null("/root/GameSettings")
	return float(gs.get_value(key)) if gs != null else float(GameSettings.ITEMS[key]["default"])


## 線を毎フレーム描き直すためのノード(ImmediateMesh。影なし・陰影なし)。
func _make_line_node(color: Color) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = ImmediateMesh.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	node.material_override = mat
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.top_level = true
	node.extra_cull_margin = 16384.0              # 原点にある空のメッシュとして、視錐台の外に切られないように
	add_child(node)
	return node


## 飛んでいるミサイルを描く(見た目だけ。2026-11-12 ユーザー: 小さくて見えない → 倍率つきの本体と、太い煙)。
## 本体は箱(倍率 missile_scale。炎は描かない)、煙はカメラに向く半透明のまだら帯(幅が末尾へ太くなり、薄く消える。smoke_scale)。
func _update_missile_visual() -> void:
	var trail := _missile_trail.mesh as ImmediateMesh
	trail.clear_surfaces()
	_missile_body.visible = missile.flying
	if not missile.flying:
		return
	var mvel: Vector3 = missile.vel
	var mpos: Vector3 = missile.pos
	var dir: Vector3 = mvel.normalized() if mvel.length() > 0.1 else Vector3.FORWARD
	var up := Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.95 else Vector3.RIGHT
	var basis := Basis.looking_at(dir, up)
	var k := _visual_scale("missile_scale")
	_missile_body.global_transform = Transform3D(basis.scaled(Vector3.ONE * k), mpos)
	var mtrail: PackedVector3Array = missile.trail
	var n: int = mtrail.size()
	if n < 1:
		return
	# 発射位置から SMOKE_START_DIST より先の点だけ使う(先頭 = ミサイル本体の位置まで)
	var first := 0
	while first < n and mtrail[first].distance_to(mtrail[0]) < SMOKE_START_DIST:
		first += 1
	var pts := PackedVector3Array()
	for i in range(first, n):
		pts.append(mtrail[i])
	pts.append(mpos)
	if first >= n or pts.size() < 2:
		return
	var w := _visual_scale("smoke_scale")
	var cam := camera.global_position
	trail.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	for i in pts.size():
		var p: Vector3 = pts[i]
		var q: Vector3 = pts[i + 1] if i + 1 < pts.size() else p + dir
		var seg := (q - p).normalized() if (q - p).length() > 0.001 else dir
		var side: Vector3 = seg.cross(cam - p)
		side = side.normalized() if side.length() > 0.001 else basis.x
		var f := float(i) / float(pts.size() - 1)     # 0 = 末尾(古い)、1 = 先頭
		var half := lerpf(SMOKE_WIDTH_TAIL, SMOKE_WIDTH_HEAD, f) * w * 0.5
		var col := Color(1.0, 1.0, 1.0, lerpf(0.0, 1.0, sqrt(f)))
		var v := float(i) * 0.6
		trail.surface_set_color(col)
		trail.surface_set_uv(Vector2(0.0, v))
		trail.surface_add_vertex(p + side * half)
		trail.surface_set_color(col)
		trail.surface_set_uv(Vector2(1.0, v))
		trail.surface_add_vertex(p - side * half)
	trail.surface_end()


## 爆発(見た目だけ。敵機の撃墜・バルーンの撃破): 火の玉が膨らんで消え、煙の玉が少し遅れて大きく広がる。大きさ size(m)は、省略すると敵機用(explosion_scale。既定 2 倍)。
func _spawn_explosion(at: Vector3, size := -1.0) -> void:
	var k := size if size > 0.0 else _visual_scale("explosion_scale") * EXPLOSION_RADIUS
	for spec in [[Color(1.0, 0.55, 0.15, 0.9), 1.0, 0.9], [Color(0.25, 0.25, 0.25, 0.6), 1.6, 2.2]]:
		var node := MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = 1.0
		sphere.height = 2.0
		sphere.radial_segments = 12
		sphere.rings = 6
		node.mesh = sphere
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.albedo_color = spec[0]
		node.material_override = mat
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.top_level = true
		add_child(node)
		node.global_transform = Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * k * 0.15), at)
		var life: float = spec[2]
		var tw := node.create_tween().set_parallel(true)
		tw.tween_property(node, "scale", Vector3.ONE * k * float(spec[1]), life).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
		tw.tween_property(mat, "albedo_color:a", 0.0, life).set_ease(Tween.EASE_IN)
		tw.chain().tween_callback(node.queue_free)


## 飛んでいる曳光弾を、尾を引く短い線として描く(曳光弾以外は描かない)。
func _update_tracers() -> void:
	var im := _tracers.mesh as ImmediateMesh
	im.clear_surfaces()
	if weapons.bullet_pos.is_empty() or flight.crashed:
		return
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	for i in weapons.bullet_pos.size():
		var p: Vector3 = weapons.bullet_pos[i]
		# JP: 尾の長さは、飛んだ時間までに収める(撃った直後は、砲口から。機体の中を通らない)
		im.surface_add_vertex(p - weapons.bullet_vel[i] * minf(TRACER_TAIL, weapons.bullet_age[i]))
		im.surface_add_vertex(p)
	im.surface_end()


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


## 着弾予想点(CCIP)と、選んでいる標的の TD ボックスを、HUD に渡す。どちらも機軸からの角度(FPM と同じ)に、見回しの角度を足す
## (首を振ったとき、景色の中の標的・予想点に重なるように。FPM やピッチスケールは機軸に固定のまま)。
## CCIP は、軌跡を調べ直したときの、機体の座標での向き(_aim_body)を、今の姿勢で描く(機首と一緒に動く)。
func _update_sight_hud() -> void:
	hud.ccip_on = false
	hud.td_on = false
	hud.marker_deg = PackedVector2Array()
	hud.seeker_on = false
	hud.seeker_state = 0
	hud.radar_on = false
	_color_balloons()
	if flight.crashed:
		return
	var look := Vector2(look_yaw, -look_pitch)       # 視線が + 左・+ 上。機軸からの角度(+ 右・+ 上)での標的のずれは、視線の逆
	_update_missile_hud(look)
	if weapons.aim_serial != _aim_serial_seen:
		_aim_serial_seen = weapons.aim_serial
		_aim_body = flight.basis.inverse() * (weapons.aim_point - flight.pos)
	if weapons.aim_valid and _aim_body.z < -1.0:
		hud.ccip_on = true
		hud.ccip_deg = Vector2(rad_to_deg(atan2(_aim_body.x, -_aim_body.z)), rad_to_deg(atan2(_aim_body.y, -_aim_body.z))) + look
		hud.ccip_kind = weapons.aim_kind
	if UiState.game_mode == UiState.GameMode.VERSUS:
		var inv2: Basis = flight.basis.inverse()
		var marks := PackedVector2Array()
		for i in weapons.targets.size():
			if i == weapons.selected or not weapons.targets[i]["alive"]:
				continue
			var m: Vector3 = inv2 * (weapons.targets[i]["pos"] - flight.pos)
			if m.z < -1.0:
				marks.append(Vector2(rad_to_deg(atan2(m.x, -m.z)), rad_to_deg(atan2(m.y, -m.z))) + look)
			else:
				var ms := Vector2(m.x, m.y)
				marks.append((ms.normalized() if ms.length() > 0.001 else Vector2(0.0, -1.0)) * 89.0)
		hud.marker_deg = marks
	if weapons.selected >= 0 and weapons.selected < weapons.targets.size():
		var to_target: Vector3 = weapons.targets[weapons.selected]["pos"] - flight.pos
		var c: Vector3 = flight.basis.inverse() * to_target
		var dist := to_target.length()
		hud.td_on = true
		hud.td_range_m = dist
		hud.td_closure_ms = (flight.vel - weapons.targets[weapons.selected]["vel"]).dot(to_target / maxf(dist, 0.001))     # 接近速度(近づくとき正)。標的の速度を引く
		if c.z < -1.0:
			hud.td_deg = Vector2(rad_to_deg(atan2(c.x, -c.z)), rad_to_deg(atan2(c.y, -c.z))) + look
		else:
			var side := Vector2(c.x, c.y)
			hud.td_deg = (side.normalized() if side.length() > 0.001 else Vector2(0.0, -1.0)) * 89.0       # 後ろ・真横: 枠の縁へ寄せる(真後ろは下)


## ミサイルのシーカー(円と、追っている標的のひし形)と、レーダー画面を、HUD に渡す。標的があるモード(射撃練習・対戦)だけ出す。
func _update_missile_hud(look: Vector2) -> void:
	if weapons.targets.is_empty():
		return
	var nose: Vector3 = flight.to_world(Vector3.RIGHT, flight.basis)
	hud.radar_on = true
	hud.radar_range_m = Radar.SCOPE_RANGE
	hud.radar_half_angle_deg = Radar.HALF_ANGLE
	hud.radar_contacts = Radar.contacts(ColonyPhysics, flight.pos, nose, weapons.targets, weapons.selected, missile.seeker_target)
	if missile.count <= 0:
		return
	hud.seeker_on = true
	hud.seeker_center_deg = look                     # シーカーの円錐は機首の向き。首を振ったら、景色の中の機首の向きに重ねる
	hud.seeker_radius_deg = Missile.SEEKER_HALF_ANGLE
	hud.seeker_state = missile.seeker
	hud.seeker_ready = missile.can_fire()
	if missile.seeker_target >= 0 and missile.seeker_target < weapons.targets.size():
		var c: Vector3 = flight.basis.inverse() * (weapons.targets[missile.seeker_target]["pos"] - flight.pos)
		if c.z < -1.0:
			hud.seeker_deg = Vector2(rad_to_deg(atan2(c.x, -c.z)), rad_to_deg(atan2(c.y, -c.z))) + look
		else:
			hud.seeker_state = 0


# --- 敵機(対戦モード) ------------------------------------------------------

## 陸のセクタごとに、敵機を 1 機置く(SPECS/weapons.md)。外観は AircraftVisual(既定は自作のジェット機)。
func _spawn_enemies() -> void:
	if _enemies_root == null:
		_enemies_root = Node3D.new()
		_enemies_root.name = "Enemies"
		add_child(_enemies_root)
	if _enemy_template == null:
		var made: Dictionary = Visual.create(enemy_model_path)
		_enemy_template = made["node"]
		enemy_model_loaded = made["loaded"]
	# JP: 敵機は F-16。自機が別の機種のときは、自機の FCS(その機種の空力・上限で作った迎角の表)を共有しない。F-16 用の FCS を別に作る
	var enemy_fcs = fcs
	if aircraft_type != AircraftSpec.DEFAULT_NAME:
		if _enemy_fcs == null:
			_enemy_fcs = FCS.new()
			_enemy_fcs.prepare(Flight.new(ColonyPhysics))
		enemy_fcs = _enemy_fcs
	for sector in ColonyPhysics.LAND_SECTORS:
		var angle := float(sector) * ColonyPhysics.SECTOR_DEGREES
		var e = Enemy.new()
		e.setup(ColonyPhysics, enemy_fcs, shell.terrain, props.colliders, angle, 0.0, _ground_max(angle))
		var node := _enemy_template.duplicate() as Node3D
		_enemies_root.add_child(node)
		e.visual = node
		node.transform = Transform3D(e.flight.basis, e.flight.pos)
		_enemies.append(e)
		weapons.add_target(e.flight.pos, ENEMY_RADIUS, Enemy.HEALTH)


## オーバルの範囲の、地面の最高の高さ(床から。m)。巡回の高度は、これの上 2000 ft。地形が無ければ 0。
func _ground_max(angle: float) -> float:
	var terrain = shell.terrain
	if terrain == null:
		return 0.0
	# 敵機は旋回でオーバルからはみ出す(軸方向に ±2500 m、角度に ±15° ほど)ので、広めに調べる
	var top := 0.0
	var a := -Enemy.OVAL_HALF_LENGTH - 2500.0
	while a <= Enemy.OVAL_HALF_LENGTH + 2500.0:
		for da in [-25.0, -12.0, 0.0, 12.0, 25.0]:
			top = maxf(top, terrain.ground_at(ColonyPhysics.surface_position(angle + da, a, 0.0)))
		a += 500.0
	return top


## 敵機を 1 物理ステップ進める。自機の弾で壊れた敵機は落とし、敵機の弾で自機がダメージを受ける。
func _step_enemies(delta: float) -> void:
	_enemy_tick += 1
	# 対戦では、標的を選んでいなければ(最初、撃墜したあと)、一番近い敵機を自動で選ぶ(ボックスと目印で、敵機の場所が分かるように)
	if UiState.game_mode == UiState.GameMode.VERSUS and weapons.selected < 0 and weapons.alive_count() > 0:
		weapons.select_next(flight.pos)
	for i in _enemies.size():
		var e = _enemies[i]
		var t: Dictionary = weapons.targets[i]
		if e.alive and not t["alive"]:
			e.destroy()                    # 自機の弾で、耐久が尽きた
		if not e.alive:
			t["alive"] = false
			if e.visual != null:
				if e.visual.visible:
					_spawn_explosion(e.flight.pos)       # 撃墜・墜落した最初の 1 回
				e.visual.visible = false
			continue
		if (_enemy_tick + i) % ENEMY_STEP_EVERY != 0:
			continue                       # この機は、今回は回さない(次の回で、dt を倍にして進める)
		var dmg: float = e.step(delta * float(ENEMY_STEP_EVERY), flight.pos)
		if dmg > 0.0 and not flight.crashed:
			take_damage(dmg / Weapons.GUN_DAMAGE * _visual_scale("enemy_gun_damage"))     # dmg / GUN_DAMAGE = このステップの命中数の期待値
		e.last_step_frame = Engine.get_physics_frames()
		var step_dt: float = delta * float(ENEMY_STEP_EVERY)
		if t["vel"] != Vector3.ZERO:
			t["acc"] = (e.flight.vel - t["vel"]) / step_dt          # 旋回する敵機の予測に使う加速度
		t["pos"] = e.flight.pos
		t["vel"] = e.flight.vel
		if not e.alive:
			t["alive"] = false             # 地面などに衝突して墜落


## 敵機の外観を、描画のたびに、カメラと同じ時刻へ外挿する(物理は 30 Hz。そのままだと、近くで跳んで見える)。
## カメラ(自機)は、直前と今の物理ステップの間を、Engine.get_physics_interpolation_fraction() で補って描く(1 ステップ弱遅れる)。
## 敵機も同じ時刻 = (最新の物理フレーム − 1 + fraction) の位置へ、自分の状態の時刻(last_step_frame)から、位置 = 位置 + 速度 × 差、
## 姿勢 = 姿勢 × (角速度 × 差の回転)で外挿する(差が負なら、少し戻す)。
func _update_enemy_visuals() -> void:
	var frames := Engine.get_physics_frames()
	var frac := clampf(Engine.get_physics_interpolation_fraction(), 0.0, 1.0)
	var step_sec := 1.0 / float(Engine.physics_ticks_per_second)
	for e in _enemies:
		if e.visual == null or not e.alive:
			continue
		var dt := clampf((float(frames - 1 - e.last_step_frame) + frac) * step_sec, -0.1, 0.25)
		var basis: Basis = e.flight.basis
		var w: Vector3 = e.flight.omega_to_local(e.flight.omega)
		if w.length() > 1e-6:
			basis = basis * Basis(w.normalized(), w.length() * dt)
		e.visual.transform = Transform3D(basis, e.flight.pos + e.flight.vel * dt)
