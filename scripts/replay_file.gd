extends RefCounted
## Replay file: save / load / compatibility check.
##
## JP: リプレイ・ファイル(SPECS/replay.md R1)。拡張子 `.dfrp`。
## 形式(zstd 圧縮):
##   store_pascal_string(ヘッダの JSON) / store_32(STRIDE) / store_32(フレーム数) / フレーム列(float64 のバイト列)
## ヘッダ: format(形式の版)・game_version・aircraft・terrain([{name, sector, hash}])・recorded_at・duration・rate_hz・stride。
## 版と地形が合わないとき、再生はできるが、表示がおかしくなる(user 要望)。`compare()` が、違いを文にして返す
## (警告を出すだけ。再生は止めない)。
##
## 保存は、一時ファイルへ書いてから改名する(途中で失敗しても、既存のファイルを壊さない)。

const Recorder = preload("res://scripts/replay_recorder.gd")

const FORMAT := 2            # 2: フレームに車輪の沈みを足し(STRIDE 25)、フラグに墜落の理由を足した(2026-12-06。R1 の試験ファイル(形式 1)は読めない)
const EXT := "dfrp"
const DIR := "user://replays"
const MAGIC := "DFRP"


## いまのゲームの版(`project.godot` の `application/config/version`)。
static func game_version() -> String:
	return str(ProjectSettings.get_setting("application/config/version", ""))


## 識別の計算結果の控え。キー = フォルダ + 3 ファイルの更新時刻 + セクタ(F5 のたびに数 MB を読み直さない。ファイルが変われば、キーが変わって計算し直す)。
static var _id_cache := {}


## 地形の識別: 読み込んでいる地形ごとの {name, sector, hash}。hash は、meta.json・height.f32・buildings.f32 の内容の
## SHA-256(先頭 16 桁)。ファイルが無いものは飛ばす。`terrain` は TerrainSet(null なら空)。保存時と照合時だけ呼ぶ(数 MB を読む)。
static func terrain_identity(terrain) -> Array:
	var out: Array = []
	if terrain == null:
		return out
	for f in terrain.fields:
		var d: String = f.dir
		var key := d
		for fn in ["meta.json", "height.f32", "buildings.f32"]:
			var fp := d.path_join(fn)
			key += "|%d" % (FileAccess.get_modified_time(fp) if FileAccess.file_exists(fp) else -1)
		key += "|%d" % int(f.sector)
		if _id_cache.has(key):
			out.append(_id_cache[key])
			continue
		var ctx := HashingContext.new()
		ctx.start(HashingContext.HASH_SHA256)
		for fn in ["meta.json", "height.f32", "buildings.f32"]:
			if not FileAccess.file_exists(d.path_join(fn)):
				continue                                  # 無いファイルは、エラーを出さず飛ばす
			var bytes := FileAccess.get_file_as_bytes(d.path_join(fn))
			ctx.update(fn.to_utf8_buffer())
			ctx.update(bytes)
		var entry := {"name": d.get_file(), "sector": int(f.sector), "hash": ctx.finish().hex_encode().substr(0, 16)}
		_id_cache[key] = entry
		out.append(entry)
	return out


## ヘッダを作る。
static func make_header(aircraft: String, terrain, frames: PackedFloat64Array) -> Dictionary:
	var n := frames.size() / Recorder.STRIDE
	var dur := 0.0
	if n >= 2:
		dur = frames[(n - 1) * Recorder.STRIDE + Recorder.F_T] - frames[Recorder.F_T]
	return {
		"format": FORMAT, "game_version": game_version(), "aircraft": aircraft,
		"terrain": terrain_identity(terrain), "recorded_at": Time.get_datetime_string_from_system(true),
		"duration": dur, "rate_hz": Recorder.RATE_HZ, "stride": Recorder.STRIDE,
	}


## 保存済みのリプレイのうち、最後に更新したもののパス(無ければ "")。
static func latest_path() -> String:
	var dir := ProjectSettings.globalize_path(DIR)
	if not DirAccess.dir_exists_absolute(dir):
		return ""
	var best := ""
	var best_t := -1
	for fn in DirAccess.get_files_at(dir):
		if fn.get_extension() != EXT:
			continue
		var t := FileAccess.get_modified_time(DIR.path_join(fn))
		if t > best_t:
			best_t = t
			best = DIR.path_join(fn)
	return best


## 保存先の既定の名前: user://replays/replay-<yyyymmdd>-<hhmmss>.dfrp
static func default_path(now := {}) -> String:
	var t: Dictionary = now if not now.is_empty() else Time.get_datetime_dict_from_system()    # now = 検査用(時刻の指定)
	var base := "replay-%04d%02d%02d-%02d%02d%02d" % [t["year"], t["month"], t["day"], t["hour"], t["minute"], t["second"]]
	var path := DIR.path_join("%s.%s" % [base, EXT])
	var n := 2
	while FileAccess.file_exists(path):                  # 同じ秒に 2 回保存しても、上書きしない
		path = DIR.path_join("%s-%d.%s" % [base, n, EXT])
		n += 1
	return path


