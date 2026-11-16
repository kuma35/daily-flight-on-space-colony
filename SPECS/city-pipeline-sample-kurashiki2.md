# 倉敷市を kurashiki2 別の角度位置で切り出し(AIを使わずに作業)

既に倉敷市は kurashiki として取り込み済みだが、
今回は別の範囲で切り出したいので kurashiki2 とする。

# 手動作業結果後のまとめと問題

- [x] 地形・写真・LOD1・LOD2が表示された(私(user)が確認したのでチェック済)
- [x] ゲーム起動時に大量のエラー・ワーニングが表示された(下記参照)
  → 対応済み(2026-11-17 Claude)。原因 2 つ:
  (1) LOD2 のテクスチャ: 補正後は常に JPEG なのに、元が png・jpeg の画像は
  拡張子が `.png`・`.jpeg` のままで、Godot が読めなかった(8 枚)。
  `lod2_to_strip.py` が、補正時は常に `.jpg` にするよう修正(--raw は元のまま)。
  既存の kurashiki2 は、ライブラリの 8 枚を `.jpg` に改名し `lod2.json` も直した。
  (2) 屋内の建物: `home.cfg` が、枠に無い `kurashiki` を指していた
  → pick_home.py で kurashiki2 の 1916 番に書き直した(旧い設定は
  `home.cfg.bak-kurashiki-20261117`)。headless の起動で警告なしを確認(描画は未確認)
- [x] `city.py add` で追加した岡山市と早島町が CRADITS.md 未掲載
  (今回は私(user)が手動で掲載した)
  → `city.py init`・`add` が、CREDITS.md の PLATEAU の一覧へ行を自動で足すようにした(2026-11-17)
- [x] sector 0 を差し替えたのでホーム建物の選択が必要だが  pick_home.py の置き場所不明だった。
  → 置き場所: `tools/plateau/pick_home.py`。使い方(例):
  `python3 -I tools/plateau/pick_home.py ~/work/daily-flight-on-space-colony-data/plateau/cities/<都市>/bldg_strip --terrain <都市> --pick 1 --write`
  (今回 kurashiki2 は 1 番を書いた。ユーザーが実機で、窓の向き・高さが中心になっていると確認 OK、2026-11-17)
  → ゲーム内の選択モードを実装した(2026-11-17。☰ メニューの「ホームを選ぶ」。
  `terrain-godot.md` の「ホームの選択モード」。実機確認は `pending-checks.md`)
  → LOD1 含め選択する必要があるので、ゲーム中でホームを選択できるようにしたい。
  ホーム選定モードでは右クリックや特定のキーとの組み合わせで建物を選択出来、選択した建物での
  窓方向設定シミュレーション後決定する。そしてゲーム初期状態では無条件に現在の設定を初期値、
  リセット時の値として持っておく(そうしないと初期時はホームが無いと警告が出る)
  また、建物の任意の階数、任意の向きを指定できるようにすることで景観シミュレータとしても使える。

# 作業結果

```sh
$ python3 tools/city.py init kurashiki2 倉敷市
1. 3D都市モデル（Project PLATEAU）倉敷市（2024年度）  (plateau-33202-kurashiki-shi-2024)
     CityGML（v4）: https://assets.cms.plateau.reearth.io/assets/02/12130c-8b20-4a9f-a686-77d18db6bac0/33202_kurashiki-shi_city_2024_citygml_1_op.zip

候補を選んで、--pick N を付けて、もう一度実行する
```

```sh
$ python3 tools/city.py init kurashiki2 倉敷市 --pick 1
1. 3D都市モデル（Project PLATEAU）倉敷市（2024年度）  (plateau-33202-kurashiki-shi-2024)
     CityGML（v4）: https://assets.cms.plateau.reearth.io/assets/02/12130c-8b20-4a9f-a686-77d18db6bac0/33202_kurashiki-shi_city_2024_citygml_1_op.zip
作った: ~/work/daily-flight-on-space-colony/tools/plateau/cities/kurashiki2.json
次: python3 tools/city.py kurashiki2 doctor
  ライセンス: plateau-33202-kurashiki-shi-2024 のデータセットページで、利用条件を 確かめ、INQUIRY-LICENSE.md の表と CREDITS.md に行を足す
```

```sh
$ python3 tools/city.py kurashiki2 doctor

== kurashiki2(倉敷市 2024 年度)
  地形: std 25 ファイル(メッシュ桁数 {6: 25}。解凍後 9.0 GB)/ lod3 0 ファイル(解凍後 0.0 GB)
  建物: 115 ファイル(解凍後 1.0 GB)。LOD2 のテクスチャ(appearance)があるメッシュ: 3
  建物 GML の標本 2 ファイル: {'lod0RoofEdge': 1245, 'lod0FootPrint': 0, 'lod1Solid': 1245, 'lod2Solid': 0, 'measuredHeight': 2490}
  注意: 標本に lod2Solid が無い(LOD2 の形状が無い、または標本の外にある。--samples N で標本を増やす)

(計画がまだ無いので、取得量の見積もりは、計画を作ってから doctor をもう一度)

doctor: 問題なし
```

```sh
$ python3 tools/city.py kurashiki2 coverage
[coverage] 実行

$ python3 -I tools/plateau/cut_coverage.py ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/coverage.json kurashiki2=https://assets.cms.plateau.reearth.io/assets/02/12130c-8b20-4a9f-a686-77d18db6bac0/33202_kurashiki-shi_city_2024_citygml_1_op.zip
kurashiki2: 建物メッシュ 115、LOD2(appearance あり)3、地形 10
保存: ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/coverage.json
  (1 秒)
[coverage] 完了(1 秒)
```

```sh
$ python3 tools/city.py kurashiki2 plan

$ python3 -I tools/plateau/cut_planner.py ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/planner.html --land kurashiki2 --coverage ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/coverage.json
計画ツール: 目印 0、いまの切り出し 0 片、LOD2 の点 0、提案の帯: 方位 180°、中心 34.5952, 133.7812 → ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/planner.html
  (0 秒)

ブラウザで、帯の位置・方位・長さを決める。「保存して終了」で、~/work/daily-flight-on-space-colony/tools/plateau/plans/kurashiki2_cut_plan.json へ保存して止まる(続き: python3 tools/city.py kurashiki2 terrain)。
決めずに止めるときは「保存せずに中断」(終了コード 2。保存したものは無い)。
地図を配っている: http://127.0.0.1:38860/
  保存先: ~/work/daily-flight-on-space-colony/tools/plateau/plans
  止めるのは、ページの「保存せずに中断」「保存して終了」ボタン、または Ctrl-C
保存した: ~/work/daily-flight-on-space-colony/tools/plateau/plans/kurashiki2_cut_plan.json
終了した: 保存して止めた(kurashiki2_cut_plan.json)。
計画: ~/work/daily-flight-on-space-colony/tools/plateau/plans/kurashiki2_cut_plan.json
  次: python3 tools/city.py kurashiki2 doctor(取得量の見積もり)→ terrain
```

```sh
$ python3 tools/city.py kurashiki2 suggest
計画の帯: 区間 1、今の設定の都市の地形メッシュがかかる帯の割合: 61 %(メッシュの名前の位置による目安。海・市域の外の空白は分からない)
  (市境のメッシュは、隣の市のデータにも入っているので、「新規下限」は、今の設定の市のメッシュの外にある分だけ = 下限)
索引の作成日: 2026-11-14T23:12:29+09:00(307 件)

状態   コード    都市         年度(版)         地形     建物  LOD2    取得(圧縮)     帯の%    新規下限%  注意
設定   33202  倉敷市        2024(v4)      9     60     3    0.25GB      61        0
候補   33100  岡山市        2025(v5)      9     87     9    0.30GB      82       39
候補   33423  早島町        2024(v4)      1     13     8    0.02GB      40        0
候補   33211  備前市        2023(v4)      1      0     0    0.01GB       0        0  帯に建物なし

足す候補(その市の地形メッシュが、帯にかかる割合の大きい順):
  python3 tools/city.py kurashiki2 add 33100      # 岡山市 +82 %
  python3 tools/city.py kurashiki2 add 33423      # 早島町 +40 %

まとめて足す(上の候補すべて):
  python3 tools/city.py kurashiki2 add 33100 33423

```

```sh
$ python3 tools/city.py kurashiki2 add 33100 33423
足した: 33100 岡山市(2025 年度 v5)→ ~/work/daily-flight-on-space-colony/tools/plateau/cities/kurashiki2.json の datasets(dem = std)
  ライセンス: https://www.geospatial.jp/ckan/dataset/plateau-33100-okayama-shi-2025 で利用条件を確かめ、INQUIRY-LICENSE.md の表と CREDITS.md に行を足す(check が CREDITS.md を検査する)
足した: 33423 早島町(2024 年度 v4)→ ~/work/daily-flight-on-space-colony/tools/plateau/cities/kurashiki2.json の datasets(dem = std)
  ライセンス: https://www.geospatial.jp/ckan/dataset/plateau-33423-hayashima-cho-2024 で利用条件を確かめ、INQUIRY-LICENSE.md の表と CREDITS.md に行を足す(check が CREDITS.md を検査する)
足した都市: 2 件。次: python3 tools/city.py kurashiki2 coverage(範囲を取り直す)→ terrain 以降
```

```sh
$ python3 -I tools/plateau/cut_coverage.py ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/coverage.json kurashiki2=https://assets.cms.plateau.reearth.io/assets/02/12130c-8b20-4a9f-a686-77d18db6bac0/33202_kurashiki-shi_city_2024_citygml_1_op.zip okayama=https://assets.cms.plateau.reearth.io/assets/0a/984fc5-6af6-4a7c-9188-d825eea4a17f/33100_okayama-shi_city_2025_citygml_1_op.zip hayashima=https://assets.cms.plateau.reearth.io/assets/ca/0a8d95-7921-4a9d-a596-be9cd98c561f/33423_hayashima-cho_city_2024_citygml_1_op.zip
kurashiki2: 建物メッシュ 115、LOD2(appearance あり)3、地形 10
okayama: 建物メッシュ 815、LOD2(appearance あり)9、地形 18
hayashima: 建物メッシュ 15、LOD2(appearance あり)8、地形 1
保存: ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/coverage.json
  (3 秒)
[coverage] 完了(3 秒)
```

```sh
$ python3 tools/city.py kurashiki2 plan

$ python3 -I tools/plateau/cut_planner.py ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/planner.html --land kurashiki2 --coverage ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/coverage.json --plan ~/work/daily-flight-on-space-colony/tools/plateau/plans/kurashiki2_cut_plan.json
計画ツール: 目印 0、いまの切り出し 0 片、LOD2 の点 0、提案の帯: 方位 62°、中心 34.6259, 133.8430 → ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/planner.html
  (0 秒)

ブラウザで、帯の位置・方位・長さを決める。「保存して終了」で、~/work/daily-flight-on-space-colony/tools/plateau/plans/kurashiki2_cut_plan.json へ保存して止まる(続き: python3 tools/city.py kurashiki2 terrain)。
決めずに止めるときは「保存せずに中断」(終了コード 2。保存したものは無い)。
地図を配っている: http://127.0.0.1:38860/
  保存先: ~/work/daily-flight-on-space-colony/tools/plateau/plans
  止めるのは、ページの「保存せずに中断」「保存して終了」ボタン、または Ctrl-C
保存した: ~/work/daily-flight-on-space-colony/tools/plateau/plans/kurashiki2_cut_plan.json
保存した: ~/work/daily-flight-on-space-colony/tools/plateau/plans/kurashiki2_cut_plan.json
終了した: 保存して止めた(kurashiki2_cut_plan.json)。
計画: ~/work/daily-flight-on-space-colony/tools/plateau/plans/kurashiki2_cut_plan.json
  次: python3 tools/city.py kurashiki2 doctor(取得量の見積もり)→ terrain
```

```sh
$ python3 tools/city.py kurashiki2 doctor

== kurashiki2(倉敷市 2024 年度)
  地形: std 25 ファイル(メッシュ桁数 {6: 25}。解凍後 9.0 GB)/ lod3 0 ファイル(解凍後 0.0 GB)
  建物: 115 ファイル(解凍後 1.0 GB)。LOD2 のテクスチャ(appearance)があるメッシュ: 3
  建物 GML の標本 2 ファイル: {'lod0RoofEdge': 1245, 'lod0FootPrint': 0, 'lod1Solid': 1245, 'lod2Solid': 0, 'measuredHeight': 2490}
  注意: 標本に lod2Solid が無い(LOD2 の形状が無い、または標本の外にある。--samples N で標本を増やす)

== okayama(岡山市 2025 年度)
  地形: std 42 ファイル(メッシュ桁数 {6: 42}。解凍後 20.1 GB)/ lod3 0 ファイル(解凍後 0.0 GB)
  建物: 815 ファイル(解凍後 6.1 GB)。LOD2 のテクスチャ(appearance)があるメッシュ: 9
  建物 GML の標本 2 ファイル: {'lod0RoofEdge': 1257, 'lod0FootPrint': 0, 'lod1Solid': 1257, 'lod2Solid': 0, 'measuredHeight': 2514}
  注意: 標本に lod2Solid が無い(LOD2 の形状が無い、または標本の外にある。--samples N で標本を増やす)

== hayashima(早島町 2024 年度)
  地形: std 1 ファイル(メッシュ桁数 {6: 1}。解凍後 0.4 GB)/ lod3 0 ファイル(解凍後 0.0 GB)
  建物: 15 ファイル(解凍後 0.1 GB)。LOD2 のテクスチャ(appearance)があるメッシュ: 8
  建物 GML の標本 2 ファイル: {'lod0RoofEdge': 1738, 'lod0FootPrint': 0, 'lod1Solid': 1738, 'lod2Solid': 18, 'measuredHeight': 3476}

== 計画の帯にかかる地形ファイルの見積もり(dem_mosaic_multi.py --dry-run)

$ python3 -I tools/plateau/dem_mosaic_multi.py ~/work/daily-flight-on-space-colony/tools/plateau/plans/kurashiki2_cut_plan.json ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/_dry_run kurashiki2=https://assets.cms.plateau.reearth.io/assets/02/12130c-8b20-4a9f-a686-77d18db6bac0/33202_kurashiki-shi_city_2024_citygml_1_op.zip okayama=https://assets.cms.plateau.reearth.io/assets/0a/984fc5-6af6-4a7c-9188-d825eea4a17f/33100_okayama-shi_city_2025_citygml_1_op.zip hayashima=https://assets.cms.plateau.reearth.io/assets/ca/0a8d95-7921-4a9d-a596-be9cd98c561f/33423_hayashima-cho_city_2024_citygml_1_op.zip --dry-run --kind kurashiki2=std --kind okayama=std --kind hayashima=std
kurashiki2: 地形ファイル(種類 std)25 個のうち、帯にかかる 9 個
okayama: 地形ファイル(種類 std)42 個のうち、帯にかかる 11 個
hayashima: 地形ファイル(種類 std)1 個のうち、帯にかかる 1 個
格子: 原点 緯度 20.0°・経度 120.0°、基準緯度 34.75°(110935.98 m/度・91564.92 m/度)
選んだファイル 21 個(キャッシュ済み 0、取得する 21 個。圧縮 0.78 GB・解凍後 10.9 GB)。見積もり: ダウンロード 56 秒 + 解析 174 秒(1 プロセス。並列 3 で割る)
  (2 秒)

doctor: 問題なし
```

