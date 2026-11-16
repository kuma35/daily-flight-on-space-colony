# tools/plateau/plans — 地形の生成に使う、小さな設定(ユーザーの決定)

PLATEAU から帯(陸)を作るときの、**ユーザーの決定**を置く。
サイズが小さく、作り直しに必須なので、リポジトリで管理する
(ユーザー判断 2026-11-12)。生成したデータそのもの(帯・建物・
写真・生の GML)は、リポジトリの外
(`~/work/daily-flight-on-space-colony-data/`)のまま。

| ファイル | 中身 | 作る・使うツール |
|---|---|---|
| `<陸>_cut_plan.json` | 切り出しの計画(中心・方位・長さ・幅・区間・目印の位置) | `cut_planner.py` の「計画を保存」→ `strip_segments.py --plan` |
| `<陸>_lod2_picks.json` | 地図で選んだ LOD2 の建物(gml:id と名前) | `lod2_map.py` の「picks.json を保存」→ `lod2_to_strip.py --picks` |
| `<陸>_lod2_numbers.json` | 地図の番号(gml:id → No.)。作り直しでも同じ建物は同じ番号 | `lod2_map.py` が読み書き |
| `<陸>_lod2_adjust.json` | 建物ごとの個別調整(`sink_m`・`terrain_pad`) | `terrain_pads.py`・`lod2_to_strip.py --adjust` |

- `city.py <都市> plan` / `lod2-map` で配った地図(`map_server.py`)
  からの「保存」は、**ここへ直接書かれる**(2026-11-14)。HTML をファイルとして
  直接開いたときだけ、ブラウザのダウンロードになる: そのときは、
  `*_cut_plan.json`・`*_lod2_picks.json` を `~/Downloads/` から、ここへ置く
  (同名で上書き)。
- `lod2_map.py` は、`--picked` の指定が無ければ、まずここの
  `<陸>_lod2_picks.json` を読む(無ければ、出力の HTML と同じ
  フォルダ = 旧い置き場所。両方にあって中身が違えば警告して
  ここを使う)。番号(numbers)もここ → 旧い置き場所 → 前の版の
  HTML の順に読み、書くのは必ずここ。`--land` を省くと、出力
  の HTML の名前 `<陸>_lod2_….html` から陸を推定する。
- picks・numbers・adjust は gml:id(PLATEAU の建物の識別子)と
  名前(GML の `gml:name` か、ユーザーが付けたもの)だけで、座
  標・形状は含まない。`*_cut_plan.json` は、ユーザーが指定した
  中心の緯度経度 1 点と、目印の帯の座標(軸方向・横方向の m)を含む(PLATEAU 由来ではない)。
- numbers は候補の全棟の gml:id を含む(PLATEAU の識別子の一覧)。
  (問い合わせ B は「承認不要・出典のみ」と回答があったので、履歴から消す必要は
  なくなった。2026-11-16。`INQUIRY-LICENSE.md` §6.1)。
- **名前(`gml:name`)には、個人の医院・商店の名前が入りうる**。picks・adjust の
  名前は、2026-11-17 に全件を確認した(個人の医院は無い。施設・商業ビル・寺社など)。
  ログや記録(貼り付けた出力など)に名前を残すときは、個人の医院・商店は伏せる。
- 作り直しで要らなくなる中間生成物(`*_coverage.json`、地図の
  HTML、`*_numbers.json` 以外の生成物)は、リポジトリの外のまま。
