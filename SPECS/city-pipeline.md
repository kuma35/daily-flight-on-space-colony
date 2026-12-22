# 都市の追加(city.py)— どの都市でも切り出せる・AI なしで回す

(2026-11-14 作成。ユーザー要望: 地形切り出しツール・LOD2 選択ツール・作成スクリプトを、どの都市を中心にしても使えるようにする。
AI を介さず動くことを目指し、その実現性を検討する。例として浜松市。切り出し範囲の決定と LOD2 の選定は、ユーザーが決める)

## 概要

PLATEAUの3D都市リストに載っている都市(市町村その他)を選んで、
その都市と、必要ならば隣接市含めて、
コロニー内の「陸」(最大 3.14km x 30km)を切り出す。

## 全体の流れ

0. if(ゲーム導入時?) PLATEAU索引作成(for suggest)
1. 都市追加都度: 識別子決定、設定フォルダ用意、切り出し範囲決定、地形・航空写真切り出し、LOD1建造物,LOD2建造物,ゲームに追加
2. 都市割当都度: 追加済みの都市を sector 0,2,4のいずれかに割当(差し替え)
3. エアレース通過リング、標的バルーン: 都市ごとに(追加で)設定。都市を入れ替えるとこれらも入れ替わる。

## 簡単な使い方

**準備**: リポジトリ直下で `bash tools.sh`(Windows は `tools.bat`)。`.venv` が無ければ作り、
`requirements.txt` を入れて(初回と、`requirements.txt` が変わったとき)、`.venv` が有効な shell に入る(`exit` で戻る。以下の `python3` が venv のものになる)。
`bash tools.sh python3 tools/city.py ...` は 1 回だけ実行(Windows の `tools.bat` では `python tools\city.py ...`。venv に `python3` は無い)。`source tools.sh` は、今の shell で有効にする。


以下、 岡山市を例に使い方を説明する。

## ゲーム導入時(初回)のみ全国の PLATEAU の索引作成。

指定の都市の隣接市がどれどれかを調べる(suggest コマンド)ために、 
PLATEAUサイトにアクセスし、全国の PLATEAU の索引を作り、保存する。
ゲーム導入時に1回だけ実行すれば、 以後の作業では都度行う必要はない。
(約 3 分)


```sh
python3 tools/city.py catalog build
```

## 都市追加都度

「陸」の都市を追加・差し替えしたい時に行う。

### 流れ
疑似コード
```C
init;    // 都市検索・決定・設定ファイル・フォルダ作成
doctor;  // 当該都市に必要なデータがあるかどうか
if (doctor結果がNG) exit;  // 必要データ無し。処理続行不可。
// suggest は、 plan の保存まで1度は行う必要あり do-while
do while (地形切り出し終了まで) {
  coverage;
  plan;  // 切り出しツールを表示・決定・保存
  if (隣接市を追加したい?) { 
    suggest; //  決定した地形帯が掛かる隣接市をリスト
	add; // 隣接市を追加
  }
}
terrian;
strip;
photo;
bldg;
if (LOD2建物が欲しいか) {
  lod2-map;
  bldg;
  lod2;
}
install
```

### 指定の都市がPLATEAUに存在するか+初期設定(init)

- 指定の都市のデータがPLATEAUに存在するかどうか <検索語> で検索。
- あれば、 <識別子> の名前でこのゲーム内で扱う。
- <識別子> の名前で必要なフォルダや設定ファイルの初期設定を行う。

書式
```text
python3 tools/city.py init <識別子> <検索語>
```

例:
```text
python3 tools/city.py init okayama 岡山
```

**識別子**: 内部で使う任意の名前(自分で決める)。 **半角の英小文字で始まり、英小文字・数字・`_` だけ(32文字まで)**。

例: `okayama`, `hamamatsu`, `toyohashi2`

設定ファイル(`tools/plateau/cities/<識別子>.json`)や、
作業フォルダ(`cities/<識別子>/`)や、
ゲームのライブラリ(`terrain_library/<識別子>/`)や
計画(plan)のファイル名に使われる。 市の名前(読み)と同じでなくてよいが、 **他の都市と重ならない** こと。

例: `tools/plateau/cities/okayama.json`, `cities/okayama/`, `terrain_library/okayama`

**検索語**: PLATEAU の目録を探す語
(**日本語の市区町村名**。例: `岡山`・`浜松`)。 候補が 0 件なら、 PLATEAU に その市が無い(例: 笠岡市)。

候補が複数ある場合は、番号付きで候補の一覧を表示します(そして実際の設定は行われない)。
この場合は改めて `--pick <N> ` オプションを付けて指定する。

```text
python3 tools/city.py init <識別子> <検索語> --pick <N>
```

例:
```text
python3 tools/city.py init okayama 岡山 --pick 1

```

### 指定の都市のデータが揃っているかどうか調査(doctor)

都市のZIPの目次を調べる(地形の種類・量・建物の形式・LOD2 の有無)。
ここでNG が出たら、 ここで都市追加中止。この都市を追加することは出来ない。

書式:
```text
python3 tools/city.py <識別子> doctor
```

例:
```sh
python3 tools/city.py okayama doctor
```

### 地形切り出し範囲決定(coverage,plan,suggest,add)

(まだ書いてない)


## 簡単な手順

**順番は、`init`(当該都市の設定を作る)→ `plan`(地図で切り出す範囲を決める)→以降は機械的**。
`init` を飛ばして `plan` をしても、設定が無いので動かない。
現在の状態と次にやることが知りたい時は、いつでも `status` 。

**`init` の 2 つの引数**: `python3 tools/city.py init <識別子> <検索語>`

- **識別子**: 内部で使う名前(自分で決める)。**半角の英小文字で始まり、英小文字・数字・`_` だけ(32 字まで)**。
  (例: `okayama`・`hamamatsu`・`toyohashi2`)
  識別子は市の名前と同じでなくてよいが、**他の都市と重ならない**こと。
  識別子の用途:
  - 設定ファイル(`tools/plateau/cities/<識別子>.json`)
  - 作業フォルダ(`cities/<識別子>/`)
  - ゲームのライブラリ(`terrain_library/<識別子>/`)
  - 計画のファイル名
- **検索語**: PLATEAU の目録で都市を探す語(**日本語の市区町村名**。
  例: `岡山`・`浜松`)。結果の候補が 0 件なら、PLATEAUに その市が無い(例: 笠岡市)。

