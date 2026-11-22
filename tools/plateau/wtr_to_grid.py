"""Rasterize the water body (wtr) surfaces of a PLATEAU ZIP onto an existing height grid.

JP: PLATEAU の CityGML 配布 ZIP の中の水部モデル(udx/wtr/*.gml、LOD1 の面)を、`dem_mosaic.py` または
`dem_to_grid.py` が作った格子(`meta.json` の原点・升の大きさ・換算)と同じ升に、変換する。
PLATEAU の地形(TIN)には水面が無い(湖は三角形の無い穴)ので、湖と川の位置と水面の高さは、こちらから取る。

  各水域(wtr:WaterBody)の wtr:class と、LOD1 の面(三角形に分かれている。3 次元の座標 = 緯度・経度・水面の高さ)を読む。
  升は、三角形が覆う升(升の中心が三角形の中)をすべて塗る(湖の三角形は数百 m で、升より大きい)。水面の高さは、升の中心での
  三角形の面(重心座標で補間)の高さ。細くて、どの升の中心も入らない三角形は、重心の升だけを塗る(細い川が消えないように)。
  クラス(`water_class.npy`、uint8): 0 = 水なし、1 = 河川(wtr:class 1030)、2 = 湖沼(1060)、3 = それ以外(1190 ほか)。
    class の意味は、奥多摩 2025 年度で、面積・高さから確かめた(2026-11-03): 1060 は 3.67 km2、水面の高さの中央値 521 m(奥多摩湖など)、
    1030 は小さな面が多く、高さが川沿いに変わる(河川)、1190 は面積 0。codelist(WaterBody_class.xml)は未確認。
  水面の高さ(`water_surface_m.npy`、float32): 水の升の水面の高さ(m)。水なしは NaN。
  1 つの升に、複数のクラスの三角形が重なるときは、升の中心を覆った三角形の数が多いクラスにする(同数なら、湖沼 > 河川 > その他)。
  中心を覆った三角形が無い升(細い三角形の重心だけ)は、それより弱い。高さは、選ばれたクラスの三角形の平均。
  **内側の環(gml:interior。島など)がある面は未対応**で、止まる(内側も水として塗ってしまうため)。点が 5 つ以上の環
  (扇形に分けると、凹んだ形で、陸まで塗る)は、数を警告する(奥多摩 2025 年度の水部は、すべて三角形で、内側の環は 0)。

使い方:
    python3 -I tools/plateau/wtr_to_grid.py <CityGML ZIP の URL> [<URL> ...] <格子のフォルダ(meta.json がある所)> [--force]
      URL は複数でよい(`dem_mosaic_multi.py` の格子。複数の市の水部を、1 つの格子へ足す。URL は、格子の meta の `sources` のどれかであること)
    python3 -I tools/plateau/wtr_to_grid.py --self-test

出力は、同じフォルダに足す(`water_class.npy` `water_surface_m.npy`、`meta.json` の `water_bodies` に記録)。
**出力先(= 格子のフォルダ)は git の作業ツリーの外**(`check_outside_git`)。
"""
import datetime
import json
import os
import re
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from dem_to_grid import _tool_version, check_outside_git  # noqa: E402
from remote_zip import open_zip  # noqa: E402

CLASS_CODE = {"1030": 1, "1060": 2}            # それ以外は 3
CLASS_NAME = {1: "河川(1030)", 2: "湖沼(1060)", 3: "その他"}
BODY = re.compile(r"<wtr:WaterBody .*?</wtr:WaterBody>", re.S)
CLASS = re.compile(r"<wtr:class[^>]*>(\d+)</wtr:class>")
LOD1 = re.compile(r"<wtr:lod1MultiSurface>.*?</wtr:lod1MultiSurface>", re.S)
POSLIST = re.compile(r"<gml:posList[^>]*>([^<]*)</gml:posList>")
INTERIOR = re.compile(r"<gml:interior>.*?</gml:interior>", re.S)


