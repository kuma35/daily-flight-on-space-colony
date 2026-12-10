extends RefCounted
## Replay file: save / load / compatibility check.
##
## JP: リプレイ・ファイル(SPECS/replay.md R1)。拡張子 `.dfrp`。
## 形式(塊ごとに zstd 圧縮。`begin` の説明を見よ): ヘッダの JSON / STRIDE / 塊の列。
## ヘッダ: format(形式の版)・game_version・aircraft・terrain([{name, sector, hash}])・recorded_at・duration・rate_hz・stride。
## 版と地形が合わないとき、再生はできるが、表示がおかしくなる(user 要望)。`compare()` が、違いを文にして返す
## (警告を出すだけ。再生は止めない)。
##
## 保存は、一時ファイルへ書いてから改名する(途中で失敗しても、既存のファイルを壊さない)。

const Recorder = preload("res://scripts/replay_recorder.gd")

const FORMAT := 4            # 4: 塊にワールド(R4。ゲームの敵機・MSL・弾など)と HUD のゲームの文字を足した(2026-12-09。形式 3 も読む)。3: 塊を並べる形(追記できる。自動保存。2026-12-06)。2: フレームに車輪の沈みを足し(STRIDE 25)、フラグに墜落の理由を足した(2026-12-06。R1 の試験ファイル(形式 1)は読めない)
const EXT := "dfrp"
const DIR := "user://replays"
const MAGIC := "DFRP"
## 読める形式(古い 3 は、ワールドなし)。
const READABLE := [3, 4]


## いまのゲームの版(`project.godot` の `application/config/version`)。
static func game_version() -> String:
	return str(ProjectSettings.get_setting("application/config/version", ""))


## 識別の計算結果の控え。キー = フォルダ + 3 ファイルの更新時刻 + セクタ(ファイルを開くたびに数 MB を読み直さない。ファイルが変われば、キーが変わって計算し直す)。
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


