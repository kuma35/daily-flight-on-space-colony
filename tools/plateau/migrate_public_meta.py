"""Migrate an existing terrain folder to the public form (sources in meta.json, no coordinates or paths).

JP: 既存の地形のフォルダ(`user://terrain/<名前>/` やその控え)を、公開用の形に直す(2026-11-12。作り直しの代わり)。
    - `meta.json`: 位置座標・絶対パスを `meta_dev.json` へ移し、`sources`(PLATEAU の都市・年度・ページ、写真のレイヤと年)を足す
    - `buildings.json`: `segments[].center_lat_lon` を除く
    - `lod2/`: テクスチャ名(3 次メッシュ番号を含む)を連番 `tex0001.jpg`… に変え、`lod2.json` の `image` と `sources` を直す
      (元の名前との対応は `meta_dev.json` の `lod2_texture_alias`)
    もう一度かけても変わらない(済みの部分は飛ばす)。**フォルダを直接書き換える**ので、控えを取ってから使うこと。

使い方:
    python3 -I tools/plateau/migrate_public_meta.py <地形のフォルダ> [--grid <地域格子のフォルダ>] [--bake <provenance.sqlite の焼きの名前>]
      --grid  省略すると、meta.json の `source_grid`(または meta_dev.json のもの)を使う
      --bake  写真の出典を `sources.gsi_photo` に書く。焼きの画像の大きさが photo.webp と合わなければ中止する
"""
import json
import os
import re
import shutil
import sqlite3
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(os.path.dirname(HERE), "gsi"))
import public_meta  # noqa: E402


SERIAL = re.compile(r"^(?:[A-Za-z0-9_\-]+/)?tex\d{4}\.\w+$")      # 連番の名前(市ごとのサブフォルダつき `toyohashi/tex0001.jpg` も、済みとみなす)


def _load(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def _dump(path, data, indent=1):
    with open(path, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=indent, allow_nan=False)
        f.write("\n")


def migrate_meta(d, grid, bake):
    """Rewrite meta.json / meta_dev.json (JP: meta.json と meta_dev.json を直す)."""
    meta = _load(os.path.join(d, "meta.json"))
    dev_path = os.path.join(d, "meta_dev.json")
    dev_old = _load(dev_path) if os.path.exists(dev_path) else {}
    explicit_grid = grid is not None
    grid = grid or meta.get("source_grid") or dev_old.get("source_grid")
    sources = meta.get("sources")
    if sources is None or explicit_grid:                              # --grid を明示したら、出典を作り直す(写真の出典は残す)
        if not grid or not os.path.exists(os.path.join(grid, "meta.json")):
            sys.exit("地域格子のフォルダが分からない(--grid で指す): %s" % grid)
        photo = (sources or {}).get("gsi_photo")
        sources = public_meta.sources_from_gmeta(_load(os.path.join(grid, "meta.json")), "tools/plateau/migrate_public_meta.py")
        if photo:
            sources["gsi_photo"] = photo
    public, dev = public_meta.split_meta(meta)
    if bake:
        import grus_check
        import photo_bake_sources
        db = sqlite3.connect(os.path.join(os.path.dirname(HERE), "gsi", "provenance.sqlite"))
        sources = photo_bake_sources.add_photo(sources, db, bake, os.path.join(d, "photo.webp"), grus_check)
    public["sources"] = sources
    for k, v in dev_old.items():                                       # 既にある開発用の値は、新しく移すものを優先して残す
        dev.setdefault(k, v)
    _dump(dev_path, dev)                                                # 開発用を先に書く(途中で落ちても、座標・パスが両方から消えない)
    _dump(os.path.join(d, "meta.json"), public)
    return public, dev


def migrate_buildings(d):
    """Remove center_lat_lon from buildings.json (JP: buildings.json の中心の緯度経度を除く)."""
    p = os.path.join(d, "buildings.json")
    if not os.path.exists(p):
        return
    b = _load(p)
    for s in b.get("segments", []):
        s.pop("center_lat_lon", None)
    with open(p, "w", encoding="utf-8") as f:
        json.dump(b, f, allow_nan=False)


def migrate_lod2(d, dev, sources):
    """Rename the LOD2 textures to serial names (JP: LOD2 のテクスチャ名を連番に直し、lod2.json を更新する)."""
    ld = os.path.join(d, "lod2")
    p = os.path.join(ld, "lod2.json")
    if not os.path.exists(p):
        return
    data = _load(p)
    alias = dev.get("lod2_texture_alias", {})                          # 元の名前 → 連番の名前(控え)
    taken = set(os.listdir(ld))                                         # 既にあるファイル名とぶつけない
    todo = {}
    for b in data["buildings"]:
        for part in b.get("parts", []):
            im = part.get("image", "")
            if im and not SERIAL.match(im) and im not in todo:          # 連番の名前は、済みとみなす(付け替えない)
                n = len(alias) + len(todo) + 1
                while "tex%04d.jpg" % n in taken:
                    n += 1
                new = "tex%04d%s" % (n, os.path.splitext(im)[1].lower() or ".jpg")
                taken.add(new)
                todo[im] = new
    for old in todo:
        if not os.path.exists(os.path.join(ld, old)):
            sys.exit("lod2 の画像が無い: %s" % old)
    for old, new in todo.items():                                       # 先に新しい名前でコピーし、json を書いてから、古い名前を消す(途中で落ちても戻せる)
        shutil.copy2(os.path.join(ld, old), os.path.join(ld, new))
        alias[old] = new
    for b in data["buildings"]:
        for part in b.get("parts", []):
            if part.get("image", "") in todo:
                part["image"] = todo[part["image"]]
    if alias:
        dev["lod2_texture_alias"] = alias
        _dump(os.path.join(d, "meta_dev.json"), dev)
    data["sources"] = {"plateau": sources.get("plateau", []), "tool": "tools/plateau/migrate_public_meta.py"}
    with open(p, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, allow_nan=False)
    for old in todo:
        os.remove(os.path.join(ld, old))
    print("lod2: 画像 %d 枚を連番にした" % len(todo))

def main():
    args, opts, pos = sys.argv[1:], {}, []
    i = 0
    while i < len(args):
        if args[i] in ("--grid", "--bake"):
            opts[args[i]] = args[i + 1]
            i += 2
        else:
            pos.append(args[i])
            i += 1
    if len(pos) != 1:
        sys.exit(__doc__)
    d = os.path.abspath(pos[0])
    public, dev = migrate_meta(d, opts.get("--grid"), opts.get("--bake"))
    migrate_buildings(d)
    migrate_lod2(d, dev, public["sources"])
    print("OK:", d, "都市:", [e["city"] for e in public["sources"].get("plateau", [])])


if __name__ == "__main__":
    main()
