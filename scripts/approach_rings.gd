extends RefCounted
## ILS の進入パス(グライドパス 3°)に沿った、練習用のリングの位置・向き(描画をしない。headless の検査で確かめられる)。
##
## JP: 空港(`airport.gd` の `ils_approaches()`)の各進入について、接地点の手前 `NEAR_M`(500 m = ILS の針が出る下限)〜 `FAR_M` に、`SPACING_M` ごとにリングを置く。
## 位置は `AirportScript.ils_deviation` と同じ座標(接地点からの、進入に沿う距離・床からの高さ)で決める。
## **コースの中心線上、グライドパス上**なので、リングの中心を通ると、HUD の ILS の針が中央になる。
## リングは、衝突も通過の判定もない(エアレースのリングと違い、数えない)。向きは、次のリング(接地点側)への向き。
## `class_name` は付けない(`--script` の検査で認識されないため)。

const AirportScript = preload("res://scripts/airport.gd")

## 接地点の手前の、最も近いリング・最も遠いリングの距離(m)と、間隔(m)。
const NEAR_M := 500.0       # ILS の自動選択の下限(`ILS_MIN_ALONG`)と同じ。これより手前は、針が出ない
const FAR_M := 6000.0
const SPACING_M := 250.0
## リングの半径(m)。縦の満点(±0.7°)が 1 km で約 12 m、横の満点(±2.5°)が 1 km で約 44 m。
const RADIUS_M := 15.0


## 進入 ap(`ils_approaches` の要素)の、床に沿った接地点からの距離 along(m)・床からの高さ alt(m)の点の位置(世界)。
static func point_at(physics: Node, ap: Dictionary, along: float, alt: float) -> Vector3:
	var d: Vector2 = ap["dir"]
	var angle: float = float(ap["td_angle"]) + rad_to_deg(-along * d.y / physics.RADIUS)
	var axial: float = float(ap["td_axial"]) - along * d.x
	return physics.surface_position(angle, axial, alt)


## 進入 ap の、最も遠いリングの距離(m)。円周方向(27)は、ILS の範囲(メニュー。6 / 9 km)まで。軸方向は FAR_M(6 km)。
static func far_m(ap: Dictionary) -> float:
	if ap.get("kind", "") == "circ":
		return minf(float(ap["range"]), 9000.0)
	return FAR_M


## グライドパス上の高さ(m)。
static func glide_height(along: float) -> float:
	return along * tan(deg_to_rad(AirportScript.ILS_GLIDE_DEG))


## 進入 ap のリング: [{"pos": Vector3, "normal": Vector3(進む向き)、"along": float}, ...]。遠い順(進入の順)。
static func build(physics: Node, ap: Dictionary) -> Array:
	var out: Array = []
	var a := far_m(ap)
	while a >= NEAR_M - 0.01:
		var p := point_at(physics, ap, a, glide_height(a))
		var a2 := a - SPACING_M
		var q := point_at(physics, ap, a2, glide_height(a2))
		out.append({"pos": p, "normal": (q - p).normalized(), "along": a})
		a -= SPACING_M
	return out
