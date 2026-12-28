extends RefCounted
## F-16 landing gear: wheel contact forces (spring-damper, friction, brake, nose-wheel steering) and the airframe hard points.
##
## JP: F-16 の車輪(脚)の力と、機体の硬い点(空港 段階 3。SPECS/airport.md)。`f16_flight.gd` の `derivative()`(車輪の力)と `step()`(墜落の判定)が呼ぶ。
## - **車輪 3 点**(機体軸。x 前・y 右・z 下。原点 = 重心): 前脚と左右の主脚。**脚を出している(`gear_down`)ときだけ**、力が働く。
##   各車輪に、ばね・ダンパーの法線力(伸びるときは減衰を強める。ストロークの終わりで底づき)と、床に対する速度で決める摩擦(転がり抵抗・横すべり・ブレーキ)。
##   前輪は、ペダルで操向する(低速のとき)。値は、出典のない近似(`AIRCRAFT.md`「車輪・地上の近似」)。
## - **硬い点**(重心・機首・尾部・両翼端・腹): どれかが接地面以下になったら墜落(脚が上がっているときの着陸・翼端・尻もち)。
## - 接地面 = 地面の高さ + 空港の舗装・芝の重ね高さ(`TerrainSet.surface_info`)。見えている舗装に、車輪が埋まらないように。
## - 車輪の力は、床(回転座標系)に対する速度で計算する。床に対して静止していれば、重力は遠心力だけ(接線成分なし)なので、そのまま止まる。
## `class_name` は付けない(`--script` の検査で認識されないため)。ColonyPhysics は、渡された Flight の `physics` を使う。

## 車輪: {"name", "pos"(機体軸)、"k"(ばね N/m)、"c_comp"(圧縮の減衰 N s/m)、"c_reb"(伸びの減衰)、"nose"(前輪か)}。
## 車輪の接地点の、重心からの下向きの距離(m。脚が伸びきったとき)。外観の脚を、実際に接地した車輪の位置に合わせるときに使う。
const WHEEL_Z := 1.9
const WHEELS := [
	{"name": "nose", "pos": Vector3(3.1, 0.0, 1.9), "k": 1.2e5, "c_comp": 1.6e4, "c_reb": 2.2e4, "nose": true},
	{"name": "main_l", "pos": Vector3(-0.9, -1.18, 1.9), "k": 2.2e5, "c_comp": 3.5e4, "c_reb": 5.0e4, "nose": false},
	{"name": "main_r", "pos": Vector3(-0.9, 1.18, 1.9), "k": 2.2e5, "c_comp": 3.5e4, "c_reb": 5.0e4, "nose": false},
]
## 脚のストローク(m)。これを超えて沈むと、底づきの硬いばねが加わる。
const STROKE := 0.45
const K_BOTTOM := 2.0e6
## 機体の硬い点(機体軸。m): 重心・機首・尾部(約 14° の機首上げで接地 = 実機の尻もち角)・両翼端・腹。
const HARD_POINTS := [
	Vector3(0.0, 0.0, 0.0), Vector3(7.4, 0.0, 0.1), Vector3(-7.3, 0.0, 0.1),
	Vector3(-1.6, -4.57, -0.15), Vector3(-1.6, 4.57, -0.15), Vector3(0.4, 0.0, 0.95),
]
## 接地の沈下速度の上限(m/s)。これを超えて接地すると、ハードランディングで墜落(実機の設計沈下率 約 3 m/s より緩い。アクション寄り)。
const HARD_LANDING_SINK := 4.5
## メニューで緩めたときの沈下速度の上限(m/s)。3° のパスを引き起こさずに降りる沈下(約 3.8 m/s)に、余裕を持たせる(練習用)。
const HARD_LANDING_SINK_RELAXED := 6.0
## 硬い点の名前(`HARD_POINTS` と同じ並び)。墜落の理由の表示に使う。
const HARD_POINT_NAMES := ["cg", "nose", "tail", "wing_l", "wing_r", "belly"]
## 尾部の硬い点を、メニューで緩めたときの z(機体軸。下向きが正。通常 0.1)。主脚が伸びきったときの尻もち角が、約 14° から約 18.7° に上がる(練習用)。
const TAIL_Z_RELAXED := -0.3

