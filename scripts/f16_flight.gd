class_name F16Flight
extends RefCounted
## F-16 rigid-body flight dynamics inside the rotating colony (raw aerodynamics, no flight control system yet).
##
## JP: 回転するコロニーの座標系(`ColonyPhysics`。遠心力とコリオリ)の中で、機体の位置・速度・姿勢・角速度を積分する。
## 空気はコロニーと一緒に回っているので、回転座標系での速度がそのまま対気速度になる。
## 空力は NASA TP-1538 の表(`F16Aero`)。**フライ・バイ・ワイヤ無しの素の空力**で、機体は不安定
## (緩和静安定。報告書の本文は、基準重心 0.35c̄ で静安定が約 −4% と書いている)。操縦は舵面を直接動かす(そのままでは人間は飛ばせない)。
##
## 軸: F-16 の機体軸 x = 機首、y = 右翼、z = 下。Godot の局所軸との対応は x = −Z、y = +X、z = −Y。
## 角速度 (p, q, r) は回転座標系(コロニー)に対する値で、機体軸の成分。

const Aero = preload("res://scripts/f16_aero.gd")
const AeroSimple = preload("res://scripts/aero_simple.gd")
const Gear = preload("res://scripts/f16_gear.gd")
const Collision = preload("res://scripts/colony_collision.gd")

## 質量・慣性(NASA TP-1538 の Table I。重量 20,500 lb)
var MASS := 9295.0                 # kg(91,188 N ÷ 9.81)
var IXX := 12875.0
var IYY := 75674.0
var IZZ := 85552.0
var IXZ := 1331.0
var ENGINE_H := 216.9              # エンジンの角運動量(機首方向)kg m^2/s

## 大気(等温 288.15 K)
const RHO0 := 1.225
const GAS_R := 287.05
const TEMP := 288.15
const SOUND := 340.3

## 推力(近似)。Block 52 の F100-PW-229(静止アフターバーナーで約 129.7 kN)を目安に、M0.2 付近の値として。
## 報告書の Table VI は、エンジン名の記載がなく文字認識も崩れているため使っていない(`AIRCRAFT.md`)。
var THRUST_MAX := 117000.0
var THRUST_MIL_RATIO := 0.59       # 報告書の表の比(軍用/最大)から
var THRUST_IDLE_RATIO := 0.04
var THRUST_LAG := 1.0              # s
var MIL_THROTTLE := 0.77           # スロットルのこの位置が軍用推力