```sh
$ python3 tools/city.py kurashiki2 terrain
[terrain] 実行

$ python3 -I tools/plateau/dem_mosaic_multi.py ~/work/daily-flight-on-space-colony/tools/plateau/plans/kurashiki2_cut_plan.json ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/region kurashiki2=https://assets.cms.plateau.reearth.io/assets/02/12130c-8b20-4a9f-a686-77d18db6bac0/33202_kurashiki-shi_city_2024_citygml_1_op.zip okayama=https://assets.cms.plateau.reearth.io/assets/0a/984fc5-6af6-4a7c-9188-d825eea4a17f/33100_okayama-shi_city_2025_citygml_1_op.zip hayashima=https://assets.cms.plateau.reearth.io/assets/ca/0a8d95-7921-4a9d-a596-be9cd98c561f/33423_hayashima-cho_city_2024_citygml_1_op.zip --cell 10.0 --force --kind kurashiki2=std --kind okayama=std --kind hayashima=std
kurashiki2: 地形ファイル(種類 std)25 個のうち、帯にかかる 9 個
okayama: 地形ファイル(種類 std)42 個のうち、帯にかかる 11 個
hayashima: 地形ファイル(種類 std)1 個のうち、帯にかかる 1 個
格子: 原点 緯度 20.0°・経度 120.0°、基準緯度 34.75°(110935.98 m/度・91564.92 m/度)
選んだファイル 21 個(キャッシュ済み 0、取得する 21 個。圧縮 0.78 GB・解凍後 10.9 GB)。見積もり: ダウンロード 56 秒 + 解析 174 秒(1 プロセス。並列 3 で割る)
  [1/21] kurashiki2 513365_dem_6697_55_op.gml: 三角形 1.5 M、20 秒(経過 20 秒、残り 約 402 秒)
  [2/21] kurashiki2 513365_dem_6697_05_op.gml: 三角形 1.2 M、20 秒(経過 21 秒、残り 約 199 秒)
  [3/21] kurashiki2 513366_dem_6697_50_op.gml: 三角形 1.7 M、23 秒(経過 23 秒、残り 約 141 秒)
  [4/21] kurashiki2 513376_dem_6697_05_op.gml: 三角形 0.6 M、5 秒(経過 28 秒、残り 約 120 秒)
  [5/21] kurashiki2 513376_dem_6697_00_op.gml: 三角形 1.7 M、13 秒(経過 34 秒、残り 約 110 秒)
  [6/21] kurashiki2 513375_dem_6697_05_op.gml: 三角形 1.6 M、16 秒(経過 36 秒、残り 約 91 秒)
  [7/21] kurashiki2 523306_dem_6697_op.gml: 三角形 0.2 M、2 秒(経過 39 秒、残り 約 77 秒)
  [8/21] kurashiki2 513376_dem_6697_50_op.gml: 三角形 1.2 M、12 秒(経過 40 秒、残り 約 65 秒)
  [9/21] kurashiki2 513376_dem_6697_55_op.gml: 三角形 0.8 M、8 秒(経過 42 秒、残り 約 56 秒)
  [10/21] okayama 513377_dem_6697_00_op.gml: 三角形 1.7 M、15 秒(経過 58 秒、残り 約 64 秒)
  [11/21] okayama 513366_dem_6697_op.gml: 三角形 2.2 M、23 秒(経過 62 秒、残り 約 56 秒)
  [12/21] okayama 513376_dem_6697_op.gml: 三角形 2.8 M、29 秒(経過 70 秒、残り 約 53 秒)
  [13/21] okayama 513377_dem_6697_50_op.gml: 三角形 1.7 M、15 秒(経過 73 秒、残り 約 45 秒)
  [14/21] okayama 513377_dem_6697_55_op.gml: 三角形 1.6 M、37 秒(経過 99 秒、残り 約 49 秒)
  [15/21] okayama 523307_dem_6697_00_op.gml: 三角形 1.7 M、34 秒(経過 107 秒、残り 約 43 秒)
  [16/21] okayama 523306_dem_6697_05_op.gml: 三角形 1.7 M、37 秒(経過 108 秒、残り 約 34 秒)
  [17/21] okayama 523307_dem_6697_05_op.gml: 三角形 1.7 M、19 秒(経過 118 秒、残り 約 28 秒)
  [18/21] okayama 523307_dem_6697_55_op.gml: 三角形 1.5 M、25 秒(経過 132 秒、残り 約 22 秒)
  [19/21] okayama 523400_dem_6697_00_op.gml: 三角形 1.7 M、32 秒(経過 140 秒、残り 約 15 秒)
  [20/21] hayashima 513376_dem_6697.gml: 三角形 1.1 M、11 秒(経過 144 秒、残り 約 7 秒)
  [21/21] okayama 523400_dem_6697_50_op.gml: 三角形 1.5 M、29 秒(経過 147 秒、残り 約 0 秒)
地域格子: 北緯 34.5000〜34.7500、東経 133.6875〜134.0625 → 2774 x 3435 升(10 m)
{
 "rows": 2774,
 "cols": 3435,
 "cell_m": 10.0,
 "triangles": 31246933,
 "mask_true_fraction": 0.47701027108658167,
 "h_min": -6.406748145663495,
 "h_max": 499.0050000264049
}
保存: ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/region
  (155 秒)
[terrain] 完了(155 秒)
```

```sh
$ python3 tools/city.py kurashiki2 strip
[strip] 実行

$ python3 -I tools/plateau/strip_segments.py ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/region ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/strip --plan ~/work/daily-flight-on-space-colony/tools/plateau/plans/kurashiki2_cut_plan.json --mapping cylinder --zero auto:60 --sector 0 --force
高度 0 = 標高 4.7 m(全区間の範囲の標高の 60% 点)
区間 0: 中心 (34.64260, 133.87480)、向き 60.0°、長さ 30.0 km、軸方向 -15.0〜15.0 km
小さな孤島(1000 セル未満)を 14 個取り除いた
{
 "covered_fraction": 0.9928195329087048,
 "cut_fraction_of_covered": 0.5997031765244281,
 "h_max_m": 241.31271362304688,
 "lake_cells": 0,
 "river_cells": 0,
 "covered_axial_range_km": [
  -15.0,
  15.0
 ],
 "segment_covered_fraction": [
  0.9928195329087048
 ],
 "segment_h_max_m": [
  241.31271362304688
 ]
}
保存: ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/strip
  (2 秒)
[strip] 完了(2 秒)
```

```sh
$ python3 tools/city.py kurashiki2 bldg
[bldg] 実行

$ python3 -I tools/plateau/bldg_fetch.py --plan ~/work/daily-flight-on-space-colony/tools/plateau/plans/kurashiki2_cut_plan.json https://assets.cms.plateau.reearth.io/assets/02/12130c-8b20-4a9f-a686-77d18db6bac0/33202_kurashiki-shi_city_2024_citygml_1_op.zip ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/bldg_raw_30e5eb6f52 --prefix kurashiki2 --cache ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/gml_cache
建物の GML 54 ファイル(新しく取得 667 MB)を保存: ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/bldg_raw_30e5eb6f52(接頭辞 'kurashiki2')
  (8 秒)

$ python3 -I tools/plateau/bldg_fetch.py --plan ~/work/daily-flight-on-space-colony/tools/plateau/plans/kurashiki2_cut_plan.json https://assets.cms.plateau.reearth.io/assets/0a/984fc5-6af6-4a7c-9188-d825eea4a17f/33100_okayama-shi_city_2025_citygml_1_op.zip ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/bldg_raw_30e5eb6f52 --prefix okayama --cache ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/gml_cache
建物の GML 100 ファイル(新しく取得 2386 MB)を保存: ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/bldg_raw_30e5eb6f52(接頭辞 'okayama')
  (49 秒)

$ python3 -I tools/plateau/bldg_fetch.py --plan ~/work/daily-flight-on-space-colony/tools/plateau/plans/kurashiki2_cut_plan.json https://assets.cms.plateau.reearth.io/assets/ca/0a8d95-7921-4a9d-a596-be9cd98c561f/33423_hayashima-cho_city_2024_citygml_1_op.zip ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/bldg_raw_30e5eb6f52 --prefix hayashima --cache ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/gml_cache
建物の GML 13 ファイル(新しく取得 86 MB)を保存: ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/bldg_raw_30e5eb6f52(接頭辞 'hayashima')
  (15 秒)

$ python3 -I tools/plateau/bldg_to_strip.py ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/region ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/strip ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/bldg_raw_30e5eb6f52 ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/bldg_strip --max-spread 15.0 --min-side 10.0 --min-height 12.0 --force --allow-cut
建物 GML 167 ファイル、帯 向き 60.0°、高度 0 = 標高 4.7 m
建物 251718 棟 → 置く 4541 棟
  省く outside  62497
  省く nocover  1
  省く cut      0
  省く water    0
  省く slope    1
  省く small    184678
  省く bad      0
保存: ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/bldg_strip
  (177 秒)
[bldg] 完了(249 秒)
```

```sh
$ python3 tools/city.py kurashiki2 photo
[photo] 実行

$ python3 -I tools/gsi/photo_fetch.py ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/strip ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/region --zoom 16
必要なタイル(ズーム 16): 461 枚、親(ズーム 14): 45 個、年: 2026〜2007
  [50/461] リクエスト 24 回。種類別: {'nendophoto2024': 50}
  [100/461] リクエスト 26 回。種類別: {'nendophoto2024': 100}
  [150/461] リクエスト 38 回。種類別: {'nendophoto2024': 150}
  [200/461] リクエスト 95 回。種類別: {'nendophoto2024': 200}
  [250/461] リクエスト 196 回。種類別: {'nendophoto2020': 21, 'nendophoto2024': 229}
  [300/461] リクエスト 274 回。種類別: {'nendophoto2020': 71, 'nendophoto2024': 229}
  [350/461] リクエスト 376 回。種類別: {'nendophoto2020': 120, 'nendophoto2021': 1, 'nendophoto2024': 229}
  [400/461] リクエスト 453 回。種類別: {'nendophoto2018': 1, 'nendophoto2020': 169, 'nendophoto2021': 1, 'nendophoto2024': 229}
  [450/461] リクエスト 553 回。種類別: {'nendophoto2018': 14, 'nendophoto2020': 206, 'nendophoto2021': 1, 'nendophoto2024': 229}
  [461/461] リクエスト 573 回。種類別: {'nendophoto2018': 14, 'nendophoto2020': 217, 'nendophoto2021': 1, 'nendophoto2024': 229}
完了。種類別(None = 写真なし): {'nendophoto2018': 14, 'nendophoto2020': 217, 'nendophoto2021': 1, 'nendophoto2024': 229}
  (165 秒)

$ python3 -I tools/gsi/photo_bake.py ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/strip ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/region --name kurashiki2 --cell 2 --zoom 16
{
 "bake_id": 18,
 "name": "kurashiki2",
 "size": [
  15000,
  1571
 ],
 "cell_m": 2.0,
 "zoom": 16,
 "textured_fraction": 0.9928302567366858,
 "covered_fraction": 0.9928313600678973,
 "sources": [
  {
   "role": "fill",
   "source_id": "seamlessphoto",
   "year": null,
   "tiles": 9,
   "texels": 161522
  },
  {
   "role": "main",
   "source_id": "nendophoto2024",
   "year": 2024,
   "tiles": 230,
   "texels": 11707641
  },
  {
   "role": "main",
   "source_id": "nendophoto2021",
   "year": 2021,
   "tiles": 1,
   "texels": 4692
  },
  {
   "role": "main",
   "source_id": "nendophoto2020",
   "year": 2020,
   "tiles": 217,
   "texels": 10970576
  },
  {
   "role": "main",
   "source_id": "nendophoto2018",
   "year": 2018,
   "tiles": 14,
   "texels": 551614
  }
 ],
 "database": "tools/gsi/provenance.sqlite",
 "orientation": "横 = 軸方向(左端 = x = -15 km)、縦 = 角度(上端 = セクタの中心から -30°)。α = 0: 写真なし",
 "credit": "国土地理院ウェブサイト 地理院タイル(https://maps.gsi.go.jp/development/ichiran.html)",
 "baked_at": "2026-11-16T20:33:07+09:00"
}
保存: ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/strip/photo.webp(7.3 MB)
  (78 秒)
[photo] 完了(244 秒)
```

```sh
$ python3 tools/city.py kurashiki2 lod2-map

$ python3 -I tools/plateau/lod2_map.py ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/bldg_raw_30e5eb6f52 ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/bldg_strip ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/lod2_map.html --land kurashiki2
新しい候補 1263 棟に、続きの番号を振った(No.1〜1263)
建物 4541(LOD2 名前つき 79、名前なし 1184、参考 3278)→ ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/lod2_map.html
  (54 秒)

ブラウザで、LOD2 の建物を選ぶ。「保存して終了」で、~/work/daily-flight-on-space-colony/tools/plateau/plans/kurashiki2_lod2_picks.json へ保存して止まる(続き: python3 tools/city.py kurashiki2 bldg(足切りの例外を反映)→ lod2)。
決めずに止めるときは「保存せずに中断」(終了コード 2)。
地図を配っている: http://127.0.0.1:38860/
  保存先: ~/work/daily-flight-on-space-colony/tools/plateau/plans
  止めるのは、ページの「保存せずに中断」「保存して終了」ボタン、または Ctrl-C
保存した: ~/work/daily-flight-on-space-colony/tools/plateau/plans/kurashiki2_lod2_picks.json
終了した: 保存して止めた(kurashiki2_lod2_picks.json)。
```

