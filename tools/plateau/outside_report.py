"""Report why buildings are left out of a strip (position vs size vs slope), for LOD1 and LOD2.

JP: 帯(`strip_pieces.py` の出力。片 3 つ)に置かれなかった建物が、**なぜ**外れたかを数える(位置・大きさ・斜面)。
`bldg_to_strip.py` は、理由を 1 つだけ数える(small が先)ので、位置で外れた大きな建物や、LOD2 の建物の位置が見えない。
このツールは、建物ごとに、位置(片の外 / 床の端の外 / 地形なし / 水)・大きさ(足切りを通るか)・斜面を別々に調べる。
地形の貼り付け方(plane / cylinder)の比較(SPECS/terrain-design.md)に使う。

使い方:
    python3 -I tools/plateau/outside_report.py <地域格子> <帯> <建物 GML のフォルダ> [--min-side 10] [--min-height 12] [--max-spread 2]
"""
import glob
import math
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bldg_to_strip as B  # noqa: E402


def main():
    """Command line entry point."""
    argv = sys.argv[1:]
    opts = {"--min-side": "10", "--min-height": "12", "--max-spread": "2"}
    pos = []
    i = 0
    while i < len(argv):
        if argv[i] in opts:
            opts[argv[i]] = argv[i + 1]
            i += 2
        else:
            pos.append(argv[i])
            i += 1
    if len(pos) != 3:
        sys.exit(__doc__)
    grid_dir, strip_dir, gml_dir = [os.path.expanduser(p).rstrip("/") for p in pos]
    min_side, min_height, max_spread = float(opts["--min-side"]), float(opts["--min-height"]), float(opts["--max-spread"])
    strip = B.load_strip(strip_dir, grid_dir)
    relaxed = {"max_spread": 1e9, "min_side": 0.0, "min_height": 0.0, "allow_cut": True}
    print("貼り付け方: %s" % strip["mapping"], flush=True)
    stat = {}          # (種別, 位置) → 数。種別 = LOD1(LOD2 でない)/ LOD2。位置 = 帯の中 / 片の外 / 床の端の外 / 地形なし / 水 / 読めない
    detail = {}        # (種別, 位置, 大きさ, 斜面) → 数
    for path in sorted(glob.glob(os.path.join(gml_dir, "*_bldg_*.gml"))):
        text = open(path, encoding="utf-8").read()
        blocks = [m.group(0) for m in B.BUILDING.finditer(text)]
        for b, (fp, height, base) in zip(blocks, B.parse_buildings(text)):
            kind = "LOD2" if "lod2Solid" in b else "LOD1"
            if fp is None or base is None:
                key = (kind, "読めない", "", "")
                detail[key] = detail.get(key, 0) + 1
                continue
            xy = np.column_stack([(fp[:, 1] - strip["o_lon"]) * strip["m_lon"], (fp[:, 0] - strip["o_lat"]) * strip["m_lat"]])
            best = None
            cxy = xy.mean(axis=0)
            for fr in (strip["frames"] or [B.default_frame(strip)]):        # 片 3 つの帯、または 1 本の帯(奥多摩)
                a_l, xr_l = B.strip_coords(cxy[0], cxy[1], fr["lx"], fr["ly"], fr["bearing"])
                if abs(a_l) < fr["a_half"] and abs(xr_l) < 1800.0 and (best is None or abs(xr_l) < best[0]):
                    best = (abs(xr_l), fr)
            if best is None:
                where, spread, size_ok = "片の外", None, None
                # 大きさだけは、位置に関係なく調べる(足切りを通る建物か)
                _, _, w, d, _ = B.min_area_rect(xy - xy.mean(axis=0))
                size_ok = bool(np.isfinite(height) and d >= min_side and height >= min_height)
            else:
                reason, rec = B.classify(xy, height, base, strip, relaxed, best[1])
                if reason == "kept":
                    where, spread = "帯の中", rec[7]
                    size_ok = bool(rec[4] >= min_side and rec[5] >= min_height)
                else:
                    where = {"outside": "床の端の外", "nocover": "地形なし", "water": "水", "cut": "地形なし", "bad": "読めない"}.get(reason, reason)
                    spread = None
                    ax = np.array([B.strip_coords(x, y, best[1]["lx"], best[1]["ly"], best[1]["bearing"]) for x, y in xy])
                    _, _, w, d, _ = B.min_area_rect(ax)
                    size_ok = bool(np.isfinite(height) and d >= min_side and height >= min_height)
            slope_ok = "" if spread is None else ("斜面 OK" if spread <= max_spread else "斜面 NG")
            key = (kind, where, "大きさ OK" if size_ok else "大きさ NG", slope_ok)
            detail[key] = detail.get(key, 0) + 1
    print("\n種別 / 位置 / 大きさ(足切り) / 斜面(帯の中だけ)→ 棟数")
    for key in sorted(detail):
        print("  %-5s %-8s %-8s %-6s %7d" % (key + (detail[key],)))
    for kind in ("LOD1", "LOD2"):
        tot = sum(v for k, v in detail.items() if k[0] == kind)
        placed = sum(v for k, v in detail.items() if k[0] == kind and k[1] == "帯の中" and k[2] == "大きさ OK" and k[3] == "斜面 OK")
        pos_ng_big = sum(v for k, v in detail.items() if k[0] == kind and k[1] not in ("帯の中", "読めない") and k[2] == "大きさ OK")
        pos_ng_all = sum(v for k, v in detail.items() if k[0] == kind and k[1] not in ("帯の中", "読めない"))
        inside = sum(v for k, v in detail.items() if k[0] == kind and k[1] == "帯の中")
        print("%s: 全体 %d 棟、置かれる(足切りを通る・帯の中)%d 棟、帯の中にある %d 棟(うち大きさ NG・斜面 NG は例外の対象)、"
              "位置で外れた建物 %d 棟(うち大きさ OK %d 棟)" % (kind, tot, placed, inside, pos_ng_all, pos_ng_big))


if __name__ == "__main__":
    main()