## ヘッダを作る。game_mode = UiState.GameMode の値(-1 = 不明。一覧の表示用)。
static func make_header(aircraft: String, terrain, frames: PackedFloat64Array, game_mode := -1) -> Dictionary:
	var n := frames.size() / Recorder.STRIDE
	var dur := 0.0
	if n >= 2:
		dur = frames[(n - 1) * Recorder.STRIDE + Recorder.F_T] - frames[Recorder.F_T]
	return {
		"format": FORMAT, "game_version": game_version(), "aircraft": aircraft,
		"terrain": terrain_identity(terrain), "recorded_at": Time.get_datetime_string_from_system(true),
		"duration": dur, "rate_hz": Recorder.RATE_HZ, "stride": Recorder.STRIDE, "game_mode": game_mode,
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


## 1 つの塊の最大フレーム数(300 = 10 秒)。保存は、これ以下の塊を並べる。
## 書き込み先をこの名前にすると、圧縮はするが、ファイルには書かない(計測用。user 指示 2026-12-06)
const NULL_SINK := "/dev/null"
const CHUNK_FRAMES := 300
## 自動で残すリプレイの合計の大きさ(バイト。user 指示 2026-12-06: 100 MB 程度。約 11 時間分)。超えたら、古いファイルから消す。
const LIMIT_BYTES := 100 * 1024 * 1024


## ファイルを新しく作り、ヘッダだけ書く(追記の準備)。成功なら OK。
## 形式 3(塊を並べる。追記できる): "DFRP" / pascal string(ヘッダの JSON)/ u32 STRIDE / 塊の列。
## 塊 = u32 フレーム数 / u32 圧縮後の長さ / zstd のバイト列(自機)/ u32 ワールドの展開後の長さ / u32 圧縮後の長さ /
## zstd(var_to_bytes([ワールドの配列, 文字の配列]))(形式 4 から)。末尾の塊が途中で切れていても、手前までは読める(落ちたときの備え)。
static func begin(path: String, header: Dictionary) -> int:
	if path == NULL_SINK:
		return OK
	var abs_dir := ProjectSettings.globalize_path(path.get_base_dir())
	if not DirAccess.dir_exists_absolute(abs_dir):
		var e := DirAccess.make_dir_recursive_absolute(abs_dir)
		if e != OK:
			return e
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_buffer(MAGIC.to_ascii_buffer())
	f.store_pascal_string(JSON.stringify(header))
	f.store_32(Recorder.STRIDE)
	var err := f.get_error()
	f.close()
	return err


## 塊を 1 つ追記する(frames = STRIDE の倍数)。world = [Array(PackedFloat32Array), PackedStringArray](フレームと同じ数。
## 空なら、空のワールドで埋める)。成功なら OK。
static func append_chunk(path: String, frames: PackedFloat64Array, world := []) -> int:
	if frames.size() < Recorder.STRIDE or frames.size() % Recorder.STRIDE != 0:
		return ERR_INVALID_DATA
	var n := frames.size() / Recorder.STRIDE
	var w := _world_or_empty(world, n)
	var raw := frames.to_byte_array()
	var comp := raw.compress(FileAccess.COMPRESSION_ZSTD)
	var wraw := var_to_bytes(w)
	var wcomp := wraw.compress(FileAccess.COMPRESSION_ZSTD)
	if comp.is_empty() or wcomp.is_empty():
		return ERR_CANT_CREATE
	if path == NULL_SINK:
		return OK                                        # 圧縮までして、書き込みだけ捨てる(計測用。書き込みの遅延を除いて、記録の負荷を見る)
	var f := FileAccess.open(path, FileAccess.READ_WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.seek_end()
	f.store_32(n)
	f.store_32(comp.size())
	f.store_buffer(comp)
	f.store_32(wraw.size())
	f.store_32(wcomp.size())
	f.store_buffer(wcomp)
	var err := f.get_error()
	f.close()
	return err


## ワールドの組(フレーム数 n にそろえる)。数が合わない・形が違うときは、空のワールドで埋める。
static func _world_or_empty(world: Array, n: int) -> Array:
	if world.size() == 2 and world[0] is Array and world[1] is PackedStringArray and (world[0] as Array).size() == n and (world[1] as PackedStringArray).size() == n:
		return world
	var w: Array = []
	w.resize(n)
	for i in n:
		w[i] = PackedFloat32Array()
	var t := PackedStringArray()
	t.resize(n)
	return [w, t]


## まとめて保存する(検査・書き出し用)。一時ファイルに書いてから改名し、読み戻して確かめる。成功なら OK、空なら ERR_INVALID_DATA。
## world = [Array, PackedStringArray](フレームと同じ数。省略 = 空)。
static func save(path: String, header: Dictionary, frames: PackedFloat64Array, world := []) -> int:
	if frames.size() < Recorder.STRIDE or frames.size() % Recorder.STRIDE != 0:
		return ERR_INVALID_DATA
	var tmp := path + ".tmp"
	var err := begin(tmp, header)
	var n := frames.size() / Recorder.STRIDE
	var w := _world_or_empty(world, n)
	var at := 0
	while err == OK and at < n:
		var cnt := mini(CHUNK_FRAMES, n - at)
		err = append_chunk(tmp, frames.slice(at * Recorder.STRIDE, (at + cnt) * Recorder.STRIDE),
			[(w[0] as Array).slice(at, at + cnt), (w[1] as PackedStringArray).slice(at, at + cnt)])
		at += cnt
	if err == OK:
		var chk := load_file(tmp)                        # ディスクが一杯などで切れていないか、読み戻してから改名する
		if not bool(chk["ok"]) or (chk["frames"] as PackedFloat64Array).size() != frames.size():
			err = ERR_FILE_CORRUPT
	if err != OK:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
		return err
	return DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(path))


## 読む。戻り値 {"ok": bool, "error": String, "header": Dictionary, "frames": PackedFloat64Array, "world": Array,
## "texts": PackedStringArray, "truncated": bool}。world・texts はフレームと同じ数(形式 3 は空のワールド)。
## 末尾の塊が途中で切れていたら、手前までを返す(ok = true、truncated = true)。header["duration"] は、読んだフレームから入れる。
static func load_file(path: String) -> Dictionary:
	var r := {"ok": false, "error": "", "header": {}, "frames": PackedFloat64Array(), "world": [], "texts": PackedStringArray(), "truncated": false}
	if not FileAccess.file_exists(path):
		r["error"] = "ファイルが無い: %s" % path
		return r
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		r["error"] = "開けない: %s" % path
		return r
	if f.get_length() < 12 or f.get_buffer(4).get_string_from_ascii() != MAGIC:
		r["error"] = "リプレイ・ファイルではない: %s" % path
		return r
	var header = JSON.parse_string(f.get_pascal_string())
	if not (header is Dictionary):
		r["error"] = "ヘッダが壊れている"
		return r
	var fmt := int(header.get("format", 0))
	if not READABLE.has(fmt):
		r["error"] = "形式の版が違う(ファイル %s、このゲーム %d)" % [str(header.get("format", "?")), FORMAT]
		return r
	var stride := int(f.get_32())
	if stride != Recorder.STRIDE:
		r["error"] = "フレームの形が違う(stride %d)" % stride
		return r
	var out := PackedFloat64Array()
	var world: Array = []
	var texts := PackedStringArray()
	while f.get_position() + 8 <= f.get_length():
		var n := int(f.get_32())
		var clen := int(f.get_32())
		if n <= 0 or n > 100000 or clen <= 0 or clen > f.get_length() - f.get_position():
			r["truncated"] = true                        # 壊れた長さ・途中で切れた塊: ここまで
			break
		var raw := f.get_buffer(clen).decompress(n * stride * 8, FileAccess.COMPRESSION_ZSTD)
		if raw.size() != n * stride * 8:
			r["truncated"] = true
			break
		var w := _read_world(f, fmt, n)
		if w.is_empty():
			r["truncated"] = true                        # ワールドの部分が切れている・壊れている: この塊は捨てる
			break
		out.append_array(raw.to_float64_array())
		world.append_array(w[0])
		texts.append_array(w[1])
	if f.get_position() < f.get_length() and not r["truncated"]:
		r["truncated"] = true                            # 端数の byte が残っている
	if out.size() < Recorder.STRIDE * 2 and r["truncated"]:
		r["error"] = "途中で切れていて、読めるフレームが無い"
		return r
	if out.size() < Recorder.STRIDE * 2:
		r["error"] = "記録が短すぎる(2 フレーム未満)"
		return r
	var n_all := out.size() / Recorder.STRIDE
	header["duration"] = (out[(n_all - 1) * Recorder.STRIDE + Recorder.F_T] - out[Recorder.F_T]) if n_all >= 2 else 0.0
	r["header"] = header
	r["frames"] = out
	r["world"] = world
	r["texts"] = texts
	r["ok"] = true
	return r


## 塊のワールドの部分を読む(形式 3 は、空のワールドを n 個)。壊れていれば空の配列。
static func _read_world(f: FileAccess, fmt: int, n: int) -> Array:
	if fmt < 4:
		return _world_or_empty([], n)
	if f.get_position() + 8 > f.get_length():
		return []
	var wraw_len := int(f.get_32())
	var wlen := int(f.get_32())
	if wraw_len <= 0 or wraw_len > 256 * 1024 * 1024 or wlen <= 0 or wlen > f.get_length() - f.get_position():
		return []
	var wraw := f.get_buffer(wlen).decompress(wraw_len, FileAccess.COMPRESSION_ZSTD)
	if wraw.size() != wraw_len:
		return []
	var v = bytes_to_var(wraw)                           # オブジェクトは復元しない(既定)
	if not (v is Array) or (v as Array).size() != 2 or not (v[0] is Array) or not (v[1] is PackedStringArray) \
			or (v[0] as Array).size() != n or (v[1] as PackedStringArray).size() != n:
		return []
	for e in v[0]:
		if not (e is PackedFloat32Array):
			return []
	return v


## リプレイ p(.dfrp のパス)に付く別ファイル: カメラ・トラック(.cam)とコメント(.txt)。
## トラックは `<p>.cam`(旧。いちばん古い扱い)と `<p>.<日時>.cam`(新しい)。
static func companions(p: String) -> Array:
	var out: Array = track_files(p)
	var c := comment_path(p)
	if FileAccess.file_exists(c):
		out.append(c)
	return out


## リプレイ p のカメラ・トラックのパスを、新しい順に(旧 `<p>.cam` は最後)。
static func track_files(p: String, names := PackedStringArray()) -> Array:
	var out: Array = []
	var dir := p.get_base_dir()
	if names.is_empty():                                    # names = フォルダのファイル名(一覧で、毎回読み直さないために渡す)
		var gdir := ProjectSettings.globalize_path(dir)
		if not DirAccess.dir_exists_absolute(gdir):
			return out
		names = DirAccess.get_files_at(gdir)
	var head := p.get_file() + "."
	for fn in names:
		if fn.begins_with(head) and fn.ends_with(".cam") and fn != p.get_file() + ".cam":
			out.append(dir.path_join(fn))
	out.sort_custom(func(a, b): return str(a).trim_suffix(".cam") > str(b).trim_suffix(".cam"))        # 名前に日時が入っているので、名前の逆順 = 新しい順(同じ秒の連番 `-2` は、後ろに付くので、新しい)
	if FileAccess.file_exists(p + ".cam"):
		out.append(p + ".cam")
	return out


## 新しいカメラ・トラックのパス: `<p>.<yyyymmdd-hhmmss>.cam`(同じ秒は連番)。ファイルはまだ作らない。
static func new_track_path(p: String, now := {}) -> String:
	var t: Dictionary = now if not now.is_empty() else Time.get_datetime_dict_from_system()
	var base := "%s.%04d%02d%02d-%02d%02d%02d" % [p, t["year"], t["month"], t["day"], t["hour"], t["minute"], t["second"]]
	var path := base + ".cam"
	var n := 2
	while FileAccess.file_exists(path):
		path = "%s-%d.cam" % [base, n]
		n += 1
	return path


## カメラ・トラックの一覧(新しい順): {path, keys(キー数)・comment}。読めないものも、キー数 0 で出す。
static func list_tracks(p: String) -> Array:
	var out: Array = []
	for q in track_files(p):
		var info := track_info(str(q))
		info["path"] = q
		out.append(info)
	return out


## カメラ・トラックのファイルから、キー数とコメントだけ読む(JSON を直接。壊れていれば 0・空)。
static func track_info(path: String) -> Dictionary:
	var r := {"keys": 0, "comment": "", "in": -1.0, "out": -1.0}
	var parser := JSON.new()
	if parser.parse(FileAccess.get_file_as_string(path)) != OK or not (parser.data is Dictionary):
		return r
	var d: Dictionary = parser.data
	if d.get("keys") is Array:
		r["keys"] = (d["keys"] as Array).size()
	if d.get("comment") is String:
		r["comment"] = str(d["comment"])
	for k in ["in", "out"]:
		var v = d.get(k)
		if (v is float or v is int) and float(v) >= 0.0 and not is_nan(float(v)) and not is_inf(float(v)):
			r[k] = float(v)
	return r


## カメラ・トラックのコメントだけ書き換える(キーはそのまま)。成功なら true。
static func write_track_comment(path: String, text: String) -> bool:
	var parser := JSON.new()
	if parser.parse(FileAccess.get_file_as_string(path)) != OK or not (parser.data is Dictionary):
		return false
	var d: Dictionary = parser.data
	var one := text.replace("\r", " ").replace("\n", " ").strip_edges()
	if one == "":
		d.erase("comment")
	else:
		d["comment"] = one
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(d))
	f.close()
	return DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(path)) == OK