## 舵面の限界(Table I)と、操縦入力の向き(F16Aero の符号の確認から: 機首上げ = δh 負、右ロール = δa 負、右ヨー = δr 負)
var DH_MAX := 25.0
var DA_MAX := 21.5
var DR_MAX := 30.0
## 接地中の方向舵の効き(割合)。ペダルは前輪の操向に使うので、方向舵は弱める(全舵の方向舵で横すべりが付くと、翼が傾く。user の報告 2026-11-26)。
const RUDDER_GROUND_GAIN := 0.25
## エアブレーキが ON のときに足す抗力係数(基準面積 WING_AREA あたり)。開度は固定。大雑把な値で、150 m/s のとき約 0.75 G の減速。
var AIRBRAKE_CD := 0.25
## エアブレーキの開閉: 全閉 ⇔ 全開で AIRBRAKE_TIME 秒(2026-11-28 user 指示。実機は数秒かかる)。抗力は、開度(0〜1。1 = 全開 60°)に比例させる。
## 脚を出している間は、下の板が地面に触れないよう、42° までしか開かない(開度の上限 = 42 / 60)。
const AIRBRAKE_TIME := 3.0
const AIRBRAKE_GEAR_LIMIT := 0.7
## 脚(主脚・前脚・扉)を出したときに足す抗力係数(基準面積 WING_AREA あたり)。出典なしの近似(AIRCRAFT.md「脚・フラップの近似」。戦闘機の脚の抗力 ΔCD ≈ 0.015〜0.025 の中ほど)。
var GEAR_CD := 0.02
## 脚の制限速度(m/s。約 300 kt)。超えて脚を出していると、HUD が警告する(壊れはしない。最初は警告だけ)。
var GEAR_LIMIT_MPS := 154.0
## 後縁フラップ(フラッペロン)の下げ角(度)の最大と、その速度の範囲(実機は、脚を出すか ALT FLAPS で、約 240 kt 以下で最大、約 370 kt で 0 まで引き込む。真速度と同じとみなす近似)。
var FLAP_MAX_DEG := 20.0
## 後縁フラップの動く速さ(度/s)。即時に切り替えると、揚力 +0.35 が 1 ステップで入り、制御則の水平飛行が約 +0.8 G 跳ねる(critic の実測)。20° で約 2.5 s。
var FLAP_RATE_DPS := 8.0
var FLAP_FULL_BELOW_MPS := 123.0
var FLAP_ZERO_ABOVE_MPS := 190.0
## フラップ最大(20°)のときに足す係数。出典なしの近似(揚力 +0.35・抗力 +0.03・頭下げのピッチングモーメント −0.05)。下げ角に比例。
var FLAP_CL := 0.35
var FLAP_CD := 0.03
var FLAP_CM := -0.05
## 基準寸法(機種ごと。既定は F-16 = `F16Aero` の値)。力は WING_AREA、ロール・ヨーのモーメントは WING_SPAN、ピッチは MEAN_CHORD で無次元化する。
## 地上の幾何(機体軸。既定は F-16 = `f16_gear.gd`)。機種の諸元で置き換える(`apply_spec`)。
var wheels: Array = Gear.WHEELS
var hard_points: Array = Gear.HARD_POINTS
var WHEEL_Z := Gear.WHEEL_Z
var WHEELBASE := Gear.WHEELBASE
## 開始の釣り合い(150 m/s・水平飛行。迎角 度・水平尾翼のトリム 度・推力 N)。機種ごとの値は、`tools/checks/aircraft_trim.gd` で求めて、諸元に書く。
var START_ALPHA := 2.19
var START_TRIM_DH := -2.03
var START_THRUST := 8960.0
## 失速速度の目安に使う最大揚力係数(HUD・ILS。f16_scene.gd の `stall_speed`)。
var STALL_CL_MAX := 1.6
## 接地の沈下速度の上限(m/s)と、メニューで緩めたときの上限。機種ごと(諸元の `hard_landing_sink`・`hard_landing_sink_relaxed`)。既定は F-16(`f16_gear.gd`)。
## 空母に着艦する海軍機は、大きな値を持つ(設計沈下率が大きい。2026-11-30 user 指摘)。`hard_landing_sink` 変数が、いまの上限(`_init` で、緩めない値)。
var HARD_LANDING_SINK := Gear.HARD_LANDING_SINK
var HARD_LANDING_SINK_RELAXED := Gear.HARD_LANDING_SINK_RELAXED
## プロペラ機(諸元の `prop_power` が 0 より大きいとき。ジェットの推力の式の代わり)。推力 = スロットル × min(静止推力, 効率 × 出力 ÷ 速さ) × 密度比。
## prop_power = 出力(W)、prop_eta = プロペラ効率、prop_static = 静止推力(N)、prop_torque = 全開のときの反トルク(N m。機体は逆向きに左ロールを受ける)。
var PROP_POWER := 0.0
var PROP_ETA := 0.8
var PROP_STATIC := 8000.0
var PROP_TORQUE := 0.0
## ヘリコプター(諸元の `rotor_radius` が 0 より大きいとき。空力・推力の式の代わりに、ロータの力を使う。`_evaluate_heli`)。
## 推力 = コレクティブ(`throttle`)× 最大推力 × 密度比(+ 転移揚力・地面効果・オートローテーション)。サイクリック(`pitch`・`roll`)でロータの推力の向きが傾く。
## ROTOR_RADIUS = ロータの半径(m)、ROTOR_THRUST_MAX = コレクティブ全開の推力(N)、ROTOR_HUB_Z = ハブの重心からの高さ(m。ヒンジのオフセットぶんも含めた実効値)、
## ROTOR_TILT_DEG = サイクリックで傾く最大の角(度)、ROTOR_DAMP_P / ROTOR_DAMP_Q = ロータのフラッピングによる、ロール・ピッチの減衰(N m s)、ROTOR_FM = 図形的な効率(ホバーの動力の見積もり)、
## ROTOR_OMEGA = ロータの回転(rad/s)、ROTOR_TRANS_LIFT = 前進 20 m/s で増える推力の割合(転移揚力)、ROTOR_GROUND_EFFECT = 地面効果の最大の増加割合(ハブが半径の高さ以内)、
## ROTOR_AR_K = オートローテーションの推力の係数(推力 = K ρ A 降下速度²)。
## TAIL_ARM = テールロータの重心からの後ろの距離(m)、TAIL_Z = テールロータの重心からの高さ(m)、TAIL_AUTH = ペダル全量で変わる推力(N)、TAIL_MAX = 推力の上限(N)、TAIL_DAMP_R = ヨーの減衰(N m s)。
## FUS_AX / FUS_AY / FUS_AZ = 胴体の前方・横・上下の抗力面積(m²。Cd 込み)、FIN_K = 風見の安定(N m ÷ (kg/m³ · m/s · m/s))、STAB_K = 尾翼の縦の安定。
var ROTOR_RADIUS := 0.0
var ROTOR_THRUST_MAX := 50000.0
var ROTOR_HUB_Z := 1.8
var ROTOR_TILT_DEG := 8.0
var ROTOR_DAMP_P := 6000.0
var ROTOR_DAMP_Q := 20000.0
var ROTOR_FM := 0.7
var ROTOR_OMEGA := 34.0
var ROTOR_TRANS_LIFT := 0.12
var ROTOR_GROUND_EFFECT := 0.12
var ROTOR_AR_K := 0.9
## 上昇・降下の速さに対する、推力の減衰(N ÷ (m/s)。上へ動くと推力が減る。ホバーの高さが安定する)。
var ROTOR_VDAMP := 3000.0
var TAIL_ARM := 8.6
var TAIL_Z := 1.2
var TAIL_AUTH := 3000.0
var TAIL_MAX := 5000.0
var TAIL_DAMP_R := 5000.0
var FUS_AX := 1.4
var FUS_AY := 7.0
var FUS_AZ := 9.0
var FIN_K := 9.0
var STAB_K := 6.0
## テールロータの反トルクを、自動で釣り合わせるか(補助あり。`f16_fcs.gd` の `heli` が決める)。false なら、ペダルで手に取る(ホバーの反トルクの分だけは、ペダル中立で釣り合う)。
var tail_auto := true
## ホイールブレーキの有無(諸元の `wheel_brake`。0 = 無し。ヘリのスキッドは、ブレーキが無い。B キー・駐機の自動ブレーキも効かず、HUD の WB・PARK も出ない)。
var WHEEL_BRAKE := 1.0
## 直前に求めたテールロータの推力(N。+ = 尾を右へ押す)。中立サイクリックのトリムと、`f16_fcs.gd` の補助が使う。
var heli_tail_thrust := 0.0
## 開始の速さ(m/s)。機種ごと(ジェットは 150。プロペラ機は、その最高速度の手前)。
var START_SPEED := 150.0
var WING_AREA := Aero.WING_AREA
var WING_SPAN := Aero.WING_SPAN
var MEAN_CHORD := Aero.MEAN_CHORD

var physics: Node                    # ColonyPhysics(Autoload)
var aero                             # F16Aero

