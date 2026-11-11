"""Where on the ground does each floor texel of a strip look? (for the aerial-photo texture)

JP: 帯(`strip_cut.py` の 1 本、または `strip_pieces.py` の片 3 つ)の床の各点(テクスチャの画素)が、地形のどこ(緯度経度)に当たるかを返す。
`tools/plateau/strip_cut.py` の `cut_strip` を、**テクスチャの升の大きさ**(例 6 m)で、同じ入力(地域格子・帯の meta.json)から計算し直し、
光線が地形に当たる所の格子の座標(東・北)を、緯度経度に直す。高さの表(10 m 升)とは別の細かさで、**位置だけ**を使う。

  戻り値(`texel_geometry`): dict
    flags   (軸方向, 角度) の uint8。`strip_cut.py` と同じビット(1 = 地形がある、2 = 床へ切り抜き、…)。小さな孤島は除去
    lat, lon  同じ形の float64。床の点が当たる地形の位置(度)。地形のない所の値は意味がない(flags で見分ける)
    cell_m, na, nt
  並びは `height.f32` と同じ(軸方向が外側、角度が内側。軸方向 0 = x = −15 km、角度 0 = −30°)。
"""
import json
import math
import os
import sys

import numpy as np
from scipy import ndimage

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "plateau"))
import strip_cut  # noqa: E402
import strip_pieces  # noqa: E402
import strip_segments  # noqa: E402

FLAG_COVERED = strip_cut.FLAG_COVERED


def _load_region(region_dir):
    with open(os.path.join(region_dir, "meta.json"), encoding="utf-8") as f:
        gmeta = json.load(f)
    h = np.load(os.path.join(region_dir, "height.npy"))
    mk = np.load(os.path.join(region_dir, "mask.npy"))
    return gmeta, h, mk


def texel_geometry(strip_dir, region_dir, cell_tex):
    """Return the ground position (lat, lon) and flags of every floor texel at the given cell size.

    JP: 帯と地域格子から、升の大きさ cell_tex(m)の床の点ごとに、当たる地形の緯度経度と flags を返す。
    """
    with open(os.path.join(strip_dir, "meta.json"), encoding="utf-8") as f:
        smeta = json.load(f)
    gmeta, h, mk = _load_region(region_dir)
    cell = gmeta["cell_m"]
    zero, k_shift = smeta["zero_elevation_m"], smeta["k_m"]
    zero_fill = zero if np.isfinite(zero) else 0.0
    nt = int(round(math.pi * strip_cut.R / 3 / cell_tex))
    if "segments" in smeta:                                   # 区間つきの帯(strip_segments.py)
        cover = ndimage.binary_fill_holes(mk)
        hh = np.where(np.isfinite(h), h, zero_fill)
        hrel = _fill_outside(hh, cover) - zero
        frames = [{"lx": g["center_grid_m"][0], "ly": g["center_grid_m"][1], "bearing": g["bearing_deg"],
                   "length_m": g["length_m"], "a_start_m": g["a_start_m"]} for g in smeta["segments"]]
        _, flags, X, Y = strip_segments.build(hrel.astype(np.float32), cover, frames, cell, k_shift, cell_tex, nt, return_hits=True,
                                              terrain_mapping=smeta.get("terrain_mapping", "plane"))
    elif "pieces" in smeta:                                     # 片 3 つ(倉敷・豊橋)
        cover = ndimage.binary_fill_holes(mk)
        hh = np.where(np.isfinite(h), h, zero_fill)
        na_piece = int(round(strip_pieces.PIECE_LENGTH / cell_tex))
        hrel = _fill_outside(hh, cover) - zero
        _, flags, X, Y = strip_pieces.build(hrel.astype(np.float32), cover, smeta["pieces"], cell, k_shift, na_piece, nt, return_hits=True,
                                                  terrain_mapping=smeta.get("terrain_mapping", "plane"),
                                                  piece_width=smeta.get("piece_width_m", strip_pieces.PIECE_WIDTH))   # 古い帯は 3 km のまま
    else:                                                     # 1 本の帯(奥多摩)
        if os.path.exists(os.path.join(region_dir, "water_class.npy")):
            wc = np.load(os.path.join(region_dir, "water_class.npy"))
            ws = np.load(os.path.join(region_dir, "water_surface_m.npy"))
        else:                                              # 水部モデルが無い地域(`strip_cut.py --plan` の帯): 水なし
            wc = np.zeros(h.shape, np.uint8)
            ws = np.full(h.shape, np.nan, np.float32)
        lx, ly = smeta["strip_center_grid_m"]
        cover = ndimage.binary_fill_holes(mk | (wc == 2))
        hh = h.copy()
        hh[wc > 0] = ws[wc > 0]
        hh = np.where(np.isfinite(hh), hh, zero_fill)
        hrel = _fill_outside(hh, cover) - zero
        na = int(round(strip_cut.LENGTH / cell_tex))
        _, flags, X, Y = strip_cut.cut_strip(hrel.astype(np.float32), cover, wc, lx, ly, smeta["bearing_deg"], cell, na, nt, k_shift=k_shift, return_hits=True,
                                                terrain_mapping=smeta.get("terrain_mapping", "plane"))
    na_all = flags.shape[0]
    min_cells = max(int(strip_cut.MIN_ISLAND_CELLS * (10.0 / cell_tex) ** 2), 1)       # 孤島の大きさ(面積)は、升の大きさによらず同じにする
    _, flags, _ = strip_cut.drop_small_islands(np.zeros(flags.shape, np.float32), flags, min_cells)
    lat = gmeta["origin_lat_deg"] + Y / gmeta["m_per_deg_lat"]
    lon = gmeta["origin_lon_deg"] + X / gmeta["m_per_deg_lon"]
    return {"flags": flags, "lat": lat, "lon": lon, "cell_m": cell_tex, "na": na_all, "nt": nt, "strip_meta": smeta, "region_meta": gmeta}


def _fill_outside(hh, cover):
    """Fill the cells outside the coverage with the nearest covered value (JP: 被覆の外は、最も近い被覆の値で埋める)."""
    if not cover.all() and cover.any():
        nearest = ndimage.distance_transform_edt(~cover, return_distances=False, return_indices=True)
        return hh[nearest[0], nearest[1]]
    return hh
