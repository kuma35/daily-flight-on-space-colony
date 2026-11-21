extends SceneTree
## JP: フットプリント・フィッティング(scripts/lod2_footprint.gd)の、実データでの検査(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/lod2_footprint_real_check.gd
##
## kurashiki2 の LOD2 の No.8(中西歯科医院。buildings.f32 の行 391)など、斜めの底面の建物で、1 箱・2 箱・4 箱の被覆率と、
## 箱が底面(屋根のある所)の外へ出ない割合を数える。段で分割する方式(従来)の、箱の面積との比較も出す。
## 地形のデータ(`user://terrain/kurashiki2/lod2/lod2.json`。リポジトリ外)が無ければ、飛ばす。

const Footprint = preload("res://scripts/lod2_footprint.gd")
const Lod2Collider = preload("res://scripts/lod2_collider.gd")

var _failed := 0


func _initialize() -> void:
	var path := "user://terrain/kurashiki2/lod2/lod2.json"
	if not FileAccess.file_exists(path):
		print("kurashiki2 の LOD2 のデータが無いので、飛ばす")
		quit(0)
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	var target: Dictionary = {}
	for b in parsed["buildings"]:
		if int(b["row"]) == 391:
			target = b
	if target.is_empty():
		print("行 391 が無いので、飛ばす")
		quit(0)
		return
	var tris := PackedVector3Array()
	for part in target["parts"]:
		var pos: Array = part["positions"]
		var idx: Array = part["indices"]
		for i in idx:
			tris.append(Vector3(pos[int(i) * 3], pos[int(i) * 3 + 1], pos[int(i) * 3 + 2]))
	print("No.8(行 391。%s): LOD1 の箱 %.1f x %.1f m = %.0f m²、高さ %.1f m" % [target.get("name", ""), target["width"], target["depth"], float(target["width"]) * float(target["depth"]), target["height"]])
	var map := Lod2Collider.roof_map(tris, 0.5)
	var truth := 0.0
	for v in map["h"]:
		if v >= Lod2Collider.MIN_ROOF_H:
			truth += 0.25
	print("  底面(屋根のある所)= %.0f m²(LOD1 の箱の %.0f %%)" % [truth, truth / (float(target["width"]) * float(target["depth"])) * 100.0])
	var prev := 0.0
	for k in [1, 2, 4]:
		var r := Footprint.fit(tris, {"k": k})
		if r.is_empty():
			_expect("k=%d: 箱が取れる" % k, false, true)
			continue
		var outside := _outside(r["boxes"], map)
		print("  k=%d: 箱 %d 個、被覆率 %.0f %%(底面の %.0f m² のうち)、箱の中で、底面の外の割合 %.1f %%、高さ %.1f m" % [k, r["boxes"].size(), float(r["coverage"]) * 100.0, float(r["footprint_area"]), outside * 100.0, float(r["height"])])
		_expect("k=%d: 箱は、底面の外へ、ほとんど出ない(< 8 %%)" % k, outside < 0.08, true)
		_expect("k=%d: 被覆率が、箱を増やしても下がらない" % k, float(r["coverage"]) >= prev - 0.001, true)
		prev = float(r["coverage"])
	var r1 := Footprint.fit(tris, {"k": 1})
	_expect("1 箱の面積は、LOD1 の箱より小さい(空の隅を含まない)", not r1.is_empty() and float(r1["coverage"]) * float(r1["footprint_area"]) < float(target["width"]) * float(target["depth"]) * 0.85, true)
	for tol in [0.5, 1.0, 2.0]:
		var o := Footprint.outline(tris, {"tolerance": tol})
		_expect("輪郭(許容 %.1f m)が取れる" % tol, not o.is_empty(), true)
		if o.is_empty():
			continue
		var area := 0.0
		var edges := 0
		var outside_n := 0
		var total_n := 0
		var cell: float = map["cell"]
		var hh: PackedFloat32Array = map["h"]
		for pc in o["pieces"]:
			edges += (pc["verts"] as Array).size()
			var pr := Footprint.piece_prism(pc, 0.0)
			area += absf(Footprint._signed_area(PackedVector2Array(pc["verts"])))
			# 部品の中の点(格子の中心)で、屋根の無い所の割合
			for lu in range(int(-pr["hw"] / cell), int(pr["hw"] / cell) + 1):
				for lv in range(int(-pr["hd"] / cell), int(pr["hd"] / cell) + 1):
					var x: float = float(pr["cx"]) + lu * cell
					var z: float = float(pr["cz"]) + lv * cell
					var inside := true
					for pl: Array in pr["planes"]:
						if float(pl[0]) * (lu * cell) + float(pl[1]) * (lv * cell) > float(pl[2]) - 0.5:
							inside = false
					if not inside:
						continue
					total_n += 1
					var ix := int(floor((x - float(map["x0"])) / cell))
					var iz := int(floor((z - float(map["z0"])) / cell))
					if ix < 0 or iz < 0 or ix >= int(map["nx"]) or iz >= int(map["nz"]) or hh[iz * int(map["nx"]) + ix] < Lod2Collider.MIN_ROOF_H:
						outside_n += 1
		print("  輪郭(許容 %.1f m): 部品 %d 個(辺の合計 %d)、被覆率 %.0f %%、部品の面積 %.0f m²(LOD1 の箱 %.0f m²)、部品の中で屋根の無い所 %.1f %%" % [tol, o["pieces"].size(), edges, float(o["coverage"]) * 100.0, area, float(target["width"]) * float(target["depth"]), 100.0 * outside_n / maxf(total_n, 1)])
		_expect("輪郭(許容 %.1f m): 被覆率 ≧ 90 %%" % tol, float(o["coverage"]) >= 0.9, true)
		_expect("輪郭(許容 %.1f m): 部品の面積は LOD1 の箱より小さい" % tol, area < float(target["width"]) * float(target["depth"]), true)
	print("フットプリント(実データ)チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)


## 箱の中の点(縁から 0.5 m 内側)のうち、底面(屋根の地図で、屋根のある格子)の外にあるものの割合。
func _outside(boxes: Array, map: Dictionary) -> float:
	var cell: float = map["cell"]
	var h: PackedFloat32Array = map["h"]
	var out := 0
	var total := 0
	for b: Array in boxes:
		var c := cos(float(b[4]))
		var s := sin(float(b[4]))
		var lu := -float(b[2]) + 0.5
		while lu <= float(b[2]) - 0.5:
			var lv := -float(b[3]) + 0.5
			while lv <= float(b[3]) - 0.5:
				var x := float(b[0]) + c * lu - s * lv
				var z := float(b[1]) + s * lu + c * lv
				var ix := int(floor((x - float(map["x0"])) / cell))
				var iz := int(floor((z - float(map["z0"])) / cell))
				total += 1
				if ix < 0 or iz < 0 or ix >= int(map["nx"]) or iz >= int(map["nz"]) or h[iz * int(map["nx"]) + ix] < Lod2Collider.MIN_ROOF_H:
					out += 1
				lv += 0.5
			lu += 0.5
	return float(out) / float(maxi(total, 1))


func _expect(label: String, got, want) -> void:
	var ok: bool = got == want
	if not ok:
		_failed += 1
	print("%s %s%s" % ["OK " if ok else "NG ", label, "" if ok else "  (got %s, want %s)" % [str(got), str(want)]])