```sh
# 0. 初回だけ: 全国の PLATEAU の索引を作る(約 3 分。以後は不要。隣の市を探す suggest に使う)
python3 tools/city.py catalog build

# 1. 設定を作る(init): 識別子 okayama、検索語「岡山」
python3 tools/city.py init okayama 岡山              # 候補の一覧(番号つき)が出る: 1. 岡山市(2025 年度)、2. 岡山市(2024 年度)
python3 tools/city.py init okayama 岡山 --pick 1     # 1 番(最新)で、tools/plateau/cities/okayama.json ができる
#    セクタは、ここでは決めない(あとで assign で割り当てる)。設定の display・params は、必要なら、ファイルを開いて直す

# 2. 事前検査・範囲の列挙・地図
python3 tools/city.py okayama doctor                  # ZIP の目次を調べる(地形の種類・量・建物の形式・LOD2 の有無)。NG が出たら、ここで止まる
python3 tools/city.py okayama coverage                # データのある範囲を列挙
python3 tools/city.py okayama plan                    # 地図が開く: 帯の位置・方位・長さを決めて「保存して終了」
#    決めずに止めるなら「保存せずに中断」(終了コード 2)。計画は tools/plateau/plans/okayama_cut_plan.json に保存される

# 3. 隣の市が要るか(帯が市境をまたぐ)を調べて、足す
python3 tools/city.py okayama suggest                 # 帯にデータがかかる都市と、地形の被覆の表
python3 tools/city.py okayama add 33202               # 例: 倉敷市(市区町村コード 33202)を足す。コードか検索語(add 倉敷)
python3 tools/city.py okayama coverage                # 足したら、範囲を取り直す

# 4. 作る(順番に。各段階は、入力が変わっていなければ飛ばす。中断しても続きから)
python3 tools/city.py okayama terrain                 # 地形(ダウンロード・解析。数分〜十数分)
python3 tools/city.py okayama strip                   # 帯の切り出し
python3 tools/city.py okayama bldg                    # 建物(取得 + 箱化)
python3 tools/city.py okayama photo                   # 航空写真(取得 + 焼き込み)
#    (任意)LOD2: python3 tools/city.py okayama lod2-map → 地図で選んで「保存して終了」→ bldg をもう一度 → lod2
python3 tools/city.py okayama install                 # ゲームのライブラリへ
python3 tools/city.py okayama course                  # (任意)エアレースのリングと射撃のバルーンを、帯の上に置く(下の「コース」)
python3 tools/city.py okayama check                   # 出来上がりの検査
python3 tools/city.py list                            # 作成済みの都市の一覧(進み・ライブラリ・割り当て)
python3 tools/city.py slots                           # セクタ 0・2・4 の、いまの割り当て
python3 tools/city.py assign 4=okayama                # セクタ 4 へ割り当てる(軽い処理。ゲームを終了してから)。まとめて: assign 0=kurashiki 2=okutama 4=okayama
#    (assign の前に、install でライブラリへ入れる。割り当て = 都市をセクタに置く。データはセクタに依存しないので、あとから何度でも替えられる)
```
- 手順 4 は、計画ができたあと、`python3 tools/city.py okayama all`(terrain → … → check)で、まとめて回せる(LOD2 の選定は含まない)。
- 迷ったら `python3 tools/city.py okayama status`(段階ごとの状態と、次にやること)。`python3 tools/city.py`(引数なし)で、この使い方の要約が出る。
- 識別子を間違えて作ったら、`tools/plateau/cities/<識別子>.json` を消して、`init` をやり直す(作業フォルダ `cities/<識別子>/` は、データ置き場の下。消してよい)。
- ライセンス: 初めての市は、PLATEAU のデータセットのページで利用条件を確かめ、`INQUIRY-LICENSE.md` の表と `CREDITS.md` に行を足す(`check` が `CREDITS.md` を検査する)。

## 使い方(AI なしの手順。コマンドの一覧)

前提: Python 3(numpy・scipy・Pillow)、Godot 4.7。データ置き場は環境変数 `FLIGHT_DATA`(既定 `~/work/daily-flight-on-space-colony-data/plateau`。git の外)。

```sh
python3 tools/city.py init <名前> <検索語> [--pick N]   # 設定の雛形を作る(PLATEAU を検索)。例: init hamamatsu 浜松 --pick 1
#   → tools/plateau/cities/<名前>.json を確かめる(display・sector・params)。ライセンスは、データセットのページで確かめ、
#     INQUIRY-LICENSE.md の表と CREDITS.md に行を足す(check が、CREDITS.md の行を検査する)
python3 tools/city.py <名前> doctor      # ZIP の目次を調べる(地形の種類・桁数・量、建物の足跡の種類、LOD2 の有無)。問題があれば、ここで止まる
python3 tools/city.py <名前> coverage    # データのある範囲(3 次メッシュ)を列挙
python3 tools/city.py <名前> plan        # 計画の地図を配る(ブラウザが開く)。範囲を決めて「保存して終了」(plans/ へ直接保存)。決めずに止めるなら「保存せずに中断」
python3 tools/city.py <名前> doctor      # 計画ができたら、もう一度(取得量の見積もり)
python3 tools/city.py <名前> terrain     # 地形(ダウンロード・解析。キャッシュあり)
python3 tools/city.py <名前> strip       # 帯の切り出し
python3 tools/city.py <名前> bldg        # 建物(取得 + 箱化)
python3 tools/city.py <名前> photo       # 航空写真(取得 + 焼き込み)
python3 tools/city.py <名前> lod2-map    # (任意)LOD2 の建物を選ぶ地図。選んで保存。→ bldg をもう一度(足切りの例外を反映)→ lod2
python3 tools/city.py <名前> install     # ゲームのライブラリへ(user://terrain_library/<名前>/)
python3 tools/city.py <名前> course      # (任意)エアレースのリングと射撃のバルーンを置く編集ページ(install のあと。下の「コース」)
python3 tools/city.py <名前> airport     # (任意)空港(固定のレイアウト)を置く編集ページ(install のあと。`SPECS/airport.md`)
python3 tools/city.py <名前> gacha [--name N]  # (任意)ワールドガチャの地形(複数)を貼った、派生の陸 <名前>_gacha_<N> を作る計画のページ(install のあと。`SPECS/worldgacha.md`。取り込みは gacha.py import)
python3 tools/city.py <名前> check       # 出来上がりの検査
python3 tools/city.py list / slots                      # 一覧と、いまの割り当て
python3 tools/city.py assign 0=<名前> 2=<名前> 4=<名前>   # セクタへ割り当てる(軽い処理。ゲームを終了してから)。→ ゲームで確認。外す: unassign <名前|セクタ>
```
`all` は、計画があれば terrain から check までを順に回す(対話の段階は含まない)。`status` で、各段階の状態(済・古い・未)と次にやることが分かる。
各段階は、入力(設定・計画・上流の段階)のハッシュを記録し、変わっていなければ飛ばす。中断しても続きから再開できる。`--force` で再実行。
記録には、実行ごとの識別子も入れ、**下流の入力に含める**(`--force` やツールの修正で上流の出力が変われば、入力が同じでも、下流が「古い」になる)。実行の前に記録を消す(失敗したとき、古い記録が「済」のまま残らない)。
建物の生の GML(`bldg_raw_<鍵>/`)は、ZIP の URL と計画ごとに別のフォルダ(年度の更新・計画の変更で、古い GML を使い回さない)。古い鍵のフォルダは、`bldg` の成功後に消える。

