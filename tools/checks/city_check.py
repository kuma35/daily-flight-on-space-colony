"""Check tools/city.py without network or data: config validation, stage states, stale detection, error messages.

JP: `tools/city.py` の、ネットワークとデータが要らない検査(2026-11-14)。設定の検査、段階の状態(未 → 済 → 古い)、
入力が変わったときの「古い」の伝わり方、上流が無いときのエラーを確かめる。外へ書くのは一時フォルダだけ。

    python3 -I tools/checks/city_check.py
"""
import json
import os
import shutil
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))
sys.path.insert(0, os.path.join(HERE, "..", "plateau"))

TMP = tempfile.mkdtemp()
os.environ["FLIGHT_DATA"] = os.path.join(TMP, "data")
os.environ["FLIGHT_USERDATA"] = os.path.join(TMP, "ud")
import city  # noqa: E402

city.CITIES = os.path.join(TMP, "cities")
city.PLANS = os.path.join(TMP, "plans")
os.makedirs(city.CITIES)
os.makedirs(city.PLANS)
fails = 0


def _can_link():
    """Whether symlinks can be made here (JP: シンボリックリンクを作れるか。Windows は、管理者か開発者モードが要る)."""
    a, b = os.path.join(TMP, "_lnk_a"), os.path.join(TMP, "_lnk_b")
    open(a, "w", encoding="utf-8").close()
    try:
        os.symlink(a, b)  # win-ok: 失敗したら False
        return True
    except (OSError, NotImplementedError):
        return False


CAN_LINK = _can_link()


def check(msg, ok):
    """Print and count one result (JP: 1 項目の結果を出して数える)."""
    global fails
    print(("  OK " if ok else "  NG ") + msg)
    fails += 0 if ok else 1


def write_cfg(name, **over):
    """Write a valid config and return it (JP: 正しい設定を書く)."""
    cfg = {"name": name, "display": "テスト市", "sector": 4,
           "datasets": [{"name": name, "romaji": "test-shi", "display": "テスト市", "code": "99999", "fiscal_year": 2024, "zip_url": "https://example.invalid/x.zip"}]}
    cfg.update(over)
    with open(os.path.join(city.CITIES, name + ".json"), "w", encoding="utf-8") as f:
        json.dump(cfg, f, ensure_ascii=False)
    return cfg


def done(c, stage):
    """Create the stage outputs (empty files) and write its record, as a finished stage (JP: 出力のファイルを作って、段階の記録を書く = 済の状態)."""
    for out in c.outputs(stage):
        if os.path.splitext(out)[1]:
            os.makedirs(os.path.dirname(out), exist_ok=True)
            open(out, "a", encoding="utf-8").close()
        else:
            os.makedirs(out, exist_ok=True)
    c.write_stamp(stage, c.digest(stage), 1.0)


def raises(fn):
    """Whether fn raises CityError and return its message (JP: CityError になるか、メッセージ)."""
    try:
        fn()
    except city.CityError as e:
        return str(e)
    return None


print("[設定の検査]")
check("設定が無い → 次にやることを示すエラー", "init" in (raises(lambda: city.City("nothing")) or ""))
write_cfg("t1")
c = city.City("t1")
check("正しい設定が読める・既定のパラメータが入る", c.cfg["params"]["bldg"]["max_spread"] == 15.0 and c.cfg["params"]["photo"]["cell"] == 2 and c.cfg["datasets"][0]["dem"] == "std")
write_cfg("t2", sector=1)
check("陸でないセクタは断る", "sector" in (raises(lambda: city.City("t2")) or ""))
write_cfg("t3", datasets=[])
check("datasets が空は断る", "datasets" in (raises(lambda: city.City("t3")) or ""))
write_cfg("t4", datasets=[{"name": "x"}])
check("datasets の要素の項目が足りないと断る", "romaji" in (raises(lambda: city.City("t4")) or "") or "display" in (raises(lambda: city.City("t4")) or ""))
cfg = write_cfg("t5")
cfg["datasets"][0]["dem"] = "bogus"
json.dump(cfg, open(os.path.join(city.CITIES, "t5.json"), "w", encoding="utf-8"))
check("dem の値が不正なら断る", "dem" in (raises(lambda: city.City("t5")) or ""))
write_cfg("t6", params={"bldg": {"min_height": 20}, "mapping": "plane"})
c6 = city.City("t6")
check("params は、深い所だけ上書きされ、残りは既定のまま", c6.cfg["params"]["bldg"]["min_height"] == 20 and c6.cfg["params"]["bldg"]["min_side"] == 10.0 and c6.cfg["params"]["mapping"] == "plane")
check("名前がファイル名と違うと断る", "name" in (raises(lambda: (json.dump({"name": "other"}, open(os.path.join(city.CITIES, "t7.json"), "w", encoding="utf-8")), city.City("t7"))[1]) or ""))

