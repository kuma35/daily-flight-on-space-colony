"""Cut a land strip made of up to 3 segments (any place, any angle) from a regional grid.

JP: 切り出し計画(区間つき。`segments`)から、陸 1 枚ぶん(幅 3.14 km・全長 30 km 以内)の「床からの高さの表」を作る(汎用切り出しツールの第 2 段。2026-11-11)。
区間(segment)は最大 3 つ。各区間は、**別の場所・任意の方位・任意の長さ**で、軸方向へ、**北(x = −15 km 側)から区間 1・2・3 の順に、隙間なく**並べる。合計の長さは 30 km 以内で、**30 km 未満なら南北の中央に寄せる**(両端は今の床のまま)。南北を反転してつなぎたい区間は、方位を +180° にする。
`strip_cut.py`(1 本の帯)と `strip_pieces.py`(片 3 つ、南向き固定)の一般化。

計画 JSON(`cut_planner.py` の「計画を保存」の形に `segments` を足したもの。`segments` が無い旧い形 = center / bearing_deg / length_m は区間 1 つ):
    {"land": "toyohashi", "sector": 4,
     "segments": [{"center": {"lat": 34.76, "lon": 137.38}, "bearing_deg": 122, "length_m": 12000},
                  {"center": {"lat": 34.77, "lon": 137.50}, "bearing_deg": 90}]}
  center = 区間の中心(緯度経度)。bearing_deg = 区間の軸の向き(北 0°・東 90°。始め → 終わり)。length_m = 区間の長さ(省略すると残り全部。最後の区間のみ)。
  幅は 3.14 km(弧 60°)。区間のつなぎ目は整合させない(`strip_pieces.py` と同じ。高さが飛ぶ所は急な面になる)。

使い方:
    python3 -I tools/plateau/strip_segments.py <地域格子のフォルダ> <出力フォルダ> --plan <計画 JSON> [--plan <計画 JSON> ...] [--k 0] [--zero auto|auto:60|<標高 m>] [--mapping plane|cylinder] [--water] [--cell 10] [--sector N] [--force]
    python3 -I tools/plateau/strip_segments.py --self-test
  --zero auto:P = 全区間の長方形の範囲(被覆のある升)の標高の P% 点(既定 auto:60)。
  --water = 地域格子の水部モデル(`wtr_to_grid.py` の `water_class.npy` `water_surface_m.npy`)を使う(渓谷の地形。奥多摩と同じ。2026-11-22)。湖・川の升の
    高さを水面の高さにし、湖(2)を被覆に含め、flags に湖(4)・川(8)を立てる。`--zero auto`(パーセントなし)= 全区間の範囲の川の水面の 1% 点(最も下流)。
    水面を円筒に沿わせる補正は、このあとに `lake_level.py` を実行する(`--mapping plane` と組にする)。

出力フォルダは `strip_cut.py` と同じ形式(`height.npy` `flags.npy` `height.f32` `flags.u8` `meta.json` `preview.png`)。meta.json に `segments`
(区間ごとの `center_grid_m`・`bearing_deg`・`length_m`・`a_start_m`)を書く。`bearing_deg` は互換のため最初の区間のもの
(**区間ごとの座標系は `segments` を見る**。`bldg_to_strip.piece_frames` が読む)。**出力先は git の外**(`check_outside_git`)。
"""
import datetime
import json
import math
import os
import shutil
import sys

import numpy as np
from scipy import ndimage

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from dem_to_grid import LICENSE_NOTE, _tool_version, check_outside_git  # noqa: E402
import public_meta  # noqa: E402
from strip_cut import (drop_ends, FLAG_COVERED, FLAG_CUT, FLAG_LAKE, FLAG_RIVER, LENGTH, MIN_ISLAND_CELLS, R, SECTOR_DEG, cut_strip,  # noqa: E402
                       drop_small_islands, preview_image)

MAX_SEGMENTS = 3
MIN_SEGMENT_M = 100.0                       # 区間の最短の長さ(格子の 1 升より十分長く。短すぎると行が重なる)
WIDTH = math.pi * R / 3                     # 帯の幅(m)


