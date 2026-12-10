extends RefCounted
## Replay camera track: keyframes (time, rig kind, distance, blend) + auto generation + JSON.
##
## JP: カメラ・トラック(SPECS/replay.md R3)。リプレイの時刻ごとの「どのカメラワークか」の記録。
## キー = {t(先頭からの秒), kind(replay_camera.gd の種類), dist(距離の倍率), blend(前のキーから、なめらかに移る秒。0 = カット)}。
## 飛行の記録とは別のデータ(`<リプレイ>.dfrp.cam` の JSON)。1 つの飛行に、いくつでも作れる。

const Cam = preload("res://scripts/replay_camera.gd")
const Recorder = preload("res://scripts/replay_recorder.gd")

const FORMAT := 1
const DEFAULT_BLEND := 1.0
## キーの `speed`(演出の速さ。スロー・早送り)は、2026-12-10 に機能ごと削除した(user 指示。使わなかったため)。
## 古いトラックとの互換のため、項目は残す(読み書きする。再生・書き出しには効かない。常に 1)。復活: SPECS/removed-features.md
const FX_MIN := 0.1
const FX_MAX := 4.0
const COALESCE_S := 0.25         # これより近いキーは、置き換える
const MIN_SHOT_S := 3.0          # 自動: 1 カットの最短
const MAX_SHOT_S := 9.0          # 自動: 事件が無いときの、1 カットの最長(次の種類へ)
const STEP_S := 0.5              # 自動: 記録を調べる間隔
const ROLL_RATE := 2.0           # 自動: この角速度(rad/s)以上のロールで Orbit
const CYCLE := [Cam.CHASE, Cam.OVAL, Cam.BROAD, Cam.LEAD, Cam.FLYBY]

var keys: Array = []             # [{t, kind, dist, blend}] を t の昇順
## 見回し(マウス・キーで首を振る / 機体のまわりを回る向き。2026-12-10 user 指示)。[[t(先頭からの秒), yaw(度。+ = 左), pitch(度。+ = 上)]] を t の昇順。
## キーとは別の系列。カメラの種類ごとに、その場の首振り(Cockpit・Chase・Broad…)か、機体のまわりを回る向き(Free)として使う。書き出しにも効く。
var looks: Array = []
## 固定カメラ(FIXED)の置き場所。[[x, y, z]](地面の座標。2026-12-10 user 指示)。キーの `spot` が、この番号。
var spots: Array = []
const SPOT_MAX := 64
const LOOK_STEP := 0.1           # 記録する最短の間隔(秒)
const LOOK_AHEAD := 0.5          # 記録するとき、先の何秒ぶんを上書きするか
const LOOK_EASE_S := 0.4         # 見回しを終えるとき、正面へ戻す秒
const LOOK_MAX := 100000
var comment := ""                # 1 行のコメント(どういう場面のトラックか。user 指示 2026-12-07)
## 書き出し(R6)の区間。先頭からの秒。< 0 = 未指定(イン = 先頭、アウト = 末尾)。キーとは別に、トラックと一緒に保存する。
var in_t := -1.0
var out_t := -1.0
## 再生の時刻のずらし(秒。記録した時刻に足す。T で次の時間帯へ送る。2026-12-09 user 指示)。0 = 記録のとおり。書き出しにも効く。
var clock_offset := 0.0


func is_empty() -> bool:
	return keys.is_empty()


func clear() -> void:
	keys.clear()
	looks.clear()
	spots.clear()
	comment = ""
	in_t = -1.0
	out_t = -1.0
	clock_offset = 0.0


## 時刻のずらしに、秒 delta を足す(1 日の中に収める)。
func shift_clock(delta: float) -> void:
	clock_offset = fposmod(clock_offset + delta, 86400.0)


## 書き出す区間 [from, to](duration = 記録の長さ。未指定のイン = 0、アウト = duration)。to <= from なら空(from == to)。
func export_range(duration: float) -> Vector2:
	var a := clampf(in_t if in_t >= 0.0 else 0.0, 0.0, duration)
	var b := clampf(out_t if out_t >= 0.0 else duration, 0.0, duration)
	return Vector2(a, maxf(a, b))