write_cfg("g1", terrain_source="gsi", datasets=[])
g1 = city.City("g1")
check("標高タイルの都市は、datasets が空でよい・gsi_dem の既定が入る・建物なし", g1.gsi and g1.cfg["datasets"] == [] and not g1.has_bldg and g1.cfg["params"]["gsi_dem"]["layers"][0] == "dem5a")
write_cfg("g2", terrain_source="bogus")
check("terrain_source の不正な値は断る", "terrain_source" in (raises(lambda: city.City("g2")) or ""))
check("標高タイルの都市は、高度 0 の既定が auto:5(低い丘を床に切り抜かない)・PLATEAU の都市は auto:60・書けば優先",
      g1.cfg["params"]["zero"] == "auto:5" and c6.cfg["params"]["zero"] == "auto:60" and city.City(write_cfg("g3", terrain_source="gsi", datasets=[], params={"zero": 3}) and "g3").cfg["params"]["zero"] == 3)
check("PLATEAU の都市は、terrain_source が plateau・建物あり", not c6.gsi and c6.has_bldg and c6.cfg["terrain_source"] == "plateau")
check("標高タイルの都市の terrain の入力は、地理院の層を含む(PLATEAU の都市の入力は、従来のまま)", "gsi_dem" in g1.inputs("terrain") and "datasets" in c6.inputs("terrain") and "gsi_dem" not in c6.inputs("terrain"))
check("建物なしの陸は、bldg の出力が空(出力のファイルが無くても、記録があれば済になれる)", g1.outputs("bldg") == [] and c6.outputs("bldg") != [])

print("\n[段階の状態と「古い」の伝わり方]")
c = city.City("t1")
check("最初は、全段階が未", all(c.state(s) == "todo" for s in ("coverage", "terrain", "strip", "bldg", "photo", "lod2", "install")))
os.makedirs(c.work, exist_ok=True)
done(c, "coverage")
check("記録すると済", c.state("coverage") == "done")
os.remove(c.coverage)
check("記録があっても、出力のファイルが無ければ未(別の置き場に移った・消した)", c.state("coverage") == "todo")
done(c, "coverage")
with open(c.plan, "w", encoding="utf-8") as f:
    f.write('{"center": {"lat": 35, "lon": 137}, "bearing_deg": 90}')
done(c, "terrain")
done(c, "strip")
done(c, "bldg")
check("terrain・strip・bldg が済", all(c.state(s) == "done" for s in ("terrain", "strip", "bldg")))
with open(c.plan, "w", encoding="utf-8") as f:
    f.write('{"center": {"lat": 35, "lon": 138}, "bearing_deg": 90}')
check("計画を変えると terrain が古い", c.state("terrain") == "stale")
done(c, "terrain")              # 計画の変更に合わせて、terrain・strip を実行し直した状態にする
done(c, "strip")
before = c.state("strip")
done(c, "terrain")
check("terrain を実行し直すと(入力が同じでも)、下流の strip が古くなる(実行ごとの識別子が、strip の入力に入るため)", before == "done" and c.state("terrain") == "done" and c.state("strip") == "stale")
done(c, "strip")
check("strip も実行し直すと、strip は済になる", c.state("strip") == "done")
run1 = c.stamp("terrain")["run"]
done(c, "terrain")
check("実行するたびに、識別子が変わる", c.stamp("terrain")["run"] != run1)
check("同じ入力の digest は同じ", c.digest("terrain") == c.digest("terrain"))
c2 = city.City("t6")
check("パラメータが違う都市は、strip の入力が違う", c2.inputs("strip")["mapping"] == "plane" and c.inputs("strip")["mapping"] == "cylinder")
with open(c.picks, "w", encoding="utf-8") as f:
    f.write("[]")
d1 = c.digest("bldg")
with open(c.picks, "w", encoding="utf-8") as f:
    f.write('["a"]')
check("LOD2 の選定を変えると、bldg の入力が変わる(足切りの例外のため)", c.digest("bldg") != d1)

print("\n[上流が無いときのエラー(次にやることが書いてある)]")
c = city.City("t1")
shutil.rmtree(c.work, ignore_errors=True)                  # 前の節で作った(空の)出力を消して、上流が無い状態にする
args = type("A", (), {"force": False, "no_serve": True})()
if os.path.exists(c.plan):
    os.remove(c.plan)
msg = raises(lambda: city.do_terrain(c, args)) or ""
check("計画が無いと terrain は止まる(plan を案内)", "plan" in msg)
msg = raises(lambda: city.do_strip(c, args)) or ""
check("地域格子が無いと strip は止まる(terrain を案内)", "terrain" in msg)
msg = raises(lambda: city.do_bldg(c, args)) or ""
check("帯が無いと bldg は止まる(strip を案内)", "strip" in msg)
msg = raises(lambda: city.do_all(c, args)) or ""
check("計画が無いと all は止まる", "計画" in msg)
msg = raises(lambda: city.do_check(c, args)) or ""
check("ライブラリが無いと check は失敗する", "検査" in msg)
check("作業フォルダの外は消さない", "外" in (raises(lambda: city.clear_output(c, "/tmp")) or ""))

print("\n[実行の前に記録が消える・名前の検査]")
c = city.City("t1")
done(c, "coverage")
state = {}


def failing():
    state["stamp_during"] = c.stamp("coverage")
    raise city.CityError("途中で失敗")