## 摩擦係数: 転がり抵抗(舗装・芝・その他の地面)、横すべり、ブレーキ(主脚)、縦方向の上限。
const MU_ROLL := {"paved": 0.02, "grass": 0.08, "ground": 0.10}
const MU_SIDE := {"paved": 0.7, "grass": 0.5, "ground": 0.45}
const MU_BRAKE := 0.45
## 差動ブレーキの強さ(ペダル全量で、踏んだ側 ×(1 + この値)、逆側 ×(1 − この値))。
const BRAKE_DIFF := 0.8
const MU_LONG_MAX := 0.8
## 前進方向の摩擦を滑らかにする速さ(m/s)。小さすぎると、低速でチャタリングする。
const V_ROLL := 0.3
## 横すべりは、速度でなく、すべり角(横の速さ ÷ 前進の速さ。ラジアン)で決める(実機のタイヤの特性)。ただし前進の速さは、この値(m/s)を下限にする(止まっていても、横には動きにくい)。
## すべり角が SLIP_REF のとき、摩擦円の約 76%。速度で決めると、巡航に近い速さでの小さな横すべり(0.3 m/s ≒ 0.3°)が、摩擦円いっぱいの力になり、重心より 1.9 m 下の力で、機体がロールの向きへ転がる(critic でなく試験で発見)。
const V_SLIP_MIN := 3.0
const SLIP_REF := 0.12
## 前輪の操向: 最大の舵角(度)・全量で効く速さ(m/s)・効かなくなる速さ。
## 速さが上がると、横加速度 STEER_A_LAT(m/s²。約 0.15 g)を超えないよう、舵角を制限する(軸距 WHEELBASE から、旋回半径 = 軸距 ÷ tan 舵角、横加速度 = v² ÷ 半径)。
## 制限しないと、12 m/s で最大舵角を取ったとき、横加速度が 1.3 g になり、重心の 1.9 m 下の車輪の横力で、機体が大きく傾いて、翼端が滑走路に触れた(user の報告 2026-11-26)。
const WHEELBASE := 4.0
const STEER_A_LAT := 1.5
## 地上のロール(バンク)の抑え: 主脚が接地しているとき、ロール角に比例・ロールレートに比例して、戻すモーメントを足す(オレオのロール剛性・スタビライザーの代わり。N m/rad・N m s/rad)。
## 旋回・ペダル操作で、機体が傾かないように(user 指示 2026-11-26)。ばねの剛性(主脚 2.2e5 × 輪距²/2 ≒ 6e5 N m/rad)に足す。
const ROLL_HOLD_K := 5.0e5
const ROLL_HOLD_C := 1.0e4
const STEER_MAX_DEG := 20.0
const STEER_FULL_BELOW := 12.0
const STEER_ZERO_ABOVE := 45.0
## 駐機の保持: この速さ(m/s)未満で、スロットルがこの値未満なら、自動で全ブレーキ(アイドル推力で動き出さないため)。
const PARK_SPEED := 0.5
const PARK_THROTTLE := 0.1


## 機体軸の点 pos_b の、世界の位置・速度。b = 機体の姿勢、w = 機体軸の角速度。
static func point_state(f, p: Vector3, v: Vector3, b: Basis, w: Vector3, pos_b: Vector3) -> Dictionary:
	var off: Vector3 = f.to_world(pos_b, b)
	var w_world: Vector3 = b * f.omega_to_local(w)               # 角速度(回転座標系に対する)を、世界の成分に
	return {"off": off, "pos": p + off, "vel": v + w_world.cross(off)}


## 接地面の情報: {"height"(床からの接地面の高さ m)、"kind"("paved" / "grass" / "ground")}。
static func surface_at(f, p: Vector3) -> Dictionary:
	var angle: float = rad_to_deg(atan2(-p.y, -p.z))
	var height: float = f.physics.floor_altitude(p.x)
	var kind := "ground"
	if f.terrain != null:
		height = f.terrain.ground_at(p)
		if f.terrain.has_method("surface_info"):
			var info: Dictionary = f.terrain.surface_info(angle, p.x)
			kind = info["kind"]
			height += float(info["lift"])
	return {"height": height, "kind": kind}


## 車輪・硬い点を調べる範囲: 重心の、接地面からの高さ(m)がこれ以下のときだけ。機首・尾部・翼端の重心からの距離(最大 約 7.5 m)+ 脚の高さ + 余裕。これより上は、何も接地しない(計算を省く)。
const NEAR_GROUND := 12.0


