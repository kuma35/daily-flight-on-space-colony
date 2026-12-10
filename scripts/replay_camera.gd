extends RefCounted
## Replay camera rigs.
##
## JP: リプレイのカメラワーク(SPECS/replay.md R3)。自機を基準にした「リグ」で、機体の位置・姿勢と
## 再生の時刻から、カメラの位置・向きを決める純粋な計算(シーク・巻き戻しでも同じ結果になる)。
##   0 Cockpit … 一人称(機体の位置・姿勢そのまま)
##   1 Chase   … 後ろ・少し上(ずらしは、場面の CHASE_UP / CHASE_BACK)
##   2 Broad   … 真横(右)で並走
##   3 Lead    … 斜め前から振り返る
##   4 Oval    … 周囲を楕円に周回(後ろ → 右 → 前 → 左。周期 OVAL_PERIOD)
##   5 Orbit   … 機首の軸のまわりを回りながら追う(バレルロール追尾。周期 ORBIT_PERIOD)
##   6 Fly-by  … 経路の先に静止して、機体が通り過ぎるのを首を振って追う(FLYBY_SHOT_S ごとに置き直す)
## 12 From target … 自機と標的を結ぶ線の、標的の向こう側(Chase と同じ距離)から自機を見る(9 キー)。13 To target … 自機から標的を見る(0 キー)。標的 = 再生中に選んでいる標的(無ければ自機に最も近い標的。無ければ、前者は Chase、後者は Cockpit と同じ)。
## 距離は、dist(倍率。ホイール)× 機体の大きさの比 × 各リグの基準(m。全長 15 m の F-16 の値)。

## 場所の「上」を返すもの(ColonyPhysics。`up_at(pos)`)。使う側(場面・検査)が、先に入れる。
## (自動で読み込まれるノードを、このファイルが名前で呼ぶと、--script の検査で、読み込みが通らないため)
static var physics = null

const COCKPIT := 0
const CHASE := 1
const BROAD := 2
const LEAD := 3
const OVAL := 4
const ORBIT := 5
const FLYBY := 6
## 左斜め後ろ・右斜め後ろの Chase(2026-12-10 user 指示)。数字キーは持たない(2 を押すたびに Chase → 左 → 右 → Free。F8 は 2026-12-10 に廃止)。
## 番号は、既存のトラックの種類の番号を変えないよう、末尾に足す。
const CHASE_L := 7
const CHASE_R := 8
## 機体中心の自由カメラ(2026-12-10 user 指示)。機体のまわりを、マウスの見回し(トラックの見回し = yaw・pitch)で回る。数字キーは持たず、2 の巡回の最後(選ぶと見回しが ON になる)。
const FREE := 9
## 地面に固定した視点(2026-12-10 user 指示)。位置 = トラックの `spots` の 1 つ(キーの `spot`)。機体を見る。F8(数字キーは持たない)。
const FIXED := 10
## (円筒の外の遠景 = 種類 11 は、2026-12-10 に user 指示で削除。コロニーの外を作るときに、あらためて足す。番号 11 は空けておく)
## 標的を使うカメラ(2026-12-11 user 指示)。標的から自機を見る(9)・自機から標的を見る(0)。番号は、末尾に足した(11 は空き)。
const FROM_TARGET := 12
const TO_TARGET := 13
const COUNT := 14
## 数字キー(1〜7)で直接選べる種類の数。CHASE_L・CHASE_R は 2 のキーの繰り返しで選ぶ。9・0 は FROM_TARGET・TO_TARGET、F8 は FIXED(数字キーのチップのあと。`chip_of`)。
const KEY_COUNT := 7
const NAMES := ["Cockpit", "Chase", "Broad", "Lead", "Oval", "Orbit", "Fly-by", "Chase L", "Chase R", "Free", "Fixed", "-", "From Tgt", "To Tgt"]
## 2 のキーで巡回する種類(真後ろ → 左斜め後ろ → 右斜め後ろ → Free)。
const CHASE_GROUP := [CHASE, CHASE_L, CHASE_R, FREE]
## 左右の斜め後ろの、真後ろからの振れ角(度)。機体の上向きの軸のまわり。
const CHASE_SIDE_DEG := 35.0

