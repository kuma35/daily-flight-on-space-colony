"""Check that no adopted photo tile lies in the GRUS image area (needs an extra credit).

JP: 採用した航空写真のタイルが、GRUS 画像(© Axelspace)の範囲に入っていないかを調べる。
    入っていれば、クレジットに「GRUS画像(© Axelspace)」の併記が要る(`SPECS/terrain-license.md` の「公開に必要なこと」1(a))。
    範囲: 北緯 20°24′〜20°27′、東経 136°04′〜136°08′(小笠原付近)。倉敷・奥多摩・豊橋では該当しない。

使い方:
    python3 -I tools/gsi/grus_check.py [--db tools/gsi/provenance.sqlite] [--name 焼きの名前]...   # 該当があれば終了コード 1
    python3 -I tools/gsi/grus_check.py --self-test
`photo_bake.py` も `tile_in_grus` で判定して、`meta.json` の `sources.gsi_photo.grus` に書く。
"""
import math
import os
import sqlite3
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULT_DB = os.path.join(HERE, "provenance.sqlite")
GRUS_LAT = (20 + 24 / 60, 20 + 27 / 60)
GRUS_LON = (136 + 4 / 60, 136 + 8 / 60)


def tile_bounds(z, x, y):
    """Return (lat_min, lat_max, lon_min, lon_max) of a Web Mercator tile (JP: タイルの緯度経度の範囲)."""
    n = 2.0 ** z
    lon_min, lon_max = x / n * 360.0 - 180.0, (x + 1) / n * 360.0 - 180.0
    lat_max = math.degrees(math.atan(math.sinh(math.pi * (1 - 2 * y / n))))
    lat_min = math.degrees(math.atan(math.sinh(math.pi * (1 - 2 * (y + 1) / n))))
    return lat_min, lat_max, lon_min, lon_max


def tile_in_grus(z, x, y):
    """True if the tile overlaps the GRUS area (JP: タイルが GRUS の範囲と重なるか)."""
    la0, la1, lo0, lo1 = tile_bounds(z, x, y)
    return la0 < GRUS_LAT[1] and la1 > GRUS_LAT[0] and lo0 < GRUS_LON[1] and lo1 > GRUS_LON[0]


def grus_tiles(db, name=None):
    """List the adopted tiles (z, x, y) in the GRUS area; all tiles, or those used by the bake `name` (JP: 範囲に入る採用タイル)."""
    if name is None:
        rows = db.execute("SELECT DISTINCT z, x, y FROM tiles WHERE status = 200 AND role IN ('main', 'fill')").fetchall()
    else:
        rows = db.execute("SELECT DISTINCT bt.z, bt.x, bt.y FROM bake_tiles bt JOIN bakes b USING(bake_id) WHERE b.name = ?", (name,)).fetchall()
    return [(z, x, y) for z, x, y in rows if tile_in_grus(z, x, y)]


def self_test():
    assert tile_in_grus(16, *_xy(20.425, 136.1, 16)), "範囲の中のタイルを検出できない"
    assert not tile_in_grus(16, *_xy(34.6, 133.77, 16)), "倉敷が範囲に入った"
    assert not tile_in_grus(16, *_xy(35.8, 139.0, 16))
    print("OK: grus_check self-test")


def _xy(lat, lon, z):
    n = 2.0 ** z
    return int((lon + 180) / 360 * n), int((1 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2 * n)


def main():
    args = sys.argv[1:]
    if "--self-test" in args:
        self_test()
        return
    db_path, names, i = DEFAULT_DB, [], 0
    while i < len(args):
        if args[i] == "--db":
            db_path, i = args[i + 1], i + 2
        elif args[i] == "--name":
            names.append(args[i + 1])
            i += 2
        else:
            sys.exit("使い方: grus_check.py [--db DB] [--name 焼きの名前]... | --self-test")
    db = sqlite3.connect(db_path)
    bad = []
    for n in (names or [None]):
        t = grus_tiles(db, n)
        print("%s: GRUS の範囲のタイル %d 枚" % (n or "(全タイル)", len(t)))
        bad += t
    if bad:
        print("GRUS 画像が含まれる。クレジットに「GRUS画像(© Axelspace)」を併記すること")
        sys.exit(1)
    print("OK: GRUS の範囲のタイルは無い")


if __name__ == "__main__":
    main()