## 任意の中心都市の指定と、隣接都市の追加

**「中心都市」は、設定ではなく、地図の帯の位置で決まる**。設定の `datasets` は「どの PLATEAU の ZIP を使うか」だけ。

**1. 任意の都市を中心にする(目録の約 307 市区町村のどれでも)**
```sh
python3 tools/city.py catalog build            # 初回だけ: 全国の PLATEAU の索引(ZIP の目次だけ。約 3 分)。`catalog 浜松` で一覧・検索
python3 tools/city.py init <名前> <検索語>      # 候補の一覧(PLATEAU が無い市は 0 件)。例: init hamamatsu 浜松
python3 tools/city.py init <名前> <検索語> --pick N   # 設定を作る
python3 tools/city.py <名前> doctor → coverage → plan   # 地図で帯を置く
```
**2. 中心都市だけで足りないとき(隣接都市を足す)**
```sh
python3 tools/city.py <名前> suggest           # 計画の帯にデータがかかる都市を、索引から機械的に絞る(地形の被覆つき)
python3 tools/city.py <名前> add <コード|検索語>  # 設定の datasets へ足す(suggest --add --yes で、候補をまとめて)
python3 tools/city.py <名前> coverage → terrain …   # 足した分が「古い」になるので、取り直す
```
- **絞り方**: 行政界(隣接)や代表点の距離で推定しない(広い市で外れる)。**全国の PLATEAU の ZIP の目次(メッシュコード)の索引**と、計画の帯を、位置で突き合わせる。
  帯にメッシュが 1 つでもかかる都市が候補。表に、地形・建物・LOD2 のファイル数、取得量の見積もり、**帯の%**(その市の地形メッシュがかかる帯の割合。大きい順に並ぶ)、**新規下限%**(今の設定の市のメッシュの外にある分。下限)、注意(LOD3 のみ・地形なし・LOD2 のテクスチャ無し)が出る。
  市境のメッシュは、隣の市のデータにも入っている(各市は自分の市域の中だけを持つ)ので、メッシュの名前で見た被覆は、実際より大きく出る(豊橋の計画: 99 %、実際の地形の被覆は 82 %)。目安として使う。
  実地: 豊橋の計画 → 設定の 3 市 + 候補の岡崎市(3 %)。奥多摩の帯(初期案)→ 青梅市(55 %)・檜原村(66 %)・あきる野市・日の出町など。
- 索引は、市ごとの最新の年度だけ(`catalog build --all-years` で年度違いも。更新のとき、目録から消えた項目・古い年度の項目は外す)。ZIP の本体は取らない(目次の範囲指定。並列 3・待ち時間つき。1 回だけ)。
  名前の規則: 地形・建物の GML は、`_op` の付かない名前(例: `533966_dem_6697.gml`、`60403404_bldg_6697.gml`)もあり(16 市町村・185 ファイル)、どちらも読む(2026-11-14。`doctor` で見つかる形式の差)。置き場: `<データ置き場>/catalog/index.json`。
- 被覆は、帯の標本点(250 m 刻み × 横 5 点)のうち、地形のメッシュがある割合(メッシュ名の位置。中身が空の海・市域の外は分からない)。索引は 307 件・1.3 MB・作成 約 3 分(2026-11-14 に実測)。
- 限界: PLATEAU が無い市(例: 笠岡市)・地形が LOD3 だけの市。**隣の市の LOD2 も使える**(下の「LOD2(複数の市)」)。

## 設定ファイル `tools/plateau/cities/<名前>.json`

リポジトリで管理する(小さい。URL と、決定した値だけ)。生成物は、データ置き場の `cities/<名前>/`(git の外)。

| キー | 意味 |
|---|---|
| `name` | 都市の名前(半角英数。ファイル名と同じ) |
| `display` | 日本語名 |
| `sector` | **任意**(`init` は書かない = セクタ未割り当て)。陸のセクタ(0・2・4)の「既定の割り当て」の目安。割り当ては `city.py assign` で、あとから決める(下の「選択方式」) |
| `datasets[]` | PLATEAU の ZIP の一覧。`name`・`romaji`・`display`・`code`・`fiscal_year`・`zip_url`・`dem`(`std` = 地形 LOD1 相当 / `lod3` / `any` / `none`)・`bldg`(建物を取る)・`lod2`(互換のために残している。今は使わない。LOD2 の画像は、建物を取る全データセットの ZIP から、その建物の市の ZIP を読む) |
| `plan` | 計画の JSON(`tools/plateau/plans/` の下。既定 `<名前>_cut_plan.json`) |
| `params.mapping` | 地形の貼り付け方(`plane` / `cylinder`。場所ごとに決める。`terrain-design.md`) |
| `params.zero` | 高度 0。`auto:60`(帯の範囲の標高の 60% 点)または標高(m) |
| `params.valley` | true = 渓谷の型(奥多摩と同じ処理。下の「渓谷の型」)。`mapping = plane`・`zero = auto`・`water = true`・`lake_level` 既定・建物の足切りを厳しめ(2・6・6・切り抜きなし)にする。個別に上書きできる |
| `params.water` | true = 水部モデルを使う(`wtr_to_grid.py`。湖・川を flags に立て、高さを水面にする)。PLATEAU の地形の都市だけ |
| `params.lake_level` | 水面の補正(`lake_level.py`)。`extend_max`(600 m)・`min_cells`(5000)・`edge_wall`(40 m)・`edge_band`(18)・`edge_margin`(30)・`edge_taper`(60)・`edge_seed`(1)。`false` で補正だけ外す。`water = true` かつ `mapping = plane` が必要 |
| `params.bldg` | 足切り `max_spread`・`min_side`・`min_height`・`allow_cut` |
| `params.photo` | `cell`(m/画素。2)・`zoom`(16) |
| `params.lod2.max_texture` | LOD2 のテクスチャの長辺の上限(px) |
| `landmarks[]` | 地図の目印(`name`・`lat`・`lon`)。任意 |
| `legacy_pipeline` | true = 旧い経路で作った都市(倉敷・奥多摩)。city.py では再生成できない(記録用) |

