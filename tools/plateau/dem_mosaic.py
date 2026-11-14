"""Rasterize all relief (dem) GML files of a PLATEAU ZIP into one regional height grid.

JP: PLATEAU の CityGML 配布 ZIP の中の地形ファイル(udx/dem/*.gml)を全部、1 つの地域の格子にまとめる。
`dem_to_grid.py` の複数ファイル版(区画の境で、格子がつながる)。1 ファイルずつ読んで、同じ格子へ足し込む
ので、メモリは区画 1 つぶん(約 0.5〜1 GB)。格子の範囲は、各ファイル名のメッシュコードから先に決める。

  メッシュコード: `533950_dem_6697_00_op.gml` の 533950 は、1 次メッシュ 5339(緯度 = 53/1.5 度、経度 = 100 + 39 度)の
  2 次メッシュ 50(行 5・列 0。1 つは緯度 5 分 x 経度 7.5 分)。末尾の `_00` `_05` `_50` `_55` は、その 4 分割
  (行・列が 0 か 5。それぞれ緯度 2.5 分 x 経度 3.75 分)。無ければ、2 次メッシュ全体。
  格子の升の意味・出力は、`dem_to_grid.py` と同じ(`height.npy` `mask.npy` `water.npy` `meta.json` `preview.png`)。
  **穴(三角形の無い升)は、すべて最も近い実測の升の値で埋めるだけで、湖の判定はしない**(`water.npy` は全部 False)。
  区画をまとめると、湖が、町の外の巨大な穴とつながって、岸の高さが混ざり、湖と判定できない(奥多摩で確認、2026-11-03)。
  水は、`wtr_to_grid.py`(水部モデル)で、同じ格子に足す。`--force` で再実行すると、その出力も消えるので、続けて実行し直す。

使い方:
    python3 -I tools/plateau/dem_mosaic.py <CityGML ZIP の URL> <出力フォルダ> [升の大きさ m(既定 10)] [--bbox 緯度min 経度min 緯度max 経度max] [--force]
  --bbox: この範囲(度)と重なる区画だけを読む(市域が広く、使う範囲が一部のとき。倉敷など。区画の範囲は、ファイル名のメッシュコードから)。
    python3 -I tools/plateau/dem_mosaic.py --self-test

**出力先は、git の作業ツリーの中であってはならない**(`dem_to_grid.py` の `check_outside_git` と同じ。PLATEAU 由来のデータを
コミット・push しない方針)。既定の置き場所は `~/work/daily-flight-on-space-colony-data/plateau/<名前>/`。

規模の目安(奥多摩町 2025 年度、13 ファイル、圧縮で約 500 MB): 格子 2774 x 3391 升(10 m)、三角形 1960 万、約 3 分、
ピークのメモリ 約 1.1 GB(2026-11-03 の実測。`SPEC.md` の「D1」参照)。
"""
import datetime
import json
import math
import os
import re
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from dem_stats import read_triangles  # noqa: E402
from dem_to_grid import (CELL_RANGE_M, LICENSE_NOTE, MAX_CELLS, _fill_holes, _tool_version,  # noqa: E402
                         check_outside_git, meters_per_degree, write_output)
from remote_zip import open_zip  # noqa: E402

NAME = re.compile(r"(?:^|/)(\d{6})_dem_\d+(?:_(\d{2}))?(?:_op)?\.gml$")      # `_op` の付かない名前もある(2026-11-14。185 ファイル・16 市町村)
QUARTERS = ("00", "05", "50", "55")   # 2 次メッシュの 4 分割(00 = 南西、05 = 南東、50 = 北西、55 = 北東)
MESH2_LAT = 5.0 / 60.0               # 2 次メッシュの緯度の幅(度)
MESH2_LON = 7.5 / 60.0               # 2 次メッシュの経度の幅(度)