check("失敗した段階は、古い記録が残らない(次の all が「最新」と誤って飛ばさない)",
      raises(lambda: city.stage_wrapper(c, "coverage", failing, True)) is not None and state["stamp_during"] is None and c.state("coverage") == "todo")
for bad in ("../x", "A", "a/b", "1a", "", "a" * 40):
    check("不正な都市名は断る: %r" % bad, raises(lambda: city.load_config(bad)) is not None)
rk1 = city.City("t1").raw_key()
with open(city.City("t1").plan, "w", encoding="utf-8") as f:
    f.write('{"center": {"lat": 36, "lon": 137}, "bearing_deg": 0}')
check("計画が変わると、建物の生の GML の置き場の鍵が変わる(古い GML を使い回さない)", city.City("t1").raw_key() != rk1)
cfg2 = write_cfg("t8")
cfg2["datasets"][0]["zip_url"] = "https://example.invalid/new_year.zip"
json.dump(cfg2, open(os.path.join(city.CITIES, "t8.json"), "w", encoding="utf-8"))
write_cfg("t9")
check("ZIP の URL(年度)が変わると、鍵が変わる", city.City("t8").raw_key() != city.City("t9").raw_key())
d0 = city.City("t1").digest("terrain")
cfg3 = write_cfg("t10")
check("LOD2 のフラグだけを変えても、terrain の入力は変わらない",
      (lambda a, b: a == b)(city.City("t10").digest("terrain") if True else 0, (lambda: (cfg3["datasets"][0].update({"lod2": True}), json.dump(cfg3, open(os.path.join(city.CITIES, "t10.json"), "w", encoding="utf-8")), city.City("t10").digest("terrain"))[2])()))

print("\n[init の ZIP の版の選択]")
check("版 vN の最大を選ぶ(先頭でなく)", city.pick_zip([("CityGML（v1）", "u1"), ("CityGML（v3）", "u3"), ("CityGML（v2）", "u2")]) == "u3")
check("v の無い名前しか無ければ、先頭", city.pick_zip([("CityGML", "ua"), ("CityGML 2", "ub")]) == "ua")
check("1 つなら、それ", city.pick_zip([("CityGML（v4）", "x")]) == "x")

print("\n[add / suggest(偽の索引。ネットワーク不要)]")
import io  # noqa: E402
from contextlib import redirect_stdout  # noqa: E402
import catalog  # noqa: E402

from_dem = "51377588_dem_6697_op.gml"
fake = {"datasets": {
    "22130-2023": {"key": "22130-2023", "code": "22130", "year": 2023, "version": 4, "romaji": "hamamatsu-shi", "display": "浜松市", "zip_url": "http://x/h.zip", "ok": True,
                   "dem_std": [from_dem], "dem_lod3": {"files": 0, "usize": 0}, "bldg": ["51377588"], "lod2": [], "dem_std_usize": 4000, "dem_std_csize": 1000},
    "22221-2023": {"key": "22221-2023", "code": "22221", "year": 2023, "version": 4, "romaji": "kosai-shi", "display": "湖西市", "zip_url": "http://x/k.zip", "ok": True,
                   "dem_std": [], "dem_lod3": {"files": 3, "usize": 9}, "bldg": ["51377588"], "lod2": [], "dem_std_usize": 0, "dem_std_csize": 0},
    "22210-2023": {"key": "22210-2023", "code": "22210", "year": 2023, "version": 4, "romaji": "iwata-shi", "display": "磐田市", "zip_url": "http://x/i.zip", "ok": True,
                   "dem_std": [], "dem_lod3": {"files": 0, "usize": 0}, "bldg": [], "lod2": [], "dem_std_usize": 0, "dem_std_csize": 0}}}
catalog.save_index(fake)
write_cfg("t11", datasets=[{"name": "kosai", "romaji": "kosai-shi", "display": "湖西市", "code": "22221", "fiscal_year": 2023, "zip_url": "http://x/k.zip", "dem": "none", "bldg": True}])
c11 = city.City("t11")
args_add = type("A", (), {"rest": ["22130"], "year": None, "dem": None, "no_bldg": False, "pick": None, "force": False})()
buf = io.StringIO()
with redirect_stdout(buf):
    city.do_add(c11, args_add)
raw = json.load(open(city.config_path("t11"), encoding="utf-8"))
check("add: datasets に 1 件足された(コードから)", [d["code"] for d in raw["datasets"]] == ["22221", "22130"] and raw["datasets"][1]["name"] == "hamamatsu"
      and raw["datasets"][1]["dem"] == "std" and raw["datasets"][1]["zip_url"] == "http://x/h.zip" and raw["datasets"][1]["display"] == "浜松市")
check("add: ライセンスの案内が出る", "CREDITS.md" in buf.getvalue())
check("add: 足したあとの設定が、そのまま読める", len(city.City("t11").cfg["datasets"]) == 2)
check("add: すでにある都市は断る", "すでに" in (raises(lambda: city.do_add(city.City("t11"), args_add)) or ""))
args_add.rest = ["nowhere"]
check("add: 索引に無い名前は断る", "見つからない" in (raises(lambda: city.do_add(city.City("t11"), args_add)) or ""))
args_add.rest = ["iwata-shi"]
with redirect_stdout(io.StringIO()):
    city.do_add(city.City("t11"), args_add)