## t にキーを置く。近いキー(COALESCE_S 以内)は、置き換える(置き換えたキーは、R 由来の印(auto)が外れ、手動になる)。
func set_key(t: float, kind: int, dist: float, blend := DEFAULT_BLEND, speed := 1.0, spot := 0) -> void:
	keys = keys.filter(func(k): return absf(float(k["t"]) - t) >= COALESCE_S)
	var key := {"t": t, "kind": kind, "dist": dist, "blend": blend, "speed": speed}
	if kind == Cam.FIXED:
		key["spot"] = spot                                  # 固定カメラのキーだけ、置き場所の番号を持つ
	keys.append(key)
	keys.sort_custom(func(a, b): return float(a["t"]) < float(b["t"]))


## ズームの変更。近く(COALESCE_S 以内)に、同じ種類のキーがあれば、その dist だけ変える(ブレンドは保つ)。無ければ、短いブレンドのキーを置く。
func set_zoom(t: float, kind: int, dist: float) -> void:
	for k in keys:
		if absf(float(k["t"]) - t) < COALESCE_S and int(k["kind"]) == kind:
			k["dist"] = dist
			return
	var ev := evaluate(t)
	set_key(t, kind, dist, 0.4, float(ev["speed"]), int(ev["spot"]))
	_keep_auto(t, ev, kind)


## ズームの調整で足したキー(t)は、調整の前のカットが R 由来で同じ種類なら、R 由来のままにする(カメラを選び直したのではないので、手動にしない)。
func _keep_auto(t: float, before: Dictionary, kind: int) -> void:
	if bool(before["auto"]) and int(before["kind"]) == kind:
		for k in keys:
			if absf(float(k["t"]) - t) < 0.0001:
				k["auto"] = true


## t より後のキーを取り除いて返す(Delete。後ろのカット割りを消す)。見回しも、t より後を消す。
func take_after(t: float) -> Array:
	var after := keys.filter(func(k): return float(k["t"]) > t)
	keys = keys.filter(func(k): return float(k["t"]) <= t)
	looks = looks.filter(func(l): return float(l[0]) <= t)
	if not looks.is_empty() and (float(looks[looks.size() - 1][1]) != 0.0 or float(looks[looks.size() - 1][2]) != 0.0):
		looks.append([t + LOOK_EASE_S, 0.0, 0.0])      # 向いたまま、末尾まで保たない(正面へ戻す)
	return after


## 固定カメラの置き場所を足して、その番号を返す(同じ場所(1 m 以内)があれば、それ)。満杯なら -1。
func add_spot(p: Vector3) -> int:
	for i in spots.size():
		if (Vector3(float(spots[i][0]), float(spots[i][1]), float(spots[i][2])) - p).length() < 1.0:
			return i
	if spots.size() >= SPOT_MAX:
		return -1
	spots.append([snappedf(p.x, 0.01), snappedf(p.y, 0.01), snappedf(p.z, 0.01)])
	return spots.size() - 1


## 固定点 i の位置(番号が無ければ、原点)。
func spot_pos(i: int) -> Vector3:
	if i < 0 or i >= spots.size():
		return Vector3.ZERO
	return Vector3(float(spots[i][0]), float(spots[i][1]), float(spots[i][2]))


## 見回しの向きを t に記録する。t の少し手前から先 LOOK_AHEAD 秒の、前の記録を消して置く(上書きして記録する)。
func set_look(t: float, yaw: float, pitch: float) -> void:
	looks = looks.filter(func(l): return float(l[0]) < t - LOOK_STEP * 0.5 or float(l[0]) > t + LOOK_AHEAD)
	looks.append([t, wrapf(yaw, -180.0, 180.0), clampf(pitch, -90.0, 90.0)])
	looks.sort_custom(func(a, b): return float(a[0]) < float(b[0]))
	if looks.size() > LOOK_MAX:
		looks = looks.slice(looks.size() - LOOK_MAX)


## 見回しを終える: t で、いまの向きを置き、LOOK_EASE_S 秒かけて正面(0, 0)へ戻す。先の記録は消す(上書き)。
func end_look(t: float, yaw: float, pitch: float) -> void:
	looks = looks.filter(func(l): return float(l[0]) < t - LOOK_STEP * 0.5 or float(l[0]) > t + LOOK_EASE_S + LOOK_AHEAD)
	looks.append([t, wrapf(yaw, -180.0, 180.0), clampf(pitch, -90.0, 90.0)])
	looks.append([t + LOOK_EASE_S, 0.0, 0.0])
	looks.sort_custom(func(a, b): return float(a[0]) < float(b[0]))