def mesh_bounds(name):
    """Return (lat_min, lon_min, lat_max, lon_max) of a dem file from its name, or None.

    JP: ファイル名のメッシュコードから、その区画の範囲(度)を返す。名前が合わなければ None。
    """
    m = NAME.search(name)
    if not m:
        return None
    code, quarter = m.group(1), m.group(2)
    if quarter is not None and quarter not in QUARTERS:
        return None                      # 00 / 05 / 50 / 55 以外は、向きが分からないので、読まない
    lat = int(code[0:2]) / 1.5 + int(code[4]) * MESH2_LAT
    lon = 100.0 + int(code[2:4]) + int(code[5]) * MESH2_LON
    dlat, dlon = MESH2_LAT, MESH2_LON
    if quarter:
        dlat, dlon = dlat / 2.0, dlon / 2.0
        lat += (1 if quarter[0] != "0" else 0) * dlat
        lon += (1 if quarter[1] != "0" else 0) * dlon
    return lat, lon, lat + dlat, lon + dlon


def self_test():
    """Check mesh_bounds() against known sheets.

    JP: メッシュコードの計算を、既知の区画(実測の範囲)で確かめる。
    """
    failed = 0

    def expect(label, ok):
        nonlocal failed
        print("  %s %s" % ("OK" if ok else "NG", label))
        failed += 0 if ok else 1

    b = mesh_bounds("udx/dem/533950_dem_6697_00_op.gml")
    expect("533950_00 の範囲(実測: 北緯 35.75〜35.7917、東経 139.0〜139.0625)",
           b is not None and abs(b[0] - 35.75) < 1e-6 and abs(b[1] - 139.0) < 1e-6
           and abs(b[2] - 35.75 - 2.5 / 60) < 1e-6 and abs(b[3] - 139.0 - 3.75 / 60) < 1e-6)
    b = mesh_bounds("udx/dem/533950_dem_6697_55_op.gml")
    expect("533950_55(北東の 4 分の 1)", b is not None and abs(b[0] - (35.75 + 2.5 / 60)) < 1e-6 and abs(b[1] - (139.0 + 3.75 / 60)) < 1e-6)
    b = mesh_bounds("udx/dem/533951_dem_6697_op.gml")
    expect("533951(分割なし。経度 139.125 から 7.5 分)", b is not None and abs(b[1] - 139.125) < 1e-6 and abs(b[3] - 139.25) < 1e-6)
    b = mesh_bounds("udx/dem/533857_dem_6697_op.gml")
    expect("533857(1 次メッシュ 5338。経度 138 + 7 x 7.5 分 = 138.875)", b is not None and abs(b[1] - 138.875) < 1e-6 and abs(b[0] - 35.75) < 1e-6)
    expect("dem 以外の名前は None", mesh_bounds("udx/bldg/53394525_bldg_6697_op.gml") is None)
    expect("00/05/50/55 以外の末尾は None(向きが分からない)", mesh_bounds("udx/dem/533950_dem_6697_01_op.gml") is None)
    print("dem_mosaic 自己検査: %s" % ("OK" if failed == 0 else "NG %d 件" % failed))
    return failed


