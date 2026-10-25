extends Node
## Rotating-habitat physics for the colony interior.
##
## JP: 自転する円筒の内部にいる物体が受ける見かけの加速度(遠心力とコリオリ力)を求める。
## 状態は持たず計算だけを行う Autoload シングルトン。見た目の処理も持たない。
##
## 座標系は、元プロジェクトの SPEC.md 8.3 の通り:
##   - 円筒軸は X 方向。内壁部は x ∈ [-15000, +15000]
##   - 断面は YZ 平面。内壁は r = 3000
##   - 「上」は中心軸の向き。部屋の足元は (0, 0, -3000) 付近

## 内壁の半径(m)。ここが 1G になる。
const RADIUS := 3000.0
## 内壁部の全長(m)。両端のベイブロック(各3km)は含まない。
const LENGTH := 30000.0
## 内壁での重力加速度(m/s^2)。角速度はこの値から逆算する。
const SURFACE_GRAVITY := 9.81
## 角速度(rad/s)。sqrt(SURFACE_GRAVITY / RADIUS) = 0.057184
const OMEGA := 0.05718445
## 角速度ベクトルの向き。
## JP: 太陽は +X 側にあるものとし、そこから見て時計回りになる向きを取る(元プロジェクトの SPEC.md 8.3)。
const AXIS := Vector3(-1.0, 0.0, 0.0)
## 角速度ベクトル Ω。
const SPIN := Vector3(-OMEGA, 0.0, 0.0)

## 陸地・採光窓が交互に並ぶセクタの数。
const SECTOR_COUNT := 6
## セクタ1枚あたりの角度(度)。
const SECTOR_DEGREES := 360.0 / SECTOR_COUNT
## 陸地セクタのインデックス。0 が部屋のある陸地A。
const LAND_SECTORS := [0, 2, 4]

## 橋を架ける軸方向の位置(m)。各採光窓セクタに1本ずつ。
const BRIDGE_AXIAL := 0.0
## 橋の半幅(m)。幅8mの半分。
const BRIDGE_HALF_WIDTH := 4.0
## 岸で止める処理を効かせる高度の上限(m)。
## JP: これより高ければ河の上を飛び越えられる。歩いて渡れないだけで、飛ぶのは自由。
const LAND_CONSTRAINT_ALTITUDE := 2.0
## 岸で止めるときに陸地側へ食い込ませる余裕(度)。境界上で往復しないようにする。
const SHORE_MARGIN_DEG := 0.02


## 位置の、円筒軸に垂直な成分。中心軸から外向きのベクトルになる。
func radial_at(pos: Vector3) -> Vector3:
	return Vector3(0.0, pos.y, pos.z)


## 中心軸からの距離(m)。
func radius_at(pos: Vector3) -> float:
	return radial_at(pos).length()


## 地面(内壁)からの高度(m)。中心軸で RADIUS になる。
func altitude_at(pos: Vector3) -> float:
	return RADIUS - radius_at(pos)


## その場所での「上」(中心軸を向く単位ベクトル)。
## JP: 中心軸上では方向が定まらないので、便宜的に +Y を返す。
func up_at(pos: Vector3) -> Vector3:
	var radial := radial_at(pos)
	if radial.length_squared() < 0.0001:
		return Vector3.UP
	return -radial.normalized()


## その場所でのスピンワード(回転が進む向き)の単位ベクトル。
## JP: Ω × r で求まる。足元 (0,0,-3000) では -Y 方向になる。
func spinward_at(pos: Vector3) -> Vector3:
	var radial := radial_at(pos)
	if radial.length_squared() < 0.0001:
		return Vector3.ZERO
	return SPIN.cross(radial).normalized()


## 回転座標系での見かけの加速度(m/s^2)。
## JP: 遠心力は位置だけ、コリオリ力は速度だけで決まる。
## 元プロジェクトの SPEC.md 8.3 の a = ω^2 * r_perp + (-2 * Ω × v) をそのまま実装している。
func acceleration_at(pos: Vector3, vel: Vector3) -> Vector3:
	var centrifugal := radial_at(pos) * (OMEGA * OMEGA)
	var coriolis := SPIN.cross(vel) * -2.0
	return centrifugal + coriolis


