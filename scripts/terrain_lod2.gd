extends RefCounted
## Detailed (LOD2) meshes that replace a few boxes of the terrain buildings.
##
## JP: 地形の建物のうち、ユーザーが指定した数棟を、箱から LOD2 の形状+テクスチャに差し替える
## (SPECS/terrain-godot.md の「建物の足切りの例外と LOD2」)。`tools/plateau/lod2_to_strip.py` が作る
## `<地形のフォルダ>/lod2/lod2.json`(と jpg)を読む。無ければ全部箱のまま。
## 衝突判定・屋根の地面は箱のまま(`colony_props.gd`)。見た目だけを差し替える。
## メニューの「建物の詳細(LOD2)」(`UiState.building_detail`)で、箱へ戻せる。
##
## データは `user://terrain/<名前>/lod2/`(リポジトリには入れない。PLATEAU 由来で、再配布の条件を問い合わせ中。
## `INQUIRY-LICENSE.md` §6.5)。
## `class_name` は付けない(`--script` の検査で認識されないため)。

## 個別調整 sink_m の上限(m)。
const SINK_M_MAX := 40.0
## 箱の位置と合っているかの許容(m)。buildings.f32 を作り直すと、行がずれる。
const TOLERANCE_M := 0.5

## 読み込んだ建物。要素 = {row, name, parts: [{mesh: ArrayMesh, texture: Texture2D or null, glow: Texture2D or null}]}。
## glow = 夜の発光に使う、明暗だけの(グレースケールの)テクスチャ。発光の色は箱と同じクリーム色にして、画像の明暗だけを残す。
var buildings: Array = []
## 差し替える建物の行(buildings.f32 の行)の集合。{row: true}。
var rows := {}


func count() -> int:
	return buildings.size()


## dir/lod2.json を読む。table は `terrain_buildings.gd`(行の位置が合っているかを確かめる)。無い・壊れているときは false。
func load(dir: String, table) -> bool:
	var jp := dir.path_join("lod2.json")
	if not FileAccess.file_exists(jp):
		return false
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(jp))
	if not (parsed is Dictionary) or not (parsed.get("buildings") is Array):
		push_warning("LOD2 の lod2.json が読めない: %s" % jp)
		return false
	var cache := {}                                     # 画像のファイル名 → Texture2D(同じ画像を共有)
	for b in parsed["buildings"]:
		if not (b is Dictionary) or not _row_matches(b, table) or rows.has(int(b["row"])):
			push_warning("LOD2 の建物が、buildings.f32 の行と合わない(作り直しが要る): %s" % str(b.get("name", "?") if b is Dictionary else "?"))
			continue
		var parts := []
		for p in b.get("parts", []):
			var mesh := _make_mesh(p)
			if mesh == null:
				continue
			var tex: Dictionary = _textures(dir, str(p.get("image", "")), cache)
			parts.append({"mesh": mesh, "texture": tex["color"], "glow": tex["glow"]})
		if parts.is_empty():
			continue
		var entry := {"row": int(b["row"]), "name": str(b.get("name", "")), "parts": parts}
		if b.has("sink_m"):
			if typeof(b["sink_m"]) == TYPE_FLOAT or typeof(b["sink_m"]) == TYPE_INT:
				var raw := float(b["sink_m"])
				entry["sink_m"] = clampf(raw, 0.0, SINK_M_MAX)                   # 個別調整: 底を下げる量(m)
				if raw < 0.0 or raw > SINK_M_MAX:
					push_warning("LOD2 の sink_m が範囲(0〜%d m)の外なので丸めた: %s = %s" % [int(SINK_M_MAX), str(b.get("name", "?")), str(raw)])
			else:
				push_warning("LOD2 の sink_m が数値でないので無視する(規則の値を使う): %s" % str(b.get("name", "?")))
		buildings.append(entry)
		rows[int(b["row"])] = true
	return not buildings.is_empty()


func _row_matches(b: Dictionary, table) -> bool:
	if not (b.has("row") and b.has("a") and b.has("width")):
		return false
	for key in ["row", "a", "width"]:
		if typeof(b[key]) != TYPE_FLOAT and typeof(b[key]) != TYPE_INT:
			return false
	var row := int(b["row"])
	if row < 0 or row >= table.count():
		return false
	var o: int = row * table.STRIDE
	return absf(float(b["a"]) - table.data[o]) < TOLERANCE_M and absf(float(b["width"]) - table.data[o + 3]) < TOLERANCE_M