出典の都市名(`public_meta.CITY_NAMES`)は、この `datasets[].romaji` と `display` から作る(設定が唯一の記録)。

## 工程と、各ツール

| 段階 | 呼ぶツール | 出力(`<データ置き場>/cities/<名前>/`) | 所要時間の目安 |
|---|---|---|---|
| coverage | `cut_coverage.py` | `coverage.json` | 数秒 |
| plan | `cut_planner.py` + `map_server.py` | `planner.html` / `plans/<名前>_cut_plan.json` | ユーザーの作業 |
| terrain | `dem_mosaic_multi.py` | `region/`(地域格子) | 豊橋 + 湖西 + 豊川(124 ファイル)で 約 11 分。キャッシュ済みなら数秒 |
| strip | `strip_segments.py` | `strip/` | 数秒 |
| bldg | `bldg_fetch.py` + `bldg_to_strip.py` | `bldg_raw/`・`bldg_strip/` | 豊橋 約 2 分 |
| photo | `photo_fetch.py` + `photo_bake.py` | `strip/photo.webp`(2 m で 約 73 秒) | 数百タイルの取得を含む |
| lod2 | `lod2_to_strip.py` | `lod2/` | 選定の数による |
| install | (コピー) | `user://terrain_library/<名前>/` | 数秒 |

## 渓谷の型(`params.valley`。奥多摩と同じ処理。2026-11-22)

急峻な渓谷(奥多摩など)は、地形(起伏)を**平面**に貼り(崖を保つ)、湖の水面**だけ**を円筒に沿わせる(平面の水面は、中心から離れると床より下へ傾くため)。通常の都市(`valley` なし)は、これまでどおり(`mapping = cylinder`、水部なし)。

設定(`tools/plateau/cities/<名前>.json`):
```json
"params": {"valley": true}
"params": {"valley": true, "lake_level": {"extend_max": 300}, "zero": "auto:30"}   // 個別の上書き
"params": {"valley": true, "lake_level": false}                                     // 水面の補正だけ外す
```
通常との違い(段階ごと):

| 段階 | 通常 | 渓谷の型 |
|---|---|---|
| terrain | `dem_mosaic_multi.py` | 同じ + `wtr_to_grid.py`(水部モデルを、同じ格子へ。複数の市の ZIP も可) |
| strip | `strip_segments.py --mapping cylinder` | `strip_segments.py --mapping plane --water --zero auto`(高度 0 = 川の水面の 1% 点。湖・川の flags)→ `lake_level.py`(`strip_raw/` → `strip/`。大きい湖が無ければ、そのまま写す) |
| bldg | 足切り 15・10・12 m | 足切り 2・6・6 m(`bldg_to_strip.py` が、湖・川・尾根の斜面を除く) |

- 検証: 奥多摩の地域格子で、`strip_segments.py --water` + `lake_level.py` が、現行の `okutama_strip_lake` と**高さ・flags とも一致**(最大差 9e-5 m、flags の違い 0)。
- 奥多摩そのもの(`okutama.json`)は `legacy_pipeline`(軸の始め側へずらし済み。建物の選定も旧い)のままで、再生成しない。新しい渓谷は、`valley` の設定で作る。
- 水が地形の格子に 1 つも無い(水部の GML が無い・水の升が 0)と、terrain 段階が止まる(`wtr_to_grid.py`)。`lake_level` は `true`(既定値)/ `false` / 辞書。`wtr_to_grid.py` は ZIP の水部を全部読む(範囲で絞らず、キャッシュも無い。terrain を作り直すたびに取り直す)。
- 水部モデルが無い(`udx/wtr/` が無い)ZIP だけの都市では、`wtr_to_grid.py` が止まる(`valley` は使えない)。川が無いと `zero = auto` が使えない(`auto:<パーセント>` か標高 m)。
- 建物(`bldg_to_strip.py`)は、補正後の帯を使う(奥多摩の旧い経路の `lake_level.py --buildings` は使わない)。旧い経路は、湖(8 近傍へ広げた範囲)と尾根にかかる棟を、`lake_level.py --buildings` で省いていた。新しい経路は、`bldg_to_strip.py` の湖・川・斜面の足切りだけ。**実測(奥多摩・同じ足切り): 旧 357 棟 / 新 360 棟(新しい方が 3 棟多い。湖の岸・尾根の際の棟)**。気になるなら `hidden_buildings.cfg` で消す。
- 未確認: `city.py` を通した実データの通し実行(取得に ZIP 約 500 MB が要る)。部品ごとの検査と、設定の読み込みの検査までは済み。

## 選択方式(ライブラリと枠)

- **ライブラリ** `user://terrain_library/<都市>/`: しまってある都市(元のデータ)。`install` が入れる。消さない。
- **枠** `user://terrain/<都市>/`: ゲームが読む場所(使用中)。`meta.json` の `sector` でセクタが決まる。**ゲームと既存の検査は、これまでどおりここだけを読む**(GDScript の変更なし)。
- **割り当ては軽い**(ミリ秒。リンクと `meta.json` の `sector` の書き換えだけ。データは、セクタの中心からの角度で持つので、セクタに依存しない)。
  `python3 tools/city.py assign 0=kurashiki 2=okutama 4=hamamatsu`(まとめて。**実行の前に**全部を検査し、1 つでも駄目なら何も変えない。入れ替えも 1 回の指定でできる。実行中のディスク・権限の失敗は、ここまでに適用した分を知らせて止まる)、`assign <都市> <セクタ>`(1 つ)、
  `unassign <都市|セクタ>`(外す。ライブラリには残る)、`list`(作成済みの都市の一覧: 進み・ライブラリ・割り当て)、`slots`(いまの割り当て)。ゲームを終了してから実行する。
  セクタ 0 は部屋・家のある陸(`home.cfg` の建物の行は、その都市の表の行を指す = `pick_home.py` で選び直す)、セクタ 2 は仮のエアレースのコース(奥多摩を前提)。割り当て時に、この注意が出る。
