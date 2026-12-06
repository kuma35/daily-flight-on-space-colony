# Daily Flight on Space Colony

G.K.オニールの島3号型のスペース・コロニー内で飛行機を飛ばす。

## 特徴

- 地球上の飛行機をスペース・コロニー内で飛ばすとどのような挙動になるかをシミュレート。
- 地形が無いと寂しいので、 日本国内の地形を、 コロニーの「陸」にマップ。
- エアレース(リングくぐり、バルーン撃ち)・COM機と対戦はオマケです。

## 状況

**開発中** です。 開発中、 動作を確認しているのは「i5-7400 / Intel HD 630 / 16 GB / Ubuntu Linux 24.04 LTS」です。
「Windows 11 / i7-1165G7 / NVIDIA MX450 / 16 GB」は起動して一応の動作は確認しました(Godot (とpython3)が動けば、動くはず)。
その他確認したPCは、 [動作確認の表](#動作確認)をご覧ください。

## 動作環境

「こちらが用意した地形でプレイ」と「自分で地形を追加・編集」で、必要なものが違います。

### A. こちらが用意した地形でプレイ

| 項目 | 内容 |
|---|---|
| ソフトウェア | [Godot 4.7](https://godotengine.org/)(開発は 4.7.1)。**Python は不要**です |
| OS | Linux(確認済: Ubuntu Linux 24.04LTS)・Windows 11(確認済)。 macOS は未確認 |
| GPU | Vulkan に対応した GPU(Forward+ を使います)。**Vulkan が使えない・古い GPU は、互換レンダラー(OpenGL)で起動できます**: `run.sh --compat` / `run.bat --compat`(動作は、上の機種で起動と描画を確認。古い GPU での確認は、下の「動作確認」) |
| 最低(実測) | Intel Core i5-7400 / **Intel HD Graphics 630**(内蔵) / RAM 約 15 GB の Linux で、1280×720、約 27 fps(目標 24 fps の内) |
| メモリ(実測) | 上の機種で、F-16 の場面を 40 秒動かしたとき、プロセスの最大は **地形つき(full)で約 1.1 GB、地形なし(lite)で約 0.4 GB**(既定の Vulkan。`--compat` では約 0.9 GB / 0.4 GB)。内蔵 GPU は、このほかに主メモリを使います。**メモリ 4 GB の PC(i7-3517U)では、full は重く、複雑な地形・建物でフリーズ・落ちることがありました**(下の「動作確認」)。まず lite から |
| ディスク | 遊ぶだけの zip は、ダウンロード 25〜163 MB(下の表)、展開後は約 1.3〜1.7 倍。clone する場合は、リポジトリ 数十 MB + 配布データ 約 90 MB |
| 入力 | キーボードだけで遊べます。ジョイスティックは任意(Saitek Cyborg V.1 (スティックXY+ひねり,スロットルレバー)で確認) |

### B. 自分で地形を追加・編集する

A に加えて、次が必要です。

| 項目 | 内容 |
|---|---|
| Python | **3.12**(確認した版。3 系の新しめの版なら動くと思いますが、未確認) |
| ライブラリ | `numpy`・`scipy`・`Pillow`(`pip install -r requirements.txt`)。 ほかは標準ライブラリ。 GDAL・Blender などの外部プログラムは**不要** |
| ネット接続 | 公開データの取得に使います: `www.geospatial.jp`・`assets.cms.plateau.reearth.io`(3D 都市モデル)、`cyberjapandata.gsi.go.jp`(地理院タイル)。計画の地図ページは、Leaflet を `cdnjs.cloudflare.com` から読みます。通しで約 500 MB のダウンロード(都市によっては数 GB) |
| Webブラウザ | 切り出す範囲を地図で決める画面に使います(`tools/city.py` が、 手元(127.0.0.1)で小さなWebサーバーを立てます) |
| ディスク | 作業用の中間データが **約 14 GB**(都市の元データ・標高・航空写真)。 |
| 作成時間 | 都市 1 つで、数分〜十数分(ダウンロードの速さ＋PCの性能による) |

## インストール(遊ぶだけ)

[GitHub の Releases](https://github.com/kuma35/daily-flight-on-space-colony/releases) から、
**自分に合う zip を 1 つ**取って、展開して、起動するだけです(Godot 同梱版なら、Godot も、clone も、Python も要りません)。
ブラウザで Releases のページを開くか、`gh` コマンドで取れます(ログインは要りません)。

| zip | 中身 | 大きさ(約) | こんな人に |
|---|---|---|---|
| `play-full-linux-x86_64.zip` | ゲーム + 地形・富士山・機体モデル + Godot 4.7.1 | 155 MB | Linux で、そのまま遊ぶ |
| `play-full-windows-x86_64.zip` | 同上(Windows 版の Godot) | 163 MB | Windows で、そのまま遊ぶ |
| `play-lite-linux-x86_64.zip`<br>`play-lite-windows-x86_64.zip` | ゲーム + 機体モデル + 空港だけ(**地形なし = 平らなコロニー**)+ Godot | 101 MB<br>109 MB | メモリが少ない・回線が細い |
| `play-full-nogodot.zip` | 地形つき。**Godot なし**(Linux・Windows 共通) | 79 MB | Godot 4.7 を入れ済み |
| `play-lite-nogodot.zip` | 地形なし。Godot なし | 25 MB | いちばん小さい |

1. zip を取る。例(`gh`): `gh release download preview-20261207 -R kuma35/daily-flight-on-space-colony -p 'play-full-linux-x86_64.zip' -p SHA256SUMS`
2. (任意)壊れていないか確かめる。Linux: `sha256sum -c --ignore-missing SHA256SUMS`。
   Windows: `certutil -hashfile play-full-windows-x86_64.zip SHA256` の値を `SHA256SUMS` と見比べる。
3. 展開する(full は `daily-flight-play-full/`、lite は `daily-flight-play-lite/` ができます)。Windows は、展開先のパスに日本語を避けるのが無難です。
4. 起動する。
   - Linux: `cd daily-flight-play-full && bash run.sh`(lite は `daily-flight-play-lite`)(実行権が無いとき: `chmod +x godot/Godot_v*`)
   - Windows: `run.bat`(ダブルクリックでもよい)。うまく動かないときは `run.bat --console`(ログ窓つき)
   - **Vulkan が使えない・古い GPU**: `bash run.sh --compat` / `run.bat --compat`
   - nogodot 版は、Godot 4.7 を用意します。Linux: PATH に `godot4` を入れる(または `godot/` に実行ファイルを置く)。
     Windows: `Godot_v4.7.x-stable_win64.exe` を、**名前を変えずに** `godot\` フォルダに置く(または `godot.exe` を PATH に入れる)。

設定・地形のデータは、展開したフォルダの `userdata/` に置いてあり、**この PC の既存のデータには触れません**。
消すときは、フォルダごと消してください。Godot の MIT ライセンス文は `godot/GODOT-LICENSE.txt` です。

**地形データが無いときは**(lite、または地形を入れていないとき)、地形なしの平らなコロニー内部が現れます(空港だけは、浜松と同じセクタ・位置にあります)。

### 動作確認

「確認済み」は、その環境で zip から起動して、動かしたものです(人が長く飛ばした確認ではありません)。**未確認の環境は、動かないかもしれません**。
動いた・動かなかった報告は、歓迎します(OS・CPU・メモリ・GPU・使った zip・エラーのメッセージ)。

| PC | 環境 | 使った zip | 結果 |
|----|---|---|---|
| DELL Inspiron 3268 | Ubuntu 24.04 / i5-7400 / Intel HD 630 / 16 GB | full・lite(既定の Vulkan で 40 秒起動)・`--compat`(起動と描画) | 確認済み(開発機。メモリは上の表) |
| HP ProBook 650 G8 | Linux / i7-1165G7 / Intel Iris Xe / 32 GB | full-linux | 動作確認済み |
| HP ENVY Laptop 13-ba1015TX | Windows 11 / i7-1165G7 / NVIDIA MX450 / 16 GB | full-windows | 動作確認済み |
| ASUS ZENBOOK(UX21A) | i7-3517U(Intel HD Graphics 4000(IVB CT2))/ 4 GB | full-linux with `--compat` | `./run.sh --compat` ロード時間が長い。 24fps出ない。 複雑な地形・建物が視界に入るとしばらくフリーズしたり落ちたりする。 |

### Linux の Wayland での注意

`--display-driver wayland` を付けて起動しないでください。機体を切り替えた
(Alt+4〜6 や ✈ メニュー)直後に、スロットルのキー(`[` `]`)が効きません
(ジョイスティックのレバーは効きます)。付けずに `godot4 --path .` で起動して
ください(既定は X11 / XWayland で、正常に動きます)。起動時に「X11 が使えない」
旨のエラーが出ることがありますが、動作に問題はありません。

### 別の方法: clone して、データ zip を足す

ツールを使う人・コードを見たい人向けです。

1. [Godot 4.7](https://godotengine.org/) を入れます。
2. このリポジトリを clone します(または zip でダウンロード)。
3. **配布データ**(地形・富士山・機体モデル)を、同じ Releases の `play-full-nogodot.zip`(79 MB)から取ります。
   展開すると、`daily-flight-play-full/userdata/godot/app_userdata/Daily Flight on Space Colony/` の下に
   `terrain/`(倉敷・奥多摩・浜松)・`endcap/`・`models/` があります。
   **この中身を、下の「ユーザーデータのフォルダ」へコピー**します(`home.cfg`・`lod2_colliders.cfg`・`hidden_buildings.cfg` は、自分で設定した人は、上書きしないでください。旧版で `endcap/north/` を置いた人は、`endcap/south/` に改名し、中の `meta.json` の `"side"` を `"south"` に)(出典の文は、同じ zip の `CREDITS-*.txt`・`NOTICE-*.txt`)。
4. clone または zip を展開したフォルダ内(ユーザーデータのフォルダではない方)で、起動します:

   ```sh
   godot4 --path .
   ```

   Godot 内蔵のエディタで `project.godot` を開き、F5 キーで起動してもOK。

### ユーザーデータのフォルダ

配布データは、ゲームの「ユーザーデータ」のフォルダ(Godot の `user://`)に置きます。

| OS | 場所 |
|---|---|
| Linux | `~/.local/share/godot/app_userdata/Daily Flight on Space Colony/` |
| Windows | `%APPDATA%\Godot\app_userdata\Daily Flight on Space Colony\` |
| macOS | `~/Library/Application Support/Godot/app_userdata/Daily Flight on Space Colony/` |

`Daily Flight on Space Colony` 以下を展開すると、次の形になります。

```text
./
├─ terrain/<名前>/       地形(必須。セクタごとに 1 つ)
├─ endcap/south/         コロニーの南の端の山(富士山。任意)
├─ models/k_f16/         機体の外観モデル(追尾視点。任意)
├─ models/f4ej/          F-4EJ の外観モデル(追加の機体。任意。無いと、その機体は選べない)
└─ models/a6m/           零戦の外観モデル(同上)
```

[!NOTE]
「セクタ」このコロニーは開放型(密閉型ではなく、3枚の大きなミラーがあるタイプ)です。
そのため内部は「陸」と「河」に6等分されています。そのそれぞれを本作ではセクタと呼んでいます。
セクタは0〜5まであります。このうち「陸」のセクタは 0,2,4 です。

## 遊び方

起動すると、まず**屋内**(部屋)から始まります。

1. 窓から外の風景を見ることが出来ます。コロニー内ではこのように湾曲した谷間の底にいるように見えます。
   なお、ノコギリ型の工場みたいなのは倉敷アイビースクエアです。
2. 飛行機のメニューをクリックするかF2キーで外に出れます。「屋内」以外は全部屋外です。
   「屋内」を選択すると何処にいようとこの部屋にワープします。
3. ロボットや謎ビークルは頑丈で壊れません。F-16は壊れます(初期位置に戻るだけ)
   謎ビークルは飛行形態のときは謎プロペラが回転します。
3. ✈ メニュー(`F2`)で、機体・遊び方(通常・エアレース・射撃練習・対戦)・
   出発(空中・滑走路・最終進入)などを選べます。**機体を切り替えると、
   メニューを開いたまま一時停止する**ので、設定等してから、メニュー閉じてスタートです。
4. メニューを開かずにALT+1,ALT+2,ALT+3,ALT+4(F-16),ALT+5(F-4EJ)・ALT+6(零戦)(追加の機体。外観モデルがあるときだけ。ほかの追加の機体は準備中で、メニューでは薄く、キーも効きません)では切り替え後メニューを開かず一時停止しません。
   その場でロボット(屋外)とビークルとF-16を相互に切り替えたいときに使用します。

### F-16 の操作(キーボード)

キーは、**JIS 配列の刻印**で書いています。US 配列では、それぞれ
`@` → `[`、`[` → `]`、`^` → `=` に読み替えてください。

| キー | 操作 |
|---|---|
| ↑ / ↓ | 操縦桿を押す(機首下げ)/ 引く(機首上げ) |
| ← / → | ロール(左 / 右) |
| `,` / `.` | ペダル(左 / 右)。地上では前輪の操向(低速のみ) |
| `@` / `[` | スロットル 上 / 下 |
| `H` | エアブレーキ(押している間) |
| `G` | 脚の上げ下げ |
| `L` | フラップの手動の切り替え |
| `B` | ホイールブレーキ(押している間) |
| `I` | ILS の進入の選択(自動 → 近い順に手動 → 自動) |
| `U` | ILS自動着陸のデモ(36 / 18 のみ。操縦入力で解除) |
| `Space` / `Shift` | ガン / ミサイル |
| `R` | 標的を選ぶ |
| `E` `X` `S` `D` | HAT見回し(上・下・左・右) |
| `V` | 一人称 ⇔ 追尾(外観) |
| マウスホィール | 外観時に機体にズーム |
| `Y` | HUD の表示・非表示 |
| `P` | その場で静止 |
| `F1` / `F2` / `F3` / `F4` | ☰ メニュー / ✈ 機体・設定 / ✎ エディット / 効果音(スピーカーの絵。全体・種類ごとの ON/OFF。既定は OFF) |
| `F12` | スクリーンショット(`Alt+F12` は画面の表示を消して) |
| `Esc` | マウスを解放 |

操作の全体は、画面の操作説明と [SPECS/input.md](SPECS/input.md) にあります。

### ジョイスティック(任意)

確認したのは Saitek Cyborg V.1 です(軸 0 = ロール、1 = ピッチ、2 = スロットル、3 = ペダル。
ボタン 0 = ガン、1 = ミサイル、2 = 標的、4 = エアブレーキ、HAT = 見回し)。
割り当ては `scripts/input_actions.gd` の表にあります。

[!NOTE]
ジョイスティックに割り当てていない操作(脚・フラップ・ブレーキなど)があるので、
**キーボードを併用**してください。

### 離陸・着陸のこつ

- 離陸: スロットル全開で滑走し、離陸速度(HUDの失速速度 STL + α)で
  スティックを少し引きます。
  - 離陸を中止するときは、スロットルを絞り、
  スティックを**押して**、ホイールブレーキで止めます。
  - 離陸したら300ktになる前にGキーを押して脚を収納してください。
- 着陸: 脚(`G`)を出し、ILS の針を FPM(速度ベクトル)に重ねて、
  進入速度(迎角 11〜15°)で降り、接地したら `B` でブレーキ。
  - `H` (またはジョイスティックの当該ボタン)
  は地上でもエアブレーキなので注意。 `B` と `H` の併用がおすすめ。
  - HUD の VS テープの太い線の中が、接地できる沈下率です。
  - HUD の 左下にAOAが表示されます。太い線の中が推奨のピッチ角です。
  - 着陸脚を出すのは300kt以下としてください。現在は300ktを超えても
  HUD の GEAR が GEAR! となるだけで壊れたりしません。
  - 36/18 のILS自動着陸はファイナルアプローチのコースに乗らないと効きません。
  分からない時は着陸ガイドのリングを表示してください(当たり判定はありません)
- 円周方向の滑走路(27 / 09)は、体感の重力が違うので、難しくなります
  (27 はILS自動着陸デモはありません。**手動で**のみ)。

## 配布データと出典

地形・建物・写真・機体モデルは、リポジトリに含めていません。
こちらで用意済のものについてはgithubからZIPでダウンロードできます。

| データ | 出典 |
|---|---|
| 地形・建物(倉敷・奥多摩・浜松ほか) | 3D 都市モデル(Project PLATEAU)(国土交通省)を加工して作成 |
| 地表の写真・標高(端の山を含む) | 地理院タイル(国土地理院)を加工して作成 |
| 浜松・湖西の一部 | VIRTUAL SHIZUOKA の点群データ(CC BY 4.0) |
| 空力データ | NASA TP-1538(米国政府の著作物) |
| 機体の外観モデル(追尾視点) | 下の表示 |

**機体の外観モデル**は、配布データに含める予定です。表示:

> This work is based on "F-16 Fighting Falcon"
> (https://sketchfab.com/3d-models/f-16-fighting-falcon-f4a4568d8a624026a675090852fb9546)
> by k.botond431 (https://sketchfab.com/k.botond431)
> licensed under CC-BY-4.0 (http://creativecommons.org/licenses/by/4.0/)

**F-4EJ の外観モデル**(追加の機体。任意)の表示:

> This work is based on "F4"
> (https://sketchfab.com/3d-models/f4-f7d8189af9fb40db9b4968830aabe29e)
> by manilov.ap (https://sketchfab.com/manilov.ap)
> licensed under CC-BY-4.0 (http://creativecommons.org/licenses/by/4.0/)

**零戦の外観モデル**(追加の機体。任意)の表示:

> This work is based on "A6m3"
> (https://sketchfab.com/3d-models/a6m3-5db42f9a1fda4c5492561b61f87a9058)
> by manilov.ap (https://sketchfab.com/manilov.ap)
> licensed under CC-BY-4.0 (http://creativecommons.org/licenses/by/4.0/)

[!NOTE]
このモデルの元の出所は、調べた限りでは作者のオリジナルのようですが、完全には確認できていません
(調査の経緯は [AIRCRAFT.md](AIRCRAFT.md))。
権利者から求めがあれば、すぐに外します。
モデルが無くても、 AI作の簡易なジェット機モデルが一応あります(ショボいです)。

出典の全文と、各データセットのページは [CREDITS.md](CREDITS.md)
(ゲーム内の ☰ メニュー →「クレジット」にも同じ内容)にあります。

[!NOTE]
**但し書き**: 地形・建物のデータは、円筒形の架空の空間(スペース・コロニー)の
内側に合わせて、縮尺・向き・形を大きく変えてあります。国土交通省・国土地理院・
各地方公共団体が作成したものではなく、地図や測量の用途には使えません。

## 地形の差し替え

他の都市・地形をセットしたいときは PLATEAU サイトからデータを取得する必要があります。

公開データから、コロニーの内側の地形・建物・写真を作る道具が、`tools/` にあります。
**日本国内の公開データだけ**が対象で、都市名の検索・表示は日本語です。

```sh
pip install -r requirements.txt     # numpy, scipy, Pillow
python3 tools/city.py               # 引数なし: 使い方(具体例つき)
```

流れ(`init` → `plan`(地図で範囲を決める)→ `terrain` → `photo` → `bldg` → …)と、
都市を置く場所(セクタ)の決め方は、
[SPECS/city-pipeline.md](SPECS/city-pipeline.md) の先頭にあります。
ゲームが読むデータは、ユーザーデータの `terrain/` に置く「枠」です。
元のデータは `terrain_library/` に置き、`tools/city_slots.py` で枠へ置きます。

**配布データから始めるとき**(clone せずに、ツールだけ欲しいときは、Release の `edit-tools.zip`):
配布の地形(`play-full-nogodot.zip` の `terrain/<名前>/`)は、枠にそのまま置く形です。
`python3 tools/city_slots.py migrate --yes` で、ライブラリへ移せます
(枠は `use` で作り直します)。
枠に使っていない都市(旧版・試作)は、`library-<名前>.zip` として、**個別に**配ることもできます(`pack_release_data.py --city` で作ります。
**いまの Release には載せていません**。必要なら、知らせてください)。
`terrain_library/<名前>/` に展開し、`city_slots.py use <名前>` で枠へ置きます。
大きなダウンロードを避けるため、配布は、いま枠で使っている都市だけを、標準にしています。

### 配布データの作り方(開発者向け)

```sh
python3 tools/pack_release_data.py                    # A: 枠の都市 + 富士山 + 機体モデル
python3 tools/pack_release_data.py --kit edit         # B: A + 編集用のツール(edit-tools.zip)
python3 tools/pack_release_data.py --city toyohashi   # ライブラリの都市を、個別に(library-<名前>.zip)
python3 tools/pack_release_data.py --verify           # 展開して、sha256 と、画面なしの起動を確かめる
python3 tools/pack_play_bundles.py --verify           # 遊ぶ用の zip 6 種(full / lite × Linux / Windows / Godot なし)+ 上のデータ zip 一式
```

出典(クレジット文)を作れないデータは、詰めずに止まります。
個人の設定・ログ・スクリーンショット・作業用のファイルは、含めません。

## 開発

- 設計と経緯: [SPEC.md](SPEC.md)(目次)と `SPECS/`
- 動作検査: `tools/checks/` のスクリプト
  (例: `godot4 --headless --path . --script res://tools/checks/f16_flight_check.gd`)。
  画面に描く検査は、headless では動きません。
- AI(Claude Code)と開発しています。運用は [CLAUDE.md](CLAUDE.md) にあります。

## 注意:国際化(i18n)非対応

- **日本語のみ・日本国内の地形のみ**です。
- 本作は多言語化(i18n)していません。
- 地形づくりのツール(`tools/city.py` など)の都市名の検索・表示も日本語です。
- エディットで切り出せる地形・都市も日本国内のみです。

## ライセンス

コードと文書は [MIT ライセンス](LICENSE) です。
ただし、PLATEAU・地理院タイル・NASA のデータ、機体の外観モデルは、
それぞれの利用条件に従います(上の「配布データと出典」)。
ツールで作った地形・建物のデータを配布・再利用するときは、出典を引き継いでください。
