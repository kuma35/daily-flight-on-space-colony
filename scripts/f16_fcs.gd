class_name F16FCS
extends RefCounted
## F-16 style fly-by-wire control law for the colony (normal-load command, roll-rate command, yaw damper).
##
## JP: フライ・バイ・ワイヤの制御則(近似。実機の制御則ではなく、本プロジェクトの方針に沿った設計)。
## - 縦: 操縦桿は荷重倍数 Nz の指令。**中立は、その場の飛行経路(高度)を保つのに要る荷重**(案A。`AIRCRAFT.md`)。
##   引くとその上に最大 +8G が足される。荷重の指令は**絶対値**で [−3G, 9G] に制限する(G 制限は絶対値方式。実機と同じ「合計 9G」)。
##   迎角は 25° で制限する。
## - 横: 操縦桿はロールレートの指令(最大 4 rad/s ≒ 230°/s)。ヨーはダンパーとペダル。
##
## 縦の内側: 指令の荷重から、表の揚力で必要な迎角を逆算し、水平尾翼 = その迎角を保つ釣り合い値(表から解く)
## + 迎角の差と角速度のフィードバック + 荷重の誤差の積分。素の空力は不安定なので、迎角のフィードバックで安定にする。

const Aero = preload("res://scripts/f16_aero.gd")

const G0 := 9.81
var NZ_MAX := 9.0
var NZ_MIN := -3.0
const NZ_STICK_BACK := 8.0           # 操縦桿をいっぱいに引いたときに、基準へ足す G
const NZ_STICK_FWD := 4.0            # いっぱいに押したとき、基準から引く G
var ALPHA_MAX := 25.0              # 度
var ALPHA_MIN := -10.0
const MANEUVER_GAIN := 0.5           # 機動のレートの先行入力の係数(1 = 実際の荷重が要求するレートの全部。1.0 は中速の全引きで迎角が上限を最大 2.5° 超えた。0 = 入れない)

## 地上モード(接地中。空港 段階 3): スティックを、水平尾翼・エルロンへ直接。ピッチは、滑走中の機首上げ(約 70 m/s で全引き)が強すぎないよう、この割合に。
const GROUND_PITCH_GAIN := 0.7

## 離陸の滑らかな機首上げ(2026-11-27。user 要望: 離陸速度で、空力で自然に浮く・スティックを押すと地上滑走を続ける。`SPECS/airport.md`)。
## 地上(接地中。離地して GROUND_LATCH_S(f16_flight.gd。3 s)まで)は、迎角の上限を ALPHA_CAP_GROUND(尻もち 約 12〜14° の手前)・下限を ALPHA_FLOOR_GROUND にし、離地して GROUND_LATCH_S かけて、通常(上限 ALPHA_MAX・下限 ALPHA_MIN)へ移す(脚が下りていて、接地したあとだけ)。
## r = 「地上の迎角の上限での揚力 ÷ その場の体重」(翼が体重を支えられる度合い。速さ・フラップ・体感の重力で決まる)。
## 空中の制御則の重み = smoothstep(R_BLEND_LO → R_BLEND_HI)(低い r は、いままでの地上モード = 舵角の直結)。
## 手放しの基準荷重(体重に対する割合)= smoothstep(R_LIFT_LO → R_LIFT_HI)(r ≈ 1 = 失速速度 + α では、手放しは浮かない・R_LIFT_HI 以上で、自然に浮く)。
## 地上のスティック: 引き = STICK_LIFT で、基準荷重が体重(1 G)に届く(少しの引きで浮く)。押し = 全量で GROUND_PUSH_G の荷重を減らす(浮かず、水平のまま滑走)。
const ALPHA_CAP_GROUND := 12.0
const ALPHA_FLOOR_GROUND := -2.0
const R_BLEND_LO := 0.3
const R_BLEND_HI := 0.7
const R_LIFT_LO := 1.05
const R_LIFT_HI := 1.6
## 手放しの基準荷重の最大(体重の何倍か)。1 G ちょうどでは、地面すれすれを浮いたまま滑る(離地しない)ので、少し上(穏やかな上昇)。スティックの引きは、STICK_LIFT で、この荷重が足される。
const LIFT_REF_MAX := 1.15
## 離地して(車輪が浮いて)この時間(s)が過ぎたら、手放しで、経路を保つ(基準荷重が 1 G 以上。スロットルを絞っていても、沈まない)。短くすると、スロットルを絞った離陸の中止で、車輪が揚力で浮いた瞬間に、飛び上がる(試験で確認)。
const AIRBORNE_HOLD_S := 1.0
## 手放しの基準荷重は、スロットルがアイドル近く(離陸でない = 離陸の中止・着陸後の滑走)のとき 0(自動で浮かない)。THROTTLE_TAKEOFF_LO 以下で 0・THROTTLE_TAKEOFF_HI 以上で全量。スティックを引けば、浮く(パイロットの意思)。
const THROTTLE_TAKEOFF_LO := 0.2
const THROTTLE_TAKEOFF_HI := 0.5
const STICK_LIFT := 0.3
## 地上(接地中・離地後 GROUND_LATCH_S)の、迎角の指令の変化の速さの上限(度/s)。機首上げが急にならない(離地後、GROUND_LATCH_S かけて、制限を外す)。
const ALPHA_CMD_RATE_GROUND := 5.0
## 地上(接地中・離地後 GROUND_LATCH_S)は、ピッチレートのフィードバックを、k_q の何倍か増やす(離陸の機首上げを、急にしない。離地後、GROUND_LATCH_S かけて 0 へ)。
const K_Q_GROUND_EXTRA := 3.5
const GROUND_PUSH_G := 4.0