def parse_plan(plan):
    """Return the list of segments [{lat, lon, bearing_deg, length_m, a_start_m}] of a plan (ValueError if invalid).

    JP: 計画 JSON の区間を整える。`segments` が無ければ、旧い形(center / bearing_deg / length_m)を区間 1 つとみなす。
    length_m が無い区間は、残り全部(最後の区間のみ)。合計 30 km 以内、区間は 3 つ以内。
    """
    segs = plan.get("segments")
    if segs is None:
        segs = [{"center": plan["center"], "bearing_deg": plan["bearing_deg"], "length_m": plan.get("length_m", LENGTH)}]
    if not isinstance(segs, list) or not 1 <= len(segs) <= MAX_SEGMENTS:
        raise ValueError("segments は 1〜%d 個" % MAX_SEGMENTS)
    out, a = [], 0.0
    for i, s in enumerate(segs):
        c = s["center"]
        length = s.get("length_m")
        if length is None:
            if i != len(segs) - 1:
                raise ValueError("length_m を省略できるのは、最後の区間だけ(区間 %d)" % i)
            length = LENGTH - a
        length = float(length)
        if not length >= MIN_SEGMENT_M:
            raise ValueError("区間 %d の length_m が短すぎる(%.0f m 未満): %s" % (i, MIN_SEGMENT_M, length))
        out.append({"lat": float(c["lat"]), "lon": float(c["lon"]), "bearing_deg": float(s["bearing_deg"]), "length_m": length, "a_start_m": a})
        a += length
    if a > LENGTH + 1e-6:
        raise ValueError("区間の長さの合計 %.0f m が 30 km を超える" % a)
    offset = (LENGTH - a) / 2                      # 合計が 30 km 未満なら、南北(軸方向)の中央に寄せる(両端が今の床のまま)
    for s in out:
        s["a_start_m"] += offset
    return out


def segment_rows(segs, cell_out):
    """Return [(row_start, row_count)] of the segments in the output table (JP: 区間ごとの、出力表の行の範囲)."""
    na = int(round(LENGTH / cell_out))
    # JP: 最初の区間の始めは a_start_m から(合計が 30 km 未満のとき、中央寄せの分だけ後ろから始まる)。次の区間は、前の終わりから続ける
    rows, start = [], (int(round(segs[0]["a_start_m"] / cell_out)) if segs else 0)
    for s in segs:
        end = min(int(round((s["a_start_m"] + s["length_m"]) / cell_out)), na)
        rows.append((start, max(end - start, 1)))
        start = end
    return rows


def snap_segments(segs, cell_out):
    """Round every segment to whole rows of the output table (JP: 区間の始めと長さを、出力表の行の境に丸める。meta・建物の座標系を表と一致させる)."""
    out = []
    for s, (r0, n) in zip(segs, segment_rows(segs, cell_out)):
        out.append(dict(s, a_start_m=r0 * cell_out, length_m=n * cell_out))
    return out


def footprint(shape, cell, lx, ly, bearing, length, half=WIDTH / 2):
    """Boolean mask of the rectangle (centre lx, ly; axis bearing; length x 2*half) on the grid (JP: 区間の長方形の升)."""
    rr, cc = np.mgrid[0:shape[0], 0:shape[1]]
    a = math.radians(bearing)
    ux, uy = math.sin(a), math.cos(a)
    dx, dy = (cc + 0.5) * cell - lx, (rr + 0.5) * cell - ly
    return (np.abs(dx * ux + dy * uy) < length / 2) & (np.abs(dx * uy - dy * ux) < half)


def build(hrel, cover, frames, cell, k_shift, cell_out, nt, return_hits=False, terrain_mapping="plane", wclass=None):
    """Cut every segment and join them along the axis. Return (height, flags[, X, Y]) of 30 km (the rest is floor).

    JP: frames = [{lx, ly, bearing, length_m, a_start_m}](格子の m)。区間ごとに `cut_strip` で切り出し、軸方向につなぐ。
    足りない分(合計が 30 km 未満)は、h' = 0・covered = 0(今の床のまま)。
    """
    na = int(round(LENGTH / cell_out))
    height = np.zeros((na, nt), np.float32)
    flags = np.zeros((na, nt), np.uint8)
    hx = np.zeros((na, nt), np.float64) if return_hits else None
    hy = np.zeros((na, nt), np.float64) if return_hits else None
    wc = np.zeros(hrel.shape, np.uint8) if wclass is None else wclass     # 水部モデル(--water)が無ければ、水なし
    for fr, (r0, n) in zip(frames, segment_rows(frames, cell_out)):
        res = cut_strip(hrel, cover, wc, fr["lx"], fr["ly"], fr["bearing"], cell, n, nt, k_shift=k_shift, length=n * cell_out,
                        return_hits=return_hits, terrain_mapping=terrain_mapping)
        height[r0:r0 + n], flags[r0:r0 + n] = res[0], res[1]
        if return_hits:
            hx[r0:r0 + n], hy[r0:r0 + n] = res[2], res[3]
    if return_hits:
        return height, flags, hx, hy
    return height, flags


