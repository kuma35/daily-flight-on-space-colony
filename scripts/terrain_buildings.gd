extends RefCounted
## Accent buildings placed on the terrain sector (a few hundred boxes).
##
## JP: 地形のセクタに置く建物(アクセント。網羅しない。SPEC.md の D3)。`tools/plateau/bldg_to_strip.py` が作る
## `buildings.f32` を読み、配置(底の中心・上向き・幅の向き・大きさ)を計算する。
## 描画と衝突の判定データへの積み込みは `colony_props.gd` が行う。
##
## データは `user://terrain/<名前>/buildings.f32`(リポジトリには入れない。PLATEAU 由来で、出典は CREDITS.md。
## `INQUIRY-LICENSE.md` §6.5)。ファイルが無ければ建物なし。
## `buildings.json`(ツールが書く。向き・k・高度 0・帯の中心、または片の位置)があれば、地形の meta.json と合っているかを確かめる
## (帯を作り直したのに古い建物を読むと、浮く・埋まる)。
## 形式: little-endian の float32、1 棟 STRIDE 個: [a(軸方向 m)、θ(度。セクタの中心から。スピンワードが正)、
## 床からの高さ m(箱の底)、幅 m(軸方向に近い辺)、奥行き m、高さ m、yaw(度。幅の辺が軸方向となす角。スピンワード側へ回るのが正)、
## 元の番号、足跡内の高さの差 m]。
## `class_name` は付けない(`--script` の検査で認識されないため)。

const STRIDE := 9
## 箱の底を下へ延ばす量の範囲(m)。斜面で浮かないように、フットプリント内の高さの差だけ延ばす(めり込ませる)。
## SINK_MAX は、2026-11-10 に 6 → 15 m へ(試験。斜面の建物の扱い「案 4: めり込ませる」。ユーザー指示)。倉敷の斜面の建物は段差 12 m 以下がほとんど。
## 元に戻すなら 6.0(段差 6 m 超の建物は、低い側が浮く)。
const SINK_MIN := 1.0
const SINK_MAX := 15.0

var data := PackedFloat32Array()


## 棟数。
func count() -> int:
	return data.size() / STRIDE


## ディレクトリの buildings.f32 を読む。無い・壊れているときは false(壊れているときは理由を警告に出す)。
func load(dir: String, terrain_meta := {}) -> bool:
	if not _matches_strip(dir, terrain_meta):
		return false
	var path := dir.path_join("buildings.f32")
	if not FileAccess.file_exists(path):
		return false
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.size() == 0 or bytes.size() % (STRIDE * 4) != 0:
		push_warning("建物のデータの大きさが 1 棟 %d バイトの倍数でない: %s(%d バイト)" % [STRIDE * 4, path, bytes.size()])
		return false
	var values := bytes.to_float32_array()
	for v in values:
		if not is_finite(v):
			push_warning("建物のデータに非有限の値がある: %s" % path)
			return false
	data = values
	return true


