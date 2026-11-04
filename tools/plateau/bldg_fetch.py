"""Fetch the building (bldg) GML files of a PLATEAU ZIP that overlap the pieces of a strip.

JP: PLATEAU の CityGML ZIP から、帯(`strip_pieces.py` の出力。片 3 つ)に重なる範囲の建築物の GML(`udx/bldg/*.gml`)だけを取る。
ファイル名の 3 次メッシュコード(約 1 km)から範囲を決める。奥多摩のように帯が 1 本のときは、`remote_zip.py` で全部取ればよい。

使い方:
    python3 -I tools/plateau/bldg_fetch.py <CityGML ZIP の URL> <地域格子のフォルダ> <帯のフォルダ> <出力フォルダ> [--margin-m 300] [--force]
地域格子の `meta.json`(原点・換算)と、帯の `meta.json` の `pieces`(片の東の縁・北端)から、各片の長方形(3 km x 10 km)に、
margin だけ広げた範囲と重なる 3 次メッシュのファイルを取る。**出力先は git の外**(`check_outside_git`)。
"""
import json
import math
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from dem_to_grid import check_outside_git  # noqa: E402
from remote_zip import open_zip  # noqa: E402

NAME = re.compile(r"(?:^|/)(\d{8})_bldg_\d+_op\.gml$")


def mesh3_bounds(code):
    """Return (lat_min, lon_min, lat_max, lon_max) of a 3rd mesh code (8 digits).

    JP: 3 次メッシュコード(8 桁)の範囲(度)。
    """
    lat = int(code[0:2]) / 1.5 + int(code[4]) * 5 / 60 + int(code[6]) * 30 / 3600
    lon = 100.0 + int(code[2:4]) + int(code[5]) * 7.5 / 60 + int(code[7]) * 45 / 3600
    return lat, lon, lat + 30 / 3600, lon + 45 / 3600


def piece_rects(strip_meta, margin):
    """Return the piece rectangles in grid metres (x_min, y_min, x_max, y_max), widened by margin.

    JP: 片の長方形(格子の m。東の縁・北端から、幅 3 km・南北 10 km)を、margin だけ広げて返す。
    """
    w, l = strip_meta["piece_width_m"], strip_meta["piece_length_m"]
    return [(p["piece_east"] - w - margin, p["y_top"] - l - margin, p["piece_east"] + margin, p["y_top"] + margin) for p in strip_meta["pieces"]]


def overlaps(code, gmeta, rects):
    """Whether the 3rd mesh overlaps any rectangle (JP: メッシュが、どれかの長方形と重なるか)."""
    la0, lo0, la1, lo1 = mesh3_bounds(code)
    x0 = (lo0 - gmeta["origin_lon_deg"]) * gmeta["m_per_deg_lon"]
    x1 = (lo1 - gmeta["origin_lon_deg"]) * gmeta["m_per_deg_lon"]
    y0 = (la0 - gmeta["origin_lat_deg"]) * gmeta["m_per_deg_lat"]
    y1 = (la1 - gmeta["origin_lat_deg"]) * gmeta["m_per_deg_lat"]
    return any(x0 < r[2] and x1 > r[0] and y0 < r[3] and y1 > r[1] for r in rects)


def main():
    """Command line entry point (see the module docstring for usage)."""
    argv = sys.argv[1:]
    margin = 300.0
    force = "--force" in argv
    argv = [a for a in argv if a != "--force"]
    if "--margin-m" in argv:
        i = argv.index("--margin-m")
        try:
            margin = float(argv[i + 1])
        except (ValueError, IndexError):
            sys.exit("--margin-m の値が数値でない")
        del argv[i:i + 2]
    if len(argv) < 4:
        sys.exit(__doc__)
    url, grid_dir, strip_dir, out_dir = argv[0], os.path.expanduser(argv[1]), os.path.expanduser(argv[2]), os.path.expanduser(argv[3]).rstrip("/")
    check_outside_git(out_dir)
    if os.path.exists(out_dir) and os.listdir(out_dir):
        if not force:
            sys.exit("出力先が空でない: %s (上書きするなら --force)" % out_dir)
        if any(not n.endswith(".gml") for n in os.listdir(out_dir)):
            sys.exit("出力先に .gml 以外のファイルがあり、このツールの出力に見えないので、--force でも使わない: %s" % out_dir)
    with open(os.path.join(grid_dir, "meta.json"), encoding="utf-8") as f:
        gmeta = json.load(f)
    with open(os.path.join(strip_dir, "meta.json"), encoding="utf-8") as f:
        smeta = json.load(f)
    if "pieces" not in smeta:
        sys.exit("帯の meta.json に pieces が無い(strip_pieces.py の出力ではない)")
    rects = piece_rects(smeta, margin)
    zf = open_zip(url)
    all_bldg = [n for n in zf.namelist() if "/bldg/" in n and n.endswith(".gml")]
    unmatched = [n for n in all_bldg if not NAME.search(n)]
    if unmatched:
        print("警告: 名前がメッシュコードの形でない建物のファイルが %d 個ある(読まない。例: %s)" % (len(unmatched), unmatched[0]), flush=True)
    names = [n for n in all_bldg if NAME.search(n) and overlaps(NAME.search(n).group(1), gmeta, rects)]
    if not names:
        sys.exit("片に重なる建物のファイルが無い(帯・地域格子の組み合わせを確かめる)")
    os.makedirs(out_dir, exist_ok=True)
    total = 0
    for n in names:
        data = zf.read(n)
        with open(os.path.join(out_dir, os.path.basename(n)), "wb") as f:
            f.write(data)
        total += len(data)
    print("建物の GML %d ファイル(%.0f MB)を保存: %s" % (len(names), total / 1e6, out_dir))


if __name__ == "__main__":
    main()