## 時刻 t の見回し(yaw, pitch。度)。最初の記録より前は 0、最後の記録より後は最後の値。間は、線形に補間する(yaw は短い方の向きへ)。
func look_at(t: float) -> Vector2:
	var n := looks.size()
	if n == 0 or t < float(looks[0][0]):
		return Vector2.ZERO
	var lo := 0
	var hi := n - 1                                  # 二分探索: t 以下の最後の記録(毎フレーム呼ぶので、長い記録でも軽く)
	while lo < hi:
		var mid := (lo + hi + 1) / 2
		if float(looks[mid][0]) <= t:
			lo = mid
		else:
			hi = mid - 1
	var i := lo
	var a: Array = looks[i]
	if i >= n - 1:
		return Vector2(float(a[1]), float(a[2]))
	var b: Array = looks[i + 1]
	var f := clampf((t - float(a[0])) / maxf(float(b[0]) - float(a[0]), 1e-6), 0.0, 1.0)
	return Vector2(rad_to_deg(lerp_angle(deg_to_rad(float(a[1])), deg_to_rad(float(b[1])), f)), lerpf(float(a[2]), float(b[2]), f))


## R 由来(auto)のキーの数。
func auto_count() -> int:
	var n := 0
	for k in keys:
		if bool(k.get("auto", false)):
			n += 1
	return n


## キー i が、R 由来のキーの何番目か(1 始まり)。R 由来でなければ 0。
func auto_ordinal(i: int) -> int:
	if i < 0 or i >= keys.size() or not bool(keys[i].get("auto", false)):
		return 0
	var n := 0
	for j in i + 1:
		if bool(keys[j].get("auto", false)):
			n += 1
	return n


## 時刻 t のカメラ: {kind, dist, from_kind, from_dist, mix, speed, index, auto}。mix < 1 の間は、from から kind へ移っている最中。
## index = いまのキーの番号(キーが無ければ -1)、auto = そのキーが R 由来か(表示用)。
func evaluate(t: float) -> Dictionary:
	if keys.is_empty():
		return {"kind": Cam.CHASE, "dist": 1.0, "from_kind": Cam.CHASE, "from_dist": 1.0, "mix": 1.0, "speed": 1.0, "index": -1, "auto": false, "spot": 0, "from_spot": 0}
	var i := 0
	for n in keys.size():
		if float(keys[n]["t"]) <= t:
			i = n
	var cur: Dictionary = keys[i]
	var out := {"kind": int(cur["kind"]), "dist": float(cur["dist"]), "from_kind": int(cur["kind"]), "from_dist": float(cur["dist"]), "mix": 1.0, "speed": float(cur.get("speed", 1.0)), "index": i, "auto": bool(cur.get("auto", false)), "spot": int(cur.get("spot", 0)), "from_spot": int(cur.get("spot", 0))}
	var blend := float(cur["blend"])
	if i > 0 and blend > 0.0 and t - float(cur["t"]) < blend:
		var prev: Dictionary = keys[i - 1]
		out["from_kind"] = int(prev["kind"])
		out["from_dist"] = float(prev["dist"])
		out["from_spot"] = int(prev.get("spot", 0))
		out["mix"] = clampf((t - float(cur["t"])) / blend, 0.0, 1.0)
		out["speed"] = lerpf(float(prev.get("speed", 1.0)), float(cur.get("speed", 1.0)), float(out["mix"]))
	return out


# --- 自動生成 -------------------------------------------------------------------

## 記録(player)から、カメラ・トラックのキーを作る。規則:
##   墜落の 3 秒前から後 3 秒 = Fly-by / 接地(着陸)の 2 秒前から 3 秒間 = Fly-by / 離陸 = Broad(4 秒)/ 強いロール(ROLL_RATE 以上)の間 = Orbit。
##   それ以外は、CYCLE の順に、MAX_SHOT_S ごとに替える。どのカットも、MIN_SHOT_S 以上(事件は、最短の間は待つ)。
## 戻り値 = キーの配列(set_key 済みの形)。
static func generate(player) -> Array:
	var out: Array = []
	if player == null or player.duration <= 0.0:
		return out
	var windows := _event_windows(player)
	var cur := Cam.CHASE
	var shot_t := 0.0
	var cycle_i := 0
	out.append({"t": 0.0, "kind": cur, "dist": 1.0, "blend": 0.0, "auto": true})
	var t := STEP_S
	while t < player.duration:
		var want := _desired(windows, t)
		var held := t - shot_t
		if want >= 0 and want != cur and held >= MIN_SHOT_S:
			cur = want
			shot_t = t
			out.append({"t": t, "kind": cur, "dist": 1.0, "blend": 0.0 if cur == Cam.FLYBY else DEFAULT_BLEND, "auto": true})
		elif want < 0 and held >= MAX_SHOT_S:
			cycle_i = (cycle_i + 1) % CYCLE.size()
			if CYCLE[cycle_i] == cur:
				cycle_i = (cycle_i + 1) % CYCLE.size()
			cur = CYCLE[cycle_i]
			shot_t = t
			out.append({"t": t, "kind": cur, "dist": 1.0, "blend": 0.0 if cur == Cam.FLYBY else DEFAULT_BLEND, "auto": true})
		t += STEP_S
	return out


