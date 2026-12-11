"""Fetch the building (bldg) GML files of a PLATEAU ZIP that overlap the pieces of a strip.

JP: PLATEAU の CityGML ZIP から、帯(`strip_pieces.py` の出力。片 3 つ)に重なる範囲の建築物の GML(`udx/bldg/*.gml`)だけを取る。
ファイル名の 3 次メッシュコード(約 1 km)から範囲を決める。奥多摩のように帯が 1 本のときは、`remote_zip.py` で全部取ればよい。

1 本の帯(`strip_cut.py --plan` の出力。`strip_center_grid_m` と `bearing_deg`)にも対応する(2026-11-11)。帯の長方形(回転)に重なるメッシュを取る。

計画モード(2026-11-11): `--plan <計画 JSON> <ZIP の URL> <出力フォルダ> [--prefix <市の名前>] [--cache <GML のキャッシュ>]`(キャッシュは、LOD2 を調べる地図のボタン(`lod2_scan.py`)と共有)。計画の帯(中心・方位・長さ)に重なるメッシュを取る(地域格子・帯は要らない)。
ファイル名の頭に `<市の名前>__` を付ける(複数の市で、同じメッシュ番号のファイルがぶつからない)。取得済みのファイルは、再取得しない(キャッシュ)。

使い方:
    python3 -I tools/plateau/bldg_fetch.py <CityGML ZIP の URL> <地域格子のフォルダ> <帯のフォルダ> <出力フォルダ> [--margin-m 300] [--force]
地域格子の `meta.json`(原点・換算)と、帯の `meta.json` の `pieces`(片の東の縁・北端)から、各片の長方形(幅 `piece_width_m`(新しい帯は 3.14 km。古い帯は 3 km)x 10 km)に、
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

HALF_WIDTH_M = math.pi * 3000.0 / 3 / 2          # JP: 帯の半幅(R=3000 m、60° の弧の半分)

NAME = re.compile(r"(?:^|/)(\d{8})_bldg_\d+(?:_[a-z]+)?(?:_op)?\.gml$")      # `_op` の付かない名前、英字の接尾辞(`_psc_op`・`_aas_op`。静岡市・菊川市)もある


def mesh3_bounds(code):
    """Return (lat_min, lon_min, lat_max, lon_max) of a 3rd mesh code (8 digits).

    JP: 3 次メッシュコード(8 桁)の範囲(度)。
    """
    lat = int(code[0:2]) / 1.5 + int(code[4]) * 5 / 60 + int(code[6]) * 30 / 3600
    lon = 100.0 + int(code[2:4]) + int(code[5]) * 7.5 / 60 + int(code[7]) * 45 / 3600
    return lat, lon, lat + 30 / 3600, lon + 45 / 3600


def piece_rects(strip_meta, margin):
    """Return the piece rectangles in grid metres (x_min, y_min, x_max, y_max), widened by margin.

    JP: 片の長方形(格子の m。東の縁・北端から、幅 `piece_width_m`・南北 10 km)を、margin だけ広げて返す。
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


def strip_overlaps(code, gmeta, smeta, margin):
    """Whether the 3rd mesh overlaps a single (rotated) strip made by strip_cut.py (JP: 1 本の帯(回転した長方形)と重なるか).

    メッシュの中心が、帯(軸方向 ±15 km、横 ±1571 m)を margin + メッシュの半対角(約 650 m)だけ広げた長方形に入るかで見る(少し多めに取る)。
    """
    la0, lo0, la1, lo1 = mesh3_bounds(code)
    x = ((lo0 + lo1) / 2 - gmeta["origin_lon_deg"]) * gmeta["m_per_deg_lon"]
    y = ((la0 + la1) / 2 - gmeta["origin_lat_deg"]) * gmeta["m_per_deg_lat"]
    pad = margin + 650.0
    if "segments" in smeta:                               # 区間つきの帯(strip_segments.py): どれかの区間に重なるか
        for g in smeta["segments"]:
            lx, ly = g["center_grid_m"]
            b = math.radians(g["bearing_deg"])
            a_ = (x - lx) * math.sin(b) + (y - ly) * math.cos(b)
            xr = (x - lx) * math.cos(b) - (y - ly) * math.sin(b)
            if abs(a_) <= g["length_m"] / 2 + pad and abs(xr) <= HALF_WIDTH_M + pad:
                return True
        return False
    lx, ly = smeta["strip_center_grid_m"]
    b = math.radians(smeta["bearing_deg"])
    a_ = (x - lx) * math.sin(b) + (y - ly) * math.cos(b)
    xr = (x - lx) * math.cos(b) - (y - ly) * math.sin(b)
    return abs(a_) <= 15000.0 + pad and abs(xr) <= HALF_WIDTH_M + pad


def plan_overlaps(code, plan, margin):
    """Whether the 3rd mesh overlaps the strip of a cut plan (JP: 切り出し計画の帯と重なるか。計画 JSON の中心・方位・長さを、緯度経度のまま使う)."""
    la0, lo0, la1, lo1 = mesh3_bounds(code)
    pad = margin + 650.0
    segs = plan.get("segments") or [{"center": plan["center"], "bearing_deg": plan["bearing_deg"], "length_m": plan.get("length_m", 30000.0)}]
    for g in segs:                                        # 区間つきの計画: どれかの区間に重なるか(length_m 省略 = 残り全部 → 30 km で多めに見る)
        lat0, lon0, b = g["center"]["lat"], g["center"]["lon"], math.radians(g["bearing_deg"])
        mlat, mlon = 111000.0, 111320.0 * math.cos(math.radians(lat0))
        dx, dy = ((lo0 + lo1) / 2 - lon0) * mlon, ((la0 + la1) / 2 - lat0) * mlat
        a_ = dx * math.sin(b) + dy * math.cos(b)
        xr = dx * math.cos(b) - dy * math.sin(b)
        if abs(a_) <= g.get("length_m", 30000.0) / 2 + pad and abs(xr) <= HALF_WIDTH_M + pad:
            return True
    return False


