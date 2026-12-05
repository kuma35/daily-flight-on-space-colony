extends SceneTree
## Checks data/aircraft/*.json against F16Flight's variables.
##
## JP: 機種の諸元の検査。f16.json の値が F16Flight の既定値と同じこと(F-16 の振る舞いが変わらない)と、
## 各機種の諸元が、読める・数値のキーが F16Flight の変数名に対応している(綴りの誤りが、黙って無視されない)ことを確かめる。
## 実行: godot4 --headless --path . --script res://tools/checks/aircraft_spec_check.gd

const Spec = preload("res://scripts/aircraft_spec.gd")
const Flight = preload("res://scripts/f16_flight.gd")
const NON_FLIGHT_KEYS := ["name", "label", "length_m", "aero", "thrust", "visual", "_comment", "aero_simple", "wheels", "hard_points", "fcs", "direct_vref", "aoa_band_low", "aoa_band_high", "test_v_rot", "test_pitch_deg", "nz_max", "nz_min", "alpha_max", "alpha_min", "roll_rate_max", "dh_rate_max", "gear_fixed", "ground_visual_level", "hud", "rotors", "heli_pitch_max", "heli_roll_max", "heli_yaw_rate", "test_land_speed", "visual_offset", "gear_draw", "prop", "_hard_points_note", "sound"]

var _failed := 0


func _initialize() -> void:
	var names := Spec.list_names()
	_expect("機種の諸元が 1 つ以上ある", names.size() >= 1)
	for n in names:
		var spec: Dictionary = Spec.load_spec(n)
		_expect("%s: 読める・name がファイル名と同じ" % n, not spec.is_empty() and spec.get("name", "") == n)
		var probe = Flight.new(null)
		var vars := {}
		for p in probe.get_property_list():
			vars[String(p["name"])] = true
		for key in spec:
			if key in NON_FLIGHT_KEYS:
				continue
			_expect("%s: キー %s は F16Flight の数値の変数" % [n, key], vars.has(String(key).to_upper()) and typeof(spec[key]) == TYPE_FLOAT)
	# f16.json = 既定値
	var f16: Dictionary = Spec.load_spec("f16")
	var def = Flight.new(null)
	var applied = Flight.new(null, f16)
	for key in f16:
		if key in NON_FLIGHT_KEYS:
			continue
		var up := String(key).to_upper()
		_expect("f16: %s が既定値と同じ(%s)" % [key, str(def.get(up))], is_equal_approx(float(def.get(up)), float(applied.get(up))) and float(def.get(up)) == float(f16[key]))
	# 適用で値が変わる(別の質量)
	var other = Flight.new(null, {"mass": 1234.0})
	_expect("apply_spec で質量が変わる", other.MASS == 1234.0)
	var navy = Flight.new(null, {"hard_landing_sink": 7.0, "hard_landing_sink_relaxed": 9.0})
	_expect("機種ごとの沈下速度の上限(空母機は大きい)が、Flight の現在の上限になる", navy.hard_landing_sink == 7.0 and navy.HARD_LANDING_SINK_RELAXED == 9.0)
	_expect("既定は F-16(4.5 / 6.0)", def.hard_landing_sink == 4.5 and def.HARD_LANDING_SINK_RELAXED == 6.0)
	_test_availability()
	print("機種の諸元チェック: %s" % ("OK" if _failed == 0 else "NG(%d 件)" % _failed))
	quit(0 if _failed == 0 else 1)


func _expect(label: String, ok: bool) -> void:
	print("  %s %s" % ["OK" if ok else "NG", label])
	if not ok:
		_failed += 1


## 追加の機種が選べる条件: 飛行データ(諸元の json)と外観(visual のフォルダにモデル)の両方。どちらかが無ければ false。
func _test_availability() -> void:
	var tmp := "user://aircraft_spec_check"
	DirAccess.make_dir_recursive_absolute(tmp + "/specs")
	DirAccess.make_dir_recursive_absolute(tmp + "/models/v_f4")
	var real_dir: String = Spec.dir
	var real_models: String = Spec.AircraftVisual.models_dir
	Spec.dir = tmp + "/specs/"
	Spec.AircraftVisual.models_dir = tmp + "/models"
	var f := FileAccess.open(tmp + "/specs/f4ej.json", FileAccess.WRITE)
	f.store_string('{"name": "f4ej", "visual": "v_f4", "mass": 12000.0}')
	f.close()
	_expect("データ(諸元)はあるが外観が無い → 選べない", not Spec.is_available("f4ej"))
	var m := FileAccess.open(tmp + "/models/v_f4/model.glb", FileAccess.WRITE)
	m.store_string("x")
	m.close()
	_expect("諸元と外観が揃った → 選べる", Spec.is_available("f4ej"))
	_expect("外観はあるが諸元が無い機種(零戦)→ 選べない", not Spec.is_available("a6m"))
	DirAccess.remove_absolute(tmp + "/models/v_f4/model.glb")
	_expect("外観を消すと、選べない", not Spec.is_available("f4ej"))
	DirAccess.remove_absolute(tmp + "/specs/f4ej.json")
	DirAccess.remove_absolute(tmp + "/models/v_f4")
	DirAccess.remove_absolute(tmp + "/models")
	DirAccess.remove_absolute(tmp + "/specs")
	DirAccess.remove_absolute(tmp)
	Spec.dir = real_dir
	Spec.AircraftVisual.models_dir = real_models
