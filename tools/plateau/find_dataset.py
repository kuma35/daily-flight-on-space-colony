"""Search PLATEAU datasets on G-spatial Information Center (CKAN) by keyword.

JP: G空間情報センター(CKAN)の API で PLATEAU のデータセットを検索し、
ライセンス表記・収録データ・仕様書の版・索引図と CityGML ZIP の URL を一覧する。
他の都市を候補にするときの最初の調査に使う(ライセンスは、必ず出典のページ本文でも確認する)。

使い方:
    python3 -I tools/plateau/find_dataset.py 豊橋
    python3 -I tools/plateau/find_dataset.py 浜松 --rows 20

出力した索引図の URL は、curl で専用の空フォルダへ保存して PDF を見ると、
整備範囲(市全域か、一部か)が分かる。リポジトリには入れない。
"""
import argparse
import json
import re
import urllib.parse
import urllib.request

API = "https://www.geospatial.jp/ckan/api/3/action/package_search"
PAGE = "https://www.geospatial.jp/ckan/dataset/"


def search(keyword, rows):
    """Return the CKAN dataset list for 'plateau <keyword>'.

    JP: 「plateau キーワード」で検索した結果のデータセット一覧。
    """
    q = urllib.parse.urlencode({"q": f"plateau {keyword}", "rows": rows})
    with urllib.request.urlopen(f"{API}?{q}", timeout=60) as r:
        return json.load(r)["result"]


def summarize(p):
    """Print one dataset in a few lines.

    JP: 1 データセットを数行で表示する。
    """
    notes = p.get("notes") or ""
    m = re.search(r"整備データ(.*?)(データのバージョン|更新情報|$)", notes, re.S)
    models = (m.group(1) if m else "").strip().replace("\n", " ")
    spec = re.findall(r"標準製品仕様書第?[0-9.]+版", notes)
    print(f"== {p['title']}")
    print(f"   {PAGE}{p['name']}")
    print(f"   license: {p.get('license_title')}")
    print(f"   spec: {spec[:1]}  modified: {p.get('metadata_modified', '')[:10]}")
    if models:
        print(f"   models: {models[:400]}")
    for x in p["resources"]:
        nm = x.get("name") or ""
        if "索引図" in nm or "CityGML" in nm:
            print(f"   - {nm}: {x['url']}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("keyword", help="都市名など(例: 豊橋)")
    ap.add_argument("--rows", type=int, default=10)
    args = ap.parse_args()
    res = search(args.keyword, args.rows)
    print(f"{res['count']} datasets")
    for p in res["results"]:
        summarize(p)


if __name__ == "__main__":
    main()
