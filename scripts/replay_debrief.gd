extends RefCounted
## Replay debrief: flight path seen from the rotating floor and from the inertial frame, as ribbons.
##
## JP: リプレイの帯(旧称デブリーフィング。SPECS/replay.md の「帯」)。記録した自機の経路を、
## - 地面から見た経路(回転座標系。記録の位置そのまま)と、
## - 慣性系(コロニーの外)から見た経路(コロニーの回転を差し引いたもの)
## の 2 本の帯にする。帯の幅の向き = 各時刻の機体の翼の向き(ロールで帯がねじれる)、先頭に矢じり。
## 描画のノードに依らない(三角形の頂点と色を返す)ので、headless で検査できる。
##
## 慣性系の位置: p_in(t) = Basis(AXIS, OMEGA·t) · p_rot(t)(地面は、慣性系に対して SPIN = OMEGA·AXIS で回る)。
## いまの再生位置 t_ref のコロニーに重ねて描くので、p_draw(t) = Basis(AXIS, OMEGA·(t − t_ref)) · p_rot(t)。
## t = t_ref で、2 本は機体の位置で接する。向き(翼・上・機首)にも同じ回転を掛ける。
## 機体の局所軸(Godot): 機首 = −Z、右翼 = +X、上 = +Y(f16_flight.gd の to_world)。

const Recorder = preload("res://scripts/replay_recorder.gd")

const MS_TO_KT := 1.943844
const M_TO_FT := 3.280840


## 記録 frames の、絶対時刻(F_T)t_from〜t_to の帯の点の列。step_s 秒ごとに間引き、不連続の印(FLAG_CUT)で区切る。
## head = 先頭に足す、いまの時刻(t_to)の補間したフレーム(空なら足さない)。戻り値 = 区間ごとの配列。
## 点 = {t, pos, wing, up, nose}(回転座標系 = 地面から見たもの)。
static func ribbons(frames: PackedFloat64Array, t_from: float, t_to: float, step_s: float, head := PackedFloat64Array()) -> Array:
	var S := Recorder.STRIDE
	var n := frames.size() / S
	var out: Array = []
	var seg: Array = []
	var last_t := -INF
	for i in range(_first_at_or_after(frames, t_from), n):        # 先頭から数えない(長い記録でも、区間の分だけ)
		var o := i * S
		var t := frames[o + Recorder.F_T]
		if t > t_to:
			break
		var cut := (int(frames[o + Recorder.F_FLAGS]) & Recorder.FLAG_CUT) != 0
		if cut and not seg.is_empty():
			out.append(seg)                         # 不連続: ここで帯を切る
			seg = []
			last_t = -INF
		if t < t_from:
			continue
		if t - last_t < step_s - 1e-6 and not cut:
			continue
		seg.append(point_of(frames.slice(o, o + S)))
		last_t = t
	if head.size() == S and float(head[Recorder.F_T]) >= t_from:
		var hp := point_of(head)
		hp["t"] = t_to
		if seg.is_empty() or float(seg[seg.size() - 1]["t"]) < t_to - 1e-6:
			seg.append(hp)
		else:
			seg[seg.size() - 1] = hp
	if not seg.is_empty():
		out.append(seg)
	return out


## 帯の先頭(矢じりの根元)にする時刻: いまの機体から、経路に沿って dist m 手前。記録のフレームの間は補間する(なめらかに動く)。
## t_ref = いまの絶対時刻、cur_pos = いまの補間した位置。不連続(FLAG_CUT)・記録の先頭・max_back 秒より先へは遡らない。
## 戻り値 {"ok": 経路が dist 以上あったか, "t": その絶対時刻}。ok = false のときは、帯を描かない(機体がまだ動いていない)。
static func trail_end(frames: PackedFloat64Array, t_ref: float, cur_pos: Vector3, dist: float, max_back: float) -> Dictionary:
	var S := Recorder.STRIDE
	var n := frames.size() / S
	if n == 0 or dist <= 0.0:
		return {"ok": dist <= 0.0, "t": t_ref}
	var j := clampi(_first_at_or_after(frames, t_ref + 1e-9) - 1, 0, n - 1)        # t_ref 以前の最後のフレーム
	var prev := cur_pos
	var prev_t := t_ref
	var acc := 0.0
	while j >= 0:
		var o := j * S
		var tj := frames[o + Recorder.F_T]
		if t_ref - tj > max_back:
			break
		var pj := Vector3(frames[o + Recorder.F_POS], frames[o + Recorder.F_POS + 1], frames[o + Recorder.F_POS + 2])
		var seg := prev.distance_to(pj)
		if acc + seg >= dist and seg > 0.0:
			return {"ok": true, "t": prev_t + (tj - prev_t) * ((dist - acc) / seg)}
		acc += seg
		prev = pj
		prev_t = tj
		if (int(frames[o + Recorder.F_FLAGS]) & Recorder.FLAG_CUT) != 0:
			break                                   # 不連続の手前へは遡れない
		j -= 1
	return {"ok": false, "t": t_ref}