## 遠心力ぶんだけの重力(コリオリを除く)。高度による変化の確認用。
func static_gravity_at(pos: Vector3) -> Vector3:
	return radial_at(pos) * (OMEGA * OMEGA)


## 体感重力を G 単位で返す。HUD 表示用。
##
## JP: 「今の半径・今の速度で円周を回り続けるために、床(または推力)が支えるべき加速度」を返す。
## 見かけの力2項 (acceleration_at) をそのまま使うと足りない。床に沿って走る物体は
## 回転座標系でも半径 r の円を描くので、その向心加速度 u^2/r ぶんも床が受け持つためである。
## そこで慣性系での合計周速度から一息に求める。展開すると ω^2*r + 2ω*u + u^2/r になる。
##
## 軸方向の速度は円運動に関与しないので寄与しない。
func felt_gravity(pos: Vector3, vel: Vector3) -> float:
	var r := radius_at(pos)
	if r < 0.001:
		return 0.0
	var spin := spinward_at(pos)
	# JP: 慣性系での周速度 = 床の速度 ωr + 回転座標系でのスピンワード成分。
	var tangential := OMEGA * r + vel.dot(spin)
	return (tangential * tangential / r) / SURFACE_GRAVITY


## ノードの Y 軸を「上」に合わせ直す。
##
## JP: 内壁を周回すると上の向きが連続的に変わるので、毎フレーム最小回転で揃える。
## 最小回転なので前後方向はできるだけ保たれる。屋内では上が固定なので何もしない。
## ロボットとビークルで同じ処理が要るため、ここに置いて共有している。
func align_to_up(node: Node3D, up: Vector3) -> void:
	var current_up := node.global_transform.basis.y
	var axis := current_up.cross(up)
	if axis.length_squared() < 1e-12:
		return
	var angle := current_up.angle_to(up)
	var aligned := Basis(axis.normalized(), angle) * node.global_transform.basis
	node.global_transform.basis = aligned.orthonormalized()


## 内壁を突き抜けないよう押し戻す。接地していれば true を返す。
##
## JP: 内壁は 18.8km x 30km ある。この全面に ConcavePolygonShape3D を持たせるのは無駄なので、
## 地面との当たり判定だけは数式で解く(元プロジェクトの SPEC.md 8.7)。建物・橋などは通常のコライダを持つ。
## ground_offset は「原点から足元までの距離」。ロボットは原点が足元なので 0。
func constrain_to_shell(body: CharacterBody3D, ground_offset := 0.0) -> bool:
	_constrain_axial(body)
	var radial := radial_at(body.global_position)
	var r := radial.length()
	var limit := RADIUS - ground_offset
	if r < limit:
		return false
	var outward := radial / r
	# JP: 内壁の内側へ引き戻す。X(軸方向)はそのまま。
	body.global_position = Vector3(body.global_position.x, outward.y * limit, outward.z * limit)
	var outward_speed := body.velocity.dot(outward)
	if outward_speed > 0.0:
		body.velocity -= outward * outward_speed
	return true


## 角度(度)がどのセクタに属するか。0/2/4 が陸地、1/3/5 が採光窓。
func sector_of(angle_deg: float) -> int:
	return posmod(int(floor((angle_deg + SECTOR_DEGREES * 0.5) / SECTOR_DEGREES)), SECTOR_COUNT)


func is_land(angle_deg: float) -> bool:
	return sector_of(angle_deg) in LAND_SECTORS


