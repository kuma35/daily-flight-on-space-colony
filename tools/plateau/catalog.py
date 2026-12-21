"""Index of all PLATEAU datasets (from the table of contents of each ZIP) and matching with a planned strip.

JP: 全国の PLATEAU の索引(2026-11-14)。G空間情報センターの目録(CKAN)から、市区町村ごとのデータセットを集め、**各 ZIP の目次だけ**
(HTTP の範囲指定。本体は取らない)を読んで、地形・建物・LOD2 の**メッシュコード**を索引にする。
計画(切り出しの帯)と索引のメッシュの位置を突き合わせれば、**帯にデータがかかる都市が、正確に、機械的に分かる**
(行政界・代表点の距離による推定はしない。広い市で外れるため)。`city.py` の `catalog`・`suggest`・`add` が使う。

  索引の置き場: `<データ置き場>/catalog/index.json`(git の外。数 MB)。ZIP の URL が同じものは、取り直さない(`--refresh` で取り直す)。
  目録から消えた項目・(代表だけのとき)古い年度の項目は、更新のときに外す。分類の規則を変えたら、`SCHEMA` を上げる(古い索引は、全部取り直す)。
  負荷: 1 データセットの目次の読み取りは 平均 2 秒(0.6〜5.8 秒)。代表(市ごとの最新年度。約 307 件)で、並列 3・待ち時間つきで 約 3 分。1 回だけ。
  年度違い: 既定は市ごとの最新の年度だけ(`--all-years` で全部。約 450 件)。

使い方(普通は `city.py catalog ...` から):
    python3 -I tools/plateau/catalog.py build [--all-years] [--refresh] [--procs 3]
    python3 -I tools/plateau/catalog.py list [検索語]
    python3 -I tools/plateau/catalog.py --self-test
"""
import datetime
import json
import math
import os
import re
import sys
import time
import urllib.parse
import urllib.request

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import paths  # noqa: E402
from bldg_fetch import mesh3_bounds  # noqa: E402
from dem_mosaic_multi import HALF_W, file_bounds  # noqa: E402
from remote_zip import open_zip  # noqa: E402

API = "https://www.geospatial.jp/ckan/api/3/action/package_search"
PAGE = "https://www.geospatial.jp/ckan/dataset/"
NAME_RE = re.compile(r"^plateau-(\d{5})-([a-z0-9\-]+)-(\d{4})$")
FINE_RE = re.compile(r"_lod\d")                   # 細かい地形(LOD2・LOD3 の名前。`..._dem_6697_lod2_op.gml`。解凍後が巨大なものがある)。std の地形には入れない
BLDG_RE = re.compile(r"udx/bldg/(\d{8})_bldg_\d+(?:_[a-z]+)?(?:_op)?\.gml$")
LOD2_RE = re.compile(r"udx/bldg/(\d{8})_bldg_\d+_appearance/")
SCHEMA = 3                              # 索引の形式の版。分類の規則(名前の判定など)を変えたら上げる(古い索引は、全部取り直す)
TITLE_PREFIX = re.compile(r"3D都市モデル[（(]Project PLATEAU[）)]")
TITLE_YEAR = re.compile(r"[（(]\d{4}年度[）)]")


def index_path():
    """Return the index file path (JP: 索引のファイルのパス)."""
    return os.path.join(paths.data_root(), "catalog", "index.json")


def pick_zip(zips):
    """Pick the CityGML ZIP with the largest spec version `vN` from [(resource name, url)] (JP: 仕様の版 vN が最大の ZIP の URL)."""
    best, best_v = None, -1
    for nm, u in zips:
        m = re.search(r"v(\d+)", nm)
        v = int(m.group(1)) if m else 0
        if v > best_v:
            best, best_v = u, v
    return best


def zip_version(zips, url):
    """Return the spec version number of the chosen ZIP (JP: 選んだ ZIP の仕様の版)."""
    for nm, u in zips:
        if u == url:
            m = re.search(r"v(\d+)", nm)
            return int(m.group(1)) if m else 0
    return 0


def display_name(title):
    """Return the Japanese municipality name from a dataset title (JP: データセットのタイトルから、市区町村名)."""
    t = TITLE_YEAR.sub("", TITLE_PREFIX.sub("", title or "")).replace("\u3000", " ").strip()      # 全角の空白も(「2025年大阪・関西万博会場　3D都市モデル…」のような題)
    return t or title


def _say(msg):
    """Print and flush (JP: 出力して、すぐ書き出す。ファイルへのリダイレクトでも、進みが見える)."""
    print(msg, flush=True)


