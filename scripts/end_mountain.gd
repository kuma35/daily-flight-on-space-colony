extends RefCounted
## エンド(北・南)の半球に貼る山。`tools/endcap/mountain_to_endcap.py` が作る `user://endcap/<north|south>/` を読む。
## 面(半球への貼り方・メッシュ・衝突)は `end_dome.gd`。ここは、データの読み込みと、標高・凹凸の引き方だけ。
##
## データ(`meta.json` `height.f32` `photo.webp`):
##   - height.f32: float32 (n_phi, n_d)。行 = θ(北 0°・東回り。i·360/n_phi)、列 = d(= k·ρ。ρ は山頂からの水平距離)。値 = 高度 a(m)。
##   - コロニーの角度 φ = θ + phi0(`meta.json` の `phi0_deg`。どの陸にどの面を向けるかの設定 `face` から決まる。`--set-face` で変えられる)。
## データが無ければ、読み込みは null を返す(エンドは、山の無い半球)。
## 仕様の章: SPECS/end-mountain.md

var side := "south"
var meta: Dictionary = {}
var n_phi := 0
var n_d := 0
var d_step := 10.0
var phi0_deg := 0.0
var k := 1.0
var tex_half := 1.0
## 麓の平均半径(m。実の山の水平距離)。半球に貼るときの縮尺を決める。
var foot_radius := 1.0
## 高度 a(m)。添字 = phi_index * n_d + d_index
var heights := PackedFloat32Array()
## 同じ距離(列)の、全方位の平均の高度(m)。凹凸 = 高度 − 平均。
var mean_by_d := PackedFloat32Array()
var dir := ""


## `dir`(`user://endcap/south` など)から読む。データが無い・壊れていれば null。
static func load_dir(path: String, which: String):
	var meta_path := path.path_join("meta.json")
	var height_path := path.path_join("height.f32")
	if not FileAccess.file_exists(meta_path) or not FileAccess.file_exists(height_path):
		return null
	var m = JSON.parse_string(FileAccess.get_file_as_string(meta_path))
	if typeof(m) != TYPE_DICTIONARY:
		push_warning("エンドの山の meta.json が読めない: %s" % meta_path)
		return null
	for key in ["n_phi", "n_d", "d_step_m", "phi0_deg", "k", "tex_half_m", "rho_f_mean_m"]:
		if not m.has(key):
			push_warning("エンドの山の meta.json に「%s」が無い: %s" % [key, meta_path])
			return null
	if int(m["n_phi"]) < 2 or int(m["n_phi"]) % 2 != 0 or int(m["n_d"]) < 2 or float(m["d_step_m"]) <= 0.0 or float(m["k"]) <= 0.0 or float(m["tex_half_m"]) <= 0.0 or float(m["rho_f_mean_m"]) <= 0.0:
		push_warning("エンドの山の meta.json の値が正しくない(n_phi は 2 以上の偶数、n_d は 2 以上、d_step_m・k・tex_half_m・rho_f_mean_m は正): %s" % meta_path)
		return null
	var self_script: GDScript = load("res://scripts/end_mountain.gd")
	var em = self_script.new()
	em.side = which
	em.dir = path
	em.meta = m
	em.n_phi = int(m["n_phi"])
	em.n_d = int(m["n_d"])
	em.d_step = float(m["d_step_m"])
	em.phi0_deg = float(m["phi0_deg"])
	em.k = float(m["k"])
	em.tex_half = float(m["tex_half_m"])
	var bytes := FileAccess.get_file_as_bytes(height_path)
	if bytes.size() != em.n_phi * em.n_d * 4:
		push_warning("エンドの山の height.f32 の大きさが meta.json と合わない: %s" % height_path)
		return null
	em.foot_radius = float(m["rho_f_mean_m"])
	em.set_heights(bytes.to_float32_array())
	return em


## 高さの表を入れて、距離ごとの平均を作る。
func set_heights(values: PackedFloat32Array) -> void:
	heights = values
	mean_by_d.resize(n_d)
	for j in n_d:
		var sum := 0.0
		for i in n_phi:
			sum += heights[i * n_d + j]
		mean_by_d[j] = sum / float(n_phi)


## 山の高度 a(m)。角度 φ(度)・d(= k·ρ)。範囲の外(d < 0・d が最大より遠い)は 0。θ 方向は線形補間。
func altitude_at(angle_deg: float, d: float) -> float:
	if d < 0.0:
		return 0.0
	var fd := d / d_step
	if fd >= float(n_d - 1):
		return 0.0
	var theta := fposmod(angle_deg - phi0_deg, 360.0)
	var fp := theta / 360.0 * float(n_phi)
	var i0 := int(floorf(fp)) % n_phi
	var i1 := (i0 + 1) % n_phi
	var tp: float = fp - floorf(fp)
	var j0 := int(floorf(fd))
	var td: float = fd - float(j0)
	var a00 := heights[i0 * n_d + j0]
	var a01 := heights[i0 * n_d + j0 + 1]
	var a10 := heights[i1 * n_d + j0]
	var a11 := heights[i1 * n_d + j0 + 1]
	return lerpf(lerpf(a00, a01, td), lerpf(a10, a11, td), tp)


## 角度 φ(度)・山頂からの水平距離 rho(m)の、凹凸(m): 同じ距離の全方位の平均との差。データの範囲の外は 0。
func relief(angle_deg: float, rho: float) -> float:
	var d := rho * k
	var fd := d / d_step
	if d < 0.0 or fd >= float(n_d - 1):
		return 0.0
	var j0 := int(floorf(fd))
	return altitude_at(angle_deg, d) - lerpf(mean_by_d[j0], mean_by_d[j0 + 1], fd - float(j0))


func load_photo() -> Image:
	var p := dir.path_join("photo.webp")
	if not FileAccess.file_exists(p):
		return null
	var img := Image.load_from_file(p)
	if img == null or img.is_empty():
		push_warning("エンドの山の写真が読めない: %s" % p)
		return null
	return preload("res://scripts/terrain_field.gd").shrink_photo(img)
