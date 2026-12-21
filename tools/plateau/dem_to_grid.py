"""Rasterize one PLATEAU relief (dem) GML into a regular height grid.

JP: PLATEAU の CityGML 配布 ZIP の中の地形ファイル(udx/dem/*.gml)を 1 つ、ZIP 全体を取らずに読み、
三角網(TIN)を、規則的な格子(高さの表)に変換する。ゲームの地形データを作る入口(段階 D)。

  升 (行 r, 列 c) の範囲 = x ∈ [c·cell, (c+1)·cell)、y ∈ [r·cell, (r+1)·cell)(x = 東、y = 北。原点 = 区画の南西の角)。
  行 0 が最も南、列 0 が最も西。値 = その升に**重心が入った**三角形の標高の、水平に投影した面積による重みつき平均。
  座標は、区画の中央の緯度で緯度経度を m に直した平面(GRS80 の近似式。区画が数 km なので十分)。

  三角形が 1 つも入らない升(穴)は、次の 2 つに分けて埋める(`mask.npy` は実測の升か、`water.npy` は湖か):
  - **湖**: 穴が大きく(`lake_min_m2` 以上)、**岸(穴に接する実測の升)の高さが平ら**(四分位範囲 6 m 以下、5〜95% の幅 15 m 以下、岸の升が 20 以上)なら、
    水面とみなし、岸の高さの中央値で平らに埋める。PLATEAU の地形(TIN)は水面を含まず、湖は三角形の無い穴になる
    (奥多摩湖で確認、2026-11-03。湖底の地形は元データに無い)。**区画の縁をまたぐ湖も、岸が平らなら湖にする**(奥多摩湖は縁をまたぐ)。
  - それ以外(町の境界の外・川筋・小さな穴): 最も近い実測の升の値(近傍の複製)。岸の高さが大きく散らばる穴(尾根沿いの境界の外)は、ここに入る。
  - 限界: 平地の境界の外(岸が平ら)は、湖と誤判定する。判定の根拠(岸の高さの散らばり)は `meta.json` の `lakes` と `holes_not_lake` に残す。

使い方(まず `remote_zip.py` で dem のファイル名を調べる):
    python3 -I tools/plateau/dem_to_grid.py <CityGML ZIP の URL> udx/dem/<名前>.gml <出力フォルダ> [升の大きさ m(既定 10)] [--force]
    python3 -I tools/plateau/dem_to_grid.py --self-test

出力フォルダに作るもの:
    height.npy   float32 の (行, 列) 配列(標高 m)
    mask.npy     bool の (行, 列) 配列(True = 三角形が入った実測の升)
    water.npy    bool の (行, 列) 配列(True = 湖として、平らに埋めた升)
    meta.json    出典・加工の記録(座標・升の意味・埋め方・元の ZIP・三角形の数・取得日時・ツールの版・ライセンスの状況)
    preview.png  標高の色と陰影の確認用の画像(1 升 = 1 画素。北が上。湖は青)

**出力先は、git の作業ツリーの中であってはならない**(出力先とその祖先に `.git` があると止まる)。2026-11-03 に、
PLATEAU の再配布の条件の問い合わせ(`INQUIRY-LICENSE.md` の B)の回答が来るまで、PLATEAU 由来のデータをコミット・push しない
方針にしたため。既定の置き場所は `~/work/daily-flight-on-space-colony-data/plateau/<名前>/`(リポジトリの隣)。

要るもの: numpy、scipy、Pillow。規模と実測は `SPEC.md` の「D1 取り込みツールの試作」参照。
"""
import datetime
import json
import math
import os
import shutil
import subprocess
import sys

import numpy as np
from PIL import Image
from scipy import ndimage

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from dem_stats import read_triangles  # noqa: E402
from remote_zip import open_zip  # noqa: E402