```sh
$ python3 tools/city.py kurashiki2 bldg
[bldg] 実行

$ python3 -I tools/plateau/bldg_fetch.py --plan ~/work/daily-flight-on-space-colony/tools/plateau/plans/kurashiki2_cut_plan.json https://assets.cms.plateau.reearth.io/assets/02/12130c-8b20-4a9f-a686-77d18db6bac0/33202_kurashiki-shi_city_2024_citygml_1_op.zip ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/bldg_raw_30e5eb6f52 --prefix kurashiki2 --cache ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/gml_cache
建物の GML 54 ファイル(新しく取得 0 MB)を保存: ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/bldg_raw_30e5eb6f52(接頭辞 'kurashiki2')
  (1 秒)

$ python3 -I tools/plateau/bldg_fetch.py --plan ~/work/daily-flight-on-space-colony/tools/plateau/plans/kurashiki2_cut_plan.json https://assets.cms.plateau.reearth.io/assets/0a/984fc5-6af6-4a7c-9188-d825eea4a17f/33100_okayama-shi_city_2025_citygml_1_op.zip ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/bldg_raw_30e5eb6f52 --prefix okayama --cache ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/gml_cache
建物の GML 100 ファイル(新しく取得 0 MB)を保存: ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/bldg_raw_30e5eb6f52(接頭辞 'okayama')
  (2 秒)

$ python3 -I tools/plateau/bldg_fetch.py --plan ~/work/daily-flight-on-space-colony/tools/plateau/plans/kurashiki2_cut_plan.json https://assets.cms.plateau.reearth.io/assets/ca/0a8d95-7921-4a9d-a596-be9cd98c561f/33423_hayashima-cho_city_2024_citygml_1_op.zip ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/bldg_raw_30e5eb6f52 --prefix hayashima --cache ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/gml_cache
建物の GML 13 ファイル(新しく取得 0 MB)を保存: ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/bldg_raw_30e5eb6f52(接頭辞 'hayashima')
  (6 秒)

$ python3 -I tools/plateau/bldg_to_strip.py ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/region ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/strip ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/bldg_raw_30e5eb6f52 ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/bldg_strip --max-spread 15.0 --min-side 10.0 --min-height 12.0 --force --allow-cut --force-include ~/work/daily-flight-on-space-colony/tools/plateau/plans/kurashiki2_lod2_picks.json
建物 GML 167 ファイル、帯 向き 60.0°、高度 0 = 標高 4.7 m
建物 251718 棟 → 置く 4541 棟
  省く outside  62497
  省く nocover  1
  省く cut      0
  省く water    0
  省く slope    1
  省く small    184678
  省く bad      0
保存: ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/bldg_strip
  (181 秒)
[bldg] 完了(191 秒)
```

