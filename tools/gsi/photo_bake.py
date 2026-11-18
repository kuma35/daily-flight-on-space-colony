"""Bake the aerial-photo texture of a strip (photo.webp) from the fetched tiles, and record which tiles were used.

JP: 帯(`strip_cut.py` の 1 本、または `strip_pieces.py` の片 3 つ)の床に貼る航空写真のテクスチャ(`photo.webp`)を、取得済みのタイル
(`photo_fetch.py`)から焼く。どのタイルが何画素に使われたかを、`provenance.sqlite` の `bakes` / `bake_tiles` に残す。

  テクスチャ: 横 = 軸方向(`height.f32` と同じ向き。左端 = x = −15 km)、縦 = 角度(上端 = セクタの中心から −30°)。1 画素 = cell_m(既定 6 m)。
    例: 6 m で 5001 x 524 画素(約 260 万画素)。RGBA(α = 255: 写真あり、0: 写真なし)。**速度と軽さ重視**: 最近傍で引き、解像度は 6 m。
    写真のない所(タイルが無い・地形のない所)は α = 0(何も貼らない。頂点色のまま)。α = 0 の所の RGB は、**最も近い写真の色で広げる**(dilate。
    Godot のシェーダは `mix(頂点色, 写真, α)` で重ねるので、縁やミップマップで α が中間になる所で、黒い縁取りが出ない。非可逆圧縮でも、
    α の境で RGB が急に変わらないので、にじまない)。
    年度別のタイルの透明な部分(撮影範囲の外)は、`fill`(全国最新写真)の同じ位置の画素で埋める。それも無ければ α = 0。
  位置: `strip_geometry.py`(床の点 → 光線が地形に当たる所の緯度経度)→ Web Mercator のタイルの画素。
  出力(帯のフォルダの中): `photo.webp`(WebP の非可逆、α つき)、`photo.json`(焼きの記録: 升の大きさ・画像の大きさ・被覆率・種類別の画素数)、
    `photo_preview.png`(確認用に縮小)。Godot は `photo.webp` を、地形のフォルダ(`user://terrain/<名前>/`)から読む。

使い方:
    python3 -I tools/gsi/photo_bake.py <帯のフォルダ> <地域格子のフォルダ> --name kurashiki [--cell 6] [--zoom 16] [--quality 80]
    python3 -I tools/gsi/photo_bake.py --self-test
**出力は帯のフォルダ(git の外)**。データベースには、タイルの出所だけを書く(画素は入れない)。
"""
import json
import math
import os
import sys

import numpy as np
from PIL import Image
from scipy import ndimage

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import grus_check  # noqa: E402
import photo_fetch  # noqa: E402
import provdb  # noqa: E402
import strip_geometry  # noqa: E402

TILE = 256


def _load_rgba(path):
    """Load a tile as an RGBA array (alpha 255 for images without alpha) (JP: タイルを RGBA で読む。α の無い画像は 255)."""
    with Image.open(path) as im:
        return np.asarray(im.convert("RGBA"))


def dilate_rgb(img):
    """Fill the RGB of transparent pixels with the nearest photo colour (alpha stays 0), in place.

    JP: α = 0 の画素の RGB を、最も近い α > 0 の画素の色で埋める(α は 0 のまま)。画像(行, 列, 4)を直接書き換える。
    写真が 1 画素も無ければ何もしない。
    """
    valid = img[:, :, 3] > 0
    if valid.any() and not valid.all():
        idx = ndimage.distance_transform_edt(~valid, return_distances=False, return_indices=True)
        img[:, :, :3] = img[idx[0], idx[1], :3]
    return img


