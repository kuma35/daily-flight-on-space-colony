extends SceneTree
## JP: 自動着陸の行列試験(位置・高さ・速さ・向きのずれを振る。「確実に成功する」の定義)。headless で動く。
##
##   godot4 --headless --path . --script res://tools/checks/autoland_matrix_check.gd [-- 36 verbose]
##   AC=a6m godot4 ... (機種の指定。f4ej・a6m・spad13。速さは、F-16 の 80 m/s を基準に、その機種の進入速度の比で掛ける)
##
## 引数: 進入の名前(36 / 18 / 36r / 18r。無ければ全部)・verbose(失敗した件の経過を出す)。

const Sim = preload("res://tools/checks/autoland_sim.gd")

## 開始条件(`f16_scene.gd` の U)の想定: コースとの向きの差が HEADING_MAX 度以内・36 / 18 は、2000 m 以上・70〜110 m/s。27(円周方向)は自動着陸の対象外(2026-11-26)。
const HEADING_MAX := 15.0
var _failed := 0
var _total := 0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var spec := {}
	if OS.get_environment("AC") != "":
		spec = load("res://scripts/aircraft_spec.gd").load_spec(OS.get_environment("AC"))
		print("機種 %s の諸元で実行" % OS.get_environment("AC"))
	var sim = Sim.new(root.get_node("ColonyPhysics"), "real" in args, spec)
	var vs: float = sim.speed_scale()
	var only := ""
	var verbose := false
	for a in args:
		if a == "verbose":
			verbose = true
		elif a == "real":
			pass
		else:
			only = a
	var plan := {
		"36": _matrix_axial(vs),
		"18": _matrix_axial(vs),
		"36r": _matrix_random(2, 30, 2000.0, 70.0 * vs, 110.0 * vs),
		"18r": _matrix_random(3, 30, 2000.0, 70.0 * vs, 110.0 * vs),
	}
	for key in ["36", "18", "36r", "18r"]:
		var name: String = key.trim_suffix("r")
		if only != "" and only != key:
			continue
		print("\n[%s]" % key)
		for c in plan[key]:
			_total += 1
			var r: Dictionary = sim.run(name, c[0], c[1], c[2], c[3], c[4], c[5], false, c[6] if c.size() > 6 else 0.0, c[7] if c.size() > 7 else 5.0)
			var ok: bool = Sim.success(r)
			if not ok:
				_failed += 1
			print("%s along=%.0f 横=%.0f 高=%.0f v=%.0f thr=%.2f 向=%.0f バンク=%.0f ピッチ=%.0f → 接地 %s・TD along %.0f・沈下 %.2f・停止 %s・横 %.1f・墜落 %s %s・最小速度 %.0f・最大迎角 %.1f" % ["OK " if ok else "NG ", c[0], c[1], c[2], c[3], c[4], c[5], c[6] if c.size() > 6 else 0.0, c[7] if c.size() > 7 else 5.0, r["touched"], r["td_along"], r["td_sink"], r["done"], r["lateral"], r["crashed"], r["reason"], r["min_speed"], r["max_alpha"]])
			if not ok and verbose:
				sim.run(name, c[0], c[1], c[2], c[3], c[4], c[5], true, c[6] if c.size() > 6 else 0.0, c[7] if c.size() > 7 else 5.0)
	print("\n自動着陸の行列試験: %s(%d 件中 NG %d 件)" % ["OK" if _failed == 0 else "NG", _total, _failed])
	quit(0 if _failed == 0 else 1)


## 軸方向(36 / 18)。[along, 横, 高さのずれ, 速さ, スロットル, 向きのずれ]
func _matrix_axial(vs: float) -> Array:
	var out: Array = []
	for along in [3000.0, 6000.0]:
		for lat in [-150.0, 0.0, 150.0]:
			for alt in [-30.0, 30.0]:
				out.append([along, lat, alt, 80.0 * vs, 0.25, 0.0])
	for v in [70.0, 100.0, 130.0]:
		out.append([5000.0, 0.0, 0.0, v * vs, 0.1, 0.0])
	return out


## 手で飛んで U を押した状況(開始条件いっぱいまでのずれ): 接地点の手前 along_min〜6 km・横 ±2.4°・高さ ±0.9°・速さ v_min〜v_max・向き ±HEADING_MAX°・バンク ±35°・ピッチ −8〜+15°。決まった乱数。
func _matrix_random(seed_value: int, n: int, along_min: float, v_min: float, v_max: float) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var out: Array = []
	for i in n:
		var along := rng.randf_range(along_min, 6000.0)
		out.append([along, along * tan(deg_to_rad(rng.randf_range(-2.4, 2.4))), along * tan(deg_to_rad(rng.randf_range(-0.9, 0.9))) , rng.randf_range(v_min, v_max), rng.randf_range(0.0, 0.6), rng.randf_range(-HEADING_MAX, HEADING_MAX), rng.randf_range(-35.0, 35.0), rng.randf_range(-8.0, 15.0)])
	return out