```sh
$ python3 tools/city.py kurashiki2 lod2
[lod2] 実行

$ python3 -I tools/plateau/lod2_to_strip.py ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/region ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/strip ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/bldg_raw_30e5eb6f52 ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/bldg_strip ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/lod2 --picks ~/work/daily-flight-on-space-colony/tools/plateau/plans/kurashiki2_lod2_picks.json --max-texture 1024 --skip-missing --force --zip kurashiki2=https://assets.cms.plateau.reearth.io/assets/02/12130c-8b20-4a9f-a686-77d18db6bac0/33202_kurashiki-shi_city_2024_citygml_1_op.zip --zip okayama=https://assets.cms.plateau.reearth.io/assets/0a/984fc5-6af6-4a7c-9188-d825eea4a17f/33100_okayama-shi_city_2025_citygml_1_op.zip --zip hayashima=https://assets.cms.plateau.reearth.io/assets/ca/0a8d95-7921-4a9d-a596-be9cd98c561f/33423_hayashima-cho_city_2024_citygml_1_op.zip
中西歯科医院: 行 1359、三角形 48、画像 ['kurashiki2/tex0001.jpg']、屋根の法線が上向き 15/15
bldg_d05f4535-4f3d-4cae-948e-a93c35e4f22b: 行 1360、三角形 42、画像 ['kurashiki2/tex0002.jpg']、屋根の法線が上向き 11/11
bldg_fd87a7bf-34c0-4a1b-bc7f-84f71f1cd379: 行 1361、三角形 70、画像 ['kurashiki2/tex0003.jpg']、屋根の法線が上向き 15/15
bldg_c14631d9-5980-4c50-8320-46d0046ba0b2: 行 1362、三角形 94、画像 ['kurashiki2/tex0004.jpg']、屋根の法線が上向き 18/18
bldg_395ee392-0e68-4b55-b686-24908a067f98: 行 1363、三角形 344、画像 ['kurashiki2/tex0005.jpg']、屋根の法線が上向き 93/93
bldg_54a8436d-af87-4da9-81ba-046dec1ed619: 行 1364、三角形 160、画像 ['kurashiki2/tex0006.jpg']、屋根の法線が上向き 59/59
bldg_78f743b7-12db-4ad3-b15b-020df518b7a5: 行 1365、三角形 184、画像 ['kurashiki2/tex0007.jpg']、屋根の法線が上向き 62/62
bldg_e6cc1cb2-a1cd-4662-a7f7-9fc806d1a725: 行 1366、三角形 52、画像 ['kurashiki2/tex0008.jpg']、屋根の法線が上向き 14/14
bldg_0e46bab7-0aad-49bb-b612-f69a426e8655: 行 1367、三角形 108、画像 ['kurashiki2/tex0009.jpg']、屋根の法線が上向き 35/35
手ひねり、絵付体験(愛美工房): 行 1368、三角形 552、画像 ['kurashiki2/tex0010.jpg']、屋根の法線が上向き 264/264
bldg_bba45ff2-b5a9-430a-8b9f-413914921a0d: 行 1369、三角形 74、画像 ['kurashiki2/tex0011.jpg']、屋根の法線が上向き 29/29
bldg_f29fcfac-a91c-4e35-8190-8b17d6ab7b54: 行 1370、三角形 150、画像 ['kurashiki2/tex0012.jpg']、屋根の法線が上向き 61/61
bldg_fa162046-c4aa-4a85-9e83-7c3887e45a69: 行 1371、三角形 116、画像 ['kurashiki2/tex0013.jpg']、屋根の法線が上向き 32/32
bldg_5d8a148f-f99a-480f-a763-d89afbe188c9: 行 1372、三角形 60、画像 ['kurashiki2/tex0014.jpg']、屋根の法線が上向き 18/18
bldg_2f57e4d1-b470-42dd-80a3-4b7626238461: 行 1373、三角形 330、画像 ['kurashiki2/tex0015.jpg']、屋根の法線が上向き 113/113
倉敷市立美術館: 行 1374、三角形 152、画像 ['kurashiki2/tex0016.jpg']、屋根の法線が上向き 45/45
大原美術館: 行 1375、三角形 186、画像 ['kurashiki2/tex0017.jpg']、屋根の法線が上向き 53/53
bldg_c2e2c670-23d6-4d0e-9d77-229b0e53955c: 行 1376、三角形 44、画像 ['kurashiki2/tex0018.jpg']、屋根の法線が上向き 12/12
bldg_4454be9b-0bf1-4149-931a-6fcd0cebe31f: 行 1377、三角形 78、画像 ['kurashiki2/tex0019.jpg']、屋根の法線が上向き 20/20
bldg_567fd703-29cc-40a5-b364-0d06eed4b58d: 行 1378、三角形 36、画像 ['kurashiki2/tex0020.jpg']、屋根の法線が上向き 8/8
bldg_8c27cbaa-b142-4784-99e7-290409faecaf: 行 1379、三角形 138、画像 ['kurashiki2/tex0021.jpg']、屋根の法線が上向き 41/41
bldg_b2437f58-757e-40e7-9676-da7eca7c35c0: 行 1380、三角形 136、画像 ['kurashiki2/tex0022.jpg']、屋根の法線が上向き 28/28
警告: bldg_2ee6a222-30ec-4d89-b132-a3a2d572745e: 三角形分割で、退化した頂点を 6 個捨てた(面に欠けがあるかもしれない)
bldg_2ee6a222-30ec-4d89-b132-a3a2d572745e: 行 1381、三角形 190、画像 ['kurashiki2/tex0023.jpg']、屋根の法線が上向き 55/55
bldg_b201ca05-eabe-4b84-9201-753f3a02bd44: 行 1382、三角形 92、画像 ['kurashiki2/tex0024.jpg']、屋根の法線が上向き 22/22
bldg_fea08413-5177-46eb-861a-ba25314887e0: 行 1383、三角形 72、画像 ['kurashiki2/tex0025.jpg']、屋根の法線が上向き 20/20
bldg_3aac1575-7995-4389-a2f9-2faa0251b57a: 行 1384、三角形 200、画像 ['', 'kurashiki2/tex0026.jpg']、屋根の法線が上向き 62/62
bldg_9541c4e4-fdfb-4241-976c-308765a391a4: 行 1385、三角形 190、画像 ['kurashiki2/tex0027.jpg']、屋根の法線が上向き 49/49
bldg_8475430c-13d5-4a39-9110-c77a998e8d5e: 行 1386、三角形 150、画像 ['kurashiki2/tex0028.jpg']、屋根の法線が上向き 43/43
林源十郎商店: 行 1387、三角形 166、画像 ['kurashiki2/tex0029.jpg']、屋根の法線が上向き 35/35
bldg_997e4187-82eb-432d-92a6-308f3f3d9bbc: 行 1388、三角形 60、画像 ['kurashiki2/tex0030.jpg']、屋根の法線が上向き 14/14
bldg_6d27c9b3-7d25-4831-a3a0-a90ce52da553: 行 1389、三角形 454、画像 ['kurashiki2/tex0031.jpg']、屋根の法線が上向き 144/144
bldg_e2facfe3-f619-4c49-9bd0-fc6a49c0181b: 行 1391、三角形 128、画像 ['kurashiki2/tex0032.jpg']、屋根の法線が上向き 34/34
倉敷市民交流施設あちてらす: 行 1392、三角形 312、画像 ['kurashiki2/tex0033.jpg']、屋根の法線が上向き 93/93
bldg_01bcc878-c336-4798-90a0-1b740e52828e: 行 1512、三角形 112、画像 ['kurashiki2/tex0034.jpg']、屋根の法線が上向き 43/43
bldg_0a3395b7-ae86-4638-ae1e-675f40f55168: 行 1513、三角形 154、画像 ['kurashiki2/tex0035.jpg']、屋根の法線が上向き 65/65
bldg_3ddd392f-406a-47b5-8d15-0fd0a4d2b08e: 行 1515、三角形 40、画像 ['kurashiki2/tex0036.jpg']、屋根の法線が上向き 10/10
bldg_8a2a49d6-389a-4dd8-9328-b63e24284cb2: 行 1516、三角形 40、画像 ['kurashiki2/tex0037.jpg']、屋根の法線が上向き 14/14
bldg_b1f1f59b-e61e-4005-8781-7f02817654f6: 行 1517、三角形 68、画像 ['kurashiki2/tex0038.jpg']、屋根の法線が上向き 22/22
bldg_9ed8f492-a2e8-41ba-a1aa-b24387d9f45a: 行 1518、三角形 80、画像 ['kurashiki2/tex0039.jpg']、屋根の法線が上向き 22/22
bldg_2529ea4f-8dea-4af8-9c81-5aa5525a1d7a: 行 1519、三角形 78、画像 ['kurashiki2/tex0040.jpg']、屋根の法線が上向き 21/21
bldg_10ad1d2a-d3e8-4cd1-90d6-d37d30759774: 行 1520、三角形 440、画像 ['kurashiki2/tex0041.jpg']、屋根の法線が上向き 196/196
bldg_246eea7a-b37f-4221-b141-35604c94f0b0: 行 1521、三角形 56、画像 ['kurashiki2/tex0042.jpg']、屋根の法線が上向き 12/12
bldg_aaf03172-483b-4168-a3e3-6f409dca7f29: 行 1522、三角形 30、画像 ['kurashiki2/tex0043.jpg']、屋根の法線が上向き 7/7
bldg_92fa42ca-9133-4eb8-b627-26826b09ade2: 行 1523、三角形 48、画像 ['kurashiki2/tex0044.jpg']、屋根の法線が上向き 12/12
bldg_236ea9e8-966a-4df9-b6cb-95fc765923d8: 行 1524、三角形 88、画像 ['kurashiki2/tex0045.jpg', 'kurashiki2/tex0046.jpg']、屋根の法線が上向き 21/21
警告: bldg_ccde2721-7019-4b4a-8569-2341e5fb4e23: 三角形分割で、退化した頂点を 4 個捨てた(面に欠けがあるかもしれない)
bldg_ccde2721-7019-4b4a-8569-2341e5fb4e23: 行 1525、三角形 280、画像 ['kurashiki2/tex0047.jpg']、屋根の法線が上向き 95/96
bldg_3cae3b18-bdbe-4cce-accb-56949ad91f3f: 行 1526、三角形 68、画像 ['kurashiki2/tex0048.jpg']、屋根の法線が上向き 24/24
岡山市役所: 行 2474、三角形 346、画像 ['okayama/tex0001.jpg']、屋根の法線が上向き 146/146
bldg_813814cc-9439-4f94-b840-ddf9e6061992: 行 2482、三角形 142、画像 ['okayama/tex0002.jpg']、屋根の法線が上向き 40/40
bldg_ab02132a-54e7-4898-9cde-59f489993acc: 行 2535、三角形 200、画像 ['okayama/tex0003.jpg']、屋根の法線が上向き 62/62
bldg_85207729-4249-40fa-bbcf-6fbdf8c75ce2: 行 2631、三角形 296、画像 ['okayama/tex0004.jpg']、屋根の法線が上向き 94/94
bldg_f300e1a9-3bfc-4a60-80d2-115c77cfc68e: 行 2690、三角形 422、画像 ['okayama/tex0005.jpg']、屋根の法線が上向き 123/123
bldg_4bc7f169-0ee7-4098-b85b-cff6c0fa7aab: 行 2703、三角形 46、画像 ['okayama/tex0006.jpg']、屋根の法線が上向き 7/7
bldg_dd5469bd-8731-4ca1-a736-2bff09d8f17b: 行 2730、三角形 72、画像 ['okayama/tex0007.jpg']、屋根の法線が上向き 28/28
bldg_6fe08644-96e0-4042-9be6-8c8d1904f071: 行 2763、三角形 376、画像 ['okayama/tex0008.jpg']、屋根の法線が上向き 134/134
岡山第２合同庁舎: 行 3009、三角形 244、画像 ['okayama/tex0009.jpg']、屋根の法線が上向き 77/77
bldg_148ae204-7a30-4f85-8a88-ac8d6645d699: 行 3038、三角形 36、画像 ['okayama/tex0010.jpg']、屋根の法線が上向き 6/6
bldg_4e2bf68e-9a40-43c6-89ee-a83070bbf912: 行 3070、三角形 16、画像 ['okayama/tex0011.jpg']、屋根の法線が上向き 3/3
岡山コンベンションセンター: 行 3126、三角形 714、画像 ['okayama/tex0012.jpg']、屋根の法線が上向き 225/225
ホテルグランヴィア岡山: 行 3137、三角形 564、画像 ['okayama/tex0013.jpg']、屋根の法線が上向き 190/190
bldg_9013440e-d4cd-4637-947b-f0d01211c6fe: 行 3150、三角形 128、画像 ['okayama/tex0014.jpg']、屋根の法線が上向き 35/35
bldg_a9afeea3-f168-4a2d-a924-848e67c6f76c: 行 3189、三角形 326、画像 ['okayama/tex0015.jpg']、屋根の法線が上向き 137/137
イオンモール岡山: 行 3205、三角形 2222、画像 ['okayama/tex0016.jpg']、屋根の法線が上向き 842/842
bldg_c9f7e625-ba88-4f84-8959-02807e631359: 行 3215、三角形 384、画像 ['okayama/tex0017.jpg']、屋根の法線が上向き 136/136
bldg_32ab8d7c-81c6-464c-88bf-89048e280c18: 行 3258、三角形 942、画像 ['okayama/tex0018.jpg']、屋根の法線が上向き 334/334
bldg_c2c7284b-5022-4ea3-9178-eb0430f17131: 行 3270、三角形 80、画像 ['okayama/tex0019.jpg']、屋根の法線が上向き 28/28
bldg_8783b583-597a-4e56-9c95-8bcb3e615f37: 行 3286、三角形 362、画像 ['okayama/tex0020.jpg']、屋根の法線が上向き 138/138
岡山シティミュージアム: 行 3292、三角形 778、画像 ['okayama/tex0021.jpg']、屋根の法線が上向き 336/336
bldg_5705e9f7-087b-48cf-a144-a2bbbded6738: 行 3303、三角形 192、画像 ['okayama/tex0022.jpg']、屋根の法線が上向き 52/52
bldg_a6a655f8-1725-4ea5-82e3-67ff151e96a6: 行 3309、三角形 120、画像 ['okayama/tex0023.jpg']、屋根の法線が上向き 41/41
オリエント美術館: 行 3314、三角形 446、画像 ['okayama/tex0024.jpg']、屋根の法線が上向き 158/160
bldg_b2ea061c-a890-4616-ae3c-79a0e9daa791: 行 3333、三角形 32、画像 ['okayama/tex0025.jpg']、屋根の法線が上向き 10/10
bldg_9865295b-bdf9-474b-9f5c-bd090fbff940: 行 3336、三角形 144、画像 ['okayama/tex0026.jpg']、屋根の法線が上向き 74/74
bldg_64284f9f-2ceb-4e59-9598-a4e257735d50: 行 3340、三角形 262、画像 ['okayama/tex0027.jpg']、屋根の法線が上向き 75/75
bldg_6eaf5c1d-0f1c-41a2-85fd-e0db6b4f373e: 行 3346、三角形 230、画像 ['okayama/tex0028.jpg']、屋根の法線が上向き 93/93
旧内山下小学校: 行 3347、三角形 308、画像 ['okayama/tex0029.jpg']、屋根の法線が上向き 86/86
bldg_8e802039-cf84-436b-a64b-e2a4b12d6b85: 行 3363、三角形 106、画像 ['okayama/tex0030.jpg']、屋根の法線が上向き 39/39
岡山県庁: 行 3374、三角形 474、画像 ['okayama/tex0031.jpg']、屋根の法線が上向き 200/200
bldg_a2f458f4-a762-4738-9b9d-93bcc9e42bea: 行 3376、三角形 200、画像 ['okayama/tex0032.jpg']、屋根の法線が上向き 57/57
bldg_2bfccbf0-c3dd-4113-bd85-3a7bad3cf446: 行 3379、三角形 848、画像 ['okayama/tex0033.jpg']、屋根の法線が上向き 284/284
県立図書館: 行 3408、三角形 246、画像 ['okayama/tex0034.jpg', 'okayama/tex0035.png', 'okayama/tex0036.png', 'okayama/tex0037.png', 'okayama/tex0038.png', 'okayama/tex0039.jpeg', 'okayama/tex0040.png', 'okayama/tex0041.jpeg', 'okayama/tex0042.png', 'okayama/tex0043.jpg']、屋根の法線が上向き 100/100
bldg_c4233742-c5b4-4523-8b2e-3421cee5f4eb: 行 3432、三角形 170、画像 ['okayama/tex0044.jpg']、屋根の法線が上向き 53/53
bldg_0576a141-1b25-43eb-a0d6-e239ac61b394: 行 3436、三角形 126、画像 ['okayama/tex0045.jpg']、屋根の法線が上向き 35/35
bldg_a0a73db8-d6ba-45f4-8d40-cabced2729c5: 行 3448、三角形 178、画像 ['okayama/tex0046.jpg']、屋根の法線が上向き 40/40
bldg_1a43740f-122f-49b8-b766-d803740afe0f: 行 3453、三角形 30、画像 ['okayama/tex0047.jpg']、屋根の法線が上向き 14/14
天満屋岡山本店: 行 3467、三角形 1106、画像 ['okayama/tex0048.jpg']、屋根の法線が上向き 485/486
岡山中央郵便局: 行 3473、三角形 146、画像 ['okayama/tex0049.jpg']、屋根の法線が上向き 61/61
bldg_b88ecfdf-8ea7-4905-8e1d-dd6976341f76: 行 3483、三角形 106、画像 ['okayama/tex0050.jpg', 'okayama/tex0051.jpg', 'okayama/tex0052.jpg', 'okayama/tex0053.jpg', 'okayama/tex0054.jpg', 'okayama/tex0055.jpg', 'okayama/tex0056.jpg', 'okayama/tex0057.jpg', 'okayama/tex0058.jpg', 'okayama/tex0059.jpg', 'okayama/tex0060.jpg', 'okayama/tex0061.jpg', 'okayama/tex0062.jpg']、屋根の法線が上向き 47/47
bldg_a0831821-bb82-4fdb-a359-35dc40a508a8: 行 3488、三角形 58、画像 ['okayama/tex0063.jpg']、屋根の法線が上向き 10/10
bldg_de2c0ec6-9608-4748-a79b-e992ca918ee2: 行 3493、三角形 162、画像 ['okayama/tex0064.jpg']、屋根の法線が上向き 48/48
bldg_0fc12562-b0a4-4815-bed2-8fd80ad14652: 行 3506、三角形 54、画像 ['okayama/tex0065.jpg']、屋根の法線が上向き 12/12
bldg_e6490940-a63d-4842-bba2-344b2bf568cd: 行 3527、三角形 366、画像 ['okayama/tex0066.jpg']、屋根の法線が上向き 128/128
bldg_a363764d-9604-4c07-96c5-eba6cc944aa0: 行 3532、三角形 82、画像 ['okayama/tex0067.jpg']、屋根の法線が上向き 32/32
日本銀行岡山支店: 行 3541、三角形 276、画像 ['okayama/tex0068.jpg']、屋根の法線が上向き 92/92
bldg_bf3d5f35-4f0a-445f-8d29-9509b60e48f4: 行 3551、三角形 146、画像 ['okayama/tex0069.jpg']、屋根の法線が上向き 49/49
bldg_a8fb5908-0598-42c8-889e-3f2e51216e64: 行 3559、三角形 146、画像 ['okayama/tex0070.jpg']、屋根の法線が上向き 36/36
県警察本部: 行 3569、三角形 200、画像 ['okayama/tex0071.jpg']、屋根の法線が上向き 90/90
bldg_809b4ee8-69d3-4f30-b646-ce5bcdeee626: 行 3577、三角形 818、画像 ['okayama/tex0072.jpg']、屋根の法線が上向き 290/290
bldg_052d1761-16ef-4505-a9e8-7920475497da: 行 3591、三角形 52、画像 ['okayama/tex0073.jpg']、屋根の法線が上向き 14/14
岡山シンフォニービル: 行 3593、三角形 824、画像 ['okayama/tex0074.jpg']、屋根の法線が上向き 366/366
川崎医科大学総合医療センター: 行 3598、三角形 380、画像 ['okayama/tex0075.jpg']、屋根の法線が上向き 139/139
bldg_ca4b793a-2a8f-481c-8bba-f61465b54e5b: 行 3981、三角形 1028、画像 ['okayama/tex0076.jpg']、屋根の法線が上向き 650/650
bldg_6c4ea408-af29-4302-bb6d-f45360010d73: 行 3990、三角形 174、画像 ['okayama/tex0077.jpg']、屋根の法線が上向き 66/66
市立岡山中央小学校: 行 3995、三角形 316、画像 ['okayama/tex0078.jpg']、屋根の法線が上向き 115/115
bldg_79d99c60-a1a2-4254-a4ce-9687301ab58a: 行 4003、三角形 70、画像 ['okayama/tex0079.jpg']、屋根の法線が上向き 15/15
県立美術館: 行 4041、三角形 532、画像 ['okayama/tex0080.jpg']、屋根の法線が上向き 153/153
bldg_d5eda214-60b0-46ad-bbd5-5bd433b9fb95: 行 4042、三角形 186、画像 ['okayama/tex0081.jpg']、屋根の法線が上向き 50/50
bldg_de1e0fa4-9f3a-4fe6-931f-67a4b14d54d8: 行 4045、三角形 120、画像 ['okayama/tex0082.jpg']、屋根の法線が上向き 37/37
bldg_7bd152a6-3ac6-4bad-840a-bc97158a4e9b: 行 4057、三角形 208、画像 ['okayama/tex0083.jpg']、屋根の法線が上向き 51/51
私立就実中学校: 行 4058、三角形 136、画像 ['okayama/tex0084.jpg']、屋根の法線が上向き 43/43
bldg_5772bd1d-821e-46b2-a678-772a98facfff: 行 4075、三角形 706、画像 ['okayama/tex0085.jpg']、屋根の法線が上向き 275/275
bldg_fecd4fcf-397c-40b2-bcc5-906554b518e4: 行 4077、三角形 150、画像 ['okayama/tex0086.jpg']、屋根の法線が上向き 40/40
bldg_7b7d3c73-f65f-41f4-9abf-b1ccb6c5cd47: 行 4078、三角形 354、画像 ['okayama/tex0087.jpg']、屋根の法線が上向き 104/104
bldg_a1907a4c-a914-4656-a03f-73c10192ca8e: 行 4079、三角形 196、画像 ['okayama/tex0088.jpg']、屋根の法線が上向き 48/48
bldg_29ac14e5-0084-4ab6-b222-409be28b984a: 行 4082、三角形 140、画像 ['okayama/tex0089.jpg']、屋根の法線が上向き 40/40
私立就実高校: 行 4087、三角形 174、画像 ['okayama/tex0090.jpg']、屋根の法線が上向き 56/56
bldg_b6215d4a-2715-4a0a-8d46-b328f6b02840: 行 4101、三角形 120、画像 ['okayama/tex0091.jpg']、屋根の法線が上向き 25/25
県総合福祉会館: 行 4107、三角形 216、画像 ['okayama/tex0092.jpg']、屋根の法線が上向き 62/62
警告: 三角形分割で、退化した頂点を 10 個捨てた(面に欠けがあるかもしれない)
画像: kurashiki2/tex0001.jpg
  補正: 平均の明るさ 0.63 → 0.77(ガンマ 0.53)、輝度の標準偏差の比 0.72(1 に近いほどディテールが残る)
画像: kurashiki2/tex0001.jpg 126309 バイト
画像: kurashiki2/tex0002.jpg
  補正: 平均の明るさ 0.48 → 0.70(ガンマ 0.45)、輝度の標準偏差の比 0.67(1 に近いほどディテールが残る)
画像: kurashiki2/tex0002.jpg 116950 バイト
画像: kurashiki2/tex0003.jpg
  補正: 平均の明るさ 0.33 → 0.60(ガンマ 0.45)、輝度の標準偏差の比 0.76(1 に近いほどディテールが残る)
画像: kurashiki2/tex0003.jpg 121860 バイト
画像: kurashiki2/tex0004.jpg
  補正: 平均の明るさ 0.54 → 0.74(ガンマ 0.45)、輝度の標準偏差の比 0.67(1 に近いほどディテールが残る)
画像: kurashiki2/tex0004.jpg 143762 バイト
画像: kurashiki2/tex0005.jpg
  補正: 平均の明るさ 0.50 → 0.72(ガンマ 0.45)、輝度の標準偏差の比 0.66(1 に近いほどディテールが残る)
画像: kurashiki2/tex0005.jpg 166716 バイト
画像: kurashiki2/tex0006.jpg
  補正: 平均の明るさ 0.47 → 0.70(ガンマ 0.45)、輝度の標準偏差の比 0.69(1 に近いほどディテールが残る)
画像: kurashiki2/tex0006.jpg 146184 バイト
画像: kurashiki2/tex0007.jpg
  補正: 平均の明るさ 0.48 → 0.71(ガンマ 0.45)、輝度の標準偏差の比 0.67(1 に近いほどディテールが残る)
画像: kurashiki2/tex0007.jpg 155904 バイト
画像: kurashiki2/tex0008.jpg
  補正: 平均の明るさ 0.61 → 0.77(ガンマ 0.50)、輝度の標準偏差の比 0.67(1 に近いほどディテールが残る)
画像: kurashiki2/tex0008.jpg 111100 バイト
画像: kurashiki2/tex0009.jpg
  補正: 平均の明るさ 0.52 → 0.73(ガンマ 0.45)、輝度の標準偏差の比 0.64(1 に近いほどディテールが残る)
画像: kurashiki2/tex0009.jpg 132072 バイト
画像: kurashiki2/tex0010.jpg
  補正: 平均の明るさ 0.45 → 0.68(ガンマ 0.45)、輝度の標準偏差の比 0.69(1 に近いほどディテールが残る)
画像: kurashiki2/tex0010.jpg 173225 バイト
画像: kurashiki2/tex0011.jpg
  補正: 平均の明るさ 0.48 → 0.71(ガンマ 0.45)、輝度の標準偏差の比 0.68(1 に近いほどディテールが残る)
画像: kurashiki2/tex0011.jpg 117167 バイト
画像: kurashiki2/tex0012.jpg
  補正: 平均の明るさ 0.47 → 0.69(ガンマ 0.45)、輝度の標準偏差の比 0.67(1 に近いほどディテールが残る)
画像: kurashiki2/tex0012.jpg 156595 バイト
画像: kurashiki2/tex0013.jpg
  補正: 平均の明るさ 0.54 → 0.74(ガンマ 0.45)、輝度の標準偏差の比 0.65(1 に近いほどディテールが残る)
画像: kurashiki2/tex0013.jpg 148156 バイト
画像: kurashiki2/tex0014.jpg
  補正: 平均の明るさ 0.56 → 0.76(ガンマ 0.45)、輝度の標準偏差の比 0.64(1 に近いほどディテールが残る)
画像: kurashiki2/tex0014.jpg 126625 バイト
画像: kurashiki2/tex0015.jpg
  補正: 平均の明るさ 0.50 → 0.72(ガンマ 0.45)、輝度の標準偏差の比 0.66(1 に近いほどディテールが残る)
画像: kurashiki2/tex0015.jpg 150155 バイト
画像: kurashiki2/tex0016.jpg
  補正: 平均の明るさ 0.57 → 0.76(ガンマ 0.45)、輝度の標準偏差の比 0.65(1 に近いほどディテールが残る)
画像: kurashiki2/tex0016.jpg 146751 バイト
画像: kurashiki2/tex0017.jpg
  補正: 平均の明るさ 0.52 → 0.73(ガンマ 0.45)、輝度の標準偏差の比 0.66(1 に近いほどディテールが残る)
画像: kurashiki2/tex0017.jpg 157911 バイト
画像: kurashiki2/tex0018.jpg
  補正: 平均の明るさ 0.49 → 0.71(ガンマ 0.45)、輝度の標準偏差の比 0.65(1 に近いほどディテールが残る)
画像: kurashiki2/tex0018.jpg 123105 バイト
画像: kurashiki2/tex0019.jpg
  補正: 平均の明るさ 0.53 → 0.74(ガンマ 0.45)、輝度の標準偏差の比 0.64(1 に近いほどディテールが残る)
画像: kurashiki2/tex0019.jpg 132845 バイト
画像: kurashiki2/tex0020.jpg
  補正: 平均の明るさ 0.54 → 0.74(ガンマ 0.45)、輝度の標準偏差の比 0.66(1 に近いほどディテールが残る)
画像: kurashiki2/tex0020.jpg 105684 バイト
画像: kurashiki2/tex0021.jpg
  補正: 平均の明るさ 0.44 → 0.68(ガンマ 0.45)、輝度の標準偏差の比 0.67(1 に近いほどディテールが残る)
画像: kurashiki2/tex0021.jpg 132202 バイト
画像: kurashiki2/tex0022.jpg
  補正: 平均の明るさ 0.47 → 0.69(ガンマ 0.45)、輝度の標準偏差の比 0.68(1 に近いほどディテールが残る)
画像: kurashiki2/tex0022.jpg 155859 バイト
画像: kurashiki2/tex0023.jpg
  補正: 平均の明るさ 0.54 → 0.74(ガンマ 0.45)、輝度の標準偏差の比 0.65(1 に近いほどディテールが残る)
画像: kurashiki2/tex0023.jpg 152103 バイト
画像: kurashiki2/tex0024.jpg
  補正: 平均の明るさ 0.51 → 0.72(ガンマ 0.45)、輝度の標準偏差の比 0.66(1 に近いほどディテールが残る)
画像: kurashiki2/tex0024.jpg 141974 バイト
画像: kurashiki2/tex0025.jpg
  補正: 平均の明るさ 0.46 → 0.69(ガンマ 0.45)、輝度の標準偏差の比 0.69(1 に近いほどディテールが残る)
画像: kurashiki2/tex0025.jpg 110857 バイト
画像: kurashiki2/tex0026.jpg
  補正: 平均の明るさ 0.56 → 0.75(ガンマ 0.45)、輝度の標準偏差の比 0.63(1 に近いほどディテールが残る)
画像: kurashiki2/tex0026.jpg 148640 バイト
画像: kurashiki2/tex0027.jpg
  補正: 平均の明るさ 0.60 → 0.77(ガンマ 0.49)、輝度の標準偏差の比 0.65(1 に近いほどディテールが残る)
画像: kurashiki2/tex0027.jpg 128346 バイト
画像: kurashiki2/tex0028.jpg
  補正: 平均の明るさ 0.58 → 0.77(ガンマ 0.46)、輝度の標準偏差の比 0.63(1 に近いほどディテールが残る)
画像: kurashiki2/tex0028.jpg 130057 バイト
画像: kurashiki2/tex0029.jpg
  補正: 平均の明るさ 0.41 → 0.66(ガンマ 0.45)、輝度の標準偏差の比 0.69(1 に近いほどディテールが残る)
画像: kurashiki2/tex0029.jpg 142336 バイト
画像: kurashiki2/tex0030.jpg
  補正: 平均の明るさ 0.50 → 0.71(ガンマ 0.45)、輝度の標準偏差の比 0.66(1 に近いほどディテールが残る)
画像: kurashiki2/tex0030.jpg 124359 バイト
画像: kurashiki2/tex0031.jpg
  補正: 平均の明るさ 0.63 → 0.76(ガンマ 0.54)、輝度の標準偏差の比 0.70(1 に近いほどディテールが残る)
画像: kurashiki2/tex0031.jpg 195287 バイト
画像: kurashiki2/tex0032.jpg
  補正: 平均の明るさ 0.54 → 0.74(ガンマ 0.45)、輝度の標準偏差の比 0.67(1 に近いほどディテールが残る)
画像: kurashiki2/tex0032.jpg 146709 バイト
画像: kurashiki2/tex0033.jpg
  補正: 平均の明るさ 0.52 → 0.73(ガンマ 0.45)、輝度の標準偏差の比 0.65(1 に近いほどディテールが残る)
画像: kurashiki2/tex0033.jpg 175907 バイト
画像: kurashiki2/tex0034.jpg
  補正: 平均の明るさ 0.54 → 0.74(ガンマ 0.45)、輝度の標準偏差の比 0.67(1 に近いほどディテールが残る)
画像: kurashiki2/tex0034.jpg 155194 バイト
画像: kurashiki2/tex0035.jpg
  補正: 平均の明るさ 0.41 → 0.65(ガンマ 0.45)、輝度の標準偏差の比 0.73(1 に近いほどディテールが残る)
画像: kurashiki2/tex0035.jpg 192685 バイト
画像: kurashiki2/tex0036.jpg
  補正: 平均の明るさ 0.52 → 0.73(ガンマ 0.45)、輝度の標準偏差の比 0.65(1 に近いほどディテールが残る)
画像: kurashiki2/tex0036.jpg 99195 バイト
画像: kurashiki2/tex0037.jpg
  補正: 平均の明るさ 0.44 → 0.68(ガンマ 0.45)、輝度の標準偏差の比 0.66(1 に近いほどディテールが残る)
画像: kurashiki2/tex0037.jpg 117776 バイト
画像: kurashiki2/tex0038.jpg
  補正: 平均の明るさ 0.36 → 0.62(ガンマ 0.45)、輝度の標準偏差の比 0.73(1 に近いほどディテールが残る)
画像: kurashiki2/tex0038.jpg 119379 バイト
画像: kurashiki2/tex0039.jpg
  補正: 平均の明るさ 0.48 → 0.71(ガンマ 0.45)、輝度の標準偏差の比 0.68(1 に近いほどディテールが残る)
画像: kurashiki2/tex0039.jpg 111068 バイト
画像: kurashiki2/tex0040.jpg
  補正: 平均の明るさ 0.48 → 0.70(ガンマ 0.45)、輝度の標準偏差の比 0.68(1 に近いほどディテールが残る)
画像: kurashiki2/tex0040.jpg 139624 バイト
画像: kurashiki2/tex0041.jpg
  補正: 平均の明るさ 0.51 → 0.73(ガンマ 0.45)、輝度の標準偏差の比 0.65(1 に近いほどディテールが残る)
画像: kurashiki2/tex0041.jpg 196369 バイト
画像: kurashiki2/tex0042.jpg
  補正: 平均の明るさ 0.49 → 0.71(ガンマ 0.45)、輝度の標準偏差の比 0.67(1 に近いほどディテールが残る)
画像: kurashiki2/tex0042.jpg 107331 バイト
画像: kurashiki2/tex0043.jpg
  補正: 平均の明るさ 0.48 → 0.70(ガンマ 0.45)、輝度の標準偏差の比 0.69(1 に近いほどディテールが残る)
画像: kurashiki2/tex0043.jpg 107101 バイト
画像: kurashiki2/tex0044.jpg
  補正: 平均の明るさ 0.53 → 0.74(ガンマ 0.45)、輝度の標準偏差の比 0.62(1 に近いほどディテールが残る)
画像: kurashiki2/tex0044.jpg 116951 バイト
画像: kurashiki2/tex0045.jpg
  補正: 平均の明るさ 0.48 → 0.70(ガンマ 0.45)、輝度の標準偏差の比 0.67(1 に近いほどディテールが残る)
画像: kurashiki2/tex0045.jpg 138148 バイト
画像: kurashiki2/tex0046.jpg
  補正: 平均の明るさ 0.43 → 0.67(ガンマ 0.45)、輝度の標準偏差の比 0.72(1 に近いほどディテールが残る)
画像: kurashiki2/tex0046.jpg 115394 バイト
画像: kurashiki2/tex0047.jpg
  補正: 平均の明るさ 0.55 → 0.75(ガンマ 0.45)、輝度の標準偏差の比 0.67(1 に近いほどディテールが残る)
画像: kurashiki2/tex0047.jpg 141550 バイト
画像: kurashiki2/tex0048.jpg
  補正: 平均の明るさ 0.56 → 0.75(ガンマ 0.45)、輝度の標準偏差の比 0.65(1 に近いほどディテールが残る)
画像: kurashiki2/tex0048.jpg 133935 バイト
画像: okayama/tex0001.jpg
  補正: 平均の明るさ 0.52 → 0.73(ガンマ 0.45)、輝度の標準偏差の比 0.71(1 に近いほどディテールが残る)
画像: okayama/tex0001.jpg 117697 バイト
画像: okayama/tex0002.jpg
  補正: 平均の明るさ 0.40 → 0.65(ガンマ 0.45)、輝度の標準偏差の比 0.71(1 に近いほどディテールが残る)
画像: okayama/tex0002.jpg 30301 バイト
画像: okayama/tex0003.jpg
  補正: 平均の明るさ 0.57 → 0.77(ガンマ 0.45)、輝度の標準偏差の比 0.65(1 に近いほどディテールが残る)
画像: okayama/tex0003.jpg 151798 バイト
画像: okayama/tex0004.jpg
  補正: 平均の明るさ 0.55 → 0.75(ガンマ 0.45)、輝度の標準偏差の比 0.68(1 に近いほどディテールが残る)
画像: okayama/tex0004.jpg 120630 バイト
画像: okayama/tex0005.jpg
  補正: 平均の明るさ 0.51 → 0.73(ガンマ 0.45)、輝度の標準偏差の比 0.71(1 に近いほどディテールが残る)
画像: okayama/tex0005.jpg 108935 バイト
画像: okayama/tex0006.jpg
  補正: 平均の明るさ 0.39 → 0.64(ガンマ 0.45)、輝度の標準偏差の比 0.67(1 に近いほどディテールが残る)
画像: okayama/tex0006.jpg 56872 バイト
画像: okayama/tex0007.jpg
  補正: 平均の明るさ 0.56 → 0.76(ガンマ 0.45)、輝度の標準偏差の比 0.66(1 に近いほどディテールが残る)
画像: okayama/tex0007.jpg 91972 バイト
画像: okayama/tex0008.jpg
  補正: 平均の明るさ 0.54 → 0.75(ガンマ 0.45)、輝度の標準偏差の比 0.71(1 に近いほどディテールが残る)
画像: okayama/tex0008.jpg 198456 バイト
画像: okayama/tex0009.jpg
  補正: 平均の明るさ 0.51 → 0.72(ガンマ 0.45)、輝度の標準偏差の比 0.65(1 に近いほどディテールが残る)
画像: okayama/tex0009.jpg 154551 バイト
画像: okayama/tex0010.jpg
  補正: 平均の明るさ 0.37 → 0.63(ガンマ 0.45)、輝度の標準偏差の比 0.70(1 に近いほどディテールが残る)
画像: okayama/tex0010.jpg 52660 バイト
画像: okayama/tex0011.jpg
  補正: 平均の明るさ 0.43 → 0.68(ガンマ 0.45)、輝度の標準偏差の比 0.71(1 に近いほどディテールが残る)
画像: okayama/tex0011.jpg 36749 バイト
画像: okayama/tex0012.jpg
  補正: 平均の明るさ 0.49 → 0.71(ガンマ 0.45)、輝度の標準偏差の比 0.72(1 に近いほどディテールが残る)
画像: okayama/tex0012.jpg 126675 バイト
画像: okayama/tex0013.jpg
  補正: 平均の明るさ 0.54 → 0.75(ガンマ 0.45)、輝度の標準偏差の比 0.68(1 に近いほどディテールが残る)
画像: okayama/tex0013.jpg 182784 バイト
画像: okayama/tex0014.jpg
  補正: 平均の明るさ 0.50 → 0.72(ガンマ 0.45)、輝度の標準偏差の比 0.66(1 に近いほどディテールが残る)
画像: okayama/tex0014.jpg 162930 バイト
画像: okayama/tex0015.jpg
  補正: 平均の明るさ 0.53 → 0.74(ガンマ 0.45)、輝度の標準偏差の比 0.71(1 に近いほどディテールが残る)
画像: okayama/tex0015.jpg 90882 バイト
画像: okayama/tex0016.jpg
  補正: 平均の明るさ 0.51 → 0.72(ガンマ 0.45)、輝度の標準偏差の比 0.70(1 に近いほどディテールが残る)
画像: okayama/tex0016.jpg 261904 バイト
画像: okayama/tex0017.jpg
  補正: 平均の明るさ 0.43 → 0.67(ガンマ 0.45)、輝度の標準偏差の比 0.81(1 に近いほどディテールが残る)
画像: okayama/tex0017.jpg 48589 バイト
画像: okayama/tex0018.jpg
  補正: 平均の明るさ 0.54 → 0.74(ガンマ 0.45)、輝度の標準偏差の比 0.74(1 に近いほどディテールが残る)
画像: okayama/tex0018.jpg 95364 バイト
画像: okayama/tex0019.jpg
  補正: 平均の明るさ 0.51 → 0.72(ガンマ 0.45)、輝度の標準偏差の比 0.66(1 に近いほどディテールが残る)
画像: okayama/tex0019.jpg 61462 バイト
画像: okayama/tex0020.jpg
  補正: 平均の明るさ 0.41 → 0.65(ガンマ 0.45)、輝度の標準偏差の比 0.86(1 に近いほどディテールが残る)
画像: okayama/tex0020.jpg 16775 バイト
画像: okayama/tex0021.jpg
  補正: 平均の明るさ 0.52 → 0.73(ガンマ 0.45)、輝度の標準偏差の比 0.68(1 に近いほどディテールが残る)
画像: okayama/tex0021.jpg 163276 バイト
画像: okayama/tex0022.jpg
  補正: 平均の明るさ 0.57 → 0.76(ガンマ 0.45)、輝度の標準偏差の比 0.64(1 に近いほどディテールが残る)
画像: okayama/tex0022.jpg 101422 バイト
画像: okayama/tex0023.jpg
  補正: 平均の明るさ 0.63 → 0.77(ガンマ 0.54)、輝度の標準偏差の比 0.73(1 に近いほどディテールが残る)
画像: okayama/tex0023.jpg 50106 バイト
画像: okayama/tex0024.jpg
  補正: 平均の明るさ 0.61 → 0.77(ガンマ 0.51)、輝度の標準偏差の比 0.66(1 に近いほどディテールが残る)
画像: okayama/tex0024.jpg 186987 バイト
画像: okayama/tex0025.jpg
  補正: 平均の明るさ 0.46 → 0.70(ガンマ 0.45)、輝度の標準偏差の比 0.66(1 に近いほどディテールが残る)
画像: okayama/tex0025.jpg 42698 バイト
画像: okayama/tex0026.jpg
  補正: 平均の明るさ 0.65 → 0.77(ガンマ 0.57)、輝度の標準偏差の比 0.78(1 に近いほどディテールが残る)
画像: okayama/tex0026.jpg 49754 バイト
画像: okayama/tex0027.jpg
  補正: 平均の明るさ 0.57 → 0.76(ガンマ 0.45)、輝度の標準偏差の比 0.64(1 に近いほどディテールが残る)
画像: okayama/tex0027.jpg 168105 バイト
画像: okayama/tex0028.jpg
  補正: 平均の明るさ 0.52 → 0.73(ガンマ 0.45)、輝度の標準偏差の比 0.64(1 に近いほどディテールが残る)
画像: okayama/tex0028.jpg 89789 バイト
画像: okayama/tex0029.jpg
  補正: 平均の明るさ 0.45 → 0.69(ガンマ 0.45)、輝度の標準偏差の比 0.67(1 に近いほどディテールが残る)
画像: okayama/tex0029.jpg 192416 バイト
画像: okayama/tex0030.jpg
  補正: 平均の明るさ 0.54 → 0.75(ガンマ 0.45)、輝度の標準偏差の比 0.67(1 に近いほどディテールが残る)
画像: okayama/tex0030.jpg 107265 バイト
画像: okayama/tex0031.jpg
  補正: 平均の明るさ 0.57 → 0.76(ガンマ 0.45)、輝度の標準偏差の比 0.68(1 に近いほどディテールが残る)
画像: okayama/tex0031.jpg 98506 バイト
画像: okayama/tex0032.jpg
  補正: 平均の明るさ 0.49 → 0.71(ガンマ 0.45)、輝度の標準偏差の比 0.64(1 に近いほどディテールが残る)
画像: okayama/tex0032.jpg 121435 バイト
画像: okayama/tex0033.jpg
  補正: 平均の明るさ 0.53 → 0.74(ガンマ 0.45)、輝度の標準偏差の比 0.72(1 に近いほどディテールが残る)
画像: okayama/tex0033.jpg 104142 バイト
画像: okayama/tex0034.jpg
  補正: 平均の明るさ 0.59 → 0.77(ガンマ 0.47)、輝度の標準偏差の比 0.71(1 に近いほどディテールが残る)
画像: okayama/tex0034.jpg 116123 バイト
画像: okayama/tex0035.png
  補正: 平均の明るさ 0.39 → 0.62(ガンマ 0.45)、輝度の標準偏差の比 0.81(1 に近いほどディテールが残る)
画像: okayama/tex0035.png 171655 バイト
画像: okayama/tex0036.png
  補正: 平均の明るさ 0.57 → 0.75(ガンマ 0.45)、輝度の標準偏差の比 0.77(1 に近いほどディテールが残る)
画像: okayama/tex0036.png 275214 バイト
画像: okayama/tex0037.png
  補正: 平均の明るさ 0.50 → 0.73(ガンマ 0.45)、輝度の標準偏差の比 0.70(1 に近いほどディテールが残る)
画像: okayama/tex0037.png 79917 バイト
画像: okayama/tex0038.png
  補正: 平均の明るさ 0.57 → 0.75(ガンマ 0.45)、輝度の標準偏差の比 0.74(1 に近いほどディテールが残る)
画像: okayama/tex0038.png 243395 バイト
画像: okayama/tex0039.jpeg
  補正: 平均の明るさ 0.29 → 0.54(ガンマ 0.45)、輝度の標準偏差の比 0.92(1 に近いほどディテールが残る)
画像: okayama/tex0039.jpeg 187881 バイト
画像: okayama/tex0040.png
  補正: 平均の明るさ 0.57 → 0.75(ガンマ 0.45)、輝度の標準偏差の比 0.74(1 に近いほどディテールが残る)
画像: okayama/tex0040.png 243951 バイト
画像: okayama/tex0041.jpeg
  補正: 平均の明るさ 0.39 → 0.63(ガンマ 0.45)、輝度の標準偏差の比 0.80(1 に近いほどディテールが残る)
画像: okayama/tex0041.jpeg 170865 バイト
画像: okayama/tex0042.png
  補正: 平均の明るさ 0.34 → 0.59(ガンマ 0.45)、輝度の標準偏差の比 0.91(1 に近いほどディテールが残る)
画像: okayama/tex0042.png 141291 バイト
画像: okayama/tex0043.jpg
  補正: 平均の明るさ 0.26 → 0.53(ガンマ 0.45)、輝度の標準偏差の比 0.92(1 に近いほどディテールが残る)
画像: okayama/tex0043.jpg 94027 バイト
画像: okayama/tex0044.jpg
  補正: 平均の明るさ 0.49 → 0.72(ガンマ 0.45)、輝度の標準偏差の比 0.68(1 に近いほどディテールが残る)
画像: okayama/tex0044.jpg 71498 バイト
画像: okayama/tex0045.jpg
  補正: 平均の明るさ 0.59 → 0.77(ガンマ 0.47)、輝度の標準偏差の比 0.65(1 に近いほどディテールが残る)
画像: okayama/tex0045.jpg 103682 バイト
画像: okayama/tex0046.jpg
  補正: 平均の明るさ 0.60 → 0.77(ガンマ 0.49)、輝度の標準偏差の比 0.66(1 に近いほどディテールが残る)
画像: okayama/tex0046.jpg 82519 バイト
画像: okayama/tex0047.jpg
  補正: 平均の明るさ 0.52 → 0.74(ガンマ 0.45)、輝度の標準偏差の比 0.66(1 に近いほどディテールが残る)
画像: okayama/tex0047.jpg 40119 バイト
画像: okayama/tex0048.jpg
  補正: 平均の明るさ 0.58 → 0.77(ガンマ 0.45)、輝度の標準偏差の比 0.69(1 に近いほどディテールが残る)
画像: okayama/tex0048.jpg 153262 バイト
画像: okayama/tex0049.jpg
  補正: 平均の明るさ 0.59 → 0.77(ガンマ 0.48)、輝度の標準偏差の比 0.66(1 に近いほどディテールが残る)
画像: okayama/tex0049.jpg 168189 バイト
画像: okayama/tex0050.jpg
  補正: 平均の明るさ 0.54 → 0.75(ガンマ 0.45)、輝度の標準偏差の比 0.66(1 に近いほどディテールが残る)
画像: okayama/tex0050.jpg 32170 バイト
画像: okayama/tex0051.jpg
  補正: 平均の明るさ 0.37 → 0.59(ガンマ 0.45)、輝度の標準偏差の比 0.82(1 に近いほどディテールが残る)
画像: okayama/tex0051.jpg 203858 バイト
画像: okayama/tex0052.jpg
  補正: 平均の明るさ 0.65 → 0.77(ガンマ 0.58)、輝度の標準偏差の比 0.73(1 に近いほどディテールが残る)
画像: okayama/tex0052.jpg 1825 バイト
画像: okayama/tex0053.jpg
  補正: 平均の明るさ 0.39 → 0.60(ガンマ 0.45)、輝度の標準偏差の比 0.80(1 に近いほどディテールが残る)
画像: okayama/tex0053.jpg 195261 バイト
画像: okayama/tex0054.jpg
  補正: 平均の明るさ 0.25 → 0.50(ガンマ 0.45)、輝度の標準偏差の比 0.89(1 に近いほどディテールが残る)
画像: okayama/tex0054.jpg 19280 バイト
画像: okayama/tex0055.jpg
  補正: 平均の明るさ 0.33 → 0.59(ガンマ 0.45)、輝度の標準偏差の比 0.88(1 に近いほどディテールが残る)
画像: okayama/tex0055.jpg 147491 バイト
画像: okayama/tex0056.jpg
  補正: 平均の明るさ 0.33 → 0.53(ガンマ 0.45)、輝度の標準偏差の比 0.81(1 に近いほどディテールが残る)
画像: okayama/tex0056.jpg 69090 バイト
画像: okayama/tex0057.jpg
  補正: 平均の明るさ 0.65 → 0.77(ガンマ 0.57)、輝度の標準偏差の比 0.77(1 に近いほどディテールが残る)
画像: okayama/tex0057.jpg 80079 バイト
画像: okayama/tex0058.jpg
  補正: 平均の明るさ 0.48 → 0.69(ガンマ 0.45)、輝度の標準偏差の比 0.76(1 に近いほどディテールが残る)
画像: okayama/tex0058.jpg 163559 バイト
画像: okayama/tex0059.jpg
  補正: 平均の明るさ 0.48 → 0.70(ガンマ 0.45)、輝度の標準偏差の比 0.78(1 に近いほどディテールが残る)
画像: okayama/tex0059.jpg 74160 バイト
画像: okayama/tex0060.jpg
  補正: 平均の明るさ 0.55 → 0.74(ガンマ 0.45)、輝度の標準偏差の比 0.72(1 に近いほどディテールが残る)
画像: okayama/tex0060.jpg 147113 バイト
画像: okayama/tex0061.jpg
  補正: 平均の明るさ 0.38 → 0.62(ガンマ 0.45)、輝度の標準偏差の比 0.86(1 に近いほどディテールが残る)
画像: okayama/tex0061.jpg 104070 バイト
画像: okayama/tex0062.jpg
  補正: 平均の明るさ 0.32 → 0.52(ガンマ 0.45)、輝度の標準偏差の比 0.83(1 に近いほどディテールが残る)
画像: okayama/tex0062.jpg 51285 バイト
画像: okayama/tex0063.jpg
  補正: 平均の明るさ 0.51 → 0.73(ガンマ 0.45)、輝度の標準偏差の比 0.66(1 に近いほどディテールが残る)
画像: okayama/tex0063.jpg 39083 バイト
画像: okayama/tex0064.jpg
  補正: 平均の明るさ 0.41 → 0.66(ガンマ 0.45)、輝度の標準偏差の比 0.67(1 に近いほどディテールが残る)
画像: okayama/tex0064.jpg 135910 バイト
画像: okayama/tex0065.jpg
  補正: 平均の明るさ 0.55 → 0.75(ガンマ 0.45)、輝度の標準偏差の比 0.64(1 に近いほどディテールが残る)
画像: okayama/tex0065.jpg 48332 バイト
画像: okayama/tex0066.jpg
  補正: 平均の明るさ 0.59 → 0.77(ガンマ 0.48)、輝度の標準偏差の比 0.65(1 に近いほどディテールが残る)
画像: okayama/tex0066.jpg 177913 バイト
画像: okayama/tex0067.jpg
  補正: 平均の明るさ 0.49 → 0.71(ガンマ 0.45)、輝度の標準偏差の比 0.63(1 に近いほどディテールが残る)
画像: okayama/tex0067.jpg 109263 バイト
画像: okayama/tex0068.jpg
  補正: 平均の明るさ 0.52 → 0.73(ガンマ 0.45)、輝度の標準偏差の比 0.63(1 に近いほどディテールが残る)
画像: okayama/tex0068.jpg 166414 バイト
画像: okayama/tex0069.jpg
  補正: 平均の明るさ 0.44 → 0.68(ガンマ 0.45)、輝度の標準偏差の比 0.66(1 に近いほどディテールが残る)
画像: okayama/tex0069.jpg 113125 バイト
画像: okayama/tex0070.jpg
  補正: 平均の明るさ 0.61 → 0.77(ガンマ 0.49)、輝度の標準偏差の比 0.68(1 に近いほどディテールが残る)
画像: okayama/tex0070.jpg 99338 バイト
画像: okayama/tex0071.jpg
  補正: 平均の明るさ 0.57 → 0.76(ガンマ 0.45)、輝度の標準偏差の比 0.68(1 に近いほどディテールが残る)
画像: okayama/tex0071.jpg 122439 バイト
画像: okayama/tex0072.jpg
  補正: 平均の明るさ 0.55 → 0.75(ガンマ 0.45)、輝度の標準偏差の比 0.64(1 に近いほどディテールが残る)
画像: okayama/tex0072.jpg 343664 バイト
画像: okayama/tex0073.jpg
  補正: 平均の明るさ 0.50 → 0.72(ガンマ 0.45)、輝度の標準偏差の比 0.66(1 に近いほどディテールが残る)
画像: okayama/tex0073.jpg 38171 バイト
画像: okayama/tex0074.jpg
  補正: 平均の明るさ 0.53 → 0.74(ガンマ 0.45)、輝度の標準偏差の比 0.68(1 に近いほどディテールが残る)
画像: okayama/tex0074.jpg 231637 バイト
画像: okayama/tex0075.jpg
  補正: 平均の明るさ 0.52 → 0.73(ガンマ 0.45)、輝度の標準偏差の比 0.71(1 に近いほどディテールが残る)
画像: okayama/tex0075.jpg 145199 バイト
画像: okayama/tex0076.jpg
  補正: 平均の明るさ 0.53 → 0.74(ガンマ 0.45)、輝度の標準偏差の比 0.72(1 に近いほどディテールが残る)
画像: okayama/tex0076.jpg 122073 バイト
画像: okayama/tex0077.jpg
  補正: 平均の明るさ 0.52 → 0.73(ガンマ 0.45)、輝度の標準偏差の比 0.64(1 に近いほどディテールが残る)
画像: okayama/tex0077.jpg 64923 バイト
画像: okayama/tex0078.jpg
  補正: 平均の明るさ 0.65 → 0.77(ガンマ 0.58)、輝度の標準偏差の比 0.72(1 に近いほどディテールが残る)
画像: okayama/tex0078.jpg 140388 バイト
画像: okayama/tex0079.jpg
  補正: 平均の明るさ 0.58 → 0.77(ガンマ 0.45)、輝度の標準偏差の比 0.64(1 に近いほどディテールが残る)
画像: okayama/tex0079.jpg 31204 バイト
画像: okayama/tex0080.jpg
  補正: 平均の明るさ 0.53 → 0.74(ガンマ 0.45)、輝度の標準偏差の比 0.70(1 に近いほどディテールが残る)
画像: okayama/tex0080.jpg 120123 バイト
画像: okayama/tex0081.jpg
  補正: 平均の明るさ 0.50 → 0.73(ガンマ 0.45)、輝度の標準偏差の比 0.66(1 に近いほどディテールが残る)
画像: okayama/tex0081.jpg 80719 バイト
画像: okayama/tex0082.jpg
  補正: 平均の明るさ 0.63 → 0.77(ガンマ 0.53)、輝度の標準偏差の比 0.71(1 に近いほどディテールが残る)
画像: okayama/tex0082.jpg 79646 バイト
画像: okayama/tex0083.jpg
  補正: 平均の明るさ 0.55 → 0.75(ガンマ 0.45)、輝度の標準偏差の比 0.64(1 に近いほどディテールが残る)
画像: okayama/tex0083.jpg 124232 バイト
画像: okayama/tex0084.jpg
  補正: 平均の明るさ 0.57 → 0.76(ガンマ 0.45)、輝度の標準偏差の比 0.66(1 に近いほどディテールが残る)
画像: okayama/tex0084.jpg 60612 バイト
画像: okayama/tex0085.jpg
  補正: 平均の明るさ 0.60 → 0.77(ガンマ 0.48)、輝度の標準偏差の比 0.67(1 に近いほどディテールが残る)
画像: okayama/tex0085.jpg 208630 バイト
画像: okayama/tex0086.jpg
  補正: 平均の明るさ 0.56 → 0.76(ガンマ 0.45)、輝度の標準偏差の比 0.64(1 に近いほどディテールが残る)
画像: okayama/tex0086.jpg 46487 バイト
画像: okayama/tex0087.jpg
  補正: 平均の明るさ 0.58 → 0.77(ガンマ 0.45)、輝度の標準偏差の比 0.64(1 に近いほどディテールが残る)
画像: okayama/tex0087.jpg 133050 バイト
画像: okayama/tex0088.jpg
  補正: 平均の明るさ 0.58 → 0.77(ガンマ 0.45)、輝度の標準偏差の比 0.63(1 に近いほどディテールが残る)
画像: okayama/tex0088.jpg 124933 バイト
画像: okayama/tex0089.jpg
  補正: 平均の明るさ 0.51 → 0.73(ガンマ 0.45)、輝度の標準偏差の比 0.66(1 に近いほどディテールが残る)
画像: okayama/tex0089.jpg 168259 バイト
画像: okayama/tex0090.jpg
  補正: 平均の明るさ 0.60 → 0.77(ガンマ 0.49)、輝度の標準偏差の比 0.68(1 に近いほどディテールが残る)
画像: okayama/tex0090.jpg 158423 バイト
画像: okayama/tex0091.jpg
  補正: 平均の明るさ 0.46 → 0.69(ガンマ 0.45)、輝度の標準偏差の比 0.67(1 に近いほどディテールが残る)
画像: okayama/tex0091.jpg 26371 バイト
画像: okayama/tex0092.jpg
  補正: 平均の明るさ 0.55 → 0.75(ガンマ 0.45)、輝度の標準偏差の比 0.64(1 に近いほどディテールが残る)
画像: okayama/tex0092.jpg 168528 バイト
保存: ~/work/daily-flight-on-space-colony-data/plateau/cities/kurashiki2/lod2 (118 棟)
  (245 秒)
[lod2] 完了(245 秒)
```