## リプレイのコメントのパス(`<p>.txt`)。1 行の UTF-8。
static func comment_path(p: String) -> String:
	return p + ".txt"


static func read_comment(p: String) -> String:
	var c := comment_path(p)
	if not FileAccess.file_exists(c):
		return ""
	return FileAccess.get_file_as_string(c).split("\n")[0].strip_edges()


## コメントを書く。空にしたら、ファイルを消す。成功なら true。
static func write_comment(p: String, text: String) -> bool:
	var one := text.replace("\r", " ").replace("\n", " ").strip_edges()
	var c := comment_path(p)
	if one == "":
		if FileAccess.file_exists(c):
			return DirAccess.remove_absolute(ProjectSettings.globalize_path(c)) == OK
		return true
	var f := FileAccess.open(c, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(one + "\n")
	f.close()
	return true


## 保存済みのリプレイ(.dfrp)を、新しい順に(folder の中)。各要素 {path, size(カメラ・トラックとコメントを含む), modified, comment, tracks(トラック数),
## game_mode(ヘッダの値。無ければ -1)}。
static func list_files(folder := DIR) -> Array:
	var out: Array = []
	var dir := ProjectSettings.globalize_path(folder)
	if not DirAccess.dir_exists_absolute(dir):
		return out
	var names := DirAccess.get_files_at(dir)
	for fn in names:
		if fn.get_extension() != EXT:
			continue
		var p := folder.path_join(fn)
		var head := FileAccess.open(p, FileAccess.READ)
		if head == null or head.get_buffer(4).get_string_from_ascii() != MAGIC:
			continue                                     # 古い形式(全体を圧縮したもの)・壊れたものは、一覧に出さない
		var hv = JSON.parse_string(head.get_pascal_string()) if head.get_length() > 8 else null
		var mode := int((hv as Dictionary).get("game_mode", -1)) if hv is Dictionary else -1
		var size := 0
		var tracks := track_files(p, names)
		var parts: Array = [p] + tracks
		if FileAccess.file_exists(comment_path(p)):
			parts.append(comment_path(p))
		for q in parts:
			var g := FileAccess.open(q, FileAccess.READ)
			if g != null:
				size += g.get_length()
		out.append({"path": p, "size": size, "modified": FileAccess.get_modified_time(p), "comment": read_comment(p), "tracks": tracks.size(), "game_mode": mode})
	out.sort_custom(func(a, b): return int(a["modified"]) > int(b["modified"]) or (int(a["modified"]) == int(b["modified"]) and str(a["path"]) > str(b["path"])))
	return out


## ファイル p に書いてあるフレーム数(塊のヘッダだけ読む。展開しない)。読めなければ -1。
static func frame_count(p: String) -> int:
	var f := FileAccess.open(p, FileAccess.READ)
	if f == null or f.get_length() < 12 or f.get_buffer(4).get_string_from_ascii() != MAGIC:
		return -1
	var header = JSON.parse_string(f.get_pascal_string())
	if not (header is Dictionary) or not READABLE.has(int(header.get("format", 0))):
		return -1
	var fmt := int(header["format"])
	if int(f.get_32()) != Recorder.STRIDE:               # 形が違う・ヘッダが壊れている: 数えない(消す側が、0 フレームと取り違えない)
		return -1
	var total := 0
	while f.get_position() + 8 <= f.get_length():
		var n := int(f.get_32())
		var clen := int(f.get_32())
		if n <= 0 or n > 100000 or clen <= 0 or clen > f.get_length() - f.get_position():
			break                                        # 壊れた・途中で切れた塊: ここまで
		f.seek(f.get_position() + clen)
		if fmt >= 4:
			if f.get_position() + 8 > f.get_length():
				break
			f.get_32()
			var wlen := int(f.get_32())
			if wlen <= 0 or wlen > f.get_length() - f.get_position():
				break
			f.seek(f.get_position() + wlen)
		total += n
	return total


## リプレイ p の長さ(秒)。読めなければ 0。
static func duration_sec(p: String) -> float:
	var n := frame_count(p)
	return 0.0 if n <= 0 else float(n - 1) / Recorder.RATE_HZ


## リプレイ p を、付属のファイル(カメラ・トラック・コメント)ごと消す。本体を消せたら true。
static func delete_set(p: String) -> bool:
	if p == "" or p == NULL_SINK or not FileAccess.file_exists(p):
		return false
	for q in companions(p):
		if FileAccess.file_exists(q):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(q))
	return DirAccess.remove_absolute(ProjectSettings.globalize_path(p)) == OK