## 時刻 t 以上の最初のフレームの番号(二分探索。無ければフレーム数)。
static func _first_at_or_after(frames: PackedFloat64Array, t: float) -> int:
	var S := Recorder.STRIDE
	var lo := 0
	var hi := frames.size() / S
	while lo < hi:
		var mid := (lo + hi) / 2
		if frames[mid * S + Recorder.F_T] < t:
			lo = mid + 1
		else:
			hi = mid
	return lo


## 1 フレームから、帯の点。
static func point_of(fr: PackedFloat64Array) -> Dictionary:
	var b := Basis(Quaternion(fr[Recorder.F_QUAT], fr[Recorder.F_QUAT + 1], fr[Recorder.F_QUAT + 2], fr[Recorder.F_QUAT + 3]).normalized())
	return {"t": fr[Recorder.F_T], "pos": Vector3(fr[Recorder.F_POS], fr[Recorder.F_POS + 1], fr[Recorder.F_POS + 2]),
		"wing": b.x, "up": b.y, "nose": -b.z}


## 地面から見た帯を、慣性系から見た帯(いまの時刻 t_ref のコロニーに重ねる)にする。axis = 回転軸、omega = 角速度(rad/s)。
static func to_inertial(seg: Array, t_ref: float, axis: Vector3, omega: float) -> Array:
	var out: Array = []
	for p in seg:
		var r := Basis(axis, omega * (float(p["t"]) - t_ref))
		out.append({"t": p["t"], "pos": r * (p["pos"] as Vector3), "wing": r * (p["wing"] as Vector3),
			"up": r * (p["up"] as Vector3), "nose": r * (p["nose"] as Vector3)})
	return out


## 帯の三角形(平たい箱の断面: 上の面・下の面・両側の縁)と、先頭の矢じり。戻り値 {"verts", "colors"}(3 つずつで 1 枚)。
## 上の面は color、縁は少し暗く、下の面はもっと暗くして、厚みを見せる。
## arrow_thick = 矢じりの厚み(負なら帯と同じ)。2 本の矢じりが同じ場所に重なるとき、厚みを変えて面がちらつかないようにする。
## arrow = false なら、矢じりを付けない(帯の本体だけ。先頭を別のメッシュにして、毎フレーム描き直すとき)。
static func ribbon_mesh(seg: Array, width: float, thick: float, color: Color, arrow_len := 25.0, arrow_width := 2.2, arrow_thick := -1.0, arrow := true) -> Dictionary:
	var verts := PackedVector3Array()
	var colors := PackedColorArray()
	if seg.size() < 1:
		return {"verts": verts, "colors": colors}
	var c_top := color
	var c_side := color.darkened(0.25)
	var c_bot := color.darkened(0.5)
	for i in seg.size() - 1:
		var a: Dictionary = seg[i]
		var b: Dictionary = seg[i + 1]
		var ca := _corners(a, width, thick)
		var cb := _corners(b, width, thick)
		# 角の番号: 0 = 左上、1 = 右上、2 = 右下、3 = 左下
		_quad(verts, colors, ca[0], ca[1], cb[1], cb[0], c_top)       # 上の面
		_quad(verts, colors, ca[3], cb[3], cb[2], ca[2], c_bot)       # 下の面
		_quad(verts, colors, ca[1], ca[2], cb[2], cb[1], c_side)      # 右の縁
		_quad(verts, colors, ca[0], cb[0], cb[3], ca[3], c_side)      # 左の縁
	if not arrow:
		return {"verts": verts, "colors": colors}
	# 矢じり: 先頭の点に、帯より広い三角の板(同じ厚み)。機首の向きに伸びる
	var h: Dictionary = seg[seg.size() - 1]
	var pos: Vector3 = h["pos"]
	var wing: Vector3 = (h["wing"] as Vector3) * (width * arrow_width * 0.5)
	var up: Vector3 = (h["up"] as Vector3) * ((arrow_thick if arrow_thick > 0.0 else thick) * 0.5)
	var tip: Vector3 = pos + (h["nose"] as Vector3) * arrow_len
	var bl := pos - wing
	var br := pos + wing
	_tri(verts, colors, bl + up, br + up, tip + up, c_top)
	_tri(verts, colors, bl - up, tip - up, br - up, c_bot)
	_quad(verts, colors, br + up, br - up, tip - up, tip + up, c_side)
	_quad(verts, colors, bl + up, tip + up, tip - up, bl - up, c_side)
	_quad(verts, colors, bl + up, bl - up, br - up, br + up, c_side)    # 矢じりの根元の面
	return {"verts": verts, "colors": colors}