```sh
$ python3 tools/city.py kurashiki2 install
[install] 実行
  ライブラリへ入れた: ~/.local/share/godot/app_userdata/Daily Flight on Space Colony/terrain_library/kurashiki2
[install] 完了(0 秒)
  ゲームで使うには、セクタ(0 / 2 / 4)に割り当てる(ゲームを終了してから): python3 tools/city.py assign kurashiki2 <セクタ>
  いまの割り当て: python3 tools/city.py slots
```

岡山市と早島町の記述がCREDITS.mdに無かったので手動で追記
(2026-11-16 Q:隣接市のCREDITS.mdがちゃんと追加されてない?)
```sh
$ python3 tools/city.py kurashiki2 check
  OK ライブラリがある(~/.local/share/godot/app_userdata/Daily Flight on Space Colony/terrain_library/kurashiki2)
  OK ファイル meta.json
  OK ファイル height.f32
  OK ファイル flags.u8
  OK ファイル buildings.f32
  OK ファイル buildings.json
  OK height.f32 の大きさ = 3000 x 314 x 4
  OK flags.u8 の大きさ = 3000 x 314
  OK セクタ未割り当て(meta に sector_unassigned)。割り当ては city.py assign
  OK buildings.f32 の棟数 = buildings.json の count(4541)
  OK 建物と帯で bearing_deg が同じ
  OK 建物と帯で k_m が同じ
  OK 建物と帯で zero_elevation_m が同じ
  OK meta.json の sources.plateau に出典がある(3 件。設定の datasets は 3 件)
  OK 出典に 倉敷市(2024 年度)がある
  OK 出典に 岡山市(2025 年度)がある
  OK 出典に 早島町(2024 年度)がある
  OK 写真があるなら、出典(sources.gsi_photo)がある
  OK CREDITS.md に 倉敷市(2024 年度)の行がある
  NG CREDITS.md に 岡山市(2025 年度)の行がある
  NG CREDITS.md に 早島町(2024 年度)の行がある
検査: NG(OK 19、NG 2)
エラー: 検査に失敗した

hideo@winston:~/work/daily-flight-on-space-colony
$ python3 tools/city.py kurashiki2 check
  OK ライブラリがある(~/.local/share/godot/app_userdata/Daily Flight on Space Colony/terrain_library/kurashiki2)
  OK ファイル meta.json
  OK ファイル height.f32
  OK ファイル flags.u8
  OK ファイル buildings.f32
  OK ファイル buildings.json
  OK height.f32 の大きさ = 3000 x 314 x 4
  OK flags.u8 の大きさ = 3000 x 314
  OK セクタ未割り当て(meta に sector_unassigned)。割り当ては city.py assign
  OK buildings.f32 の棟数 = buildings.json の count(4541)
  OK 建物と帯で bearing_deg が同じ
  OK 建物と帯で k_m が同じ
  OK 建物と帯で zero_elevation_m が同じ
  OK meta.json の sources.plateau に出典がある(3 件。設定の datasets は 3 件)
  OK 出典に 倉敷市(2024 年度)がある
  OK 出典に 岡山市(2025 年度)がある
  OK 出典に 早島町(2024 年度)がある
  OK 写真があるなら、出典(sources.gsi_photo)がある
  OK CREDITS.md に 倉敷市(2024 年度)の行がある
  OK CREDITS.md に 岡山市(2025 年度)の行がある
  OK CREDITS.md に 早島町(2024 年度)の行がある
検査: OK(OK 21、NG 0)
```