check("add: 地形の無い都市は dem = none になる", json.load(open(city.config_path("t11"), encoding="utf-8"))["datasets"][2]["dem"] == "none")
c11 = city.City("t11")
args_s = type("A", (), {"add": False, "yes": False, "force": False})()
check("suggest: 計画が無いと止まる(plan を案内)", "plan" in (raises(lambda: city.do_suggest(c11, args_s)) or ""))
b = catalog.file_bounds("udx/dem/%s" % from_dem)
with open(c11.plan, "w", encoding="utf-8") as f:
    json.dump({"segments": [{"center": {"lat": (b[0] + b[2]) / 2, "lon": (b[1] + b[3]) / 2}, "bearing_deg": 90.0, "length_m": 8000.0}]}, f)
buf = io.StringIO()
with redirect_stdout(buf):
    city.do_suggest(c11, args_s)
out_s = buf.getvalue()
check("suggest: 出力に浜松市と湖西市が出る(帯にかかる)。磐田市(データなし)は、表に出ず、『外してよい』に出る", "浜松市" in out_s and "湖西市" in out_s and "外してよい" in out_s and "磐田市" not in out_s.split("外してよい")[0].split("状態")[-1])
check("suggest: 外してよい都市の remove コマンドが出る", "remove 22210" in out_s)
check("suggest: 湖西市(設定にある・LOD3 のみ)に注意が出る", "LOD3 だけ" in buf.getvalue())
raw = json.load(open(city.config_path("t11"), encoding="utf-8"))
raw["datasets"] = [d for d in raw["datasets"] if d["code"] != "22130"]
json.dump(raw, open(city.config_path("t11"), "w", encoding="utf-8"), ensure_ascii=False)
args_sa = type("A", (), {"add": True, "yes": False, "force": False})()
with redirect_stdout(io.StringIO()):
    check("suggest --add は、--yes が無いと断る(候補があるとき)", "--yes" in (raises(lambda: city.do_suggest(city.City("t11"), args_sa)) or ""))
args_sa.yes = True
with redirect_stdout(io.StringIO()):
    city.do_suggest(city.City("t11"), args_sa)
check("suggest --add --yes: 候補(浜松市)が足される", "22130" in [d["code"] for d in json.load(open(city.config_path("t11"), encoding="utf-8"))["datasets"]])
write_cfg("t15", datasets=[{"name": "base", "romaji": "base-shi", "display": "基準市", "code": "11111", "fiscal_year": 2024, "zip_url": "http://x/b.zip", "dem": "none", "bldg": True}])
args_multi = type("A", (), {"rest": ["22130", "nowhere", "22221"], "year": None, "dem": None, "no_bldg": False, "pick": None, "force": False})()
buf = io.StringIO()
with redirect_stdout(buf):
    msg_multi = raises(lambda: city.do_add(city.City("t15"), args_multi)) or ""
codes_multi = [d["code"] for d in json.load(open(city.config_path("t15"), encoding="utf-8"))["datasets"]]
check("add: 複数をまとめて指定できる(見つからない 1 つがあっても、残りは足す)", codes_multi == ["11111", "22130", "22221"])
check("add: 足せなかったものを、最後に報告する(終了は失敗)", "nowhere" in msg_multi and "スキップ" in buf.getvalue())
args_multi2 = type("A", (), {"rest": ["22210", "22221"], "year": 2023, "dem": None, "no_bldg": False, "pick": None, "force": False})()
check("add: 複数のとき --year は断る", "1 つのとき" in (raises(lambda: city.do_add(city.City("t15"), args_multi2)) or ""))
args_rm = type("A", (), {"rest": ["22221", "豊橋"], "year": None, "dem": None, "no_bldg": False, "pick": None, "force": False})()
with redirect_stdout(io.StringIO()):
    msg_rm = raises(lambda: city.do_remove(city.City("t15"), args_rm))
check("remove: 設定に無い都市(豊橋)があれば、何も外さずに断る(設定の都市を案内)", bool(msg_rm) and "豊橋" in msg_rm and [d["code"] for d in json.load(open(city.config_path("t15"), encoding="utf-8"))["datasets"]] == ["11111", "22130", "22221"])
args_rm.rest = ["22221", "hamamatsu"]
with redirect_stdout(io.StringIO()):
    city.do_remove(city.City("t15"), args_rm)
check("remove: コードと name(datasets の name)で、複数をまとめて外せる", [d["code"] for d in json.load(open(city.config_path("t15"), encoding="utf-8"))["datasets"]] == ["11111"])
args_rm.rest = ["22221"]
check("remove: すでに無い都市は断る", "設定に無い" in (raises(lambda: city.do_remove(city.City("t15"), args_rm)) or ""))
args_rm.rest = ["11111"]
check("remove: すべては外せない(datasets が空になる)", "すべての都市" in (raises(lambda: city.do_remove(city.City("t15"), args_rm)) or ""))
n_before = len(json.load(open(city.config_path("t11"), encoding="utf-8"))["datasets"])
with redirect_stdout(io.StringIO()):
    city.do_suggest(city.City("t11"), args_sa)               # 2 回目: すでに足したものは、二重に足されない