def frames_of(segs, gmeta):
    """Segments (lat, lon) -> frames in grid metres (JP: 区間の中心を、地域格子の m にする)."""
    return [{"lx": (s["lon"] - gmeta["origin_lon_deg"]) * gmeta["m_per_deg_lon"], "ly": (s["lat"] - gmeta["origin_lat_deg"]) * gmeta["m_per_deg_lat"],
             "bearing": s["bearing_deg"], "length_m": s["length_m"], "a_start_m": s["a_start_m"]} for s in segs]


def self_test():
    """Check parse_plan / segment_rows / build on a synthetic grid (JP: 合成データの自己検査)."""
    bad = 0

    def check(name, ok):
        nonlocal bad
        print(("  OK " if ok else "  NG ") + name)
        bad += 0 if ok else 1

    one = parse_plan({"center": {"lat": 1, "lon": 2}, "bearing_deg": 90, "length_m": 30000})
    check("旧い形は区間 1 つ", len(one) == 1 and one[0]["length_m"] == 30000 and one[0]["a_start_m"] == 0)
    seg0_ = {"center": {"lat": 1, "lon": 2}, "bearing_deg": 0}
    two = parse_plan({"segments": [{"center": {"lat": 1, "lon": 2}, "bearing_deg": 0, "length_m": 12000},
                                   {"center": {"lat": 3, "lon": 4}, "bearing_deg": 90}]})
    check("最後の区間は残り全部(18 km)", abs(two[1]["length_m"] - 18000) < 1e-6 and two[1]["a_start_m"] == 12000)
    mid = parse_plan({"segments": [dict(seg0_, length_m=8000), dict(seg0_, length_m=6000)]})
    check("合計 14 km は南北の中央へ(始め = 8 km。区間 1 は 8〜16 km、区間 2 は 16〜22 km)",
          mid[0]["a_start_m"] == 8000 and mid[1]["a_start_m"] == 16000)
    seg0 = {"center": {"lat": 0, "lon": 0}, "bearing_deg": 0}
    for name, plan in (("4 区間", {"segments": [dict(seg0, length_m=1)] * 4}),
                       ("合計が 30 km 超", {"segments": [dict(seg0, length_m=20000)] * 2}),
                       ("途中の長さ省略", {"segments": [dict(seg0)] * 2}),
                       ("長さが短すぎる", {"segments": [dict(seg0, length_m=0)]})):
        try:
            parse_plan(plan)
            check("不正な計画を拒否: " + name, False)
        except ValueError:
            check("不正な計画を拒否: " + name, True)
    check("行の範囲: 1200 + 1800 = 3000", segment_rows(two, 10.0) == [(0, 1200), (1200, 1800)])
    # 中央寄せ(合計 14 km)の経路: parse_plan → snap_segments。区間 1 が伸びない(8〜16 km、16〜22 km)
    check("中央寄せの行の範囲: (800, 800)、(1600, 600)", segment_rows(mid, 10.0) == [(800, 800), (1600, 600)])
    snapped = snap_segments(mid, 10.0)
    check("丸めた後も、始め・長さが元のまま", [(x["a_start_m"], x["length_m"]) for x in snapped] == [(8000.0, 8000.0), (16000.0, 6000.0)])
    # 合成の格子: 平らな高さ 5 m。別の位置・向きの区間 2 つ(6 km ずつ)だけ被覆がある
    cell = 10.0
    shape = (4000, 4000)
    hrel = np.full(shape, 5.0, np.float32)
    cover = np.zeros(shape, bool)
    fr = [{"lx": 10000.0, "ly": 20000.0, "bearing": 180.0, "length_m": 6000.0, "a_start_m": 0.0},
          {"lx": 30000.0, "ly": 20000.0, "bearing": 90.0, "length_m": 6000.0, "a_start_m": 6000.0}]
    for f in fr:
        cover |= footprint(shape, cell, f["lx"], f["ly"], f["bearing"], f["length_m"] + 400.0, WIDTH / 2 + 400.0)
    h, fl = build(hrel, cover, fr, cell, 0.0, 100.0, 64, terrain_mapping="cylinder")
    check("形 (300, 64)", h.shape == (300, 64) and fl.shape == (300, 64))
    cov = (fl & FLAG_COVERED) > 0
    check("区間 1・2 の範囲(行 0〜120)は地形あり", bool(cov[:120].all()))
    check("残り(行 120〜)は床のまま(covered = 0、h' = 0)", (not cov[120:].any()) and bool((h[120:] == 0).all()))
    check("円筒の写像: 高さ = 5 m", abs(float(h[:120].mean()) - 5.0) < 1e-3)
    wcl = np.zeros(shape, np.uint8)
    wcl[1900:2100, 800:1200] = 2                                         # 区間 1(北向きでなく南向き 180°)の中心付近の湖
    h2, fl2 = build(hrel, cover, fr, cell, 0.0, 100.0, 64, terrain_mapping="plane", wclass=wcl)
    check("水部モデル(wclass): 湖のフラグ(4)が立つ", bool(((fl2 & FLAG_LAKE) > 0).any()))
    check("水部モデルなしでは、湖のフラグは立たない", not bool(((fl & FLAG_LAKE) > 0).any()))
    return bad


