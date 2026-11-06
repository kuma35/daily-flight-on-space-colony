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
const NZ_MAX := 9.0
const NZ_MIN := -3.0
const NZ_STICK_BACK := 8.0           # 操縦桿をいっぱいに引いたときに、基準へ足す G
const NZ_STICK_FWD := 4.0            # いっぱいに押したとき、基準から引く G
const ALPHA_MAX := 25.0              # 度
const ALPHA_MIN := -10.0
const MANEUVER_GAIN := 0.5           # 機動のレートの先行入力の係数(1 = 実際の荷重が要求するレートの全部。1.0 は中速の全引きで迎角が上限を最大 2.5° 超えた。0 = 入れない)

const ROLL_RATE_MAX := 4.0           # rad/s
const DH_RATE_MAX := 60.0            # 水平尾翼の速度制限(度/s。実機と同程度)

# ゲイン(試行で決めた。チェックの応答で確かめる)
var k_alpha := 1.5                   # 度 / 度(迎角の差)
var k_q := 0.4                       # 度 / (度/s)
var k_i := 2.5                       # 度(迎角の指令への足し) / (G s)
var k_p := 0.5                       # 操縦入力 / (rad/s)
var k_yaw_r := 0.5                   # 操縦入力 / (rad/s)
var k_yaw_b := 0.0
var yaw_washout_tau := 2.0           # s。ヨーレートの washout(高域通過)の時定数。定常旋回の r は打ち消さない


var r_lp := 0.0                      # ヨーレートの低域通過(washout の基準)
var integ := 0.0                     # 荷重の誤差の積分(迎角の指令に足す、度)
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


func _build_tables(f) -> void:
	_dh_table.clear()
	_cn_table.clear()
	var a := ALPHA_MIN
	while a <= ALPHA_MAX + 1e-9:
		var dh := _solve_trim_dh(f, a)
		var c: Dictionary = f.aero.coefficients(a, 0.0, dh, 0.0, 0.0, f.lef_deflection(a), 0.0, 0.0, 0.0, 150.0, f.xcg)
		_dh_table.append(dh)
		_cn_table.append(-c["CZ"])
		a += TABLE_STEP


func _solve_trim_dh(f, alpha: float) -> float:
	var lo := -25.0
	var hi := 25.0
	for k in 24:
		var mid := 0.5 * (lo + hi)
		var cm: float = f.aero.coefficients(alpha, 0.0, mid, 0.0, 0.0, f.lef_deflection(alpha), 0.0, 0.0, 0.0, 150.0, f.xcg)["Cm"]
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
	return (_interp(_cn_table, alpha) * f.lift_scale(mach) * qbar * Aero.WING_AREA + thrust_z) / (f.MASS * G0)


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


## 迎角の表を作る(最初の update() で約 0.2 s かかる。飛行の開始前に呼ぶとカクつかない)。
func prepare(f) -> void:
	if _dh_table.is_empty():
		_build_tables(f)


## 操縦入力から、機体の操縦入力と水平尾翼のトリムを決める。dt 秒進めるごとに呼ぶ。
func update(f, stick_pitch: float, stick_roll: float, pedal: float, dt: float) -> void:
	prepare(f)
	var info: Dictionary = f.evaluate(f.pos, f.vel, f.basis, f.omega)
	var speed: float = info["speed"]
	var qbar: float = info["qbar"]
	var alpha: float = info["alpha"]
	var beta: float = info["beta"]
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
	var n_vec := path_normal(f)
	var lift_wind: Vector3 = (f.basis.y - vhat * f.basis.y.dot(vhat)).normalized()
	# バンク補正: 中立で水平旋回の高度を保つには、バンクした分だけ荷重を増やす。60° 以上(補正 2 倍)は頭打ち。
	# 背面(内積が負)は符号を保つ: 機体の荷重を負にして初めて、揚力が経路の曲がり(n 方向)を支える
	var bank_dot := lift_wind.dot(n_vec)
	var bank_c := signf(bank_dot) * clampf(absf(bank_dot), 0.5, 1.0) if bank_dot != 0.0 else 0.5
	var n_hold := hold_load(f, n_vec)
	var stick_term := NZ_STICK_BACK * stick_pitch if stick_pitch >= 0.0 else NZ_STICK_FWD * stick_pitch
	# G 制限は絶対値方式: 揚力(機体の荷重)の絶対値に制限する。操縦桿の分は、機体の荷重にそのまま足す
	var nz_body_cmd := clampf(n_hold / bank_c + stick_term, NZ_MIN, NZ_MAX)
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
	var a_load := clampf(alpha_for_load(f, nz_body_cmd, qbar, info["mach"]), ALPHA_MIN, ALPHA_MAX)
	if not engaged:
		# JP: 起動の瞬間に迎角の指令が飛ばないよう、現在の迎角を基準に、積分値を初期化する(無衝撃の引き継ぎ)
		integ = clampf(alpha - a_load, -10.0, 10.0)
		r_lp = f.omega.z                              # washout も無衝撃に(旋回中の再開でダンパーが定常の r を打ち消さない)
		engaged = true
	# 荷重の誤差の積分は、迎角の指令に足す(1G の誤差 ≒ 数度の迎角)。迎角の制限に達しているときは止める
	# 荷重の制限は、表からの逆算でなく実測の荷重で掛ける(表と実機の応答の差を、積分が埋められるように)。
	# 制限を超えたら、積分を戻す向きの誤差にする。積分が迎角の指令に足されても、9G・−3G を大きく超えない
	if nz > NZ_MAX:
		load_err = minf(load_err, 4.0 * (NZ_MAX - nz))     # 超えたら強く戻す(積分の遅れによる行き過ぎを抑える)
	elif nz < NZ_MIN:
		load_err = maxf(load_err, 4.0 * (NZ_MIN - nz))
	var a_cmd := clampf(a_load + integ, ALPHA_MIN, ALPHA_MAX)
	var at_limit := (a_cmd >= ALPHA_MAX - 0.01 and load_err > 0.0) or (a_cmd <= ALPHA_MIN + 0.01 and load_err < 0.0)
	if not at_limit:
		integ = clampf(integ + k_i * load_err * dt, -10.0, 10.0)
	var dh_ff := _interp(_dh_table, a_cmd)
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
	var maneuver_rate: Vector3 = vhat.cross(s_extra) * (MANEUVER_GAIN / speed)
	var q_ref: float = (local_rate(f) + maneuver_rate).dot(f.basis.x)
	var dh := dh_ff + k_alpha * (alpha - a_cmd) + k_q * rad_to_deg(f.omega.y - q_ref)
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

	last = {"q_ref": rad_to_deg(q_ref), "n_hold": n_hold, "nz_cmd": nz_cmd, "nz": nz, "n_meas": n_meas, "load_err": load_err, "nz_body_cmd": nz_body_cmd, "alpha_cmd": a_cmd, "dh": f.pitch_trim_dh, "integ": integ}