REPO_ROOT = os.path.realpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
LAKE_MIN_M2 = 50000.0           # 穴が、これ以上の面積で、岸が平らなら湖とみなす(50,000 m2 = 約 224 m 角)
LAKE_RING_MIN_CELLS = 20        # 岸の升が、これより少ない穴は、散らばりを判定できないので湖にしない
LAKE_RING_IQR_M = 6.0           # 岸の高さの四分位範囲(75% − 25%)の上限。奥多摩湖は 3.2 m、尾根沿いの境界の外は 58 m
LAKE_RING_SPREAD_M = 15.0       # 岸の高さの 5〜95% の幅の上限。奥多摩湖は 7.8 m、尾根沿いの境界の外は 179 m
CELL_RANGE_M = (0.5, 1000.0)    # 升の大きさの許容範囲
MAX_CELLS = 100_000_000         # 格子の升の数の上限(壊れた座標で、巨大なメモリを確保しないため)
LICENSE_NOTE = (
    "出典: 国土交通省 PLATEAU ウェブサイト(3D都市モデル。権利は各地方公共団体に帰属。PLATEAU Site Policy / PDL1.0)。"
    "本データは、その地形モデル(LOD1、TIN)を格子に変換して作成した。"
    "ゲームへの組み込み・再配布は、測量法上の扱い(公共測量成果)を問い合わせ中(INQUIRY-LICENSE.md の B、2026-11-03 送信)。"
    "回答が来るまで、コミット・push せず、自宅の PC と Android の外へ出さない。"
)


def meters_per_degree(lat_deg):
    """Return (m per degree of latitude, m per degree of longitude) at a latitude.

    JP: GRS80 楕円体の、緯度 lat_deg での 1 度あたりの長さ(m)。標準の級数近似(誤差は mm 級)。
    """
    p = math.radians(lat_deg)
    lat = 111132.92 - 559.82 * math.cos(2 * p) + 1.175 * math.cos(4 * p) - 0.0023 * math.cos(6 * p)
    lon = 111412.84 * math.cos(p) - 93.5 * math.cos(3 * p) + 0.118 * math.cos(5 * p)
    return lat, lon


def check_outside_git(out_dir):
    """Refuse an output directory that is inside any git working tree.

    JP: PLATEAU 由来のデータをコミット・push しない方針の、ツール側の防止策。出力先とその祖先に `.git` が
    あれば止まる(このリポジトリだけでなく、ほかの repo も。実パスで判定するので、シンボリックリンクと `..` は解決される)。
    """
    real = os.path.realpath(out_dir)
    if real == REPO_ROOT or real.startswith(REPO_ROOT + os.sep):
        sys.exit("出力先がこのリポジトリの中: %s" % real)
    d = real
    while True:
        if os.path.exists(os.path.join(d, ".git")):
            sys.exit("出力先が git の作業ツリーの中(%s に .git がある): %s\n"
                     "PLATEAU 由来のデータは、問い合わせ B の回答が来るまで、コミット・push しない"
                     "(INQUIRY-LICENSE.md §6.5)。git 管理外の場所を指定すること。" % (d, real))
        parent = os.path.dirname(d)
        if parent == d:
            return
        d = parent


