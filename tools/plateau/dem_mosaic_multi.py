"""Rasterize the relief (dem) files of several PLATEAU ZIPs into one regional height grid, with a per-file cache.

JP: 複数の市(PLATEAU の配布 ZIP)の地形ファイル(udx/dem/*.gml)を、1 つの地域の格子にまとめる(`dem_mosaic.py` の複数 ZIP・キャッシュ・並列版。
2026-11-11。豊橋市 + 湖西市 + 豊川市の連結用)。切り出し計画(`cut_planner.py` の JSON)の帯にかかるファイルだけを選ぶ。

  キャッシュ: ファイルごとに、10 m の格子へ足し込んだ結果(面積の重み・面積 × 高さ。小さな npz)を保存する。**生の GML は保存しない**。
    固定の格子(緯度 34.0°・経度 137.0° を原点とする絶対の格子。換算は緯度 34.75° の値で固定)で足し込むので、別の切り出し・別の地域格子でも再利用できる。
    ダウンロードは、ファイルごとに 1 回だけ(キャッシュがあれば、読まない。ZIP の中のファイルの CRC・大きさが同じときだけ有効)。中断しても、続きから再開できる。
    置き場所: `~/work/daily-flight-on-space-colony-data/plateau/cache/dem/<市の名前>/<メンバー名>.npz`(git の外)。
  負荷: 接続は、並列数(既定 3)だけ。各プロセスは、ファイルの間に待ち時間(既定 0.5 秒)を入れる。
  出力: `dem_mosaic.py` と同じ形式(`height.npy` `mask.npy` `water.npy` `meta.json` `preview.png`)。meta の `sources` に、市ごとのファイル数・出所。
    原点は、固定の格子の升に合わせる(原点 = 選んだファイルの範囲の南西の角を、升の単位に切り下げたもの)。
  メッシュコード: 豊橋市・豊川市 = `523712_dem_6697_op.gml`(2 次メッシュ 6 桁、または `_00` `_05` `_50` `_55` の 4 分割)、
    湖西市 = `523704231_dem_6697_op.gml`(3 次メッシュ 8 桁 + 4 分割 1 桁。1 = 南西、2 = 南東、3 = 北西、4 = 北東)。

使い方:
    python3 -I tools/plateau/dem_mosaic_multi.py <計画 JSON> <出力フォルダ> <市の名前>=<ZIP の URL> [<市の名前>=<ZIP の URL> ...] [--cell 10] [--procs 3] [--sleep 0.5]
        [--cache <キャッシュのフォルダ>] [--pad-m 700] [--dry-run] [--force]
  --dry-run: 取得せず、選んだファイル数・サイズ・キャッシュ済みの数だけを出す。
**出力先とキャッシュは、git の作業ツリーの外**。
"""
import datetime
import json
import math
import multiprocessing as mp
import os
import re
import sys
import time
import zlib

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from dem_mosaic import mesh_bounds as mesh_bounds_2nd  # noqa: E402
from dem_stats import read_triangles  # noqa: E402
from dem_to_grid import (LICENSE_NOTE, _fill_holes, _tool_version, check_outside_git, meters_per_degree,  # noqa: E402
                         write_output)
from remote_zip import open_zip  # noqa: E402

LAT0, LON0 = 34.0, 137.0                       # 固定の格子の原点(度)
M_LAT, M_LON = meters_per_degree(34.75)        # 固定の格子の換算(m / 度)
R = 3000.0
HALF_W = math.pi * R / 3 / 2
DEFAULT_CACHE = os.path.expanduser("~/work/daily-flight-on-space-colony-data/plateau/cache/dem")
NAME_3RD = re.compile(r"(?:^|/)(\d{8})(\d)_dem_\d+_op\.gml$")


def file_bounds(name):
    """Return (lat_min, lon_min, lat_max, lon_max) of a dem file from its name, or None."""
    b = mesh_bounds_2nd(name)
    if b is not None:
        return b
    m = NAME_3RD.search(name)
    if not m:
        return None
    code, q = m.group(1), int(m.group(2))
    if q not in (1, 2, 3, 4):
        return None
    lat = int(code[0:2]) / 1.5 + int(code[4]) * 5 / 60 + int(code[6]) * 30 / 3600
    lon = 100.0 + int(code[2:4]) + int(code[5]) * 7.5 / 60 + int(code[7]) * 45 / 3600
    dlat, dlon = 30 / 3600 / 2, 45 / 3600 / 2
    if q in (3, 4):
        lat += dlat
    if q in (2, 4):
        lon += dlon
    return lat, lon, lat + dlat, lon + dlon