## 記録から、事件の窓 [{a, b, kind, prio}] を作る。
static func _event_windows(player) -> Array:
	var w: Array = []
	var S := Recorder.STRIDE
	var n: int = player.count
	var prev_flags := 0
	var roll_start := -1.0
	for i in n:
		var t: float = player.frames[i * S + Recorder.F_T] - player.frames[Recorder.F_T]
		var flags := int(player.frames[i * S + Recorder.F_FLAGS])
		var cut := (flags & Recorder.FLAG_CUT) != 0
		if i > 0 and not cut:
			if (flags & Recorder.FLAG_CRASHED) != 0 and (prev_flags & Recorder.FLAG_CRASHED) == 0:
				w.append({"a": maxf(t - 3.0, 0.0), "b": t + 3.0, "kind": Cam.FLYBY, "prio": 3})
			if (flags & Recorder.FLAG_WOW) != 0 and (prev_flags & Recorder.FLAG_WOW) == 0 and (flags & Recorder.FLAG_CRASHED) == 0:
				w.append({"a": maxf(t - 2.0, 0.0), "b": t + 3.0, "kind": Cam.FLYBY, "prio": 2})
			if (flags & Recorder.FLAG_WOW) == 0 and (prev_flags & Recorder.FLAG_WOW) != 0:
				w.append({"a": t, "b": t + 4.0, "kind": Cam.BROAD, "prio": 1})
		var p := absf(player.frames[i * S + Recorder.F_OMEGA])         # ロール角速度(機体軸の p)
		if p >= ROLL_RATE and (flags & Recorder.FLAG_CRASHED) == 0:
			if roll_start < 0.0:
				roll_start = t
		elif roll_start >= 0.0:
			if t - roll_start >= 0.4:
				w.append({"a": roll_start, "b": t, "kind": Cam.ORBIT, "prio": 0})
			roll_start = -1.0
		prev_flags = flags
	if roll_start >= 0.0:
		w.append({"a": roll_start, "b": player.duration, "kind": Cam.ORBIT, "prio": 0})
	return w


## t にかかる窓のうち、優先度が最も高いものの種類(無ければ -1)。
static func _desired(windows: Array, t: float) -> int:
	var best := -1
	var best_prio := -1
	for x in windows:
		if t >= float(x["a"]) and t <= float(x["b"]) and int(x["prio"]) > best_prio:
			best = int(x["kind"])
			best_prio = int(x["prio"])
	return best


# --- 保存・読み込み -------------------------------------------------------------

func to_json() -> String:
	var d := {"format": FORMAT, "keys": keys}
	if comment != "":
		d["comment"] = comment
	if not spots.is_empty():
		d["spots"] = spots
	if not looks.is_empty():
		d["looks"] = looks.map(func(l): return [snappedf(float(l[0]), 0.001), snappedf(float(l[1]), 0.1), snappedf(float(l[2]), 0.1)])
	if in_t >= 0.0:
		d["in"] = in_t
	if out_t >= 0.0:
		d["out"] = out_t
	if absf(clock_offset) > 0.5:
		d["clock_offset"] = clock_offset
	return JSON.stringify(d)


