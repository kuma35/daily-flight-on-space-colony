extends RefCounted
## The LOD2 buildings whose collision the user split into boxes (user://lod2_colliders.cfg).
##
## JP: 衝突判定を、複数の直方体に分けた LOD2 の建物の記録(2026-11-21。ユーザー指示)。個人の設定なのでリポジトリの外(`user://`)。
## 形式: 地形のフォルダ名ごとの節。`count` = その地形の建物の数(buildings.f32 の行数。合わないと、その地形の記録は無視する)。
## 行ごとに 3 つのキー: `b<行>` = 箱(建物の箱の座標系。「x0,x1,z0,z1,h」を「;」でつなぐ。格子にそろえた、寄せる前の箱)、
## `i<行>` = 外に面した壁を内側へ寄せる量(m)、`p<行>` = 分割の細かさの番号(0 大雑把・1 粗い・2 標準・3 細かい。J で切り替えた値を覚える)、
## `w<行>` = 箱の座標系の向き(度。LOD2 のホルダーの座標系を、y 軸まわりにこれだけ回す。建物の向き)、
## `m<行>` = 分け方(0 = 屋根の高さの段で分割、1 = 内接長方形、2 = 輪郭の凸多角柱。無ければ、箱のキーから決まる)。方式 2 の部品は `q<行>` に書く: 「高さ:x,z,外周;…」を「|」でつなぐ(頂点は反時計回り、外周 1 = その頂点から次の頂点への辺が底面の外周)。方式 1 の箱は、`b<行>` の代わりに `o<行>`(向きつき)に書く:
## 「cx,cz,hw,hd,θ度,h」を「;」でつなぐ(メッシュの座標系。中心の x・z、半幅、半奥行き、幅の向き = (cos θ, 0, sin θ)、高さ)。
##
##   [hamamatsu]
##   count=1800
##   b166="0,40,0,6,13;0,10,6,30,13;10,20,6,16,100"
##   i166=1.5
##   p166=1
##   w166=-31.6
##
## **箱そのものを保存する**(分割のアルゴリズムを後で変えても、結果が変わらない。手で書き換えて、箱を直すこともできる)。
## `class_name` は付けない(`--script` の検査で認識されないため)。使う側は preload する。

## 保存先。検査が差し替えられるよう、変数にしてある。
static var path := "user://lod2_colliders.cfg"


## 地形 land の記録。行番号 → {boxes: Array([x0, x1, z0, z1, h]), inset: float, preset: int}。count が合わない・記録が無い・書式の誤りは空(警告)。
static func load_land(land: String, count: int) -> Dictionary:
	var out := {}
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK or not cfg.has_section(land):
		return out
	var saved := int(cfg.get_value(land, "count", -1))
	if saved != count:
		push_warning("LOD2 の衝突判定の記録(%s。建物 %d 棟のとき)は、今の地形(%d 棟)と合わないので、使わない" % [land, saved, count])
		return out
	for key: String in cfg.get_section_keys(land):
		if (not key.begins_with("b") and not key.begins_with("o") and not key.begins_with("q")) or not key.substr(1).is_valid_int():
			continue
		var row := int(key.substr(1))
		if row < 0 or row >= count:
			continue
		var default_method := 2 if key.begins_with("q") else (1 if key.begins_with("o") else 0)
		var method := clampi(int(cfg.get_value(land, "m%d" % row, default_method)), 0, 2)
		if method != default_method:
			continue                                      # 方式と、箱のキー(b / o / q)が合わない記録は、飛ばす
		var text := str(cfg.get_value(land, key, ""))
		var boxes: Array = parse_pieces(text) if method == 2 else (parse_oriented(text) if method == 1 else parse_boxes(text))
		if boxes.is_empty():
			continue
		out[row] = {
			"method": method,
			"boxes": boxes,
			"inset": clampf(float(cfg.get_value(land, "i%d" % row, 1.5)), 0.0, 6.0),       # 上限は ColonyProps.COLLIDER_INSET_MAX
			"preset": clampi(int(cfg.get_value(land, "p%d" % row, 0)), 0, 3),
			"yaw": deg_to_rad(float(cfg.get_value(land, "w%d" % row, 0.0))),
		}
	return out


## 地形 land の記録を保存する(entries は load_land と同じ形)。空なら、その地形の節を消す。
## 他の地形・書式の誤りのあるファイルは、上書きしない(false を返す)。
static func save_land(land: String, entries: Dictionary, count: int) -> bool:
	var cfg := ConfigFile.new()
	if FileAccess.file_exists(path) and cfg.load(path) != OK:
		push_warning("%s を読めない(書式の誤り?)。上書きしない" % path)
		return false
	if cfg.has_section(land):
		var old_count := int(cfg.get_value(land, "count", -1))
		if old_count != count and old_count >= 0:
			# 建物の数が違う(地形を作り直した)記録は、消さずに別の節へ退避する(`tools/plateau/remap_rows.py` で付け替えられるように)
			var keep := "%s@%d" % [land, old_count]
			if not cfg.has_section(keep):
				for key in cfg.get_section_keys(land):
					cfg.set_value(keep, key, cfg.get_value(land, key))
		cfg.erase_section(land)
	if not entries.is_empty():
		cfg.set_value(land, "count", count)
		var rows := entries.keys()
		rows.sort()
		for row in rows:
			var e: Dictionary = entries[row]
			var method := int(e.get("method", 0))
			if method == 2:
				cfg.set_value(land, "q%d" % int(row), format_pieces(e["boxes"]))
				cfg.set_value(land, "m%d" % int(row), 2)
			elif method == 1:
				cfg.set_value(land, "o%d" % int(row), format_oriented(e["boxes"]))
				cfg.set_value(land, "m%d" % int(row), 1)
			else:
				cfg.set_value(land, "b%d" % int(row), format_boxes(e["boxes"]))
			cfg.set_value(land, "i%d" % int(row), snappedf(float(e.get("inset", 1.5)), 0.01))
			cfg.set_value(land, "p%d" % int(row), int(e.get("preset", 0)))
			cfg.set_value(land, "w%d" % int(row), snappedf(rad_to_deg(float(e.get("yaw", 0.0))), 0.01))
	return cfg.save(path) == OK


