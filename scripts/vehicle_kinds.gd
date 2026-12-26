extends RefCounted
## Kinds of the vehicle selectable in the F2 menu.
##
## JP: ビークルの「種類」の表(F2 メニュー)。走行モードの諸元を決める。`SPECS/vehicle.md`。
## 種類を足すときは、KINDS に 1 行と、`spec_of` の諸元を足す。外観は、いまは謎ビークル(`scenes/vehicle.tscn`)だけで、
## 別の外観を入れるとき(段階 3)に、外観の指定を足す。`class_name` は付けない。

const CarSpec = preload("res://scripts/car_spec.gd")

const KINDS := [
	{"id": "mystery", "name": "謎ビークル"},
]


static func index_of(id: String) -> int:
	for i in KINDS.size():
		if KINDS[i]["id"] == id:
			return i
	return 0


## 種類 id の諸元。tuned = false なら、走りを今のビークル並みにする(既定の true は、実車並み)。
static func spec_of(id: String, tuned: bool) -> Dictionary:
	var spec: Dictionary = CarSpec.mystery() if id == "mystery" or not CarSpec.CARS.has(id) else CarSpec.CARS[id]
	return spec if tuned else CarSpec.vehicle_like(spec)
