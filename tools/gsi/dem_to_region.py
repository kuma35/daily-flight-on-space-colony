"""Make a regional grid (`region/`) from the GSI elevation tiles, in the same format as `dem_mosaic_multi.py`.

JP: 地理院の標高タイル(`dem_fetch.py` が取得)から、**地域格子**(`region/`)を作る。PLATEAU の地形が無い場所の陸の入口。
`dem_mosaic_multi.py` と**同じ形式**(`height.npy`・`mask.npy`・`water.npy`・`preview.png`・`meta.json`。格子は全国の格子 + 基準緯度 0.25° 刻み)で書くので、
下流(`strip_segments.py`・航空写真・Godot)は変えずに使える。
  - 升(既定 10 m)の値 = 升の中の 3x3 の点を、層のモザイクから引いた平均(格子の隙間が出ない)。層の優先(既定 dem5a → dem5b → dem5c → dem10b)は、
    **升ごと**に決める(上位の層に値があればそれ、無ければ次の層)。どの層も無い升は mask=False(あとで、最も近い値で埋める。海・範囲の外)。
  - 湖・川の判定はしない(`water.npy` は全部 False。標高タイルの水部は、値が不正確なことがある)。
  - 升ごとの層は `dem_layer.npy`(uint8。0 = dem5a、1 = dem5b、…、255 = 無し)に残す(層の境の不連続を確かめるため)。
使い方:
    python3 -I tools/gsi/dem_to_region.py <計画の JSON> <出力フォルダ> [--cell 10] [--layers …] [--pad-m 700] [--sleep 0.25] [--force] [--refresh]
    python3 -I tools/gsi/dem_to_region.py --self-test
"""
import datetime
import json
import math
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(os.path.dirname(HERE), "plateau"))
import dem_fetch  # noqa: E402
import photo_fetch  # noqa: E402
import provdb  # noqa: E402
from dem_mosaic_multi import choose_lattice  # noqa: E402
from dem_to_grid import _fill_holes, _tool_version, write_output  # noqa: E402

SUB = (-1.0 / 3.0, 0.0, 1.0 / 3.0)               # 升の中の標本点(升の大きさに対する割合)
NO_LAYER = 255
LICENSE_NOTE = ("出典: 国土地理院 地理院タイル(標高タイル。https://maps.gsi.go.jp/development/ichiran.html)を加工して作成。"
                "基本測量成果以外(出典の記載のみで利用可。INQUIRY-LICENSE.md §8)。")


def mosaic(tiles, z):
    """Stitch tiles {(x, y): array} of zoom z into one array; return (array, x0, y0) (JP: タイルを 1 枚のモザイクにする。無い所は NaN)."""
    xs = [t[0] for t in tiles]
    ys = [t[1] for t in tiles]
    x0, y0 = min(xs), min(ys)
    m = np.full(((max(ys) - y0 + 1) * dem_fetch.TILE_PX, (max(xs) - x0 + 1) * dem_fetch.TILE_PX), np.nan, np.float32)
    for (x, y), a in tiles.items():
        r, c = (y - y0) * dem_fetch.TILE_PX, (x - x0) * dem_fetch.TILE_PX
        m[r:r + dem_fetch.TILE_PX, c:c + dem_fetch.TILE_PX] = a
    return m, x0, y0


def sample_layer(m, x0, y0, z, lat, lon):
    """Look up the mosaic at (lat, lon) arrays (nearest pixel); NaN outside (JP: 緯度経度の配列で、モザイクを引く。範囲の外・欠測は NaN)."""
    n = 2.0 ** z
    px = np.floor(((lon + 180.0) / 360.0 * n - x0) * dem_fetch.TILE_PX).astype(np.int64)
    py = np.floor(((1.0 - np.arcsinh(np.tan(np.radians(lat))) / math.pi) / 2.0 * n - y0) * dem_fetch.TILE_PX).astype(np.int64)
    ok = (px >= 0) & (px < m.shape[1]) & (py >= 0) & (py < m.shape[0])
    out = np.full(lat.shape, np.nan, np.float32)
    out[ok] = m[py[ok], px[ok]]
    return out