def in_strip(plan, lat, lon, pad):
    """Whether a point is inside the strip of the plan (or any of its segments), widened by pad metres (JP: 計画の帯(区間つきなら、どれかの区間)の中か)."""
    segs = plan.get("segments") or [{"center": plan["center"], "bearing_deg": plan["bearing_deg"], "length_m": plan.get("length_m", 30000.0)}]
    for g in segs:
        lat0, lon0, b = g["center"]["lat"], g["center"]["lon"], math.radians(g["bearing_deg"])
        mlat, mlon = 111000.0, 111320.0 * math.cos(math.radians(lat0))
        dx, dy = (lon - lon0) * mlon, (lat - lat0) * mlat
        a = dx * math.sin(b) + dy * math.cos(b)
        xr = dx * math.cos(b) - dy * math.sin(b)
        if abs(a) <= g.get("length_m", 30000.0) / 2 + pad and abs(xr) <= HALF_W + pad:
            return True
    return False


def cache_path(cache_dir, city, member):
    """Return the cache file path of a member (JP: メンバーのキャッシュのパス)."""
    return os.path.join(cache_dir, city, os.path.basename(member) + ".npz")


def cache_valid(path, info):
    """Whether the cache file matches the member's CRC and size (JP: キャッシュが、メンバーの CRC・大きさと合うか)."""
    if not os.path.exists(path):
        return False
    try:
        with np.load(path) as z:
            return int(z["crc"]) == info["crc"] and int(z["size"]) == info["size"] and float(z["cell"]) == info["cell"]
    except (OSError, ValueError, KeyError):
        return False


_ZIPS = {}


def _worker(job):
    """Download one member, rasterize it onto the fixed lattice and save the cache (JP: 1 ファイルを取得・足し込み・保存)."""
    city, url, member, info, cache_dir, sleep_s = job
    path = cache_path(cache_dir, city, member)
    if cache_valid(path, info):
        return city, member, 0, 0.0, True
    zf = _ZIPS.get(url)
    if zf is None:
        zf = _ZIPS[url] = open_zip(url)
    t0 = time.time()
    tris, skipped = read_triangles(zf, member)
    cell = info["cell"]
    if len(tris) == 0:
        w, h, r0, c0 = np.zeros((0, 0)), np.zeros((0, 0)), 0, 0
        n = 0
    else:
        x = (tris[:, :, 1] - LON0) * M_LON
        y = (tris[:, :, 0] - LAT0) * M_LAT
        hh = tris[:, :, 2]
        area = 0.5 * np.abs((x[:, 1] - x[:, 0]) * (y[:, 2] - y[:, 0]) - (x[:, 2] - x[:, 0]) * (y[:, 1] - y[:, 0]))
        cx, cy, ch = x.mean(1), y.mean(1), hh.mean(1)
        ok = np.isfinite(cx) & np.isfinite(cy) & np.isfinite(ch) & (cx >= 0) & (cy >= 0)
        ix = (cx[ok] / cell).astype(np.int64)
        iy = (cy[ok] / cell).astype(np.int64)
        r0, c0 = int(iy.min()), int(ix.min())
        rows, cols = int(iy.max()) - r0 + 1, int(ix.max()) - c0 + 1
        idx = (iy - r0) * cols + (ix - c0)
        w = np.bincount(idx, weights=area[ok], minlength=rows * cols).reshape(rows, cols)
        h = np.bincount(idx, weights=area[ok] * ch[ok], minlength=rows * cols).reshape(rows, cols)
        n = int(len(tris))
        del x, y, hh, area, cx, cy, ch, ok, ix, iy, idx
    del tris
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = path + ".tmp.npz"
    np.savez_compressed(tmp, w=w, h=h, r0=r0, c0=c0, crc=info["crc"], size=info["size"], cell=cell, triangles=n, skipped=skipped,
                        url=url, member=member, fetched=datetime.datetime.now().astimezone().isoformat(timespec="seconds"))
    os.replace(tmp, path)
    time.sleep(sleep_s)
    return city, member, n, time.time() - t0, False