## 重心の、接地面(舗装・芝を含む)からの高さ(m)。
static func height_above_surface(f) -> float:
	return height_above_surface_at(f, f.pos)


static func height_above_surface_at(f, p: Vector3) -> float:
	return f.physics.altitude_at(p) - float(surface_at(f, p)["height"])


## 前輪の舵角(度)。ペダル(yaw: +1 = 右)で、低速のときだけ効く。
static func steer_deg(yaw: float, speed: float, wheelbase := WHEELBASE) -> float:
	var fade := clampf((STEER_ZERO_ABOVE - speed) / (STEER_ZERO_ABOVE - STEER_FULL_BELOW), 0.0, 1.0)
	var limit := rad_to_deg(atan(wheelbase * STEER_A_LAT / maxf(speed * speed, 1.0)))         # 横加速度の制限から決まる舵角の上限
	return minf(STEER_MAX_DEG, limit) * clampf(yaw, -1.0, 1.0) * fade


## ブレーキの強さ(0〜1)。押している間(brake)か、駐機の保持。
static func brake_amount(f, speed: float) -> float:
	if f.WHEEL_BRAKE <= 0.0:                                  # ブレーキの無い機種(ヘリのスキッド)
		return 0.0
	var held: bool = speed < PARK_SPEED and f.throttle < PARK_THROTTLE
	return 1.0 if held else clampf(f.brake, 0.0, 1.0)


## 車輪の力: {"force"(世界 N)、"moment"(機体軸 N m)、"contact"(接地している車輪の数)、"main_contact"(主脚の接地数)、"wheels"(接地した車輪ごとの {name, depth, normal, force_body, kind}。検査・調整用)}。
## p・v・b・w = 状態(位置・速度・姿勢・機体軸の角速度)。脚が上がっていれば 0。
static func forces(f, p: Vector3, v: Vector3, b: Basis, w: Vector3) -> Dictionary:
	var force_total := Vector3.ZERO
	var moment_total := Vector3.ZERO
	var contact := 0
	var main_contact := 0
	var per_wheel: Array = []
	if not f.gear_down:
		return {"force": force_total, "moment": moment_total, "contact": 0, "main_contact": 0, "wheels": per_wheel}
	var speed := v.length()
	var brake: float = brake_amount(f, speed)
	for wheel in f.wheels:
		var st := point_state(f, p, v, b, w, wheel["pos"])
		var wp: Vector3 = st["pos"]
		var up: Vector3 = f.physics.up_at(wp)
		var surf := surface_at(f, wp)
		var depth: float = float(surf["height"]) - f.physics.altitude_at(wp)          # 接地面より下へ潜った深さ(m)
		if depth <= 0.0:
			continue
		contact += 1
		if not wheel["nose"]:
			main_contact += 1
		var vw: Vector3 = st["vel"]
		var vn: float = vw.dot(up)                                                   # 上向き(軸へ向かう向き)の速度。負 = 圧縮
		var damping: float = wheel["c_comp"] if vn < 0.0 else wheel["c_reb"]
		var normal: float = wheel["k"] * depth - damping * vn
		if depth > STROKE:
			normal += K_BOTTOM * (depth - STROKE)
		normal = maxf(normal, 0.0)
		var kind: String = surf["kind"]
		# 車輪の向き(接地面の接平面の中の前向き)。前輪は、操向の舵角ぶん回す
		var fwd_w: Vector3 = f.to_world(Vector3.RIGHT, b)
		var fwd: Vector3 = (fwd_w - up * fwd_w.dot(up)).normalized()
		var right: Vector3 = fwd.cross(up).normalized()
		var steer_gain: float = float(wheel.get("steer", 1.0 if wheel["nose"] else 0.0))      # 操向の係数(前輪 1。尾輪は、諸元の `steer`: 尾輪式は −1 = 右ペダルで尾輪が左へ向き、機首が右へ回る)
		if steer_gain != 0.0:
			var steer := deg_to_rad(steer_gain * steer_deg(f.yaw, speed, f.WHEELBASE))
			fwd = (fwd * cos(steer) + right * sin(steer)).normalized()
			right = fwd.cross(up).normalized()
		var vt: Vector3 = vw - up * vn
		var v_f: float = vt.dot(fwd)
		var v_l: float = vt.dot(right)
		var mu_long: float = float(wheel.get("mu_skid", MU_ROLL[kind]))             # スキッド(諸元の `mu_skid`)は、転がらずに滑る(地面の種類によらない摩擦)
		var roll_drag: float = mu_long * normal * tanh(v_f / V_ROLL)
		# 差動ブレーキ(ペダル先端のブレーキ): ブレーキを踏んでいるとき、ペダルを踏んだ側の主脚を強く(逆側を弱く)する。接地中の方向舵は弱い(RUDDER_GROUND_GAIN)ので、速い滑走の針路は、これで保つ
		var diff_k := 1.0
		if brake > 0.05 and not wheel["nose"]:
			var pedal_side: float = clampf(f.yaw, -1.0, 1.0) * (1.0 if (wheel["pos"] as Vector3).y > 0.0 else -1.0)
			diff_k = clampf(1.0 + BRAKE_DIFF * pedal_side, 0.2, 1.0 + BRAKE_DIFF)
		var brake_drag: float = 0.0 if wheel["nose"] else MU_BRAKE * brake * diff_k * normal * tanh(v_f / V_ROLL)
		var long_force: float = clampf(roll_drag + brake_drag, -MU_LONG_MAX * normal, MU_LONG_MAX * normal)
		var slip: float = v_l / maxf(absf(v_f), V_SLIP_MIN)
		var side_force: float = MU_SIDE[kind] * normal * tanh(slip / SLIP_REF)
		var fw: Vector3 = up * normal - fwd * long_force - right * side_force
		force_total += fw
		var fb: Vector3 = f.to_body(fw, b)
		moment_total += (wheel["pos"] as Vector3).cross(fb)
		per_wheel.append({"name": wheel["name"], "depth": depth, "normal": normal, "force_body": fb, "kind": kind})
	if main_contact > 0:                                       # 地上のロールの抑え(バンクしない)。ロール角 = 右翼下げが正(`flight_data` と同じ)
		var up0: Vector3 = f.physics.up_at(p)
		var roll_angle := atan2(-b.x.dot(up0), b.y.dot(up0))
		moment_total.x += -ROLL_HOLD_K * roll_angle - ROLL_HOLD_C * w.x * float(main_contact) * 0.5
	return {"force": force_total, "moment": moment_total, "contact": contact, "main_contact": main_contact, "wheels": per_wheel}


