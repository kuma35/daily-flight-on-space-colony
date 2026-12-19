extends RefCounted
## JP: 自動着陸(`f16_autoland.gd`)の試験用のシミュレーション(`autoland_check.gd`・`autoland_matrix_check.gd` が使う)。
## 合成した平らな陸に空港を置き、進入の接地点の手前 along・横 lateral・高さのずれ alt_off・速さ speed・スロットル・向きのずれ heading_off の位置から、自動着陸に任せる。
## `class_name` は付けない(`--script` の検査で認識されないため)。

const Flight = preload("res://scripts/f16_flight.gd")
const FCS = preload("res://scripts/f16_fcs.gd")
const Autoland = preload("res://scripts/f16_autoland.gd")
const AirportScript = preload("res://scripts/airport.gd")
const FieldScript = preload("res://scripts/terrain_field.gd")
const SetScript = preload("res://scripts/terrain_set.gd")
const DT := 1.0 / 60.0

var physics
var _shared_fcs
var _ts
var _ap = null
var spec := {}                     # 機種の諸元(空 = F-16)


## real = true なら、user://terrain の実データ(浜松・倉敷・奥多摩。空港は浜松)を使う。合成の陸でなく、実際の地形・河(窓)の上を飛ぶ。
func _init(p_physics, real := false, p_spec := {}) -> void:
	physics = p_physics
	spec = p_spec
	_shared_fcs = FCS.new()
	_shared_fcs.apply_spec(spec)
	if real:
		_ts = SetScript.new()
		_ts.load_base("user://terrain")
		return
	var n := 60 * 12
	var h := PackedFloat32Array()
	h.resize(n)
	var fl := PackedByteArray()
	fl.resize(n)
	var f = FieldScript.new()
	f.set_arrays(2, 60, 12, h, fl)
	_ap = AirportScript.new()
	_ap.sector = 2
	_ap.angle_deg = 120.0
	_ap.axial_m = 6000.0
	f.airport = _ap
	_ts = SetScript.new()
	_ts.add_field(f)


## この機種の進入速度(m/s)。行列の速さ(F-16 の 80 m/s を基準に書いてある)を、この比で掛けて使う。
func speed_scale() -> float:
	var f = Flight.new(physics, spec)
	return Autoland.approach_speed(f, spec.is_empty()) / Autoland.APPROACH_SPEED


func approach(name: String) -> Dictionary:
	for a in (_ts.ils_approaches() if _ap == null else _ap.ils_approaches()):
		if a["name"] == name:
			return a
	return {}


func heading_of(fl) -> float:
	var up: Vector3 = physics.up_at(fl.pos)
	var right: Vector3 = Vector3(1, 0, 0).cross(up).normalized()
	var fwd: Vector3 = fl.to_world(Vector3.RIGHT, fl.basis)
	return fposmod(rad_to_deg(atan2(fwd.dot(right), fwd.dot(Vector3(1, 0, 0)))), 360.0)