# 状態
var pos := Vector3.ZERO
var vel := Vector3.ZERO              # 回転座標系での速度
var basis := Basis.IDENTITY          # Godot の局所軸: x = 右、y = 上、z = 後ろ
var omega := Vector3.ZERO            # (p, q, r) 機体軸
var thrust := 0.0
var crashed := false
var crash_detail := ""              # 墜落の詳しい理由(HUD 用): 触れた硬い点の名前("tail"・"wing_l" など。reason が "ground" のとき)。無ければ ""
var relaxed_tail := false           # 尻もちを緩める(練習用。メニュー。f16_gear.gd の TAIL_Z_RELAXED)
var hard_landing_sink := 4.5        # ハードランディングの沈下速度の上限(m/s)。メニューで緩める(f16_gear.gd の HARD_LANDING_SINK_RELAXED)
var crash_reason := ""              # 墜落の理由: "ground"(地面)、"end_wall"(円筒の端の壁)、"building"(建物)
var terrain = null                  # TerrainField(地形の高さの表)。無ければ(null)、地面は平らな床。場面が、ColonyShell のものをセットする
var colliders := PackedFloat32Array()   # 建物の判定のデータ(colony_collision.gd)。ColonyProps が作ったものを、場面がセットする

# 操縦入力(−1〜1。スロットルは 0〜1)
var pitch := 0.0                     # +1 = 操縦桿を引く(機首上げ)
var roll := 0.0                      # +1 = 右ロール
var yaw := 0.0                       # +1 = 右ペダル(機首右)
var throttle := 0.0
var pitch_trim_dh := 0.0             # 水平尾翼のトリム(度)
## エアブレーキが ON か。抗力係数を足すだけの概算(NASA TP-1538 にはスピードブレーキが無い)。
var airbrake := false             # エアブレーキの指令(開く = true)。開度は airbrake_pos が、AIRBRAKE_TIME かけて追う
var airbrake_pos := 0.0           # エアブレーキの開度(0〜1。1 = 全開 60°)。抗力と外観(f16_scene.gd)に使う
## 脚が下りているか(即時に切り替わる。アニメーション・途中の状態は無い)。下りていると抗力が増え、後縁フラップが速度に応じて下がる(空港 段階 2)。
var gear_down := false
## 固定脚(諸元の `gear_fixed`。複葉機など): 脚は上げられない(常に `gear_down`)。
var gear_fixed := false
## フラップの手動の切り替え(実機の ALT FLAPS)。ON なら、脚が上がっていても、後縁フラップが下がる。
var alt_flaps := false
## 後縁フラップの実際の下げ角(度)。目標(`flap_deflection`)へ、FLAP_RATE_DPS で動く(`step`)。力の計算(`evaluate`)・HUD・外観は、これを使う。
var flap_pos := 0.0
## ホイールブレーキ(0〜1。B キー = 押している間 1)。主脚の摩擦。速さ < 0.5 m/s でスロットルがアイドルなら、自動で全ブレーキ(`f16_gear.gd` の駐機の保持)。
var brake := 0.0
## 接地している(いずれかの主脚が接地。離地して 0.3 s までは true のまま = ヒステリシス)。FCS が、地上モード(スティックの直接の操舵)に切り替える。
var wow := false
## 接地したときの、直前の空中の沈下速度の最大(m/s)。ハードランディングの判定。
var touchdown_sink := 0.0
const WOW_HOLD_S := 0.3
## 主脚の沈み(m。接地していなければ 0)。外観の脚を、車輪の位置に合わせるのに使う(`f16_scene.gd`)。
var wheel_depth := 0.0
var _air_time := 0.0                 # 主脚が接地していない時間(s)
## 接地してから、離地後 GROUND_LATCH_S(3 s)までの間 true(脚を上げても続く)。制御則(f16_fcs.gd)が、地上モードから空中の制御則へ、迎角の上限・スティックの意味を滑らかに移すのに使う(移行の長さも、これ)。
## 脚を出しただけ(接地していない)・進入では false(進入の操縦感を変えない)。
var ground_latch := false
const GROUND_LATCH_S := 3.0
var _in_contact := false             # 前のステップで、いずれかの主脚が接地していたか
var _gear_was_down := false          # 前のステップで脚が出ていたか(出した最初のステップの判定)
var _airborne_sink := 0.0            # 最後に空中だったステップの、車輪の沈下速度の最大

var xcg := 0.35
var aero_enabled := true
var thrust_enabled := true
## true のとき、推力を一次遅れで変化させず、`thrust` の値のまま固定する(検証用)。
var thrust_hold := false


func _init(physics_node: Node = null, spec: Dictionary = {}) -> void:
	physics = physics_node
	if spec.get("aero", "table") == "simple":                # 式型の空力(数表の無い機種)。基準寸法・重心の基準も、その値
		var simple = AeroSimple.new()
		simple.apply(spec.get("aero_simple", {}))
		aero = simple
		WING_AREA = simple.wing_area
		WING_SPAN = simple.wing_span
		MEAN_CHORD = simple.mean_chord
		xcg = simple.xcg_ref
	else:
		aero = Aero.new()
	apply_spec(spec)
	hard_landing_sink = HARD_LANDING_SINK


