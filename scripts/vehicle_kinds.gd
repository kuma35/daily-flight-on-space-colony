extends RefCounted
## Kinds of the vehicle selectable in the F2 menu.
##
## JP: ビークルの「種類」の表(F2 メニュー)。走行モードの諸元を決める。`SPECS/vehicle.md`。
## 種類を足すときは、KINDS に 1 行と、`car_spec.gd` の諸元を足す。"model" は外観(`user://models/<名前>/`。`car_visual.gd`)。
## 無ければ謎ビークルの車体(`scenes/vehicle.tscn`)。モデルが置かれていない種類は、選べない。`class_name` は付けない。

const CarSpec = preload("res://scripts/car_spec.gd")
const CarVisual = preload("res://scripts/car_visual.gd")

const KINDS := [
	{"id": "mystery", "name": "謎ビークル"},
	{"id": "ae86", "name": "AE86", "model": "ae86"},
]


static func index_of(id: String) -> int:
	for i in KINDS.size():
		if KINDS[i]["id"] == id:
			return i
	return 0


static func available(index: int) -> bool:
	return not KINDS[index].has("model") or CarVisual.available(KINDS[index]["model"])


## 実際に使う種類(知らない id や、モデルが置かれていない種類は、謎ビークル)。
static func usable(id: String) -> Dictionary:
	var i := index_of(id)
	return KINDS[i] if available(i) else KINDS[0]


## 種類 id の諸元。tuned = false なら、走りを以前の謎ビークル並みにする(既定の true は、実車並み)。
static func spec_of(id: String, tuned: bool) -> Dictionary:
	var spec: Dictionary = CarSpec.mystery() if id == "mystery" or not CarSpec.CARS.has(id) else CarSpec.CARS[id]
	return spec if tuned else CarSpec.vehicle_like(spec)