## 保存する。成功なら OK(0)、失敗なら Error。フレームが空のときは ERR_INVALID_DATA。
static func save(path: String, header: Dictionary, frames: PackedFloat64Array) -> int:
	if frames.size() < Recorder.STRIDE or frames.size() % Recorder.STRIDE != 0:
		return ERR_INVALID_DATA
	var abs_dir := ProjectSettings.globalize_path(path.get_base_dir())
	if not DirAccess.dir_exists_absolute(abs_dir):
		var e := DirAccess.make_dir_recursive_absolute(abs_dir)
		if e != OK:
			return e
	var tmp := path + ".tmp"
	var f := FileAccess.open_compressed(tmp, FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return FileAccess.get_open_error()
	f.store_buffer(MAGIC.to_ascii_buffer())
	f.store_pascal_string(JSON.stringify(header))
	f.store_32(Recorder.STRIDE)
	f.store_32(frames.size() / Recorder.STRIDE)
	f.store_buffer(frames.to_byte_array())
	var werr := f.get_error()
	f.close()                                            # 圧縮したデータは、ここで初めて書かれる(書き込み中の get_error は失敗を返さない)
	if werr == OK:
		var chk := load_file(tmp)                        # ディスクが一杯などで切れていないか、読み戻して確かめてから改名する
		if not bool(chk["ok"]) or (chk["frames"] as PackedFloat64Array).size() != frames.size():
			werr = ERR_FILE_CORRUPT
	if werr != OK:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
		return werr
	return DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(path))


## 読む。戻り値 {"ok": bool, "error": String, "header": Dictionary, "frames": PackedFloat64Array}。
static func load_file(path: String) -> Dictionary:
	var r := {"ok": false, "error": "", "header": {}, "frames": PackedFloat64Array()}
	if not FileAccess.file_exists(path):
		r["error"] = "ファイルが無い: %s" % path
		return r
	var f := FileAccess.open_compressed(path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		r["error"] = "開けない(形式が違う・壊れている): %s" % path
		return r
	if f.get_buffer(4).get_string_from_ascii() != MAGIC:
		r["error"] = "リプレイ・ファイルではない: %s" % path
		return r
	var header = JSON.parse_string(f.get_pascal_string())
	if not (header is Dictionary):
		r["error"] = "ヘッダが壊れている"
		return r
	if int(header.get("format", 0)) != FORMAT:
		r["error"] = "形式の版が違う(ファイル %s、このゲーム %d)" % [str(header.get("format", "?")), FORMAT]
		return r
	var stride := int(f.get_32())
	var n := int(f.get_32())
	if stride != Recorder.STRIDE:
		r["error"] = "フレームの形が違う(stride %d)" % stride
		return r
	if n * stride * 8 > f.get_length() - f.get_position():   # 壊れた個数で、巨大な確保をしない(圧縮前の長さ)
		r["error"] = "途中で切れている(フレーム数が、ファイルの大きさと合わない)"
		return r
	var bytes := f.get_buffer(n * stride * 8)
	if bytes.size() != n * stride * 8:
		r["error"] = "途中で切れている"
		return r
	r["header"] = header
	r["frames"] = bytes.to_float64_array()
	r["ok"] = true
	return r


## ファイルのヘッダと、いまのゲームの差を文にして返す(空 = 一致)。再生は、差があっても許す(表示が崩れる恐れの警告)。
static func compare(header: Dictionary, terrain) -> PackedStringArray:
	var out := PackedStringArray()
	var gv := game_version()
	var fv := str(header.get("game_version", ""))
	if fv != gv:
		out.append("ゲームの版が違う(記録 %s、いま %s)" % [fv if fv != "" else "不明", gv if gv != "" else "不明"])
	var cur := terrain_identity(terrain)
	var rec_v = header.get("terrain", [])
	if not (rec_v is Array):
		out.append("ヘッダの地形の情報が壊れている")
		return out
	var rec: Array = rec_v
	var by_sector := {}
	for c in cur:
		by_sector[int(c["sector"])] = c
	var seen := {}
	for r in rec:
		if not (r is Dictionary) or not (r as Dictionary).has_all(["sector", "name", "hash"]):
			out.append("ヘッダの地形の情報が壊れている")
			continue
		var s := int(r["sector"])
		seen[s] = true
		if not by_sector.has(s):
			out.append("地形が無い: セクタ %d %s" % [s, str(r["name"])])
		elif str(by_sector[s]["hash"]) != str(r["hash"]):
			out.append("地形が違う: セクタ %d %s(記録 %s、いま %s)" % [s, str(r["name"]), str(r["hash"]), str(by_sector[s]["hash"])])
	for s in by_sector:
		if not seen.has(s):
			out.append("記録に無い地形がある: セクタ %d %s" % [s, str(by_sector[s]["name"])])
	return out