var ROLL_RATE_MAX := 4.0           # rad/s
var DH_RATE_MAX := 60.0            # 水平尾翼の速度制限(度/s。実機と同程度)

# ゲイン(試行で決めた。チェックの応答で確かめる)
## 機種の諸元(`AircraftSpec`)の、制御則の上限(NZ_MAX・NZ_MIN・ALPHA_MAX・ALPHA_MIN・ROLL_RATE_MAX・DH_RATE_MAX。キーは小文字)を反映する。空なら F-16 の既定。
## 迎角の表(`prepare`)は、反映のあとで作る。
func apply_spec(spec: Dictionary) -> void:
	direct = String(spec.get("fcs", "fbw")) == "direct"
	heli = String(spec.get("fcs", "fbw")) == "heli"
	for key in spec:
		var up := String(key).to_upper()
		if (up in ["NZ_MAX", "NZ_MIN", "ALPHA_MAX", "ALPHA_MIN", "ROLL_RATE_MAX", "DH_RATE_MAX", "DIRECT_VREF"] or up.begins_with("HELI_")) and (typeof(spec[key]) == TYPE_FLOAT or typeof(spec[key]) == TYPE_INT):
			set(up, float(spec[key]))


## ヘリ(諸元の `"fcs": "heli"`): `_update_heli`。補助あり(`heli_assist`): スティック = 姿勢の指令(傾き)・ペダル = 回頭レートの指令・反トルクは自動。補助なし: スティック = サイクリック・ペダル = テールロータ。
var heli := false
var heli_assist := true
var HELI_PITCH_MAX := 18.0          # 補助あり: スティック全量の機首上げ・下げの姿勢(度)
var HELI_ROLL_MAX := 22.0           # 補助あり: スティック全量のバンク(度)
var HELI_YAW_RATE := 45.0           # 補助あり: ペダル全量の回頭レート(度/s)
var HELI_KP := 0.06                 # 姿勢の誤差(度)→ サイクリック(−1〜1)
var HELI_KD := 0.05                 # 角速度(度/s)→ サイクリック(減衰)
var HELI_KR := 0.03                 # 回頭レートの誤差(度/s)→ ペダル(−1〜1)

## 直結(諸元の `"fcs": "direct"`。プロペラ機など、フライ・バイ・ワイヤでない機体): スティック = 舵の角度、ペダル = 方向舵。荷重・迎角の制限・自動の経路保持は無い。
var direct := false
## 直結の昇降舵の効きの基準速度(m/s。これ以上では、舵の効きを (基準 ÷ 速さ)² に絞る = 高速で舵を引ききっても、機体が壊れる荷重にならない。操縦桿の重さの代わり)。諸元の `direct_vref`。
var DIRECT_VREF := 130.0

var k_alpha := 1.5                   # 度 / 度(迎角の差)
var k_q := 0.4                       # 度 / (度/s)
var k_i := 2.5                       # 度(迎角の指令への足し) / (G s)
var k_p := 0.5                       # 操縦入力 / (rad/s)
var k_yaw_r := 0.5                   # 操縦入力 / (rad/s)
var k_yaw_b := 0.0
var yaw_washout_tau := 2.0           # s。ヨーレートの washout(高域通過)の時定数。定常旋回の r は打ち消さない


var r_lp := 0.0                      # ヨーレートの低域通過(washout の基準)
var integ := 0.0                     # 荷重の誤差の積分(迎角の指令に足す、度)
var _a_cmd_prev := 0.0                  # 前のステップの迎角の指令(地上の変化率の制限用)
var engaged := false                 # 起動時に、現在の迎角から滑らかに引き継いだか
var last := {}                       # 直近の計算結果(HUD やチェックの表示用)