## 距離の基準にした全長(m。F-16)。機体の全長 / BASE_LEN が、距離の倍率に掛かる
const BASE_LEN := 15.0
## ズームのしかた: Cockpit・Fly-by は画角(寄ると狭くなる)、それ以外は距離(寄ると近くなる)
const ZOOM_BY_FOV := [COCKPIT, FLYBY, FIXED, FROM_TARGET, TO_TARGET]
const ZOOM_DIST_MIN := 0.25
const ZOOM_DIST_MAX := 3.0
const ZOOM_FOV_MIN := 0.15
const ZOOM_FOV_MAX := 1.5

const OVAL_PERIOD := 24.0
const ORBIT_PERIOD := 8.0
## フライバイのアンカーを置き直す周期(s)と、その周期の中で機体がアンカーを通る位置(割合)
const FLYBY_SHOT_S := 6.0
const FLYBY_PASS := 0.6

const BROAD_SIDE := 30.0
const BROAD_UP := 2.0
const LEAD_FRONT := 34.0
const LEAD_UP := 5.0
const LEAD_SIDE := 6.0
const OVAL_A := 44.0           # 前後の半径
const OVAL_B := 30.0           # 左右の半径
const OVAL_UP := 6.0
const ORBIT_BACK := 22.0
const ORBIT_RADIUS := 14.0
const FLYBY_SIDE := 55.0
const FLYBY_UP := 10.0


static func zooms_by_fov(kind: int) -> bool:
	return kind in ZOOM_BY_FOV


static func zoom_limits(kind: int) -> Vector2:
	return Vector2(ZOOM_FOV_MIN, ZOOM_FOV_MAX) if zooms_by_fov(kind) else Vector2(ZOOM_DIST_MIN, ZOOM_DIST_MAX)


## 種類 kind を選ぶ数字キーの番号(1 始まり。CHASE_L・CHASE_R は 2)。
static func key_of(kind: int) -> int:
	return CHASE + 1 if CHASE_GROUP.has(kind) else kind + 1


## 2 のキーを押したときの次の種類: Chase 系なら Chase → 左 → 右 → Free → Chase、それ以外なら Chase。
static func next_chase(current: int) -> int:
	var i: int = CHASE_GROUP.find(current)
	return CHASE if i < 0 else CHASE_GROUP[(i + 1) % CHASE_GROUP.size()]


## 追尾の距離(機体の大きさに依らない固定の距離。ズームは chase_zoom を共有)を使う種類か。
static func is_chase_like(kind: int) -> bool:
	return CHASE_GROUP.has(kind)


## 2 のキーの巡回(Chase・左・右・Free)に入る種類か。
static func in_chase_group(kind: int) -> bool:
	return CHASE_GROUP.has(kind)


## 操作バーの凡例のチップの番号(0 始まり。2 のキーの種類は 1。FIXED は、数字キーのチップのあと)。
static func chip_of(kind: int) -> int:
	if kind == FIXED:
		return KEY_COUNT
	if kind == FROM_TARGET:
		return KEY_COUNT + 1
	if kind == TO_TARGET:
		return KEY_COUNT + 2
	return key_of(kind) - 1


## 数字キーの表示。
static func key_text(kind: int) -> String:
	if kind == FIXED:
		return "F8"
	if kind == FROM_TARGET:
		return "9"
	if kind == TO_TARGET:
		return "0"
	return str(key_of(kind))


static func name_of(kind: int) -> String:
	return NAMES[kind] if kind >= 0 and kind < COUNT else "?"


## 機体の水平の向き(機首を、その場の水平面へ落とした向き)。ほぼ真上・真下なら、機体の上向きを落とす。
static func heading(nose: Vector3, up: Vector3, body_up: Vector3) -> Vector3:
	var f := nose - up * nose.dot(up)
	if f.length() < 0.05:
		f = body_up - up * body_up.dot(up)
	if f.length() < 1e-6:
		f = Vector3.FORWARD
	return f.normalized()


