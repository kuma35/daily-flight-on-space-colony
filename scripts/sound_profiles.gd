extends RefCounted
## Sound tables: engine kinds and gun kinds -> WAV names and pitch/volume ranges.
##
## JP: 効果音の表(2026-12-05。`SPECS/sound.md`)。機体の諸元(`data/aircraft/<id>.json`)の `"sound"` が、ここの名前を指す:
##   "sound": {"engine": "jet_f16", "afterburner": true, "stall_horn": true, "gun": "m61"}
## 機体を足すときは、諸元に `"sound"` を書き、新しい音色が要るなら、ここと `tools/gen_sfx.py` に足す。
## `class_name` は付けない(`--script` の検査で認識されないため)。使う側は preload する。

## エンジンの種類。loop = ループの WAV、pitch = スロットル 0 → 1 のピッチ、db = 同じく音量(dB)、
## spool = 回転の追従の時定数(s。ジェットは遅く、レシプロは速い)、
## rotor = ヘリのロータの音(無ければ "")。
const ENGINES := {
	"jet_f16": {"loop": "jet_f16", "pitch": Vector2(0.55, 1.35), "db": Vector2(-16.0, -5.0), "spool": 1.6, "rotor": ""},
	"jet_f4ej": {"loop": "jet_f4ej", "pitch": Vector2(0.55, 1.30), "db": Vector2(-15.0, -4.0), "spool": 1.8, "rotor": ""},
	"radial_a6m": {"loop": "radial_a6m", "pitch": Vector2(0.45, 1.25), "db": Vector2(-15.0, -5.0), "spool": 0.5, "rotor": ""},
	"v8_spad13": {"loop": "v8_spad13", "pitch": Vector2(0.45, 1.20), "db": Vector2(-15.0, -5.0), "spool": 0.5, "rotor": ""},
	"turbine_uh1j": {"loop": "turbine_uh1j", "pitch": Vector2(0.80, 1.10), "db": Vector2(-18.0, -10.0), "spool": 1.2, "rotor": "rotor_uh1j"},
}
## アフターバーナーの重ね(スロットルが軍用推力 MIL_THROTTLE を超えた分で、音量を上げる)。
const AFTERBURNER := {"loop": "afterburner", "db": Vector2(-24.0, -3.0)}
## 諸元に `"sound"` が無い機体の既定。
const DEFAULT := {"engine": "jet_f16", "afterburner": false, "stall_horn": false, "gun": "m61"}

## ゲームの GUN の種類。start → loop → end の 3 つの WAV。
const GUNS := {
	"m61": {"start": "gun_m61_start", "loop": "gun_m61_loop", "end": "gun_m61_end", "db": -4.0},
	"a6m": {"start": "gun_a6m_start", "loop": "gun_a6m_loop", "end": "gun_a6m_end", "db": -4.0},
	"ww1": {"start": "gun_ww1_start", "loop": "gun_ww1_loop", "end": "gun_ww1_end", "db": -5.0},
}
const DEFAULT_GUN := "m61"


## 機体の諸元(Dictionary)から、音の設定(DEFAULT で補ったもの)。
static func of_spec(spec: Dictionary) -> Dictionary:
	var out := DEFAULT.duplicate()
	var s: Variant = spec.get("sound", {})
	if typeof(s) == TYPE_DICTIONARY:
		for k in s:
			out[k] = s[k]
	if not ENGINES.has(str(out["engine"])):
		push_warning("知らないエンジンの音: %s(既定に戻す)" % out["engine"])
		out["engine"] = DEFAULT["engine"]
	if not GUNS.has(str(out["gun"])):
		push_warning("知らない GUN の音: %s(既定に戻す)" % out["gun"])
		out["gun"] = DEFAULT_GUN
	return out