def parse_water_gml(text):
    """Return (rings, stats) from one wtr GML text.

    JP: 水域ごとに、クラスと、LOD1 の面の外側のリング(点が 3 つ以上。最後は始点の繰り返し)を (クラス, (N, 3) の配列) の
    リストにして返す。stats は、内側のリング(gml:interior)の数と、点が 5 つ以上(三角形でない)の外側のリングの数。
    """
    out = []
    stats = {"interior": 0, "big": 0}
    for body in BODY.finditer(text):
        b = body.group(0)
        cm = CLASS.search(b)
        cls = CLASS_CODE.get(cm.group(1), 3) if cm else 3
        sm = LOD1.search(b)
        if not sm:
            continue
        surf = sm.group(0)
        interior_spans = [(m.start(), m.end()) for m in INTERIOR.finditer(surf)]
        for pm in POSLIST.finditer(surf):
            if any(a <= pm.start() < e for a, e in interior_spans):
                stats["interior"] += 1
                continue
            v = np.array(pm.group(1).split(), dtype=float)
            if v.size >= 9 and v.size % 3 == 0:
                if v.size > 12:
                    stats["big"] += 1
                out.append((cls, v.reshape(-1, 3)))
    return out, stats


def _sparse_sum(idx_list, z_list):
    """Return (unique cell indices, count per cell, sum of heights per cell) of covering triangles.

    JP: 升ごとに、覆った三角形の数と、高さの合計を出す(疎な集計。格子全体の配列を、クラスごとに持たない)。
    """
    if not idx_list:
        return np.empty(0, np.int64), np.empty(0), np.empty(0)
    idx = np.concatenate(idx_list)
    z = np.concatenate(z_list)
    u, inv = np.unique(idx, return_inverse=True)
    return u, np.bincount(inv).astype(float), np.bincount(inv, weights=z)


def rasterize_water(rings, meta):
    """Return (class grid, surface height grid) for rings on the grid described by meta.

    JP: リングを三角形の集まりとみなして(点が 4 つ = 三角形。それ以上は、先頭の点との扇形に分ける)、三角形が覆う升を
    すべて塗る(升の中心が三角形の中にあれば、その升は水)。水面の高さは、升の中心での面(重心座標で補間)の高さ。
    三角形が細くて、どの升の中心も入らないときは、重心の升だけを塗る(細い川が消えないように)が、中心を覆った三角形が
    ある升には勝てない。クラスは、升の中心を覆った三角形の数が多いもの(同数なら、湖沼 > 河川 > その他)。高さは、選ばれたクラスの平均。
    座標・高さに NaN があるリング、縮退した三角形は飛ばす。
    """
    rows, cols, cell = meta["rows"], meta["cols"], meta["cell_m"]
    lat0, lon0 = meta["origin_lat_deg"], meta["origin_lon_deg"]
    m_lat, m_lon = meta["m_per_deg_lat"], meta["m_per_deg_lon"]
    n_cells = rows * cols
    cen = {1: ([], []), 2: ([], []), 3: ([], [])}          # 升の中心を覆った三角形: クラス -> (升の番号の配列, 高さの配列)
    thin = {1: ([], []), 2: ([], []), 3: ([], [])}         # 細くて、重心の升だけを塗る三角形
    for cls, ring in rings:
        if not np.isfinite(ring).all():
            continue
        pts = ring[:-1] if np.array_equal(ring[0], ring[-1]) else ring       # 閉じた環の、最後の重複を除く
        if len(pts) < 3:
            continue
        x = (pts[:, 1] - lon0) * m_lon
        y = (pts[:, 0] - lat0) * m_lat
        z = pts[:, 2]
        for k in range(1, len(pts) - 1):           # 扇形に三角形へ
            tx = np.array([x[0], x[k], x[k + 1]])
            ty = np.array([y[0], y[k], y[k + 1]])
            tz = np.array([z[0], z[k], z[k + 1]])
            det = (ty[1] - ty[2]) * (tx[0] - tx[2]) + (tx[2] - tx[1]) * (ty[0] - ty[2])
            if abs(det) < 1e-9:
                continue
            c0 = max(int(np.floor(tx.min() / cell)), 0)
            c1 = min(int(np.floor(tx.max() / cell)), cols - 1)
            r0 = max(int(np.floor(ty.min() / cell)), 0)
            r1 = min(int(np.floor(ty.max() / cell)), rows - 1)
            if c1 < c0 or r1 < r0:
                continue                            # 格子の外
            gx = (np.arange(c0, c1 + 1) + 0.5) * cell
            gy = (np.arange(r0, r1 + 1) + 0.5) * cell
            px, py = np.meshgrid(gx, gy)
            w0 = ((ty[1] - ty[2]) * (px - tx[2]) + (tx[2] - tx[1]) * (py - ty[2])) / det
            w1 = ((ty[2] - ty[0]) * (px - tx[2]) + (tx[0] - tx[2]) * (py - ty[2])) / det
            w2 = 1.0 - w0 - w1
            inside = (w0 >= 0) & (w1 >= 0) & (w2 >= 0)
            if inside.any():
                rr, cc = np.nonzero(inside)
                cen[cls][0].append((r0 + rr) * cols + (c0 + cc))
                cen[cls][1].append(w0[inside] * tz[0] + w1[inside] * tz[1] + w2[inside] * tz[2])
            else:                                   # 細い三角形: 重心の升だけ
                gcx, gcy = tx.mean(), ty.mean()
                if 0 <= gcx < cols * cell and 0 <= gcy < rows * cell:
                    thin[cls][0].append(np.array([int(gcy / cell) * cols + int(gcx / cell)]))
                    thin[cls][1].append(np.array([tz.mean()]))
    cls_grid = np.zeros(n_cells, np.uint8)
    surface = np.full(n_cells, np.nan, np.float32)
    best_count = np.zeros(n_cells, np.float32)
    for source in (cen, thin):                      # 中心を覆った三角形が先。細い三角形は、空いた升だけ
        free = best_count == 0 if source is thin else None
        for cls in (3, 1, 2):                       # 後のクラスほど優先(同数なら、湖沼 > 河川 > その他)
            u, cnt, zs = _sparse_sum(*source[cls])
            if len(u) == 0:
                continue
            win = cnt >= best_count[u]
            if free is not None:
                win &= free[u]
            sel = u[win]
            best_count[sel] = cnt[win]
            cls_grid[sel] = cls
            surface[sel] = (zs[win] / cnt[win]).astype(np.float32)
    return cls_grid.reshape(rows, cols), surface.reshape(rows, cols)