## JSON の文字から、キーを読む。形が壊れたキーは捨てる(落ちない)。戻り値 = 読めたキー数(-1 = JSON として読めない)。
func from_json(text: String) -> int:
	var parser := JSON.new()
	if parser.parse(text) != OK:                  # 壊れた文字でも、エンジンのエラーを出さない
		return -1
	var data = parser.data
	if not (data is Dictionary) or int(data.get("format", 0)) != FORMAT or not (data.get("keys") is Array):
		return -1
	var c = data.get("comment", "")
	comment = _one_line(str(c)) if c is String else ""
	in_t = _time_or_unset(data.get("in"))
	out_t = _time_or_unset(data.get("out"))
	var co = data.get("clock_offset")
	clock_offset = fposmod(float(co), 86400.0) if ((co is float or co is int) and not is_nan(float(co)) and not is_inf(float(co))) else 0.0
	looks = _looks_from(data.get("looks"))
	spots = _spots_from(data.get("spots"))
	var ok: Array = []
	for k in data["keys"]:
		if not (k is Dictionary) or not (k.has("t") and k.has("kind")):
			continue
		var t = k["t"]
		var kind = k["kind"]
		if not (t is float or t is int) or not (kind is float or kind is int):
			continue
		var ti := float(t)
		var ki := int(kind)
		if is_nan(ti) or is_inf(ti) or ti < 0.0 or ki < 0 or ki >= Cam.COUNT or ki == 11:        # 11 は空き番号(削除した遠景カメラ。開発中のファイルに残っていれば捨てる)
			continue
		var sv = k.get("spot", 0)
		var spot := int(sv) if (sv is float or sv is int) else 0
		if ki == Cam.FIXED and (spot < 0 or spot >= spots.size()):
			continue                                                # 置き場所が無い固定カメラのキーは捨てる
		var d = k.get("dist", 1.0)
		var b = k.get("blend", DEFAULT_BLEND)
		var sp = k.get("speed", 1.0)
		ok.append({"t": ti, "kind": ki, "dist": clampf(float(d) if (d is float or d is int) else 1.0, 0.2, 6.0),
			"blend": clampf(float(b) if (b is float or b is int) else DEFAULT_BLEND, 0.0, 10.0),
			"speed": clampf(float(sp) if (sp is float or sp is int) else 1.0, FX_MIN, FX_MAX)})
		if ki == Cam.FIXED:
			ok[ok.size() - 1]["spot"] = spot
		var au = k.get("auto")
		if au is bool and au:
			ok[ok.size() - 1]["auto"] = true                       # R 由来の印(無ければ手動)
	ok.sort_custom(func(a, b): return float(a["t"]) < float(b["t"]))
	keys = ok
	return ok.size()


## JSON の固定点(`[[x, y, z], …]`)を読む。形が壊れた項目は、番号がずれないよう原点に置き換える(壊れるのは、ファイルを手で触ったときだけ)。
static func _spots_from(v) -> Array:
	var out: Array = []
	if not (v is Array):
		return out
	for s in v:
		if not (s is Array) or s.size() < 3:
			out.append([0.0, 0.0, 0.0])                                 # 番号を保つため、壊れた項目は原点に置き換える
			continue
		var ok := true
		for x in s.slice(0, 3):
			if not ((x is float or x is int) and not is_nan(float(x)) and not is_inf(float(x))):
				ok = false
		out.append([float(s[0]), float(s[1]), float(s[2])] if ok else [0.0, 0.0, 0.0])
		if out.size() >= SPOT_MAX:
			break
	return out


## JSON の見回し(`[[t, yaw, pitch], …]`)を読む。形が壊れた項目は捨てる。
static func _looks_from(v) -> Array:
	var out: Array = []
	if not (v is Array):
		return out
	for l in v:
		if not (l is Array) or l.size() < 3:
			continue
		var ok := true
		for x in l.slice(0, 3):
			if not ((x is float or x is int) and not is_nan(float(x)) and not is_inf(float(x))):
				ok = false
		if not ok or float(l[0]) < 0.0:
			continue
		out.append([float(l[0]), wrapf(float(l[1]), -180.0, 180.0), clampf(float(l[2]), -90.0, 90.0)])
		if out.size() >= LOOK_MAX:
			break
	out.sort_custom(func(a, b): return float(a[0]) < float(b[0]))
	return out


## 区間の秒(数で、有限で、0 以上)。それ以外は未指定(-1)。
static func _time_or_unset(v) -> float:
	if (v is float or v is int) and not is_nan(float(v)) and not is_inf(float(v)) and float(v) >= 0.0:
		return float(v)
	return -1.0


## 1 行のコメントにする(改行は空白に。前後の空白は除く)。
static func _one_line(text: String) -> String:
	return text.replace("\r", " ").replace("\n", " ").strip_edges()


## ファイルへ(一時ファイル → 改名)。成功なら OK。
func save(path: String) -> int:
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(to_json())
	f.close()
	return DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(path))


## ファイルから。無い・壊れているときは、空のまま false。
func load_file(path: String) -> bool:
	if not FileAccess.file_exists(path):
		return false
	return from_json(FileAccess.get_file_as_string(path)) >= 0