func reset() -> void:
	integ = 0.0
	engaged = false
	r_lp = 0.0


## 速度に垂直な、鉛直面内の単位ベクトル(上向きに近い側)。経路の曲がり(荷重)を測る向き。
func path_normal(f) -> Vector3:
	var up: Vector3 = f.physics.up_at(f.pos)
	var vhat: Vector3 = f.vel.normalized()
	var n := up - vhat * vhat.dot(up)
	if n.length() < 0.2:                      # 真上・真下へ向かう飛行: 機体の揚力軸で代用する
		return f.basis.y
	return n.normalized()


## 局所の座標系(円周方向の移動で回る)の角速度。速度がこの角速度で回れば、局所の水平に対する経路角が保たれる。
func local_rate(f) -> Vector3:
	var physics: Node = f.physics
	var up: Vector3 = physics.up_at(f.pos)
	var spin_dir: Vector3 = physics.spinward_at(f.pos)
	var u: float = f.vel.dot(spin_dir)
	return spin_dir.cross(up) * (u / maxf(physics.radius_at(f.pos), 1.0))


## その場の飛行経路(局所の水平に対する角度)を保つのに要る荷重倍数(n 方向の比力 ÷ g)。
## JP: 回転座標系で、局所の水平に対する経路を保つには、速度が局所の座標系と一緒に u/r の角速度で回る。
## 必要な比力 s = ω_loc × v − a_field(遠心力+コリオリ)。その n 方向の成分。
func hold_load(f, n: Vector3) -> float:
	var s_req: Vector3 = local_rate(f).cross(f.vel) - f.physics.acceleration_at(f.pos, f.vel)
	return s_req.dot(n) / G0


## 荷重倍数 Nz(機体の揚力軸方向の比力 ÷ g。引き起こしで正)。
func measured_load(f, info: Dictionary) -> float:
	var force: Vector3 = info["force"]
	return -force.z / (f.MASS * G0)


## 迎角ごとの表: [釣り合いの水平尾翼角(度), そのときの -CZ]。速度によらない(β=0、前縁フラップは迎角で自動)。
## JP: 毎ステップ表を解くと重い(GDScript)ので、最初に 0.5° 刻みで作って、線形補間で使う。
const TABLE_STEP := 0.5
var _dh_table := PackedFloat64Array()
var _cn_table := PackedFloat64Array()
## 着陸形態(後縁フラップ最大 + 脚)の表。後縁フラップの下げ角の割合(flap_pos / FLAP_MAX_DEG)で、クリーンの表との間を補間する(空港 段階 3)。
var _dh_table_flap := PackedFloat64Array()
var _cn_table_flap := PackedFloat64Array()


func _build_tables(f) -> void:
	_dh_table.clear()
	_cn_table.clear()
	_dh_table_flap.clear()
	_cn_table_flap.clear()
	var a := ALPHA_MIN
	while a <= ALPHA_MAX + 1e-9:
		for with_flap in [false, true]:
			var dh := _solve_trim_dh(f, a, with_flap)
			var c: Dictionary = f.aero.coefficients(a, 0.0, dh, 0.0, 0.0, f.lef_deflection(a), 0.0, 0.0, 0.0, 150.0, f.xcg)
			var cn: float = -c["CZ"]
			if with_flap:                                  # f16_flight.gd の evaluate と同じ増分(後縁フラップ最大・脚)
				var ca := cos(deg_to_rad(a))
				var sa := sin(deg_to_rad(a))
				var d_cl: float = f.FLAP_CL * clampf((30.0 - a) / 10.0, 0.0, 1.0)
				cn += d_cl * ca + (f.FLAP_CD + f.GEAR_CD) * sa
			if with_flap:
				_dh_table_flap.append(dh)
				_cn_table_flap.append(cn)
			else:
				_dh_table.append(dh)
				_cn_table.append(cn)
		a += TABLE_STEP


func _solve_trim_dh(f, alpha: float, with_flap := false) -> float:
	var lo: float = -f.DH_MAX
	var hi: float = f.DH_MAX
	for k in 24:
		var mid := 0.5 * (lo + hi)
		var cm: float = f.aero.coefficients(alpha, 0.0, mid, 0.0, 0.0, f.lef_deflection(alpha), 0.0, 0.0, 0.0, 150.0, f.xcg)["Cm"]
		if with_flap:
			cm += f.FLAP_CM
		# δh を大きくする(後縁を下げる)と機首下げ → Cm が減る。Cm > 0 なら δh を増やす
		if cm > 0.0:
			lo = mid
		else:
			hi = mid
	return 0.5 * (lo + hi)


