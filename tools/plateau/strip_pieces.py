"""Cut three 3.14 km x 10 km pieces from the east of a regional height grid and join them into one strip.

JP: 地域格子(`dem_mosaic.py` の出力)から、東の端から幅 3.14 km の片を 3 つ(東 → 西の順)切り出し、
片ごとにコロニーの内壁へ写して、軸方向に 30 km(片 1 つ = 10 km)つなぐ(都市部の倉敷・豊橋用。
決定は `SPECS/terrain-design.md` の「D1」の★3)。奥多摩のような 1 本の帯は `strip_cut.py`。

  片: 幅 3.14 km(= 帯の幅の弧 60° = R·π/3 = 3141.6 m。**2026-11-11 に 3 km から変更**。ユーザー指示。**それ以前に作ったデータは 3 km のまま**で、
      meta.json の `piece_width_m` を読むので、そのまま使える。作り直すときから 3.14 km)x 南北 10 km。引き伸ばさない(縮尺 1:1)。
      円筒(cylinder)の写像では、床は中心線から弧 ±1571 m まで使うので、幅 3.14 km でちょうど収まる。
      平面(plane)の写像の**実効の幅は、より広い**: 地形が床より低い所(平野)では、床の端(θ = ±30°)が、中心から約 ±(R − z)·tan30° ≒ ±1732 m の
      地形に当たる。隣の片と約 230 m ずつ重なって写る(害は無い。同じ地面が 2 つの片に出る)。
      片 p(0 = 最も東)の東の縁 = 東端 − 片の幅 x p。南北 10 km の窓は、片ごとに、被覆(地形のある範囲)が最も多い所を探す。
  向き: 軸方向 = 南向き(bearing 180°)。帯の進行方向の右 = スピンワード = 西。鏡像にならない(回転だけ)。
      片 0(最も東)が軸方向の始め(x = −15 km。北側の端)、片 2 が終わり(x = +15 km)。「東から西への順を北から南へ並べる」。
  接続: 片のつなぎ目は、整合させない(高さが飛ぶ所は、メッシュで急な面になる。決定済み)。
  高さ: 高度 0 = `--zero` の標高(m)。k で、切り出すベースを下げる(地形を床に対して上げる。既定 0)。
      地形が床の円筒のカーブより低い所は、床に切り抜かれる(平らな都市は、ほぼ全部が「切り抜き」で、今の平らな床と同じになる)。
      **標高 0 m(海面。★6 の「リアルの標高」)にすると、平野が数 m 高いだけで、帯の中心線の近く(幅 ±100〜200 m)だけが数 m の
      尾根のように盛り上がり、外側は切り抜かれる(2026-11-04 の倉敷で確認)。平野を床に載せるため、`--zero` を平野の標高より
      少し上にする(`--zero auto:60` = 片の範囲の標高の 60% 点。奥多摩は川の水面が高度 0 で、別の決め方)。
  水: 倉敷・豊橋の PLATEAU には水部モデルが無い(河と海は原則省く)。TIN の穴(海・川など)は、被覆なし = 今の床のまま。

使い方:
    python3 -I tools/plateau/strip_pieces.py <地域格子のフォルダ> <出力フォルダ> --sector 0 [--k 0] [--zero 0|auto:60] [--east-km X] [--y-top-km a b c] [--mapping plane|cylinder] [--force]
    --mapping: 地形(起伏)の貼り付け方。plane = 平面に貼る(既定。奥多摩のように急峻な地形向き。床のカーブより低い所は切り抜く)、
               cylinder = 円筒に沿わせる(なだらかな地形(倉敷)向き。標高をそのまま床の高さに足す)。**場所ごとに決める**(SPECS/terrain-design.md)
    python3 -I tools/plateau/strip_pieces.py --self-test
  --east-km: 東の縁の位置(地域格子の東端からの距離でなく、格子の x(東、km)。既定 = 自動(被覆が最も多い、最も東の位置))
  --y-top-km: 3 つの片の、北端の y(格子の北、km)。既定 = 自動

出力フォルダは `strip_cut.py` と同じ形式(`height.npy` `flags.npy` `height.f32` `flags.u8` `meta.json` `preview.png`)。
meta.json に、`sector` と、片ごとの位置・被覆(`pieces`)を書く。**出力先は git の外**(`check_outside_git`)。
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
from strip_cut import (drop_ends, FLAG_COVERED, FLAG_CUT, LENGTH, MIN_ISLAND_CELLS, R, SECTOR_DEG, cut_strip,  # noqa: E402
                       drop_small_islands, preview_image)

PIECES = 3
PIECE_WIDTH = math.pi * R / 3         # 片の幅(m)= 床の幅(弧 60°)= 3141.59 m。2026-11-11 に 3000 m から変更(ユーザー指示)
PIECE_LENGTH = LENGTH / PIECES        # 片の長さ(南北、m)
BEARING = 180.0                       # 軸方向 = 南


def window_coverage(cover, cell, x_east, piece):
    """Return (best_top_row_index, best_fraction, fractions) for the 10 km windows of one 3 km column.

    JP: 東の縁 x_east(m)の片 piece(0 が最も東)の列で、南北 10 km の窓をずらして、被覆の割合が最大になる位置を探す。
    戻り値: (最大のときの窓の北端の行番号、その割合、全ての窓の割合)。行番号は格子の行(0 = 最も南)で、北端 = 窓の最も大きい行。
    """
    c1 = int(round((x_east - PIECE_WIDTH * piece) / cell))
    c0 = c1 - int(round(PIECE_WIDTH / cell))
    if c0 < 0 or c1 > cover.shape[1]:
        return None, -1.0, None
    wlen = int(round(PIECE_LENGTH / cell))
    col = cover[:, c0:c1].sum(axis=1).astype(np.float64)                # 行ごとの被覆の升の数
    cs = np.concatenate([[0.0], np.cumsum(col)])
    n = cover.shape[0]
    if n < wlen:
        return None, -1.0, None
    tops = np.arange(wlen, n + 1)                                       # 窓 = 行 [top - wlen, top)
    fr = (cs[tops] - cs[tops - wlen]) / (wlen * (c1 - c0))
    i = len(fr) - 1 - int(np.argmax(fr[::-1]))                         # 同じ割合なら、最も北の窓
    return int(tops[i]), float(fr[i]), fr


def choose_pieces(cover, cell, east_km=None, y_top_km=None):
    """Return (list of piece dicts (piece_east, y_top, coverage), score) chosen automatically or from the arguments.

    JP: 片の位置(東の縁と北端)を決める。自動: 3 片の平均の被覆が最大になる東の縁のうち、最も東のもの(最大から 3 ポイント以内)。
    片ごとの北端は、被覆が最大の窓。east_km / y_top_km で上書きできる。
    """
    rows, cols = cover.shape
    if east_km is not None:
        cands = [east_km * 1000.0]
    else:
        east_end = float(np.nonzero(cover.any(axis=0))[0].max() + 1) * cell
        cands = list(np.arange(east_end, PIECES * PIECE_WIDTH - 1, -200.0))      # 東から西へ(3 片が入る範囲)
    best = []
    for xe in cands:
        res = [window_coverage(cover, cell, xe, p) for p in range(PIECES)]
        if any(r[0] is None for r in res):
            continue
        best.append((float(np.mean([r[1] for r in res])), xe, res))
    if not best:
        raise SystemExit("3 つの片(幅 3.14 km x 3)を切り出せる範囲が、格子に無い")
    top_score = max(b[0] for b in best)
    pick = next(b for b in best if b[0] >= top_score - 0.03)            # cands は東から西の順なので、最も東
    score, xe, res = pick
    pieces = []
    for p in range(PIECES):
        top_row = res[p][0]
        frac = res[p][1]
        if y_top_km is not None:
            top_row = int(round(y_top_km[p] * 1000.0 / cell))
            _, _, fr = window_coverage(cover, cell, xe, p)
            wlen = int(round(PIECE_LENGTH / cell))
            frac = float(fr[min(max(top_row - wlen, 0), len(fr) - 1)]) if fr is not None else -1.0
        pieces.append({"piece_east": float(xe - PIECE_WIDTH * p), "y_top": float(top_row * cell), "coverage": float(frac)})
    return pieces, float(score)


def build(hrel, cover, pieces, cell, k_shift, na_piece, nt, return_hits=False, terrain_mapping="plane", piece_width=None):
    """Cut every piece and join them along the axis. Return (height, flags).

    JP: 片ごとに `cut_strip`(bearing 180°、1 片 = 10 km)で切り出し、軸方向につなぐ(片 0 が x = −15 km から)。
    """
    heights, flagss, hxs, hys = [], [], [], []
    piece_width = PIECE_WIDTH if piece_width is None else piece_width      # 古い帯(3 km)を作り直す・写真を焼き直すときは、meta の piece_width_m を渡す
    wc = np.zeros(hrel.shape, np.uint8)                                 # 水部モデルは無い
    for pc in pieces:
        lx = pc["piece_east"] - piece_width / 2                         # 片の中心(東、m)
        ly = pc["y_top"] - PIECE_LENGTH / 2                             # 片の中心(北、m)
        res = cut_strip(hrel, cover, wc, lx, ly, BEARING, cell, na_piece, nt, k_shift=k_shift, length=PIECE_LENGTH, return_hits=return_hits,
                        terrain_mapping=terrain_mapping)
        heights.append(res[0])
        flagss.append(res[1])
        if return_hits:
            hxs.append(res[2])
            hys.append(res[3])
    h_all, f_all = np.concatenate(heights, axis=0), np.concatenate(flagss, axis=0)
    if return_hits:
        return h_all, f_all, np.concatenate(hxs, axis=0), np.concatenate(hys, axis=0)
    return h_all, f_all


def self_test():
    """Self test with a synthetic grid (JP: 合成した格子での自己検査). Return the number of failures."""
    fails = 0

    def check(name, ok):
        nonlocal fails
        print(("  OK " if ok else "  NG ") + name)
        fails += 0 if ok else 1

    cell = 10.0
    rows, cols = 1500, 1200                       # 15 km(南北)x 12 km(東西)
    cover = np.ones((rows, cols), bool)
    cover[:, 1100:] = False                        # 東の 1 km は地形なし
    cover[:300, :] = False                         # 南の 3 km は地形なし
    pcs, score = choose_pieces(cover, cell)
    check("東の縁は、被覆のある所(約 11 km)で、3 片とも北側の窓(被覆 100%)", abs(pcs[0]["piece_east"] - 11000.0) <= 200.0 and all(p["coverage"] > 0.99 for p in pcs))
    check("片 1・2 の東の縁は、片の幅(3.14 km)ずつ西", abs(pcs[1]["piece_east"] - (pcs[0]["piece_east"] - PIECE_WIDTH)) < 1e-6 and abs(pcs[2]["piece_east"] - (pcs[0]["piece_east"] - 2 * PIECE_WIDTH)) < 1e-6)
    check("北端は、格子の北端(15 km)", all(abs(p["y_top"] - 15000.0) < 1e-6 for p in pcs))
    hrel = np.zeros((rows, cols), np.float32)
    # 片 0 の中心の真西に、高さ 600 m の丘(軸の真下)を置く: 片 0 の中心 = (東 pe - 1.5 km, 北 y_top - 5 km)
    cx0 = pcs[0]["piece_east"] - PIECE_WIDTH / 2                    # 片 0 の中心線(幅 3.14 km)
    cy0 = pcs[0]["y_top"] - 5000.0
    yy, xx = np.mgrid[0:rows, 0:cols]
    hill = 600.0 * np.exp(-(((xx + 0.5) * cell - cx0) ** 2 + ((yy + 0.5) * cell - cy0) ** 2) / (2 * 150.0 ** 2))
    hrel = hill.astype(np.float32)
    na_piece = int(round(PIECE_LENGTH / cell))
    nt = int(round(math.pi * R / 3 / cell))
    height, flags = build(hrel, cover, pcs, cell, 0.0, na_piece, nt)
    check("形は (3000, 314)", height.shape == (3 * na_piece, nt))
    # 丘は、片 0 の中心 = 軸方向 −15 km + 5 km = −10 km、角度 0(中央)。そこが最も高い
    ia, it = np.unravel_index(np.argmax(height), height.shape)
    check("最も高い所は、片 0 の中心(軸方向 −10 km、角度 中央付近)", abs((ia + 0.5) * 10.0 - 15000.0 + 15000.0 - 5000.0) < 60.0 and abs(it - nt / 2) < 4)
    check("丘の高さは、およそ 600 m(円筒のカーブ 0 の中央)", 560.0 < height.max() <= 601.0)
    check("平らな所は、床に切り抜かれて被覆(covered + cut)", bool(((flags[100, 100] & FLAG_COVERED) > 0) and ((flags[100, 100] & FLAG_CUT) > 0)))
    # 向き(鏡像・南北反転の検出): 片 1 の中心から、北へ 1 km・西へ 800 m に丘を置く。軸方向 = 南なので a = −1000 m(北は軸方向の手前)、
    # 右 = 西 = スピンワード(θ > 0)なので θ > 0。片 1 の中心の軸方向 = 0
    cx1 = pcs[1]["piece_east"] - PIECE_WIDTH / 2
    cy1 = pcs[1]["y_top"] - 5000.0
    hill2 = 500.0 * np.exp(-(((xx + 0.5) * cell - (cx1 - 800.0)) ** 2 + ((yy + 0.5) * cell - (cy1 + 1000.0)) ** 2) / (2 * 100.0 ** 2))
    height2, _ = build(hill2.astype(np.float32), cover, pcs, cell, 0.0, na_piece, nt)
    ia, it = np.unravel_index(np.argmax(height2), height2.shape)
    a_m = (ia + 0.5) * LENGTH / height2.shape[0] - LENGTH / 2
    th_deg = -SECTOR_DEG / 2 + (it + 0.5) * SECTOR_DEG / nt
    check("非対称の丘: 軸方向 −1000 m(北が手前)、角度 θ > 0(西 = スピンワード)に写る(鏡像・南北反転がない)",
          abs(a_m + 1000.0) < 40.0 and 10.0 < th_deg < 25.0)
    return fails


def main():
    """Command line entry point (see the module docstring for usage)."""
    argv = sys.argv[1:]
    if argv and argv[0] == "--self-test":
        r = self_test()
        print("strip_pieces 自己検査: %s" % ("OK" if r == 0 else "NG %d 件" % r))
        sys.exit(1 if r else 0)
    force = "--force" in argv
    argv = [a for a in argv if a != "--force"]
    opts = {"--sector": None, "--k": "0", "--zero": "0", "--east-km": None, "--cell": "10", "--mapping": "plane"}
    pos, y_top = [], None
    i = 0
    while i < len(argv):
        if argv[i] == "--y-top-km":
            try:
                y_top = [float(v) for v in argv[i + 1:i + 4]]
            except ValueError:
                sys.exit("--y-top-km の値が数値でない")
            if len(y_top) != 3:
                sys.exit("--y-top-km は 3 つ(片 0 1 2)")
            i += 4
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
    if len(pos) < 2 or opts["--sector"] is None:
        sys.exit(__doc__)
    grid_dir, out_dir = os.path.expanduser(pos[0]).rstrip("/") + "/", os.path.expanduser(pos[1]).rstrip("/")
    try:
        sector, k_shift, cell_out = int(opts["--sector"]), float(opts["--k"]), float(opts["--cell"])
        zero_arg = opts["--zero"]
        zero_pct = (float(zero_arg.split(":")[1]) if ":" in zero_arg else 60.0) if zero_arg.startswith("auto") else None   # auto = auto:60
        zero = float(zero_arg) if zero_pct is None else 0.0
        east_km = float(opts["--east-km"]) if opts["--east-km"] is not None else None
    except ValueError as e:
        sys.exit("オプションの値が数値でない: %s" % e)
    terrain_mapping = opts["--mapping"]
    if terrain_mapping not in ("plane", "cylinder"):
        sys.exit("--mapping は plane か cylinder: %s" % terrain_mapping)
    if not (0 <= sector <= 5 and sector % 2 == 0):
        sys.exit("--sector は、陸のセクタ(0, 2, 4)のどれか: %d" % sector)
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
    cover = ndimage.binary_fill_holes(mk)
    pieces, score = choose_pieces(cover, cell, east_km, y_top)
    print("片(東の縁・北端・被覆):", flush=True)
    for p, pc in enumerate(pieces):
        print("  片 %d: 東の縁 %.1f km、北端 %.1f km、被覆 %.1f%%" % (p, pc["piece_east"] / 1000, pc["y_top"] / 1000, 100 * pc["coverage"]), flush=True)
    if zero_pct is not None:                                          # 片の範囲(被覆のある升)の標高の分位点を、高度 0 にする
        sel = np.zeros(cover.shape, bool)
        for pc in pieces:
            c1 = int(round(pc["piece_east"] / cell)); r1 = int(round(pc["y_top"] / cell))
            sel[max(r1 - int(round(PIECE_LENGTH / cell)), 0):r1, max(c1 - int(round(PIECE_WIDTH / cell)), 0):c1] = True
        zero = float(np.percentile(h[sel & mk], zero_pct))
        print("高度 0 = 標高 %.1f m(片の範囲の標高の %.0f%% 点)" % (zero, zero_pct), flush=True)
    hh = np.where(np.isfinite(h), h, zero)
    if not cover.all() and cover.any():
        nearest = ndimage.distance_transform_edt(~cover, return_distances=False, return_indices=True)
        hh = hh[nearest[0], nearest[1]]
    hrel = (hh - zero).astype(np.float32)
    na_piece = int(round(PIECE_LENGTH / cell_out))
    nt = int(round(math.pi * R / 3 / cell_out))
    height, flags = build(hrel, cover, pieces, cell, k_shift, na_piece, nt, terrain_mapping=terrain_mapping)
    height, flags, n_dropped = drop_small_islands(height, flags, MIN_ISLAND_CELLS)
    print("小さな孤島(%d セル未満)を %d 個取り除いた" % (MIN_ISLAND_CELLS, n_dropped), flush=True)
    covered = (flags & FLAG_COVERED) > 0
    if not covered.any():
        sys.exit("帯の中に、地形がある範囲が無い(位置を確かめる)")
    cut = (flags & FLAG_CUT) > 0
    na = height.shape[0]
    drop_ends(height)
    stats = {
        "covered_fraction": float(covered.mean()),
        "cut_fraction_of_covered": float(cut.sum() / max(covered.sum(), 1)),
        "h_max_m": float(height.max()),
        "lake_cells": 0, "river_cells": 0,
        "covered_axial_range_km": [float((np.nonzero(covered.any(axis=1))[0].min() - na / 2) * LENGTH / na / 1000),
                                   float((np.nonzero(covered.any(axis=1))[0].max() + 1 - na / 2) * LENGTH / na / 1000)],
        "piece_covered_fraction": [float(covered[p * na_piece:(p + 1) * na_piece].mean()) for p in range(PIECES)],
        "piece_h_max_m": [float(height[p * na_piece:(p + 1) * na_piece].max()) for p in range(PIECES)],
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
        "bearing_deg": BEARING, "k_m": k_shift, "zero_elevation_m": zero,
        "terrain_mapping": terrain_mapping,
        "pieces": pieces, "piece_width_m": PIECE_WIDTH, "piece_length_m": PIECE_LENGTH,
        "mapping": "3.14 km x 10 km の片を 3 つ(東の端から、東 → 西)、片ごとに strip_cut.py と同じ写像(軸方向 = 南、右 = 西 = スピンワード)で内壁へ写し、"
                   "軸方向(x = -15 km から)へつなぐ。つなぎ目は整合させない。地形がある範囲の外は、h' = 0、covered = 0(今の床のまま)",
        "stats": stats, "source_grid": os.path.abspath(grid_dir),
        "retrieved": datetime.datetime.now().astimezone().isoformat(timespec="seconds"),
        "tool": "tools/plateau/strip_pieces.py (git %s)" % _tool_version(), "license_note": LICENSE_NOTE,
    }
    public_meta.write_meta(tmp, meta, public_meta.sources_from_gmeta(gmeta, meta["tool"]))      # 同梱する meta.json(出典つき)と、開発用の meta_dev.json(座標・絶対パス)
    if os.path.exists(out_dir):
        shutil.rmtree(out_dir)
    os.replace(tmp, out_dir)
    print("保存:", out_dir)


if __name__ == "__main__":
    main()