## 向きを決める: cam_pos から target を見る。up は、画面の上(視線と平行なら、代わりを使う)。
static func look(cam_pos: Vector3, target: Vector3, up: Vector3) -> Transform3D:
	var dir := target - cam_pos
	if dir.length() < 1e-3:
		dir = Vector3.FORWARD
	var u := up
	if absf(dir.normalized().dot(u.normalized())) > 0.999:
		u = Vector3.RIGHT if absf(dir.normalized().dot(Vector3.RIGHT)) < 0.9 else Vector3.UP
	return Transform3D(Basis.looking_at(dir, u), cam_pos)


## カメラの位置・向き。pos・basis = 機体(Godot の軸: 機首 = -z、右 = x、上 = y)。t = 再生の時刻(s)。scale = 距離の倍率(dist × 機体の大きさの比)。
## player = 経路を調べる ReplayPlayer(フライバイだけが使う。null ならその場の機体の先)。chase_up・chase_back = 追尾の位置(機体の局所。m)。
## look_yaw・look_pitch(度)= 見回し。FREE だけが使う(機体のまわりを回る)。ほかの種類は、呼ぶ側が、その場の首振りとして重ねる。
## target_pos・target_vel = 標的の位置・速度(FROM_TARGET・TO_TARGET だけが使う。標的が無いときは Vector3.INF)。
static func compute(kind: int, pos: Vector3, basis: Basis, t: float, scale: float, player = null, chase_up := 3.5, chase_back := 13.0, look_yaw := 0.0, look_pitch := 0.0, fixed_pos := Vector3.ZERO, target_pos := Vector3.INF, target_vel := Vector3.ZERO) -> Transform3D:
	var up: Vector3 = physics.up_at(pos)
	var nose := -basis.z
	var f := heading(nose, up, basis.y)
	var r := f.cross(up).normalized()
	match kind:
		COCKPIT:
			return Transform3D(basis, pos)
		CHASE:
			return Transform3D(basis, pos + basis * Vector3(0.0, chase_up, chase_back) * scale)
		CHASE_L, CHASE_R:
			# 追尾の位置を、機体の上向きの軸のまわりに振る(左 = −、右 = +)。向きも同じだけ振るので、機体を見る角度は Chase と同じ
			var bb := basis * Basis(Vector3.UP, deg_to_rad(CHASE_SIDE_DEG) * (-1.0 if kind == CHASE_L else 1.0))
			return Transform3D(bb, pos + bb * Vector3(0.0, chase_up, chase_back) * scale)
		FREE:
			# 通常の追尾と同じ式(f16_scene.gd の _update_view): 見回しの向きに合わせて、機体のまわりを回る
			var lk := basis * Basis(Vector3.UP, deg_to_rad(look_yaw)) * Basis(Vector3.RIGHT, deg_to_rad(look_pitch))
			return Transform3D(lk, pos + lk * Vector3(0.0, chase_up, chase_back) * scale)
		FIXED:
			return look(fixed_pos, pos, physics.up_at(fixed_pos))
		FROM_TARGET:
			if not target_pos.is_finite():
				return Transform3D(basis, pos + basis * Vector3(0.0, chase_up, chase_back) * scale)          # 標的が無い: Chase と同じ
			# 自機と標的を結ぶ線の、標的の向こう側(標的から、自機の Chase と同じ距離 chase_back × 倍率)に置いて、自機を見る(標的の向きは使わない。後ろでは、自機が画面の外になる)。地面への持ち上げ・向きの直しは、呼ぶ側(`_rig_transform`)
			var tu: Vector3 = physics.up_at(target_pos)
			var away := target_pos - pos
			away = -basis.z if away.length() < 1e-3 else away.normalized()
			return look(target_pos + away * (chase_back * scale), pos, tu)
		TO_TARGET:
			if not target_pos.is_finite():
				return Transform3D(basis, pos)                                                              # 標的が無い: Cockpit と同じ
			return look(pos, target_pos, up)
		BROAD:
			var c := pos + r * (BROAD_SIDE * scale) + up * (BROAD_UP * scale)
			return look(c, pos, up)
		LEAD:
			var c2 := pos + f * (LEAD_FRONT * scale) + up * (LEAD_UP * scale) + r * (LEAD_SIDE * scale)
			return look(c2, pos, up)
		OVAL:
			var th := TAU * t / OVAL_PERIOD
			var c3 := pos - f * (cos(th) * OVAL_A * scale) + r * (sin(th) * OVAL_B * scale) + up * (OVAL_UP * scale)
			return look(c3, pos, up)
		ORBIT:
			var ph := TAU * t / ORBIT_PERIOD
			var radial := basis.y * cos(ph) + basis.x * sin(ph)
			var c4 := pos - nose * (ORBIT_BACK * scale) + radial * (ORBIT_RADIUS * scale)
			return look(c4, pos, radial)
		FLYBY:
			var anchor := flyby_anchor(player, t, scale, pos, up, f, r)
			return look(anchor, pos, up)
	return Transform3D(basis, pos)


