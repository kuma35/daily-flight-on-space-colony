#!/usr/bin/env python3
"""Make a lighter copy of the terrain folders for Android (smaller photo, fewer buildings, little or no LOD2).

JP: Android 用に、地形のフォルダを軽くした複製を作る(2026-12-03。user 指示: 地形の作成・切り出し・縮小は
PC で済ませ、Android 上で行わない)。元のフォルダ(`user://terrain/<都市>` か `terrain_library/<都市>`)は
読むだけで、変えない。
  - 航空写真 `photo.webp`: 縦横を scale 倍に縮める(メモリが scale² 倍になる)。
  - 建物 `buildings.f32`: 小さい建物を落とす(辺の短い方が min_side 未満、または高さが min_height 未満)。
    LOD2 に残す建物は、足切りに関わらず残す。行番号がずれるので、`lod2.json` の row と
    `buildings.json` の count も付け替える(ゲームの `_row_matches` が行の a・width を照合する)。
  - LOD2 (`lod2/`): 既定は無し(`--lod2 none`)。`--lod2 N` は、足跡の大きい順に N 棟だけ残し、
    その画像だけ複製する。`all` は全部(複製が大きい)。
  - 空港・コース・meta・高さ・flags などは、そのまま複製する(シンボリックリンクは実体にする)。
使い方:
    python3 -I tools/android_pack.py <都市>... --out <出力フォルダ> [--scale 0.25] [--min-side 15]
        [--min-height 15] [--lod2 none|all|N]
    出力: <出力フォルダ>/<都市>/ ... (端末の user://terrain/ へ置く。`tools/android/build_perf_apk.sh --terrain-dir`)
    --stats  だけを付けると、何も書かず、足切りの値ごとの棟数を出す。
"""
import argparse
import json
import os
import shutil
import sys

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "plateau"))
import paths  # noqa: E402

STRIDE = 9          # buildings.f32 の 1 棟の float32 の数(scripts/terrain_buildings.gd)
COL_A, COL_WIDTH, COL_DEPTH, COL_HEIGHT = 0, 3, 4, 5
SKIP = {"photo.webp", "buildings.f32", "buildings.json", "lod2"}


def load_table(folder):
    p = os.path.join(folder, "buildings.f32")
    if not os.path.exists(p):
        return np.zeros((0, STRIDE), dtype="<f4")
    return np.fromfile(p, dtype="<f4").reshape(-1, STRIDE)


def keep_mask(table, min_side, min_height):
    """Return the rows to keep (JP: 残す行)."""
    if len(table) == 0:
        return np.zeros(0, dtype=bool)
    side = np.minimum(table[:, COL_WIDTH], table[:, COL_DEPTH])
    return (side >= min_side) & (table[:, COL_HEIGHT] >= min_height)


def pick_lod2(folder, n):
    """Return the LOD2 building dicts to keep: none / all / the N with the largest footprint."""
    jp = os.path.join(folder, "lod2", "lod2.json")
    if n == "none" or not os.path.exists(jp):
        return None, []
    with open(jp, encoding="utf-8") as f:
        doc = json.load(f)
    blds = doc.get("buildings", [])
    if n != "all":
        blds = sorted(blds, key=lambda b: -float(b.get("width", 0)) * float(b.get("depth", 0)))[: int(n)]
    return doc, blds


def stats(name, table):
    print("%s: %d 棟" % (name, len(table)))
    for side, height in [(10, 12), (15, 15), (20, 20), (25, 25), (30, 30), (40, 40)]:
        m = keep_mask(table, side, height)
        print("    辺 %2d m 以上・高さ %2d m 以上: %5d 棟" % (side, height, int(m.sum())))