func _interp(table: PackedFloat64Array, alpha: float) -> float:
	var x := clampf((alpha - ALPHA_MIN) / TABLE_STEP, 0.0, float(table.size() - 1) - 1e-6)
	var i := int(x)
	return lerpf(table[i], table[i + 1], x - float(i))


## 迎角 alpha(度)での荷重倍数(釣り合いの水平尾翼角のとき)。
func load_at(f, alpha: float, qbar: float, mach: float) -> float:
	var thrust_z: float = f.thrust * sin(deg_to_rad(alpha))
	return (_interp_cfg(_cn_table, _cn_table_flap, alpha, f) * f.lift_scale(mach) * qbar * f.WING_AREA + thrust_z) / (f.MASS * G0)


## クリーンの表と着陸形態の表を、後縁フラップの下げ角の割合で補間した値。
func _interp_cfg(clean: PackedFloat64Array, flap: PackedFloat64Array, alpha: float, f) -> float:
	var frac := clampf(f.flap_pos / maxf(f.FLAP_MAX_DEG, 0.001), 0.0, 1.0)
	var c := _interp(clean, alpha)
	return c if frac <= 0.0 else lerpf(c, _interp(flap, alpha), frac)


## 荷重 nz を出す迎角(度)を、表から逆算する。
func alpha_for_load(f, nz: float, qbar: float, mach: float) -> float:
	var lo := ALPHA_MIN
	var hi := ALPHA_MAX
	for k in 14:
		var mid := 0.5 * (lo + hi)
		if load_at(f, mid, qbar, mach) < nz:
			lo = mid
		else:
			hi = mid
	return 0.5 * (lo + hi)


## 別の制御則(同じ F-16)が作った迎角の表を、そのまま使う(表は機体の空力だけで決まり、機体ごとに作り直す必要はない。敵機が増えても 0.2 s ずつかけない)。
func share_tables_from(other) -> void:
	_dh_table = other._dh_table
	_cn_table = other._cn_table
	_dh_table_flap = other._dh_table_flap
	_cn_table_flap = other._cn_table_flap


## 迎角の表を作る(最初の update() で約 0.2 s かかる。飛行の開始前に呼ぶとカクつかない)。
func prepare(f) -> void:
	if direct or heli:
		return
	if _dh_table.is_empty():
		_build_tables(f)