def sample_texture(geo, zoom, tiles, cache):
    """Return (rgba (nt, na, 4) uint8, texels per (x, y, role) dict) by nearest sampling of the fetched tiles.

    JP: 取得済みのタイルから、最近傍で RGBA の画像を作る。tiles = {(x, y): (main の path, fill の path または None)}。
    戻り値の形は (角度, 軸方向, 4)(画像の行 = 角度、列 = 軸方向)。α = 255: 写真あり。main の透明な画素(α < 128)は、fill の同じ位置で埋める。
    used = {(x, y, "main" または "fill"): 使った画素数}。
    """
    flags = geo["flags"]
    na, nt = flags.shape
    cov = (flags & strip_geometry.FLAG_COVERED) > 0
    px, py = photo_fetch.tile_xy(geo["lat"], geo["lon"], zoom)
    tx, ty = np.floor(px).astype(np.int64), np.floor(py).astype(np.int64)
    ix = np.clip(((px - tx) * TILE).astype(np.int64), 0, TILE - 1)
    iy = np.clip(((py - ty) * TILE).astype(np.int64), 0, TILE - 1)
    out = np.zeros((na, nt, 4), np.uint8)
    used = {}
    key = (tx << 32) | ty
    for k in np.unique(key[cov]):
        x, y = int(k >> 32), int(k & 0xFFFFFFFF)
        entry = tiles.get((x, y))
        if entry is None:
            continue
        sel = cov & (key == k)
        main = _load_rgba(os.path.join(cache, entry[0]))
        px = main[iy[sel], ix[sel]]                                   # (n, 4)
        ok = px[:, 3] >= 128
        rgb = np.where(ok[:, None], px[:, :3], 0).astype(np.uint8)
        n_main, n_fill = int(ok.sum()), 0
        if entry[1] is not None and not ok.all():
            fill = _load_rgba(os.path.join(cache, entry[1]))
            fp = fill[iy[sel], ix[sel]]
            fok = (~ok) & (fp[:, 3] >= 128)
            rgb[fok] = fp[fok, :3]
            ok = ok | fok
            n_fill = int(fok.sum())
        idx = np.nonzero(sel)
        out[idx[0][ok], idx[1][ok], :3] = rgb[ok]
        out[idx[0][ok], idx[1][ok], 3] = 255
        if n_main:
            used[(x, y, "main")] = n_main
        if n_fill:
            used[(x, y, "fill")] = n_fill
    return np.transpose(out, (1, 0, 2)).copy(), used


def self_test():
    """Self test with a synthetic tile and geometry (JP: 合成したタイルと位置での自己検査). Return the number of failures."""
    import tempfile
    fails = 0

    def check(name, ok):
        nonlocal fails
        print(("  OK " if ok else "  NG ") + name)
        fails += 0 if ok else 1

    x0, y0 = photo_fetch.tile_xy(np.array([0.0]), np.array([0.0]), 0)
    check("タイル座標: 緯度 0・経度 0 はズーム 0 の中央(0.5, 0.5)", abs(x0[0] - 0.5) < 1e-9 and abs(y0[0] - 0.5) < 1e-9)
    xa, ya = photo_fetch.tile_xy(np.array([85.0511287798]), np.array([-180.0]), 0)
    check("タイル座標: 北緯 85.05・西経 180 は左上(0, 0)", abs(xa[0]) < 1e-9 and abs(ya[0]) < 1e-6)
    xk, yk = photo_fetch.tile_xy(np.array([35.79]), np.array([139.02]), 16)
    check("タイル座標: 奥多摩湖付近(35.79, 139.02)のズーム 16 は (58075, 25782)(地理院タイルの実測)", (int(xk[0]), int(yk[0])) == (58075, 25782))
    # 合成: ズーム 16 のタイル (58075, 25782) の全面を、床の 8 x 4 画素で覗く。経度は軸方向(i)で増え、緯度は角度(j)で減る(南へ)
    z, tx, ty = 16, 58075, 25782
    n = 2.0 ** z
    lon = (tx + (np.arange(8)[:, None] + 0.5) / 8) / n * 360.0 - 180.0
    ys = (ty + (np.arange(4)[None, :] + 0.5) / 4) / n
    lat = np.degrees(np.arctan(np.sinh(math.pi * (1 - 2 * ys))))
    lon_b, lat_b = np.broadcast_arrays(lon, lat)
    flags = np.full((8, 4), strip_geometry.FLAG_COVERED, np.uint8)
    flags[0, 0] = 0                                           # 地形のない画素
    geo = {"flags": flags, "lat": lat_b, "lon": lon_b}
    tmp = tempfile.mkdtemp()
    arr = np.zeros((256, 256, 3), np.uint8)
    arr[:, :, 0] = np.arange(256)[None, :]                    # R = 列(東へ増える)
    arr[:, :, 1] = np.arange(256)[:, None]                    # G = 行(南へ増える)
    Image.fromarray(arr).save(os.path.join(tmp, "t.png"))
    img, used = sample_texture(geo, z, {(tx, ty): ("t.png", None)}, tmp)
    check("画像の形は (角度 4, 軸方向 8, 4)", img.shape == (4, 8, 4))
    check("R は軸方向(右)へ増え、G は角度(下)へ増える(東西・南北が反転していない)", img[0, 7, 0] > img[0, 1, 0] and img[3, 1, 1] > img[0, 1, 1])
    check("地形のない画素は α = 0、ほかは α = 255", img[0, 0, 3] == 0 and img[1, 1, 3] == 255)
    check("使った画素数は 31(32 − 地形のない 1)", used == {(tx, ty, "main"): 31})
    # 透明な main(左半分が透明な PNG)+ fill(赤一色の JPEG 相当): 透明な所は fill、ほかは main
    arr4 = np.zeros((256, 256, 4), np.uint8)
    arr4[:, :, :3] = 200
    arr4[:, 128:, 3] = 255
    Image.fromarray(arr4, "RGBA").save(os.path.join(tmp, "m.png"))
    Image.fromarray(np.full((256, 256, 3), (255, 0, 0), np.uint8)).save(os.path.join(tmp, "f.png"))
    img3, used3 = sample_texture(geo, z, {(tx, ty): ("m.png", "f.png")}, tmp)
    check("透明な main の画素は fill(赤)で埋まり、ほかは main(灰)", tuple(img3[1, 1, :3]) == (255, 0, 0) and tuple(img3[1, 7, :3]) == (200, 200, 200) and img3[1, 1, 3] == 255)
    check("使った画素数は main と fill の合計 = 31(角の画素は地形なし)", used3.get((tx, ty, "main"), 0) + used3.get((tx, ty, "fill"), 0) == 31 and (tx, ty, "fill") in used3)
    img4, used4 = sample_texture(geo, z, {(tx, ty): ("m.png", None)}, tmp)
    check("fill が無ければ、透明な所は α = 0(RGB はまだ 0)", img4[1, 1, 3] == 0 and tuple(img4[1, 1, :3]) == (0, 0, 0) and img4[1, 7, 3] == 255)
    dilate_rgb(img4)
    check("dilate: α = 0 の所の RGB が、最も近い写真の色(灰)になり、α は 0 のまま", tuple(img4[1, 1, :3]) == (200, 200, 200) and img4[1, 1, 3] == 0)
    img2, used2 = sample_texture(geo, z, {}, tmp)
    check("タイルが無ければ、全部 α = 0(何も貼らない)", int(img2[:, :, 3].max()) == 0 and used2 == {})
    return fails