## 1 件を実行する。戻り値: {"touched", "done", "crashed", "reason", "td_along", "td_sink", "lateral"(停止位置の中心線からのずれ)、"max_lat", "t", "al_phase",
## "along_end"(終了時の接地点からの距離。奥が負)、"min_speed", "max_alpha"}。verbose = true なら、2 秒ごとの状態を出す。
func run(name: String, along: float, lateral: float, alt_off: float, speed := 82.0, throttle := 0.25, heading_off := 0.0, verbose := false, bank0 := 0.0, pitch0 := 5.0) -> Dictionary:
	var ap: Dictionary = approach(name)
	var d: Vector2 = ap["dir"]
	var dx: float = -along * d.x + lateral * (-d.y)
	var dy: float = -along * d.y + lateral * d.x
	var angle: float = float(ap["td_angle"]) + rad_to_deg(dy / 3000.0)
	var axial: float = float(ap["td_axial"]) + dx
	var alt: float = along * tan(deg_to_rad(3.0)) + alt_off
	var fl = Flight.new(physics, spec)
	fl.terrain = _ts
	fl.gear_down = true
	fl.flap_pos = fl.FLAP_MAX_DEG
	fl.pos = physics.surface_position(angle, axial, alt)
	var up: Vector3 = physics.up_at(fl.pos)
	var dirv := Vector3(d.x, 0.0, 0.0) if d.x != 0.0 else (physics.spinward_at(fl.pos) as Vector3).normalized() * d.y
	dirv = dirv.rotated(up, deg_to_rad(-heading_off))
	var right: Vector3 = dirv.cross(up).normalized()
	var g := deg_to_rad(-3.0)
	fl.vel = (dirv * cos(g) + up * sin(g)) * speed
	fl.basis = Basis(right, deg_to_rad(pitch0)) * Basis(right, up, -dirv)
	if bank0 != 0.0:
		fl.basis = Basis(fl.to_world(Vector3.RIGHT, fl.basis), deg_to_rad(bank0)) * fl.basis       # 右翼下げが正
	fl.throttle = throttle
	fl.thrust = fl.thrust_target(fl.pos)
	_shared_fcs.reset()
	_shared_fcs.prepare(fl)
	var fcs = FCS.new()
	fcs.apply_spec(spec)
	fcs.share_tables_from(_shared_fcs)
	fcs.reset()
	var al = Autoland.new()
	al.reset(throttle, fl, fcs.direct, Autoland.approach_speed(fl, spec.is_empty()))
	var course: float = ap["heading"]
	var out := {"touched": false, "done": false, "crashed": false, "reason": "", "td_along": 1.0e9, "td_sink": 0.0, "lateral": 0.0, "max_lat": 0.0, "t": 0.0,
		"al_phase": "", "along_end": 0.0, "min_speed": 1.0e9, "max_alpha": -90.0}
	var t := 0.0
	var next_log := 0.0
	for k in 60 * 300:
		var dev: Dictionary = AirportScript.ils_deviation(ap, physics.angle_deg_at(fl.pos), fl.pos.x, physics.altitude_at(fl.pos))
		var data: Dictionary = fl.flight_data()
		var heading := heading_of(fl)
		var vs: float = fl.vel.dot(physics.up_at(fl.pos))
		var done: bool = al.update(dev, course, heading, float(data["roll_deg"]), vs, fl.vel.length(), float(data["altitude"]), fl.wow, float(data["felt_g"]), DT, float(data["pitch_deg"]), fl.omega)
		fl.throttle = al.throttle
		fl.brake = al.brake
		fl.airbrake = al.airbrake
		al.align_attitude(fl, physics.up_at(fl.pos), Vector3(d.x, 0.0, 0.0) if d.x != 0.0 else (physics.spinward_at(fl.pos) as Vector3).normalized() * d.y, float(data["altitude"]), DT)
		fcs.update(fl, al.stick_pitch, al.stick_roll, al.pedal, DT)
		fl.step(DT)
		t += DT
		if not fl.wow:
			out["min_speed"] = minf(out["min_speed"], fl.vel.length())
		out["max_alpha"] = maxf(out["max_alpha"], float(data["alpha"]))
		if verbose and t >= next_log:
			next_log += 0.5 if al.phase == "ROLLOUT" else 2.0
			print("    t=%5.1f along=%6.0f lat=%5.0f agl=%5.1f v=%5.1f felt=%.2f alpha=%5.1f pitch=%5.1f bank=%5.1f hdg=%5.1f vs=%5.1f thr=%.2f brk=%.2f pedal=%5.2f stk=%5.2f %s" % [t, float(dev["along"]), float(dev["lateral"]), float(data["altitude"]), fl.vel.length(), float(data["felt_g"]), float(data["alpha"]), float(data["pitch_deg"]), float(data["roll_deg"]), heading, vs, al.throttle, al.brake, al.pedal, al.stick_pitch, al.phase])
		if fl.wow and not out["touched"]:
			out["touched"] = true
			out["td_along"] = float(dev["along"])
			out["td_sink"] = fl.touchdown_sink
		if out["touched"]:
			out["max_lat"] = maxf(out["max_lat"], absf(float(dev["lateral"])))
		out["done"] = done
		if fl.crashed or done:
			break
	var dev_end: Dictionary = AirportScript.ils_deviation(ap, physics.angle_deg_at(fl.pos), fl.pos.x, 0.0)
	out["crashed"] = fl.crashed
	out["reason"] = fl.crash_reason
	out["lateral"] = float(dev_end["lateral"])
	out["along_end"] = float(dev_end["along"])
	out["t"] = t
	out["al_phase"] = al.phase
	return out


## 成功か(墜落せず・接地して止まる・接地点が目標の手前 300 m〜奥 900 m・沈下 3 m/s 未満・中心線から 12 m 以内・滑走路の内)。
static func success(r: Dictionary) -> bool:
	return not r["crashed"] and r["touched"] and r["done"] and r["td_along"] > -900.0 and r["td_along"] < 300.0 and r["td_sink"] < 3.0 and absf(r["lateral"]) < 12.0 and r["along_end"] > -2900.0