def self_test():
    """Check parse_water_gml() and rasterize_water() on a tiny synthetic example.

    JP: 小さな合成データで、水部モデルの読み込みと格子化(位置・クラス・水面の高さ・範囲外)を確かめる。
    """
    failed = 0

    def expect(label, ok):
        nonlocal failed
        print("  %s %s" % ("OK" if ok else "NG", label))
        failed += 0 if ok else 1

    ring = "35.0001 139.0001 500 35.0001 139.0003 500 35.0003 139.0003 500 35.0001 139.0001 500"
    text = ('<wtr:WaterBody gml:id="a"><wtr:class codeSpace="x">1060</wtr:class><wtr:lod0MultiCurve><gml:posList>1 2 3</gml:posList></wtr:lod0MultiCurve>'
            '<wtr:lod1MultiSurface><gml:posList srsDimension="3">%s</gml:posList></wtr:lod1MultiSurface></wtr:WaterBody>'
            '<wtr:WaterBody gml:id="b"><wtr:class>1030</wtr:class><wtr:lod1MultiSurface><gml:posList>%s</gml:posList></wtr:lod1MultiSurface></wtr:WaterBody>'
            % (ring, ring.replace("500", "300").replace("35.0001 139.0001", "35.0006 139.0006")))
    rings, st = parse_water_gml(text)
    expect("2 つの水域のリングが読める(lod0 の曲線は無視する)", len(rings) == 2 and rings[0][0] == 2 and rings[1][0] == 1)
    expect("内側の環は 0、大きな環も 0", st == {"interior": 0, "big": 0})
    meta = {"rows": 40, "cols": 40, "cell_m": 10.0, "origin_lat_deg": 35.0, "origin_lon_deg": 139.0,
            "m_per_deg_lat": 110950.0, "m_per_deg_lon": 90400.0}
    cls, h = rasterize_water(rings, meta)
    expect("湖沼(クラス 2)が、水面の高さ 500 m で入る", int((cls == 2).sum()) > 0 and bool(np.allclose(h[cls == 2], 500.0)))
    expect("河川(クラス 1)が、水面の高さ 300 m で入る", int((cls == 1).sum()) > 0 and bool(np.allclose(h[cls == 1], 300.0)))
    expect("水の無い升は、クラス 0 と NaN", bool(np.isnan(h[cls == 0]).all()))
    big = [(2, np.array([[35.0, 139.0, 400.0], [35.0, 139.001, 400.0], [35.001, 139.0, 400.0], [35.0, 139.0, 400.0]]))]
    m2 = dict(meta, rows=200, cols=200)
    cls3, h3 = rasterize_water(big, m2)
    area_cells = int((cls3 == 2).sum()) * 100.0                                  # 升 1 つ = 100 m2
    tri_area = 0.5 * (0.001 * 90400.0) * (0.001 * 110950.0)                       # 約 5000 m2
    expect("升より大きい三角形の面積が、ほぼ再現される(%.0f と %.0f m2)" % (area_cells, tri_area), abs(area_cells - tri_area) / tri_area < 0.1)
    expect("その水面の高さが 400 m", bool(np.allclose(h3[cls3 == 2], 400.0)))
    thin = [(1, np.array([[35.0001, 139.0001, 250.0], [35.0001, 139.00013, 250.0], [35.00012, 139.0001, 250.0], [35.0001, 139.0001, 250.0]]))]
    cls4, _ = rasterize_water(thin, meta)
    expect("細い三角形(どの升の中心も入らない)でも、重心の升は塗られる", int((cls4 == 1).sum()) >= 1)
    with_hole = ('<wtr:WaterBody gml:id="c"><wtr:class>1060</wtr:class><wtr:lod1MultiSurface><gml:Polygon><gml:exterior><gml:LinearRing><gml:posList>%s</gml:posList></gml:LinearRing></gml:exterior>'
                 '<gml:interior><gml:LinearRing><gml:posList>%s</gml:posList></gml:LinearRing></gml:interior></gml:Polygon></wtr:lod1MultiSurface></wtr:WaterBody>' % (ring, ring))
    r2, st2 = parse_water_gml(with_hole)
    expect("内側の環(gml:interior)を数え、外側だけを返す", st2["interior"] == 1 and len(r2) == 1)
    lake_big = (2, np.array([[35.0, 139.0, 400.0], [35.0, 139.001, 400.0], [35.001, 139.0, 400.0], [35.0, 139.0, 400.0]]))
    river_thin = (1, np.array([[35.0002, 139.0002, 250.0], [35.0002, 139.00023, 250.0], [35.00022, 139.0002, 250.0], [35.0002, 139.0002, 250.0]]))
    cls5, h5 = rasterize_water([lake_big, river_thin], m2)
    cell_lake = [(r, c) for r, c in zip(*np.nonzero(cls5 == 2))]
    expect("湖(中心を覆った三角形)が、細い川の重心の升に勝つ", int((cls5 == 1).sum()) == 0 and bool(np.allclose(h5[cls5 == 2], 400.0)))
    nan_ring = [(2, np.array([[35.0, 139.0, float("nan")], [35.0, 139.001, 1.0], [35.001, 139.0, 1.0], [35.0, 139.0, float("nan")]]))]
    cls6, _ = rasterize_water(nan_ring, m2)
    expect("NaN を含むリングは飛ばす", int((cls6 > 0).sum()) == 0)
    far = [(2, np.array([[36.0, 140.0, 1.0], [36.0, 140.1, 1.0], [36.1, 140.1, 1.0], [36.0, 140.0, 1.0]]))]
    cls2, _ = rasterize_water(far, meta)
    expect("格子の外の面は無視する", int((cls2 > 0).sum()) == 0)
    print("wtr_to_grid 自己検査: %s" % ("OK" if failed == 0 else "NG %d 件" % failed))
    return failed