def url_key(url):
    """Return a short key of a ZIP URL (JP: ZIP の URL の短い鍵。年度の更新で URL が変わるので、古い GML のキャッシュを使い回さない)."""
    import hashlib
    return hashlib.sha256(url.encode("utf-8")).hexdigest()[:10]


def _tmp_name(path):
    """A temporary file name unique to the process and the thread (JP: プロセス・スレッドごとに別の、一時ファイル名。同時実行でぶつからない)."""
    import threading
    return "%s.%d.%d.tmp" % (path, os.getpid(), threading.get_ident())


def fetch_member(zf, member, dst, cache="", force=False, key=""):
    """Write a ZIP member to dst, through a shared GML cache if given; return the bytes newly downloaded.

    JP: ZIP のメンバーを dst へ書く。共有キャッシュ(`--cache`。LOD2 を調べる地図のボタンも、同じ置き場に取る)があれば、そこにあるものは取り直さず
    (ハードリンク。できなければコピー)、無ければ取得してキャッシュにも置く。
    """
    cpath = os.path.join(cache, key, os.path.basename(dst)) if cache else ""       # キャッシュは、ZIP の URL の鍵ごと(key)
    if cpath and os.path.exists(cpath) and not force:
        _link_or_copy(cpath, dst)
        return 0
    data = zf.read(member)
    if cpath:
        os.makedirs(os.path.dirname(cpath), exist_ok=True)
        tmp = _tmp_name(cpath)
        with open(tmp, "wb") as f:
            f.write(data)
        os.replace(tmp, cpath)
        _link_or_copy(cpath, dst)
    else:
        tmp = _tmp_name(dst)                                  # 途中で止まっても、中途半端なファイルを残さない
        with open(tmp, "wb") as f:
            f.write(data)
        os.replace(tmp, dst)
    return len(data)


def _link_or_copy(src, dst):
    """Hard-link src to dst, or copy if that fails (JP: ハードリンク。できなければコピー)."""
    if os.path.exists(dst):
        os.remove(dst)
    try:
        os.link(src, dst)
    except OSError:
        import shutil
        shutil.copyfile(src, dst)


def main_plan(argv):
    """Plan mode: fetch the bldg GML files overlapping a cut plan from one ZIP (JP: 計画 JSON の帯に重なる建物の GML を、1 つの ZIP から取る)."""
    margin = 300.0
    prefix = ""
    force = "--force" in argv
    argv = [a for a in argv if a != "--force"]
    cache = ""
    for opt in ("--margin-m", "--prefix", "--cache"):
        if opt in argv:
            i = argv.index(opt)
            if i + 1 >= len(argv):
                sys.exit("%s に値が必要" % opt)
            if opt == "--margin-m":
                margin = float(argv[i + 1])
            elif opt == "--cache":
                cache = os.path.expanduser(argv[i + 1])
            else:
                prefix = argv[i + 1]
            del argv[i:i + 2]
    i = argv.index("--plan")
    plan_path = os.path.expanduser(argv[i + 1])
    del argv[i:i + 2]
    if len(argv) != 2:
        sys.exit(__doc__)
    url, out_dir = argv[0], os.path.expanduser(argv[1]).rstrip("/")
    check_outside_git(out_dir)
    plan = json.load(open(plan_path, encoding="utf-8"))
    zf = open_zip(url)
    names = [n for n in zf.namelist() if "/bldg/" in n and n.endswith(".gml") and NAME.search(n) and plan_overlaps(NAME.search(n).group(1), plan, margin)]
    if not names:
        # 帯に重ならないデータセットは、異常ではない(city.py は全データセットを順に呼ぶ)。全部が空かは、後段(bldg_to_strip.py)が見る
        print("注意: 計画の帯に重なる建物のファイルが無い(接頭辞 %r)。このデータセットは読まない" % prefix)
        return
    os.makedirs(out_dir, exist_ok=True)
    total = 0
    for n in names:
        dst = os.path.join(out_dir, (prefix + "__" if prefix else "") + os.path.basename(n))
        if os.path.exists(dst) and not force:
            continue                                      # 取得済み(キャッシュ。再取得しない)
        total += fetch_member(zf, n, dst, cache, force, url_key(url))
    print("建物の GML %d ファイル(新しく取得 %.0f MB)を保存: %s(接頭辞 %r)" % (len(names), total / 1e6, out_dir, prefix))


def main():
    """Command line entry point (see the module docstring for usage)."""
    argv = sys.argv[1:]
    if "--plan" in argv:
        return main_plan(argv)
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
    single = "pieces" not in smeta
    if single and "strip_center_grid_m" not in smeta and "segments" not in smeta:
        sys.exit("帯の meta.json に pieces も strip_center_grid_m も無い(strip_pieces.py / strip_cut.py の出力ではない)")
    rects = [] if single else piece_rects(smeta, margin)
    zf = open_zip(url)
    all_bldg = [n for n in zf.namelist() if "/bldg/" in n and n.endswith(".gml")]
    unmatched = [n for n in all_bldg if not NAME.search(n)]
    if unmatched:
        print("警告: 名前がメッシュコードの形でない建物のファイルが %d 個ある(読まない。例: %s)" % (len(unmatched), unmatched[0]), flush=True)
    names = [n for n in all_bldg if NAME.search(n) and (strip_overlaps(NAME.search(n).group(1), gmeta, smeta, margin) if single else overlaps(NAME.search(n).group(1), gmeta, rects))]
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