def _fill_holes(height, mask, cell, lake_min_m2):
    """Fill cells without triangles; return (height, water, lakes, others).

    JP: 穴を、湖(大きく、岸が平ら)と、それ以外に分けて埋める(モジュールの説明参照)。
    lakes は湖の記録、others は湖にしなかった穴(大きいものだけ)の記録(判定の根拠を残す)。
    """
    water = np.zeros_like(mask)
    lakes = []
    others = []
    if mask.all():
        return height, water, lakes, others
    near = ndimage.distance_transform_edt(~mask, return_distances=False, return_indices=True)
    filled = height[near[0], near[1]]                  # まず全部を、最も近い実測の升で埋める
    labels, n = ndimage.label(~mask)                   # 上下左右でつながる穴(4 近傍)
    sizes = np.bincount(labels.ravel(), minlength=n + 1)
    objs = ndimage.find_objects(labels)
    rows, cols = mask.shape
    border = np.zeros_like(mask)
    border[0, :] = border[-1, :] = border[:, 0] = border[:, -1] = True
    touching = set(np.unique(labels[border & ~mask]).tolist())
    for i in range(1, n + 1):
        area = float(sizes[i]) * cell * cell
        if area < lake_min_m2:
            continue                                   # 小さな穴(川筋など)は、近傍の複製のまま
        sl = objs[i - 1]                               # 外接する箱(1 升広げる)の中だけで処理する
        r0, r1 = max(sl[0].start - 1, 0), min(sl[0].stop + 1, rows)
        c0, c1 = max(sl[1].start - 1, 0), min(sl[1].stop + 1, cols)
        comp = labels[r0:r1, c0:c1] == i
        ring = ndimage.binary_dilation(comp) & mask[r0:r1, c0:c1]       # 穴に接する実測の升(岸)
        info = {"cells": int(sizes[i]), "area_m2": area, "touches_sheet_edge": i in touching, "ring_cells": int(ring.sum())}
        if ring.sum() < LAKE_RING_MIN_CELLS:
            others.append(info)
            continue
        rh = height[r0:r1, c0:c1][ring]
        q5, q25, q50, q75, q95 = (float(np.percentile(rh, q)) for q in (5, 25, 50, 75, 95))
        info.update({"ring_iqr_m": q75 - q25, "ring_spread_5_95_m": q95 - q5, "level_m": q50})
        if (q75 - q25) <= LAKE_RING_IQR_M and (q95 - q5) <= LAKE_RING_SPREAD_M:
            filled[r0:r1, c0:c1][comp] = q50           # 岸の高さの中央値で平らに
            water[r0:r1, c0:c1] |= comp
            lakes.append(info)
        else:
            others.append(info)
    return filled, water, lakes, others


def rasterize(tris, cell, lake_min_m2=LAKE_MIN_M2):
    """Return (height, mask, water, meta) from (N, 3, 3) lat/lon/height triangles.

    JP: 三角形の重心を、面積で重みづけして升に集め、穴を埋める。入力の検証もここで行う(壊れた座標など)。
    """
    if not (CELL_RANGE_M[0] <= cell <= CELL_RANGE_M[1]):       # NaN も、ここで落ちる
        raise ValueError("升の大きさ %r は範囲 %s m の外" % (cell, CELL_RANGE_M))
    if len(tris) == 0:
        raise ValueError("三角形が 0 個")
    if not np.isfinite(tris).all():
        raise ValueError("緯度経度・標高に、NaN か無限大が含まれる")
    lat0 = float(tris[:, :, 0].mean())
    m_lat, m_lon = meters_per_degree(lat0)
    lon_min = float(tris[:, :, 1].min())
    lat_min = float(tris[:, :, 0].min())
    x = (tris[:, :, 1] - lon_min) * m_lon
    y = (tris[:, :, 0] - lat_min) * m_lat
    h = tris[:, :, 2]
    # 升の数は、頂点でなく**重心**の範囲から決める(重心は、端の三角形でも頂点の範囲の端まで届かないので、
    # 頂点の範囲で決めると、最北の行・最東の列が空になる)。頂点の範囲を超える三角形は、端の升に入れる
    area_cx = x.mean(1)
    area_cy = y.mean(1)
    cols = int(math.floor(area_cx.max() / cell)) + 1
    rows = int(math.floor(area_cy.max() / cell)) + 1
    if rows * cols > MAX_CELLS:
        raise ValueError("格子が大きすぎる: %d x %d 升(上限 %d)。座標が壊れているか、升が小さすぎる" % (rows, cols, MAX_CELLS))
    # 水平に投影した面積(外積の z 成分の半分)
    area = 0.5 * np.abs((x[:, 1] - x[:, 0]) * (y[:, 2] - y[:, 0]) - (x[:, 2] - x[:, 0]) * (y[:, 1] - y[:, 0]))
    cx, cy, ch = area_cx, area_cy, h.mean(1)
    ix = np.minimum((cx / cell).astype(np.int64), cols - 1)
    iy = np.minimum((cy / cell).astype(np.int64), rows - 1)
    idx = iy * cols + ix
    wsum = np.bincount(idx, weights=area, minlength=rows * cols)
    if not (wsum > 0).any():
        raise ValueError("面積が正の三角形が 1 つも無い(すべて退化している)")
    hsum = np.bincount(idx, weights=area * ch, minlength=rows * cols)
    mask = (wsum > 0).reshape(rows, cols)
    height = np.zeros(rows * cols)
    np.divide(hsum, wsum, out=height, where=wsum > 0)
    height = height.reshape(rows, cols)
    height, water, lakes, others = _fill_holes(height, mask, cell, lake_min_m2)
    meta = {
        "origin_lat_deg": lat_min,
        "origin_lon_deg": lon_min,
        "center_lat_deg": lat0,
        "cell_m": cell,
        "rows": rows,
        "cols": cols,
        "m_per_deg_lat": m_lat,
        "m_per_deg_lon": m_lon,
        "extent_m": [float(x.max()), float(y.max())],            # 頂点の範囲。格子(rows x cols x cell)は、重心の範囲で、これより最大で三角形 1 つぶん小さい
        "triangles": int(len(tris)),
        "mask_true_fraction": float(mask.mean()),
        "water_cells": int(water.sum()),
        "lakes": lakes,
        "holes_not_lake": others,
        "lake_min_m2": lake_min_m2,
        "h_min": float(height.min()),
        "h_max": float(height.max()),
        "axes": "行 0 = 最も南、列 0 = 最も西。x = 東、y = 北。標高は m(元データの標高値のまま)。換算は GRS80 の近似式",
        "cell_semantics": "升 (r, c) = x in [c*cell, (c+1)*cell)、y in [r*cell, (r+1)*cell)。原点 = 区画の南西の角。"
                          "値は、重心がその升に入った三角形の、水平に投影した面積による重みつき平均",
        "fill": "mask=False の升: 湖(lake_min_m2 以上で、岸の高さが平ら)は、岸の高さの中央値で平らに埋めた(water=True)。"
                "それ以外の穴は、最も近い実測の升の値。湖底の地形は元データに無い。判定の根拠は lakes / holes_not_lake",
    }
    return height.astype(np.float32), mask, water, meta