## 記録が短い(min_s 秒より短い)自動保存のファイルを、付属のファイルごと、閉じるときに消す(user 指示 2026-12-08)。消したら true。
## 消さないもの: min_s <= 0・書き込みを捨てる指定(NULL_SINK)・ファイルが無い・読めない形式。
## 2026-12-11: カメラ・トラック・コメントが付いていても消す(user 指示。F6 で見てカメラのキーを押すと、トラックが自動で作られ、ほぼ消えなくなっていたため)。
static func discard_if_short(p: String, min_s: float) -> bool:
	if min_s <= 0.0 or p == "" or p == NULL_SINK or not FileAccess.file_exists(p):
		return false
	var n := frame_count(p)
	if n < 0:
		return false
	if float(maxi(n - 1, 0)) / Recorder.RATE_HZ >= min_s:
		return false
	return delete_set(p)


## 合計が limit を超えていたら、古いファイル(とカメラ・トラック)から消す。keep のパスは消さない。消した数を返す。
static func prune(limit := LIMIT_BYTES, keep := "", folder := DIR) -> int:
	var files := list_files(folder)
	var total := 0
	for e in files:
		total += int(e["size"])
	var removed := 0
	var i := files.size() - 1
	while total > limit and i >= 0:
		var e: Dictionary = files[i]
		i -= 1
		if str(e["path"]) == keep:
			continue
		delete_set(str(e["path"]))
		total -= int(e["size"])
		removed += 1
	return removed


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
