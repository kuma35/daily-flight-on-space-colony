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
const Collision = preload("res://scripts/colony_collision.gd")

## 質量・慣性(NASA TP-1538 の Table I。重量 20,500 lb)
const MASS := 9295.0                 # kg(91,188 N ÷ 9.81)
const IXX := 12875.0
const IYY := 75674.0
const IZZ := 85552.0
const IXZ := 1331.0
const ENGINE_H := 216.9              # エンジンの角運動量(機首方向)kg m^2/s

## 大気(等温 288.15 K)
const RHO0 := 1.225
const GAS_R := 287.05
const TEMP := 288.15
const SOUND := 340.3

## 推力(近似)。Block 52 の F100-PW-229(静止アフターバーナーで約 129.7 kN)を目安に、M0.2 付近の値として。
## 報告書の Table VI は、エンジン名の記載がなく文字認識も崩れているため使っていない(`AIRCRAFT.md`)。
const THRUST_MAX := 117000.0
const THRUST_MIL_RATIO := 0.59       # 報告書の表の比(軍用/最大)から
const THRUST_IDLE_RATIO := 0.04
const THRUST_LAG := 1.0              # s
const MIL_THROTTLE := 0.77           # スロットルのこの位置が軍用推力

## 舵面の限界(Table I)と、操縦入力の向き(F16Aero の符号の確認から: 機首上げ = δh 負、右ロール = δa 負、右ヨー = δr 負)
const DH_MAX := 25.0
const DA_MAX := 21.5
const DR_MAX := 30.0
## エアブレーキが ON のときに足す抗力係数(基準面積 WING_AREA あたり)。開度は固定。大雑把な値で、150 m/s のとき約 0.75 G の減速。
const AIRBRAKE_CD := 0.25
## 脚(主脚・前脚・扉)を出したときに足す抗力係数(基準面積 WING_AREA あたり)。出典なしの近似(AIRCRAFT.md「脚・フラップの近似」。戦闘機の脚の抗力 ΔCD ≈ 0.015〜0.025 の中ほど)。
const GEAR_CD := 0.02
## 脚の制限速度(m/s。約 300 kt)。超えて脚を出していると、HUD が警告する(壊れはしない。最初は警告だけ)。
const GEAR_LIMIT_MPS := 154.0
## 後縁フラップ(フラッペロン)の下げ角(度)の最大と、その速度の範囲(実機は、脚を出すか ALT FLAPS で、約 240 kt 以下で最大、約 370 kt で 0 まで引き込む。真速度と同じとみなす近似)。
const FLAP_MAX_DEG := 20.0
## 後縁フラップの動く速さ(度/s)。即時に切り替えると、揚力 +0.35 が 1 ステップで入り、制御則の水平飛行が約 +0.8 G 跳ねる(critic の実測)。20° で約 2.5 s。
const FLAP_RATE_DPS := 8.0
const FLAP_FULL_BELOW_MPS := 123.0
const FLAP_ZERO_ABOVE_MPS := 190.0
## フラップ最大(20°)のときに足す係数。出典なしの近似(揚力 +0.35・抗力 +0.03・頭下げのピッチングモーメント −0.05)。下げ角に比例。
const FLAP_CL := 0.35
const FLAP_CD := 0.03
const FLAP_CM := -0.05

var physics: Node                    # ColonyPhysics(Autoload)
var aero                             # F16Aero

# 状態
var pos := Vector3.ZERO
var vel := Vector3.ZERO              # 回転座標系での速度
var basis := Basis.IDENTITY          # Godot の局所軸: x = 右、y = 上、z = 後ろ
var omega := Vector3.ZERO            # (p, q, r) 機体軸
var thrust := 0.0
var crashed := false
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
var airbrake := false
## 脚が下りているか(即時に切り替わる。アニメーション・途中の状態は無い)。下りていると抗力が増え、後縁フラップが速度に応じて下がる(空港 段階 2)。
var gear_down := false
## フラップの手動の切り替え(実機の ALT FLAPS)。ON なら、脚が上がっていても、後縁フラップが下がる。
var alt_flaps := false
## 後縁フラップの実際の下げ角(度)。目標(`flap_deflection`)へ、FLAP_RATE_DPS で動く(`step`)。力の計算(`evaluate`)・HUD・外観は、これを使う。
var flap_pos := 0.0

var xcg := 0.35
var aero_enabled := true
var thrust_enabled := true
## true のとき、推力を一次遅れで変化させず、`thrust` の値のまま固定する(検証用)。
var thrust_hold := false


func _init(physics_node: Node = null) -> void:
	physics = physics_node
	aero = Aero.new()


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
		"dr": -DR_MAX * clampf(yaw, -1.0, 1.0),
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
		cx -= _drag_rise(mach) + (AIRBRAKE_CD if airbrake else 0.0)
		# 脚・後縁フラップ: 風軸の揚力・抗力の増分(ΔCL・ΔCD)を、機体軸へ直す(CX = CL sinα − CD cosα、CZ = −CL cosα − CD sinα)。ピッチングモーメントも足す
		var flap_frac := flap_pos / FLAP_MAX_DEG
		var d_cl := FLAP_CL * flap_frac * clampf((30.0 - alpha) / 10.0, 0.0, 1.0)         # 失速(迎角 25°付近)を過ぎたら、フラップの揚力は消える(深い失速でフラップが揚力を足し続けないように)
		var d_cd := FLAP_CD * flap_frac + (GEAR_CD if gear_down else 0.0)
		if d_cl != 0.0 or d_cd != 0.0:
			var ca := cos(deg_to_rad(alpha))
			var sa := sin(deg_to_rad(alpha))
			cx += d_cl * sa - d_cd * ca
			cz += -d_cl * ca - d_cd * sa
			cm += FLAP_CM * flap_frac
		f = Vector3(cx, cy, cz) * (qbar * Aero.WING_AREA)
		m = Vector3(cl * Aero.WING_SPAN, cm * Aero.MEAN_CHORD, cn * Aero.WING_SPAN) * (qbar * Aero.WING_AREA)
	if thrust_enabled:
		f.x += thrust
	return {"force": f, "moment": m, "alpha": alpha, "beta": beta, "speed": speed, "qbar": qbar, "mach": mach, "rho": rho}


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
	var acc: Vector3 = f_world / MASS + physics.acceleration_at(st["pos"], st["vel"])

	# 回転: 慣性系に対する角速度 ω_a = ω + Ω(機体軸の成分)。I dω_a/dt + ω_a × (I ω_a + h) = M
	var w: Vector3 = st["w"]
	var spin_b := to_body(physics.SPIN, b)
	var wa := w + spin_b
	var inertia := _inertia()
	var h := Vector3(ENGINE_H, 0.0, 0.0)
	var moment: Vector3 = info["moment"]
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
	# 地面(地形があれば、その表面)。GROUND_MARGIN = 0 なら、触れた時点で墜落(colony_collision.gd)
	elif physics.altitude_at(pos) - ground_height() <= -Collision.GROUND_MARGIN:
		crashed = true
		crash_reason = "ground"
		vel = Vector3.ZERO
	# 円筒の両端(x = ±LENGTH/2)は壁(円盤)。ここに達したら衝突。位置は壁の手前へ戻す
	elif absf(pos.x) >= physics.LENGTH * 0.5:
		crashed = true
		crash_reason = "end_wall"
		pos.x = signf(pos.x) * (physics.LENGTH * 0.5 - 0.5)
		vel = Vector3.ZERO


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
	return info
