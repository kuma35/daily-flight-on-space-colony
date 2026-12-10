extends SceneTree
## JP: リプレイの記録・保存・読み込み(scripts/replay_recorder.gd・replay_file.gd。SPECS/replay.md R1)の検査(headless で動く)。
##
##   godot4 --headless --path . --script res://tools/checks/replay_check.gd
##
## 確かめること:
##  1. 記録: 30 Hz で間引く、リング・バッファが満杯で古いものから捨てる、時刻が単調、先頭が不連続
##  2. 動翼は、指令でなく surfaces() の値(実際)を記録する
##  3. mark_cut(再スタート)で、次のフレームに不連続の印
##  4. 保存 → 読み込みで、全フレームが一致(ヘッダも)
##  5. 壊れたファイル・別形式・形式の版違いは、落ちずにエラーを返す。既存ファイルを壊さない
##  6. 版・地形の照合(compare): 一致で空、版違い・地形違い・地形なしで文が出る

const Flight = preload("res://scripts/f16_flight.gd")
const Recorder = preload("res://scripts/replay_recorder.gd")
const RFile = preload("res://scripts/replay_file.gd")
const Player = preload("res://scripts/replay_player.gd")

var _failed := 0
var _tmp := "user://replay_check"


func _initialize() -> void:
	_main()


func _ok(cond: bool, msg: String) -> void:
	if not cond:
		_failed += 1
		print("NG: ", msg)