## buildings.json と地形の meta.json が合っているか。どちらかが無ければ合っているとみなす。
func _matches_strip(dir: String, terrain_meta: Dictionary) -> bool:
	var jp := dir.path_join("buildings.json")
	if terrain_meta.is_empty() or not FileAccess.file_exists(jp):
		return true
	var b = JSON.parse_string(FileAccess.get_file_as_string(jp))
	if typeof(b) != TYPE_DICTIONARY:
		push_warning("建物の buildings.json が読めない: %s" % jp)
		return false
	var ok := false
	if b.has("segments") or terrain_meta.has("segments"):   # 区間つきの帯(strip_segments.py): 区間の中心・向き・長さが同じか
		var bs = b.get("segments", [])
		var ts = terrain_meta.get("segments", [])
		ok = bs is Array and ts is Array and bs.size() == ts.size() and bs.size() > 0
		if ok:
			for i in bs.size():
				ok = ok and bs[i] is Dictionary and ts[i] is Dictionary
				if not ok:
					break
				var bc2 = bs[i].get("center_grid_m", [])
				var tc2 = ts[i].get("center_grid_m", [])
				ok = bc2 is Array and tc2 is Array and bc2.size() == 2 and tc2.size() == 2 \
					and absf(float(bc2[0]) - float(tc2[0])) < 1.0 and absf(float(bc2[1]) - float(tc2[1])) < 1.0 \
					and absf(float(bs[i].get("bearing_deg", -1.0)) - float(ts[i].get("bearing_deg", -2.0))) < 1e-3 \
					and absf(float(bs[i].get("length_m", -1.0)) - float(ts[i].get("length_m", -2.0))) < 1.0
	elif b.has("pieces") or terrain_meta.has("pieces"):      # 片ごとの帯(strip_pieces.py): 片の東の縁・北端が同じか
		var bp = b.get("pieces", [])
		var tp = terrain_meta.get("pieces", [])
		ok = bp is Array and tp is Array and bp.size() == tp.size() and bp.size() > 0
		if ok:
			for i in bp.size():
				ok = ok and bp[i] is Dictionary and tp[i] is Dictionary and absf(float(bp[i].get("piece_east", -1.0)) - float(tp[i].get("piece_east", -2.0))) < 1.0 \
					and absf(float(bp[i].get("y_top", -1.0)) - float(tp[i].get("y_top", -2.0))) < 1.0
	else:
		var bc = b.get("strip_center_grid_m", [])
		var tc = terrain_meta.get("strip_center_grid_m", [])
		ok = bc is Array and tc is Array and bc.size() == 2 and tc.size() == 2 \
			and absf(float(bc[0]) - float(tc[0])) < 1.0 and absf(float(bc[1]) - float(tc[1])) < 1.0
	for key in ["bearing_deg", "k_m", "zero_elevation_m"]:
		ok = ok and b.has(key) and terrain_meta.has(key) and absf(float(b[key]) - float(terrain_meta[key])) < 1e-3
	# JP: 地形の貼り付け方(plane = 平面、cylinder = 円筒に沿わせる)も同じか。キーが無いものは plane とみなす(古いデータ)
	ok = ok and str(b.get("terrain_mapping", "plane")) == str(terrain_meta.get("terrain_mapping", "plane"))
	if not ok:
		push_warning("建物が、地形の帯と合わない(向き・k・高度 0・中心のどれかが違う)。bldg_to_strip.py を、今の帯で作り直す: %s" % jp)
	return ok


## 配列から設定する(検査用)。
func set_data(p_data: PackedFloat32Array) -> void:
	data = p_data


## 建物 i の軸方向の位置(m)。塊分けに使う。
func axial_of(i: int) -> float:
	return data[i * STRIDE]


## 建物 i の配置を返す。physics は `ColonyPhysics`(autoload)、center_deg は地形のセクタの中心の角度(度)。
## 戻り値: {base: 底の中心(世界座標)、up: 上向き、right: 幅の向き(単位)、depth_dir: 奥行きの向き(right × up)、
## width, depth, height, sink(箱の底を下へ延ばす量)}。
func placement(physics: Node, center_deg: float, i: int) -> Dictionary:
	var o := i * STRIDE
	var axial := data[o]
	var angle := center_deg + data[o + 1]
	var floor_h := data[o + 2]
	var tf: Transform3D = physics.surface_transform(angle, axial, floor_h)
	var up: Vector3 = tf.basis.y
	var spin: Vector3 = tf.basis.x                  # 円周方向(スピンワードが正)
	var along: Vector3 = -tf.basis.z                # 軸方向(+X)
	var yaw := deg_to_rad(data[o + 6])
	var right := (along * cos(yaw) + spin * sin(yaw)).normalized()
	return {
		"base": tf.origin, "up": up, "right": right, "depth_dir": right.cross(up),
		"width": data[o + 3], "depth": data[o + 4], "height": data[o + 5],
		"sink": clampf(data[o + 8], SINK_MIN, SINK_MAX),
	}