## フライバイのアンカー(カメラの置き場所)。周期 FLYBY_SHOT_S の区間ごとに、その区間の FLYBY_PASS の時刻に機体が通る位置の脇に置く(時刻だけで決まる。
## 区間ごとに左右を入れ替える)。player が無いときは、いまの機体の先。
static func flyby_anchor(player, t: float, scale: float, pos: Vector3, up: Vector3, f: Vector3, r: Vector3) -> Vector3:
	var seg := floorf(t / FLYBY_SHOT_S)
	var side_sign := 1.0 if int(seg) % 2 == 0 else -1.0
	if player == null:
		return pos + f * (60.0 * scale) + r * (FLYBY_SIDE * scale * side_sign) + up * (FLYBY_UP * scale)
	var t_pass: float = (seg + FLYBY_PASS) * FLYBY_SHOT_S
	var base: float = player.segment_start(t)              # 不連続(墜落 → 再スタート)をまたぐと、通過点が km 単位で離れる。連続した区間の中で決める
	if player.segment_start(t_pass) != base:
		t_pass = maxf(seg * FLYBY_SHOT_S, base)
	var fr: PackedFloat64Array = player.sample_at(t_pass)
	var R = preload("res://scripts/replay_recorder.gd")
	var p := Vector3(fr[R.F_POS], fr[R.F_POS + 1], fr[R.F_POS + 2])
	var v := Vector3(fr[R.F_VEL], fr[R.F_VEL + 1], fr[R.F_VEL + 2])
	var u: Vector3 = physics.up_at(p)
	var fw := heading(v if v.length() > 1.0 else Vector3.FORWARD, u, u)
	var rr := fw.cross(u).normalized()
	return p + rr * (FLYBY_SIDE * scale * side_sign) + u * (FLYBY_UP * scale)


## from → to の切り替えを、なめらかに混ぜず、カットにするか。**一人称(Cockpit)が片方にあるとき**は、カットにする。
## JP: 一人称のカメラは機体の中(操縦席)にあり、位置を直線で混ぜると、機体の外観モデルの内部を通って、内側が写る(user の報告 2026-12-08)。
static func cuts_instead_of_blending(from_kind: int, to_kind: int) -> bool:
	if from_kind == FIXED or to_kind == FIXED or from_kind == FROM_TARGET or to_kind == FROM_TARGET:
		return true                                      # 固定点(地面)・標的との切り替えは、数 km 離れうるので、混ぜずにカット
	return at_own_eye(from_kind) or at_own_eye(to_kind)


## 自機の位置(操縦席)にカメラがある種類か(自機の外観を隠す。位置を混ぜると、機体の中が写る)。
static func at_own_eye(kind: int) -> bool:
	return kind == COCKPIT or kind == TO_TARGET


## 2 つの位置・向きの間(0〜1。なめらかに)。
static func blend(a: Transform3D, b: Transform3D, w: float) -> Transform3D:
	var s := smoothstep(0.0, 1.0, clampf(w, 0.0, 1.0))
	var q := a.basis.get_rotation_quaternion().slerp(b.basis.get_rotation_quaternion(), s)
	return Transform3D(Basis(q), a.origin.lerp(b.origin, s))