## 操縦入力から、機体の操縦入力と水平尾翼のトリムを決める。dt 秒進めるごとに呼ぶ。
func update(f, stick_pitch: float, stick_roll: float, pedal: float, dt: float) -> void:
	if heli:
		_update_heli(f, stick_pitch, stick_roll, pedal)
		return
	if direct:
		_update_direct(f, stick_pitch, stick_roll, pedal, dt)
		return
	prepare(f)
	var info: Dictionary = f.evaluate(f.pos, f.vel, f.basis, f.omega)
	var speed: float = info["speed"]
	var qbar: float = info["qbar"]
	var alpha: float = info["alpha"]
	var beta: float = info["beta"]
	# --- 地上 → 空中の移行(接地してから離地後 GROUND_LATCH_S まで。脚が下りているとき) ---
	var gnd := 0.0                                                 # 1 = 接地中。離地後、GROUND_LATCH_S かけて 0 へ
	if f.ground_latch:
		gnd = 1.0 - clampf(f.air_time() / f.GROUND_LATCH_S, 0.0, 1.0)
	var a_hi := lerpf(ALPHA_MAX, ALPHA_CAP_GROUND, gnd)           # 迎角の上限・下限(地上は、尻もちの手前)
	var a_lo := lerpf(ALPHA_MIN, ALPHA_FLOOR_GROUND, gnd)
	var n_vec := path_normal(f)
	var n_hold := hold_load(f, n_vec)
	var r_lift := 0.0
	var w_air := 1.0                                               # 空中の制御則の重み(接地中だけ、翼が体重を支えられる度合いで決まる)
	var s_ref := 1.0                                               # 手放しの基準荷重の割合
	if gnd > 0.0:
		r_lift = load_at(f, a_hi, qbar, info["mach"]) / maxf(n_hold, 0.05)
		s_ref = LIFT_REF_MAX * smoothstep(R_LIFT_LO, R_LIFT_HI, r_lift) * smoothstep(THROTTLE_TAKEOFF_LO, THROTTLE_TAKEOFF_HI, f.throttle)
		if f.wow:
			w_air = smoothstep(R_BLEND_LO, R_BLEND_HI, r_lift)
		elif f.air_time() > AIRBORNE_HOLD_S:                           # 離地して AIRBORNE_HOLD_S たった(確かに飛んでいる)
			s_ref = maxf(s_ref, 1.0)                                   # 離地した(車輪が浮いた)あとは、手放しで、経路を保つ(体重を支える。沈まない)
	if f.wow and (w_air < 0.001 or speed < 20.0):
		# 地上モード(翼がまだ体重を支えられない低速。空中の制御則の重みが 0): 荷重の制御則を切って、スティックを舵面へ直接(離地で wow が false になると、`engaged = false` から、荷重の制御則へ無衝撃で引き継ぐ)。
		# ペダルは、方向舵と前輪操向(f.yaw をそのまま。前輪の舵角は f16_gear.gd)
		engaged = false
		integ = 0.0
		# 水平尾翼の指令は、速度制限(DH_RATE_MAX)で、スティックの指令へ動く(離地・接地の切り替えで、指令が 1 ステップで跳ばない。critic の実測: 17.5° → 1° の跳び)。
		# 現在の舵角を `pitch_trim_dh` に移して、`pitch` は 0 にする(空中の法則と同じ形)
		var dh_now: float = clampf(-f.DH_MAX * f.pitch + f.pitch_trim_dh, -f.DH_MAX, f.DH_MAX)
		var dh_target: float = -f.DH_MAX * clampf(stick_pitch, -1.0, 1.0) * GROUND_PITCH_GAIN
		f.pitch = 0.0
		f.pitch_trim_dh = clampf(dh_now + clampf(dh_target - dh_now, -DH_RATE_MAX * dt, DH_RATE_MAX * dt), -f.DH_MAX, f.DH_MAX)
		# 横・方向は、空中と同じ法則(ロールレートの指令 + ヨーダンパー)。ダンパーが無いと、接地直後の翼がほとんど荷重を受けない速度で、ロールが発散する
		# 地上のバンクは、前輪の舵角の制限・方向舵の弱めで抑える。**エルロンで翼を水平に保つ制御は、入れない**(ブレーキ中に、ロールとヨーが発散した。試験で確認 2026-11-26)
		f.roll = clampf(k_p * (ROLL_RATE_MAX * clampf(stick_roll, -1.0, 1.0) - f.omega.x), -1.0, 1.0)
		r_lp += (f.omega.z - r_lp) * clampf(dt / yaw_washout_tau, 0.0, 1.0)
		f.yaw = clampf(pedal - k_yaw_r * (f.omega.z - r_lp), -1.0, 1.0)
		last = {"ground": true}
		return
	if speed < 20.0:
		engaged = false                           # 再加速のときに、無衝撃の引き継ぎをやり直す
		f.pitch = 0.0
		f.roll = 0.0
		f.yaw = 0.0
		return

	# --- 縦 ---
	# JP: 追従させるのは「速度に垂直な鉛直面内の比力」(n 方向)。機体の法線荷重だけ合わせても、迎角が大きいと、
	# 推力と抗力の軸方向の成分が鉛直成分に入って、経路が保てない。バンクしているときは、揚力が n からその分だけ傾く。
	var vhat: Vector3 = f.vel.normalized()
	var lift_wind: Vector3 = (f.basis.y - vhat * f.basis.y.dot(vhat)).normalized()
	# バンク補正: 中立で水平旋回の高度を保つには、バンクした分だけ荷重を増やす。60° 以上(補正 2 倍)は頭打ち。
	# 背面(内積が負)は符号を保つ: 機体の荷重を負にして初めて、揚力が経路の曲がり(n 方向)を支える
	var bank_dot := lift_wind.dot(n_vec)
	var bank_c := signf(bank_dot) * clampf(absf(bank_dot), 0.5, 1.0) if bank_dot != 0.0 else 0.5
	var stick_term := NZ_STICK_BACK * stick_pitch if stick_pitch >= 0.0 else NZ_STICK_FWD * stick_pitch
	var n_ref := n_hold                                    # 手放しの基準荷重(通常は、経路を保つのに要る荷重)
	if gnd > 0.0:
		# 地上(接地中 + 離地後 GROUND_LATCH_S): 手放しの基準荷重は、翼が体重を支えられる度合いに応じて、0 G → 体重(離陸速度を上げると、自然に浮く)。
		# スティックは、少しの引き(STICK_LIFT)で、基準荷重が体重に届く(失速速度 + α 付近では、少し引くと浮く)。押すと、荷重を減らす(浮かず、水平のまま滑走)。
		# 離地後は、GROUND_LATCH_S かけて、通常の基準・スティック(8 G / 全量)へ移す(スティックの意味の跳びを無くす)
		var ref_g := n_hold * s_ref
		var stick_g := n_hold * LIFT_REF_MAX / STICK_LIFT * stick_pitch if stick_pitch >= 0.0 else GROUND_PUSH_G * stick_pitch
		n_ref = lerpf(n_hold, ref_g, gnd)
		stick_term = lerpf(stick_term, stick_g, gnd)
	# G 制限は絶対値方式: 揚力(機体の荷重)の絶対値に制限する。操縦桿の分は、機体の荷重にそのまま足す
	var nz_body_cmd := clampf(n_ref / bank_c + stick_term, NZ_MIN, NZ_MAX)
	var nz_cmd := nz_body_cmd * bank_c
	var nz: float = measured_load(f, info)
	var f_world: Vector3 = f.to_world(info["force"], f.basis)
	var n_meas: float = f_world.dot(n_vec) / (f.MASS * G0)
	# 荷重の誤差: 飛行経路が水平に近いときは、速度に垂直な鉛直面内の比力(経路を保つのに効く量)で測る。
	# 経路が急なとき(垂直に近い)は、この方向の定義が不安定になる(宙返りの頂点では揚力と逆向き)ので、機体の荷重で測る
	var horiz := sqrt(maxf(0.0, 1.0 - pow(vhat.dot(f.physics.up_at(f.pos)), 2.0)))
	var w := clampf((horiz - 0.5) / 0.35, 0.0, 1.0)
	# n 方向の誤差は、背面(bank_c < 0)では機体の荷重軸と逆向きなので、符号を合わせて機体の荷重の誤差にする
	var load_err: float = w * (nz_cmd - n_meas) * signf(bank_c) + (1.0 - w) * (nz_body_cmd - nz)
	var a_load := clampf(alpha_for_load(f, nz_body_cmd, qbar, info["mach"]), a_lo, a_hi)
	if not engaged:
		# JP: 起動の瞬間に迎角の指令が飛ばないよう、現在の迎角を基準に、積分値を初期化する(無衝撃の引き継ぎ)
		integ = clampf(alpha - a_load, -10.0, 10.0)
		_a_cmd_prev = alpha
		r_lp = f.omega.z                              # washout も無衝撃に(旋回中の再開でダンパーが定常の r を打ち消さない)
		engaged = true
	elif f.wow and w_air < 1.0:
		integ = clampf(alpha - a_load, -10.0, 10.0)   # 接地中で、空中の制御則の重みが 1 未満の間は、積分を現在の迎角に追従させる(重みが増えても、迎角の指令が跳ばない)
	# 荷重の誤差の積分は、迎角の指令に足す(1G の誤差 ≒ 数度の迎角)。迎角の制限に達しているときは止める
	# 荷重の制限は、表からの逆算でなく実測の荷重で掛ける(表と実機の応答の差を、積分が埋められるように)。
	# 制限を超えたら、積分を戻す向きの誤差にする。積分が迎角の指令に足されても、9G・−3G を大きく超えない
	if nz > NZ_MAX:
		load_err = minf(load_err, 4.0 * (NZ_MAX - nz))     # 超えたら強く戻す(積分の遅れによる行き過ぎを抑える)
	elif nz < NZ_MIN:
		load_err = maxf(load_err, 4.0 * (NZ_MIN - nz))
	var a_cmd := clampf(a_load + integ, a_lo, a_hi)
	if gnd > 0.0:
		var step_a: float = lerpf(1.0e4, ALPHA_CMD_RATE_GROUND, gnd) * dt
		a_cmd = clampf(a_cmd, _a_cmd_prev - step_a, _a_cmd_prev + step_a)
	_a_cmd_prev = a_cmd
	var at_limit := (a_cmd >= a_hi - 0.01 and load_err > 0.0) or (a_cmd <= a_lo + 0.01 and load_err < 0.0)
	if not at_limit:
		integ = clampf(integ + k_i * load_err * dt, -10.0, 10.0)
	var dh_ff := _interp_cfg(_dh_table, _dh_table_flap, a_cmd, f)
	# ピッチレートのフィードバックは、経路に沿うのに必要なレート(円周方向の飛行では約 3°/s)との差にかける。
	# 差でなく絶対値にかけると、この正常な回転を打ち消す水平尾翼のずれが常に出る。
	# JP: 機動のレートも含める。**いま実際に出ている**揚力(機体の揚力軸方向に nz·g)が、基準(経路の法線方向に n_hold·g)
	# より大きいぶん、速度が回る角速度 v̂ × Δs / V を足す。バンクしていても揚力ベクトル全体で出すので、機体のピッチレートに
	# 正しく射影される(翼を水平にすると (nz − n_hold)·g/V と一致)。
	# - 含めないと、引いている間じゅう、ピッチレートのフィードバックが必要な回転を打ち消す側に働く(宙返りで迎角が指令より約 4° 低かった)。
	# - 指令の荷重から出す案は不採用(2026-11-03): 引き始めに迎角が大きく動く間、指令の分のレートが減衰を打ち消して、
	#   レートが過大になり、迎角の上限 25° を最大 6° 超えた(背面の全引き)。実際の荷重から出せば、定常では指令の荷重のときと一致し、
	#   過渡では迎角の変化(α̇ = q − 経路のレート)を抑える向きに効く。
	var s_extra: Vector3 = lift_wind * (nz * G0) - n_vec * (n_hold * G0)
	var maneuver_rate: Vector3 = vhat.cross(s_extra) * (MANEUVER_GAIN / speed) * (1.0 - gnd)       # 接地中は、車輪が荷重を受けるので、機動のレートは無い(離地後 GROUND_LATCH_S かけて通常へ)
	var q_ref: float = (local_rate(f) + maneuver_rate).dot(f.basis.x)
	var dh := dh_ff + k_alpha * (alpha - a_cmd) + k_q * (1.0 + K_Q_GROUND_EXTRA * gnd) * rad_to_deg(f.omega.y - q_ref)
	if f.wow and w_air < 1.0:
		# 接地中で、翼が体重を支えきれない速さ: 地上モード(舵角の直結)と空中の制御則を、重みで混ぜる
		dh = lerpf(-f.DH_MAX * clampf(stick_pitch, -1.0, 1.0) * GROUND_PITCH_GAIN, dh, w_air)
	# 水平尾翼の速度制限(起動の瞬間などに、舵が飛ばないように)
	var step_max := DH_RATE_MAX * dt
	f.pitch = 0.0
	f.pitch_trim_dh = clampf(f.pitch_trim_dh + clampf(dh - f.pitch_trim_dh, -step_max, step_max), -f.DH_MAX, f.DH_MAX)

	# --- 横・方向 ---
	var p_cmd := ROLL_RATE_MAX * clampf(stick_roll, -1.0, 1.0)
	f.roll = clampf(k_p * (p_cmd - f.omega.x), -1.0, 1.0)
	# JP: ヨーダンパーは washout(高域通過)を通した r にかける。定常旋回の r(約 g·tanφ/V)は
	# r_lp に追いつかれて打ち消さなくなり、ダッチロールのような速い r の揺れだけを抑える。
	r_lp += (f.omega.z - r_lp) * clampf(dt / yaw_washout_tau, 0.0, 1.0)
	f.yaw = clampf(pedal - k_yaw_r * (f.omega.z - r_lp) - k_yaw_b * beta, -1.0, 1.0)

	last = {"q_ref": rad_to_deg(q_ref), "n_hold": n_hold, "nz_cmd": nz_cmd, "nz": nz, "n_meas": n_meas, "load_err": load_err, "nz_body_cmd": nz_body_cmd, "alpha_cmd": a_cmd, "dh": f.pitch_trim_dh, "integ": integ, "r_lift": r_lift, "s_ref": s_ref, "w_air": w_air}