def fetch_datasets(log=None):
    """Return the municipality datasets of the CKAN catalog (JP: 目録(CKAN)から、市区町村ごとのデータセットを全件)."""
    log = log or _say
    rows, start, count = [], 0, None
    while count is None or start < count:
        q = urllib.parse.urlencode({"q": "plateau", "rows": 100, "start": start})
        try:
            with urllib.request.urlopen("%s?%s" % (API, q), timeout=60) as r:
                res = json.load(r)["result"]
        except (OSError, ValueError) as e:
            raise ConnectionError("PLATEAU の目録(%s)を取得できない: %s" % (API, e)) from e
        rows += res["results"]
        count = res["count"]
        start += 100
        time.sleep(0.2)
    out, other = [], []
    for r in rows:
        m = NAME_RE.match(r["name"])
        zips = [(x.get("name") or "", x["url"]) for x in r.get("resources", []) if x["url"].endswith(".zip") and "CityGML" in (x.get("name") or "")]
        if not m or not zips:
            other.append(r["name"])
            continue
        url = pick_zip(zips)
        out.append({"key": "%s-%s" % (m.group(1), m.group(3)), "code": m.group(1), "romaji": m.group(2), "year": int(m.group(3)),
                    "display": display_name(r.get("title")), "zip_url": url, "version": zip_version(zips, url), "page": PAGE + r["name"]})
    log("目録: データセット %d 件(CityGML の ZIP がある市区町村のデータセット %d 件、市区町村コード %d 種類。ほか %d 件)" % (
        len(rows), len(out), len({d["code"] for d in out}), len(other)))
    return out, other


def classify(infos):
    """Classify the members of a PLATEAU ZIP into mesh lists (JP: ZIP の目次(ZipInfo の並び)を、メッシュの一覧に分類する).

    地形は、ファイル名に `_lod2`・`_lod3` を含まないもの(std)の名前を、そのまま持つ(`file_bounds` が範囲を出す)。細かい地形(`dem_lod3` の名前。LOD2・LOD3 の両方)は、数と大きさだけ。
    """
    bldg, lod2 = set(), set()
    dem_std, lod3_n, lod3_u = [], 0, 0
    b_u = d_u = d_c = 0
    for i in infos:
        n = i.filename
        m = BLDG_RE.search(n)
        if m:
            bldg.add(m.group(1))
            b_u += i.file_size
            continue
        m = LOD2_RE.search(n)
        if m:
            lod2.add(m.group(1))
            continue
        if "/dem/" in n and n.endswith(".gml"):
            if FINE_RE.search(os.path.basename(n)):
                lod3_n += 1
                lod3_u += i.file_size
            else:
                dem_std.append(os.path.basename(n))
                d_u += i.file_size
                d_c += i.compress_size
    return {"bldg": sorted(bldg), "lod2": sorted(lod2), "dem_std": sorted(dem_std), "dem_lod3": {"files": lod3_n, "usize": lod3_u},
            "bldg_usize": b_u, "dem_std_usize": d_u, "dem_std_csize": d_c}


def _worker(job):
    """Read the table of contents of one ZIP (JP: 1 つの ZIP の目次を読んで分類する)."""
    d, sleep_s = job
    try:
        zf = open_zip(d["zip_url"])
        infos = zf.infolist()
        entry = dict(d)
        entry.update(classify(infos))
        entry["entries"] = len(infos)
        entry["indexed"] = datetime.datetime.now().astimezone().isoformat(timespec="seconds")
        entry["ok"] = True
    except Exception as e:                                           # noqa: BLE001  ネットワークの失敗は、記録して続ける(再実行で取り直す)
        entry = dict(d)
        entry.update({"ok": False, "error": "%s: %s" % (type(e).__name__, e)})
    time.sleep(sleep_s)
    return entry


