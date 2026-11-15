"""Find the LOD2 buildings along a planned strip by scanning the building GML files (the table of contents cannot tell).

JP: 計画の帯にかかる建物の GML を読んで、**LOD2 の建物の位置**を調べる(2026-11-15)。ZIP の目次から分かるのは「テクスチャつき LOD2 のメッシュ」だけで、
**形状だけの LOD2**(浜松市など)は、GML の中身を読まないと分からない。plan の地図の「この帯の LOD2 を調べる」ボタン(`map_server.py`)と、
`city.py <都市> lod2-scan` が使う(中身は共通)。

  - 帯にかかる建物のメッシュ(`bldg_fetch.plan_overlaps`)の GML を、ZIP から取る。取った GML は、**共有の GML キャッシュ**(`<作業フォルダ>/gml_cache/`)に置く
    (あとの `bldg` 段階が、同じファイルを取り直さない。`bldg_fetch.py --cache`)。
  - 1 ファイルごとの調べた結果(LOD2 の建物の位置)も、キャッシュする(`<作業フォルダ>/lod2scan/`。ZIP の CRC・大きさが同じなら、読み直さない)。帯を動かして調べ直しても、速い。
  - 結果: LOD2 の建物の位置 [緯度, 経度, 帯の中か]、メッシュごとの数、合計。
負荷: 浜松の帯(約 100 ファイル・約 1 GB)で、初回は数分。接続は 1 本・ファイルの間に待ち時間(PLATEAU のサーバーへの配慮)。

使い方(普通は `city.py <都市> lod2-scan` または plan の地図のボタンから):
    python3 -I tools/plateau/lod2_scan.py --self-test
"""
import datetime
import json
import os
import re
import sys
import time

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bldg_to_strip as B  # noqa: E402
from bldg_fetch import NAME, _tmp_name, fetch_member, plan_overlaps, url_key  # noqa: E402
from catalog import in_strip_many  # noqa: E402
from remote_zip import open_zip  # noqa: E402

POSLIST = re.compile(r"<gml:posList[^>]*>([^<]*)</gml:posList>")
SCAN_VERSION = 2          # 結果の形式・判定の版。変えたら、古いキャッシュは使わない(v1: lod2Solid の中の座標から位置を取っていた。浜松は xlink の参照だけで 0 棟になった)


def parse_lod2(text):
    """Return (number of buildings, [[lat, lon], ...] of the LOD2 buildings) from one GML text.

    JP: 1 つの GML から、建物の数と、LOD2 の建物(`lod2Solid` がある)の位置を返す。LOD2 が無いファイルは、すぐに戻る。
    位置は、**足跡(lod0RoofEdge / lod0FootPrint)の頂点の平均**。無ければ lod1Solid、それも無ければ、建物の最初の座標の並び。
    (`lod2Solid` の中は、面への参照(`xlink:href`)だけで、座標を持たないことがある。浜松市。)
    """
    n = text.count("<bldg:Building ")
    out = []
    if "lod2Solid" not in text:
        return n, out
    for m in B.BUILDING.finditer(text):
        b = m.group(0)
        if "lod2Solid" not in b:
            continue
        pm = None
        for rx in (B.LOD0, B.LOD0_FOOT, B.SOLID):                     # 足跡 → lod1Solid → 建物の最初の座標。要素があっても座標が無ければ、次の候補へ
            lm = rx.search(b)
            pm = POSLIST.search(lm.group(0)) if lm else None
            if pm:
                break
        if not pm:
            pm = POSLIST.search(b)
        if not pm:
            continue
        v = np.array(pm.group(1).split(), dtype=np.float64)
        if v.size % 3 == 0 and v.size >= 9:
            pts = v.reshape(-1, 3)
            out.append([round(float(pts[:, 0].mean()), 6), round(float(pts[:, 1].mean()), 6)])
    return n, out


def _cache_ok(path, info, key=""):
    """Whether the per-file scan cache matches the ZIP member (JP: ファイルごとの結果のキャッシュが、ZIP のメンバーと合うか)."""
    try:
        with open(path, encoding="utf-8") as f:
            c = json.load(f)
        return c.get("crc") == info.CRC and c.get("size") == info.file_size and c.get("v") == SCAN_VERSION and c.get("key") == key
    except (OSError, ValueError):
        return False


