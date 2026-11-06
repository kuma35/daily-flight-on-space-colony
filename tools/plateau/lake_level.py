"""Make a lake surface follow the colony floor (constant altitude) instead of a flat tilted plane.

JP: 帯(`strip_cut.py` の出力)の湖の水面を、コロニーの円周に沿わせる(重力方向に鉛直。床からの高さが一定)。
`strip_cut.py` は、地形を平面のまま円筒の内側に置くので、湖の水面(平面)も平面のまま。陸の中心(角度 0)から横へ離れる
ほど、水面が重力方向に対して傾き、床からの高さが下がる(h' = R − (R − z)/cos θ。水位 z = 297 m の湖で、角度 15° なら
約 202 m、30° なら床より下)。これを、湖のセルの高さ(床からの高さ)を、帯の中心線での値 z_w の一定にして直す。
  水位 z_w : 湖(連結成分)のセルについて、元の平面の高さ z = R − (R − h')·cos θ の中央値。
  地形との境目(ユーザー指示 2026-11-06):
    - 地形より水面が低い所 → 地形の端を崖とする。何もしない(高さの表の隣り合うセルの差が、そのまま崖になる)。
    - 地形より水面が高い所 → 水面を延長する。湖のセルから、隣りのセルへ、地形が水面より低い(h' < z_w)間、水面を広げる。
      ただし、次の 2 つで止める(無制限に広げると、下流の谷など、帯の 37 km2 が水没した):
        (1) 本来(平面)の高さが水位以上のセルだけ(`z >= z_w`): 本来から水位より低い所(ダムの下流の谷など)は、広げない。
            曲率で「水位より低く見えるだけ」の斜面(陸の中心から離れるほど、地形の h' は低くなる)だけを、水面にする。
        (2) 湖から --extend-max m(既定 600 m)まで。
  延長したセルは、湖のフラグ(4)を付け、高さは z_w。川(8)・切り抜き(2)のフラグは外す。
  建物(`bldg_to_strip.py` の出力。--buildings)は、新しく湖になったセルにかかるものを省く。

使い方:
    python3 -I tools/plateau/lake_level.py <帯のフォルダ> <出力フォルダ> [--buildings <建物のフォルダ> <建物の出力フォルダ>]
                                           [--extend-max 600] [--min-cells 5000] [--force]
    python3 -I tools/plateau/lake_level.py --self-test

出力フォルダ: 帯のフォルダと同じ形(height.npy / flags.npy / height.f32 / flags.u8 / preview.png / meta.json、photo.* はコピー)。
meta.json に "lake_level"(水位・追加したセル数・上限)を足す。**出力先は git の外**(`check_outside_git`)。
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
from dem_to_grid import check_outside_git  # noqa: E402
from strip_cut import FLAG_COVERED, FLAG_CUT, FLAG_LAKE, FLAG_RIVER, preview_image  # noqa: E402

R_DEFAULT = 3000.0
EIGHT = np.ones((3, 3), bool)


def level_lakes(height, flags, thetas, radius, cell_m, extend_max_m, min_cells):
    """Return (height, flags, info): the strip with large lakes made level (constant altitude).

    JP: 大きい湖(min_cells 以上の連結成分)ごとに、水面を床からの高さ一定にし、傾きで水位より低く見える斜面へ、extend_max_m まで水面を延長する。
    thetas = 各角度の列のラジアン(セクタの中心から)。戻り値の info = 湖ごとの [水位 z_w、湖のセル数、追加したセル数]。入力は変更しない。
    """
    h = height.astype(np.float64).copy()
    f = flags.copy()
    cth = np.cos(thetas)[None, :]
    lake = (f & FLAG_LAKE) > 0
    lab, n = ndimage.label(lake, structure=EIGHT)
    info = []
    covered = (f & FLAG_COVERED) > 0
    cut = (f & FLAG_CUT) > 0
    z_plane = radius - (radius - h) * cth                      # 元の平面の高さ(切り抜きのセルは、床より下で不明)
    steps = int(round(extend_max_m / cell_m))
    for i in range(1, n + 1):
        comp = lab == i
        n_cells = int(comp.sum())
        if n_cells < min_cells:
            continue
        zw = float(np.median(z_plane[comp]))
        # 水面を広げる候補: 地形がある・切り抜きでない・今の高さが水位より低い・本来の高さが水位以上(下流の谷などを除く)
        cand = covered & ~cut & ~comp & (h < zw - 0.5) & (z_plane >= zw - 1.0) & ~lake
        cur = comp.copy()
        for _ in range(steps):
            nxt = (ndimage.binary_dilation(cur, structure=EIGHT) & cand) | cur
            if nxt.sum() == cur.sum():
                break
            cur = nxt
        added = cur & ~comp
        water = cur
        h[water] = zw
        f[water] = (f[water] & ~(FLAG_CUT | FLAG_RIVER)) | FLAG_COVERED | FLAG_LAKE
        info.append([zw, n_cells, int(added.sum())])
    return h.astype(np.float32), f, info


def drop_buildings_on_lake(buildings, flags, axial_len, angle_deg):
    """Return the buildings whose cell (and neighbours) are not lake.

    JP: buildings = (棟数, 9) の配列(列 0 = a(軸方向 m、0 = 帯の中心)、列 1 = theta_deg)。湖のセル(とその隣り)にかかる棟を省く。
    返す: (残した配列, 省いた数)。
    """
    na, nt = flags.shape
    lake = ndimage.binary_dilation((flags & FLAG_LAKE) > 0, structure=EIGHT)
    ia = np.clip(((buildings[:, 0] + axial_len / 2) / axial_len * na).astype(int), 0, na - 1)
    it = np.clip(((buildings[:, 1] + angle_deg / 2) / angle_deg * nt).astype(int), 0, nt - 1)
    drop = lake[ia, it]
    return buildings[~drop], int(drop.sum())


def self_test():
    """Check the leveling on a synthetic strip. Returns the number of failures."""
    fails = 0

    def expect(label, ok):
        nonlocal fails
        print("  %s %s" % ("OK" if ok else "NG", label))
        if not ok:
            fails += 1

    R = R_DEFAULT
    na, nt, cell = 40, 60, 10.0
    thetas = np.radians(-30 + (np.arange(nt) + 0.5) * 60 / nt)
    cth = np.cos(thetas)[None, :]
    zw = 100.0
    # 平面の地形: 中央の湖(z = 100)、湖の左右は z = 130 の台地(曲率で、横では h' が水位より低くなる)、下流側(軸方向の終わり)は z = 40 の谷
    z = np.full((na, nt), 130.0)
    z[:, 20:40] = zw
    z[30:, :] = 40.0
    h_raw = R - (R - z) / cth
    h = np.maximum(h_raw, 0.0).astype(np.float32)
    flags = np.full((na, nt), FLAG_COVERED, np.uint8)
    flags[h_raw <= 0.0] |= FLAG_CUT                           # 床より下の地形は、床に切り抜く(strip_cut.py と同じ)
    lake = np.zeros((na, nt), bool)
    lake[:25, 20:40] = True
    flags[lake] |= FLAG_LAKE
    h2, f2, info = level_lakes(h, flags, thetas, R, cell, 600.0, 100)
    L = (f2 & FLAG_LAKE) > 0
    expect("湖が 1 つ見つかる", len(info) == 1)
    expect("水位は、中心線(平面)の 100 m", abs(info[0][0] - zw) < 1.0)
    expect("湖のセルの高さが一定(水位)", bool(np.allclose(h2[L], info[0][0])))
    expect("元の湖のセルは、全部湖のまま", bool(L[lake].all()))
    expect("水面が、傾きで低く見える横の斜面へ延長された", int(L[:25, 40:].sum()) > 0)
    expect("下流の谷(本来の高さが水位より低い)には広がらない", not bool(L[30:, :].any()))
    expect("崖(水面より高い所)は触らない: 水位より高い地形の高さは、そのまま", bool(np.allclose(h2[~L], h[~L])))
    h3, f3, info3 = level_lakes(h, flags, thetas, R, cell, 20.0, 100)
    expect("延長の上限(20 m = 2 セル)を守る", int(((f3 & FLAG_LAKE) > 0)[:25, 40:].sum()) <= 2 * 25 + 4)
    h4, f4, info4 = level_lakes(h, flags, thetas, R, cell, 600.0, 100000)
    expect("小さい湖(min_cells 未満)は、何もしない", len(info4) == 0 and bool(np.array_equal(h4, h)))
    b = np.array([[0.0, 0.0, 0, 5, 5, 8, 0, 0, 0]], np.float64)
    kept, n_drop = drop_buildings_on_lake(np.vstack([b, [[-180.0, 25.0, 0, 5, 5, 8, 0, 1, 0]]]), f2, 400.0, 60.0)
    expect("湖にかかる建物を省く(1 棟)", n_drop >= 1 and len(kept) <= 1)
    print("lake_level の自己検査: %s" % ("OK" if fails == 0 else "NG(%d)" % fails))
    return fails


def main():
    """Command line entry point (see the module docstring for usage)."""
    argv = sys.argv[1:]
    if argv and argv[0] == "--self-test":
        sys.exit(1 if self_test() else 0)
    force = "--force" in argv
    argv = [a for a in argv if a != "--force"]
    opts = {"--extend-max": "600", "--min-cells": "5000"}
    bdirs = None
    pos = []
    i = 0
    while i < len(argv):
        if argv[i] in opts:
            if i + 1 >= len(argv):
                sys.exit("%s の値が無い" % argv[i])
            opts[argv[i]] = argv[i + 1]
            i += 2
        elif argv[i] == "--buildings":
            if i + 2 >= len(argv):
                sys.exit("--buildings は、建物のフォルダと出力フォルダの 2 つが要る")
            bdirs = (os.path.expanduser(argv[i + 1]).rstrip("/"), os.path.expanduser(argv[i + 2]).rstrip("/"))
            i += 3
        elif argv[i].startswith("--"):
            sys.exit("未知のオプション: %s\n%s" % (argv[i], __doc__))
        else:
            pos.append(argv[i])
            i += 1
    if len(pos) != 2:
        sys.exit(__doc__)
    src, out = os.path.expanduser(pos[0]).rstrip("/"), os.path.expanduser(pos[1]).rstrip("/")
    try:
        extend_max, min_cells = float(opts["--extend-max"]), int(opts["--min-cells"])
    except ValueError as e:
        sys.exit("オプションの値が数値でない: %s" % e)
    for d in [out] + ([bdirs[1]] if bdirs else []):
        check_outside_git(d)
        if os.path.exists(d) and os.listdir(d) and not force:
            sys.exit("出力先が空でない: %s (上書きするなら --force)" % d)
    with open(os.path.join(src, "meta.json"), encoding="utf-8") as fh:
        meta = json.load(fh)
    height = np.load(os.path.join(src, "height.npy"))
    flags = np.load(os.path.join(src, "flags.npy"))
    na, nt = height.shape
    radius, cell_m = float(meta["radius_m"]), float(meta["cell_m"])
    sector_deg = float(meta["sector_degrees"])
    thetas = np.radians(-sector_deg / 2 + (np.arange(nt) + 0.5) * sector_deg / nt)
    h2, f2, info = level_lakes(height, flags, thetas, radius, cell_m, extend_max, min_cells)
    if not info:
        sys.exit("大きい湖(%d セル以上)が見つからない" % min_cells)
    for zw, n_cells, added in info:
        print("湖: %d セル(%.2f km2)、水位 z = %.1f m(床からの高さ。一定)、延長で追加 %d セル(%.2f km2。上限 %.0f m)"
              % (n_cells, n_cells * cell_m ** 2 / 1e6, zw, added, added * cell_m ** 2 / 1e6, extend_max))
    tmp = out + ".tmp"
    shutil.rmtree(tmp, ignore_errors=True)
    shutil.copytree(src, tmp)
    np.save(os.path.join(tmp, "height.npy"), h2)
    np.save(os.path.join(tmp, "flags.npy"), f2)
    h2.astype("<f4").tofile(os.path.join(tmp, "height.f32"))
    f2.astype(np.uint8).tofile(os.path.join(tmp, "flags.u8"))
    preview_image(h2, f2).save(os.path.join(tmp, "preview.png"))
    meta["lake_level"] = {
        "lakes": [{"z_w_m": z, "cells": n, "added_cells": a} for z, n, a in info], "extend_max_m": extend_max,
        "min_cells": min_cells, "rule": "湖の水面を床からの高さ一定にし、地形が水面より低く見える斜面(本来の高さは水位以上)へ、上限まで延長。"
        "水面が地形より低い所は崖(何もしない)", "date": datetime.datetime.now().astimezone().isoformat(timespec="seconds"),
        "tool": "tools/plateau/lake_level.py"}
    meta["stats"]["lake_cells"] = int(((f2 & FLAG_LAKE) > 0).sum())
    meta["stats"]["h_max_m"] = float(h2.max())
    with open(os.path.join(tmp, "meta.json"), "w", encoding="utf-8") as fh:
        json.dump(meta, fh, ensure_ascii=False, indent=1, allow_nan=False)
        fh.write("\n")
    if os.path.exists(out):
        shutil.rmtree(out)
    os.replace(tmp, out)
    print("保存:", out)
    if bdirs:
        bsrc, bout = bdirs
        b = np.load(os.path.join(bsrc, "buildings.npy"))
        kept, n_drop = drop_buildings_on_lake(b, f2, float(meta["length_m"]), sector_deg)
        btmp = bout + ".tmp"
        shutil.rmtree(btmp, ignore_errors=True)
        shutil.copytree(bsrc, btmp)
        np.save(os.path.join(btmp, "buildings.npy"), kept)
        kept.astype("<f4").tofile(os.path.join(btmp, "buildings.f32"))
        with open(os.path.join(btmp, "buildings.json"), encoding="utf-8") as fh:
            bj = json.load(fh)
        bj["count"] = int(len(kept))
        with open(os.path.join(btmp, "buildings.json"), "w", encoding="utf-8") as fh:
            json.dump(bj, fh)
        if os.path.exists(bout):
            shutil.rmtree(bout)
        os.replace(btmp, bout)
        print("建物: %d 棟のうち、新しく湖になったセルにかかる %d 棟を省いて %d 棟。保存: %s" % (len(b), n_drop, len(kept), bout))


if __name__ == "__main__":
    main()