def preview_image(height, water, cell):
    """Return an RGB PIL image: hypsometric colour blended with a hillshade (north at the top).

    JP: 確認用の画像。標高の色(低い=緑、高い=茶〜白)に、北西からの光の陰影を重ねる。湖は青。
    """
    h = height[::-1]                      # 画像は北が上
    gy, gx = np.gradient(h, cell)         # gy は画像の下向き(南向き)の勾配
    # 法線 (−∂h/∂x, +∂h/∂北, 1)。画像の下 = 南なので、北向きの勾配は −gy
    nx, ny, nz = -gx, -gy, np.ones_like(gx)
    nl = np.sqrt(nx * nx + ny * ny + nz * nz)
    lx, ly, lz = -0.5, 0.5, 0.7071        # 北西(左上)から斜め 45° の光(正規化済み)
    shade = np.clip((nx * lx + ny * ly + nz * lz) / nl, 0.0, 1.0)
    t = np.clip((h - h.min()) / max(h.max() - h.min(), 1.0), 0.0, 1.0)
    stops = np.array([[0.0, 60, 130, 70], [0.35, 150, 160, 80], [0.7, 130, 100, 70], [1.0, 245, 245, 245]])
    rgb = np.stack([np.interp(t, stops[:, 0], stops[:, k]) for k in (1, 2, 3)], axis=-1)
    rgb *= (0.35 + 0.65 * shade)[..., None]
    w = water[::-1]
    rgb[w] = np.array([60, 110, 190])
    return Image.fromarray(np.clip(rgb, 0, 255).astype(np.uint8))


def _tool_version():
    """Return the short git hash of this tool's repository, or "unknown".

    JP: 出力の記録に残す、ツールの版(コミット)。取れなければ unknown。
    """
    try:
        r = subprocess.run(["git", "-C", REPO_ROOT, "rev-parse", "--short", "HEAD"],
                           capture_output=True, text=True, timeout=5)
        return r.stdout.strip() or "unknown"
    except (OSError, subprocess.TimeoutExpired):
        return "unknown"