def main():
    """Command line entry point (see the module docstring for usage)."""
    args = [a for a in sys.argv[1:] if a != "--force"]
    force = "--force" in sys.argv[1:]
    if args and args[0] == "--self-test":
        sys.exit(1 if self_test() else 0)
    if len(args) < 2:
        sys.exit(__doc__)
    urls, grid_dir = args[:-1], os.path.expanduser(args[-1])
    url = urls[0] if len(urls) == 1 else ",".join(urls)
    check_outside_git(grid_dir)
    meta_path = os.path.join(grid_dir, "meta.json")
    if not os.path.exists(meta_path):
        sys.exit("meta.json が無い: %s" % meta_path)
    if os.path.exists(os.path.join(grid_dir, "water_class.npy")) and not force:
        sys.exit("water_class.npy がすでにある(上書きするなら --force)")
    with open(meta_path, encoding="utf-8") as f:
        meta = json.load(f)
    if meta.get("source_zip") and (len(urls) != 1 or meta["source_zip"] != urls[0]):
        sys.exit("格子の元の ZIP と、渡された ZIP が違う(別の都市の格子に、水部を載せない):\n  格子: %s\n  渡された: %s" % (meta["source_zip"], url))
    if not meta.get("source_zip"):                  # 複数の市の格子(dem_mosaic_multi.py): URL は、格子の sources にあるもの
        known = {v.get("url") for v in (meta.get("sources") or {}).values()}
        bad = [u for u in urls if u not in known]
        if bad:
            sys.exit("格子の元の ZIP(meta の sources)に無い URL(別の都市の格子に、水部を載せない): %s" % bad)
    rings = []
    per_file = []
    total = {"interior": 0, "big": 0}
    for url_i in urls:
        zf = open_zip(url_i)
        files = sorted(n for n in zf.namelist() if "/wtr/" in n and n.endswith(".gml"))
        if not files:
            print("注意: udx/wtr/ に水部のファイルが無い: %s" % url_i)
            continue
        for name in files:
            rs, st = parse_water_gml(zf.open(name).read().decode("utf-8", "replace"))
            per_file.append({"file": name, "rings": len(rs), "interior_rings": st["interior"], "big_rings": st["big"]})
            total["interior"] += st["interior"]
            total["big"] += st["big"]
            rings.extend(rs)
            print("  %s: リング %d(内側の環 %d、点が 5 つ以上 %d)" % (name, len(rs), st["interior"], st["big"]), flush=True)
    if not per_file:
        sys.exit("udx/wtr/ に水部のファイルが無い")
    if total["interior"]:
        sys.exit("内側の環(gml:interior。島など)が %d 個ある。未対応(水として塗ってしまう)ので、止める" % total["interior"])
    if total["big"]:
        print("警告: 点が 5 つ以上の環が %d 個ある。扇形に分けるので、凹んだ形では、陸まで塗る可能性がある" % total["big"])
    cls, surface = rasterize_water(rings, meta)
    if not (cls > 0).any():
        sys.exit("水の升が 0 個(別の都市の ZIP か、格子の範囲の外)。何も書かない")
    summary = {}
    for c in (1, 2, 3):
        sel = cls == c
        summary[CLASS_NAME[c]] = {"cells": int(sel.sum()), "area_km2": float(sel.sum()) * meta["cell_m"] ** 2 / 1e6,
                                  "surface_m": [float(np.nanmin(surface[sel])), float(np.nanmedian(surface[sel])), float(np.nanmax(surface[sel]))] if sel.any() else None}
    # 書き込み: 一時ファイルへ全部書いてから、npy → meta.json の順に入れ替える。1 つのファイルは、途中で壊れない。
    # 3 つをまとめてアトミックには入れ替えられない(入れ替えの途中で落ちると、新旧が混ざりうる)が、meta.json が最後なので、
    # meta.json の water_bodies が、書き込みが終わった印になる。残った .tmp は、次の実行の始めに消す
    meta["water_bodies"] = {
        "source_zip": url, "source_files": per_file, "classes": summary,
        "retrieved": datetime.datetime.now().astimezone().isoformat(timespec="seconds"),
        "tool": "tools/plateau/wtr_to_grid.py (git %s)" % _tool_version(),
        "note": "water_class: 0 なし/1 河川(1030)/2 湖沼(1060)/3 その他。water_surface_m: 水面の高さ(m)、水なしは NaN。"
                "湖沼の面積は、全クラス 1060 の合計(小さな池を含む)。奥多摩湖は、その最大の連結成分",
    }
    tmp = {n: os.path.join(grid_dir, n + ".tmp") for n in ("water_class.npy", "water_surface_m.npy", "meta.json")}
    for t in tmp.values():
        if os.path.exists(t):
            os.remove(t)                            # 前回の途中で落ちた残り
    with open(tmp["water_class.npy"], "wb") as f:
        np.save(f, cls)
    with open(tmp["water_surface_m.npy"], "wb") as f:
        np.save(f, surface)
    with open(tmp["meta.json"], "w", encoding="utf-8") as f:
        json.dump(meta, f, ensure_ascii=False, indent=1, allow_nan=False)
        f.write("\n")
    for n, t in tmp.items():
        os.replace(t, os.path.join(grid_dir, n))
    print(json.dumps(summary, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