## 輪郭方式(方式 2)の部品 [{verts: Array(Vector2), outer: Array(bool), h: float}] → 文字列。部品は「|」、頂点は「;」、頂点は「x,z,外周(1 / 0)」。部品の先頭は「高さ:」。
static func format_pieces(pieces: Array) -> String:
	var out: PackedStringArray = []
	for pc: Dictionary in pieces:
		var vs: PackedStringArray = []
		for i in (pc["verts"] as Array).size():
			var v: Vector2 = pc["verts"][i]
			vs.append("%s,%s,%d" % [_num(v.x), _num(v.y), 1 if bool(pc["outer"][i]) else 0])
		out.append("%s:%s" % [_num(float(pc.get("h", 0.0))), ";".join(vs)])
	return "|".join(out)


## 文字列 → 部品の配列。壊れた部品(数でない・頂点が 3 つ未満・高さが 0 以下)は飛ばす。頂点は反時計回りを前提にする(時計回りなら、逆にする)。
static func parse_pieces(text: String) -> Array:
	var out: Array = []
	for token in text.split("|", false):
		var head := token.split(":")
		if head.size() != 2 or not head[0].strip_edges().is_valid_float():
			continue
		var h := float(head[0])
		var verts: Array = []
		var outer: Array = []
		var ok := h > 0.0
		for vt in head[1].split(";", false):
			var f := vt.split(",")
			if f.size() != 3 or not f[0].strip_edges().is_valid_float() or not f[1].strip_edges().is_valid_float() or not f[2].strip_edges().is_valid_int():
				ok = false
				break
			verts.append(Vector2(float(f[0]), float(f[1])))
			outer.append(int(f[2]) != 0)
		if not ok or verts.size() < 3 or verts.size() > 8:
			continue
		var area := 0.0
		for i in verts.size():
			var a: Vector2 = verts[i]
			var b: Vector2 = verts[(i + 1) % verts.size()]
			area += a.x * b.y - b.x * a.y
		if absf(area) < 0.1:
			continue
		if area < 0.0:                                    # 時計回りは、反時計回りにする(辺の外周の印は、辺 i = 頂点 i → i + 1 なので、並べ替えに合わせる)
			verts.reverse()
			outer.reverse()
			outer.push_back(outer.pop_front())
		out.append({"verts": verts, "outer": outer, "h": h})
	return out


## 向きつきの箱 [cx, cz, hw, hd, θ(ラジアン), h] の配列 → 文字列(θ は度)。
static func format_oriented(boxes: Array) -> String:
	var parts: PackedStringArray = []
	for b: Array in boxes:
		parts.append("%s,%s,%s,%s,%s,%s" % [_num(b[0]), _num(b[1]), _num(b[2]), _num(b[3]), _num(rad_to_deg(float(b[4]))), _num(b[5])])
	return ";".join(parts)


## 文字列 → 向きつきの箱の配列。壊れた箱(数でない・半幅・半奥行き・高さが 0 以下)は飛ばす。
static func parse_oriented(text: String) -> Array:
	var out: Array = []
	for token in text.split(";", false):
		var f := token.split(",")
		if f.size() != 6:
			continue
		var ok := true
		for v in f:
			if not v.strip_edges().is_valid_float():
				ok = false
		if not ok:
			continue
		var b := [float(f[0]), float(f[1]), float(f[2]), float(f[3]), deg_to_rad(float(f[4])), float(f[5])]
		if b[2] > 0.0 and b[3] > 0.0 and b[5] > 0.0:
			out.append(b)
	return out


## 箱の配列 → 文字列。
static func format_boxes(boxes: Array) -> String:
	var parts: PackedStringArray = []
	for b: Array in boxes:
		parts.append("%s,%s,%s,%s,%s" % [_num(b[0]), _num(b[1]), _num(b[2]), _num(b[3]), _num(b[4])])
	return ";".join(parts)


## 文字列 → 箱の配列。壊れた箱(数でない・x1 ≤ x0・z1 ≤ z0・高さ ≤ 0)は飛ばす。
static func parse_boxes(text: String) -> Array:
	var out: Array = []
	for token in text.split(";", false):
		var f := token.split(",")
		if f.size() != 5:
			continue
		var ok := true
		for v in f:
			if not v.strip_edges().is_valid_float():
				ok = false
		if not ok:
			continue
		var b := [float(f[0]), float(f[1]), float(f[2]), float(f[3]), float(f[4])]
		if b[1] > b[0] and b[3] > b[2] and b[4] > 0.0:
			out.append(b)
	return out


static func _num(v: float) -> String:
	return str(snappedf(v, 0.001))