def write_output(out_dir, height, mask, water, meta, cell, force):
    """Write the output files atomically into out_dir.

    JP: 一時フォルダへ全部書いてから、フォルダごと入れ替える(途中で落ちても、新旧のファイルが混ざらない)。
    既存の出力フォルダは、force が無ければ上書きしない。
    """
    out_dir = os.path.abspath(out_dir)
    if os.path.exists(out_dir) and os.listdir(out_dir):
        if not force:
            sys.exit("出力先が空でない: %s (上書きするなら --force)" % out_dir)
        if not {"meta.json", "height.npy"} <= set(os.listdir(out_dir)):
            sys.exit("出力先が、このツールの出力に見えない(meta.json と height.npy が無い)ので、--force でも消さない: %s" % out_dir)
    tmp = out_dir + ".tmp"
    shutil.rmtree(tmp, ignore_errors=True)
    os.makedirs(tmp)
    np.save(os.path.join(tmp, "height.npy"), height)
    np.save(os.path.join(tmp, "mask.npy"), mask)
    np.save(os.path.join(tmp, "water.npy"), water)
    preview_image(height, water, cell).save(os.path.join(tmp, "preview.png"))
    with open(os.path.join(tmp, "meta.json"), "w", encoding="utf-8") as f:
        json.dump(meta, f, ensure_ascii=False, indent=1)
        f.write("\n")
    if os.path.exists(out_dir):
        shutil.rmtree(out_dir)
    os.replace(tmp, out_dir)