## 脚を出していて、主脚が接地しているか。ヒステリシスなしの瞬間の値。
static func main_contact_now(f) -> bool:
	return forces(f, f.pos, f.vel, f.basis, f.omega)["main_contact"] > 0


## 空中の主脚の、下向きの速さ(m/s。下降が正)の最大値。ハードランディングの判定の元(接地の直前の値を持っておく)。前輪は含めない(主脚が先に接地したあとの、機首が落ちる速さは、ハードランディングではない)。
static func max_sink(f) -> float:
	var sink := -INF
	for wheel in f.wheels:
		if wheel["nose"]:
			continue
		var st := point_state(f, f.pos, f.vel, f.basis, f.omega, wheel["pos"])
		var up: Vector3 = f.physics.up_at(st["pos"])
		sink = maxf(sink, -(st["vel"] as Vector3).dot(up))
	return sink


## 硬い点が、接地面以下にあるか(墜落)。触れた点の名前(`HARD_POINT_NAMES`)を返す。触れていなければ ""。
## `f.relaxed_tail` なら、尾部の点を高く(`TAIL_Z_RELAXED`)して、尻もちを緩める。
static func hard_point_hit(f) -> String:
	if height_above_surface(f) > NEAR_GROUND:
		return ""
	for i in f.hard_points.size():
		var pt: Vector3 = f.hard_points[i]
		if i == 2 and f.relaxed_tail:
			pt.z = minf(pt.z, TAIL_Z_RELAXED)          # 尾部の点を高くするだけ(元から高い点は、下げない)
		var st := point_state(f, f.pos, f.vel, f.basis, f.omega, pt)
		var wp: Vector3 = st["pos"]
		if f.physics.altitude_at(wp) <= float(surface_at(f, wp)["height"]):
			return HARD_POINT_NAMES[i]
	return ""
