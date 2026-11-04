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


## 歩行・走行の地面に使う地形(`terrain_set.gd`。無ければ null = 平らな床)。`ColonyShell` が、地形を読んだら登録する(屋外の場面)。
var terrain = null


## 建物の屋根(`building_ground.gd`。無ければ null)。`ColonyProps` が、地形の建物を作ったら登録する(屋外・飛行の場面)。
var buildings = null


## 位置 pos の真下の、見えている地面の高さ(m。床から)。地形も建物も無ければ 0。
## JP: ロボット・ビークルは、この高さより下へ潜らない(`constrain_to_shell`)。描画メッシュの面(節の補間)と、10 m の表の補間の高いほう
## (`TerrainField.surface_altitude`)と、**建物の屋根の高さ**(足跡の中。壁にぶつかると崖と同じ扱いで止まり、屋根の上には着陸・移動できる)の、
## 最も高いもの。なので、見える地面・建物にめり込まない。
func ground_height_at(pos: Vector3) -> float:
	var h: float = terrain.surface_at(pos) if terrain != null else 0.0
	if buildings != null:
		h = maxf(h, buildings.roof_altitude_at(pos))
	return h


## 位置 pos の、地面からの高さ(m)。地形の上でも、足元からの高さになる。
func clearance_at(pos: Vector3) -> float:
	return altitude_at(pos) - ground_height_at(pos)


## 登れる斜面の傾き(高さ / 水平距離)の上限。前の位置から水平に進んだ先の地面が、前の位置の地面より、進んだ水平距離のこの倍を超えて高いとき
## (地面そのものの傾きが約 60° 超 = 崖)は、地面へ登らず、前のステップの位置へ戻して、壁として止める(崖を登らない。セクタの縁・端・被覆の境・
## 片のつなぎ目の崖)。**地面の傾きで判定する**ので、ロボット(1 ステップ 0.07 m)でもビークル(0.5 m)でも、同じ傾きで止まる。
## (旧版は「1 ステップの押し上げ量」で判定していたので、ロボットは傾き 7 程度まで登れ、288 m の崖を数秒で駆け上がった。)
const MAX_CLIMB_SLOPE := 1.7
## 崖で止めるときの、地面の高さの差の下限(m)。これ以下の小さな差(数値の誤差)は、そのまま登る。
const MIN_BLOCK_RISE := 0.05
## 前の位置へ戻してよい、1 ステップの移動の上限(m)。これより離れていれば、物理でなく移動(出現・テレポート)なので、戻さず、地面へ登る。
const MAX_STEP_DISTANCE := 20.0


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
	# JP: 地形があれば、見えている地面の高さぶん、内壁が内側へ上がる。
	var ground := ground_height_at(body.global_position)
	var limit := RADIUS - ground_offset - ground
	if r < limit:
		body.set_meta(&"_shell_prev_pos", body.global_position)
		return false
	# 崖: 前のステップの位置(地面の上か、地面に載せた位置)から、水平に moved_h 進んだ先の地面が、前の位置の地面より、MAX_CLIMB_SLOPE × moved_h を超えて高い
	# (= 地面そのものの傾きが約 60° 超)とき、地面へ登らず、前の位置へ戻して止める。速さに依らない(1 ステップの押し上げ量でなく、地面の傾きで判定する)。
	if ground > 0.0 and body.has_meta(&"_shell_prev_pos"):
		var prev: Vector3 = body.get_meta(&"_shell_prev_pos")
		var delta := body.global_position - prev
		var up := up_at(body.global_position)
		var moved_h := (delta - up * delta.dot(up)).length()               # 地面に沿って(水平に)進んだ距離
		if moved_h > 0.001 and delta.length() <= MAX_STEP_DISTANCE:
			var rise := ground - ground_height_at(prev)
			if rise > MIN_BLOCK_RISE and rise > MAX_CLIMB_SLOPE * moved_h:
				body.global_position = prev
				# 水平方向の速度だけ 0 にする(崖の向きは分からないので、止まるだけ)。上下の速度は残す(空中なら、壁沿いに落ちる)。戻した位置での「上」で分ける
				var up_prev := up_at(prev)
				body.velocity = up_prev * body.velocity.dot(up_prev)
				# 接地を返すのは、前の位置が地面に接していたときだけ(空中から崖に触れたときは、接地ではない)
				return radial_at(prev).length() >= RADIUS - ground_offset - ground_height_at(prev) - 0.05
	var outward := radial / r
	# JP: 内壁の内側へ引き戻す。X(軸方向)はそのまま。
	body.global_position = Vector3(body.global_position.x, outward.y * limit, outward.z * limit)
	body.set_meta(&"_shell_prev_pos", body.global_position)         # 地面の上に載せた位置を覚える(次のステップが崖なら、ここへ戻す)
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