func _make_mesh(p: Dictionary) -> ArrayMesh:
	var pos: Array = p.get("positions", [])
	var uvs: Array = p.get("uvs", [])
	var idx: Array = p.get("indices", [])
	if pos.size() < 9 or pos.size() % 3 != 0 or uvs.size() != pos.size() / 3 * 2 or idx.size() < 3 or idx.size() % 3 != 0:
		return null
	for list in [pos, uvs, idx]:
		for v in list:
			if typeof(v) != TYPE_FLOAT and typeof(v) != TYPE_INT:
				return null
	var verts := PackedVector3Array()
	var uv := PackedVector2Array()
	for i in pos.size() / 3:
		verts.append(Vector3(pos[i * 3], pos[i * 3 + 1], pos[i * 3 + 2]))
		uv.append(Vector2(uvs[i * 2], uvs[i * 2 + 1]))
	var indices := PackedInt32Array()
	for v in idx:
		if int(v) < 0 or int(v) >= verts.size():
			return null
		indices.append(int(v))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = _normals(verts, indices)
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## 頂点の法線(外向き)。面ごとに頂点が別なので、面の法線がそのまま付く(辺は硬い)。
## 三角形は外向きが時計回り(Godot の表)なので、外向きの法線 = (c − a) × (b − a)。
func _normals(verts: PackedVector3Array, indices: PackedInt32Array) -> PackedVector3Array:
	var normals := PackedVector3Array()
	normals.resize(verts.size())
	for t in indices.size() / 3:
		var a := indices[t * 3]
		var b := indices[t * 3 + 1]
		var c := indices[t * 3 + 2]
		var n := (verts[c] - verts[a]).cross(verts[b] - verts[a])       # 長さ = 面積の 2 倍(面積で重みづけして足す)
		normals[a] += n
		normals[b] += n
		normals[c] += n
	for i in normals.size():
		normals[i] = normals[i].normalized() if normals[i].length_squared() > 1e-12 else Vector3.UP
	return normals


## 画像のテクスチャ({color: 色、glow: 明暗だけ})。同じ画像は共有する。画像が無い・読めないときは、どちらも null。
func _textures(dir: String, file: String, cache: Dictionary) -> Dictionary:
	if file == "":
		return {"color": null, "glow": null}
	if cache.has(file):
		return cache[file]
	var result := {"color": null, "glow": null}
	var img := Image.load_from_file(dir.path_join(file.get_file()))
	if img != null:
		var gray: Image = img.duplicate()
		gray.convert(Image.FORMAT_L8)
		gray.generate_mipmaps()
		img.generate_mipmaps()
		result = {"color": ImageTexture.create_from_image(img), "glow": ImageTexture.create_from_image(gray)}
	else:
		push_warning("LOD2 のテクスチャが読めない: %s" % dir.path_join(file))
	cache[file] = result
	return result


## 建物 b(buildings の要素)を置く変換。table は `terrain_buildings.gd`、physics は `ColonyPhysics`。
## 原点 = 箱の底の中心(から SINK だけ下)。x = スピンワード、y = 上、z = −軸方向(箱と同じ座標系。yaw は無し)。
func transform_of(physics: Node, center_deg: float, table, b: Dictionary) -> Transform3D:
	var o: int = int(b["row"]) * table.STRIDE
	var tf: Transform3D = physics.surface_transform(center_deg + table.data[o + 1], table.data[o], table.data[o + 2])
	# JP: 底を下げる量は、箱と同じ(フットプリント内の高さの差。箱の SINK_MIN〜SINK_MAX)。斜面で、低い側が浮かない
	# JP: 個別調整(lod2.json の sink_m。建物の本来の底に合わせるなど)があれば、それを使う。無ければ、箱と同じ規則
	var sink: float = float(b["sink_m"]) if b.has("sink_m") else sink_of(table, int(b["row"]))
	tf.origin -= tf.basis.y * sink
	return tf


## 建物の底を床から下げる量(m)。箱と同じ規則(`terrain_buildings.gd` の placement の sink)。
func sink_of(table, row: int) -> float:
	return clampf(table.data[row * table.STRIDE + 8], table.SINK_MIN, table.SINK_MAX)


## 差し替える建物(行 row)の、実際に底を下げる量(m)。個別調整(sink_m)があればそれ、無ければ箱と同じ規則。
## 衝突・屋根の地面を、見える屋根(LOD2)に合わせるのに使う(`colony_props.gd`)。
func sink_for(table, row: int) -> float:
	for b in buildings:
		if int(b["row"]) == row:
			return float(b["sink_m"]) if b.has("sink_m") else sink_of(table, row)
	return 0.0