def pack(name, out_root, scale, min_side, min_height, lod2):
    src = paths.terrain_path(name)
    if not os.path.isdir(src):
        sys.exit("地形のフォルダが無い: %s" % src)
    dst = os.path.join(out_root, name)
    if os.path.exists(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    # 1. そのまま複製するもの
    for entry in sorted(os.listdir(src)):
        if entry in SKIP:
            continue
        s = os.path.join(src, entry)
        d = os.path.join(dst, entry)
        if os.path.isdir(s):
            shutil.copytree(s, d, symlinks=False)
        else:
            shutil.copy2(os.path.realpath(s), d)
    # 2. LOD2 の選定と、建物の足切り(LOD2 は足切りに関わらず残す)
    table = load_table(src)
    doc, kept_lod2 = pick_lod2(src, lod2)
    keep = keep_mask(table, min_side, min_height)
    for b in kept_lod2:
        keep[int(b["row"])] = True
    new_index = {int(old): new for new, old in enumerate(np.flatnonzero(keep))}
    table[keep].astype("<f4").tofile(os.path.join(dst, "buildings.f32"))
    bj = os.path.join(src, "buildings.json")
    if os.path.exists(bj):
        with open(bj, encoding="utf-8") as f:
            meta = json.load(f)
        meta["count"] = int(keep.sum())
        with open(os.path.join(dst, "buildings.json"), "w", encoding="utf-8") as f:
            json.dump(meta, f, ensure_ascii=False, indent=1)
    # 3. LOD2: 残す建物の row を付け替えて、画像を複製する
    if doc is not None and kept_lod2:
        out_doc = dict(doc)
        out_doc["buildings"] = []
        images = set()
        for b in kept_lod2:
            nb = dict(b)
            nb["row"] = new_index[int(b["row"])]
            out_doc["buildings"].append(nb)
            for p in b.get("parts", []):
                if p.get("image"):
                    images.add(p["image"])
        os.makedirs(os.path.join(dst, "lod2"))
        with open(os.path.join(dst, "lod2", "lod2.json"), "w", encoding="utf-8") as f:
            json.dump(out_doc, f, ensure_ascii=False)
        for rel in sorted(images):
            s = os.path.join(src, "lod2", rel)
            d = os.path.join(dst, "lod2", rel)
            os.makedirs(os.path.dirname(d), exist_ok=True)
            shutil.copy2(os.path.realpath(s), d)
    # 4. 航空写真を縮める(縦横比は保つ。α つきの RGBA)
    photo = os.path.join(src, "photo.webp")
    if os.path.exists(photo):
        img = Image.open(photo)
        if scale < 0.999:
            img = img.resize((max(1, int(img.width * scale)), max(1, int(img.height * scale))), Image.LANCZOS)
        img.save(os.path.join(dst, "photo.webp"), "WEBP", quality=90, alpha_quality=100, method=4)
    size = sum(os.path.getsize(os.path.join(r, f)) for r, _, fs in os.walk(dst) for f in fs)
    print("%s: 建物 %d → %d 棟、LOD2 %d 棟、写真 %s、複製の合計 %.1f MB → %s" % (
        name, len(table), int(keep.sum()), len(kept_lod2),
        ("%dx%d" % img.size) if os.path.exists(photo) else "なし", size / 1048576.0, dst))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("cities", nargs="+")
    ap.add_argument("--out", help="出力フォルダ(<out>/<都市>/ に作る)")
    ap.add_argument("--scale", type=float, default=0.25, help="航空写真の縮尺(既定 0.25)")
    ap.add_argument("--min-side", type=float, default=15.0, help="建物の短い辺の下限 m(既定 15)")
    ap.add_argument("--min-height", type=float, default=15.0, help="建物の高さの下限 m(既定 15)")
    ap.add_argument("--override", action="append", default=[], metavar="都市:辺:高さ",
                    help="都市ごとの足切りの上書き(例 okutama2:5:8)。渓谷の型は、元の足切りが小さい")
    ap.add_argument("--lod2", default="none", help="none / all / 残す棟数(既定 none)")
    ap.add_argument("--stats", action="store_true", help="棟数を出すだけ(何も書かない)")
    a = ap.parse_args()
    if a.stats:
        for c in a.cities:
            stats(c, load_table(paths.terrain_path(c)))
        return
    if not a.out:
        sys.exit("--out が要る")
    over = {}
    for o in a.override:
        n, side, height = o.split(":")
        over[n] = (float(side), float(height))
    for c in a.cities:
        side, height = over.get(c, (a.min_side, a.min_height))
        pack(c, os.path.expanduser(a.out), a.scale, side, height, a.lod2)


if __name__ == "__main__":
    main()