## 機種の諸元(`AircraftSpec.load_spec`)を反映する。キーは、変数名の小文字(`mass`・`wing_area` など)。
## 知らないキー(`name`・`length_m` など、他の層が使うもの)は無視する。空なら F-16 の既定のまま。
func apply_spec(spec: Dictionary) -> void:
	if spec.is_empty():
		return
	var names := {}
	for p in get_property_list():
		names[String(p["name"])] = true
	if spec.has("wheels") and typeof(spec["wheels"]) == TYPE_ARRAY:       # 車輪: [{name, pos:[x,y,z], k, c_comp, c_reb, nose}]
		var ws := []
		for w in spec["wheels"]:
			var d: Dictionary = (w as Dictionary).duplicate()
			var a: Array = d["pos"]
			d["pos"] = Vector3(float(a[0]), float(a[1]), float(a[2]))
			ws.append(d)
		wheels = ws
		_compute_ground_attitude()
	if spec.has("hard_points") and typeof(spec["hard_points"]) == TYPE_ARRAY:    # 硬い点: [[x,y,z]...](重心・機首・尾部・左翼端・右翼端・腹の順)
		var hs := []
		for a in spec["hard_points"]:
			hs.append(Vector3(float(a[0]), float(a[1]), float(a[2])))
		hard_points = hs
	if spec.get("gear_fixed", false) == true:
		gear_fixed = true
		gear_down = true
	if float(spec.get("rotor_radius", 0.0)) > 0.0:
		aero_enabled = false                                          # ヘリは、ロータ・胴体の式(`_evaluate_heli`)で力を作る
	for key in spec:
		var up := String(key).to_upper()
		if names.has(up) and typeof(get(up)) == TYPE_FLOAT and (typeof(spec[key]) == TYPE_FLOAT or typeof(spec[key]) == TYPE_INT):
			set(up, float(spec[key]))


## 地上で静止したときの機首上げ角(度。尾輪式の機体の 3 点姿勢。前輪式は 0 = 水平)。主脚と尾輪の接地点を結ぶ線が、地面に乗る姿勢。`_compute_ground_attitude` が、車輪から決める。
var ground_pitch_deg := 0.0
var _ground_main_x := 0.0
var _ground_main_z := 0.0

## 尾輪式(前輪が無い)の機体の、地上の姿勢を車輪の位置から決める。前輪があれば、水平のまま(0)。
func _compute_ground_attitude() -> void:
	ground_pitch_deg = 0.0
	var mains := []
	var tail = null
	for w in wheels:
		if w["nose"]:
			return
		if tail == null or w["pos"].x < tail["pos"].x:
			tail = w
	for w in wheels:
		if w != tail:
			mains.append(w)
	if tail == null or mains.is_empty():
		return
	var mx := 0.0
	var mz := 0.0
	for w in mains:
		mx += (w["pos"] as Vector3).x / mains.size()
		mz += (w["pos"] as Vector3).z / mains.size()
	var t: Vector3 = tail["pos"]
	if mx - t.x < 0.5:
		return
	ground_pitch_deg = rad_to_deg(atan2(mz - t.z, mx - t.x))          # 尾輪のほうが、機体軸で高い(z が小さい)ほど、機首が上がる
	_ground_main_x = mx
	_ground_main_z = mz


## 主脚の接地点(機体軸。尾輪式のとき。原点 = 重心)。外観を、地上で水平に見せるときの回転の中心。
func ground_pivot_body() -> Vector3:
	return Vector3(_ground_main_x, 0.0, _ground_main_z)


## 脚を出して静止したときの、重心の接地面からの高さ(m。静的な沈み 約 0.16 m を引く)。
func ground_rest_height() -> float:
	if ground_pitch_deg == 0.0:
		return WHEEL_Z - 0.16
	var th := deg_to_rad(ground_pitch_deg)
	return _ground_main_z * cos(th) - _ground_main_x * sin(th) - 0.16


# --- 座標の変換 ----------------------------------------------------------------

## 世界(回転座標系)のベクトルを、F-16 の機体軸の成分にする。
func to_body(w: Vector3, b := basis) -> Vector3:
	var g := b.inverse() * w
	return Vector3(-g.z, g.x, -g.y)


## F-16 の機体軸の成分を、世界のベクトルにする。
func to_world(v: Vector3, b := basis) -> Vector3:
	return b * Vector3(v.y, -v.z, -v.x)


## 機体軸の角速度 (p, q, r) を、Godot の局所軸の成分にする。
func omega_to_local(w: Vector3) -> Vector3:
	return Vector3(w.y, -w.z, -w.x)


# --- 大気 ----------------------------------------------------------------------

## 空気の密度。空気はコロニーと一緒に回っているので、半径とともに薄くなる(等温)。
func air_density(p: Vector3) -> float:
	var r: float = physics.radius_at(p)
	var w: float = physics.OMEGA
	var big_r: float = physics.RADIUS
	return RHO0 * exp(-w * w * (big_r * big_r - r * r) / (2.0 * GAS_R * TEMP))


## 真下の地面の、床からの高さ(m)。地形が無ければ 0。
func ground_height() -> float:
	return terrain.ground_at(pos) if terrain != null else 0.0


# --- 操縦と舵面 ----------------------------------------------------------------

func surfaces() -> Dictionary:
	return {
		"dh": clampf(-DH_MAX * pitch + pitch_trim_dh, -DH_MAX, DH_MAX),
		"da": -DA_MAX * clampf(roll, -1.0, 1.0),
		"dr": -DR_MAX * clampf(yaw, -1.0, 1.0) * (RUDDER_GROUND_GAIN if wow else 1.0),
	}


## 後縁フラップ(フラッペロン)の下げ角(度)。脚が下りているか、手動(alt_flaps)のとき、速度で決まる(最大 FLAP_MAX_DEG。FLAP_FULL_BELOW_MPS 以下で最大、FLAP_ZERO_ABOVE_MPS 以上で 0)。そうでなければ 0。
func flap_deflection(speed: float) -> float:
	if not (gear_down or alt_flaps):
		return 0.0
	return FLAP_MAX_DEG * clampf((FLAP_ZERO_ABOVE_MPS - speed) / (FLAP_ZERO_ABOVE_MPS - FLAP_FULL_BELOW_MPS), 0.0, 1.0)


## 脚を出していて、制限速度を超えているか(HUD の警告)。
func gear_overspeed(speed: float) -> bool:
	return gear_down and speed > GEAR_LIMIT_MPS