def scan(plan, datasets, gml_cache, scan_cache, margin=300.0, sleep_s=0.3, progress=None, open_zip_fn=open_zip):
    """Scan the building GML files that touch the plan's strip; return the result dict.

    JP: 帯にかかる建物の GML を調べる。datasets = 設定の datasets(`bldg` が true のもの)。progress(done, total, message) は、進みの通知(任意)。
    """
    progress = progress or (lambda *a: None)
    jobs = []
    for d in datasets:
        if not d.get("bldg", True):
            continue
        zf = open_zip_fn(d["zip_url"])
        key = url_key(d["zip_url"])                                  # GML のキャッシュは、ZIP の URL(年度)ごと
        for info in zf.infolist():
            m = NAME.search(info.filename) if "/bldg/" in info.filename and info.filename.endswith(".gml") else None
            if m and plan_overlaps(m.group(1), plan, margin):
                jobs.append((d["name"], zf, info, key))
    total = len(jobs)
    per_ds, points = {}, []
    t0 = time.time()
    for i, (name, zf, info, key) in enumerate(jobs):
        dst_name = "%s__%s" % (name, os.path.basename(info.filename))
        cpath = os.path.join(scan_cache, dst_name + ".json")
        if _cache_ok(cpath, info, key):
            with open(cpath, encoding="utf-8") as f:
                c = json.load(f)
            note = "キャッシュ"
        else:
            gml = os.path.join(gml_cache, key, dst_name)
            os.makedirs(os.path.dirname(gml), exist_ok=True)
            if not os.path.exists(gml) or os.path.getsize(gml) != info.file_size:        # 無い・大きさが違う(古い年度・書きかけ)なら、取り直す
                if os.path.exists(gml):
                    os.remove(gml)
                fetch_member(zf, info.filename, gml)                        # 取得して、共有キャッシュ(gml_cache)に置く(あとの bldg 段階が使う)
                time.sleep(sleep_s)
            with open(gml, encoding="utf-8") as f:
                n, lod2 = parse_lod2(f.read())
            c = {"v": SCAN_VERSION, "key": key, "crc": info.CRC, "size": info.file_size, "n_bldg": n, "lod2": lod2}
            os.makedirs(scan_cache, exist_ok=True)
            tmp = _tmp_name(cpath)
            with open(tmp, "w", encoding="utf-8") as f:
                json.dump(c, f)
            os.replace(tmp, cpath)
            note = "取得"
        s = per_ds.setdefault(name, {"files": 0, "n_bldg": 0, "n_lod2": 0})
        s["files"] += 1
        s["n_bldg"] += c["n_bldg"]
        s["n_lod2"] += len(c["lod2"])
        points += c["lod2"]
        progress(i + 1, total, "%d/%d %s(%s。経過 %.0f 秒)" % (i + 1, total, dst_name, note, time.time() - t0))
    inside = in_strip_many(plan, [p[0] for p in points], [p[1] for p in points], 0.0) if points else np.zeros(0, bool)
    lod2 = [[p[0], p[1], bool(k)] for p, k in zip(points, inside)]
    return {"segments": plan.get("segments") or [{"center": plan["center"], "bearing_deg": plan["bearing_deg"], "length_m": plan.get("length_m", 30000.0)}],
            "files": total, "n_bldg": sum(s["n_bldg"] for s in per_ds.values()), "n_lod2": len(lod2), "n_lod2_in_strip": int(inside.sum()) if len(points) else 0,
            "datasets": per_ds, "lod2": lod2, "created": datetime.datetime.now().astimezone().isoformat(timespec="seconds")}


def summary(r):
    """Return a one-line summary (JP: 結果の 1 行の要約)."""
    return "LOD2 の建物 %d 棟(帯の中 %d 棟)/ 調べた建物 %d 棟・GML %d ファイル" % (r["n_lod2"], r["n_lod2_in_strip"], r["n_bldg"], r["files"])


