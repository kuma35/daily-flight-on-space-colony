"""Flatten the terrain under chosen buildings to the building's true base height (a "pad").

JP: ユーザーが指定した建物のフットプリント(向きつきの長方形+余白)の地形を、**建物の本来の底の高さ**に揃える(建物に地形を合わせる)。
後ろが石垣・斜面の建物(倉敷の誓願寺など)用。建物の後ろの地形は、そこだけ急な(垂直に近い)斜面になる(ユーザーが許容。2026-11-10)。
帯(`strip_pieces.py` の出力)の高さの表(height.npy / height.f32)と flags を書き換えた**新しい帯のフォルダ**を作る(元は変えない)。
作ったあとは、その帯で `bldg_to_strip.py` → `lod2_to_strip.py` をやり直す(建物の床の高さが、整形後の高さになる)。

設定ファイル `tools/plateau/plans/<地形名>_lod2_adjust.json`(リポジトリで管理。2026-11-12 に plateau/ の下から移した):
    {"<建物の gml:id>": {"name": "誓願寺", "terrain_pad": {"margin_m": 4.0}},
     "<建物の gml:id>": {"name": "国芳館", "sink_m": 3.3}}
  terrain_pad: 地形を整形する(margin_m = フットプリントの外へ広げる余白。既定 4 m。セルの半対角 約 7 m は、別に足す)。この建物の底の高さは、GML の lod1Solid の最小の高さ
    (高度 0 = 帯の高度 0 を引き、k を足す)。
  sink_m: LOD2 の底を床から下げる量(m。`lod2_to_strip.py --adjust` が lod2.json に書く)。建物の本来の底に合わせるなど、個別の調整用。

使い方:
    python3 -I tools/plateau/terrain_pads.py <帯> <建物の表(bldg_to_strip の出力)> <建物 GML のフォルダ> <adjust.json> <出力の帯> [--force]
注意: 見える地面は 30 m おき(`terrain_step` 3)のメッシュなので、フットプリント(10〜40 m)の整形は、見た目では粗く出る(衝突は、10 m の表なので正確)。
"""
import glob
import json
import math
import os
import shutil
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bldg_to_strip as B  # noqa: E402
from dem_to_grid import check_outside_git  # noqa: E402
from strip_cut import FLAG_COVERED, FLAG_CUT, FLAG_LAKE, FLAG_RIVER, LENGTH, R, SECTOR_DEG, drop_ends  # noqa: E402