## 直結: 舵角 = 入力 × 最大舵角(水平尾翼は、トリム `pitch_trim_dh` に足す)。荷重・迎角の制限は無い(失速・引き起こしの限界は、機体の空力)。
func _update_direct(f, stick_pitch: float, stick_roll: float, pedal: float, dt: float) -> void:
	engaged = false
	var info: Dictionary = f.evaluate(f.pos, f.vel, f.basis, f.omega)
	var nz := measured_load(f, info)
	# 操縦桿を引く側は、荷重が上限(NZ_MAX)を超えたら、舵を戻す(人間が出せる荷重の限界。機体は壊れないので、舵のきき過ぎで宙返り・失速して回るのを防ぐ)
	var pull := clampf(stick_pitch, -1.0, 1.0)
	if pull > 0.0 and nz > NZ_MAX:
		pull *= clampf(1.0 - (nz - NZ_MAX) / 0.8, 0.0, 1.0)
	elif pull < 0.0 and nz < NZ_MIN:
		pull *= clampf(1.0 - (NZ_MIN - nz) / 0.8, 0.0, 1.0)
	var sp: float = info["speed"]
	if sp > DIRECT_VREF:
		pull *= clampf((DIRECT_VREF / sp) * (DIRECT_VREF / sp), 0.3, 1.0)
	f.pitch = pull
	f.roll = clampf(stick_roll, -1.0, 1.0)
	f.yaw = clampf(pedal, -1.0, 1.0)
	_auto_trim(f, info, dt)                                  # 地上でも効かせる: 手放しで加速すると、3 点姿勢のまま自分で浮く(実機の零戦と同じ。トリムが 0 のままだと、速さとともに機首が下がり、尾が浮いて、前のめりになる)
	last = {"direct": true, "nz": nz, "nz_cmd": 0.0, "nz_body_cmd": 0.0, "load_err": 0.0, "dh": -f.DH_MAX * f.pitch + f.pitch_trim_dh}


