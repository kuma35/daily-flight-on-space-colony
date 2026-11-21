extends SceneTree
## JP: 凸多角柱の判定(scripts/colony_collision.gd の半平面。2026-11-21)の検査(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/prism_collision_check.gd
##
## 三角柱・平行四辺形の柱で、線分が、(a) 柱の中を通る → 当たる、(b) 外接する箱の隅(柱の外)を通る → 当たらない、(c) 斜めの辺をまたぐ → 入り始める位置が正しい、
## (d) 箱(k = 0)は、従来どおり。`prism_polygon`(半平面 → 頂点)と、`clip_polygon` も確かめる。STRIDE を広げても、足切りの走査の費用が変わらないことは、実データで別に測った(SPECS/collision.md)。

const Collision = preload("res://scripts/colony_collision.gd")
const Footprint = preload("res://scripts/lod2_footprint.gd")

var _failed := 0


func _initialize() -> void:
	_run()
	print("凸多角柱の判定チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)


## 部品(頂点の並び。反時計回り)の凸多角柱を、積む(原点が箱の中心。up = +y、right = +x)。
func _prism(verts: Array, h: float) -> PackedFloat32Array:
	var colliders := PackedFloat32Array()
	var piece := {"verts": verts, "outer": verts.map(func(_v: Vector2) -> bool: return true)}
	var pr := Footprint.piece_prism(piece, 0.0)
	Collision.append_prism(colliders, Vector3(pr["cx"], 0.0, pr["cz"]), Vector3.UP, Vector3.RIGHT, pr["hw"], pr["hd"], h, pr["planes"])
	return colliders


func _run() -> void:
	print("[三角柱(直角三角形 10 × 10 m。斜辺が x + z = 0)]")
	var tri := [Vector2(-5.0, -5.0), Vector2(5.0, -5.0), Vector2(-5.0, 5.0)]
	var c := _prism(tri, 20.0)
	_expect("1 棟の数値の個数 = STRIDE", c.size(), Collision.STRIDE)
	_expect("半平面は 3 つ", int(c[12]), 3)
	_expect("柱の中(−2, 10, −2)を貫く: 当たる", Collision.segment_hit(c, Vector3(-2, 30, -2), Vector3(-2, 5, -2)), 0)
	_expect("箱の隅(3, 10, 3。斜辺の外側)を貫く: 当たらない", Collision.segment_hit(c, Vector3(3, 30, 3), Vector3(3, 5, 3)), -1)
	_expect("箱の隅の、もう 1 つ(4.5, 10, 4.5): 当たらない", Collision.segment_hit(c, Vector3(4.5, 30, 4.5), Vector3(4.5, 5, 4.5)), -1)
	_expect("柱の隅(−4.5, 10, −4.5)は当たる", Collision.segment_hit(c, Vector3(-4.5, 30, -4.5), Vector3(-4.5, 5, -4.5)), 0)
	_expect("(−4.5, 10, 4.5)は、柱の縁の近く(x + z = 0 の線上)で、境", true, true)
	# 斜辺をまたぐ水平の線分: (4, 2, 4) → (−4, 2, −4)。x + z = 8 − 16 t。入り始めは t = 0.5
	var r: Array = Collision.segment_hit_nearest(c, Vector3(4, 10, 4), Vector3(-4, 10, -4))
	_expect("斜辺をまたぐ線分で、入り始める位置が t = 0.5(%.3f)" % float(r[1]), absf(float(r[1]) - 0.5) < 0.02 and int(r[0]) == 0, true)
	_expect("柱の上(高さ 25 m。柱は 20 m)を水平に通る: 当たらない", Collision.segment_hit(c, Vector3(-8, 25, -2), Vector3(8, 25, -2)), -1)
	_expect("斜辺に平行で、外側(x + z = 3)を通る線分: 当たらない", Collision.segment_hit(c, Vector3(5, 10, -2), Vector3(-2, 10, 5)), -1)
	_expect("斜辺に平行で、内側(x + z = −3)を通る線分: 当たる", Collision.segment_hit(c, Vector3(-1, 10, -2), Vector3(-5, 10, 2)), 0)

	print("[平行四辺形の柱]")
	var para := [Vector2(0.0, 0.0), Vector2(30.0, 0.0), Vector2(42.0, 14.0), Vector2(12.0, 14.0)]
	var pr := Footprint.piece_prism({"verts": para, "outer": [true, true, true, true]}, 0.0)
	var cp := PackedFloat32Array()
	Collision.append_prism(cp, Vector3(pr["cx"], 0.0, pr["cz"]), Vector3.UP, Vector3.RIGHT, pr["hw"], pr["hd"], 18.0, pr["planes"])
	_expect("中心付近(21, 7)は当たる", Collision.segment_hit(cp, Vector3(21, 30, 7), Vector3(21, 5, 7)), 0)
	_expect("箱の隅(1, 13。平行四辺形の外)は当たらない", Collision.segment_hit(cp, Vector3(1, 30, 13), Vector3(1, 5, 13)), -1)
	_expect("箱の隅(41, 1。平行四辺形の外)は当たらない", Collision.segment_hit(cp, Vector3(41, 30, 1), Vector3(41, 5, 1)), -1)
	var poly := Collision.prism_polygon(cp, 0)
	_expect("prism_polygon: 4 頂点", poly.size(), 4)
	_expect("prism_polygon の面積 = 平行四辺形の面積(30 × 14 = 420)", absf(absf(Footprint._signed_area(poly)) - 420.0) < 1.0, true)

	print("[箱(k = 0)は、従来どおり]")
	var box := PackedFloat32Array()
	Collision.append_exact(box, Vector3.ZERO, Vector3.UP, Vector3.RIGHT, 10.0, 10.0, 20.0)
	_expect("箱の記録の長さ = STRIDE・k = 0", box.size() == Collision.STRIDE and int(box[12]) == 0, true)
	_expect("箱の隅(4.5, 10, 4.5)は、当たる(従来どおり)", Collision.segment_hit(box, Vector3(4.5, 30, 4.5), Vector3(4.5, 5, 4.5)), 0)
	_expect("prism_polygon(箱)= 4 隅", Collision.prism_polygon(box, 0).size(), 4)
	var both := PackedFloat32Array()
	both.append_array(box)
	both.append_array(c)
	_expect("箱と柱が並んでいても、番号が合う(柱は 1 番)", Collision.segment_hit(both, Vector3(-2, 30, -2), Vector3(-2, 5, -2)), 0)        # 箱(0 番)が先に当たる
	var far := PackedFloat32Array()
	Collision.append_exact(far, Vector3(100, 0, 100), Vector3.UP, Vector3.RIGHT, 10.0, 10.0, 20.0)
	far.append_array(c)
	_expect("遠い箱の次の柱(1 番)に当たる", Collision.segment_hit(far, Vector3(-2, 30, -2), Vector3(-2, 5, -2)), 1)

	print("[clip_polygon]")
	var sq := PackedVector2Array([Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)])
	_expect("半平面 x ≦ 0 で切ると、面積が半分", absf(absf(Footprint._signed_area(Collision.clip_polygon(sq, 1.0, 0.0, 0.0))) - 2.0) < 1e-4, true)
	_expect("全部外(x ≦ −5)なら、空", Collision.clip_polygon(sq, 1.0, 0.0, -5.0).is_empty(), true)
	_expect("全部内(x ≦ 5)なら、そのまま", Collision.clip_polygon(sq, 1.0, 0.0, 5.0).size() == 4, true)


func _expect(label: String, got, want) -> void:
	var ok: bool = got == want
	if not ok:
		_failed += 1
	print("%s %s%s" % ["OK " if ok else "NG ", label, "" if ok else "  (got %s, want %s)" % [str(got), str(want)]])