## 前縁フラップは迎角で自動に動く(近似。報告書の制御則は使っていない)。
func lef_deflection(alpha_deg: float) -> float:
	return clampf(1.38 * alpha_deg - 6.0, 0.0, 25.0)


## スロットルの位置からの推力の目標値(N)。密度で減る。
func thrust_target(p: Vector3) -> float:
	var sigma := air_density(p) / RHO0
	if ROTOR_RADIUS > 0.0:                                         # ヘリ: コレクティブ → ロータの推力
		var coll := clampf(throttle, 0.0, 1.0)
		var t_coll := ROTOR_THRUST_MAX * coll * sigma
		t_coll *= 1.0 + ROTOR_TRANS_LIFT * smoothstep(0.0, 20.0, vel.length())          # 転移揚力(前進で、ロータが乱れの少ない空気に入る)
		var h_hub := Gear.height_above_surface_at(self, p) + ROTOR_HUB_Z
		t_coll *= 1.0 + ROTOR_GROUND_EFFECT * clampf(1.0 - h_hub / (2.0 * ROTOR_RADIUS), 0.0, 1.0)      # 地面効果(ハブが直径の高さ以内)
		var v_down := maxf(-vel.dot(physics.up_at(p)), 0.0)                                           # 降下の速さ。風が下から当たると、コレクティブが小さくても推力が出る(オートローテーション)
		var t_auto := ROTOR_AR_K * air_density(p) * PI * ROTOR_RADIUS * ROTOR_RADIUS * v_down * v_down
		return maxf(t_coll, minf(t_auto, ROTOR_THRUST_MAX * 1.2))
	if PROP_POWER > 0.0:                                            # プロペラ機: 出力 ÷ 速さ(低速は静止推力で頭打ち)。アイドルは、わずかな抵抗(風車)
		var v_air := maxf(vel.length(), 15.0)
		var avail := minf(PROP_STATIC, PROP_ETA * PROP_POWER / v_air) * sigma
		var idle := -0.03 * avail * clampf(v_air / 30.0, 0.0, 1.0) if vel.length() > 1.0 else 0.0         # アイドルの風車の抵抗(止まっているときは 0)
		return lerpf(idle, avail, clampf(throttle, 0.0, 1.0))
	var tmax := THRUST_MAX * pow(sigma, 0.8)
	var tmil := tmax * THRUST_MIL_RATIO
	var tidle := tmax * THRUST_IDLE_RATIO
	var t := clampf(throttle, 0.0, 1.0)
	if t <= MIL_THROTTLE:
		return lerpf(tidle, tmil, t / MIL_THROTTLE)
	return lerpf(tmil, tmax, (t - MIL_THROTTLE) / (1.0 - MIL_THROTTLE))


# --- 力とモーメント -------------------------------------------------------------

## 状態から、機体にはたらく力(機体軸 N)、モーメント(機体軸 N m)、飛行状態を求める。
func evaluate(p: Vector3, v: Vector3, b: Basis, w: Vector3) -> Dictionary:
	if ROTOR_RADIUS > 0.0:
		return _evaluate_heli(p, v, b, w)
	var vb := to_body(v, b)
	var speed := vb.length()
	var alpha := rad_to_deg(atan2(vb.z, vb.x)) if speed > 0.5 else 0.0
	var beta := rad_to_deg(asin(clampf(vb.y / maxf(speed, 0.001), -1.0, 1.0))) if speed > 0.5 else 0.0
	var rho := air_density(p)
	var qbar := 0.5 * rho * speed * speed
	var mach := speed / SOUND
	var f := Vector3.ZERO
	var m := Vector3.ZERO
	if aero_enabled and speed > 1.0:
		var s := surfaces()
		var c: Dictionary = aero.coefficients(alpha, beta, s["dh"], s["da"], s["dr"], lef_deflection(alpha),
			w.x, w.y, w.z, speed, xcg)
		# 大雑把なマッハ補正(表の有効範囲はマッハ約 0.6 未満。AIRCRAFT.md): 揚力側の係数をプラントル・グラウアート則で増やし、
		# 抗力は M0.8 から急に増やして、実質的な速度上限にする
		var cx: float = c["CX"]
		var cz: float = c["CZ"]
		var cy: float = c["CY"]
		var cm: float = c["Cm"]
		var cn: float = c["Cn"]
		var cl: float = c["Cl"]
		if mach > 0.6:
			var k := lift_scale(mach)
			cz *= k
			cy *= k
			cm *= k
			cn *= k
			cl *= k
		cx -= _drag_rise(mach) + AIRBRAKE_CD * airbrake_pos
		# 脚・後縁フラップ: 風軸の揚力・抗力の増分(ΔCL・ΔCD)を、機体軸へ直す(CX = CL sinα − CD cosα、CZ = −CL cosα − CD sinα)。ピッチングモーメントも足す
		var flap_frac := flap_pos / maxf(FLAP_MAX_DEG, 0.001)        # フラップの無い機種(FLAP_MAX_DEG = 0)で 0 割りにしない
		var d_cl := FLAP_CL * flap_frac * clampf((30.0 - alpha) / 10.0, 0.0, 1.0)         # 失速(迎角 25°付近)を過ぎたら、フラップの揚力は消える(深い失速でフラップが揚力を足し続けないように)
		var d_cd := FLAP_CD * flap_frac + (GEAR_CD if gear_down else 0.0)
		if d_cl != 0.0 or d_cd != 0.0:
			var ca := cos(deg_to_rad(alpha))
			var sa := sin(deg_to_rad(alpha))
			cx += d_cl * sa - d_cd * ca
			cz += -d_cl * ca - d_cd * sa
			cm += FLAP_CM * flap_frac
		f = Vector3(cx, cy, cz) * (qbar * WING_AREA)
		m = Vector3(cl * WING_SPAN, cm * MEAN_CHORD, cn * WING_SPAN) * (qbar * WING_AREA)
	if thrust_enabled:
		f.x += thrust
		if PROP_TORQUE > 0.0:                                          # プロペラの反トルク(左ロール)。出力 ∝ スロットル × 密度
			m.x -= PROP_TORQUE * clampf(throttle, 0.0, 1.0) * rho / RHO0
	return {"force": f, "moment": m, "alpha": alpha, "beta": beta, "speed": speed, "qbar": qbar, "mach": mach, "rho": rho}