def load_index():
    """Load the index (JP: 索引を読む。無ければ空)."""
    try:
        with open(index_path(), encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return {"datasets": {}, "built": None}


def save_index(idx):
    """Save the index atomically (JP: 索引を、一時ファイル経由で保存する)."""
    p = index_path()
    os.makedirs(os.path.dirname(p), exist_ok=True)
    tmp = p + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(idx, f, ensure_ascii=False)
    os.replace(tmp, p)


def representatives(datasets):
    """Keep the newest fiscal year (then the largest version) per municipality code (JP: 市区町村ごとの、最新の年度のデータセット)."""
    best = {}
    for d in datasets:
        cur = best.get(d["code"])
        if cur is None or (d["year"], d["version"]) > (cur["year"], cur["version"]):
            best[d["code"]] = d
    return sorted(best.values(), key=lambda d: d["code"])


def build(all_years=False, refresh=False, procs=3, sleep_s=0.3, log=None):
    """Build or update the index; return it (JP: 索引を作る・更新する。変わっていないものは取り直さない)."""
    log = log or _say
    datasets, other = fetch_datasets(log)
    todo_all = datasets if all_years else representatives(datasets)
    idx = load_index()
    if idx.get("schema") != SCHEMA:                      # 古い形式の索引(分類の規則が違う)は、全部取り直す
        if idx.get("datasets"):
            log("索引の形式が古い(版 %s → %s)。全部取り直す" % (idx.get("schema"), SCHEMA))
        idx = {"datasets": {}, "built": None}
    idx["schema"] = SCHEMA
    have = idx.setdefault("datasets", {})
    wanted = {d["key"] for d in todo_all}
    for k in [k for k in have if k not in wanted]:       # 目録から消えた項目・(代表だけのとき)古い年度の項目は、索引から外す(同じ市が複数の行に出ない)
        del have[k]
    todo = [d for d in todo_all if refresh or not have.get(d["key"], {}).get("ok") or have[d["key"]].get("zip_url") != d["zip_url"]]
    log("索引: 対象 %d 件、読み込み済み %d 件、これから目次を読む %d 件(並列 %d)" % (len(todo_all), len(todo_all) - len(todo), len(todo), procs))
    t0 = time.time()
    done = failed = 0
    if todo:
        ctx = paths.mp_context()
        with ctx.Pool(procs) as pool:
            for entry in pool.imap_unordered(_worker, [(d, sleep_s) for d in todo], chunksize=1):
                have[entry["key"]] = entry
                done += 1
                failed += 0 if entry.get("ok") else 1
                if done % 20 == 0 or done == len(todo):
                    idx["built"] = datetime.datetime.now().astimezone().isoformat(timespec="seconds")
                    save_index(idx)                                  # 途中でも保存する(中断しても、続きから)
                    el = time.time() - t0
                    log("  [%d/%d] %.0f 秒(残り 約 %.0f 秒)失敗 %d" % (done, len(todo), el, el / done * (len(todo) - done), failed))
    idx["built"] = datetime.datetime.now().astimezone().isoformat(timespec="seconds")
    idx["other"] = other
    save_index(idx)
    log("索引を保存: %s(%d 件。失敗 %d 件は、もう一度 build で取り直す)" % (index_path(), len(have), sum(1 for e in have.values() if not e.get("ok"))))
    return idx


# --- 計画の帯との突き合わせ ---------------------------------------------------------------

def plan_segments(plan):
    """Return the segments of a plan as [(lat, lon, bearing_rad, length_m)] (JP: 計画の区間(区間なしの旧い形も)を返す)."""
    segs = plan.get("segments") or [{"center": plan["center"], "bearing_deg": plan["bearing_deg"], "length_m": plan.get("length_m", 30000.0)}]
    return [(g["center"]["lat"], g["center"]["lon"], math.radians(g["bearing_deg"]), g.get("length_m", 30000.0)) for g in segs]


def in_strip_many(plan, lat, lon, pad):
    """Vectorised version of dem_mosaic_multi.in_strip: which points are in the strip widened by pad (JP: 点(配列)が、帯(広げた)に入るか)."""
    lat, lon = np.asarray(lat, float), np.asarray(lon, float)
    pad = np.broadcast_to(np.asarray(pad, float), lat.shape)
    hit = np.zeros(lat.shape, bool)
    for lat0, lon0, b, length in plan_segments(plan):
        mlat, mlon = 111000.0, 111320.0 * math.cos(math.radians(lat0))
        dx, dy = (lon - lon0) * mlon, (lat - lat0) * mlat
        a = dx * math.sin(b) + dy * math.cos(b)
        xr = dx * math.cos(b) - dy * math.sin(b)
        hit |= (np.abs(a) <= length / 2 + pad) & (np.abs(xr) <= HALF_W + pad)
    return hit


def rects_of(entry):
    """Return (dem_rects, bldg_rects, lod2_rects) as arrays of (lat0, lon0, lat1, lon1) (JP: 索引の項目のメッシュの長方形)."""
    dem = [b for b in (file_bounds(n) for n in entry.get("dem_std", [])) if b]
    bl = [mesh3_bounds(c) for c in entry.get("bldg", [])]
    l2 = [mesh3_bounds(c) for c in entry.get("lod2", [])]
    f = lambda r: np.array(r, float).reshape(-1, 4)       # noqa: E731
    return f(dem), f(bl), f(l2)


def rect_hits(plan, rects, margin_m=300.0):
    """Return a boolean mask: the rectangles that touch the strip (JP: 帯にかかる長方形(中心が帯の内側 + 半対角 + 余裕))."""
    if len(rects) == 0:
        return np.zeros(0, bool)
    lat, lon = (rects[:, 0] + rects[:, 2]) / 2, (rects[:, 1] + rects[:, 3]) / 2
    half = 0.5 * np.hypot((rects[:, 2] - rects[:, 0]) * 111000.0, (rects[:, 3] - rects[:, 1]) * 111320.0 * np.cos(np.radians(lat)))     # 経度の換算は、緯度ごと(南の沖縄で小さく見積もらない)
    return in_strip_many(plan, lat, lon, margin_m + half)


def strip_samples(plan, step_a=250.0, lateral=(-1400.0, -700.0, 0.0, 700.0, 1400.0)):
    """Return sample points (lat, lon, axial index) inside the strip (JP: 帯の中の標本点。被覆率の計算用。軸方向の位置 = 区間をつなげた通し)."""
    lats, lons, axial = [], [], []
    base = 0.0
    for lat0, lon0, b, length in plan_segments(plan):
        mlat, mlon = 111000.0, 111320.0 * math.cos(math.radians(lat0))
        for a in np.arange(-length / 2 + step_a / 2, length / 2, step_a):
            for lt in lateral:
                dx = a * math.sin(b) + lt * math.cos(b)
                dy = a * math.cos(b) - lt * math.sin(b)
                lats.append(lat0 + dy / mlat)
                lons.append(lon0 + dx / mlon)
                axial.append(base + a + length / 2)
        base += length
    return np.array(lats), np.array(lons), np.array(axial)


def covered(points, rects):
    """Return a boolean mask: the sample points inside any rectangle (JP: 標本点が、どれかの長方形の中にあるか)."""
    lat, lon = points[0], points[1]
    out = np.zeros(lat.shape, bool)
    for r in rects:
        out |= (lat >= r[0]) & (lat <= r[2]) & (lon >= r[1]) & (lon <= r[3])
    return out


def match(plan, index, have_codes=(), margin_m=300.0):
    """Match the plan strip with the index; return candidate rows sorted by gain (JP: 帯にかかる都市の一覧(被覆の増加の大きい順)を返す).

    各行: 都市・年度・帯にかかる地形/建物/LOD2 のメッシュ数・取得量の見積もり・今の設定にあるか・その都市のメッシュがある帯の割合(covers)・
    今の設定の都市のメッシュの外にある分(gain。**下限**: 市境のメッシュは、複数の市が持つ(各市は、自分の市域の中だけを持つ)ので、重なる分も、実際には足りないことがある)。
    have_codes = 今の設定の市区町村コード(`code`)。
    """
    pts = strip_samples(plan)
    rows, have_rects = [], []
    entries = [e for e in index.get("datasets", {}).values() if e.get("ok")]
    prep = []
    for e in entries:
        dem, bl, l2 = rects_of(e)
        prep.append((e, dem, bl, l2, rect_hits(plan, dem, margin_m), rect_hits(plan, bl, margin_m), rect_hits(plan, l2, margin_m)))
    for e, dem, bl, l2, dh, bh, lh in prep:
        if e["code"] in have_codes:
            have_rects.append(dem[dh])
    cur = covered(pts, np.vstack(have_rects)) if have_rects and sum(len(x) for x in have_rects) else np.zeros(pts[0].shape, bool)
    for e, dem, bl, l2, dh, bh, lh in prep:
        if not (dh.any() or bh.any()):
            continue
        mine = covered(pts, dem[dh]) if dh.any() else np.zeros(pts[0].shape, bool)
        nd = int(dh.sum())
        per_c = e["dem_std_csize"] / max(1, len(e["dem_std"]))
        per_u = e["dem_std_usize"] / max(1, len(e["dem_std"]))
        notes = []
        if not e["dem_std"]:
            notes.append("地形が無い(std)" + ("。LOD3 だけ(巨大)" if e["dem_lod3"]["files"] else ""))
        elif e["dem_lod3"]["files"]:
            notes.append("LOD3 もある(使わない)")
        if not e["lod2"]:
            notes.append("LOD2 のテクスチャ無し")
        if not bh.any():
            notes.append("帯に建物なし")
        rows.append({"key": e["key"], "code": e["code"], "display": e["display"], "year": e["year"], "version": e["version"], "zip_url": e["zip_url"],
                     "romaji": e["romaji"], "dem_files": nd, "bldg_meshes": int(bh.sum()), "lod2_meshes": int(lh.sum()),
                     "dem_csize_gb": nd * per_c / 1e9, "dem_usize_gb": nd * per_u / 1e9, "have": e["code"] in have_codes,
                     "covers": float(mine.mean()), "gain": float((mine & ~cur).mean()), "notes": notes})
    rows.sort(key=lambda r: (not r["have"], -r["covers"], -r["gain"]))             # 設定にあるものを先に。あとは、帯にかかる割合の大きい順
    return rows, float(cur.mean())


def entry_for(index, code_or_kw, year=None):
    """Find index entries by municipality code or by a search word (JP: 市区町村コード(5 桁)または検索語で、索引の項目を探す。年度つき)."""
    found = []
    for e in index.get("datasets", {}).values():
        if code_or_kw in (e["code"], e["romaji"]) or code_or_kw in e["display"] or code_or_kw in e["key"]:
            if year is None or e["year"] == int(year):
                found.append(e)
    found.sort(key=lambda e: (e["code"], -e["year"], -e["version"]))
    return found


# --- 自己検査 ---------------------------------------------------------------

def self_test():
    """Self test with a fake index (no network) (JP: 偽の索引で、突き合わせ・被覆・分類を自己検査する)."""
    class Z:
        def __init__(self, n, s, c=None):
            self.filename, self.file_size, self.compress_size = n, s, c or s // 5
    infos = [Z("udx/bldg/51377588_bldg_6697_op.gml", 1000), Z("udx/bldg/51377589_bldg_6697_op.gml", 2000),
             Z("udx/bldg/51377588_bldg_6697_appearance/a.jpg", 5), Z("udx/dem/51377588_dem_6697_op.gml", 4000),
             Z("udx/dem/513775894_dem_6697_lod3_op.gml", 9000), Z("udx/tran/51377588_tran_6697_op.gml", 7)]
    c = classify(infos)
    fails = 0

    def check(msg, ok):
        nonlocal fails
        print(("  OK " if ok else "  NG ") + msg)
        fails += 0 if ok else 1
    check("建物 2 メッシュ・LOD2 1 メッシュ・地形 std 1 ファイル・lod3 1 ファイル",
          c["bldg"] == ["51377588", "51377589"] and c["lod2"] == ["51377588"] and c["dem_std"] == ["51377588_dem_6697_op.gml"] and c["dem_lod3"]["files"] == 1)
    check("大きさの集計", c["bldg_usize"] == 3000 and c["dem_std_usize"] == 4000 and c["dem_lod3"]["usize"] == 9000)
    check("市区町村名の取り出し", display_name("3D都市モデル（Project PLATEAU）浜松市（2023年度）") == "浜松市" and display_name("3D都市モデル(Project PLATEAU)浜松市(2022年度)") == "浜松市")
    check("`_psc_op`・`_op` 無しの建物の名前、`_lod2` の細かい地形の分類", BLDG_RE.search("udx/bldg/52382287_bldg_6697_psc_op.gml") and BLDG_RE.search("udx/bldg/60403404_bldg_6697.gml")
          and classify([Z("udx/dem/53390278_dem_6697_lod2_op.gml", 5), Z("udx/dem/533902_dem_6697_op.gml", 7)])["dem_lod3"]["files"] == 1)
    check("題が変則でも、市区町村名を取り出す", display_name("2025年大阪・関西万博会場\u30003D都市モデル（Project PLATEAU）（2025年度）") == "2025年大阪・関西万博会場")
    check("版が最大の ZIP", pick_zip([("CityGML（v1）", "a"), ("CityGML（v3）", "c"), ("CityGML（v2）", "b")]) == "c")
    ds = [{"key": "1-2022", "code": "1", "year": 2022, "version": 2}, {"key": "1-2023", "code": "1", "year": 2023, "version": 3}, {"key": "2-2024", "code": "2", "year": 2024, "version": 1}]
    check("市ごとに最新の年度を代表にする", [d["key"] for d in representatives(ds)] == ["1-2023", "2-2024"])
    # 偽の索引: 浜松(8 桁メッシュ 51377588 付近)と、遠い都市
    b = file_bounds("udx/dem/51377588_dem_6697_op.gml")
    mid = ((b[0] + b[2]) / 2, (b[1] + b[3]) / 2)
    plan2 = {"segments": [{"center": {"lat": mid[0], "lon": mid[1]}, "bearing_deg": 90.0, "length_m": 10000.0}]}
    near = {"key": "22130-2023", "code": "22130", "year": 2023, "version": 4, "romaji": "hamamatsu-shi", "display": "浜松市", "zip_url": "u", "ok": True,
            "dem_std": ["51377588_dem_6697_op.gml", "51377578_dem_6697_op.gml"], "dem_lod3": {"files": 0, "usize": 0}, "bldg": ["51377588"], "lod2": [],
            "dem_std_usize": 8000, "dem_std_csize": 2000}
    far = {"key": "13100-2023", "code": "13100", "year": 2023, "version": 4, "romaji": "tokyo", "display": "東京", "zip_url": "v", "ok": True,
           "dem_std": ["53394611_dem_6697_op.gml"], "dem_lod3": {"files": 0, "usize": 0}, "bldg": ["53394611"], "lod2": ["53394611"], "dem_std_usize": 10, "dem_std_csize": 5}
    idx = {"datasets": {near["key"]: near, far["key"]: far}}
    rows, cur = match(plan2, idx)
    check("帯にかかる都市だけが候補(遠い都市は出ない)", [r["code"] for r in rows] == ["22130"])
    check("候補の地形ファイル数・建物メッシュ数・LOD2 無しの注意", rows[0]["dem_files"] >= 1 and rows[0]["bldg_meshes"] == 1 and any("LOD2" in n for n in rows[0]["notes"]))
    check("設定に無い都市を足すと、被覆が増える(今の被覆 0)", cur == 0.0 and rows[0]["gain"] > 0.0 and not rows[0]["have"])
    rows2, cur2 = match(plan2, idx, have_codes=("22130",))
    check("設定にある都市は have になり、今の被覆に入る・増加 0", rows2[0]["have"] and cur2 > 0.0 and rows2[0]["gain"] == 0.0)
    check("検索: コード・ローマ字・名前・年度", [e["key"] for e in entry_for(idx, "22130")] == ["22130-2023"] and entry_for(idx, "浜松") and entry_for(idx, "hamamatsu-shi") and not entry_for(idx, "浜松", year=2020))
    pts = strip_samples(plan2)
    check("標本点が帯の中にある(すべて in_strip_many が真)", bool(in_strip_many(plan2, pts[0], pts[1], 1.0).all()))
    try:                                                     # 並列処理(Pool)を、実際に 1 回通す(spawn でも worker が動くか。接続できない URL は、失敗として返る)
        with paths.mp_context().Pool(2) as pool:
            got = list(pool.imap_unordered(_worker, [({"key": "k%d" % i, "zip_url": "http://127.0.0.1:9/x.zip"}, 0.0) for i in range(3)]))
        check("Pool(%s)で worker が動く(接続できない URL は ok=False で返る)" % paths.mp_context().get_start_method(), len(got) == 3 and not any(e["ok"] for e in got))
    except Exception as e:                                   # noqa: BLE001
        check("Pool で worker が動く: %s: %s" % (type(e).__name__, e), False)
    print("catalog 自己検査: %s" % ("OK" if not fails else "NG %d 件" % fails))
    return fails


def main():
    """Command line entry point (JP: コマンドラインの入口)."""
    a = sys.argv[1:]
    if a == ["--self-test"]:
        return 1 if self_test() else 0
    if not a or a[0] in ("-h", "--help"):
        print(__doc__)
        return 0
    if a[0] == "build":
        procs = int(a[a.index("--procs") + 1]) if "--procs" in a else 3
        build("--all-years" in a, "--refresh" in a, procs)
        return 0
    if a[0] == "list":
        idx = load_index()
        kw = a[1] if len(a) > 1 else ""
        for e in sorted(idx.get("datasets", {}).values(), key=lambda e: e["key"]):
            if kw in e["display"] or kw in e["romaji"] or kw in e["code"]:
                print("%s %s %d 年度 v%d  地形 %d・建物 %d・LOD2 %d%s" % (e["code"], e["display"], e["year"], e["version"], len(e.get("dem_std", [])),
                                                                      len(e.get("bldg", [])), len(e.get("lod2", [])), "" if e.get("ok") else "  (未取得)"))
        return 0
    print(__doc__)
    return 1


if __name__ == "__main__":
    sys.exit(main())