def main():
    """Command line entry point (see the module docstring for usage)."""
    argv = sys.argv[1:]
    if argv and argv[0] == "--self-test":
        r = self_test()
        print("strip_segments 自己検査: %s" % ("OK" if r == 0 else "NG %d 件" % r))
        sys.exit(1 if r else 0)
    force = "--force" in argv
    argv = [a for a in argv if a != "--force"]
    use_water = "--water" in argv
    argv = [a for a in argv if a != "--water"]
    opts = {"--plan": None, "--k": "0", "--zero": "auto:60", "--cell": "10", "--mapping": "plane", "--sector": None}
    pos, i, plan_paths = [], 0, []
    while i < len(argv):
        if argv[i] == "--plan":                       # 複数回指定できる(単独の計画を、指定した順に区間として並べる。合計 3 区間まで)
            if i + 1 >= len(argv):
                sys.exit("--plan の値が無い")
            plan_paths.append(os.path.expanduser(argv[i + 1]))
            opts["--plan"] = argv[i + 1]
            i += 2
        elif argv[i] in opts:
            if i + 1 >= len(argv):
                sys.exit("%s の値が無い" % argv[i])
            opts[argv[i]] = argv[i + 1]
            i += 2
        elif argv[i].startswith("--"):
            sys.exit("未知のオプション: %s\n%s" % (argv[i], __doc__))
        else:
            pos.append(argv[i])
            i += 1
    if len(pos) != 2 or not opts["--plan"]:
        sys.exit(__doc__)
    grid_dir, out_dir = os.path.expanduser(pos[0]).rstrip("/") + "/", os.path.expanduser(pos[1]).rstrip("/")
    try:
        k_shift, cell_out = float(opts["--k"]), float(opts["--cell"])
    except ValueError as e:
        sys.exit("オプションの値が数値でない: %s" % e)
    terrain_mapping = opts["--mapping"]
    if terrain_mapping not in ("plane", "cylinder"):
        sys.exit("--mapping は plane か cylinder: %s" % terrain_mapping)
    plans = []
    for pp in plan_paths:
        with open(pp, encoding="utf-8") as f:
            plans.append(json.load(f))
    plan = plans[0]
    try:
        if len(plans) == 1:
            segs = parse_plan(plan)
        else:                                          # 計画を複数: 各計画の区間を順に並べ直す(各計画の length_m は必要。省略は不可)
            joined = []
            for pl in plans:
                for g in parse_plan(pl):
                    joined.append({"center": {"lat": g["lat"], "lon": g["lon"]}, "bearing_deg": g["bearing_deg"], "length_m": g["length_m"]})
            segs = parse_plan({"segments": joined})
    except (ValueError, KeyError, TypeError) as e:
        sys.exit("計画が不正: %s" % e)
    sector = int(opts["--sector"]) if opts["--sector"] is not None else int(plan["sector"] if plan.get("sector") is not None else -1)
    if not (0 <= sector <= 5 and sector % 2 == 0):
        sys.exit("sector は、陸のセクタ(0, 2, 4)のどれか(計画の sector か --sector): %d" % sector)
    check_outside_git(out_dir)
    if os.path.exists(out_dir) and os.listdir(out_dir) and not force:
        sys.exit("出力先が空でない: %s (上書きするなら --force)" % out_dir)
    if os.path.exists(out_dir) and os.listdir(out_dir) and not {"meta.json", "height.npy"} <= set(os.listdir(out_dir)):
        sys.exit("出力先が、このツールの出力に見えない(meta.json と height.npy が無い)ので、--force でも消さない: %s" % out_dir)
    with open(grid_dir + "meta.json", encoding="utf-8") as f:
        gmeta = json.load(f)
    cell = gmeta["cell_m"]
    h = np.load(grid_dir + "height.npy")
    mk = np.load(grid_dir + "mask.npy")
    wc = ws = None
    if use_water:
        for n in ("water_class.npy", "water_surface_m.npy"):
            if not os.path.exists(grid_dir + n):
                sys.exit("--water: %s が無い(先に wtr_to_grid.py)" % (grid_dir + n))
        wc = np.load(grid_dir + "water_class.npy")
        ws = np.load(grid_dir + "water_surface_m.npy")
    cover = ndimage.binary_fill_holes(mk | (wc == 2) if use_water else mk)
    segs = snap_segments(segs, cell_out)
    frames = frames_of(segs, gmeta)
    if opts["--zero"] == "auto" and use_water:
        foot = np.zeros(h.shape, bool)
        for fr in frames:
            foot |= footprint(h.shape, cell, fr["lx"], fr["ly"], fr["bearing"], fr["length_m"])
        sel = foot & (wc == 1) & cover & np.isfinite(ws)
        if not sel.any():
            sys.exit("区間の範囲に、川の水面が無い。--zero auto は使えない(--zero auto:<パーセント> か標高 m)")
        zero = float(np.percentile(ws[sel], 1))
        print("高度 0 = 標高 %.1f m(全区間の範囲の川の水面の 1%% 点 = 最も下流)" % zero, flush=True)
    elif opts["--zero"].startswith("auto"):
        pct = float(opts["--zero"].split(":")[1]) if ":" in opts["--zero"] else 60.0
        foot = np.zeros(h.shape, bool)
        for fr in frames:
            foot |= footprint(h.shape, cell, fr["lx"], fr["ly"], fr["bearing"], fr["length_m"])
        sel = foot & mk & np.isfinite(h)
        if not sel.any():
            sys.exit("区間の範囲に、地形が無い(位置・向きを確かめる)")
        zero = float(np.percentile(h[sel], pct))
        print("高度 0 = 標高 %.1f m(全区間の範囲の標高の %.0f%% 点)" % (zero, pct), flush=True)
    else:
        try:
            zero = float(opts["--zero"])
        except ValueError:
            sys.exit("--zero は auto:<パーセント> か標高 m: %s" % opts["--zero"])
    hh = h.copy()
    if use_water:
        hh[wc > 0] = ws[wc > 0]                              # 湖・川の升は、水面の高さ(穴の値は岸の複製で、水面ではない)
    hh = np.where(np.isfinite(hh), hh, zero)
    if not cover.all() and cover.any():
        nearest = ndimage.distance_transform_edt(~cover, return_distances=False, return_indices=True)
        hh = hh[nearest[0], nearest[1]]
    hrel = (hh - zero).astype(np.float32)
    nt = int(round(WIDTH / cell_out))
    for i, s in enumerate(segs):
        print("区間 %d: 中心 (%.5f, %.5f)、向き %.1f°、長さ %.1f km、軸方向 %.1f〜%.1f km" % (
            i, s["lat"], s["lon"], s["bearing_deg"], s["length_m"] / 1000, s["a_start_m"] / 1000 - 15, (s["a_start_m"] + s["length_m"]) / 1000 - 15), flush=True)
    height, flags = build(hrel, cover, frames, cell, k_shift, cell_out, nt, terrain_mapping=terrain_mapping, wclass=wc)
    height, flags, n_dropped = drop_small_islands(height, flags, MIN_ISLAND_CELLS)
    print("小さな孤島(%d セル未満)を %d 個取り除いた" % (MIN_ISLAND_CELLS, n_dropped), flush=True)
    covered = (flags & FLAG_COVERED) > 0
    if not covered.any():
        sys.exit("帯の中に、地形がある範囲が無い(位置・向きを確かめる)")
    na = height.shape[0]
    cut = (flags & FLAG_CUT) > 0
    seg_rows = segment_rows(segs, cell_out)
    drop_ends(height)
    stats = {
        "covered_fraction": float(covered.mean()),
        "cut_fraction_of_covered": float(cut.sum() / max(covered.sum(), 1)),
        "h_max_m": float(height.max()),
        "lake_cells": int(((flags & FLAG_LAKE) > 0).sum()), "river_cells": int(((flags & FLAG_RIVER) > 0).sum()),
        "covered_axial_range_km": [float((np.nonzero(covered.any(axis=1))[0].min() - na / 2) * LENGTH / na / 1000),
                                   float((np.nonzero(covered.any(axis=1))[0].max() + 1 - na / 2) * LENGTH / na / 1000)],
        "segment_covered_fraction": [float(covered[r0:r0 + n].mean()) for r0, n in seg_rows],
        "segment_h_max_m": [float(height[r0:r0 + n].max()) for r0, n in seg_rows],
    }
    print(json.dumps(stats, ensure_ascii=False, indent=1))
    tmp = out_dir + ".tmp"
    shutil.rmtree(tmp, ignore_errors=True)
    os.makedirs(tmp)
    np.save(os.path.join(tmp, "height.npy"), height)
    np.save(os.path.join(tmp, "flags.npy"), flags)
    height.astype("<f4").tofile(os.path.join(tmp, "height.f32"))
    flags.astype(np.uint8).tofile(os.path.join(tmp, "flags.u8"))
    preview_image(height, flags).save(os.path.join(tmp, "preview.png"))
    meta = {
        "radius_m": R, "length_m": LENGTH, "sector": sector, "sector_degrees": SECTOR_DEG,
        "end_drop": True, "axial_cells": na, "angle_cells": nt, "cell_m": cell_out,
        "axial_range_m": [-LENGTH / 2, LENGTH / 2], "angle_range_deg": [-SECTOR_DEG / 2, SECTOR_DEG / 2],
        "axes": "height.npy / flags.npy は (軸方向, 角度)。軸方向 0 = -15 km(コロニーの x)、角度 0 = -30°(セクタの中心から。スピンワードが正)。"
                "高さ = 床からの高さ(内壁から中心軸へ向かう向きが正)",
        "flags": {"1": "地形がある(covered)", "2": "床より下で切り抜いた(cut)", "4": "湖", "8": "川"},
        "bearing_deg": segs[0]["bearing_deg"], "k_m": k_shift, "zero_elevation_m": zero, "terrain_mapping": terrain_mapping, "water_model": use_water,
        "segments": [{"center_grid_m": [fr["lx"], fr["ly"]], "bearing_deg": fr["bearing"], "length_m": fr["length_m"], "a_start_m": fr["a_start_m"],
                      "center_lat_lon": [s["lat"], s["lon"]]} for fr, s in zip(frames, segs)],
        "plan": [os.path.abspath(pp) for pp in plan_paths],
        "mapping": "区間(最大 3)ごとに strip_cut.py と同じ写像(区間の中心・方位・長さ)で内壁へ写し、軸方向(x = -15 km から)へつなぐ。"
                   "つなぎ目は整合させない。合計が 30 km 未満のときの両端(南北の中央に寄せる)と、地形がある範囲の外は、h' = 0、covered = 0(今の床のまま)",
        "stats": stats, "source_grid": os.path.abspath(grid_dir),
        "retrieved": datetime.datetime.now().astimezone().isoformat(timespec="seconds"),
        "tool": "tools/plateau/strip_segments.py (git %s)" % _tool_version(), "license_note": LICENSE_NOTE,
    }
    public_meta.write_meta(tmp, meta, public_meta.sources_from_gmeta(gmeta, meta["tool"]))      # 同梱する meta.json(出典つき)と、開発用の meta_dev.json(座標・絶対パス)
    if os.path.exists(out_dir):
        shutil.rmtree(out_dir)
    os.replace(tmp, out_dir)
    print("保存:", out_dir)


if __name__ == "__main__":
    main()
