extends RefCounted
## Replay world: interpolates recorded game objects (enemies, missiles, tracers) between frames.
##
## JP: リプレイの、自機以外の再生(SPECS/replay.md R4)。記録のワールド(フレームごとの PackedFloat32Array。
## `GameRange.snapshot()` の REC_* のレコードの列)から、いまの時刻の 1 フレームを作る。
## 敵機・MSL は、隣り合う 2 フレームを id で対応づけて補間する(位置は線形、姿勢は slerp)。曳光弾は、位置 + 速度 × 経過秒。
## MSL の煙は、読み込み時に通し番号ごとの位置の履歴を作り、直近 TRAIL_FRAMES フレームを点にする。
## 描くのは、人形の GameRange(`apply_snapshot`)。爆発は、順方向に越えたフレームのイベントだけ出す(`events_between`)。

const GameRange = preload("res://scripts/game_range.gd")
const Missile = preload("res://scripts/f16_missile.gd")

## 煙の長さ(フレーム数)。生の飛行の煙(TRAIL_MAX 点 × TRAIL_EVERY ステップ = 60 Hz で 5 秒)と同じ 5 秒を、30 Hz で。
const TRAIL_FRAMES := 150

var world: Array = []
## 通し番号 → [PackedInt32Array(フレーム番号), PackedVector3Array(位置)]
var _history := {}


func _init(w: Array = []) -> void:
	world = w
	_build_history()


func has_data() -> bool:
	return not world.is_empty()


func _build_history() -> void:
	_history = {}
	for f in world.size():
		var rec: PackedFloat32Array = world[f]
		var k := 0
		while k < rec.size():
			var typ := int(rec[k])
			var n: int = GameRange.REC_LEN.get(typ, 0)
			if n <= 0 or k + n > rec.size():
				break
			if typ == GameRange.REC_MISSILE:
				var s := int(rec[k + 1])
				if not _history.has(s):
					_history[s] = [PackedInt32Array(), PackedVector3Array()]
				var h: Array = _history[s]
				var fr: PackedInt32Array = h[0]                  # Packed 配列は値で渡るので、足したら入れ直す
				var ps: PackedVector3Array = h[1]
				fr.append(f)
				ps.append(Vector3(rec[k + 2], rec[k + 3], rec[k + 4]))
				h[0] = fr
				h[1] = ps
			k += n


## 時刻の手がかり loc(`ReplayPlayer.locate()` = [i, j, a, 秒])の、補間した 1 フレーム。
func frame_at(loc: Array) -> PackedFloat32Array:
	if world.is_empty():
		return PackedFloat32Array()
	var i := clampi(int(loc[0]), 0, world.size() - 1)
	var j := clampi(int(loc[1]), 0, world.size() - 1)
	var a: float = loc[2]
	var sec: float = loc[3]
	var ra: PackedFloat32Array = world[i]
	var out := ra.duplicate()
	var rb: PackedFloat32Array = world[j] if j != i else PackedFloat32Array()
	var next_at := _index_by_id(rb)
	var k := 0
	while k < out.size():
		var typ := int(out[k])
		var n: int = GameRange.REC_LEN.get(typ, 0)
		if n <= 0 or k + n > out.size():
			break
		match typ:
			GameRange.REC_ENEMY:
				var o: int = next_at.get(Vector2i(typ, int(out[k + 1])), -1)
				if o >= 0 and out[k + 2] > 0.5 and rb[o + 2] > 0.5:
					for c in [4, 5, 6, 11, 12, 13]:
						out[k + c] = lerpf(out[k + c], rb[o + c], a)
					var qa := Quaternion(out[k + 7], out[k + 8], out[k + 9], out[k + 10]).normalized()
					var qb := Quaternion(rb[o + 7], rb[o + 8], rb[o + 9], rb[o + 10]).normalized()
					var q := qa.slerp(qb, a)
					out[k + 7] = q.x
					out[k + 8] = q.y
					out[k + 9] = q.z
					out[k + 10] = q.w
			GameRange.REC_MISSILE:
				var o: int = next_at.get(Vector2i(typ, int(out[k + 1])), -1)
				if o >= 0:
					for c in [2, 3, 4, 5, 6, 7]:
						out[k + c] = lerpf(out[k + c], rb[o + c], a)
				else:
					for c in 3:
						out[k + 2 + c] += out[k + 5 + c] * sec          # 次のフレームに無い(当たった・消えた): 速度で進める
			GameRange.REC_TRACER:
				for c in 3:
					out[k + 1 + c] += out[k + 4 + c] * sec
				out[k + 7] += sec
		k += n
	return out


## レコードの列の、(型, id) → 位置(敵機・MSL だけ)。
func _index_by_id(rec: PackedFloat32Array) -> Dictionary:
	var out := {}
	var k := 0
	while k < rec.size():
		var typ := int(rec[k])
		var n: int = GameRange.REC_LEN.get(typ, 0)
		if n <= 0 or k + n > rec.size():
			break
		if typ == GameRange.REC_ENEMY or typ == GameRange.REC_MISSILE:
			out[Vector2i(typ, int(rec[k + 1]))] = k
		k += n
	return out


## フレーム i の時点の、MSL の煙の点(通し番号 → 古い順の位置。最新の点は含めない。描く側が本体の位置を足す)。
func trails_at(i: int, rec: PackedFloat32Array) -> Dictionary:
	var out := {}
	var k := 0
	while k < rec.size():
		var typ := int(rec[k])
		var n: int = GameRange.REC_LEN.get(typ, 0)
		if n <= 0 or k + n > rec.size():
			break
		if typ == GameRange.REC_MISSILE:
			var s := int(rec[k + 1])
			out[s] = _trail_of(s, i)
		k += n
	return out


func _trail_of(serial: int, i: int) -> PackedVector3Array:
	if not _history.has(serial):
		return PackedVector3Array()
	var fr: PackedInt32Array = _history[serial][0]
	var ps: PackedVector3Array = _history[serial][1]
	var hi := fr.bsearch(i, false)                      # i 以下の最後 + 1
	var lo := fr.bsearch(i - TRAIL_FRAMES + 1, true)
	if hi <= lo:
		return PackedVector3Array()
	return ps.slice(lo, hi)


## フレーム from < f <= to の記録(爆発のイベントを出すため)。
func frames_between(from: int, to: int) -> Array:
	var out: Array = []
	for f in range(maxi(from + 1, 0), mini(to, world.size() - 1) + 1):
		out.append(world[f])
	return out