## ヘリの力とモーメント(機体軸。x 前・y 右・z 下。原点 = 重心)。戻り値は `evaluate` と同じ形。
## ロータの推力 `thrust`(一次遅れを通したコレクティブの推力)を、サイクリック(`pitch` = 後ろへ傾ける・`roll` = 右へ傾ける)で傾け、重心の上のハブ(`ROTOR_HUB_Z`)にはたらかせる(傾き × 腕でモーメント)。
## ほかに、フラッピングの減衰・主ロータの反トルク(推力の 1.5 乗)・テールロータ(ペダル + 反トルクの分)・胴体の抗力・風見(尾翼・フィン)。
func _evaluate_heli(p: Vector3, v: Vector3, b: Basis, w: Vector3) -> Dictionary:
	var vb := to_body(v, b)
	var speed := vb.length()
	var alpha := rad_to_deg(atan2(vb.z, vb.x)) if speed > 0.5 else 0.0
	var beta := rad_to_deg(asin(clampf(vb.y / maxf(speed, 0.001), -1.0, 1.0))) if speed > 0.5 else 0.0
	var rho := air_density(p)
	var t := maxf(thrust + ROTOR_VDAMP * (rho / RHO0) * vb.z, 0.0)             # vb.z = 下向きの速さ。下へ動くほど推力が増す
	var tilt := deg_to_rad(ROTOR_TILT_DEG)
	var th_p := clampf(pitch, -1.0, 1.0) * tilt                      # + = 後ろへ傾ける(機首上げ)
	var th_r := clampf(roll, -1.0, 1.0) * tilt                       # + = 右へ傾ける
	# 中立のサイクリックは、ホバーの釣り合い(トリム)にしてある: テールロータの横力・ロールのモーメントを打ち消す分だけ、ロータを左へ傾けておく(実機のヘリは、ホバーでトリムされている)
	th_r -= clampf(TAIL_Z * heli_tail_thrust / (maxf(t, 5000.0) * ROTOR_HUB_Z), -tilt, tilt)
	var dir := Vector3(-sin(th_p), sin(th_r), -cos(th_p) * cos(th_r)).normalized()
	var f := dir * t
	var m := Vector3(0.0, 0.0, -ROTOR_HUB_Z).cross(f)
	var load_k := clampf(t / (ROTOR_THRUST_MAX * 0.6), 0.3, 1.5)    # フラッピングの減衰は、推力が小さいと弱い
	m.x -= ROTOR_DAMP_P * load_k * w.x
	m.y -= ROTOR_DAMP_Q * load_k * w.y
	# 主ロータの反トルク(機首が右へ回る向き = +z まわり)と、テールロータ
	var area := PI * ROTOR_RADIUS * ROTOR_RADIUS
	var q_main := pow(t, 1.5) / (sqrt(2.0 * maxf(rho, 0.01) * area) * ROTOR_FM * ROTOR_OMEGA)
	var q_ref := pow(ROTOR_THRUST_MAX * 0.7, 1.5) / (sqrt(2.0 * RHO0 * area) * ROTOR_FM * ROTOR_OMEGA)   # ホバー付近(全開の 7 割)の反トルク。補助なしのペダル中立の釣り合い
	m.z += q_main
	var q_neutral := q_ref * pow(clampf(t / (ROTOR_THRUST_MAX * 0.7), 0.0, 1.0), 1.5)       # 補助なしのペダル中立: ホバー付近までは主ロータの反トルクに合わせる(コレクティブ 0 = 0。着陸後に回り続けない)。それ以上は、ホバーの値で固定
	var t_tail := (q_main if tail_auto else q_neutral) / TAIL_ARM - clampf(yaw, -1.0, 1.0) * TAIL_AUTH       # 右ペダル(+) = 尾を左へ押す = 機首が右へ
	t_tail = clampf(t_tail, -TAIL_MAX, TAIL_MAX)
	heli_tail_thrust = t_tail
	f.y += t_tail                                                    # 尾を右へ押す(機首が左へ回る)
	m.z -= TAIL_ARM * t_tail
	m.x += TAIL_Z * t_tail                                           # テールロータは重心より高いので、右ロールが出る
	m.z -= TAIL_DAMP_R * w.z
	# 胴体: 抗力(軸ごとの面積)・風見・尾翼
	var cdv := Vector3(FUS_AX * vb.x, FUS_AY * vb.y, FUS_AZ * vb.z)
	f -= 0.5 * rho * speed * cdv
	m.z += FIN_K * rho * speed * vb.y
	m.y -= STAB_K * rho * absf(vb.x) * vb.z
	return {"force": f, "moment": m, "alpha": alpha, "beta": beta, "speed": speed, "qbar": 0.5 * rho * speed * speed, "mach": speed / SOUND, "rho": rho}


## マッハ 0.6 以上で、揚力側の係数に掛ける大雑把な補正(プラントル・グラウアート則の比。0.92 で頭打ち)。
func lift_scale(mach: float) -> float:
	if mach <= 0.6:
		return 1.0
	var m := minf(mach, 0.92)
	return sqrt(1.0 - 0.36) / sqrt(1.0 - m * m)


## 遷音速の抗力の増加(大雑把な近似)。M0.8 以下は 0。
func _drag_rise(mach: float) -> float:
	var d := 0.0
	if mach > 0.8:
		d += 4.0 * pow(mach - 0.8, 2.0)
	if mach > 0.9:
		d += 30.0 * pow(mach - 0.9, 2.0)
	return d