def build_region(plan, cache, layers, cell, pad_m, log=print):
    """Return (height, mask, layer_index, meta) of the regional grid (JP: 地域格子の高さ・mask・升ごとの層・meta を返す)."""
    need, got, unresolved = dem_fetch.collect(plan, layers, cache, pad_m, log)
    if not need:
        sys.exit("計画の帯にかかるタイルが無い")
    z0 = dem_fetch.BASE_ZOOM
    n0 = 2.0 ** z0
    lat_tiles = [math.degrees(math.atan(math.sinh(math.pi * (1.0 - 2.0 * y / n0)))) for y in {t[1] for t in need} | {max(t[1] for t in need) + 1}]
    lon_tiles = [x / n0 * 360.0 - 180.0 for x in {t[0] for t in need} | {max(t[0] for t in need) + 1}]
    lat_min, lat_max, lon_min, lon_max = min(lat_tiles), max(lat_tiles), min(lon_tiles), max(lon_tiles)
    lattice = choose_lattice(plan, [(lat_min, lon_min, lat_max, lon_max)])
    r_lo = int(math.floor((lat_min - lattice.lat0) * lattice.m_lat / cell))
    c_lo = int(math.floor((lon_min - lattice.lon0) * lattice.m_lon / cell))
    r_hi = int(math.ceil((lat_max - lattice.lat0) * lattice.m_lat / cell))
    c_hi = int(math.ceil((lon_max - lattice.lon0) * lattice.m_lon / cell))
    rows, cols = r_hi - r_lo, c_hi - c_lo
    log("地域格子: 北緯 %.4f〜%.4f、東経 %.4f〜%.4f → %d x %d 升(%.0f m)" % (lat_min, lat_max, lon_min, lon_max, rows, cols, cell))
    rr, cc = np.meshgrid(np.arange(rows), np.arange(cols), indexing="ij")
    height = np.full((rows, cols), np.nan, np.float32)
    layer_idx = np.full((rows, cols), NO_LAYER, np.uint8)
    used = {}
    for li, layer in enumerate(layers):
        tiles = got[layer]
        if not tiles:
            continue
        z = dem_fetch.LAYERS[layer][1]
        m, x0, y0 = mosaic(tiles, z)
        acc = np.zeros((rows, cols))
        cnt = np.zeros((rows, cols))
        for dr in SUB:
            for dc in SUB:
                lat = lattice.lat0 + (r_lo + rr + 0.5 + dr) * cell / lattice.m_lat
                lon = lattice.lon0 + (c_lo + cc + 0.5 + dc) * cell / lattice.m_lon
                v = sample_layer(m, x0, y0, z, lat, lon)
                ok = ~np.isnan(v)
                acc[ok] += v[ok]
                cnt[ok] += 1
        has = (cnt > 0) & (layer_idx == NO_LAYER)
        height[has] = (acc[has] / cnt[has]).astype(np.float32)
        layer_idx[has] = li
        used[layer] = {"tiles": len(tiles), "cells": int(has.sum())}
    mask = layer_idx != NO_LAYER
    if not mask.any():
        sys.exit("標高が 1 つも取れなかった(帯が、標高タイルの範囲の外?)")
    h = np.where(mask, height, 0.0).astype(np.float64)
    h, water, _, _ = _fill_holes(h, mask, cell, float("inf"))
    origin_lat = lattice.lat0 + r_lo * cell / lattice.m_lat
    origin_lon = lattice.lon0 + c_lo * cell / lattice.m_lon
    meta = {
        "origin_lat_deg": origin_lat, "origin_lon_deg": origin_lon, "center_lat_deg": origin_lat + rows * cell / lattice.m_lat / 2,
        "cell_m": cell, "rows": rows, "cols": cols, "m_per_deg_lat": lattice.m_lat, "m_per_deg_lon": lattice.m_lon,
        "lattice": {"lat0": lattice.lat0, "lon0": lattice.lon0, "ref_lat": lattice.ref_lat},
        "extent_m": [cols * cell, rows * cell], "triangles": 0,
        "sources": {"gsi_dem": {"layers": {k: v["tiles"] for k, v in used.items()}, "tiles": sum(v["tiles"] for v in used.values()), "zoom": z0,
                                "retrieved": datetime.datetime.now().astimezone().isoformat(timespec="seconds")}},
        "layer_cells": used, "layer_order": list(layers),
        "mask_true_fraction": float(mask.mean()), "h_min": float(h.min()), "h_max": float(h.max()),
        "axes": "行 0 = 最も南、列 0 = 最も西。x = 東、y = 北。標高は m(元データの標高値のまま)。換算は固定(基準緯度 %.2f° の値)" % lattice.ref_lat,
        "cell_semantics": "升 (r, c) = x in [c*cell, (c+1)*cell)、y in [r*cell, (r+1)*cell)。原点 = 固定の格子(緯度 %.1f°・経度 %.1f°、cell の整数倍)の升の角。" % (lattice.lat0, lattice.lon0) +
                          "値は、升の中の 3x3 の点を、標高タイル(層の優先順。升ごとに最初に値のある層)から引いた平均",
        "fill": "mask=False の升: 最も近い実測の升の値で埋めた(複製)。湖の判定はしない(water.npy は全部 False)。",
        "unresolved_tiles": len(unresolved), "license_note": LICENSE_NOTE,
        "tool": "tools/gsi/dem_to_region.py (git %s)" % _tool_version(),
    }
    return h.astype(np.float32), mask, water, layer_idx, meta