def main():
    """Command line entry point."""
    argv = sys.argv[1:]
    opts = {"--cell": "10", "--procs": "3", "--sleep": "0.5", "--cache": DEFAULT_CACHE, "--pad-m": "700"}
    flags = {"--dry-run": False, "--force": False}
    pos = []
    i = 0
    while i < len(argv):
        if argv[i] in opts:
            opts[argv[i]] = argv[i + 1]
            i += 2
        elif argv[i] in flags:
            flags[argv[i]] = True
            i += 1
        else:
            pos.append(argv[i])
            i += 1
    if len(pos) < 3:
        sys.exit(__doc__)
    plan = json.load(open(os.path.expanduser(pos[0]), encoding="utf-8"))
    out_dir = os.path.expanduser(pos[1]).rstrip("/")
    sources = {}
    for a in pos[2:]:
        name, _, url = a.partition("=")
        if not url:
            sys.exit("<市の名前>=<URL> の形で指定する: %s" % a)
        sources[name] = url
    cell, procs, sleep_s, cache_dir, pad = float(opts["--cell"]), int(opts["--procs"]), float(opts["--sleep"]), os.path.expanduser(opts["--cache"]), float(opts["--pad-m"])
    check_outside_git(out_dir)
    check_outside_git(cache_dir)
    if os.path.exists(out_dir) and os.listdir(out_dir) and not flags["--force"] and not flags["--dry-run"]:
        sys.exit("出力先が空でない: %s (上書きするなら --force)" % out_dir)
    # --- 選ぶファイル ---
    jobs, chosen = [], {}
    for city, url in sources.items():
        zf = open_zip(url)
        n_all = 0
        for info in zf.infolist():
            if "/dem/" not in info.filename or not info.filename.endswith(".gml"):
                continue
            n_all += 1
            b = file_bounds(info.filename)
            if b is None:
                continue
            half_diag = 0.5 * math.hypot((b[2] - b[0]) * M_LAT, (b[3] - b[1]) * M_LON)
            if in_strip(plan, (b[0] + b[2]) / 2, (b[1] + b[3]) / 2, pad + half_diag):
                meta = {"crc": info.CRC, "size": info.file_size, "csize": info.compress_size, "cell": cell}
                chosen.setdefault(city, []).append((info.filename, b, meta))
                jobs.append((city, url, info.filename, meta, cache_dir, sleep_s))
        print("%s: 地形ファイル %d 個のうち、帯にかかる %d 個" % (city, n_all, len(chosen.get(city, []))), flush=True)
    todo = [j for j in jobs if not cache_valid(cache_path(cache_dir, j[0], j[2]), j[3])]
    csz = sum(j[3]["csize"] for j in todo) / 1e9
    usz = sum(j[3]["size"] for j in todo) / 1e9
    print("選んだファイル %d 個(キャッシュ済み %d、取得する %d 個。圧縮 %.2f GB・解凍後 %.1f GB)。見積もり: ダウンロード %.0f 秒 + 解析 %.0f 秒(1 プロセス。並列 %d で割る)" % (
        len(jobs), len(jobs) - len(todo), len(todo), csz, usz, csz * 1e3 / 14.0, usz * 1e3 / 63.0, procs), flush=True)
    if flags["--dry-run"]:
        return
    # --- 取得・足し込み(並列) ---
    t0 = time.time()
    done = 0
    ctx = mp.get_context("fork")
    with ctx.Pool(procs) as pool:
        for city, member, n, sec, cached in pool.imap_unordered(_worker, todo, chunksize=1):
            done += 1
            el = time.time() - t0
            eta = el / done * (len(todo) - done)
            print("  [%d/%d] %s %s: 三角形 %.1f M、%.0f 秒(経過 %.0f 秒、残り 約 %.0f 秒)" % (done, len(todo), city, os.path.basename(member), n / 1e6, sec, el, eta), flush=True)
    # --- 地域格子へまとめる ---
    lat_min = min(b[0] for v in chosen.values() for _, b, _ in v)
    lon_min = min(b[1] for v in chosen.values() for _, b, _ in v)
    lat_max = max(b[2] for v in chosen.values() for _, b, _ in v)
    lon_max = max(b[3] for v in chosen.values() for _, b, _ in v)
    r_lo = int(math.floor((lat_min - LAT0) * M_LAT / cell))
    c_lo = int(math.floor((lon_min - LON0) * M_LON / cell))
    r_hi = int(math.ceil((lat_max - LAT0) * M_LAT / cell))
    c_hi = int(math.ceil((lon_max - LON0) * M_LON / cell))
    rows, cols = r_hi - r_lo, c_hi - c_lo
    print("地域格子: 北緯 %.4f〜%.4f、東経 %.4f〜%.4f → %d x %d 升(%.0f m)" % (lat_min, lat_max, lon_min, lon_max, rows, cols, cell), flush=True)
    wsum = np.zeros((rows, cols))
    hsum = np.zeros((rows, cols))
    per_city, tri_total, skipped_total = {}, 0, 0
    for city, items in chosen.items():
        for member, b, meta in items:
            with np.load(cache_path(cache_dir, city, member)) as z:
                w, h, r0, c0 = z["w"], z["h"], int(z["r0"]), int(z["c0"])
                tri_total += int(z["triangles"])
                skipped_total += int(z["skipped"])
            if w.size == 0:
                continue
            rr0, cc0 = r0 - r_lo, c0 - c_lo
            ra, rb = max(rr0, 0), min(rr0 + w.shape[0], rows)
            ca, cb = max(cc0, 0), min(cc0 + w.shape[1], cols)
            if ra >= rb or ca >= cb:
                continue
            wsum[ra:rb, ca:cb] += w[ra - rr0:rb - rr0, ca - cc0:cb - cc0]
            hsum[ra:rb, ca:cb] += h[ra - rr0:rb - rr0, ca - cc0:cb - cc0]
        per_city[city] = {"files": len(items), "csize_bytes": sum(m["csize"] for _, _, m in items), "url": sources[city]}
    if not (wsum > 0).any():
        sys.exit("面積が正の三角形が 1 つも無い")
    mask = wsum > 0
    height = np.zeros((rows, cols))
    np.divide(hsum, wsum, out=height, where=mask)
    height, water, _, _ = _fill_holes(height, mask, cell, float("inf"))
    origin_lat = LAT0 + r_lo * cell / M_LAT
    origin_lon = LON0 + c_lo * cell / M_LON
    meta = {
        "origin_lat_deg": origin_lat, "origin_lon_deg": origin_lon, "center_lat_deg": origin_lat + rows * cell / M_LAT / 2,
        "cell_m": cell, "rows": rows, "cols": cols, "m_per_deg_lat": M_LAT, "m_per_deg_lon": M_LON,
        "extent_m": [cols * cell, rows * cell], "triangles": tri_total, "sources": per_city,
        "mask_true_fraction": float(mask.mean()), "h_min": float(height.min()), "h_max": float(height.max()),
        "axes": "行 0 = 最も南、列 0 = 最も西。x = 東、y = 北。標高は m(元データの標高値のまま)。換算は固定(緯度 34.75° の値)",
        "cell_semantics": "升 (r, c) = x in [c*cell, (c+1)*cell)、y in [r*cell, (r+1)*cell)。原点 = 固定の格子(緯度 34.0°・経度 137.0°、cell の整数倍)の升の角。"
                          "値は、重心がその升に入った三角形の、水平に投影した面積による重みつき平均(ファイル・市をまたいで足し込む)",
        "fill": "mask=False の升: 最も近い実測の升の値で埋めた(複製)。湖の判定はしない(water.npy は全部 False)。",
        "plan": os.path.abspath(os.path.expanduser(pos[0])), "skipped_poslists": skipped_total,
        "retrieved": datetime.datetime.now().astimezone().isoformat(timespec="seconds"),
        "tool": "tools/plateau/dem_mosaic_multi.py (git %s)" % _tool_version(), "license_note": LICENSE_NOTE,
    }
    write_output(out_dir, height.astype(np.float32), mask, water, meta, cell, flags["--force"])
    print(json.dumps({k: meta[k] for k in ("rows", "cols", "cell_m", "triangles", "mask_true_fraction", "h_min", "h_max")}, ensure_ascii=False, indent=1))
    print("保存:", os.path.abspath(out_dir))


if __name__ == "__main__":
    main()