check("suggest --add を 2 回実行しても、同じ都市が二重に足されない", len(json.load(open(city.config_path("t11"), encoding="utf-8"))["datasets"]) == n_before)
dup = json.load(open(city.config_path("t11"), encoding="utf-8"))
dup["name"] = "t12"
dup["datasets"].append(dict(dup["datasets"][0]))
json.dump(dup, open(city.config_path("t12"), "w", encoding="utf-8"), ensure_ascii=False)
check("設定の datasets に、同じ name・code があれば断る", "重複" in (raises(lambda: city.City("t12")) or ""))
bad = json.load(open(city.config_path("t11"), encoding="utf-8"))
bad["name"] = "t13"
bad["datasets"][0]["name"] = "toyo__hashi"
json.dump(bad, open(city.config_path("t13"), "w", encoding="utf-8"), ensure_ascii=False)
check("datasets の name に `__` があれば断る(GML の接頭辞と紛れる)", "name" in (raises(lambda: city.City("t13")) or ""))
for badname in ("toyo__hashi", "abc_", "a" * 33):
    check("識別子 %r は断る" % badname, not city.NAME_RE.match(badname))
check("識別子 'toyohashi2'・'hamamatsu_2' は通る", bool(city.NAME_RE.match("toyohashi2")) and bool(city.NAME_RE.match("hamamatsu_2")))
os.remove(c11.plan)

print("\n[lod2-scan(偽の scan。ネットワーク不要)]")
c14 = city.City("t11")
with open(c14.plan, "w", encoding="utf-8") as f:
    json.dump({"segments": [{"center": {"lat": 35.0, "lon": 139.0}, "bearing_deg": 90.0, "length_m": 1000.0}]}, f)
calls = []


def fake_scan(plan, ds, gml_cache, scan_cache, progress=None, **kw):
    calls.append((plan, [d["name"] for d in ds], gml_cache, scan_cache))
    if progress:
        progress(1, 1, "1/1 x")
    return {"segments": plan["segments"], "files": 1, "n_bldg": 5, "n_lod2": 2, "n_lod2_in_strip": 1, "datasets": {"kosai": {"files": 1, "n_bldg": 5, "n_lod2": 2}},
            "lod2": [[35.0, 139.0, True], [35.1, 139.1, False]], "created": "2026-11-15T00:00:00+09:00"}
_orig_scan = city.lod2_scan.scan
city.lod2_scan.scan = fake_scan
buf = io.StringIO()
with redirect_stdout(buf):
    city.do_lod2_scan(c14, type("A", (), {"force": False})())
city.lod2_scan.scan = _orig_scan
check("lod2-scan: 結果が保存される(plan の地図が読む)", json.load(open(c14.lod2_scan_json, encoding="utf-8"))["n_lod2"] == 2)
check("lod2-scan: 建物のある全データセットと、共有の GML キャッシュ・結果のキャッシュの置き場を渡す", calls and calls[0][1] and calls[0][2].endswith("gml_cache") and calls[0][3].endswith("lod2scan"))
check("lod2-scan: 要約が出る(LOD2 の建物 2 棟・帯の中 1 棟)", "LOD2 の建物 2 棟" in buf.getvalue() and "帯の中 1 棟" in buf.getvalue())
check("lod2-scan: 計画が無いと止まる(plan を案内)", (os.remove(c14.plan) or True) and "plan" in (raises(lambda: city.do_lod2_scan(city.City("t11"), None)) or ""))

print("\n[セクタは、あとから割り当てる(list・slots・assign・unassign)]")
write_cfg("t20", sector=None)
c20 = city.City("t20")
check("設定に sector が無くても読める(未割り当て)", c20.cfg.get("sector") is None)
cfg_bad = write_cfg("t21", sector=3)
# 新しい init が作る設定(sector のキーそのものが無い)で、全段階の入力・status・list が落ちないこと(KeyError の再発防止)
cfg_nokey = write_cfg("t22")
cfg_nokey.pop("sector", None)
json.dump(cfg_nokey, open(os.path.join(city.CITIES, "t22.json"), "w", encoding="utf-8"), ensure_ascii=False)
c22 = city.City("t22")
ok22 = True
try:
    for st_ in ("coverage", "plan", "terrain", "strip", "bldg", "photo", "lod2", "install"):
        c22.digest(st_)
    os.makedirs(c22.work, exist_ok=True)
    c22.write_stamp("coverage", c22.digest("coverage"), 1.0)
    with redirect_stdout(io.StringIO()):
        city.do_status(c22, None)
        city.do_list()
except Exception as e_:                                              # noqa: BLE001
    ok22 = False
    print("    例外:", type(e_).__name__, e_)
check("sector のキーが無い設定(新しい init の既定)でも、全段階の入力・status・list が動く", ok22)
check("init: 予約名(list など)は、ネットワークの前に断る", "予約" in (raises(lambda: city.do_init(["list", "岡山", "--pick", "1"])) or ""))
check("sector が 0/2/4 以外なら断る(無しは可)", "sector" in (raises(lambda: city.City("t21")) or ""))
check("予約名(list など)は、都市の名前に使えない", all("予約" in (raises(lambda: city.load_config(r)) or "") for r in ("list", "assign", "slots")))
import city_slots  # noqa: E402
ud_lib = os.path.join(city_slots.dirs()[1])
ud_slot = os.path.join(city_slots.dirs()[0])


