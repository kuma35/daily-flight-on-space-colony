class_name F16Radar
extends RefCounted
## F-16 のレーダーの簡易模擬と、レーダー画面(平面表示)の座標。描画をしない(headless で検査できる)。
##
## JP: SPECS/weapons.md の「ミサイル」。コロニーの中は狭い密閉空間で、本物のレーダーなら円筒(地面)と敵機の識別が大変だが、
## ここでは、**標的(敵機・バルーン)だけを探知する簡易模擬**にする(2026-11-12 ユーザー決定。IRST は作らない)。
## 探知するのは、機首の前方の円錐(HALF_ANGLE)・距離 RANGE の内の、生きている標的。地形・建物の陰は判定しない。
## 画面は、アーケードゲーム風の平面表示: 自機が中心、機首の向きが上。座標は、円筒を平らに展開したもの
## (軸方向の差と、周方向の弧の長さ)。高度の差は表さない。

## 探知する、機首からの半角(度)と距離(m)。
const HALF_ANGLE := 60.0
const RANGE := 10000.0
## 画面の半径が表す距離(m)。
const SCOPE_RANGE := 10000.0
## 弧の長さに使う半径の下限(m)。回転軸の近くで、周方向がつぶれないように。
const MIN_ARC_RADIUS := 500.0


## 標的の位置 tpos を、探知できるか。from・nose は機体の位置・機首の向き(単位ベクトル)。
static func detects(from: Vector3, nose: Vector3, tpos: Vector3) -> bool:
	var d := tpos - from
	var dist := d.length()
	if dist > RANGE or dist < 1.0:
		return false
	return rad_to_deg(acos(clampf(d.dot(nose) / dist, -1.0, 1.0))) <= HALF_ANGLE


## 画面での、自機から見た標的の位置(m。x = 右、y = 前)。機首の向きが上。physics は ColonyPhysics。
## JP: 軸方向の差 da と、周方向(スピンワードが正)の弧の長さ ds を、機首の向き(軸方向・周方向の成分)で回す。
## 軸方向(+X)へ飛ぶとき、右はスピンワード。機首がほぼ真上・真下(水平の成分が無い)なら、軸方向 +X を上にする。
static func map_offset(physics: Node, from: Vector3, nose: Vector3, tpos: Vector3) -> Vector2:
	var da := tpos.x - from.x
	var ddeg := wrapf(physics.angle_deg_at(tpos) - physics.angle_deg_at(from), -180.0, 180.0)
	var ds := deg_to_rad(ddeg) * maxf(physics.radius_at(from), MIN_ARC_RADIUS)
	var h := Vector2(nose.x, nose.dot(physics.spinward_at(from)))
	h = h.normalized() if h.length() > 0.05 else Vector2(1.0, 0.0)
	return Vector2(-da * h.y + ds * h.x, da * h.x + ds * h.y)


## contacts() の z に足す値: 探知する範囲(前方の円錐)の外にある標的の印(後方などを、薄く出すため)。
const OUTSIDE := 10.0


## レーダー画面に出す点の一覧。x・y は画面の位置(m。x = 右、y = 前)、z は種類。
## 種類: 0 = 標的、1 = 選んでいる標的、2 = ミサイルのシーカーが追っている標的。円錐の外(後方など)の標的は、OUTSIDE を足す。
## JP: 本物のレーダーでは映らない後方も、位置だけは描く(2026-11-12 ユーザー決定。見栄え優先の簡易模擬)。探知(円錐の内)の線は画面に残す。
## 距離 RANGE の外の標的は出さない。
static func contacts(physics: Node, from: Vector3, nose: Vector3, targets: Array, selected: int, seeker_target: int) -> PackedVector3Array:
	var out := PackedVector3Array()
	for i in targets.size():
		var t: Dictionary = targets[i]
		if not t["alive"] or (t["pos"] - from).length() > RANGE:
			continue
		var m := map_offset(physics, from, nose, t["pos"])
		var kind := 2.0 if i == seeker_target else (1.0 if i == selected else 0.0)
		if not detects(from, nose, t["pos"]):
			kind += OUTSIDE
		out.append(Vector3(m.x, m.y, kind))
	return out
