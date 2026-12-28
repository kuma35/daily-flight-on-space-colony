extends RefCounted
## Keeps the third-person camera above the terrain.
##
## JP: 追尾カメラが、地形より下へ潜らないようにする(ビークル・ロボット)。地形には当たり判定の物体が無く、
## SpringArm3D は避けられないので、高さの表(見えている面)で調べる。まず腕を縮め、縮めきっても低ければ、カメラを持ち上げる。
## `class_name` は付けない。

const CLEARANCE := 0.5        ## カメラと地面の間に空ける高さ(m)
const STEP := 0.5             ## 腕に沿って調べる間隔(m)
const MIN_LENGTH := 3.0       ## これより近くへは縮めない(車体の中に入らない)


## arm の長さを length までにし、地面に潜る分は camera を持ち上げる。
static func keep_above(arm: SpringArm3D, camera: Camera3D, length: float) -> void:
	var terrain = ColonyPhysics.terrain
	camera.v_offset = 0.0
	arm.spring_length = length
	if GravityState.source != GravityState.Source.COLONY:
		return
	var origin := arm.global_position
	var back := arm.global_transform.basis.z.normalized()
	var allowed := minf(MIN_LENGTH, length)
	var d := STEP
	while d <= length + 1e-3:
		if _below(terrain, origin + back * d) > 0.0:
			break
		allowed = maxf(allowed, d)
		d += STEP
	arm.spring_length = allowed
	var hit := arm.get_hit_length()                  # 固定の物(建物など)に当たって SpringArm が縮めた長さは、越えない
	if hit > 0.0:
		allowed = minf(allowed, hit)
	camera.position = Vector3(0.0, 0.0, allowed)      # SpringArm が動かすのは次の物理ステップなので、遅れないように今も置く
	var point := origin + back * allowed
	# v_offset は、カメラの上の向きへ動かす(向きは変えない)。上下を向いているぶんを割り増す。
	# 持ち上げると水平にもずれる(斜面の山側へ寄る)ので、何度か測り直す。
	var cam_up := camera.global_transform.basis.y.normalized()
	for i in 5:
		var moved := point + cam_up * camera.v_offset
		var lift := _below(terrain, moved)
		if lift <= 0.0:
			break
		camera.v_offset += lift / maxf(cam_up.dot(ColonyPhysics.up_at(moved)), 0.3)


## p が「地面 + CLEARANCE」より低い量(m)。
static func _below(terrain, p: Vector3) -> float:
	var h: float = terrain.surface_at(p) if terrain != null else ColonyPhysics.floor_altitude(p.x)
	return h + CLEARANCE - ColonyPhysics.altitude_at(p)
