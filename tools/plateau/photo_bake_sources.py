"""Build sources.gsi_photo from provenance.sqlite for a bake (shared by photo_bake.py's logic and the migration).

JP: 焼きの名前から `sources.gsi_photo`(使ったレイヤ・撮影年・GRUS の有無)を作る。移行ツール用。
"""
import json
import sys


def add_photo(sources, db, bake, webp_path, grus_check):
    """Return sources with gsi_photo added; stop if the bake size differs from photo.webp (JP: gsi_photo を足した sources を返す)."""
    row = db.execute("SELECT bake_id, width, height, created_at FROM bakes WHERE name = ?", (bake,)).fetchone()
    if row is None:
        sys.exit("焼きの記録が無い: %s" % bake)
    from PIL import Image
    with Image.open(webp_path) as im:
        if im.size != (row[1], row[2]):
            sys.exit("焼き %s の大きさ %s と photo.webp %s が合わない" % (bake, (row[1], row[2]), im.size))
    by_src = db.execute("SELECT role, source_id, year FROM v_bake_sources WHERE bake_id = ?", (row[0],)).fetchall()
    out = dict(sources)
    out["gsi_photo"] = {
        "layers": sorted({s for _, s, _ in by_src}), "years": sorted({y for _, _, y in by_src if y}),
        "grus": bool(grus_check.grus_tiles(db, bake)),
        "url": "https://maps.gsi.go.jp/development/ichiran.html", "credit": "地理院タイル(国土地理院)を加工して作成",
        "baked_at": row[3], "tool": "tools/gsi/photo_bake.py",
    }
    return out