def make_lib(name, sector, unassigned=False):
    """Make a library city (JP: ライブラリに、試験用の都市を作る)."""
    d = os.path.join(ud_lib, name)
    os.makedirs(os.path.join(d, "lod2"), exist_ok=True)
    m = {"sector": sector, "axial_cells": 1, "angle_cells": 1}
    if unassigned:
        m["sector_unassigned"] = True
    json.dump(m, open(os.path.join(d, "meta.json"), "w", encoding="utf-8"))
    open(os.path.join(d, "height.f32"), "wb").write(b"x" * 4)
    open(os.path.join(d, "lod2", "lod2.json"), "w", encoding="utf-8").write("{}")


for n_, s_ in (("ka", 0), ("kb", 2), ("kc", 4)):
    make_lib(n_, s_)
make_lib("kn", 0, unassigned=True)
os.environ["PATH"] = os.environ.get("PATH", "")
_gr = city_slots.godot_running
city_slots.godot_running = lambda: False                              # 試験: Godot は動いていないことにする
with redirect_stdout(io.StringIO()):
    city.do_assign(["0=ka", "2=kb", "4=kc"])
check("assign: 3 つをまとめて割り当てる(リンク。作れない環境ではコピー)", [os.path.islink(os.path.join(ud_slot, n_, "height.f32")) for n_ in ("ka", "kb", "kc")] == ([True] * 3 if CAN_LINK else [False] * 3)
      and [json.load(open(os.path.join(ud_slot, n_, "meta.json"), encoding="utf-8"))["sector"] for n_ in ("ka", "kb", "kc")] == [0, 2, 4])
buf = io.StringIO()
with redirect_stdout(buf):
    city.do_assign(["0=kc", "4=ka"])                                     # 入れ替え(1 回の指定で)
check("assign: セクタの入れ替えができる(0 と 4)。割り当て後に、いまの表が出る", [json.load(open(os.path.join(ud_slot, n_, "meta.json"), encoding="utf-8"))["sector"] for n_ in ("ka", "kb", "kc")] == [4, 2, 0]
      and "セクタ 0  kc" in buf.getvalue() and "セクタ 4  ka" in buf.getvalue())
check("assign: セクタ 0 の注意(部屋・家のある陸)が出る", "部屋" in buf.getvalue())
before = sorted(os.listdir(ud_slot))
check("assign: ライブラリに無い都市があれば、何も変えずに断る(install を案内)", "install" in (raises(lambda: city.do_assign(["0=ka", "2=nothing"])) or "") and sorted(os.listdir(ud_slot)) == before
      and json.load(open(os.path.join(ud_slot, "ka", "meta.json"), encoding="utf-8"))["sector"] == 4)
check("assign: セクタが 0/2/4 でなければ断る", "0 / 2 / 4" in (raises(lambda: city.do_assign(["1=ka"])) or ""))
check("assign: 同じセクタ・同じ都市の重複は断る", "重複" in (raises(lambda: city.do_assign(["0=ka", "0=kb"])) or "") or "複数" in (raises(lambda: city.do_assign(["0=ka", "2=ka"])) or ""))
buf2 = io.StringIO()
with redirect_stdout(buf2):
    city.do_assign(["kb", "2"])
check("assign: <都市> <セクタ> の形で 1 つ割り当てられる", json.load(open(os.path.join(ud_slot, "kb", "meta.json"), encoding="utf-8"))["sector"] == 2)
check("assign: セクタ 2 の注意(仮のエアレースのコース)が出る", "エアレース" in buf2.getvalue())
with redirect_stdout(io.StringIO()):
    city.do_assign(["kn", "2"])                                          # セクタ未割り当てで作った都市を、2 に(kb は外れる)
sm = json.load(open(os.path.join(ud_slot, "kn", "meta.json"), encoding="utf-8"))
check("assign: セクタ未割り当てで作った都市も、セクタを指定して割り当てられる(同じセクタの都市は外れる)", sm["sector"] == 2 and "sector_unassigned" not in sm and not os.path.exists(os.path.join(ud_slot, "kb")))
with redirect_stdout(io.StringIO()):
    city.do_unassign(["kn"])
check("unassign: 枠から外れ、ライブラリには残る", not os.path.exists(os.path.join(ud_slot, "kn")) and os.path.exists(os.path.join(ud_lib, "kn", "meta.json")))
with redirect_stdout(io.StringIO()):
    city.do_unassign(["0"])                                              # セクタ番号で外す(セクタ 0 は kc)
check("unassign: セクタ番号でも外せる", not os.path.exists(os.path.join(ud_slot, "kc")))
check("unassign: 空のセクタは断る", "空" in (raises(lambda: city.do_unassign(["2"])) or ""))
buf = io.StringIO()
with redirect_stdout(buf):
    city.do_slots()