## 状態の時間微分。state = {pos, vel, q(Quaternion), w(機体軸の角速度)}
func derivative(st: Dictionary) -> Dictionary:
	var b := Basis(st["q"])
	var info := evaluate(st["pos"], st["vel"], b, st["w"])
	var f_world := to_world(info["force"], b)
	var moment_ground := Vector3.ZERO
	if gear_down and Gear.height_above_surface_at(self, st["pos"]) <= Gear.NEAR_GROUND:     # 車輪の力(脚を出していて、地面の近くのときだけ。空力とは別に足す = FCS の荷重の測定を汚さない)
		var g := Gear.forces(self, st["pos"], st["vel"], b, st["w"])
		f_world += g["force"]
		moment_ground = g["moment"]
	var acc: Vector3 = f_world / MASS + physics.acceleration_at(st["pos"], st["vel"])

	# 回転: 慣性系に対する角速度 ω_a = ω + Ω(機体軸の成分)。I dω_a/dt + ω_a × (I ω_a + h) = M
	var w: Vector3 = st["w"]
	var spin_b := to_body(physics.SPIN, b)
	var wa := w + spin_b
	var inertia := _inertia()
	var h := Vector3(ENGINE_H, 0.0, 0.0)
	var moment: Vector3 = (info["moment"] as Vector3) + moment_ground
	var wa_dot: Vector3 = inertia.inverse() * (moment - wa.cross(inertia * wa + h))
	var w_dot: Vector3 = wa_dot + w.cross(spin_b)       # コロニーの自転の成分が機体軸で回る分

	var wl := omega_to_local(w)
	var q: Quaternion = st["q"]
	var q_dot := (q * Quaternion(wl.x, wl.y, wl.z, 0.0)) * 0.5
	return {"pos": st["vel"], "vel": acc, "q": q_dot, "w": w_dot}


func _inertia() -> Basis:
	return Basis(Vector3(IXX, 0.0, -IXZ), Vector3(0.0, IYY, 0.0), Vector3(-IXZ, 0.0, IZZ))


# --- 積分 ----------------------------------------------------------------------

func state() -> Dictionary:
	return {"pos": pos, "vel": vel, "q": basis.orthonormalized().get_rotation_quaternion(), "w": omega}


func _add(st: Dictionary, d: Dictionary, h: float) -> Dictionary:
	var q: Quaternion = st["q"]
	var dq: Quaternion = d["q"]
	var nq := Quaternion(q.x + dq.x * h, q.y + dq.y * h, q.z + dq.z * h, q.w + dq.w * h).normalized()
	return {"pos": st["pos"] + d["pos"] * h, "vel": st["vel"] + d["vel"] * h, "q": nq, "w": st["w"] + d["w"] * h}


## 1 ステップ進める(4 次のルンゲ・クッタ)。大きな dt は小さく分けて呼ぶこと(1/60 s 以下)。
func step(dt: float) -> void:
	if crashed:
		return
	# 接地の状態(ステップの初めの値)。空中の間は、車輪の沈下速度を持っておく(ハードランディングの判定)
	_update_contact(dt)
	var brake_target := (AIRBRAKE_GEAR_LIMIT if gear_down else 1.0) if airbrake else 0.0      # エアブレーキは、一定の速さで動く
	airbrake_pos = move_toward(airbrake_pos, brake_target, dt / AIRBRAKE_TIME)
	# 後縁フラップは、目標へ一定の速さで動く
	flap_pos = move_toward(flap_pos, flap_deflection((vel as Vector3).length()), FLAP_RATE_DPS * dt)
	# 推力の一次遅れ
	if thrust_enabled and not thrust_hold:
		thrust += (thrust_target(pos) - thrust) * (1.0 - exp(-dt / THRUST_LAG))
	var p_before := pos
	var s0 := state()
	var k1 := derivative(s0)
	var k2 := derivative(_add(s0, k1, dt * 0.5))
	var k3 := derivative(_add(s0, k2, dt * 0.5))
	var k4 := derivative(_add(s0, k3, dt))
	var q0: Quaternion = s0["q"]
	var sum_q := Quaternion(
		(k1["q"].x + 2.0 * k2["q"].x + 2.0 * k3["q"].x + k4["q"].x) / 6.0,
		(k1["q"].y + 2.0 * k2["q"].y + 2.0 * k3["q"].y + k4["q"].y) / 6.0,
		(k1["q"].z + 2.0 * k2["q"].z + 2.0 * k3["q"].z + k4["q"].z) / 6.0,
		(k1["q"].w + 2.0 * k2["q"].w + 2.0 * k3["q"].w + k4["q"].w) / 6.0)
	pos += (k1["pos"] + 2.0 * k2["pos"] + 2.0 * k3["pos"] + k4["pos"]) * (dt / 6.0)
	vel += (k1["vel"] + 2.0 * k2["vel"] + 2.0 * k3["vel"] + k4["vel"]) * (dt / 6.0)
	omega += (k1["w"] + 2.0 * k2["w"] + 2.0 * k3["w"] + k4["w"]) * (dt / 6.0)
	var nq := Quaternion(q0.x + sum_q.x * dt, q0.y + sum_q.y * dt, q0.z + sum_q.z * dt, q0.w + sum_q.w * dt).normalized()
	basis = Basis(nq)
	# 建物を先に判定する。建物の根元へ低く突っ込むと、終点が地面以下にもなるので、地面を先にすると、押し出されず建物の中に残る
	var hit := Collision.segment_hit(colliders, p_before, pos)
	if hit >= 0:
		crashed = true
		crash_reason = "building"
		# 見えている建物の外へ、一番近い面から押し出す。建物の中から見ないように
		pos = Collision.push_out(colliders, hit, p_before)
		vel = Vector3.ZERO
	# ハードランディング: 空中から初めて車輪が接地するとき、直前の沈下速度が大きすぎる
	elif gear_down and not _in_contact and Gear.forces(self, pos, vel, basis, omega)["main_contact"] > 0 and _record_touchdown() > hard_landing_sink:
		crashed = true
		crash_reason = "hard_landing"
		vel = Vector3.ZERO
	# 地面(地形があれば、その表面)。**脚を出している(空港の離着陸の形態)ときだけ**、機体の硬い点(重心・機首・尾部・翼端・腹)のどれかが接地面に触れたら墜落(f16_gear.gd。
	# 尻もち・翼端。user 確認 2026-11-25: 脚を上げた飛行は、これまでどおり、重心が触れたら墜落(CLAUDE.md の決定: 衝突はアクション寄り。尾根すれすれを優先)。GROUND_MARGIN = 0 なら、触れた時点で
	elif (gear_down and _hit_hard_point()) or (not gear_down and physics.altitude_at(pos) - ground_height() <= -Collision.GROUND_MARGIN):
		crashed = true
		crash_reason = "ground"
		if not gear_down:
			crash_detail = "belly"
		vel = Vector3.ZERO
	# 円筒の両端(x = ±LENGTH/2)は壁(円盤)。ここに達したら衝突。位置は壁の手前へ戻す
	elif absf(pos.x) >= physics.LENGTH * 0.5:
		crashed = true
		crash_reason = "end_wall"
		pos.x = signf(pos.x) * (physics.LENGTH * 0.5 - 0.5)
		vel = Vector3.ZERO