## 河(採光窓セクタ)の上を歩けないよう、地面近くの物体を岸か橋の上へ押し戻す。
##
## JP: 地面との当たり判定を数式で解いている都合上、放っておくと採光窓セクタの
## 水面も陸地と同じように歩けてしまう。そこで採光窓セクタに入れるのは
## 橋の幅(x = BRIDGE_AXIAL ± BRIDGE_HALF_WIDTH)の中だけに限る(元プロジェクトの SPEC.md 8.9)。
##
## 押し戻す向きは、補正量の小さいほうを選ぶ。こうすると
##   - 橋の上から横へ外れた → 橋へ戻される
##   - 陸地から河へ踏み出した → 岸へ戻される
## が同じ判定で両方うまくいく。高く飛んでいるときは何もしない。
func constrain_to_land(body: CharacterBody3D) -> void:
	if altitude_at(body.global_position) > LAND_CONSTRAINT_ALTITUDE:
		return
	var deg := angle_deg_at(body.global_position)
	if is_land(deg):
		return

	var axial := body.global_position.x
	var to_bridge := absf(axial - BRIDGE_AXIAL) - BRIDGE_HALF_WIDTH
	if to_bridge <= 0.0:
		return

	var sector := sector_of(deg)
	var lower := sector * SECTOR_DEGREES - SECTOR_DEGREES * 0.5
	var upper := sector * SECTOR_DEGREES + SECTOR_DEGREES * 0.5
	var to_lower := absf(_angle_difference_deg(deg, lower))
	var to_upper := absf(_angle_difference_deg(deg, upper))
	var shore_deg := lower - SHORE_MARGIN_DEG if to_lower < to_upper else upper + SHORE_MARGIN_DEG
	var to_shore := deg_to_rad(minf(to_lower, to_upper)) * RADIUS

	if to_bridge < to_shore:
		# JP: 橋の上から横へ外れた。橋の幅へ戻す。
		body.global_position.x = BRIDGE_AXIAL + signf(axial - BRIDGE_AXIAL) * BRIDGE_HALF_WIDTH
		body.velocity.x = 0.0
	else:
		# JP: 岸から河へ踏み出した。岸へ戻す。
		var height := altitude_at(body.global_position)
		body.global_position = surface_position(shore_deg, axial, height)
		var spin := spinward_at(body.global_position)
		body.velocity -= spin * body.velocity.dot(spin)


func _angle_difference_deg(a: float, b: float) -> float:
	return rad_to_deg(angle_difference(deg_to_rad(a), deg_to_rad(b)))


## 軸方向を内壁部の範囲に留める。
## JP: 両端のベイブロックは Phase 3 では作らないので、そこで止める(元プロジェクトの SPEC.md 8.2)。
func _constrain_axial(body: CharacterBody3D) -> void:
	var half := LENGTH * 0.5
	var x := body.global_position.x
	if absf(x) <= half:
		return
	body.global_position.x = clampf(x, -half, half)
	body.velocity.x = 0.0


## 円周方向の角度(度)。-Z を 0 度とし、スピンワード方向を正とする。
## JP: セクタの割り当て(元プロジェクトの SPEC.md 8.7)を求めるのに使う。
func angle_deg_at(pos: Vector3) -> float:
	# JP: 足元 (0,0,-3000) が 0 度。そこからスピンワード(-Y)へ進むと正になるよう取る。
	return rad_to_deg(atan2(-pos.y, -pos.z))


## 円周方向の角度(度)から内壁上の位置を求める。
func surface_position(angle_deg: float, axial: float, altitude := 0.0) -> Vector3:
	var r := RADIUS - altitude
	var a := deg_to_rad(angle_deg)
	return Vector3(axial, -sin(a) * r, -cos(a) * r)


## 内壁上に物を置くための変換。Y が上、-Z が軸方向(+X)を向く。
## JP: yaw_deg で上方向まわりに回せる。建物や道の配置に使う。
##
## 基底の X 列は forward.cross(up) であって up.cross(forward) ではない。
## 逆にすると行列式が -1 の鏡像変換になり、面の裏表が反転して建物が抜けて見える。
func surface_transform(angle_deg: float, axial: float, altitude := 0.0, yaw_deg := 0.0) -> Transform3D:
	var pos := surface_position(angle_deg, axial, altitude)
	var up := up_at(pos)
	var forward := Vector3(1.0, 0.0, 0.0)
	var basis := Basis(forward.cross(up), up, -forward)
	if yaw_deg != 0.0:
		basis = basis.rotated(up, deg_to_rad(yaw_deg))
	return Transform3D(basis.orthonormalized(), pos)