check("slots: セクタ 0・2・4 の表が出る(空のセクタも)", "セクタ 0  (空)" in buf.getvalue() and "セクタ 4  ka" in buf.getvalue())
buf = io.StringIO()
with redirect_stdout(buf):
    city.do_list()
check("list: 設定の都市と、割り当てが出る", "t20" in buf.getvalue() and "未割り当て" in buf.getvalue())
city_slots.godot_running = _gr

print("\n[course(リング・バルーンの設定)]")
import types
import map_server  # noqa: E402
fake = types.SimpleNamespace(name="ka", library=os.path.join(ud_lib, "ka"), course=os.path.join(work_tmp_course := os.path.join(ud_lib, "..", "ka_course.json")))
with open(fake.course, "w", encoding="utf-8") as _f:
    json.dump({"version": 1, "rings": [], "balloons": []}, _f)
with redirect_stdout(io.StringIO()):
    city.publish_course(fake)
check("publish_course: ライブラリへ course.json を入れる", os.path.isfile(os.path.join(fake.library, "course.json")))
check("publish_course: 枠にも見える(リンク。作れない環境では、コピーなので見えない)", os.path.islink(os.path.join(ud_slot, "ka", "course.json")) == CAN_LINK)
fake2 = types.SimpleNamespace(name="nolib", library=os.path.join(ud_lib, "nolib"), course=fake.course)
buf = io.StringIO()
with redirect_stdout(buf):
    city.publish_course(fake2)
check("publish_course: ライブラリが無ければ、入れずに案内する", "ライブラリが無い" in buf.getvalue())
# pull_course: ライブラリ(ゲーム内のコース作成モードが書く)→ plans(git)
_pc = os.path.join(ud_lib, "..", "ka_pull_course.json")
pull = types.SimpleNamespace(name="ka", library=fake.library, course=_pc)
with redirect_stdout(io.StringIO()):
    got = city.pull_course(pull)
check("pull_course: plans に無ければ、ライブラリから書き戻す", got and open(_pc, "rb").read() == open(os.path.join(fake.library, "course.json"), "rb").read())
with redirect_stdout(io.StringIO()):
    got = city.pull_course(pull)
check("pull_course: 同じなら何もしない", got is False)
with open(_pc, "w", encoding="utf-8") as _f:
    _f.write('{"version": 1, "rings": [{"angle_deg": 1, "axial_m": 2, "agl_m": 30}], "balloons": []}')
_lib_c = os.path.join(fake.library, "course.json")
os.utime(_lib_c, (1, 1))                                   # ライブラリを古くする
buf = io.StringIO()
with redirect_stdout(buf):
    got = city.pull_course(pull)
check("pull_course: plans のほうが新しければ、上書きしない(注意を出す)", got is False and "上書きしない" in buf.getvalue() and '"agl_m": 30' in open(_pc, encoding="utf-8").read())
with redirect_stdout(io.StringIO()):
    got = city.pull_course(pull, force=True)
check("pull_course: force なら上書きする", got and '"agl_m": 30' not in open(_pc, encoding="utf-8").read())
nolib = types.SimpleNamespace(name="x", library=os.path.join(ud_lib, "nolib"), course=_pc)
with redirect_stdout(io.StringIO()):
    check("pull_course: ライブラリに course.json が無ければ False", city.pull_course(nolib) is False)
# publish_course: 違うライブラリの course.json(ゲーム内で作った分)は、退避してから上書きする
_lib_c2 = os.path.join(fake.library, "course.json")
with open(_lib_c2, "w", encoding="utf-8") as _f:
    _f.write('{"version": 1, "rings": [{"angle_deg": 9, "axial_m": 9, "agl_m": 99}], "balloons": []}')
with redirect_stdout(io.StringIO()):
    city.publish_course(fake)
_baks = [n for n in os.listdir(fake.library) if n.startswith("course.json.bak-")]
check("publish_course: 違うライブラリの course.json は、退避してから上書きする", len(_baks) == 1 and '"agl_m": 99' in open(os.path.join(fake.library, _baks[0]), encoding="utf-8").read() and open(_lib_c2, "rb").read() == open(fake.course, "rb").read())
check("map_server: <都市>_course.json を保存してよい名前に含む", "abc_course.json" in map_server.allowed_names("abc"))

print("\n[purge・restore(生の GML の削除と取り直し)]")
import argparse  # noqa: E402
import io  # noqa: E402
from contextlib import redirect_stdout  # noqa: E402
cp = city.City("t6")                    # 建物あり(plan・picks は上で作った c のもの。t6 は、自分の plan 名)
with open(cp.plan, "w", encoding="utf-8") as _f:
    _f.write('{"center": {"lat": 35, "lon": 137}, "bearing_deg": 90}')
os.makedirs(cp.work, exist_ok=True)
for _s in ("terrain", "strip", "bldg"):
    done(cp, _s)
os.makedirs(os.path.join(cp.gml_cache, "k"), exist_ok=True)
with open(os.path.join(cp.gml_cache, "k", "a.gml"), "w", encoding="utf-8") as _f:
    _f.write("x" * 100)
with open(os.path.join(cp.bldg_raw, "a.gml"), "w", encoding="utf-8") as _f:
    _f.write("x" * 100)
