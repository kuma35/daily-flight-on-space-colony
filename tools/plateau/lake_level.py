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
  帯の縁(角度の両端)の山(ユーザー指示 2026-11-07。2 回目の作り直し): 水面が帯の縁まで届くと、縁の外(地形なし = 床。水面は床より約 300 m 高い)へ
    水があふれて見える。そこで、湖が縁の帯(--edge-band セル)に触れる軸方向の範囲(前後 --edge-margin セルを足す)に、**縁に沿った尾根(山)**を作り、
    水を堰き止める。頂上は縁に近く(縁の外は、今までどおり床への崖)、湖側へ、なめらかに(smoothstep)水位まで下がる。
    1 回目は、高さ一定(水位 + 40 m)の平らな頂上で、湖の形のままの台地に見えた(ユーザー指摘)ので、次のようにした:
      - 頂上の高さ(--edge-wall の ±30 %)と、足元までの幅(--edge-band の ±25 %)を、軸方向にゆるやかに(数百 m の周期で)揺らす。
      - 全体に、小さなでこぼこ(±4 m。尾根の上だけ)を足す。
      - 尾根の両端は、--edge-taper セルかけて、なめらかに元の地形へ下げる。元の地形が尾根より高ければ、そのまま。
      - 水面は、尾根の足元(水位 + 1 m の等高線)で切れる。尾根のセルは陸(湖のフラグを外し、被覆あり)。
    揺らぎは、固定の乱数(--edge-seed)で、同じ入力から同じ形ができる。北の縁も同じ規則(湖が届く所だけ)。
  建物(`bldg_to_strip.py` の出力。--buildings)は、新しく湖になったセルにかかるものを省く。

使い方:
    python3 -I tools/plateau/lake_level.py <帯のフォルダ> <出力フォルダ> [--buildings <建物のフォルダ> <建物の出力フォルダ>]
                                           [--extend-max 600] [--min-cells 5000] [--edge-wall 40] [--edge-band 18] [--edge-margin 30] [--edge-taper 60] [--edge-seed 1] [--allow-none] [--force]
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
from strip_cut import FLAG_COVERED, FLAG_CUT, FLAG_LAKE, FLAG_RIVER, drop_ends, preview_image  # noqa: E402

R_DEFAULT = 3000.0
EIGHT = np.ones((3, 3), bool)