static func _corners(p: Dictionary, width: float, thick: float) -> Array:
	var c: Vector3 = p["pos"]
	var w: Vector3 = (p["wing"] as Vector3) * (width * 0.5)
	var u: Vector3 = (p["up"] as Vector3) * (thick * 0.5)
	return [c - w + u, c + w + u, c + w - u, c - w - u]


static func _tri(v: PackedVector3Array, c: PackedColorArray, a: Vector3, b: Vector3, d: Vector3, col: Color) -> void:
	v.append_array([a, b, d])
	c.append_array([col, col, col])


static func _quad(v: PackedVector3Array, c: PackedColorArray, a: Vector3, b: Vector3, d: Vector3, e: Vector3, col: Color) -> void:
	_tri(v, c, a, b, d, col)
	_tri(v, c, a, d, e, col)


## 記録全体のまとめ。physics = ColonyPhysics(高度・回転)。速度は kt、高度は ft、距離は km。
## 飛行時間・距離・最大速度・高度は、墜落していない間だけ(墜落中・残骸を除く)。
## 慣性系の速さ = 地面に対する速度 + 地面の回転の速度(SPIN × 位置)。
static func stats(frames: PackedFloat64Array, physics) -> Dictionary:
	var S := Recorder.STRIDE
	var n := frames.size() / S
	var r := {"time_s": 0.0, "max_speed_kt": 0.0, "max_inertial_kt": 0.0, "max_alt_ft": -INF, "min_alt_ft": INF,
		"dist_floor_km": 0.0, "dist_inertial_km": 0.0, "crashes": 0}
	if n == 0:
		r["max_alt_ft"] = 0.0
		r["min_alt_ft"] = 0.0
		return r
	var prev_p := Vector3.ZERO
	var prev_in := Vector3.ZERO
	var prev_t := 0.0
	var prev_crashed := false
	var axis: Vector3 = physics.AXIS
	var omega: float = physics.OMEGA
	var spin: Vector3 = physics.SPIN
	for i in n:
		var o := i * S
		var t := frames[o + Recorder.F_T]
		var p := Vector3(frames[o + Recorder.F_POS], frames[o + Recorder.F_POS + 1], frames[o + Recorder.F_POS + 2])
		var v := Vector3(frames[o + Recorder.F_VEL], frames[o + Recorder.F_VEL + 1], frames[o + Recorder.F_VEL + 2])
		var flags := int(frames[o + Recorder.F_FLAGS])
		var p_in := Basis(axis, omega * t) * p
		var crashed := (flags & Recorder.FLAG_CRASHED) != 0
		if i > 0 and (flags & Recorder.FLAG_CUT) == 0 and not crashed and not prev_crashed:      # 飛んでいる間だけ(墜落中・残骸は数えない。地面で止まった残骸も、慣性系では地面の回転の速さで動くため)
			r["time_s"] += t - prev_t
			r["dist_floor_km"] += p.distance_to(prev_p) / 1000.0
			r["dist_inertial_km"] += p_in.distance_to(prev_in) / 1000.0
		if crashed and not prev_crashed:
			r["crashes"] += 1
		if not crashed:
			r["max_speed_kt"] = maxf(r["max_speed_kt"], v.length() * MS_TO_KT)
			r["max_inertial_kt"] = maxf(r["max_inertial_kt"], (v + spin.cross(p)).length() * MS_TO_KT)
			var alt_ft: float = float(physics.altitude_at(p)) * M_TO_FT
			r["max_alt_ft"] = maxf(r["max_alt_ft"], alt_ft)
			r["min_alt_ft"] = minf(r["min_alt_ft"], alt_ft)
		prev_p = p
		prev_in = p_in
		prev_t = t
		prev_crashed = crashed
	if r["max_alt_ft"] == -INF:
		r["max_alt_ft"] = 0.0
		r["min_alt_ft"] = 0.0
	return r


## まとめの文(パネル用。数行)。
static func stats_text(s: Dictionary, mode_name := "") -> String:
	return "\n".join([
		"DEBRIEF  8 で切り替え(%s)" % mode_name if mode_name != "" else "DEBRIEF  8 で切り替え",
		"飛行 %s  墜落 %d 回" % [_clock(float(s["time_s"])), int(s["crashes"])],
		"最大速度 %d kt(地面から)/ %d kt(慣性系)" % [roundi(s["max_speed_kt"]), roundi(s["max_inertial_kt"])],
		"高度 %d〜%d ft" % [roundi(s["min_alt_ft"]), roundi(s["max_alt_ft"])],
		"距離 %.1f km(地面から)/ %.1f km(慣性系)" % [s["dist_floor_km"], s["dist_inertial_km"]],
		"水色 = 地面から見た経路  橙 = 慣性系(コロニーの外)から見た経路",
	])


static func _clock(t: float) -> String:
	var s := maxi(int(t), 0)
	return "%d:%02d" % [s / 60, s % 60]