def self_test():
    """Self test with fake GML text and a fake ZIP (no network) (JP: 偽の GML・偽の ZIP で、自己検査する)."""
    import tempfile
    fails = 0

    def check(msg, ok):
        nonlocal fails
        print(("  OK " if ok else "  NG ") + msg)
        fails += 0 if ok else 1
    b1 = ("<bldg:Building gml:id='a'><bldg:lod1Solid><gml:posList>35.0 139.0 0 35.0 139.001 0 35.001 139.001 5</gml:posList></bldg:lod1Solid></bldg:Building>")
    b2 = ("<bldg:Building gml:id='b'><bldg:lod2Solid><gml:posList>35.0 139.0 0 35.0 139.002 0 35.002 139.002 6 35.0 139.0 0</gml:posList></bldg:lod2Solid></bldg:Building>")
    n, pts = parse_lod2("<x>" + b1 + b2 + "</x>")
    check("建物 2 棟・LOD2 は 1 棟(位置は座標の平均)", n == 2 and len(pts) == 1 and 35.0 <= pts[0][0] <= 35.002 and 139.0 <= pts[0][1] <= 139.002)
    b3 = ("<bldg:Building gml:id='c'><bldg:lod0FootPrint><gml:posList>36.0 140.0 0 36.0 140.002 0 36.002 140.002 0 36.0 140.0 0</gml:posList></bldg:lod0FootPrint>"
          "<bldg:lod2Solid><gml:Solid><gml:exterior><gml:CompositeSurface><gml:surfaceMember xlink:href='#poly1'/></gml:CompositeSurface></gml:exterior></gml:Solid></bldg:lod2Solid></bldg:Building>")
    n, pts = parse_lod2("<x>" + b3 + "</x>")
    check("lod2Solid が面への参照(xlink)だけでも、足跡から位置を取れる(浜松市の形式)", n == 1 and len(pts) == 1 and 36.0 <= pts[0][0] <= 36.002)
    n, pts = parse_lod2("<x>" + b1 + "</x>")
    check("LOD2 が無いファイルは、LOD2 0 棟", n == 1 and pts == [])

    class Info:
        def __init__(self, name, size):
            self.filename, self.file_size, self.CRC, self.compress_size = name, size, 123, size // 4

    class FakeZip:
        def __init__(self):
            self.reads = 0
            self.members = {"udx/bldg/53394611_bldg_6697_op.gml": ("<x>" + b1 + b2 + "</x>").encode(), "udx/bldg/53390000_bldg_6697_op.gml": b"<x></x>"}

        def infolist(self):
            return [Info(k, len(v)) for k, v in self.members.items()] + [Info("udx/dem/x.gml", 1)]

        def read(self, name):
            self.reads += 1
            return self.members[name]
    z = FakeZip()
    tmp = tempfile.mkdtemp()
    from bldg_fetch import mesh3_bounds
    la0, lo0, la1, lo1 = mesh3_bounds("53394611")
    plan = {"segments": [{"center": {"lat": (la0 + la1) / 2, "lon": (lo0 + lo1) / 2}, "bearing_deg": 90.0, "length_m": 4000.0}]}
    ds = [{"name": "tokyo", "zip_url": "u", "bldg": True}]
    msgs = []
    r = scan(plan, ds, os.path.join(tmp, "gml"), os.path.join(tmp, "scan"), sleep_s=0, progress=lambda *a: msgs.append(a), open_zip_fn=lambda u: z)
    check("帯にかかる 1 ファイルだけを取得(遠いメッシュ・地形は取らない)", r["files"] == 1 and z.reads == 1)
    check("結果: 建物 2 棟・LOD2 1 棟", r["n_bldg"] == 2 and r["n_lod2"] == 1 and r["datasets"]["tokyo"]["n_lod2"] == 1)
    check("GML が共有キャッシュ(ZIP の URL の鍵のフォルダ)に置かれる(あとの bldg 段階が使う)", os.path.exists(os.path.join(tmp, "gml", url_key("u"), "tokyo__53394611_bldg_6697_op.gml")))
    check("進みの通知(1/1)", msgs and msgs[-1][0] == 1 and msgs[-1][1] == 1)
    r2 = scan(plan, ds, os.path.join(tmp, "gml"), os.path.join(tmp, "scan"), sleep_s=0, open_zip_fn=lambda u: z)
    check("2 回目は、キャッシュ(取り直さない・読み直さない)", z.reads == 1 and r2["n_lod2"] == 1)
    # 年度の更新(ZIP の URL が変わる): 同じ名前のメッシュでも、古い GML・古い結果を使い回さない
    z2 = FakeZip()
    z2.members = {"udx/bldg/53394611_bldg_6697_op.gml": ("<x>" + b1 + "</x>").encode()}                  # 新しい年度: LOD2 が無い
    r3 = scan(plan, [{"name": "tokyo", "zip_url": "u2", "bldg": True}], os.path.join(tmp, "gml"), os.path.join(tmp, "scan"), sleep_s=0, open_zip_fn=lambda u: z2)
    check("新しい年度(別の URL)は、古い GML・古い結果を使い回さず、取り直す(LOD2 0 棟)", r3["n_lod2"] == 0 and z2.reads == 1)
    check("LOD2 の位置に、帯の中かの印が付く", len(r2["lod2"]) == 1 and isinstance(r2["lod2"][0][2], bool))
    check("要約の文", "LOD2 の建物 1 棟" in summary(r2))
    print("lod2_scan 自己検査: %s" % ("OK" if not fails else "NG %d 件" % fails))
    return fails


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        sys.exit(1 if self_test() else 0)
    sys.exit(__doc__)