def level_lakes(height, flags, thetas, radius, cell_m, extend_max_m, min_cells, edge_wall_m=0.0, edge_band=18, edge_margin=30, edge_taper=60, edge_seed=1):
    """Return (height, flags, info): the strip with large lakes made level (constant altitude).

    JP: 大きい湖(min_cells 以上の連結成分)ごとに、水面を床からの高さ一定にし、傾きで水位より低く見える斜面へ、extend_max_m まで水面を延長する。
    thetas = 各角度の列のラジアン(セクタの中心から)。戻り値の info = 湖ごとの [水位 z_w、湖のセル数、追加したセル数]。入力は変更しない。
    edge_wall_m > 0 なら、湖が帯の縁(角度の両端から edge_band セル)に触れる軸方向の範囲に、縁に沿った尾根(山)を作る(モジュールの説明参照)。
    戻り値は (高さ, flags, info, 壁にしたセルの mask)。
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
    wall_all = np.zeros(h.shape, bool)
    for i in range(1, n + 1):
        comp = lab == i
        n_cells = int(comp.sum())
        if n_cells < min_cells:
            continue
        zw = float(np.median(z_plane[comp]))
        # 水面を広げる候補: 地形がある・切り抜きでない・今の高さが水位より低い・本来の高さが水位以上(下流の谷などを除く)
        cand = covered & ~cut & ~comp & (h < zw - 0.5) & (z_plane >= zw - 1.0) & ~lake
        cand[[0, -1], :] = False                                # 軸方向の端の行は床へ落とす行(drop_ends)。そこを伝って湖を広げない
        cur = comp.copy()
        for _ in range(steps):
            nxt = (ndimage.binary_dilation(cur, structure=EIGHT) & cand) | cur
            if nxt.sum() == cur.sum():
                break
            cur = nxt
        added = cur & ~comp
        water = cur
        h[water] = zw
        f[water] = (f[water] & (~(FLAG_CUT | FLAG_RIVER) & 0xFF)) | FLAG_COVERED | FLAG_LAKE
        info.append([zw, n_cells, int(added.sum())])
        if edge_wall_m > 0.0:
            wall = build_edge_wall(h, f, zw, edge_wall_m, edge_band, edge_margin, edge_taper, edge_seed)
            wall_all |= wall
    return h.astype(np.float32), f, info, wall_all


def _smoothstep(t):
    t = np.clip(t, 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def _smooth_noise(n, wavelength, rng):
    """Return smooth 1D noise in [-1, 1] of length n (correlation length about `wavelength` cells)."""
    x = ndimage.gaussian_filter1d(rng.standard_normal(n + 2 * int(3 * wavelength) + 2), max(wavelength / 2.0, 1.0))
    x = x[int(3 * wavelength) + 1: int(3 * wavelength) + 1 + n]
    return np.clip(x / (np.abs(x).max() + 1e-9) * 1.6, -1.0, 1.0)


def build_edge_wall(h, f, zw, wall_m, band, margin, taper, seed=1):
    """Raise a natural-looking ridge along the strip's lateral edges where the lake reaches them (h, f are changed in place). Returns the ridge mask.

    JP: 湖(フラグ 4)が帯の縁(角度の両端から band セル)に触れる軸方向の範囲(前後 margin セルを足して、さらに taper セルかけて下げる)に、
    縁に沿った尾根を作る。断面: 縁(d = 0)で頂上、湖側へ smoothstep で足元(d = 足元の幅)まで下がる。高さ = 水位 zw + 頂上の高さ × 軸方向の重み。
    頂上の高さ(wall_m の ±30 %)と足元の幅(band の ±25 %)は、軸方向にゆるやかに揺らし、尾根の上だけ、小さなでこぼこ(±4 m)を足す。
    元の高さが尾根より高ければ、そのまま。尾根が水位 + 1 m を超えるセルは、陸(湖・川・切り抜きのフラグを外し、被覆あり)。
    揺らぎは seed で決まる(同じ入力なら、同じ形)。
    """
    na, nt = h.shape
    rng = np.random.default_rng(seed)
    lake = (f & FLAG_LAKE) > 0
    ridge = np.zeros_like(lake)
    foot_max = int(math.ceil(band * 1.25))
    for side in (0, 1):                                            # 0 = 角度の小さい側(北寄り)、1 = 大きい側(スピンワード = 南寄り)
        cols = np.arange(foot_max) if side == 0 else np.arange(nt - 1, nt - 1 - foot_max, -1)
        d = np.arange(foot_max, dtype=np.float64)                  # 縁からのセル数(0 = 一番外側)
        touch = lake[:, cols[:band]].any(axis=1)                   # 軸方向ごと: 湖が縁の帯に触れるか
        if not touch.any():
            continue
        d_ax = ndimage.distance_transform_edt(~touch)              # 湖が触れる範囲からの距離(セル)
        ax_w = 1.0 - _smoothstep((d_ax - margin) / max(taper, 1))  # 範囲の中(margin まで)は 1、そこから taper かけて 0
        crest = wall_m * (1.0 + 0.30 * _smooth_noise(na, 45.0, rng))     # 頂上の高さ(軸方向に揺らす)
        foot = band * (1.0 + 0.25 * _smooth_noise(na, 60.0, rng))        # 足元までの幅(セル)
        t = 1.0 - d[None, :] / np.maximum(foot[:, None], 1.0)            # 縁 = 1、足元 = 0
        prof = _smoothstep(t)
        bumps = ndimage.gaussian_filter(rng.standard_normal((na, foot_max)), 4.0)
        bumps = bumps / (np.abs(bumps).max() + 1e-9) * 4.0               # ±4 m
        target = zw + (crest[:, None] * prof + bumps * prof) * ax_w[:, None]
        sub = h[:, cols]
        fs = f[:, cols]
        covered = (fs & FLAG_COVERED) > 0
        raise_ = covered & (target > sub) & (prof * ax_w[:, None] > 0.0)
        sub = np.where(raise_, target, sub)
        land = raise_ & (target > zw + 1.0)                           # 水位 + 1 m を超えた所は、陸
        fs[land] = (fs[land] & (~(FLAG_LAKE | FLAG_CUT | FLAG_RIVER) & 0xFF)) | FLAG_COVERED
        h[:, cols] = sub
        f[:, cols] = fs
        w = np.zeros_like(lake)
        w[:, cols] = raise_
        ridge |= w
    return ridge


def drop_buildings_on_lake(buildings, flags, axial_len, angle_deg, extra_mask=None):
    """Return the buildings whose cell (and neighbours) are not lake.

    JP: buildings = (棟数, 9) の配列(列 0 = a(軸方向 m、0 = 帯の中心)、列 1 = theta_deg)。湖のセル・extra_mask(壁にしたセル)とその隣りにかかる棟を省く。
    返す: (残した配列, 省いた数)。
    """
    na, nt = flags.shape
    lake = ndimage.binary_dilation((flags & FLAG_LAKE) > 0, structure=EIGHT)
    if extra_mask is not None:
        lake = lake | ndimage.binary_dilation(extra_mask, structure=EIGHT)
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
    h2, f2, info, _ = level_lakes(h, flags, thetas, R, cell, 600.0, 100)
    L = (f2 & FLAG_LAKE) > 0
    expect("湖が 1 つ見つかる", len(info) == 1)
    expect("水位は、中心線(平面)の 100 m", abs(info[0][0] - zw) < 1.0)
    expect("湖のセルの高さが一定(水位)", bool(np.allclose(h2[L], info[0][0])))
    expect("元の湖のセルは、全部湖のまま", bool(L[lake].all()))
    expect("水面が、傾きで低く見える横の斜面へ延長された", int(L[:25, 40:].sum()) > 0)
    expect("下流の谷(本来の高さが水位より低い)には広がらない", not bool(L[30:, :].any()))
    expect("崖(水面より高い所)は触らない: 水位より高い地形の高さは、そのまま", bool(np.allclose(h2[~L], h[~L])))
    h3, f3, info3, _ = level_lakes(h, flags, thetas, R, cell, 20.0, 100)
    expect("延長の上限(20 m = 2 セル)を守る", int(((f3 & FLAG_LAKE) > 0)[:25, 40:].sum()) <= 2 * 25 + 4)
    h4, f4, info4, _ = level_lakes(h, flags, thetas, R, cell, 600.0, 100000)
    expect("小さい湖(min_cells 未満)は、何もしない", len(info4) == 0 and bool(np.array_equal(h4, h)))
    b = np.array([[0.0, 0.0, 0, 5, 5, 8, 0, 0, 0]], np.float64)
    kept, n_drop = drop_buildings_on_lake(np.vstack([b, [[-180.0, 25.0, 0, 5, 5, 8, 0, 1, 0]]]), f2, 400.0, 60.0)
    expect("湖にかかる建物を省く(1 棟)", n_drop >= 1 and len(kept) <= 1)
    # 縁の山: 湖が南の縁(角度の大きい側)まで届く帯。縁に尾根ができ、水が縁まで届かず、尾根は揺らいで(平らな台地でなく)、水位で水面と接する
    na2, nt2 = 120, 60
    th2 = np.radians(-30 + (np.arange(nt2) + 0.5) * 60 / nt2)
    c2 = np.cos(th2)[None, :]
    z2 = np.full((na2, nt2), 130.0)
    z2[:, 30:] = zw                                              # 湖が、角度の大きい側の縁まで届く
    hr2 = R - (R - z2) / c2
    h5 = np.maximum(hr2, 0.0).astype(np.float32)
    fl2 = np.full((na2, nt2), FLAG_COVERED, np.uint8)
    fl2[hr2 <= 0.0] |= FLAG_CUT
    lk2 = np.zeros((na2, nt2), bool)
    lk2[20:80, 30:] = True                                       # 湖は、軸方向 20〜80
    fl2[lk2] |= FLAG_LAKE
    h6, f6, info6, wall6 = level_lakes(h5, fl2, th2, R, cell, 600.0, 100, edge_wall_m=40.0, edge_band=8, edge_margin=6, edge_taper=12, edge_seed=1)
    zw6 = info6[0][0]
    edge = h6[:, nt2 - 1]
    inside = np.arange(26, 74)                                   # 湖が縁に触れる範囲(の中)
    expect("縁(南端)に尾根: 頂上は、水位 + 0.6 × 40 m 以上", bool((edge[inside] >= zw6 + 0.6 * 40.0 - 6.0).all()))
    expect("尾根の頂上の高さは、軸方向に揺らぐ(平らな台地でない。標準偏差 2 m 以上)", float(np.std(edge[inside])) > 2.0)
    expect("尾根は、縁から湖側へ下がる(縁 > 縁から 4 セル > 縁から 8 セル)", bool((h6[50, nt2 - 1] > h6[50, nt2 - 5]) and (h6[50, nt2 - 5] > h6[50, nt2 - 9] - 1.0)))
    expect("縁の外側 3 列に、湖(水面)が残らない(尾根の範囲)", not bool(((f6 & FLAG_LAKE) > 0)[inside][:, nt2 - 3:].any()))
    expect("尾根の足元(縁から 12 セルより内)の湖は、水位のまま", bool(np.allclose(h6[50, nt2 - 14], zw6, atol=0.5)))
    expect("尾根の両端は、前後の裾(6 + 12 セル)の外では、元の高さ", bool(np.allclose(h6[0:2, nt2 - 1], h5[0:2, nt2 - 1])) and bool(np.allclose(h6[98:, nt2 - 1], h5[98:, nt2 - 1])))
    expect("北の縁(湖が届かない側)は、何もしない", bool(np.allclose(h6[:, :12], h5[:, :12])))
    expect("尾根のセルは、水位 + 1 m を超えるなら陸(湖のフラグなし・被覆あり)", bool(((h6[wall6] <= zw6 + 1.0) | (((f6 & FLAG_LAKE) == 0) & ((f6 & FLAG_COVERED) > 0))[wall6]).all()) and bool(wall6.any()))
    h7, f7, info7, wall7 = level_lakes(h5, fl2, th2, R, cell, 600.0, 100, edge_wall_m=40.0, edge_band=8, edge_margin=6, edge_taper=12, edge_seed=1)
    expect("同じ入力・同じ seed なら、同じ形", bool(np.array_equal(h6, h7)))
    print("lake_level の自己検査: %s" % ("OK" if fails == 0 else "NG(%d)" % fails))
    return fails


def main():
    """Command line entry point (see the module docstring for usage)."""
    argv = sys.argv[1:]
    if argv and argv[0] == "--self-test":
        sys.exit(1 if self_test() else 0)
    force = "--force" in argv
    allow_none = "--allow-none" in argv
    argv = [a for a in argv if a not in ("--force", "--allow-none")]
    opts = {"--extend-max": "600", "--min-cells": "5000", "--edge-wall": "40", "--edge-band": "18", "--edge-margin": "30", "--edge-taper": "60", "--edge-seed": "1"}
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
        edge_wall, edge_band, edge_margin, edge_taper = float(opts["--edge-wall"]), int(opts["--edge-band"]), int(opts["--edge-margin"]), int(opts["--edge-taper"])
        edge_seed = int(opts["--edge-seed"])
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
    h2, f2, info, wall = level_lakes(height, flags, thetas, radius, cell_m, extend_max, min_cells, edge_wall, edge_band, edge_margin, edge_taper, edge_seed)
    if not info and allow_none:                                       # 湖が無い帯(渓谷の型で、川だけの所など): 何も補正せず、そのまま出力へ(city.py が使う)
        print("大きい湖(%d セル以上)が無い。補正せず、そのまま写す" % min_cells)
        if bdirs:
            sys.exit("--allow-none と --buildings は同時に使えない")
        tmp = out + ".tmp"
        shutil.rmtree(tmp, ignore_errors=True)
        shutil.copytree(src, tmp)
        meta["lake_level"] = {"lakes": [], "note": "大きい湖が無いので補正しなかった", "min_cells": min_cells, "tool": "tools/plateau/lake_level.py"}
        with open(os.path.join(tmp, "meta.json"), "w", encoding="utf-8") as fh:
            json.dump(meta, fh, ensure_ascii=False, indent=1, allow_nan=False)
            fh.write("\n")
        if os.path.exists(out):
            shutil.rmtree(out)
        os.replace(tmp, out)
        print("保存:", out)
        return
    if not info:
        sys.exit("大きい湖(%d セル以上)が見つからない" % min_cells)
    for zw, n_cells, added in info:
        print("湖: %d セル(%.2f km2)、水位 z = %.1f m(床からの高さ。一定)、延長で追加 %d セル(%.2f km2。上限 %.0f m)"
              % (n_cells, n_cells * cell_m ** 2 / 1e6, zw, added, added * cell_m ** 2 / 1e6, extend_max))
    drop_ends(h2)
    meta["end_drop"] = True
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
        "min_cells": min_cells, "edge_wall_m": edge_wall, "edge_band_cells": edge_band, "edge_margin_cells": edge_margin, "edge_taper_cells": edge_taper, "edge_seed": edge_seed, "wall_cells": int(wall.sum()), "rule": "湖の水面を床からの高さ一定にし、地形が水面より低く見える斜面(本来の高さは水位以上)へ、上限まで延長。"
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
    print("縁の山(尾根): %d セル(頂上 水位 + %.0f m ± 30 %%、足元の幅 %d セル = %.0f m ± 25 %%、前後 %d + %d セル)" % (int(wall.sum()), edge_wall, edge_band, edge_band * cell_m, edge_margin, edge_taper))
    print("保存:", out)
    if bdirs:
        bsrc, bout = bdirs
        b = np.load(os.path.join(bsrc, "buildings.npy"))
        kept, n_drop = drop_buildings_on_lake(b, f2, float(meta["length_m"]), sector_deg, wall)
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