- セクタ未割り当てで作った都市(`init` で `--sector` を省く)は、仮のセクタ 0 で作り、ライブラリの `meta.json` に `sector_unassigned: true` が付く。`assign` が、枠の `meta.json` に `sector` を書く。
- `tools/city_slots.py use <都市> [--sector N] [--copy]`(`assign` の下の道具): ライブラリの都市を枠へ置く。ファイルはライブラリへのシンボリックリンク(既定)かコピー。`meta.json` だけ、置くセクタを書いた実ファイル
  (高さ・建物・写真・LOD2 は、セクタの中心からの角度で持つので、別のセクタへ置ける)。同じセクタの別の都市は、枠から外れる(ライブラリには残る)。
- `slots`(一覧)・`unuse <都市>`(枠から外す)・`migrate --yes`(旧い実フォルダを、ライブラリへ移す。元は `<データ置き場>/backup/` へ退避)。
- **2026-11-14 に、倉敷・奥多摩・豊橋を移行した**(再計算なし)。退避: `<データ置き場>/backup/terrain_legacy_<都市>_20261114/`。
- `terrain_variant.py`(同じ都市の版の切り替え)は、そのまま使える。リンクの先(ライブラリ)へは書かず、その枠を実フォルダの版に置き換える(以後は旧い実フォルダ扱い)。
  `city_slots.py` の管理へ戻すには、`migrate --yes --replace-library`(ライブラリの元の都市は `<データ置き場>/backup/` へ退避し、今の実フォルダを正とする)。
- ゲーム内の UI(☰ で都市を選ぶ)は作っていない(再起動が要るため。将来の課題)。
- `use`・`unuse`・`migrate` は、Godot が動いていると止まる(`--force` で無視)。`use` は一時フォルダで作ってから置き換える(途中で失敗しても、枠は元のまま)。都市の名前は、半角の英小文字・数字・_ だけ(パスの文字を断る)。
- `city.py <都市> install` の最後に、その都市が枠にあれば、**枠を置き直す**(枠の `meta.json` がライブラリと食い違うのを防ぐ)。`check` は、枠のリンク切れ・`meta.json` の食い違いも調べる。
- 別 PC 用のキット(`tools/package_test_kit.sh`)は、枠のリンクの先を実ファイルにして入れる(`.from_library` は除く)。

## 地図の保存(`map_server.py`)

`plan` と `lod2-map` は、地図を 127.0.0.1 だけで配り、ブラウザの「保存」を `tools/plateau/plans/` へ直接書く(`~/Downloads` の経由なし)。ポートは都市ごとに決まった番号(ブラウザの下書きが残る)。
**ほかのウェブページからの書き込みを防ぐ**: POST は、Host = `127.0.0.1:<ポート>`、Origin が同じ origin、Content-Type = JSON、起動ごとの合言葉(`X-Save-Token`)が一致、のすべてを満たすときだけ受ける。
書けるのは、`<都市>_cut_plan.json`・`<都市>_lod2_picks.json` の JSON だけ。HTML をファイルとして直接開いたときは、これまでどおり、ダウンロードになる(`--no-serve`)。

## AI なしで回せるか(実現性の評価。2026-11-14)

**結論: 標準的な PLATEAU(v2〜v5 の CityGML)の都市なら、実現できる**(浜松市と、豊橋の再生成で確かめた)。限界は、未知の形式への対応(コードの修正が要る)。
- **機械的にできる**: 範囲の列挙、地形の取り込み・連結(キャッシュ・再開つき)、帯の切り出し、建物の取得と箱化、航空写真の取得・焼き込み、LOD2 の変換、ライブラリへの配置、検査、出典の登録の検査。
- **ユーザーの判断が要る**: 切り出し範囲(地図)、LOD2 の選定(地図)、設定の値(貼り付け方・高度 0・足切り・写真の解像度)、取り込む市、どの都市をどのセクタに置くか。
- **AI(または開発者)が要る**: 新しい形式に当たったとき。`doctor` が、ZIP の目次と標本から、形式(地形の桁数・種類、建物の足跡の種類、LOD2 の有無)を調べて、未対応なら、**早く・分かりやすく止まる**。
  例: 浜松の建物は `lod0RoofEdge` が無く `lod0FootPrint` だけ(→ `bldg_to_strip.py` を対応させた)、地形は 8 桁メッシュ(→ `dem_mosaic_multi.py` を対応させた)。こういう差は、コードの修正になる。
- **再現性の検証**: 豊橋(multi)を、設定 + `city.py`(coverage・terrain・strip・bldg)だけで作り直し、既存のデータと比べた。
  **地域格子・帯の高さ・帯のフラグ・建物の表(1432 棟)が、すべて完全に一致**(最大差 0)。最初は、設定の高度 0 を 25.9 に丸めたため 1 cm の差が出た
  (正確な値 `25.890061187744138` にして一致)。教訓: 暗黙の値(`--zero`・足切りの閾値・`--allow-cut`・貼り付け方)は、丸めずに設定へ移す。
  この通し実行で、`dem_mosaic_multi.py` の取り残し(旧い定数)も見つかって直した。

## LOD2(複数の市)

**隣の市の LOD2 も、地図で選び、変換できる**(2026-11-14。以前は、画像の ZIP が 1 つだけだった)。
- **理由と修正**: 各建物のテクスチャは、**その建物の GML がある市の ZIP の中**を指す(`<app:imageURI>`)。以前の `lod2_to_strip.py` は、`--zip-url` 1 つからすべての画像を読んでいた
  (LOD2 が 1 つの市にしか無かった時期の実装)。別の市の建物では、画像が見つからないか、**同じ名前の別の市の画像を黙って貼る**恐れがあった。
  今は `--zip <市の名前>=<URL>` を市ごとに指定する。建物の市 = GML のファイル名の接頭辞(`bldg_fetch.py --prefix` の `<市>__`)。画像は、**その市の ZIP からだけ**読む(ZIP が指定されていなければ止まる)。
- **生成物の形**: `lod2/lod2.json`(統合した 1 つ。行 = `buildings.f32` の行)と、**市ごとのサブフォルダ**の画像 `lod2/<市>/tex0001.jpg`(連番は市ごと。3 次メッシュ番号を含めない)。
  `lod2.json` の部品の `image` は `lod2/` からの相対パス(`<市>/tex0001.jpg`)。各建物に `source`(市の名前)。`sources.plateau` は、使った ZIP すべて。市の接頭辞のない GML(旧い 1 市のデータ)は、平らな名前 `tex0001.jpg` のまま。