def write_photo_sources(strip_dir, by_src, grus):
    """Add the photo credit to the strip's meta.json as sources.gsi_photo (layers, years, GRUS flag).

    JP: 帯の `meta.json` の `sources.gsi_photo` に、写真の出典(使ったレイヤと撮影年・GRUS の有無)を書く。
        `by_src` は `v_bake_sources` の行 (role, source_id, year, tiles, texels)。
    """
    path = os.path.join(strip_dir, "meta.json")
    with open(path, encoding="utf-8") as f:
        meta = json.load(f)
    layers = sorted({sid for _, sid, _, _, _ in by_src})
    years = sorted({y for _, _, y, _, _ in by_src if y})
    meta.setdefault("sources", {})["gsi_photo"] = {
        "layers": layers, "years": years, "grus": bool(grus),
        "url": "https://maps.gsi.go.jp/development/ichiran.html", "credit": "地理院タイル(国土地理院)を加工して作成",
        "baked_at": provdb.now(), "tool": "tools/gsi/photo_bake.py",
    }
    with open(path, "w", encoding="utf-8") as f:
        json.dump(meta, f, ensure_ascii=False, indent=1, allow_nan=False)
        f.write("\n")


def main():
    """Command line entry point (see the module docstring for usage)."""
    argv = sys.argv[1:]
    if argv and argv[0] == "--self-test":
        r = self_test()
        print("photo_bake 自己検査: %s" % ("OK" if r == 0 else "NG %d 件" % r))
        sys.exit(1 if r else 0)
    opts = {"--name": None, "--cell": "6", "--zoom": "16", "--quality": "80", "--db": provdb.DEFAULT_DB, "--cache": provdb.DEFAULT_CACHE}
    pos = []
    i = 0
    while i < len(argv):
        if argv[i] in opts:
            if i + 1 >= len(argv):
                sys.exit("%s の値が無い" % argv[i])
            opts[argv[i]] = argv[i + 1]
            i += 2
        elif argv[i].startswith("--"):
            sys.exit("未知のオプション: %s\n%s" % (argv[i], __doc__))
        else:
            pos.append(argv[i])
            i += 1
    if len(pos) < 2 or opts["--name"] is None:
        sys.exit(__doc__)
    strip_dir, region_dir = os.path.expanduser(pos[0]).rstrip("/"), os.path.expanduser(pos[1])
    try:
        cell, zoom, quality = float(opts["--cell"]), int(opts["--zoom"]), int(opts["--quality"])
    except ValueError:
        sys.exit("--cell / --zoom / --quality の値が数値でない")
    cache = os.path.expanduser(opts["--cache"])
    db = provdb.connect(opts["--db"])
    geo = strip_geometry.texel_geometry(strip_dir, region_dir, cell)
    rows = db.execute("SELECT x, y, role, local_path FROM tiles WHERE z = ? AND status = 200 AND role IN ('main', 'fill')", (zoom,)).fetchall()
    tiles = {}
    for x, y, role, p in rows:
        if os.path.exists(os.path.join(cache, p)):
            tiles.setdefault((x, y), [None, None])[0 if role == "main" else 1] = p
    tiles = {k: tuple(v) for k, v in tiles.items() if v[0] is not None}
    img, used = sample_texture(geo, zoom, tiles, cache)
    dilate_rgb(img)
    nt, na = img.shape[0], img.shape[1]
    cov = (geo["flags"] & strip_geometry.FLAG_COVERED) > 0
    textured = float((img[:, :, 3] > 0).mean())
    out_png = Image.fromarray(img, "RGBA")
    webp = os.path.join(strip_dir, "photo.webp")
    out_png.save(webp, "WEBP", quality=quality, method=4)
    preview = out_png.resize((min(na // 3, 2000), max(nt // 3, 1)), Image.BILINEAR)
    preview.save(os.path.join(strip_dir, "photo_preview.png"))
    smeta = geo["strip_meta"]
    def tilde(path):
        """Show a path under the home directory with ~ (JP: ホームの下のパスは ~ で書く。個人のパスをリポジトリに入れない)."""
        path = os.path.abspath(path)
        home = os.path.expanduser("~")
        return "~" + path[len(home):] if path.startswith(home) else path

    params = {"cell_m": cell, "zoom": zoom, "quality": quality, "strip": tilde(strip_dir), "region": tilde(region_dir),
              "covered_fraction": float(cov.mean())}
    for (old,) in db.execute("SELECT bake_id FROM bakes WHERE name = ?", (opts["--name"],)).fetchall():       # 同じ名前の前の記録は消す
        db.execute("DELETE FROM bake_tiles WHERE bake_id = ?", (old,))
        db.execute("DELETE FROM bakes WHERE bake_id = ?", (old,))
    cur = db.execute("INSERT INTO bakes(name, sector, cell_m, zoom, width, height, textured_fraction, created_at, tool, params) VALUES (?,?,?,?,?,?,?,?,?,?)",
                     (opts["--name"], smeta.get("sector"), cell, zoom, na, nt, textured, provdb.now(), "tools/gsi/photo_bake.py", json.dumps(params, ensure_ascii=False)))
    bake_id = cur.lastrowid
    db.executemany("INSERT INTO bake_tiles VALUES (?,?,?,?,?,?)", [(bake_id, zoom, x, y, role, n) for (x, y, role), n in used.items()])
    db.commit()
    by_src = db.execute("SELECT role, source_id, year, tiles, texels FROM v_bake_sources WHERE bake_id = ? ORDER BY role, year DESC", (bake_id,)).fetchall()
    summary = {"bake_id": bake_id, "name": opts["--name"], "size": [na, nt], "cell_m": cell, "zoom": zoom, "textured_fraction": textured,
               "covered_fraction": float(cov.mean()), "sources": [{"role": r, "source_id": s, "year": y, "tiles": t, "texels": n} for r, s, y, t, n in by_src],
               "database": os.path.relpath(os.path.abspath(opts["--db"]), os.getcwd()),
               "orientation": "横 = 軸方向(左端 = x = -15 km)、縦 = 角度(上端 = セクタの中心から -30°)。α = 0: 写真なし",
               "credit": provdb.CREDIT_GSI, "baked_at": provdb.now()}
    with open(os.path.join(strip_dir, "photo.json"), "w", encoding="utf-8") as f:
        json.dump(summary, f, ensure_ascii=False, indent=1)
        f.write("\n")
    write_photo_sources(strip_dir, by_src, grus_check.grus_tiles(db, opts["--name"]))
    print(json.dumps(summary, ensure_ascii=False, indent=1))
    print("保存: %s(%.1f MB)" % (webp, os.path.getsize(webp) / 1e6))


if __name__ == "__main__":
    main()
