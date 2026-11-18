"""Split a terrain meta into the public part (meta.json) and the development part (meta_dev.json).

JP: 地形の meta を、同梱する部分(`meta.json`)と、開発用の部分(`meta_dev.json`)に分けて書く。
    公開に必要な出典(`sources`)を `meta.json` に入れ、位置座標と出所の手がかり(緯度経度・絶対パス)を `meta_dev.json` へ移す
    (仕様: `SPECS/terrain-license.md` の「公開に必要なこと」2(d))。
    **`meta_dev.json` は同梱しない**(配布物に入れない。ゲームも読まない)。

使うのは `strip_cut.py`・`strip_pieces.py`・`strip_segments.py`・`bldg_to_strip.py`(書き出し)、`photo_bake.py`(写真の出典の追記)、
`migrate_public_meta.py`(既存の地形の移行)。
"""
import json
import os
import re

# JP: 開発用へ移す最上位のキー(絶対パスなど、利用者の環境や出所の手がかりになるもの)
DEV_KEYS = ("source_grid", "plan", "strip", "source_gml", "license_note")     # license_note: 「回答が来るまで外へ出さない」という開発中の注意書き。出典は sources に書く
# JP: `segments[]` の中で開発用へ移すキー(位置座標)
DEV_SEGMENT_KEYS = ("center_lat_lon",)

# JP: PLATEAU の配布 ZIP のファイル名 `<自治体コード>_<ローマ字>_<city|pref>_<年度>_...` から、都市名(日本語)を引く表
CITY_NAMES = {
    "kurashiki-shi": "倉敷市", "okutama-machi": "奥多摩町", "toyohashi-shi": "豊橋市",
    "kosai-shi": "湖西市", "toyokawa-shi": "豊川市", "ome-shi": "青梅市",
}


def _config_names():
    """City names from tools/plateau/cities/*.json (JP: 都市の設定 `datasets[].romaji` / `display` から、都市名の表を足す。設定が唯一の記録)."""
    out = {}
    folder = os.path.join(os.path.dirname(os.path.abspath(__file__)), "cities")
    if os.path.isdir(folder):
        for fn in sorted(os.listdir(folder)):
            if fn.endswith(".json"):
                try:
                    with open(os.path.join(folder, fn), encoding="utf-8") as f:
                        for ds in json.load(f).get("datasets", []):
                            if ds.get("romaji") and ds.get("display"):
                                out[ds["romaji"]] = ds["display"]
                except (OSError, ValueError):
                    pass
    return out


CITY_NAMES.update(_config_names())
DATASET_URL = "https://www.geospatial.jp/ckan/dataset/plateau-%s-%s-%s"          # 自治体コード・ローマ字(ハイフン)・年度
_ZIP_RE = re.compile(r"/(\d{5})_([a-z\-]+)_(?:city|pref)_(\d{4})_")


def plateau_entry(zip_url, retrieved=None):
    """Return the credit entry of one PLATEAU dataset from its distribution ZIP URL (or None).

    JP: PLATEAU の配布 ZIP の URL から、1 データセット分の出典(都市・年度・データセットのページ)を作る。読めなければ None。
    """
    m = _ZIP_RE.search(zip_url or "")
    if not m:
        return None
    code, romaji, year = m.group(1), m.group(2), int(m.group(3))
    entry = {"city": CITY_NAMES.get(romaji, romaji), "code": code, "fiscal_year": year, "dataset_url": DATASET_URL % (code, romaji, year)}
    if retrieved:
        entry["retrieved"] = retrieved
    return entry


def zip_urls_of(gmeta):
    """List the PLATEAU ZIP URLs recorded in a regional-grid meta (JP: 地域格子の meta に記録された ZIP の URL を、順に返す)."""
    urls = []
    if gmeta.get("source_zip"):
        urls.append(gmeta["source_zip"])
    for v in (gmeta.get("sources") or {}).values():
        if isinstance(v, dict) and v.get("url"):
            urls.append(v["url"])
    return list(dict.fromkeys(urls))


def sources_from_gmeta(gmeta, tool=None):
    """Make the public `sources` from a regional-grid meta (JP: 地域格子の meta から、同梱する `sources` を作る)."""
    retrieved = gmeta.get("retrieved")
    plateau = [e for e in (plateau_entry(u, retrieved) for u in zip_urls_of(gmeta)) if e]
    out = {"plateau": plateau}
    if plateau:
        out["surveying_note"] = "公共測量の測量成果(各自治体の 3D 都市モデル)を使用(測量法第44条第4項)"
    g = (gmeta.get("sources") or {}).get("gsi_dem")
    if isinstance(g, dict):                                     # 地理院の標高タイル(PLATEAU が無い場所。dem_to_region.py)
        out["gsi_dem"] = {k: g[k] for k in ("layers", "tiles", "zoom", "retrieved") if k in g}
    if tool:
        out["tool"] = tool
    return out


def split_meta(meta):
    """Split a meta into (public, dev) (JP: meta を (同梱する部分, 開発用の部分) に分ける。元の dict は変えない)."""
    public, dev = {}, {}
    for k, v in meta.items():
        if k in DEV_KEYS:
            dev[k] = v
        elif k == "segments" and isinstance(v, list):
            public[k] = [{kk: vv for kk, vv in s.items() if kk not in DEV_SEGMENT_KEYS} for s in v]
            segs_dev = [{kk: vv for kk, vv in s.items() if kk in DEV_SEGMENT_KEYS} for s in v]
            if any(segs_dev):                                              # 公開済みの meta(座標が無い)からは、空の segments を作らない(開発用の値を上書きしない)
                dev[k] = segs_dev
        else:
            public[k] = v
    return public, dev


def write_meta(out_dir, meta, sources=None):
    """Write meta.json (public, with `sources`) and meta_dev.json (development only) into out_dir.

    JP: `out_dir` に `meta.json`(同梱する部分。`sources` つき)と `meta_dev.json`(開発用。座標・絶対パス)を書く。
    """
    public, dev = split_meta(meta)
    if sources is not None:
        public["sources"] = sources
    for name, data in (("meta.json", public), ("meta_dev.json", dev)):
        with open(os.path.join(out_dir, name), "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False, indent=1, allow_nan=False)
            f.write("\n")
    return public, dev


def read_dev(out_dir):
    """Read meta_dev.json of a strip (empty dict if absent) (JP: 帯の meta_dev.json を読む。無ければ空)."""
    p = os.path.join(out_dir, "meta_dev.json")
    if not os.path.exists(p):
        return {}
    with open(p, encoding="utf-8") as f:
        return json.load(f)