## 直結の機体の自動トリム(地上でも効く): スティックを放すと、いまの速さで 1 G(局所の水平飛行に要る荷重)を支える迎角へ、水平尾翼のトリムが追従する(手放しで水平に近い飛行。昇降舵の入力は、その上に足す)。
## JP: 迎角は、揚力係数の式から二分法で求め、そのときのモーメントが 0 になる水平尾翼角を `_solve_trim_dh`(迎角の表と同じ)で求める。
func _auto_trim(f, info: Dictionary, dt: float) -> void:
	var qbar: float = info["qbar"]
	if qbar < 50.0:
		return
	var n_hold := maxf(hold_load(f, path_normal(f)), 0.05)
	var frac := clampf(f.flap_pos / maxf(f.FLAP_MAX_DEG, 0.001), 0.0, 1.0)
	var cl_need: float = n_hold * f.MASS * G0 / (qbar * f.WING_AREA) - f.FLAP_CL * frac
	var lo := ALPHA_MIN
	var hi := ALPHA_MAX
	for k in 20:
		var mid := 0.5 * (lo + hi)
		var c: Dictionary = f.aero.coefficients(mid, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 150.0, f.xcg)
		var cl: float = -float(c["CZ"]) * cos(deg_to_rad(mid)) + float(c["CX"]) * sin(deg_to_rad(mid))
		if cl < cl_need:
			lo = mid
		else:
			hi = mid
	var a_t := 0.5 * (lo + hi)
	var dh_t := lerpf(_solve_trim_dh(f, a_t, false), _solve_trim_dh(f, a_t, true), frac)          # フラップの下げ角の割合で補間(段差を作らない)
	var step := DH_RATE_MAX * dt
	f.pitch_trim_dh = clampf(f.pitch_trim_dh + clampf(dh_t - f.pitch_trim_dh, -step, step), -f.DH_MAX, f.DH_MAX)