```sh
$ python3 tools/city.py list
作成済みの都市(設定 5 件。進み: ○済 △古い -未)

hamamatsu    浜松市
  進み: terrain○ strip○ bldg○ photo○ lod2○ install○
  ライブラリ: 有 14 MB / 割り当て: セクタ 4

kurashiki    倉敷市
  進み: (旧い経路で作成。city.py では再生成できない。記録用)
  ライブラリ: 有 18 MB / 割り当て: セクタ 0

kurashiki2   倉敷市(使う市: 倉敷市 + 岡山市 + 早島町)
  進み: terrain○ strip○ bldg○ photo○ lod2○ install○
  ライブラリ: 有 33 MB(セクタ未割り当てで作成) / 割り当て: 未割り当て

okutama      奥多摩町
  進み: (旧い経路で作成。city.py では再生成できない。記録用)
  ライブラリ: 有 10 MB / 割り当て: セクタ 2

toyohashi    豊橋市(+ 湖西市・豊川市)(使う市: 豊橋市 + 湖西市 + 豊川市)
  進み: terrain△ strip○ bldg○ photo- lod2○ install-
  ライブラリ: 有 32 MB / 割り当て: 未割り当て

セクタの割り当て(ゲームが読む枠 = user://terrain/):
  セクタ 0  kurashiki    倉敷市        リンク  18 MB
  セクタ 2  okutama      奥多摩町       リンク  10 MB
  セクタ 4  hamamatsu    浜松市        リンク  14 MB

割り当て: python3 tools/city.py assign 0=<都市> 2=<都市> 4=<都市>(軽い処理。ゲームを終了してから)
```