def self_test():
    """Check rasterize() and check_outside_git() on small synthetic data.

    JP: 合成データで、格子化(向き・面積の重み・端の升・穴の埋め方・異常系)と、出力先の防止策を確かめる。
    """
    failed = 0

    def expect(label, ok):
        nonlocal failed
        print("  %s %s" % ("OK" if ok else "NG", label))
        failed += 0 if ok else 1

    def quad(lat0, lon0, lat1, lon1, hf):
        """Two triangles covering a lat/lon rectangle; hf(lat, lon) gives the height."""
        p = [(lat0, lon0), (lat0, lon1), (lat1, lon1), (lat1, lon0)]
        t = [[p[0], p[1], p[2]], [p[0], p[2], p[3]]]
        return [[[a, b, hf(a, b)] for a, b in tri] for tri in t]

    m_lat, m_lon = meters_per_degree(35.0)
    # 合成データの三角形は、実データ(辺 5〜6 m)と同じくらい細かくする(重心だけの集計なので、升より大きいと升が空になる)。
    # 1. 北へ高くなる傾斜面(0.01 度四方の正方形を 100 x 100 に細分した三角網)。行 0 が南で、値が北へ増える
    n = 100
    d = 0.0001
    tris = []
    for i in range(n):
        for j in range(n):
            tris += quad(35 + i * d, 139 + j * d, 35 + (i + 1) * d, 139 + (j + 1) * d,
                         lambda la, lo: 100.0 * (la - 35.0) / 0.01 + 1.0 * (lo - 139.0) / 0.01)
    tris = np.array(tris)
    height, mask, water, meta = rasterize(tris, 50.0)
    expect("格子の升の数が、頂点の範囲(extent / cell)の近くになる(重心の範囲なので、最大で 1 升少ない)",
           abs(meta["rows"] - (0.01 * m_lat / 50.0 + 1)) <= 1.5 and abs(meta["cols"] - (0.01 * m_lon / 50.0 + 1)) <= 1.5)
    expect("傾斜面の値が正しい(南端 ≒ 100·(25 m/1110 m)、北端 ≒ 100 m 弱)", 0.5 < height[0, 5] < 5.0 and 90.0 < height[-1, 5] <= 100.0)
    expect("傾斜面は、すべて実測の升", bool(mask.all()))
    expect("北へ行(インデックスが増える向き)ほど高い(行 0 = 南)", height[-2, 5] > height[1, 5] + 50.0)
    expect("東へ列が増えるほど高い(列 0 = 西)", height[5, -2] > height[5, 1])
    expect("最北の行・最東の列にも実測の升がある(端の空き無し)", bool(mask[-1, :].any() and mask[:, -1].any()))
    expect("穴が無いので、湖は無い", int(water.sum()) == 0)
    # 2. 湖: 中央の四角を除いた三角網 → 囲まれた大きな穴 = 湖。岸の高さ 100 m の中央値で平ら
    tris = []
    for i in range(n):
        for j in range(n):
            if 30 <= i < 70 and 30 <= j < 70:
                continue
            tris += quad(35 + i * d, 139 + j * d, 35 + (i + 1) * d, 139 + (j + 1) * d, lambda la, lo: 100.0)
    height, mask, water, meta = rasterize(np.array(tris), 20.0, lake_min_m2=1000.0)
    expect("囲まれた大きな穴が湖になる(穴は約 440 x 360 m)", int(water.sum()) > 300 and len(meta["lakes"]) == 1)
    expect("湖の面積が、穴の面積(約 16 万 m2)に近い", 120000.0 < meta["lakes"][0]["area_m2"] < 200000.0)
    expect("湖の高さが岸の高さ(100 m)で平ら", bool(np.allclose(height[water], 100.0)))
    expect("湖の升は mask=False", not bool(mask[water].any()))
    # 3. 区画の縁をまたぐ穴: 岸が平らなら湖(奥多摩湖と同じ)。岸が傾斜して散らばるなら湖にしない(町の境界の外)
    tris2 = []
    for i in range(n):
        for j in range(n):
            if i >= 60 and j >= 60:
                continue
            tris2 += quad(35 + i * d, 139 + j * d, 35 + (i + 1) * d, 139 + (j + 1) * d, lambda la, lo: 100.0)
    height, mask, water, meta = rasterize(np.array(tris2), 20.0, lake_min_m2=1000.0)
    expect("縁をまたぐ穴でも、岸が平らなら湖になる", int(water.sum()) > 0 and meta["lakes"][0]["touches_sheet_edge"])
    tris3 = []
    for i in range(n):
        for j in range(n):
            if i >= 60 and j >= 60:
                continue
            tris3 += quad(35 + i * d, 139 + j * d, 35 + (i + 1) * d, 139 + (j + 1) * d,
                          lambda la, lo: 500.0 * (la - 35.0) / 0.01 + 500.0 * (lo - 139.0) / 0.01)
    height, mask, water, meta = rasterize(np.array(tris3), 20.0, lake_min_m2=1000.0)
    expect("縁をまたぐ穴で、岸が傾斜して散らばるなら、湖にしない", int(water.sum()) == 0 and len(meta["holes_not_lake"]) == 1
           and not bool(mask.all()))
    # 4. 異常系
    for label, bad, cell in [("三角形が 0 個", np.empty((0, 3, 3)), 10.0),
                              ("升の大きさが 0", np.array(tris2[:2]), 0.0),
                              ("升の大きさが負", np.array(tris2[:2]), -5.0),
                              ("升の大きさが NaN", np.array(tris2[:2]), float("nan")),
                              ("NaN の座標", np.array([[[35, 139, 1], [35, float("nan"), 1], [35.1, 139, 1]]], dtype=float), 10.0),
                              ("退化した三角形だけ", np.array([[[35, 139, 1], [35, 139, 1], [35, 139, 1]]], dtype=float), 10.0),
                              ("座標が壊れている(巨大な格子)", np.array([[[0, 0, 1], [80, 170, 1], [0, 170, 1]]], dtype=float), 1.0)]:
        try:
            rasterize(bad, cell)
            expect("異常系: %s は例外になる" % label, False)
        except ValueError:
            expect("異常系: %s は例外になる" % label, True)
    # 5. 出力先の防止策
    for label, path, should_stop in [("このリポジトリの中", os.path.join(REPO_ROOT, "data", "x"), True),
                                      ("リポジトリの中(.. を含む)", os.path.join(REPO_ROOT, "tools", "..", "x"), True),
                                      ("リポジトリの外(隣の data フォルダ)", os.path.expanduser("~/work/daily-flight-on-space-colony-data/x"), False)]:
        try:
            check_outside_git(path)
            expect("出力先: %s %s" % (label, "を拒否" if should_stop else "は許可"), not should_stop)
        except SystemExit:
            expect("出力先: %s %s" % (label, "を拒否" if should_stop else "は許可"), should_stop)
    import tempfile
    with tempfile.TemporaryDirectory() as td:
        other = os.path.join(td, "otherrepo")
        os.makedirs(os.path.join(other, ".git"))
        try:
            check_outside_git(os.path.join(other, "sub", "out"))
            expect("出力先: ほかの git 作業ツリーの中も拒否", False)
        except SystemExit:
            expect("出力先: ほかの git 作業ツリーの中も拒否", True)
        try:
            os.symlink(REPO_ROOT, os.path.join(td, "link"))  # win-ok: 失敗したら飛ばす
        except (OSError, NotImplementedError):               # Windows は、権限が無いと作れない。この項目だけ飛ばす
            print("  (シンボリックリンクを作れないので、リンク経由の検査は飛ばす)")
        else:
            try:
                check_outside_git(os.path.join(td, "link", "x"))
                expect("出力先: リポジトリへのシンボリックリンク経由も拒否", False)
            except SystemExit:
                expect("出力先: リポジトリへのシンボリックリンク経由も拒否", True)
        try:
            check_outside_git(os.path.join(td, "plain", "out"))
            expect("出力先: .git の無い一時フォルダは許可", True)
        except SystemExit:
            expect("出力先: .git の無い一時フォルダは許可", False)
    print("dem_to_grid 自己検査: %s" % ("OK" if failed == 0 else "NG %d 件" % failed))
    return failed