def main():
    """Command line entry point (see the module docstring for usage)."""
    args = [a for a in sys.argv[1:] if a != "--force"]
    force = "--force" in sys.argv[1:]
    bbox = None
    if "--bbox" in args:
        i = args.index("--bbox")
        try:
            bbox = [float(v) for v in args[i + 1:i + 5]]
        except ValueError:
            sys.exit("--bbox の値が数値でない")
        if len(bbox) != 4 or bbox[0] >= bbox[2] or bbox[1] >= bbox[3]:
            sys.exit("--bbox は 緯度min 経度min 緯度max 経度max(min < max)の 4 つ")
        del args[i:i + 5]
    if args and args[0] == "--self-test":
        sys.exit(1 if self_test() else 0)
    if len(args) < 2:
        sys.exit(__doc__)
    url, out_dir = args[0], os.path.expanduser(args[1])
    try:
        cell = float(args[2]) if len(args) > 2 else 10.0
    except ValueError:
        sys.exit("升の大きさが数値でない: %r" % args[2])
    if not (CELL_RANGE_M[0] <= cell <= CELL_RANGE_M[1]):
        sys.exit("升の大きさ %r は範囲 %s m の外" % (cell, CELL_RANGE_M))
    check_outside_git(out_dir)
    if os.path.exists(out_dir) and os.listdir(out_dir):
        if not force:
            sys.exit("出力先が空でない: %s (上書きするなら --force。約 3 分の処理の前に止める)" % out_dir)
        if not {"meta.json", "height.npy"} <= set(os.listdir(out_dir)):
            sys.exit("出力先が、このツールの出力に見えない(meta.json と height.npy が無い)ので、--force でも消さない(約 3 分の処理の前に止める): %s" % out_dir)
        if os.path.exists(os.path.join(out_dir, "water_class.npy")):
            print("警告: 出力先に wtr_to_grid.py の出力(water_class.npy など)がある。入れ替えると消える。続けて wtr_to_grid.py を実行し直すこと", flush=True)
    zf = open_zip(url)
    files = sorted(n for n in zf.namelist() if n.endswith(".gml") and "/dem/" in n)
    bounds = {n: mesh_bounds(n) for n in files}
    bad = [n for n, b in bounds.items() if b is None]
    if bad:
        sys.exit("メッシュコードが読めないファイル: %s" % bad)
    if bbox is not None:
        files = [n for n in files if bounds[n][0] < bbox[2] and bounds[n][2] > bbox[0] and bounds[n][1] < bbox[3] and bounds[n][3] > bbox[1]]
        bounds = {n: bounds[n] for n in files}
        print("--bbox %s と重なる区画: %d 個" % (bbox, len(files)), flush=True)
    if not files:
        sys.exit("udx/dem/ に地形のファイルが無い(または --bbox と重なる区画が無い)")
    lat_min = min(b[0] for b in bounds.values())
    lon_min = min(b[1] for b in bounds.values())
    lat_max = max(b[2] for b in bounds.values())
    lon_max = max(b[3] for b in bounds.values())
    lat0 = 0.5 * (lat_min + lat_max)
    m_lat, m_lon = meters_per_degree(lat0)
    rows = int(math.ceil((lat_max - lat_min) * m_lat / cell))
    cols = int(math.ceil((lon_max - lon_min) * m_lon / cell))
    if rows * cols > MAX_CELLS:
        sys.exit("格子が大きすぎる: %d x %d 升(上限 %d)" % (rows, cols, MAX_CELLS))
    print("範囲: 北緯 %.4f〜%.4f、東経 %.4f〜%.4f → 格子 %d x %d 升(%.0f m)、ファイル %d 個" % (
        lat_min, lat_max, lon_min, lon_max, rows, cols, cell, len(files)), flush=True)
    wsum = np.zeros(rows * cols)
    hsum = np.zeros(rows * cols)
    per_file = []
    skipped_total = 0
    for k, name in enumerate(files, 1):
        tris, skipped = read_triangles(zf, name)
        skipped_total += skipped
        if len(tris) == 0:
            print("  [%d/%d] %s: 三角形なし" % (k, len(files), name), flush=True)
            continue
        # メッシュコードの向きの確認: 三角形の重心が、そのファイル自身の範囲に入るか(境界の 0.001 度 = 約 100 m は許す)
        b = bounds[name]
        clat, clon = tris[:, :, 0].mean(1), tris[:, :, 1].mean(1)
        own = float(((clat >= b[0] - 0.001) & (clat <= b[2] + 0.001) & (clon >= b[1] - 0.001) & (clon <= b[3] + 0.001)).mean())
        if own < 0.99:
            sys.exit("%s: 三角形の重心の %.1f%% しか、ファイル名のメッシュコードの範囲に入らない。メッシュコードの計算か、4 分割の向きが違う可能性" % (name, 100 * own))
        x = (tris[:, :, 1] - lon_min) * m_lon
        y = (tris[:, :, 0] - lat_min) * m_lat
        h = tris[:, :, 2]
        area = 0.5 * np.abs((x[:, 1] - x[:, 0]) * (y[:, 2] - y[:, 0]) - (x[:, 2] - x[:, 0]) * (y[:, 1] - y[:, 0]))
        cxm, cym, ch = x.mean(1), y.mean(1), h.mean(1)
        ok = np.isfinite(cxm) & np.isfinite(cym) & np.isfinite(ch) & (cxm >= 0) & (cym >= 0) & (cxm < cols * cell) & (cym < rows * cell)
        dropped = int((~ok).sum())
        if dropped > 0.001 * len(tris):
            sys.exit("%s: 三角形 %d 個のうち %d 個が、格子の外か NaN(座標が壊れているか、範囲の計算が違う)" % (name, len(tris), dropped))
        ix = np.minimum((cxm[ok] / cell).astype(np.int64), cols - 1)
        iy = np.minimum((cym[ok] / cell).astype(np.int64), rows - 1)
        idx = iy * cols + ix
        wsum += np.bincount(idx, weights=area[ok], minlength=rows * cols)
        hsum += np.bincount(idx, weights=area[ok] * ch[ok], minlength=rows * cols)
        per_file.append({"file": name, "triangles": int(len(tris)), "dropped_outside_or_nan": dropped, "skipped_poslists": skipped,
                         "centroids_inside_own_mesh": own})
        print("  [%d/%d] %s: 三角形 %d(範囲外・NaN %d)" % (k, len(files), name, len(tris), dropped), flush=True)
        del tris, x, y, h, area, cxm, cym, ch, ok, ix, iy, idx
    if not (wsum > 0).any():
        sys.exit("面積が正の三角形が 1 つも無い")
    mask = (wsum > 0).reshape(rows, cols)
    height = np.zeros(rows * cols)
    np.divide(hsum, wsum, out=height, where=wsum > 0)
    height = height.reshape(rows, cols)
    del wsum, hsum
    height, water, _, _ = _fill_holes(height, mask, cell, float("inf"))      # 湖の判定はしない(近傍の複製だけ)
    meta = {
        "origin_lat_deg": lat_min, "origin_lon_deg": lon_min, "center_lat_deg": lat0,
        "cell_m": cell, "rows": rows, "cols": cols, "m_per_deg_lat": m_lat, "m_per_deg_lon": m_lon,
        "extent_m": [cols * cell, rows * cell],
        "triangles": sum(f["triangles"] for f in per_file), "files": per_file,
        "mask_true_fraction": float(mask.mean()),
        "h_min": float(height.min()), "h_max": float(height.max()),
        "axes": "行 0 = 最も南、列 0 = 最も西。x = 東、y = 北。標高は m(元データの標高値のまま)。換算は GRS80 の近似式",
        "cell_semantics": "升 (r, c) = x in [c*cell, (c+1)*cell)、y in [r*cell, (r+1)*cell)。原点 = 全ファイルの範囲の南西の角。"
                          "値は、重心がその升に入った三角形の、水平に投影した面積による重みつき平均(ファイルをまたいで足し込む)",
        "fill": "mask=False の升: 最も近い実測の升の値で埋めた(複製)。湖の判定はしない(water.npy は全部 False)。"
                "水(湖・川)の位置と水面の高さは、wtr_to_grid.py が water_class.npy / water_surface_m.npy として足す。湖の穴の値は水面ではない",
        "source_zip": url, "bbox": bbox, "skipped_poslists": skipped_total,
        "retrieved": datetime.datetime.now().astimezone().isoformat(timespec="seconds"),
        "tool": "tools/plateau/dem_mosaic.py (git %s)" % _tool_version(),
        "license_note": LICENSE_NOTE,
    }
    write_output(out_dir, height.astype(np.float32), mask, water, meta, cell, force)
    keys = ("rows", "cols", "cell_m", "extent_m", "triangles", "mask_true_fraction", "h_min", "h_max")
    print(json.dumps({k: meta[k] for k in keys}, ensure_ascii=False, indent=1))
    print("保存:", os.path.abspath(out_dir))


if __name__ == "__main__":
    main()