- **ゲーム側**(`scripts/terrain_lod2.gd`): 画像のパスを、ファイル名だけ(`get_file()`)から、安全な相対パス(`safe_rel`。`..`・絶対パスで `lod2/` の外へ出られない)に変えた。サブフォルダも、平らな名前も読める。検査: `terrain_lod2_check.gd`。
- **確認(2026-11-14)**: (1) 回帰: 豊橋の選定(203 棟)を、新しいツールで作り直し、現在のデータと比べた。**建物の差 0・画像 234 枚がバイト単位で一致**(違いは、各建物の `source` と画像のサブフォルダだけ)。
  (2) 複数の市: 豊川市の LOD2 の建物 30 棟(足切りを通ったもの)+ 豊橋市 6 棟を変換。`source` が `toyohashi`・`toyokawa`、出典が豊橋市・豊川市、画像が `toyohashi/`・`toyokawa/` に分かれ、豊川市の画像が、豊川市の ZIP の画像とバイト一致。
- `city.py <都市> lod2` は、建物を取る全データセットの ZIP を `--zip` で渡す(設定の `lod2` フラグは、もう要らない)。地図(`lod2-map`)は、複数の市の建物を、これまでどおり混ぜて表示する(選定は、そのまま)。

## 汎用化で直したこと(2026-11-14)

- `dem_mosaic_multi.py`: 格子の原点・基準緯度の固定を解消(全国の格子 + 基準緯度 0.25° 刻み。豊橋のキャッシュは旧い格子として、そのまま使える)、8 桁メッシュ(分割なし)、地形の種類(`--dem-kind` / `--kind`)、`--self-test`。
- `bldg_to_strip.py`: `lod0FootPrint` の足跡に対応(`lod0RoofEdge` を優先)。
- **`measuredHeight` が標高込みの GML**(2026-11-17。**早島町 2024 年度**で、7805 棟の 100 % が「`measuredHeight` = 底の標高 + `lod1Solid` の高さ」。倉敷市 1 %・岡山市 0 %・豊橋・浜松・奥多摩・倉敷(旧)は 0 ファイル): 平野の建物の高さの 90 パーセンタイルが 46.6 m(実際は 7.9 m)になり、低い建物が「超高層」になった(足切り `min_height` も通る)。`parse_buildings` が、GML 1 ファイルごとに「高さのある建物(底が 1 m 以上)5 棟以上のうち 90 % 以上で一致(誤差 0.05 m)」を調べ、一致したファイルは、高さを `lod1Solid` の高さ(最大 − 最小)で代える(`buildings.json` の `height_from_solid_files`、実行時に該当ファイル数を表示)。`cut_planner.py`・`slope_map.py` なども `parse_buildings` を通るので、同じ高さになる。建物の数・行番号が変わる(足切りの結果が変わる)ので、作り直したら `remap_rows.py` で、`home.cfg`・`hidden_buildings.cfg` を付け替える。
- `find_cliffs.py`: セクタ・格子の形を meta から。`cut_planner.py`・`slope_map.py`・`strip_cut.py`: 都市固有の既定値(豊橋・奥多摩)を外し、必須に。`lod2_map.py`: 見出し。`photo_fetch.py`: 年の範囲を現在の年から。
- `paths.py`: データ置き場・ユーザーデータの場所を 1 か所に(環境変数 `FLIGHT_DATA`・`FLIGHT_USERDATA`)。`terrain_variant.py`・`pick_home.py`・`find_cliffs.py` が使う。
- `public_meta.py`: 都市名を、設定から。`strip_review.py`: 奥多摩専用と明記(city.py は使わない)。

## 浜松市(PLATEAU 2023 年度。v4。22130)

- 地形: **8 桁メッシュ 605 ファイル(LOD1 相当。解凍後 24 GB・圧縮 2.1 GB)を使う**。9 桁の LOD3(5177 ファイル・解凍後 3.6 TB)は使わない(`dem: std`)。(`lod3` の指定も動くが、巨大なので使わない。)
- 建物: 487 ファイル(解凍後 4.1 GB)。足跡は `lod0FootPrint`。LOD2 の形状は、標本 24 ファイルの建物 28,843 棟のうち 318 棟(約 1 %)にある。**LOD2 のテクスチャ(appearance)は無い**。
- 設定: `tools/plateau/cities/hamamatsu.json`(セクタ 4 = 豊橋の枠。目印 6 つ)。

## PLATEAU の無い場所(標高タイル。2026-11-18)

PLATEAU の 3D 都市リストに無い都市(例: 笠岡市)や、地形が網羅されていない場所も、**地理院の標高タイル + 航空写真**で陸を作れる(建物は無し)。
ユーザー決定: **帯ごとに、地形は PLATEAU か標高タイルの一方だけ**(混ぜない。境の段差を出さない)。場所は、地名検索 + 地図で決める。

```sh
python3 tools/city.py init kasaoka 笠岡 --gsi               # 地理院の地名検索の候補(番号つき)。送るのは地名だけ
python3 tools/city.py init kasaoka 笠岡 --gsi --pick 1      # 設定を作る(terrain_source: gsi・datasets は空・目印に検索した場所)
#   緯度経度が分かるなら、外へ問い合わせずに: init kasaoka 笠岡 --gsi --at 34.507,133.507
python3 tools/city.py kasaoka coverage                      # 空の範囲を書くだけ(PLATEAU の目次は読まない)
python3 tools/city.py kasaoka plan                          # 地図(写真の上)で帯を置く。検索した場所の付近で開く
python3 tools/city.py kasaoka doctor                        # 必要なタイルの枚数と、中心に、どの層(dem5a など)があるか
python3 tools/city.py kasaoka all                           # terrain → strip → bldg(建物なし)→ photo → lod2(飛ばす)→ install → check
```

- **設定**: `terrain_source`(`plateau` 既定 / `gsi`)。`gsi` のとき `datasets` は空でよい。`params.gsi_dem` = `layers`(優先順。既定 dem5a → dem5b → dem5c → dem10b)・`pad_m`(帯の余白。700)・`sleep`(取得の間隔。0.25 秒)。PLATEAU の建物だけを足したいときは `dem: none, bldg: true` のデータセットを書く(帯の出典には PLATEAU が入らないので、`install` が、設定 `datasets` の `bldg: true` の市を、ライブラリの `meta.json` の `sources.plateau` に足す(2026-12-20。伊丹で `check` が NG だった)。`add` は PLATEAU の索引が要る)。
- **terrain 段階**: `tools/gsi/dem_to_region.py`(中で `dem_fetch.py` が標高タイルを取得)が、`dem_mosaic_multi.py` と**同じ形式**の `region/` を作る。strip 以降・写真・Godot は、変更なし。
  - 取得: 帯 + 余白にかかる z15 のタイルだけ。タイルごとに、層の優先順で、欠測が 0.1 % 未満になるまで次の層も取る(DEM10B は z14)。1 枚 約 100 KB。キャッシュ `~/work/daily-flight-on-space-colony-data/gsi/dem/`(git の外)、出所は `tools/gsi/provenance.sqlite` の `tiles`(役割 `dem:<層>`)、404 は `probes` に残して取り直さない。`--refresh` は `If-None-Match` の条件付き取得。間隔 0.25 秒。
  - 格子: 全国の格子(基準緯度 0.25° 刻み)。升(10 m)の値 = 升の中の 3×3 の点の平均。層は**升ごと**に決める(上位の層に値があればそれ)。どの層も無い升は mask=False で、最も近い値で埋める(海・範囲の外)。`dem_layer.npy` に、升ごとの層を残す(層の境の不連続の確認用)。湖・川の判定はしない(`water.npy` は全部 False)。