```sh
$ python3 tools/city.py slots
セクタの割り当て(ゲームが読む枠 = user://terrain/):
  セクタ 0  kurashiki    倉敷市        リンク  18 MB
  セクタ 2  okutama      奥多摩町       リンク  10 MB
  セクタ 4  hamamatsu    浜松市        リンク  14 MB
```

```sh
$ python3 tools/city.py assign 0=kurashiki2 4=hamamatsu
  セクタ 0 の kurashiki を、枠から外す(ライブラリには残る)
セクタ 0 に kurashiki2 を置いた(リンク)(セクタ未割り当てだった都市。meta.json の sector を書いた): ~/.local/share/godot/app_userdata/Daily Flight on Space Colony/terrain/kurashiki2
セクタ 4 に hamamatsu を置いた(リンク): ~/.local/share/godot/app_userdata/Daily Flight on Space Colony/terrain/hamamatsu

セクタの割り当て(ゲームが読む枠 = user://terrain/):
  セクタ 0  kurashiki2   倉敷市        リンク  33 MB
  セクタ 2  okutama      奥多摩町       リンク  10 MB
  セクタ 4  hamamatsu    浜松市        リンク  14 MB
注意: セクタ 0 は、部屋・家のある陸。屋内の建物(home.cfg の building)は、その都市の表の行を指す必要がある(pick_home.py で選び直す)
```