def main():
    """Command line entry point."""
    argv = sys.argv[1:]
    force = "--force" in argv
    argv = [a for a in argv if a != "--force"]
    if len(argv) != 5:
        sys.exit(__doc__)
    strip_dir, bs_dir, gml_dir, adjust_path, out_dir = [os.path.expanduser(a).rstrip("/") for a in argv]
    check_outside_git(out_dir)
    if os.path.abspath(out_dir) == os.path.abspath(strip_dir):
        sys.exit("出力先が、元の帯と同じ。元は変えない(別のフォルダを指定する): %s" % out_dir)
    if os.path.exists(out_dir) and os.listdir(out_dir) and not force:
        sys.exit("出力先が空でない: %s (上書きするなら --force)" % out_dir)
    adjust = json.load(open(adjust_path, encoding="utf-8"))
    pads = {gid: a for gid, a in adjust.items() if isinstance(a, dict) and "terrain_pad" in a}
    if not pads:
        sys.exit("adjust.json に terrain_pad が無い")
    meta = json.load(open(os.path.join(strip_dir, "meta.json"), encoding="utf-8"))
    zero, k = meta["zero_elevation_m"], meta["k_m"]
    table = np.load(os.path.join(bs_dir, "buildings.npy"))
    row_of = {int(r[7]): i for i, r in enumerate(table)}
    height = np.load(os.path.join(strip_dir, "height.npy")).copy()
    flags = np.load(os.path.join(strip_dir, "flags.npy")).copy()
    na, nt = height.shape
    a_c = -LENGTH / 2 + (np.arange(na) + 0.5) * LENGTH / na
    th = np.radians(-SECTOR_DEG / 2 + (np.arange(nt) + 0.5) * SECTOR_DEG / nt)
    xr_c = R * th                                          # 円筒の写像: 横の位置 = 弧の長さ
    if meta.get("terrain_mapping", "plane") != "cylinder":
        sys.exit("この帯は円筒(cylinder)ではない。整形は、円筒の帯だけ対応")
    # 建物(通し番号・本来の底)を GML から探す
    found = {}
    idx = 0
    for path in sorted(glob.glob(os.path.join(gml_dir, "*_bldg_*.gml"))):
        text = open(path, encoding="utf-8").read()
        ids = [(B.GML_ID.search(m.group(0)) or [None, ""])[1] for m in B.BUILDING.finditer(text)]
        for (fp, h, base), gid in zip(B.parse_buildings(text), ids):
            if gid in pads:
                found[gid] = (idx, base)
            idx += 1
    done = []
    for gid, a in pads.items():
        if gid not in found:
            sys.exit("建物が GML に無い: %s" % gid)
        gi, base = found[gid]
        if gi not in row_of:
            sys.exit("建物が、建物の表に無い(--force-include で表に入れてから): %s %s" % (a.get("name", ""), gid))
        r = table[row_of[gi]]
        ac, thc, w, d, yaw = float(r[0]), float(r[1]), float(r[3]), float(r[4]), math.radians(float(r[6]))
        xc = R * math.radians(thc)
        margin = float(a["terrain_pad"].get("margin_m", 4.0))
        pad_h = float(base - zero + k)
        dx = a_c[:, None] - ac                              # 軸方向
        dy = xr_c[None, :] - xc                             # 横(スピンワードが正)
        u = dx * math.cos(yaw) + dy * math.sin(yaw)         # 幅の辺の向き(軸方向から、スピンワード側へ yaw)
        v = -dx * math.sin(yaw) + dy * math.cos(yaw)
        cell_m = LENGTH / na
        reach = margin + 0.71 * cell_m                       # セルの中心で判定するので、セルが範囲に少しでもかかるよう、セルの半対角(約 7 m)を足す
        inside = (np.abs(u) <= w / 2 + reach) & (np.abs(v) <= d / 2 + reach) & ((flags & FLAG_COVERED) > 0)      # 地形のあるセルだけ(地形のない所へ、新しく足さない)
        n = int(inside.sum())
        water = FLAG_LAKE | FLAG_RIVER
        if pad_h <= 0:
            print("警告: %s: 建物の底の高さ %.2f m は、高度 0 以下。床に切り抜く(cut)。`bldg_to_strip.py` は **--allow-cut が要る**(無いと、建物が表から消える)" % (a.get("name", gid), pad_h))
            height[inside] = 0.0
            flags[inside] = ((flags[inside] | FLAG_COVERED | FLAG_CUT) & (~water & 0xFF)).astype(np.uint8)
        else:
            height[inside] = pad_h
            flags[inside] = ((flags[inside] | FLAG_COVERED) & (~FLAG_CUT & 0xFF) & (~water & 0xFF)).astype(np.uint8)
        done.append({"gml_id": gid, "name": a.get("name", ""), "cells": n, "pad_height_m": pad_h, "margin_m": margin,
                     "footprint_m": [w, d], "yaw_deg": float(r[6])})
        print("%s: セル %d 個を高さ %.2f m に揃えた(フットプリント %.0f×%.0f m + 余白 %.0f m)" % (a.get("name", gid), n, pad_h, w, d, margin))
    tmp = out_dir + ".tmp"
    shutil.rmtree(tmp, ignore_errors=True)
    shutil.copytree(strip_dir, tmp)
    drop_ends(height)
    np.save(os.path.join(tmp, "height.npy"), height)
    np.save(os.path.join(tmp, "flags.npy"), flags)
    height.astype("<f4").tofile(os.path.join(tmp, "height.f32"))
    flags.astype(np.uint8).tofile(os.path.join(tmp, "flags.u8"))
    meta["end_drop"] = True
    meta["terrain_pads"] = list(meta.get("terrain_pads", [])) + done              # 整形済みの帯に、さらにかけても、前の記録を消さない
    for stale in ("preview.png",):                                                  # 整形前の確認用の画像は、古くなるので消す
        if os.path.exists(os.path.join(tmp, stale)):
            os.remove(os.path.join(tmp, stale))
    json.dump(meta, open(os.path.join(tmp, "meta.json"), "w", encoding="utf-8"), ensure_ascii=False, indent=1, allow_nan=False)
    if os.path.exists(out_dir):
        shutil.rmtree(out_dir)
    os.replace(tmp, out_dir)
    print("保存:", out_dir)


if __name__ == "__main__":
    main()