os.makedirs(os.path.join(cp.work, "bldg_raw_oldkey"), exist_ok=True)         # 古い鍵の置き場も消す対象
keep = [cp.strip, cp.region, cp.bldg_strip]
ns = lambda **kw: argparse.Namespace(**dict({"yes": False, "force": False}, **kw))    # noqa: E731
check("purge_targets: bldg_raw_*(全部の鍵)と gml_cache", sorted(os.path.basename(p) for p in city.purge_targets(cp)) == sorted(["gml_cache", os.path.basename(cp.bldg_raw), "bldg_raw_oldkey"]))
with redirect_stdout(io.StringIO()):
    city.do_purge(cp, ns())
check("purge: --yes が無ければ消さない・記録も作らない", os.path.isdir(cp.bldg_raw) and os.path.isdir(cp.gml_cache) and not cp.purged)
with redirect_stdout(io.StringIO()):
    city.do_purge(cp, ns(yes=True))
check("purge --yes: 生の GML(全部の鍵・キャッシュ)が消え、記録が残る", not os.path.exists(cp.bldg_raw) and not os.path.exists(cp.gml_cache) and not os.path.exists(os.path.join(cp.work, "bldg_raw_oldkey")) and cp.purged)
check("purge: 帯・地域格子・建物の箱は残る", all(os.path.isdir(p) for p in keep))
_rec = json.load(open(cp.purged_path, encoding="utf-8"))
check("purged.json: 出典の ZIP・置き場の鍵・消した大きさ", _rec["sources"][0]["zip_url"] == "https://example.invalid/x.zip" and _rec["raw_key"] == cp.raw_key() and sum(r["bytes"] for r in _rec["removed"]) == 200)
check("purge 後も bldg は済のまま(出力に生の GML を求めない)", cp.state("bldg") == "done" and cp.bldg_raw not in cp.outputs("bldg"))
check("purge 済みで生の GML が要るとき、restore を案内する", "restore" in (raises(lambda: city.need_raw(cp)) or ""))
with redirect_stdout(io.StringIO()):
    city.do_purge(cp, ns(yes=True))                                         # 消すものが無い: 何もしない(落ちない)
check("purge: 消すものが無ければ、何もしない", cp.purged)
os.makedirs(cp.bldg_raw, exist_ok=True)
with open(os.path.join(cp.bldg_raw, "b.gml"), "w", encoding="utf-8") as _f:
    _f.write("x")
check("bldg が済でないと、purge は断る(--force なら消す)", (lambda: (os.remove(cp.stamp_path("bldg")), raises(lambda: city.do_purge(cp, ns(yes=True))))[1])() is not None and os.path.isdir(cp.bldg_raw))
with redirect_stdout(io.StringIO()):
    city.do_purge(cp, ns(yes=True, force=True))
check("purge --force は、済でなくても消す", not os.path.exists(cp.bldg_raw))
_calls = []
_run = city.run
city.run = lambda cmd, cwd=None: (_calls.append([str(x) for x in cmd]), os.makedirs(cp.bldg_raw, exist_ok=True))[1]
with redirect_stdout(io.StringIO()):
    city.do_restore(cp, ns())
city.run = _run
check("restore: bldg_fetch を、計画モード・キャッシュなしで呼び、記録を消す", len(_calls) == 1 and "--plan" in _calls[0] and "--cache" not in _calls[0] and _calls[0][-3] == cp.bldg_raw and not cp.purged and os.path.isdir(cp.bldg_raw))
with redirect_stdout(io.StringIO()):
    city.do_restore(cp, ns())                                                # ある: 何もしない(ネットワークに行かない)
check("restore: 生の GML があれば、何もしない", len(_calls) == 1)
import shutil as _sh  # noqa: E402
_sh.rmtree(cp.bldg_raw)
check("restore: 記録も生の GML も無ければ断る(bldg を案内)", "bldg" in (raises(lambda: city.do_restore(cp, ns())) or ""))
check("COMMANDS に purge・restore がある", "purge" in city.COMMANDS and "restore" in city.COMMANDS)

print("\n[init の雛形]")
check("COMMANDS に全段階がある", all(k in city.COMMANDS for k in ("status", "doctor", "coverage", "plan", "terrain", "strip", "bldg", "photo", "lod2-map", "lod2", "install", "check", "all")))
check("main: 設定が無い都市はエラー終了(1)", city.main(["nothing", "status"]) == 1)
check("main: status は 0", city.main(["t1", "status"]) == 0)
_saved = city.COMMANDS["status"]
city.COMMANDS["status"] = lambda c, a: (_ for _ in ()).throw(city.CityAborted("テスト"))
check("main: 意図した中断(CityAborted)は、終了コード 2(失敗の 1 とは別)", city.main(["t1", "status"]) == 2)
city.COMMANDS["status"] = lambda c, a: (_ for _ in ()).throw(city.CityError("テスト"))
check("main: 失敗(CityError)は、終了コード 1", city.main(["t1", "status"]) == 1)
city.COMMANDS["status"] = _saved

shutil.rmtree(TMP, ignore_errors=True)
print("\ncity_check: %s" % ("OK" if not fails else "NG %d 件" % fails))
sys.exit(1 if fails else 0)