- **高度 0(`params.zero`)の既定は `auto:5`**(帯の標高の下位 5 % 点 ≒ 海抜 0 付近。2026-11-18)。PLATEAU の都市の既定 `auto:60`(平野を床に載せる)だと、低い丘が消える。
  **高度 0 以下は床に切り抜かれる**(cylinder の規則)ので、`auto:60` では、笠岡の仮の計画(山地を含む帯)で高度 0 = 標高 69.1 m となり、衣笠山(68.8 m)が出ず、帯の 60 % が切り抜きだった(ユーザーの指摘)。
  `auto:5` で高度 0 = 標高 0.1 m、切り抜き 5 %、標高 60 m 超の升が帯の 18 %。設定に `zero`(`auto:P` か標高 m)を書けば、それを優先する(`init --gsi` は `zero` を書かない)。
  切り抜きが 30 % を超えると、`strip`・`check` が警告する。`doctor` は、地形を作ったあと、標高の分布と高度 0 を表示する。
- **建物なし**: `bldg` 段階は、建物のデータセットが無ければ「建物なし」で済になる。`install` は `buildings.f32` を要求せず、`check` も見ない。Godot は、`buildings.f32` が無ければ建物を出さない。
- **出典**: `meta.json` の `sources.gsi_dem`(層ごとのタイル数・取得日)。`CREDITS.md` に「標高タイルの地形」の節(`init --gsi` が、無ければ足す)。`check` と `credits_check.gd` は、`sources.plateau` か `sources.gsi_dem` のどちらかを求める。
- **限界**: 標高は地表面(建物・高架橋の高さは入らない)。水部は不正確なことがある。DEM の元データが切り替わる所で、数十 cm〜数 m の段差(層の境)が出ることがある(`dem_layer.npy` で確かめる)。海岸・湖は、床になる。標高タイルは日本だけ。
- **検査**: `python3 -I tools/gsi/dem_fetch.py --self-test`、`python3 -I tools/gsi/dem_to_region.py --self-test`(ネットワークなし)、`city_check.py`(gsi の設定・建物なしの入力)。

## 限界・注意

- **旧い経路の都市は、city.py で再生成できない**: 倉敷(3 片の `strip_pieces.py`)、奥多摩(水部モデルつきの `strip_cut.py` + `lake_level.py` + `strip_shift.py`)。設定は記録用(`legacy_pipeline: true`)。
- LOD2 の画像が無い(テクスチャなし)市の LOD2 の動作は、浜松で確かめる(部品の `image` が空になる。ゲームは箱と同じ材質で描く)。
- 格子の基準緯度は、計画の中心緯度を 0.25° に丸めたもの。計画を動かして、丸めの境(0.125° ずれた所)をまたぐと、格子が変わり、地形のキャッシュを取り直す(浜松で 約 2 GB)。
- 計画は、都市ごとに 1 つ(区間は最大 3)。`photo_bake.py` は、帯のフォルダの `photo.webp` を書き換える(city.py の作業フォルダの中だけなので、元のデータには影響しない)。
- 検査(`tools/checks/terrain_*.gd`)の一部は、特定の都市(奥多摩の湖など)を決め打ちしている(その都市が無ければ飛ばす)。新しい都市は、`city.py check` と、描画(`terrain_render_check`)で確かめる。
- ネットワーク・ダウンロードの量: 各ツールにキャッシュと待ち時間がある。PLATEAU のダウンロードは、ファイルごとに 1 回だけ。

## 元データの削除と取り直し(purge・restore。2026-12-11)

建物の生の GML(`cities/<都市>/bldg_raw_*` と共有キャッシュ `gml_cache`)は、都市ごとに数 GB になる(浜松 約 2.5 GB・倉敷 約 3 GB)。
`bldg`(箱化)と `lod2` が済めば、ゲームにも `install` にも要らないので、消してディスクを空けられる。

```sh
python3 tools/city.py <都市> status          # 末尾に「生の GML: 約 x GB(消す: …)」
python3 tools/city.py <都市> purge           # 消すものの一覧と大きさだけ(消さない)
python3 tools/city.py <都市> purge --yes     # 消す
python3 tools/city.py <都市> restore         # 同じ ZIP・計画から取り直す(生の GML だけ)
```

- 残すもの: 帯(`strip`)・地域格子(`region`)・建物の箱(`bldg_strip`)・`lod2`・`lod2scan`・設定・計画・ライブラリ・段階の記録。**出典**は、設定の `datasets`(ZIP の URL)・`CREDITS.md` と、消したときの記録 `cities/<都市>/purged.json`(日時・消した大きさ・出典の ZIP・置き場の鍵)に残る。
- `bldg` 段階が「済」でない、または LOD2 の選定があるのに `lod2` が「済」でないときは、`purge` は断る(消すと作り直せない。`--force` で消せる)。
- purge のあと、`bldg` は「済」のまま。`all` は、生の GML を取り直さない(**上流の `strip`・計画・`params.bldg`・選定が変わって `bldg` が「古い」になれば、`bldg` が回り、全部取り直す**)。**`lod2-map`、`lod2`(最新でないとき・`--force`)は、生の GML を使うので、先に `restore`**(ない状態で実行すると、その案内が出る)。
- `restore` は、箱化をしない(箱は残してある)。ゲームのためのデータキャッシュ(`gml_cache`)も作らない(`lod2-scan`・`bldg` が、また必要なら作る)。置き場の鍵(ZIP の URL・計画)が変わっていれば、新しい鍵で取り、`bldg` が「古い」になる。
- 検査: `tools/checks/city_check.py`(purge・restore の状態遷移。ネットワーク不要)。実際の取り直しは、小さい都市(okutama2)で、元と同一になることを確かめた(2026-12-11)。
- `plateau/` 直下にあった、`city.py` 以前の `*_bldg_raw*`(豊橋・倉敷・奥多摩。約 4.4 GB)は、2026-12-11 に、1 回だけ手で消した(ZIP から取り直せる。`city.py` では再生成できない旧い経路)。