def main():
    """Command line entry point (see the module docstring for usage)."""
    args = [a for a in sys.argv[1:] if a != "--force"]
    force = "--force" in sys.argv[1:]
    if args and args[0] == "--self-test":
        sys.exit(1 if self_test() else 0)
    if len(args) < 3:
        sys.exit(__doc__)
    url, name, out_dir = args[0], args[1], os.path.expanduser(args[2])
    try:
        cell = float(args[3]) if len(args) > 3 else 10.0
    except ValueError:
        sys.exit("升の大きさが数値でない: %r" % args[3])
    if not (CELL_RANGE_M[0] <= cell <= CELL_RANGE_M[1]):
        sys.exit("升の大きさ %r は範囲 %s m の外" % (cell, CELL_RANGE_M))
    check_outside_git(out_dir)                      # ダウンロードの前に確かめる
    tris, skipped = read_triangles(open_zip(url), name)
    if len(tris) == 0:
        sys.exit("三角形が 1 つも読めなかった (値が 12 個でない posList: %d)" % skipped)
    try:
        height, mask, water, meta = rasterize(tris, cell)
    except ValueError as e:
        sys.exit("格子化できない: %s" % e)
    meta.update({
        "source_zip": url,
        "source_file": name,
        "skipped_poslists": skipped,
        "retrieved": datetime.datetime.now().astimezone().isoformat(timespec="seconds"),
        "tool": "tools/plateau/dem_to_grid.py (git %s)" % _tool_version(),
        "license_note": LICENSE_NOTE,
    })
    write_output(out_dir, height, mask, water, meta, cell, force)
    keys = ("rows", "cols", "cell_m", "extent_m", "triangles", "mask_true_fraction", "water_cells", "h_min", "h_max")
    print(json.dumps({k: meta[k] for k in keys}, ensure_ascii=False, indent=1))
    print("湖:", json.dumps(meta["lakes"], ensure_ascii=False))
    print("保存:", os.path.abspath(out_dir))


if __name__ == "__main__":
    main()