## ヘリ: スティック・ペダルから、サイクリック(`f.pitch`・`f.roll`)とテールロータ(`f.yaw`)を決める。コレクティブは、場面が `f.throttle` に入れる。
## 補助あり: スティック → 姿勢の指令(PD でサイクリックに換える。離すと水平に戻る)、ペダル → 回頭レートの指令(離すと、いまの向きを保つ)、反トルクは自動(`f.tail_auto`)。
## 補助なし: スティック・ペダルをそのまま(減衰だけ。傾きは手で直す)。
func _update_heli(f, stick_pitch: float, stick_roll: float, pedal: float) -> void:
	engaged = false
	f.pitch_trim_dh = 0.0
	var info: Dictionary = f.evaluate(f.pos, f.vel, f.basis, f.omega)
	var nz := measured_load(f, info)
	if heli_assist:
		var d: Dictionary = f.flight_data()
		var pitch_deg: float = d["pitch_deg"]
		var roll_deg: float = d["roll_deg"]
		var cmd_p := clampf(stick_pitch, -1.0, 1.0) * HELI_PITCH_MAX
		var cmd_r := clampf(stick_roll, -1.0, 1.0) * HELI_ROLL_MAX - rad_to_deg(f.heli_tail_thrust * (1.0 - f.TAIL_Z / f.ROTOR_HUB_Z) / maxf(f.thrust, 5000.0))       # テールロータの横力のうち、機体のトリム(中立サイクリック。TAIL_Z / ROTOR_HUB_Z ぶん)が打ち消さない残りを、左へ傾けて打ち消す(ホバーで横に流れない)
		f.pitch = clampf(HELI_KP * (cmd_p - pitch_deg) - HELI_KD * rad_to_deg(f.omega.y), -1.0, 1.0)
		f.roll = clampf(HELI_KP * (cmd_r - roll_deg) - HELI_KD * rad_to_deg(f.omega.x), -1.0, 1.0)
		f.yaw = clampf(HELI_KR * (clampf(pedal, -1.0, 1.0) * HELI_YAW_RATE - rad_to_deg(f.omega.z)), -1.0, 1.0)
		f.tail_auto = true
	else:
		f.pitch = clampf(stick_pitch, -1.0, 1.0)
		f.roll = clampf(stick_roll, -1.0, 1.0)
		f.yaw = clampf(pedal, -1.0, 1.0)
		f.tail_auto = false
	last = {"heli": true, "nz": nz, "nz_cmd": 0.0, "nz_body_cmd": 0.0, "load_err": 0.0, "dh": 0.0}