```sh
$ godot4 --path .
Godot Engine v4.7.1.stable.official.a13da4feb - https://godotengine.org
Vulkan 1.4.318 - Forward+ - Using Device #0: Intel - Intel(R) HD Graphics 630 (KBL GT2)

WARNING: 屋内の建物の地形が読めない: user://terrain/kurashiki
     at: push_warning (core/variant/variant_utility.cpp:1033)
     GDScript backtrace (most recent call first):
         [0] load_home (res://scripts/home_location.gd:67)
         [1] home (res://scripts/scene_router.gd:170)
         [2] _ready (res://scripts/indoor_scene.gd:27)
WARNING: Not a PNG file
     at: check_error (drivers/png/png_driver_common.cpp:57)
     GDScript backtrace (most recent call first):
         [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Condition "!success" is true. Returning: ERR_FILE_CORRUPT
   at: png_to_image (drivers/png/png_driver_common.cpp:70)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Error loading image: 'user://terrain/kurashiki2/lod2/okayama/tex0035.png'.
   at: load_image (core/io/image_loader.cpp:102)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Failed to load image. Error 16
   at: load_from_file (core/io/image.cpp:2787)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
WARNING: Not a PNG file
     at: check_error (drivers/png/png_driver_common.cpp:57)
     GDScript backtrace (most recent call first):
         [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Condition "!success" is true. Returning: ERR_FILE_CORRUPT
   at: png_to_image (drivers/png/png_driver_common.cpp:70)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Error loading image: 'user://terrain/kurashiki2/lod2/okayama/tex0036.png'.
   at: load_image (core/io/image_loader.cpp:102)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Failed to load image. Error 16
   at: load_from_file (core/io/image.cpp:2787)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
WARNING: Not a PNG file
     at: check_error (drivers/png/png_driver_common.cpp:57)
     GDScript backtrace (most recent call first):
         [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Condition "!success" is true. Returning: ERR_FILE_CORRUPT
   at: png_to_image (drivers/png/png_driver_common.cpp:70)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Error loading image: 'user://terrain/kurashiki2/lod2/okayama/tex0037.png'.
   at: load_image (core/io/image_loader.cpp:102)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Failed to load image. Error 16
   at: load_from_file (core/io/image.cpp:2787)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
WARNING: Not a PNG file
     at: check_error (drivers/png/png_driver_common.cpp:57)
     GDScript backtrace (most recent call first):
         [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Condition "!success" is true. Returning: ERR_FILE_CORRUPT
   at: png_to_image (drivers/png/png_driver_common.cpp:70)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Error loading image: 'user://terrain/kurashiki2/lod2/okayama/tex0038.png'.
   at: load_image (core/io/image_loader.cpp:102)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Failed to load image. Error 16
   at: load_from_file (core/io/image.cpp:2787)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
WARNING: Not a PNG file
     at: check_error (drivers/png/png_driver_common.cpp:57)
     GDScript backtrace (most recent call first):
         [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Condition "!success" is true. Returning: ERR_FILE_CORRUPT
   at: png_to_image (drivers/png/png_driver_common.cpp:70)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Error loading image: 'user://terrain/kurashiki2/lod2/okayama/tex0040.png'.
   at: load_image (core/io/image_loader.cpp:102)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Failed to load image. Error 16
   at: load_from_file (core/io/image.cpp:2787)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
WARNING: Not a PNG file
     at: check_error (drivers/png/png_driver_common.cpp:57)
     GDScript backtrace (most recent call first):
         [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Condition "!success" is true. Returning: ERR_FILE_CORRUPT
   at: png_to_image (drivers/png/png_driver_common.cpp:70)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Error loading image: 'user://terrain/kurashiki2/lod2/okayama/tex0042.png'.
   at: load_image (core/io/image_loader.cpp:102)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Failed to load image. Error 16
   at: load_from_file (core/io/image.cpp:2787)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
WARNING: LOD2 のテクスチャが読めない: user://terrain/kurashiki2/lod2/okayama/tex0035.png
     at: push_warning (core/variant/variant_utility.cpp:1033)
     GDScript backtrace (most recent call first):
         [0] _load_textures (res://scripts/terrain_lod2.gd:205)
         [1] load (res://scripts/terrain_lod2.gd:55)
         [2] _build_field_buildings (res://scripts/colony_props.gd:258)
         [3] _build_terrain_buildings (res://scripts/colony_props.gd:235)
         [4] _ready (res://scripts/colony_props.gd:88)
WARNING: LOD2 のテクスチャが読めない: user://terrain/kurashiki2/lod2/okayama/tex0036.png
     at: push_warning (core/variant/variant_utility.cpp:1033)
     GDScript backtrace (most recent call first):
         [0] _load_textures (res://scripts/terrain_lod2.gd:205)
         [1] load (res://scripts/terrain_lod2.gd:55)
         [2] _build_field_buildings (res://scripts/colony_props.gd:258)
         [3] _build_terrain_buildings (res://scripts/colony_props.gd:235)
         [4] _ready (res://scripts/colony_props.gd:88)
WARNING: LOD2 のテクスチャが読めない: user://terrain/kurashiki2/lod2/okayama/tex0037.png
     at: push_warning (core/variant/variant_utility.cpp:1033)
     GDScript backtrace (most recent call first):
         [0] _load_textures (res://scripts/terrain_lod2.gd:205)
         [1] load (res://scripts/terrain_lod2.gd:55)
         [2] _build_field_buildings (res://scripts/colony_props.gd:258)
         [3] _build_terrain_buildings (res://scripts/colony_props.gd:235)
         [4] _ready (res://scripts/colony_props.gd:88)
WARNING: LOD2 のテクスチャが読めない: user://terrain/kurashiki2/lod2/okayama/tex0038.png
     at: push_warning (core/variant/variant_utility.cpp:1033)
     GDScript backtrace (most recent call first):
         [0] _load_textures (res://scripts/terrain_lod2.gd:205)
         [1] load (res://scripts/terrain_lod2.gd:55)
         [2] _build_field_buildings (res://scripts/colony_props.gd:258)
         [3] _build_terrain_buildings (res://scripts/colony_props.gd:235)
         [4] _ready (res://scripts/colony_props.gd:88)
WARNING: LOD2 のテクスチャが読めない: user://terrain/kurashiki2/lod2/okayama/tex0040.png
     at: push_warning (core/variant/variant_utility.cpp:1033)
     GDScript backtrace (most recent call first):
         [0] _load_textures (res://scripts/terrain_lod2.gd:205)
         [1] load (res://scripts/terrain_lod2.gd:55)
         [2] _build_field_buildings (res://scripts/colony_props.gd:258)
         [3] _build_terrain_buildings (res://scripts/colony_props.gd:235)
         [4] _ready (res://scripts/colony_props.gd:88)
WARNING: LOD2 のテクスチャが読めない: user://terrain/kurashiki2/lod2/okayama/tex0042.png
     at: push_warning (core/variant/variant_utility.cpp:1033)
     GDScript backtrace (most recent call first):
         [0] _load_textures (res://scripts/terrain_lod2.gd:205)
         [1] load (res://scripts/terrain_lod2.gd:55)
         [2] _build_field_buildings (res://scripts/colony_props.gd:258)
         [3] _build_terrain_buildings (res://scripts/colony_props.gd:235)
         [4] _ready (res://scripts/colony_props.gd:88)
WARNING: Not a PNG file
     at: check_error (drivers/png/png_driver_common.cpp:57)
     GDScript backtrace (most recent call first):
         [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Condition "!success" is true. Returning: ERR_FILE_CORRUPT
   at: png_to_image (drivers/png/png_driver_common.cpp:70)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Error loading image: 'user://terrain/kurashiki2/lod2/okayama/tex0035.png'.
   at: load_image (core/io/image_loader.cpp:102)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Failed to load image. Error 16
   at: load_from_file (core/io/image.cpp:2787)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
WARNING: Not a PNG file
     at: check_error (drivers/png/png_driver_common.cpp:57)
     GDScript backtrace (most recent call first):
         [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Condition "!success" is true. Returning: ERR_FILE_CORRUPT
   at: png_to_image (drivers/png/png_driver_common.cpp:70)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Error loading image: 'user://terrain/kurashiki2/lod2/okayama/tex0036.png'.
   at: load_image (core/io/image_loader.cpp:102)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Failed to load image. Error 16
   at: load_from_file (core/io/image.cpp:2787)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
WARNING: Not a PNG file
     at: check_error (drivers/png/png_driver_common.cpp:57)
     GDScript backtrace (most recent call first):
         [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
WARNING: Not a PNG file
     at: check_error (drivers/png/png_driver_common.cpp:57)
     GDScript backtrace (most recent call first):
         [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Condition "!success" is true. Returning: ERR_FILE_CORRUPT
   at: png_to_image (drivers/png/png_driver_common.cpp:70)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Condition "!success" is true. Returning: ERR_FILE_CORRUPT
   at: png_to_image (drivers/png/png_driver_common.cpp:70)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Error loading image: 'user://terrain/kurashiki2/lod2/okayama/tex0038.png'.
   at: load_image (core/io/image_loader.cpp:102)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Error loading image: 'user://terrain/kurashiki2/lod2/okayama/tex0037.png'.
   at: load_image (core/io/image_loader.cpp:102)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Failed to load image. Error 16
   at: load_from_file (core/io/image.cpp:2787)
ERROR: Failed to load image. Error 16
   at: load_from_file (core/io/image.cpp:2787)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
WARNING: Not a PNG file
     at: check_error (drivers/png/png_driver_common.cpp:57)
     GDScript backtrace (most recent call first):
         [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Condition "!success" is true. Returning: ERR_FILE_CORRUPT
   at: png_to_image (drivers/png/png_driver_common.cpp:70)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Error loading image: 'user://terrain/kurashiki2/lod2/okayama/tex0040.png'.
   at: load_image (core/io/image_loader.cpp:102)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Failed to load image. Error 16
   at: load_from_file (core/io/image.cpp:2787)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
WARNING: Not a PNG file
     at: check_error (drivers/png/png_driver_common.cpp:57)
     GDScript backtrace (most recent call first):
         [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Condition "!success" is true. Returning: ERR_FILE_CORRUPT
   at: png_to_image (drivers/png/png_driver_common.cpp:70)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Error loading image: 'user://terrain/kurashiki2/lod2/okayama/tex0042.png'.
   at: load_image (core/io/image_loader.cpp:102)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Failed to load image. Error 16
   at: load_from_file (core/io/image.cpp:2787)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
WARNING: LOD2 のテクスチャが読めない: user://terrain/kurashiki2/lod2/okayama/tex0035.png
     at: push_warning (core/variant/variant_utility.cpp:1033)
     GDScript backtrace (most recent call first):
         [0] _load_textures (res://scripts/terrain_lod2.gd:205)
         [1] load (res://scripts/terrain_lod2.gd:55)
         [2] _build_field_buildings (res://scripts/colony_props.gd:258)
         [3] _build_terrain_buildings (res://scripts/colony_props.gd:235)
         [4] _ready (res://scripts/colony_props.gd:88)
WARNING: LOD2 のテクスチャが読めない: user://terrain/kurashiki2/lod2/okayama/tex0036.png
     at: push_warning (core/variant/variant_utility.cpp:1033)
     GDScript backtrace (most recent call first):
         [0] _load_textures (res://scripts/terrain_lod2.gd:205)
         [1] load (res://scripts/terrain_lod2.gd:55)
         [2] _build_field_buildings (res://scripts/colony_props.gd:258)
         [3] _build_terrain_buildings (res://scripts/colony_props.gd:235)
         [4] _ready (res://scripts/colony_props.gd:88)
WARNING: LOD2 のテクスチャが読めない: user://terrain/kurashiki2/lod2/okayama/tex0037.png
     at: push_warning (core/variant/variant_utility.cpp:1033)
     GDScript backtrace (most recent call first):
         [0] _load_textures (res://scripts/terrain_lod2.gd:205)
         [1] load (res://scripts/terrain_lod2.gd:55)
         [2] _build_field_buildings (res://scripts/colony_props.gd:258)
         [3] _build_terrain_buildings (res://scripts/colony_props.gd:235)
         [4] _ready (res://scripts/colony_props.gd:88)
WARNING: LOD2 のテクスチャが読めない: user://terrain/kurashiki2/lod2/okayama/tex0038.png
     at: push_warning (core/variant/variant_utility.cpp:1033)
     GDScript backtrace (most recent call first):
         [0] _load_textures (res://scripts/terrain_lod2.gd:205)
         [1] load (res://scripts/terrain_lod2.gd:55)
         [2] _build_field_buildings (res://scripts/colony_props.gd:258)
         [3] _build_terrain_buildings (res://scripts/colony_props.gd:235)
         [4] _ready (res://scripts/colony_props.gd:88)
WARNING: LOD2 のテクスチャが読めない: user://terrain/kurashiki2/lod2/okayama/tex0040.png
     at: push_warning (core/variant/variant_utility.cpp:1033)
     GDScript backtrace (most recent call first):
         [0] _load_textures (res://scripts/terrain_lod2.gd:205)
         [1] load (res://scripts/terrain_lod2.gd:55)
         [2] _build_field_buildings (res://scripts/colony_props.gd:258)
         [3] _build_terrain_buildings (res://scripts/colony_props.gd:235)
         [4] _ready (res://scripts/colony_props.gd:88)
WARNING: LOD2 のテクスチャが読めない: user://terrain/kurashiki2/lod2/okayama/tex0042.png
     at: push_warning (core/variant/variant_utility.cpp:1033)
     GDScript backtrace (most recent call first):
         [0] _load_textures (res://scripts/terrain_lod2.gd:205)
         [1] load (res://scripts/terrain_lod2.gd:55)
         [2] _build_field_buildings (res://scripts/colony_props.gd:258)
         [3] _build_terrain_buildings (res://scripts/colony_props.gd:235)
         [4] _ready (res://scripts/colony_props.gd:88)
WARNING: Not a PNG file
     at: check_error (drivers/png/png_driver_common.cpp:57)
     GDScript backtrace (most recent call first):
         [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Condition "!success" is true. Returning: ERR_FILE_CORRUPT
   at: png_to_image (drivers/png/png_driver_common.cpp:70)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Error loading image: 'user://terrain/kurashiki2/lod2/okayama/tex0035.png'.
   at: load_image (core/io/image_loader.cpp:102)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Failed to load image. Error 16
   at: load_from_file (core/io/image.cpp:2787)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
WARNING: Not a PNG file
     at: check_error (drivers/png/png_driver_common.cpp:57)
     GDScript backtrace (most recent call first):
         [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Condition "!success" is true. Returning: ERR_FILE_CORRUPT
   at: png_to_image (drivers/png/png_driver_common.cpp:70)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Error loading image: 'user://terrain/kurashiki2/lod2/okayama/tex0036.png'.
   at: load_image (core/io/image_loader.cpp:102)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Failed to load image. Error 16
   at: load_from_file (core/io/image.cpp:2787)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
WARNING: Not a PNG file
     at: check_error (drivers/png/png_driver_common.cpp:57)
     GDScript backtrace (most recent call first):
         [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Condition "!success" is true. Returning: ERR_FILE_CORRUPT
   at: png_to_image (drivers/png/png_driver_common.cpp:70)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Error loading image: 'user://terrain/kurashiki2/lod2/okayama/tex0037.png'.
   at: load_image (core/io/image_loader.cpp:102)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Failed to load image. Error 16
   at: load_from_file (core/io/image.cpp:2787)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
WARNING: Not a PNG file
     at: check_error (drivers/png/png_driver_common.cpp:57)
     GDScript backtrace (most recent call first):
         [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Condition "!success" is true. Returning: ERR_FILE_CORRUPT
   at: png_to_image (drivers/png/png_driver_common.cpp:70)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Error loading image: 'user://terrain/kurashiki2/lod2/okayama/tex0038.png'.
   at: load_image (core/io/image_loader.cpp:102)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Failed to load image. Error 16
   at: load_from_file (core/io/image.cpp:2787)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
WARNING: Not a PNG file
     at: check_error (drivers/png/png_driver_common.cpp:57)
     GDScript backtrace (most recent call first):
         [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Condition "!success" is true. Returning: ERR_FILE_CORRUPT
   at: png_to_image (drivers/png/png_driver_common.cpp:70)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Error loading image: 'user://terrain/kurashiki2/lod2/okayama/tex0040.png'.
   at: load_image (core/io/image_loader.cpp:102)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Failed to load image. Error 16
   at: load_from_file (core/io/image.cpp:2787)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
WARNING: Not a PNG file
     at: check_error (drivers/png/png_driver_common.cpp:57)
     GDScript backtrace (most recent call first):
         [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Condition "!success" is true. Returning: ERR_FILE_CORRUPT
   at: png_to_image (drivers/png/png_driver_common.cpp:70)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Error loading image: 'user://terrain/kurashiki2/lod2/okayama/tex0042.png'.
   at: load_image (core/io/image_loader.cpp:102)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
ERROR: Failed to load image. Error 16
   at: load_from_file (core/io/image.cpp:2787)
   GDScript backtrace (most recent call first):
       [0] <anonymous lambda> (res://scripts/terrain_lod2.gd:174)
WARNING: LOD2 のテクスチャが読めない: user://terrain/kurashiki2/lod2/okayama/tex0035.png
     at: push_warning (core/variant/variant_utility.cpp:1033)
     GDScript backtrace (most recent call first):
         [0] _load_textures (res://scripts/terrain_lod2.gd:205)
         [1] load (res://scripts/terrain_lod2.gd:55)
         [2] _build_field_buildings (res://scripts/colony_props.gd:258)
         [3] _build_terrain_buildings (res://scripts/colony_props.gd:235)
         [4] _ready (res://scripts/colony_props.gd:88)
WARNING: LOD2 のテクスチャが読めない: user://terrain/kurashiki2/lod2/okayama/tex0036.png
     at: push_warning (core/variant/variant_utility.cpp:1033)
     GDScript backtrace (most recent call first):
         [0] _load_textures (res://scripts/terrain_lod2.gd:205)
         [1] load (res://scripts/terrain_lod2.gd:55)
         [2] _build_field_buildings (res://scripts/colony_props.gd:258)
         [3] _build_terrain_buildings (res://scripts/colony_props.gd:235)
         [4] _ready (res://scripts/colony_props.gd:88)
WARNING: LOD2 のテクスチャが読めない: user://terrain/kurashiki2/lod2/okayama/tex0037.png
     at: push_warning (core/variant/variant_utility.cpp:1033)
     GDScript backtrace (most recent call first):
         [0] _load_textures (res://scripts/terrain_lod2.gd:205)
         [1] load (res://scripts/terrain_lod2.gd:55)
         [2] _build_field_buildings (res://scripts/colony_props.gd:258)
         [3] _build_terrain_buildings (res://scripts/colony_props.gd:235)
         [4] _ready (res://scripts/colony_props.gd:88)
WARNING: LOD2 のテクスチャが読めない: user://terrain/kurashiki2/lod2/okayama/tex0038.png
     at: push_warning (core/variant/variant_utility.cpp:1033)
     GDScript backtrace (most recent call first):
         [0] _load_textures (res://scripts/terrain_lod2.gd:205)
         [1] load (res://scripts/terrain_lod2.gd:55)
         [2] _build_field_buildings (res://scripts/colony_props.gd:258)
         [3] _build_terrain_buildings (res://scripts/colony_props.gd:235)
         [4] _ready (res://scripts/colony_props.gd:88)
WARNING: LOD2 のテクスチャが読めない: user://terrain/kurashiki2/lod2/okayama/tex0040.png
     at: push_warning (core/variant/variant_utility.cpp:1033)
     GDScript backtrace (most recent call first):
         [0] _load_textures (res://scripts/terrain_lod2.gd:205)
         [1] load (res://scripts/terrain_lod2.gd:55)
         [2] _build_field_buildings (res://scripts/colony_props.gd:258)
         [3] _build_terrain_buildings (res://scripts/colony_props.gd:235)
         [4] _ready (res://scripts/colony_props.gd:88)
WARNING: LOD2 のテクスチャが読めない: user://terrain/kurashiki2/lod2/okayama/tex0042.png
     at: push_warning (core/variant/variant_utility.cpp:1033)
     GDScript backtrace (most recent call first):
         [0] _load_textures (res://scripts/terrain_lod2.gd:205)
         [1] load (res://scripts/terrain_lod2.gd:55)
         [2] _build_field_buildings (res://scripts/colony_props.gd:258)
         [3] _build_terrain_buildings (res://scripts/colony_props.gd:235)
         [4] _ready (res://scripts/colony_props.gd:88)
```