func _main() -> void:
	await process_frame
	var cp = root.get_node("ColonyPhysics")
	_clean()
	var f := Flight.new(cp, {})
	f.pos = Vector3(100.0, 2000.0, 50.0)
	f.vel = Vector3(150.0, 0.0, 0.0)
	f.pitch = 0.5
	f.roll = -0.4
	f.yaw = 0.2

	# 1. 間引きとリング
	var rec := Recorder.new(2.0)      # 2 秒 = 60 フレーム
	var dt := 1.0 / 60.0
	for i in 60:
		rec.capture(dt, f, 1000.0)
	_ok(rec.frame_count() == 30 or rec.frame_count() == 31, "1 秒で約 30 フレーム(%d)" % rec.frame_count())
	for i in 600:
		f.pos.x += 1.0
		rec.capture(dt, f, 1000.0)
	_ok(rec.frame_count() == 60, "満杯で上限(%d)" % rec.frame_count())
	var fr: PackedFloat64Array = rec.frames()
	var n := fr.size() / Recorder.STRIDE
	_ok(n == 60, "frames の数")
	var mono := true
	for i in range(1, n):
		if fr[i * Recorder.STRIDE + Recorder.F_T] <= fr[(i - 1) * Recorder.STRIDE + Recorder.F_T]:
			mono = false
	_ok(mono, "時刻が単調増加")
	_ok((int(fr[Recorder.F_FLAGS]) & Recorder.FLAG_CUT) != 0, "先頭は不連続")
	_ok(absf(fr[(n - 1) * Recorder.STRIDE + Recorder.F_POS] - f.pos.x) < 1.5, "最後のフレームが、直近の位置")
	_ok(rec.duration() > 1.8 and rec.duration() < 2.0, "長さ約 2 秒(%.3f)" % rec.duration())

	# 2. 動翼は surfaces()
	var s: Dictionary = f.surfaces()
	var o := (n - 1) * Recorder.STRIDE
	_ok(absf(fr[o + Recorder.F_DH] - float(s["dh"])) < 1e-9, "dh")
	_ok(absf(fr[o + Recorder.F_DA] - float(s["da"])) < 1e-9, "da")
	_ok(absf(fr[o + Recorder.F_DR] - float(s["dr"])) < 1e-9, "dr")

	# 3. mark_cut
	rec.clear()
	rec.capture(dt, f, 0.0)
	rec.capture(dt, f, 0.0)
	for i in 4:
		rec.capture(dt, f, 0.0)
	rec.mark_cut()
	rec.capture(dt, f, 0.0)
	var f3: PackedFloat64Array = rec.frames()
	var cuts := 0
	for i in f3.size() / Recorder.STRIDE:
		if (int(f3[i * Recorder.STRIDE + Recorder.F_FLAGS]) & Recorder.FLAG_CUT) != 0:
			cuts += 1
	_ok(cuts == 2, "不連続の印は先頭と mark_cut の直後の 2 つ(%d)" % cuts)

	# 4. 保存 → 読み込み
	var path := _tmp.path_join("a.dfrp")
	var header: Dictionary = RFile.make_header("f16", null, fr)
	var e: int = RFile.save(path, header, fr)
	_ok(e == OK, "保存(%s)" % error_string(e))
	var r: Dictionary = RFile.load_file(path)
	_ok(bool(r["ok"]), "読み込み: %s" % str(r["error"]))
	if bool(r["ok"]):
		var back: PackedFloat64Array = r["frames"]
		_ok(back == fr, "全フレームが一致")
		_ok(str(r["header"]["aircraft"]) == "f16", "ヘッダの機体")
		_ok(int(r["header"]["format"]) == RFile.FORMAT, "ヘッダの形式")
	_ok(not FileAccess.file_exists(path + ".tmp"), "一時ファイルが残らない")
	_ok(RFile.save(_tmp.path_join("b.dfrp"), header, PackedFloat64Array()) == ERR_INVALID_DATA, "空は保存しない")

	# 4b. 短い記録を消す(user 指示 2026-12-08): 長さの判定・0 は無効。トラック / コメント付きも、短ければ付属ごと消す(2026-12-11 に保護をやめた)
	var n_fr: int = fr.size() / Recorder.STRIDE
	_ok(RFile.frame_count(path) == n_fr, "frame_count はフレーム数(%d)" % RFile.frame_count(path))
	var span := float(n_fr - 1) / Recorder.RATE_HZ
	_ok(not RFile.discard_if_short(path, 0.0) and FileAccess.file_exists(path), "0 秒は無効(消さない)")
	_ok(not RFile.discard_if_short(path, span - 0.5) and FileAccess.file_exists(path), "最短より長い記録は消さない")
	var keep_c := _tmp.path_join("keep_c.dfrp")
	RFile.save(keep_c, header, fr)
	var ct := FileAccess.open(RFile.comment_path(keep_c), FileAccess.WRITE)
	ct.store_string("メモ")
	ct.close()
	_ok(RFile.discard_if_short(keep_c, span + 1000.0) and not FileAccess.file_exists(keep_c) and not FileAccess.file_exists(RFile.comment_path(keep_c)), "コメント付きも、短ければ、コメントごと消える")
	var keep_t := _tmp.path_join("keep_t.dfrp")
	RFile.save(keep_t, header, fr)
	var tr_path := RFile.new_track_path(keep_t)
	var trf := FileAccess.open(tr_path, FileAccess.WRITE)
	trf.store_string("{}")
	trf.close()
	_ok(RFile.discard_if_short(keep_t, span + 1000.0) and not FileAccess.file_exists(keep_t) and not FileAccess.file_exists(tr_path), "トラック付きも、短ければ、トラックごと消える")
	var del_p := _tmp.path_join("del.dfrp")
	RFile.save(del_p, header, fr)
	var del_t := RFile.new_track_path(del_p)
	var delf := FileAccess.open(del_t, FileAccess.WRITE)
	delf.store_string("{}")
	delf.close()
	_ok(RFile.delete_set(del_p) and not FileAccess.file_exists(del_p) and not FileAccess.file_exists(del_t), "delete_set は、本体と付属を消す")
	_ok(not RFile.delete_set(del_p) and not RFile.delete_set(RFile.NULL_SINK), "delete_set: 無いファイル・捨てる指定は、何もしない")
	_ok(not RFile.discard_if_short(RFile.NULL_SINK, span + 1000.0) and not RFile.discard_if_short(_tmp.path_join("nothing.dfrp"), 10.0), "書き込みを捨てる指定・無いファイルは、何もしない")
	var short_p := _tmp.path_join("short.dfrp")
	RFile.save(short_p, header, fr)
	_ok(RFile.discard_if_short(short_p, span + 1.0) and not FileAccess.file_exists(short_p), "最短より短い記録は消える")
	var empty_p := _tmp.path_join("empty.dfrp")
	RFile.begin(empty_p, header)
	_ok(RFile.frame_count(empty_p) == 0 and RFile.discard_if_short(empty_p, 1.0), "ヘッダだけ(0 フレーム)のファイルも消える")
	# 5. 壊れたファイル
	var bad := FileAccess.open(_tmp.path_join("bad.dfrp"), FileAccess.WRITE)
	bad.store_string("これはリプレイではない")
	bad.close()
	_ok(not bool(RFile.load_file(_tmp.path_join("bad.dfrp"))["ok"]), "壊れたファイルはエラー")
	_ok(not bool(RFile.load_file(_tmp.path_join("none.dfrp"))["ok"]), "無いファイルはエラー")
	var fw := FileAccess.open(_tmp.path_join("fmt.dfrp"), FileAccess.WRITE)
	fw.store_buffer("DFRP".to_ascii_buffer())
	fw.store_pascal_string(JSON.stringify({"format": 99}))
	fw.store_32(Recorder.STRIDE)
	fw.close()
	var rf: Dictionary = RFile.load_file(_tmp.path_join("fmt.dfrp"))
	_ok(not bool(rf["ok"]) and str(rf["error"]).contains("版"), "形式の版違いはエラー(%s)" % str(rf["error"]))
	_ok(bool(RFile.load_file(path)["ok"]), "元のファイルは無事")

	# 6. 照合
	var h3: Dictionary = {"game_version": RFile.game_version(), "terrain": []}
	_ok(RFile.compare(h3, null).is_empty(), "版が同じ・地形なし同士は一致")
	h3["game_version"] = "old-version"
	_ok(RFile.compare(h3, null).size() == 1, "版違いの文が 1 つ")
	h3["game_version"] = RFile.game_version()
	h3["terrain"] = [{"name": "x", "sector": 4, "hash": "abc"}]
	var diff := RFile.compare(h3, null)
	_ok(diff.size() == 1 and diff[0].contains("地形が無い"), "地形が無い")
	# 実際の地形(あれば): 識別が安定し、変えると検出
	var TS = load("res://scripts/terrain_set.gd")
	var ts = TS.new()
	if ts.load_base("user://terrain"):
		var id1 := RFile.terrain_identity(ts)
		var id2 := RFile.terrain_identity(ts)
		_ok(id1 == id2 and not id1.is_empty(), "地形の識別が安定")
		var hh: Dictionary = {"game_version": RFile.game_version(), "terrain": id1}
		_ok(RFile.compare(hh, ts).is_empty(), "同じ地形は一致")
		var altered: Array = id1.duplicate(true)
		altered[0]["hash"] = "0000000000000000"
		hh["terrain"] = altered
		_ok(RFile.compare(hh, ts).size() == 1, "ハッシュが違えば検出")
	else:
		print("(地形が無いので、実地形の照合は省略)")

	# 7. 壊れたヘッダ(巨大なフレーム数・型の違う地形)
	var big := FileAccess.open(_tmp.path_join("big.dfrp"), FileAccess.WRITE)
	big.store_buffer("DFRP".to_ascii_buffer())
	big.store_pascal_string(JSON.stringify({"format": RFile.FORMAT}))
	big.store_32(Recorder.STRIDE)
	big.store_32(0xFFFFFFF0)                       # 塊のフレーム数が巨大
	big.store_32(10)
	big.store_buffer(PackedByteArray([1, 2, 3, 4, 5, 6, 7, 8, 9, 10]))
	big.close()
	var rb: Dictionary = RFile.load_file(_tmp.path_join("big.dfrp"))
	_ok(not bool(rb["ok"]), "巨大なフレーム数はエラー(確保しない)")
	_ok(RFile.compare({"game_version": RFile.game_version(), "terrain": "x"}, null).size() == 1, "地形が配列でなくても落ちない")
	_ok(RFile.compare({"game_version": RFile.game_version(), "terrain": [{"name": "x"}]}, null).size() == 1, "要素が欠けても落ちない")
	# 8. 同じ秒の保存名
	var fixed := {"year": 2001, "month": 2, "day": 3, "hour": 4, "minute": 5, "second": 6}
	var p1: String = RFile.default_path(fixed)
	_ok(p1.ends_with("replay-20010203-040506.dfrp"), "名前の形(%s)" % p1)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(RFile.DIR))
	var tf := FileAccess.open(p1, FileAccess.WRITE)
	tf.store_string("x")
	trf.close()
	var p2: String = RFile.default_path(fixed)
	var tf2 := FileAccess.open(p2, FileAccess.WRITE)
	tf2.store_string("x")
	tf2.close()
	var p3: String = RFile.default_path(fixed)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(p1))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(p2))
	_ok(p2.ends_with("-2.dfrp") and p3.ends_with("-3.dfrp"), "同じ秒は連番(%s, %s)" % [p2, p3])

	# 8-2. 自動保存(塊の追記・途中で切れたファイル・掃除)
	var ap := _tmp.path_join("auto.dfrp")
	_ok(RFile.begin(ap, RFile.make_header("f16", null, PackedFloat64Array())) == OK, "begin")
	var total := PackedFloat64Array()
	for c in 3:                                    # 3 つの塊(300 + 300 + 50 フレーム)
		var part := PackedFloat64Array()
		var cn := 300 if c < 2 else 50
		for i in cn:
			var fr1 := PackedFloat64Array()
			fr1.resize(Recorder.STRIDE)
			fr1[Recorder.F_T] = float(c * 300 + i) / 30.0
			fr1[Recorder.F_POS] = float(c * 300 + i)
			part.append_array(fr1)
		_ok(RFile.append_chunk(ap, part) == OK, "append_chunk %d" % c)
		total.append_array(part)
	var ra: Dictionary = RFile.load_file(ap)
	_ok(bool(ra["ok"]) and ra["frames"] == total and not bool(ra["truncated"]), "塊を並べたファイルを、全部読める")
	_ok(absf(float(ra["header"]["duration"]) - 649.0 / 30.0) < 1e-6, "長さは、読んだフレームから入る(%s)" % str(ra["header"].get("duration")))
	var size_full := FileAccess.get_file_as_bytes(ap).size()
	var cut := FileAccess.open(ap, FileAccess.READ_WRITE)      # 末尾の塊を、途中で切る(書いている途中で落ちた想定)
	cut.resize(size_full - 40)
	cut.close()
	var rc: Dictionary = RFile.load_file(ap)
	_ok(bool(rc["ok"]) and bool(rc["truncated"]) and rc["frames"].size() == 600 * Recorder.STRIDE, "末尾が切れても、手前の塊までは読める(%d フレーム)" % (rc["frames"].size() / Recorder.STRIDE))
	_ok(RFile.append_chunk(ap, PackedFloat64Array()) == ERR_INVALID_DATA, "空の塊は追記しない")
	_ok(RFile.append_chunk(ap, PackedFloat64Array([1.0, 2.0])) == ERR_INVALID_DATA, "STRIDE の倍数でない塊は追記しない")
	_ok(RFile.append_chunk("/dev/null", total.slice(0, Recorder.STRIDE)) == OK, "/dev/null へも書ける(書き込みを捨てる設定・計測用)")
	# 掃除: 検査用の一時フォルダの中だけで行う(利用者の本物の user://replays には触らない)
	var pdir := _tmp.path_join("prune")
	DirAccess.make_dir_recursive_absolute(pdir)
	for pi in 3:
		var pf2 := FileAccess.open(pdir.path_join("replay-%d.dfrp" % pi), FileAccess.WRITE)
		pf2.store_buffer("DFRP".to_ascii_buffer())
		pf2.close()
		var pc := FileAccess.open(pdir.path_join("replay-%d.dfrp.cam" % pi), FileAccess.WRITE)
		pc.store_buffer(PackedByteArray([0, 0]))
		pc.close()
	_ok(RFile.list_files(pdir).size() == 3 and int(RFile.list_files(pdir)[0]["size"]) == 6, "一覧: 3 件・カメラ・トラックの分も大きさに入る")
	_ok(RFile.prune(1 << 40, "", pdir) == 0, "上限の範囲内なら消さない")
	var keep: String = str(RFile.list_files(pdir)[-1]["path"])   # いちばん古い = 本来は最初に消される。keep なら残る
	var removed := RFile.prune(7, keep, pdir)                    # 合計 18 バイト。7 以下になるまで、keep 以外を古い順に消す
	_ok(removed == 2 and FileAccess.file_exists(keep), "掃除: keep は残り、ほかが消える(%d 件)" % removed)
	_ok(RFile.list_files(pdir).size() == 1 and FileAccess.file_exists(keep + ".cam") and DirAccess.get_files_at(ProjectSettings.globalize_path(pdir)).size() == 2, "消したファイルのカメラ・トラックも、いっしょに消える")

	# 掃除の 2: 新しい形のトラック(`.dfrp.<日時>.cam`)・コメント(`.txt`)も、数えて、いっしょに消える。トラックの一覧は新しい順(旧 `.dfrp.cam` が最後)
	var tdir := _tmp.path_join("tracks")
	DirAccess.make_dir_recursive_absolute(tdir)
	var tp := tdir.path_join("replay-t.dfrp")
	var tfl := FileAccess.open(tp, FileAccess.WRITE)
	tfl.store_buffer("DFRP".to_ascii_buffer())
	tfl.close()
	var other := tdir.path_join("replay-t-2.dfrp")                  # 名前が前方一致しても、別のリプレイのトラックは混ざらない
	var ofl := FileAccess.open(other, FileAccess.WRITE)
	ofl.store_buffer("DFRP".to_ascii_buffer())
	ofl.close()
	for tn in [tp + ".cam", tp + ".20261207-101500.cam", tp + ".20261207-120000.cam", other + ".20261208-000000.cam"]:
		var tcf := FileAccess.open(tn, FileAccess.WRITE)
		tcf.store_string("{\"format\":1,\"keys\":[{\"t\":0,\"kind\":1}],\"comment\":\"c-%s\"}" % tn.get_file().get_slice(".", 2))
		tcf.close()
	var tl: Array = RFile.list_tracks(tp)
	_ok(tl.size() == 3 and str(tl[0]["path"]).contains("120000") and str(tl[1]["path"]).contains("101500") and str(tl[2]["path"]) == tp + ".cam", "トラックの一覧: 新しい順(旧 .cam は最後)。別のリプレイのトラックは混ざらない")
	_ok(int(tl[0]["keys"]) == 1 and str(tl[0]["comment"]) == "c-20261207-120000", "トラックの一覧に、キー数とコメントが出る")
	var np := RFile.new_track_path(tp, {"year": 2026, "month": 12, "day": 7, "hour": 9, "minute": 5, "second": 3})
	_ok(np == tp + ".20261207-090503.cam", "新しいトラックの名前(%s)" % np.get_file())
	_ok(RFile.write_track_comment(tp + ".20261207-101500.cam", "着陸の寄り") and RFile.track_info(tp + ".20261207-101500.cam")["comment"] == "着陸の寄り" and int(RFile.track_info(tp + ".20261207-101500.cam")["keys"]) == 1, "トラックのコメントだけ書き換える(キーはそのまま)")
	_ok(RFile.read_comment(tp) == "" and RFile.write_comment(tp, "テスト\n飛行 ") and RFile.read_comment(tp) == "テスト 飛行" and FileAccess.file_exists(tp + ".txt"), "リプレイのコメント: 1 行にして .txt へ")
	var le: Array = RFile.list_files(tdir)
	var ours := {}
	for ent in le:
		ours[str(ent["path"]).get_file()] = ent
	_ok(int(ours["replay-t.dfrp"]["tracks"]) == 3 and str(ours["replay-t.dfrp"]["comment"]) == "テスト 飛行" and int(ours["replay-t-2.dfrp"]["tracks"]) == 1, "リプレイの一覧に、トラック数とコメントが出る")
	_ok(RFile.write_comment(tp, "") and not FileAccess.file_exists(tp + ".txt"), "コメントを空にすると、.txt を消す")
	RFile.write_comment(tp, "残る")
	var removed2 := RFile.prune(0, other, tdir)
	_ok(removed2 == 1 and not FileAccess.file_exists(tp) and not FileAccess.file_exists(tp + ".txt") and RFile.track_files(tp).is_empty() and FileAccess.file_exists(other) and RFile.track_files(other).size() == 1, "掃除は、トラックとコメントもいっしょに消す(keep の付属は残る)")

	# 9. 再生(プレーヤー): 補間・不連続・巻き戻し・端・シーク
	var pf := PackedFloat64Array()
	for i in 10:                                   # 1 秒おき 10 フレーム。x = 100 * i。5 番目(i = 5)の直前は不連続(x が 1000 へ飛ぶ)
		var fr1 := PackedFloat64Array()
		fr1.resize(Recorder.STRIDE)
		fr1[Recorder.F_T] = float(i)
		fr1[Recorder.F_POS] = 100.0 * float(i) + (1000.0 if i >= 5 else 0.0)
		fr1[Recorder.F_QUAT + 3] = 1.0
		fr1[Recorder.F_DH] = 2.0 * float(i)
		fr1[Recorder.F_FLAGS] = float(Recorder.FLAG_CUT if (i == 0 or i == 5) else 0) + float(Recorder.FLAG_CRASHED if i == 9 else 0)
		pf.append_array(fr1)
	var pl := Player.new()
	_ok(not pl.load_frames(PackedFloat64Array(), {}), "空は読めない")
	_ok(pl.load_frames(pf, {}), "プレーヤーに入る")
	_ok(absf(pl.duration - 9.0) < 1e-9, "長さ 9 秒")
	pl.seek(1.5)
	var sm := pl.sample()
	_ok(absf(sm[Recorder.F_POS] - 150.0) < 1e-6 and absf(sm[Recorder.F_DH] - 3.0) < 1e-6, "1.5 秒は、隣の間の補間(x=%.1f dh=%.2f)" % [sm[Recorder.F_POS], sm[Recorder.F_DH]])
	pl.seek(3.5)
	sm = pl.sample()
	_ok(absf(sm[Recorder.F_POS] - 350.0) < 1e-6, "不連続の手前の区間までは補間")
	pl.seek(4.99)
	sm = pl.sample()
	_ok(absf(sm[Recorder.F_POS] - 400.0) < 1e-6, "不連続をまたぐ区間(4〜5 秒)は補間せず、手前を保つ(%.1f)" % sm[Recorder.F_POS])
	pl.seek(5.0)
	sm = pl.sample()
	_ok(absf(sm[Recorder.F_POS] - 1500.0) < 1e-6, "5.0 秒は不連続の後のフレーム")
	pl.seek(5.5)
	_ok(absf(pl.sample()[Recorder.F_POS] - 1550.0) < 1e-6, "不連続の後は、また補間")
	# 不連続をまたいで補間しない: 4 → 5 の間(4.0〜5.0 の手前)は 400 と 1500 の間でなく、保つ
	var cut_frames := PackedFloat64Array()
	for i in 3:
		var fr2 := PackedFloat64Array()
		fr2.resize(Recorder.STRIDE)
		fr2[Recorder.F_T] = float(i)
		fr2[Recorder.F_POS] = 0.0 if i < 2 else 5000.0
		fr2[Recorder.F_QUAT + 3] = 1.0
		fr2[Recorder.F_FLAGS] = float(Recorder.FLAG_CUT if i == 2 else 0)
		cut_frames.append_array(fr2)
	var pc := Player.new()
	pc.load_frames(cut_frames, {})
	pc.seek(1.5)
	_ok(absf(pc.sample()[Recorder.F_POS]) < 1e-6, "不連続の手前のフレームを保つ(間を補間しない)(%.1f)" % pc.sample()[Recorder.F_POS])
	# 進める・端で止まる・不連続の通過
	pl.seek(0.0)
	pl.playing = true
	pl.advance(0.0)                                # シークの「飛んだ」印を、先に消費する(下は、再生で不連続を越えたときだけ true になる)
	var jumped_any := false
	for i in 200:
		if pl.advance(0.05):
			jumped_any = true
	_ok(jumped_any, "再生で不連続(5 秒)を越えたと分かる")
	_ok(pl.time == pl.duration and not pl.playing, "末尾で止まる")
	pl.toggle_play()
	_ok(pl.playing and pl.time == 0.0, "末尾で再生を押すと先頭から")
	pl.seek(-5.0)
	_ok(pl.time == 0.0, "範囲外のシークは収める")
	pl.seek(99.0)
	_ok(pl.time == pl.duration, "範囲外のシーク(末尾)")
	_ok(Player.clock_text(125.7) == "2:05", "時刻の文字")
	_ok(Recorder.crash_reason_of(Recorder.FLAG_CRASHED | (3 << Recorder.CRASH_SHIFT)) == "building", "墜落の理由のビット")
	_ok(Recorder.crash_reason_of(0) == "", "墜落していなければ空")

	_clean()
	print("リプレイのチェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)


func _clean() -> void:
	var d := ProjectSettings.globalize_path(_tmp)
	if DirAccess.dir_exists_absolute(d):
		for fn in DirAccess.get_files_at(d):
			DirAccess.remove_absolute(d.path_join(fn))
		DirAccess.remove_absolute(d)
	DirAccess.make_dir_recursive_absolute(d)