## 硬い点が接地面に触れたか(触れたら `crash_detail` に点の名前を入れる)。
func _hit_hard_point() -> bool:
	crash_detail = Gear.hard_point_hit(self)
	return crash_detail != ""


## 主脚が空中から初めて接地するとき、`touchdown_sink` に、直前の空中の沈下速度を入れて返す(ハードランディングの判定。毎回の接地の値)。
func _record_touchdown() -> float:
	touchdown_sink = _airborne_sink
	return touchdown_sink


## 接地の状態を、ステップの初めに更新する(wow・ハードランディングの判定用の沈下速度)。
## ハードランディングは、**主脚**が空中から初めて接地するときだけ見る(前輪だけが接地したままのポーポイズでも、主脚の接地は見る。
## 低い所で脚を出したとき(出した最初のステップで、もう接地していても)は、脚を出す前の沈下速度で見る)。
func _update_contact(dt: float) -> void:
	if not gear_down:
		wow = false
		_in_contact = false
		_gear_was_down = false
		if ground_latch:                                       # 離地の直後に脚を上げても、地上 → 空中の移行(GROUND_LATCH_S)は続ける(制御則の跳びを避ける)
			_air_time += dt
			if _air_time > GROUND_LATCH_S:
				ground_latch = false
		else:
			_air_time = 0.0
		return
	var first_step := not _gear_was_down
	if first_step:                                             # 脚を出した最初のステップ: 接地していない状態から始める(出した時点で、もう接地していても、ハードランディングの判定をする)
		_gear_was_down = true
		_in_contact = false
		_airborne_sink = Gear.max_sink(self)
	if Gear.height_above_surface(self) > Gear.NEAR_GROUND:     # 地面から遠い(接地面から 10 m 以上): 車輪も硬い点も、調べない
		wow = false
		wheel_depth = 0.0
		_in_contact = false
		_air_time += dt
		_airborne_sink = Gear.max_sink(self)
		if _air_time > GROUND_LATCH_S:                         # 離地して 10 m を超えても、移行(GROUND_LATCH_S)は続ける
			ground_latch = false
		return
	var g := Gear.forces(self, pos, vel, basis, omega)
	var main_any: bool = g["main_contact"] > 0
	wheel_depth = 0.0
	for ww in g["wheels"]:
		if ww["name"] != "nose":
			wheel_depth = maxf(wheel_depth, float(ww["depth"]))
	if main_any:
		wow = true
		_air_time = 0.0
		ground_latch = true
	else:
		_air_time += dt
		if _air_time > WOW_HOLD_S:
			wow = false
		if _air_time > GROUND_LATCH_S:
			ground_latch = false
		_airborne_sink = Gear.max_sink(self)
	_in_contact = main_any and not first_step


## 主脚が接地していない時間(s)。
func air_time() -> float:
	return _air_time


## 飛行状態(HUD などに渡す値)。
func flight_data() -> Dictionary:
	var info := evaluate(pos, vel, basis, omega)
	var up: Vector3 = physics.up_at(pos)
	var fwd := to_world(Vector3.RIGHT, basis)       # 機首方向(機体軸の x)
	var right := basis.x
	var pitch_deg := rad_to_deg(asin(clampf(fwd.dot(up), -1.0, 1.0)))
	# 右翼下げが正: 右翼の向きの上方成分が負なら右翼下げ
	var roll_deg := rad_to_deg(atan2(-right.dot(up), basis.y.dot(up)))
	info["altitude"] = physics.altitude_at(pos) - ground_height()      # 電波高度: 地面(地形があれば、その高さ)の上
	info["altitude_abs"] = physics.altitude_at(pos)                    # 絶対高度: 地面レベル(高度 0 = 床)からの高さ(HUD の高度テープ)
	info["pitch_deg"] = pitch_deg
	info["roll_deg"] = roll_deg
	info["felt_g"] = physics.felt_gravity(pos, vel)
	info["thrust"] = thrust
	var vb := to_body(vel, basis)                                       # 機体軸の速度(x 前・y 右)。ヘリの HUD が、前後を符号つきで出すのに使う
	info["vx_body"] = vb.x
	info["vy_body"] = vb.y
	return info