def main():
    """Command-line entry (JP: コマンドライン)."""
    args = sys.argv[1:]
    if "--self-test" in args:
        self_test()
        return
    opts = {"--cell": "10", "--pad-m": "700", "--layers": ",".join(dem_fetch.DEFAULT_LAYERS), "--sleep": "0.25"}
    flags = {"--force": False, "--refresh": False}
    pos = []
    i = 0
    while i < len(args):
        a = args[i]
        if a in flags:
            flags[a] = True
        elif a in opts and i + 1 < len(args):
            opts[a] = args[i + 1]
            i += 1
        elif a.startswith("--"):
            sys.exit("不明なオプション: " + a)
        else:
            pos.append(a)
        i += 1
    if len(pos) != 2:
        sys.exit(__doc__)
    layers = [s for s in opts["--layers"].split(",") if s]
    for l in layers:
        if l not in dem_fetch.LAYERS:
            sys.exit("不明な層: %s(%s)" % (l, ", ".join(dem_fetch.LAYERS)))
    with open(os.path.expanduser(pos[0]), encoding="utf-8") as f:
        plan = json.load(f)
    cell = float(opts["--cell"])
    db = provdb.connect()
    cache = dem_fetch.DemCache(db, photo_fetch.Http(float(opts["--sleep"])), refresh=flags["--refresh"])
    height, mask, water, layer_idx, meta = build_region(plan, cache, layers, cell, float(opts["--pad-m"]))
    meta["plan"] = os.path.abspath(os.path.expanduser(pos[0]))
    meta["fetch_stats"] = cache.stats
    out_dir = os.path.expanduser(pos[1])
    write_output(out_dir, height, mask, water, meta, cell, flags["--force"])
    np.save(os.path.join(os.path.abspath(out_dir), "dem_layer.npy"), layer_idx)
    print(json.dumps({k: meta[k] for k in ("rows", "cols", "cell_m", "mask_true_fraction", "h_min", "h_max", "layer_cells", "unresolved_tiles")}, ensure_ascii=False, indent=1))
    print("保存:", os.path.abspath(out_dir))


def self_test():
    """Check the grid on synthetic tiles: a known surface, layer priority per cell, holes (JP: 合成のタイルで、格子・層の優先・穴を確かめる)."""
    import tempfile

    plan = {"center": {"lat": 35.0, "lon": 133.5}, "bearing_deg": 90.0, "length_m": 3000.0}

    def surface(lat, lon):
        return 50.0 + 1000.0 * (lat - 35.0) + 300.0 * (lon - 133.5)          # 傾いた平面(m)

    class Fake(dem_fetch.DemCache):
        def __init__(self):
            self.stats = {}

        def get(self, layer, x, y):
            z = dem_fetch.LAYERS[layer][1]
            if layer == "dem5a" and x % 3 == 0:
                return None                                                   # dem5a は、x が 3 の倍数の列に無い
            lat, lon = dem_fetch.tile_lat_lon(z, x, y)
            h = surface(lat, lon).astype(np.float32)
            if layer == "dem10b":
                h += 100.0                                                    # 層が違うと値が違う(どの層から来たかを見分ける)
            return h

    with tempfile.TemporaryDirectory() as d:
        height, mask, water, layer_idx, meta = build_region(plan, Fake(), ("dem5a", "dem10b"), 10.0, 700.0, log=lambda *_: None)
        assert height.shape == layer_idx.shape == mask.shape == water.shape and not water.any()
        assert meta["mask_true_fraction"] > 0.9 and meta["lattice"]["lat0"] == 20.0, meta["mask_true_fraction"]
        # 位置 → 高さ(平面なので、升の中心で、層を足し引きして一致する)
        rows, cols = height.shape
        lat = meta["origin_lat_deg"] + (np.arange(rows) + 0.5) * 10.0 / meta["m_per_deg_lat"]
        lon = meta["origin_lon_deg"] + (np.arange(cols) + 0.5) * 10.0 / meta["m_per_deg_lon"]
        want = surface(lat[:, None], lon[None, :]) + np.where(layer_idx == 1, 100.0, 0.0)
        err = np.abs(height - want)
        assert np.median(err) < 0.3 and err.max() < 2.0, (np.median(err), err.max())
        assert (layer_idx == 0).any() and (layer_idx == 1).any(), "2 層とも使われるはず"
        # 出力(`dem_mosaic_multi.py` と同じ形式)
        out = os.path.join(d, "region")
        write_output(out, height, mask, water, meta, 10.0, False)
        for f in ("height.npy", "mask.npy", "water.npy", "meta.json", "preview.png"):
            assert os.path.exists(os.path.join(out, f)), f
        m = json.load(open(os.path.join(out, "meta.json"), encoding="utf-8"))
        for k in ("cell_m", "origin_lat_deg", "origin_lon_deg", "m_per_deg_lat", "m_per_deg_lon"):
            assert k in m, k
        assert m["sources"]["gsi_dem"]["tiles"] > 0
    print("dem_to_region self-test: OK")


if __name__ == "__main__":
    main()
