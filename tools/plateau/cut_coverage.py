"""List the data coverage (3rd-mesh codes of bldg / LOD2 / dem) of PLATEAU CityGML ZIPs, from their table of contents only.

JP: PLATEAU の配布 ZIP(CityGML)の**目次だけ**(HTTP の範囲指定。ファイル本体は取らない)から、データがある範囲を列挙する:
建物(`udx/bldg/<3 次メッシュ>_bldg_...gml`)、LOD2(テクスチャの `..._appearance/` があるメッシュ)、地形(`udx/dem/`。2 次メッシュ 6 桁、または 3 次メッシュ 8〜9 桁)。
`cut_planner.py` の `--coverage` に渡す JSON(`{"<市の名前>": {"url", "bldg", "lod2", "dem"}}`)を作る。

使い方:
    python3 -I tools/plateau/cut_coverage.py <出力 JSON> <名前>=<ZIP の URL> [<名前>=<ZIP の URL> ...]
例: toyohashi=https://assets.cms.plateau.reearth.io/…/23201_toyohashi-shi_city_2024_citygml_2_op.zip  kosai=…/22221_kosai-shi_city_2023_citygml_2_op.zip
(`find_dataset.py 都市名` で、ZIP の URL を探せる)
注意: LOD2 の判定は、テクスチャの `appearance` フォルダがあるメッシュ(テクスチャなしの LOD2 は検出できない)。出力は git の外へ。
"""
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from dem_to_grid import check_outside_git  # noqa: E402
from remote_zip import open_zip  # noqa: E402


def main():
    """Command line entry point."""
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    out = os.path.expanduser(sys.argv[1])
    check_outside_git(os.path.dirname(os.path.abspath(out)))
    cov = {}
    for arg in sys.argv[2:]:
        name, _, url = arg.partition("=")
        if not url:
            sys.exit("<名前>=<URL> の形で指定する: %s" % arg)
        names = open_zip(url).namelist()
        cov[name] = {
            "url": url,
            "bldg": sorted({m.group(1) for n in names for m in [re.search(r"udx/bldg/(\d{8})_bldg_\d+(?:_[a-z]+)?(?:_op)?\.gml$", n)] if m}),
            "lod2": sorted({m.group(1) for n in names for m in [re.search(r"udx/bldg/(\d{8})_bldg_\d+_appearance/", n)] if m}),
            "dem": sorted({m.group(1) for n in names for m in [re.search(r"udx/dem/(\d{6,9})_dem_", n)] if m}),
        }
        print("%s: 建物メッシュ %d、LOD2(appearance あり)%d、地形 %d" % (name, len(cov[name]["bldg"]), len(cov[name]["lod2"]), len(cov[name]["dem"])))
    with open(out, "w", encoding="utf-8") as f:
        json.dump(cov, f, ensure_ascii=False)
    print("保存:", out)


if __name__ == "__main__":
    main()