## 検査

`python3 -I tools/plateau/catalog.py --self-test`(索引・突き合わせ)、`python3 -I tools/plateau/lod2_to_strip.py --self-test`(複数の市・サブフォルダ)、Godot の `terrain_lod2_check.gd`(サブフォルダ・`..` の拒否)。

`python3 -I tools/checks/city_check.py`(設定の検査・段階の状態・エラーメッセージ。ネットワーク不要)、`python3 tools/city_slots.py --self-test`、`python3 -I tools/plateau/map_server.py --self-test`、
`python3 -I tools/plateau/dem_mosaic_multi.py --self-test`、`python3 -I tools/plateau/bldg_to_strip.py --self-test`。Godot: `terrain_set_check`・`terrain_check`・`terrain_buildings_check`・`terrain_walk_check`・`credits_check`(リンクの枠でも通る)。

## コース(エアレースのリング・射撃のバルーン。2026-11-15)

都市(帯)ごとに、リングとバルーンの位置を決める。地形によって置き場所が変わるため。

- **編集**: `python3 tools/city.py <都市> course`(ライブラリが要る = install のあと)。帯の航空写真の上で、「リングを置く」「バルーンを置く」
  をクリックして置く。マーカーはドラッグで動かす。選んだリングは、矢印の先の ○ をドラッグして、くぐる向き(方位)を変える。数値(高さ ft・
  方位・ピッチ・軸方向・角度)は、右の欄で直せる。リングの並び順 = コースの順(「前へ」「後へ」)。「次のリングへそろえる」で、各リングを次のリングへ向ける。
  「保存して終了」で `tools/plateau/plans/<都市>_course.json`(git に入れる)へ保存し、ライブラリ(と枠)へ `course.json` として入れる(軽い処理)。
- **ファイルの形**(`tools/plateau/course_editor.py` の先頭): 角度 = セクタの中心から(-30〜30°)、軸方向 = コロニーの x、`agl_m` = 地面からの高さ、
  `heading_deg` = 0 が +x・90 がスピンワード、`pitch_deg` = 上向きが正。リングの向きは、この方位とピッチ(リングの法線 = くぐる向き。逆向きに通っても数えない)。
  セクタに依存しないので、`assign` でセクタを変えても、同じ地形の上に同じように置かれる。
- **ゲーム**: 枠(割り当て済みの都市)の `course.json` を、`TerrainField.load_course` が読む。エアレースは、全都市のリングを同時に出す
  (HUD の `RING n/N` は合計。「次のリング」の黄色は、都市ごとに 1 つ)。出発は、屋外から乗ったセクタのコースの最初のリングの手前
  (無ければ、セクタの小さい順で最初のコース)。出発の向きは ±x だけなので、最初のリングは軸方向を向ける(編集ページが警告する)。
  射撃練習は、全都市のバルーンを置く(どこにも無ければ、今までの機械的な配置)。どの都市にもリングが無ければ、今までの `user://courses/tamagawa.json` か仮のコース。
- **検査**: `tools/checks/race_course_check.gd`(読み込み・向き・通過・セクタを変えても同じ高さ・出発)、`course_editor.py --self-test`。

## Windows で動かす(2026-12-22)

編集用ツール(`edit-tools.zip`)は Windows でも動かす(`tools.bat`)。Linux 専用の書き方を避ける規則と検査:

- 検査: `python3 -I tools/checks/win_compat_check.py`(静的。`fork` 固定・`pgrep` などの外部コマンド・`os.symlink`・`os.geteuid`・`~/.local/share` の直書き・encoding 無しの `open()` を探す。意図した Linux 専用の行は `# win-ok: 理由`)と、
  `python3 -I tools/checks/tools_selftest.py --out DIR`(全部の `--self-test` と `city_check.py` を 1 本ずつ実行し、結果を `DIR/selftest-<日時>.txt/.json` に書く。Linux では `FLIGHT_MP_START=spawn` で Windows と同じ条件)。
- 並列処理は `paths.mp_context()`(fork が無ければ spawn)。spawn では、worker は引数だけで動くこと(グローバルの状態に頼らない)・`__main__` ガードが要る。
- `user://` の場所は `paths.user_dir()`(Windows は `%APPDATA%\Godot\app_userdata\...`)。ツールに `~/.local/share` を直書きしない。
- 遊ぶ用の zip は `run.bat` / `run.sh` が `user://` を `<zip>/userdata` へ向けるので、ツールは `FLIGHT_PLAY=<展開したフォルダ>` で合わせる(`FLIGHT_USERDATA` が優先。`game/` が無ければ止まる。2026-12-22)。
- WinPC で回すバッチと指示書の正本は `tools/winpc/`(リポジトリのみ。`edit-tools.zip` と一緒に、共有の `xfer/win-tools-kit/` へコピーして使う)。zip を新しくしたら `go.bat fresh`(付けないと、展開済みの古いツールのまま)。
- Godot の起動確認は `city_slots.godot_running()`(Windows は `tasklist`)。`use` のリンクは、作れなければコピーに切り替える。
- 新しいツールを足したら、`pack_release_data.py` の `TOOLS_INCLUDE` に入れる(入れ忘れると zip 版で動かない。gacha が漏れていた)。
- **自動検査(GitHub Actions。`.github/workflows/tools-windows.yml`)**: `tools/` などを変えた push と、手動(`gh workflow run tools-windows.yml`)で、
  windows-latest × Python 3.12(既定の文字コードが cp932)・3.15、ubuntu(spawn 強制)で、`tools.bat` 経由の `tools_selftest.py` と、
  作り直した `edit-tools.zip` を展開した中だけでの `tools_selftest.py`(同梱漏れの検出)を回す。結果は artifact(`gh run download <id>`)。
  手動の入力 `network=true` で、国のサイトへ接続する `city.py catalog build` も回す(毎回は回さない)。
- **実機(WinPC)に残すもの**(Actions で確かめられない): 開発者モードなしの一般ユーザーでの `use`(コピーへの切り替え)、ゲーム(Godot の窓)が `%APPDATA%` の都市を読むこと、
  Godot 起動中の `use` の拒否、地図ページがブラウザで開くこと、実際の Python の入れ方での `tools.bat`。Remmina の共有 `xfer/win-tools-kit/` に zip と指示書
  (`CHECK-WINDOWS-TOOLS.md`)を置き、結果を `xfer/results/` で受け取る。
