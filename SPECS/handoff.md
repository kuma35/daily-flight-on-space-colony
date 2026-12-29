# 次回セッションへの引き継ぎ

**セッション開始時は、この章の先頭、下の「最新の引き継ぎ」だけを
読む。** その後ろは過去の引き継ぎなので、特に必要なときだけ読
む。

## このファイルの書き方(徹底。ユーザー指示 2026-11-13)

1. **新しい引き継ぎは、先頭(この節の下)に足す。後ろに続くのは、
   古い引き継ぎ。**
2. 先頭の「最新の引き継ぎ」には、**現在の状態と次の作業だけ**を
   書く。済んだ指示・当時の経過は書かない(古い節へ移す)。「まず
   これをやる」の類は、済んだら消すか、過去の節へ移す。
3. 新しい節を足すときは、それまでの「最新」を、**日付つきの見出
   しの過去の節**にして、その直前に区切りの行を入れる: `---` の
   次に **(これより後ろは過去の引き継ぎ。特に必要なときだけ読
   む)**。区切りの行は、世代ごとに複数あってよい(古いほど後ろ)。
4. 見出しには日付を付ける。「最新」「まずここ」と書いた古い節
   は、新しい節を足すときに「(当時の最新)」に直す。
5. 状態を書くときは、コミットのハッシュと push の有無、作業ツリ
   ーの状態を書く。
6. **文章は、英字 64 文字分を目安に折り返す**(全角は 2 文字分。
   日本語なら 1 行 32 字前後)。ユーザーの読みやすさのため。表な
   ど折り返せない markdown 構文、URL・識別子・コードブロックは、
   折り返さなくてよい(その前後で折り返す)。新しく書く・直す部分
   から守る(既存の行を一括で折り返し直さない)。

## 最新の引き継ぎ(2026-12-28 両端の半球化。コミット済み・未 push)

**状態**: `flight-in-colony` は `b5eed74` まで push 済み。
半球化は**コミット済み・未 push**(push は user の指示で)。
user の実機確認は「問題なし」。user の別作業(`CREDITS.md`・`tools/gsi/provenance.sqlite`
・未追跡の itami/osaka)は混ぜない。

**できたこと**(詳細は `SPECS/end-mountain.md`):
- 両端が半球(奥は ±18 km)。富士山は陸の端から球面に沿う。
- 航空機・ビークル・ロボットは半球の中へ入れる。
- 図解の menus と artifact は更新済み。

**次の作業**(どれも user の指示で):
1. push・Release(user の指示で)。
2. 配布 zip・README の説明は、次の Release のときに確かめる
   (山のデータは変えていない)。
3. 前の節の残り(zip を別 PC で確かめる・自転車)。

**残っている点**:
- ロボットは、斜面の尾根で高度 1500 m より上まで登れること
  がある(平均の傾きが 60° の高さが 1500 m)。
- 半球の中の地形には、建物・コース・バルーンは置けない。
- 半球の端はどこでも高度 0 m。陸の端に高さがあれば段差になる
  (**許容。直さない**。2026-12-29 user 決定)。この変更はコミット済み・未 push。
- これから作る陸は、両端の 1 行を高さ 0 にする(`drop_ends`。
  作成済みは変えない。`SPECS/end-mountain.md`)。コミット済み・未 push。
- 半球の中で乗り換えると、陸の端の近くに出る(計画どおり)。

---
**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## 以前の節(2026-12-28。当時の最新: Release preview-20261228-01)

**状態**: `flight-in-colony` は `b5eed74` まで **push 済み**。
Release は **`preview-20261228-01`**(prerelease。AE86 を同梱。
zip の元のコミットは `d767c28`、タグのコミットは README の
`b5eed74`)。`preview-20261223-01` はタグごと消した。ログイン
なしの取得と SHA256SUMS の照合は OK。未コミットは、この節と、
user の別作業(`CREDITS.md`・`tools/gsi/provenance.sqlite`・
未追跡の itami/osaka。混ぜない)。stash は戻し済み。
Ubuntu 26.04 への更新で壊れた `.venv/` は作り直した(Python
3.14.4・numpy 2.5.5・scipy 1.18.1・Pillow 13.0.0。
`tools_selftest.py` 27 本 OK)。手元の古い zip
`play-20261223-01` は削除した(user の指示)。

**できたこと**(詳細は `SPECS/vehicle.md`):
- F2 のビークルの「種類」に AE86。外観は `user://models/ae86/`
  (`python3 tools/models/import_model.py ae86`)。呼称は、元の
  車体 =「謎ビークル」、総称 =「ビークル」。
- 空中で走行にしたら、着地が落ち着くまで謎ビークルの諸元。
- 描く車体は、タイヤが地面に 3 cm 入る高さに合わせる。
- 走りの地形は 1 m の格子でならす(狭い段差の対策)。
- 頂上付近で水平にする処理は**削除した**(再提案しない)。
- 図解 2 ページと artifact、README の NOTE は更新済み。

**実機確認**: 主な点は user が「問題なし」。残りは
`SPECS/pending-checks.md` の先頭の `[ ]`(コミット直前に直した
斜面の接地・跳ねたときの見え方を含む)。

**次の作業**(どれも user の指示で):
1. 今回の zip を、開発機以外(Windows など)で確かめる。
2. 自転車の種類は、後で検討。

**AE86 で分かったこと**:
- 約 19° を超える土の坂は登れない(後輪駆動。実車どおり)。
- 「外すと謎ビークルと同じ」(user 指定の文言)だが、外したときは
  今の謎ビークルでなく**以前の**謎ビークル並み。user に伝え
  済みで、変更の指示は無い。
- 車軸の長い車種に切り替えるときは、建物にかからない位置へ
  ずらす(屋根へ跳ね上げられる)。

**残っている点**(直していない。user に報告済み):
- F-16 の墜落判定は、端の山で見える面と合わない(以前から)。
- 端の山の上に低く置いたゲームのバルーン・リングは、墜落判定の
  地面より下になりうる。
- 約 31° 超の斜面を後退で下る途中に前進を押すと、滑り続ける。
- 大きく見上げると、車体・ロボットが画面の外に出る。

**注意**:
- 消した道路・自動車の実装の退避: `~/work/
  daily-flight-on-space-colony-releases/
  backup-car-road-20261223/`(差分 + 未追跡ファイル)。
- 今回より前からの失敗: `spawn_check`(存在しないノード
  `ColonyProps/Home` を参照して、終わらない)、
  `course_make_check`、`terrain_photo_check`。

**前の節から残る作業**: 下の節を参照。

---
**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## 以前の節(2026-12-23。当時の最新: Release preview-20261223-01)

**状態**: `flight-in-colony` は `7d58280` まで **push 済み**。
Release は **`preview-20261223-01`**(prerelease。遊ぶ用 6 zip・
`edit-tools.zip`・`SHA256SUMS`)。zip の元のコミットは `f8b78be`、
タグのコミットは README の `7d58280`。古い `preview-20261219-01`
はタグごと消した。ログインなしの取得と SHA256SUMS の照合は OK。
この節もコミット・push する。未コミットは、user の別作業
(`CREDITS.md`・`tools/gsi/provenance.sqlite`・未追跡の
itami/osaka)だけ。手元の出力フォルダは
`play-20261223-01` だけ残した(古い 6 個は user の指示で削除)。

**今回の内容**: ワールドガチャ以外の GeoJSON の警告
(`SPECS/worldgacha.md`)、小さい窓の文字の大きさ
(`SPECS/ui-scale.md`。推奨の最小 1024x768。確認用は
`godot4 --path . -- --window=1024x768`)。full の zip のセクタ 2 は
`okutama2_danchi`(架空の団地つき)。

**次の作業**:
1. 今回の zip を、開発機以外(Windows など)で確かめる。
2. `SPECS/pending-checks.md` の「2026-12-23 小さい画面の文字の
   大きさ」の残り。
3. 伊丹・大阪の都市追加の続き(上の未コミット)。Release を
   作るときは、`CREDITS.md` と `provenance.sqlite` を stash する。
4. 直していない軽い指摘(critic): `run.bat` では `--window=` が
   効かない(cmd が `=` で区切る)。`city_slots.py migrate` は、
   旧い実フォルダの `meta.json` のセクタが 0/2/4 以外だと、枠を
   空にしたまま止まる(データは残る)。
5. 前の節から残る確認: `SPECS/pending-checks.md` の「2026-12-22
   編集用ツールの Windows 実機確認」の残り(WinPC)。

---
**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## 以前の節(2026-12-22。当時の最新: 編集用ツールを Windows で動かす・Actions と実機の検査)

**状態**: `flight-in-colony` は `a2d5700` まで **push 済み**
(`c4c65e3`・`77e882b`・`a2d5700` と、その前のガチャ `b69a69d`
ほか 3 件)。GitHub Actions `tools-windows` は最新が全部緑
(windows-latest × Python 3.12・3.15、ubuntu spawn。手動の
`network=true` の catalog build も 307 件・失敗 0)。その後の
`FLIGHT_PLAY` の追加・`city_slots.py` の修正・`tools/winpc/`
などは **コミット済み・未 push**。作業ツリーに残る未コミット
は、user の別作業: `CREDITS.md`・`tools/gsi/provenance.sqlite`・
未追跡の itami/osaka。

**次**: 1) push(user の指示を待つ)。
2) `SPECS/pending-checks.md` の「2026-12-22 編集用ツールの
Windows 実機確認」の残り 3 件(ゲームが都市を読む・
地図のページ・`FLIGHT_PLAY`)。WinPC で確かめるには、`edit-tools.zip` を
作り直して(コミット後)共有へ置き、`go.bat fresh` で展開
し直す(今の共有の zip は `FLIGHT_PLAY` より前)。

**決定と実施(2026-12-22)**: 遊ぶ用 zip は `user://` が
`<zip>/userdata` なので、ツールに `FLIGHT_PLAY=<展開した
フォルダ>` を足した(`paths.user_dir()`。`FLIGHT_USERDATA` が
優先。`game/` が無ければ止まる)。WinPC のバッチと指示書は
`tools/winpc/` に入れた(正本。共有へコピーして使う。
`.gitattributes` で CRLF を保つ)。自己検査 27 本は OK(Linux)。

**今回の内容**:
- 検査: `tools/checks/win_compat_check.py`(静的。`# win-ok: 理由`
  で許可)・`tools_selftest.py`(全 `--self-test` + `city_check.py`
  を 1 本ずつ。`--out DIR` でファイルに書く。`FLIGHT_MP_START=spawn`)・
  `.github/workflows/tools-windows.yml`(`gh run list/watch/download`
  で結果を読む)。手順は `SPECS/city-pipeline.md` の「Windows で
  動かす」。CLAUDE.md にも 1 項目。
- 直したもの: 並列処理は `paths.mp_context()`(fork が無ければ
  spawn)。`paths.user_dir()` は Windows で `%APPDATA%`。`paths.
  console_safe()`(cp1252 のパイプで日本語が落ちる)。`city_slots.py`
  の `godot_running()` は Windows で `tasklist`、`use` は symlink を
  作れなければコピー(警告。ゲームで編集した course.json がライブ
  ラリへ戻らない)。numpy 2 の uint8 の `~` の溢れ(`lake_level.py`・
  `terrain_pads.py`)。encoding 無しの `open()` に utf-8。
  `edit-tools.zip` に `tools/gacha/` と検査を同梱(ガチャが漏れていた)。
- **WinPC の実機の結果**(共有 `xfer/results/tools-20261222-0715/`・
  `go1-*`・`go2-*`): Python 3.15.3 と `tools.bat` OK、`user://` の
  場所は Godot の既定と一致、開発者モードなし・非管理者で `use` は
  コピーに切り替わる、Godot 起動中の `use` は止まる(`tasklist`)、
  ブラウザは開く。**未確認**: ゲームが、ツールで置いた都市を実際に
  読み込むこと(フォルダが同じことは確認)。地図のページ
  (`city.py plan`)が開くことも未確認(開いたのは `webbrowser.open`
  の試験だけ)。

**WinPC の環境メモ**: ツールは `C:\dfsc_tools\daily-flight-tools`
(`setup-tools.bat`)。作業は `C:\dfsc_work`。結果は
`C:\dfsc_tools_results\`。遊ぶ用 zip は `C:\work\daily-flight-play`。
一般ユーザーは `C:\` 直下にファイルを作れない・cmd は UNC を作業
フォルダにできない・PowerShell では `Microsoft.PowerShell.Core\
FileSystem::\\tsclient\xfer\...`・PowerShell 7 から Windows
PowerShell 5 の `Expand-Archive` はモジュールが読めない(`tar -xf`
を使う)・`py -3` は `PY_PYTHON3` を見る。共有の `edit-tools.zip` は
`a2d5700` の内容(コードを変えたら作り直す)。

---

**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## 過去の引き継ぎ(2026-12-21 ワールドガチャの地形を、任意の陸へ複数貼る。当時の最新)

**状態**: `flight-in-colony` は `b69a69d`(ワールドガチャ。
当時は push していない。のちに push 済み)。その前は `b648324`(itami の出典・push 済み
かは `git status` で)。作業ツリーの未コミットは、user の別作業
(`CREDITS.md` の PLATEAU 大阪市などの行・`SPECS/handoff.md`・
`tools/gsi/provenance.sqlite`・未追跡の itami/osaka の設定と計画)
だけ。ガチャの変更はすべてコミット済み(critic のレビュー済み・
指摘は反映済み)。
**次**: 1) user が実機で確認(`SPECS/pending-checks.md` の
「2026-12-20 ワールドガチャ…」の節。ゲーム終了後に
`python3 tools/city.py assign okutama2_danchi 2` → `godot4 --path .`。
縮尺の違和感が消えたか・建物 3000 棟のフレーム時間・斜面の建物)。
2) 実ブラウザで `python3 tools/city.py <都市> gacha` のページ(丸数字・
向きのつまみ・ファイル選択の取り込み・航空写真の下絵)。
3) push は user の指示で(push 前に個人情報の確認)。

**今回の内容**(詳細・規則・user 向けの取得手順は
`SPECS/worldgacha.md`):
- `tools/gacha/gacha.py`: `import`(16-bit・標高範囲・bbox を検査)・
  `make`・`check`・`list`・`plan`。計画は v2(`pastes` の一覧。旧い
  1 つ分は読むとき変換。`okutama2_danchi` は変換後も同じ結果)。派生の
  陸 = `<元>_gacha_<名前>`(名前を省くと g1, g2 …)。先の番号が優先。
  地面の写真に道路・線路・植生を描く。建物の足切りは city / all /
  custom。派生の陸は元にできない。
- `tools/gacha/planner.py`: 地図のページ(右ペイン・丸数字・南の
  つまみ・航空写真の下絵・ブラウザからの取り込み)。127.0.0.1 のみ。
- `tools/city.py`: `<都市> gacha [--name N]`・`gacha-import`。
- 書き出しの取得(user): ワールドガチャのサイトで geojson と
  16-bit PNG(同じ生成)を書き出し → ページの「新しい書き出しを
  取り込む」か `city.py gacha-import <名前> <geojson> <png>`。

**未対応・メモ**: 空港・コースの上にも貼れてしまう(地図に出ない)。
保存して貼るたびに `.bak-日時` が増える(手で消す)。ドラッグ操作は
実ブラウザで未確認。建物のテクスチャ・木の立体は作らない(決定)。
`suggest` で被覆 0% の市を「外してよい」に出す案(4-2・4-3)は保留。
`user://` のサンプル: 書き出し `danchi`、陸 `okutama2_danchi`
(枠は未 assign)。

---

**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## 過去の引き継ぎ(2026-12-19 自動着陸の機種対応・Release preview-20261219-01。当時の最新)

**状態**: `flight-in-colony` は `122c333` まで push 済み。
`0cb6887`(自動着陸の機種対応)の zip の元のコミットは `0cb6887`、
タグ `preview-20261219-01` のコミットは `122c333`(README のタグ
更新)。古い Release `preview-20261218-01` はタグごと削除済み。
作業ツリーの未コミットは、別作業の `CREDITS.md`・
`tools/gsi/provenance.sqlite`(Release のため一時 stash し、pop で
戻した)と、未追跡の `tools/plateau/cities/{itami,osaka}.json`・
`tools/plateau/plans/itami_cut_plan.json` だけ(今回の作業とは無関係)。
**次**: 実機の確認は `SPECS/pending-checks.md` 末尾の「2026-12-19
自動着陸の機種対応」(user は SPAD・UH-1J の最終進入を確認済み =
OK。接地直前の姿勢合わせ・零戦・F-4EJ の落ち着きは未確認でも可)。
別 PC での動作確認は、今回の版は未実施(Release 本文にも書いた)。

**今回の内容**: ILS 自動着陸(U)を F-4EJ・零戦・SPAD XIII へ
(`f16_autoland.gd`。直結 FCS・尾輪式・機種ごとの進入速度)。UH-1J は
交差点へ進入角 9° で減速して降りる(`heli_autoland.gd`)。接地直前に
バンク 0°・機首を滑走路へそろえる `align_attitude`(左右の主脚の
接地時刻差が 0.2 s → 0.00〜0.02 s)。遅い機体の `K_HDG` を速さ比例で
下げ、SPAD のバンクの振れを修正。F2「最終進入」は、機体ごとの開始
位置・速さ(UH-1J は交差点の 1.5 km 手前・仰角 7°・25 m/s)。k_f16 の
前脚の扉が影で真っ黒だったのは、材質の金属度の既定(1.0)が原因で、
`rig.json` の `brighten`(`metallic: 0`)で直した(`aircraft_rig.gd`。
法線の反転・自己発光は不適で撤回)。詳細は `aircraft-types.md` の
「自動着陸の機種対応」、`aircraft-visual.md` の `brighten`。

**試験結果**: 行列試験 F-16・零戦 90/90、SPAD 89/90(初期バンク −34°・
低さ −35 m・2.4 km の極端な 1 件)、F-4EJ 89/90(沈下 3.42 m/s、
墜落の上限 4.5 より下)。ヘリ 11 ケース・場面検査(UH-1J の最終進入
を含む)合格。critic の指摘は反映済み(`material_override` に
`brighten` が効かない点・補助 OFF のヘリの解除時の姿勢の跳ねは、
受け入れ)。**教訓**: 場面スクリプトの Parse Error は、検査が無限に
エラーを出してメモリを食い、OOM で Emacs ごと落ちる。変更の直後に
`godot4 --headless --quit-after 5 --path .` で読み込みを確かめ、
重い検査は 1 本ずつ・`nice`・メモリ上限つきで(両 CLAUDE.md に記載)。

---
**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## (当時の最新)2026-12-18 夜 F-4EJ の脚庫・機体ごとの模擬度・Release preview-20261218-01

**状態**: `flight-in-colony`。**`890e596` まで push 済み**(origin と
一致)。Release は **`preview-20261218-01`**(Pre-release。zip の元は
`2d6b965`、タグは `890e596`。古い `preview-20261214-01` は Release・
タグとも消した)。**この追記は未コミット**(user 指示。コミットしない)。
未コミット: `SPECS/handoff.md` のほか、伊丹・大阪の都市追加の作業中分
(`CREDITS.md`・`tools/gsi/provenance.sqlite`・未追跡の
`tools/plateau/cities/itami.json`・`osaka.json`・
`tools/plateau/plans/itami_cut_plan.json`)。Release の作成のとき、
`CREDITS.md`・`provenance.sqlite` を `git stash` で退避して戻した
(`pack_play_bundles.py` は、追跡ファイルの未コミットで止まるため)。
古い `~/work/daily-flight-on-space-colony-releases/play-<日付>/` は
残してある(消してよいか、user に聞く)。

**この日の変更**(push 済み。`2d6b965`):
1. **機体ごとの模擬度**(`docs/aircraft-keys.html` + `docs/img/` の写真 5 枚
   + artifact `1c1bbe8d-4558-4f69-ab1e-2d3ed05bafa6`)。写真は
   `tools/checks/aircraft_photo_render_check.gd`(新規。
   `DISPLAY=:0 godot4 --path . --script res://tools/checks/aircraft_photo_render_check.gd -- <機種> [前 0.9] [左 0.9] [上 0.25] [保存先]`)。
   引用モードは、artifact だけ(公開の docs には入れない。user 決定)。
2. **rig.json の新機能**(`scripts/aircraft_rig.gd`。詳細は
   `SPECS/aircraft-visual.md` の rig.json):
   - `source: "gear_up"`(脚上げで 1。扉を閉じた姿に置く。即時)。
     `max_deg` の既定が 90 なので、超えるときは `max_deg` も書く。
   - **`patches`**: 脚上げだけ見える板。水平な `polygon`、または
     点列 2 本を結ぶ `strip`。材質は借りて複製(両面・つや消し)、面ごと
     に頂点を分けた平らな陰、巻き順は外向き(裏向きだと、両面描画で
     法線が反転して、ぼけた陰が出る。ゲームで確認済み)。
3. **F-4EJ の脚庫**(外観モデルと `rig.json` は `user://models/f4ej/`。
   リポジトリ外。元は `rig.json.bak-20261218`): 主脚のハッチ
   (`stvork_gl`・`stvork_gl01`)は、蝶番で閉じる案をやめ(形から蝶番を
   決められない。user 決定)、`gear` で隠して、くぼみを `patches` の
   `fill_L`・`fill_R` で面一に埋めた。ノーズギア: 右へ開いた板
   `Object01` を +90° で閉じ(`gear_up`)、前の扉 `stvorka_nos` は捨てて
   (`gear` に入れて隠す)、`nose_ramp`(`strip`。両側に壁つき)で、
   `Object01` の前端と前の胴体の下面をつないだ。user がゲームで確認済み。
4. critic のレビュー済み(妥当な 4 件を直した)。見送り: 材質が
   ShaderMaterial のとき、`_fit` の外形に patch が入ること、
   場面側の切り替え(`_own_gear_up`)の検査が無いこと。

**次の作業**:
1. 古い `play-<日付>/` フォルダを消してよいか、user に聞く。
2. 新しい Release(`preview-20261218-01`)の確認(別 PC・Windows。
   今回は開発機以外では未確認と、本文に書いた)。
3. 前の節の「次の作業」(Windows の `tools.bat`・物理ページの数字・
   city-add の続き・伊丹・大阪の続き)は、そのまま有効。
4. 他の機体(零戦・UH-1J など)で、脚庫の扉が垂れ下がる等があれば、
   同じ手順(Blender で形を調べ、`gear` と `patches`)で直せる。

**教訓**: Blender の `matrix_world` は、`matrix_basis` を戻した直後は
`view_layer.update()` するまで古い値のまま(続けて回すと二重に回る)。
Godot の両面描画の材質は、裏向きの面の法線を反転する。巻き順は、
外向きの法線(時計回りが表)に合わせる。

---

**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## 以前の節(2026-12-18 tools.sh / run.sh・都市追加の説明ページ push 済み。当時の最新)

**状態**: `flight-in-colony`。**`81c1c6f` まで push 済み**(origin
と一致。この追記のコミットだけ、未 push)。未コミットは、伊丹・大阪の都市追加の作業中分だけ
(`CREDITS.md`・`tools/gsi/provenance.sqlite`・未追跡の
`tools/plateau/cities/itami.json`・`osaka.json`・
`tools/plateau/plans/itami_cut_plan.json`)。Release は
`preview-20261214-01` のまま(今回の変更は、次の Release から)。
user は出先に出る(remote-control で、このセッションを継続)。

**この日の変更**(すべて push 済み):
1. `README.md` の文言整理(`a8103c8`。NOTE・TIP・WARNING の
   alert 記法。同じ NOTE が複数あるのは user の意図で、直さない)。
2. **`tools.sh` / `tools.bat`**(`0abc8f1`・`7136acf`): `.venv` が
   無ければ作り、`requirements.txt` が変われば入れ直す(印は
   `.venv/.requirements.sha256`)。引数なし=venv 有効の shell、
   引数あり=その中で実行、`source tools.sh` は今の shell で有効。
   Windows の venv には `python3` が無いので `python` と読む。
   当初 `tool.sh` と名付けたが、`tools/` に揃えて改名(user 判断)。
3. **`run.sh` を、リポジトリ直下に 1 本に統合**: `game/` があれば
   zip 版(従来どおり。`userdata/`・同梱 Godot・`--verify`)、無ければ
   リポジトリ版(PATH の `godot4`、通常の `user://`)。
   `tools/pack_play_bundles.py` は、この `run.sh` を読んで zip に詰める。
   `tools/pack_release_data.py` の `TOOLS_INCLUDE` に tools.sh・tools.bat を
   足し、`.sh` は実行権つき(0o755)にした。
4. `docs/city-add.html`(都市の追加。「0. 準備」は、`bash tools.sh` と
   `python3 tools/city.py catalog build` だけ)と、目次のカードを push。
   artifact `86c1612b-ebba-449d-a33d-e6dbbb04a6ab` にも同じ変更を
   当て済み(引用モードつきは artifact だけ)。
5. README の「clone して、データ zip を足す」の起動を `bash run.sh` に。
6. memory: `project_tool-sh-run-sh-plan`(実装済みに更新)。
7. **「スペースコロニー内の物理」(`docs/physics.html`。`81c1c6f`)**:
   高度・飛ぶ向きによる体感の重力、ホイールブレーキの効き、36/18 で
   上昇・降下したときのコリオリによる針路のずれ(図 7 つ・表)。目次に
   カードを足した。artifact(引用モードつき):
   `8d657f0d-28a9-496c-a9da-0ae45fbbffa8`。数字は式から出した理論値で、
   **ゲームの実測との比較は未実施**。critic の指摘(空気の「風」の誤解・
   針路のずれは atan)は直した。ブレーキの μ は 0.4(ゲームの
   `MU_BRAKE` は 0.45。ページに断り書きあり)。ILS 自動着陸は、
   コリオリを直接は打ち消さず、ローカライザの偏差のフィードバックで直す
   (`f16_autoland.gd`)。「ローカライザ」の説明は足さない(user 決定)。
8. **表記の統一**(`2d9f573`): 「ホイール」「スペースコロニー」
   (「・」なし)「エアブレーキ」「フライ・バイ・ワイヤ」「コックピット」。
   user のメモ(`pending-checks.md`)は、そのまま。

**確認の状況**: Linux(この PC)は、`bash tools.sh`・`source`・
`.venv` を消した状態からの初回作成・`bash run.sh --compat`・
`--verify` の文言まで、user が実機で確認済み。critic は、tools.sh の
変更について呼び済み(指摘は直した)。

**次の作業**:
1. **Windows 11 で `tools.bat` を確認**(`SPECS/pending-checks.md`
   2026-12-18 の節。初回作成・`tools.bat python tools\city.py`・引数なしで
   `(.venv)` の cmd に入る)。critic の指摘で `endlocal & cmd /k` は
   直したが、実機は未確認。
2. 次の Release で、zip 版の `run.sh` が従来どおりか、edit-tools の zip
   に `tools.sh`・`tools.bat` が実行権つきで入るかを確認(edit-tools は
   `git ls-files` から作る。今はコミット済み)。
3. 物理ページの数字を、ゲームで確かめる(36/18 の手動の進入・離陸での
   針路のずれ、27 / 09 でのブレーキの効き)。ずれていたら、ページを直す。
   正本は `docs/physics.html`(元ファイルのスクラッチパッドは消える)。
   artifact へは同じ変更 + 引用モードを当てる(`SPECS/docs-pages.md`)。
4. 説明ページ(`docs/city-add.html`)の続き: ゲームのエディット画面の
   画像・LOD2 以降の細部。`tools/city.py` を変えたら、同ページと
   artifact も直す(`SPECS/docs-pages.md`)。
5. 伊丹・大阪の都市追加の続き(未コミット分)。
6. 前の節の「次の作業」(別 PC・Windows の確認ほか)。

**教訓**: `git add` に、改名で無くなった旧名のパスを 1 つでも混ぜると、
全体が失敗する(`pathspec did not match`)。コミットには、先に
ステージした改名だけが入った。`git status` で、コミットの中身を
必ず確かめる(今回は、amend して直した。push の前だった)。

---

**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## 以前の節(2026-12-16 都市追加の説明ページ(本番)・`--compat` の明るさ。当時の最新)

**状態**: `flight-in-colony`。`70e5998` まで push 済み。**未 push の
コミットが 2 件**(`d653941` `--compat` の明るさ・`61d4d5c` handoff)。
未コミットは、伊丹・大阪の都市追加の作業中分(`CREDITS.md`・
`tools/gsi/provenance.sqlite`・未追跡の `itami.json`・`osaka.json`・
`itami_cut_plan.json`)に加え、都市追加の説明ページ(`docs/city-add.html`・
`docs/index.html` のカード。**artifact が未完成なので、意図的にコミットしない**)。
Release は `preview-20261214-01` のまま(`--compat` の変更は入っていない。
次の Release から)。

**この日の変更**:
1. `--compat`(gl_compatibility)だけ、昼の光と霞を弱めた(コミット済み。
   `scripts/light_keys.gd`。光 0.5・霞 0.3。user が実機で決めた値)。

**都市の追加・編集の説明ページ(HTML 版に決定。試作は参考)**: user 依頼は、
`tools/city.py` による都市の追加・編集の説明を、図とスクリーンショット
(city.py の Web 画面・ゲームのエディット画面)つきの、アーティファクトに
すること。GitHub 公開前提(個人情報なし。都市名・地名は可)。push のたび・
user の指示のたびに更新する。user が内容を直せること。計画:
`~/.claude/plans/` の `pasted-content-id-4ec7-…md`(セッション固有。消えて
いるかも)。例の都市は岡山(`SPECS/city-pipeline.md` と同じ)。
1. **Docs 型の試作**(user が直接編集できる): アーティファクト
   `95e4bedc-e428-49d4-a594-1b609e5f99fc`(`https://claude.ai/artifact/KWYwCjPhARMLckHCQgn12j`)。
   init・doctor・plan の 3 節 + 表 1 + plan の地図画面の画像。user が文章・
   表を加筆済み。**欠点**: Markdown に書き出すと、中央寄せと画像が落ちる
   (画像は `[image: …]` の文字になる)。コメントも出ない。書き出しは、
   Docs の `export`(`file` はタブの id `018ac558-74b8`)。
   GitHub 風の見え方は、書き出した Markdown + 画像を pandoc(`-f gfm`)で
   描画して確かめた(スクラッチパッドの `gh/preview.html`。消える。
   Docs の画像は、書き出し後に `docs/img/` へ置いて `![](img/…)` に直す)。
2. **HTML 版の試作**(コメントで直す。claude が反映): アーティファクト
   `1a97a20e-635a-4702-ae25-4c9e01e1b286`(`https://claude.ai/artifact/4HTUdznVNpEumxHwxwnWPo`)。
   同じ内容 + クリックで切り替わる流れ図。user が出したコメント(準備の
   引用を 2 つに分ける・deactivate の改行・init の書式 + 例・`--pick` の
   説明)は反映済み。元のファイルはスクラッチパッドにあったが消える。
   `read_artifact` で取れる。
3. 地図画面のスクリーンショットの撮り方: `cities/<名前>/planner.html`
   (データ置き場)を `google-chrome --headless=new --no-sandbox
   --window-size=1500,950 --virtual-time-budget=15000 --screenshot=…`
   で撮れた(浜松で確認。lod2-map・course・airport・ゲームのエディット画面は
   未撮影。claude が撮る方針。困難なら user が手伝う)。

4. **比較資料**(2026-12-16 作成。HTML のアーティファクト。リポジトリには
   入れない): `a80ddb49-3410-434d-ac14-5b761fb21709`(`https://claude.ai/artifact/Mkcs3gMsxaSgJZaLA2qb92`)。
   要点: Docs の書き出しはサーバー側 10 ms だが、後の手作業が 6 手順
   (HTML 版は 1)。書き出しで落ちるのは、未承認の提案 2 件(Docs 試作に
   残してある)・画像 1・中央寄せ 1・コメント 3。「落ちる気がする」は実在。

5. **決定(2026-12-16)**: HTML 版で本番。`docs/city-add.html` と目次の
   カードを足した(未コミット。artifact の完成後にコミットする。user 指示)。artifact 本番: `86c1612b-ebba-449d-a33d-e6dbbb04a6ab`
   (`https://claude.ai/artifact/He8XqNiWg6RoBjf9Qp8ddC`。引用モードつき)。運用は
   `SPECS/docs-pages.md`。未: ゲームのエディット画面の画像・LOD2 以降の細部の見直し。

**次の作業**:
1. 説明ページ(`docs/city-add.html`)の続き: ゲームのエディット画面の画像を
   足す(未撮影。claude が撮る方針。困難なら user が手伝う)。`tools/city.py`
   を変えたら、同ページと artifact も直す(`SPECS/docs-pages.md`)。
2. (済み)Docs 型の試作は、使わない(HTML 版に決定。試作は残してあるだけ)。
3. 伊丹・大阪の都市追加の続き(未コミット分)。
4. 前の節の「次の作業」(別 PC・Windows の確認ほか)。

**教訓**: アーティファクトを編集するときは、コメントの引用が、直す箇所の
目印になる(`read_comments` の anchor の quote)。Docs の `update` は、
`ref` に本文ノード(`51169b56-cd18`)を使う(タブ id ではない)。Docs 型の
dark mode では、表の罫線が見えにくい(見出しに背景色を付けると分かるが、
user は戻した)。

---

**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## 以前の節(2026-12-14。当時の最新: UI 1920x1080・版の印・Release preview-20261214-01)

**状態**: `flight-in-colony`。**`70e5998` まで push 済み**(origin と
同じ)。Release は **`preview-20261214-01`**(prerelease。遊ぶ用 6 zip・
`edit-tools.zip`・`SHA256SUMS`)。zip の元のコミットは `4a2a11e`、タグの
コミットは README の `70e5998`。古い `preview-20261212` はタグごと消した。
ログインなしの取得と SHA256SUMS の照合は OK。出力フォルダ
`~/work/daily-flight-on-space-colony-releases/play-20261214-01/` は、
別 PC に持っていく用に残している。

**未コミット(伊丹・大阪の都市追加。作業中)**: `CREDITS.md`・
`tools/gsi/provenance.sqlite`(追跡済みで変更あり)、未追跡の
`tools/plateau/cities/itami.json`・`osaka.json`・
`tools/plateau/plans/itami_cut_plan.json`。**追跡ファイルに未コミットの
変更があると `pack_play_bundles.py` が止まる**ので、Release を作るときは
`git stash push CREDITS.md tools/gsi/provenance.sqlite` で退避し、終わって
から `git stash pop` で戻す(今回はそうした)。

**この日の変更**:
1. UI・HUD の基準を 1920x1080 にした(stretch)。マウスの見回しは
   `event.screen_relative`(`tools/checks/stretch_check.gd`)。
2. 遊ぶ用 zip の展開フォルダ名に版の印(`YYYYMMDD-NN`)を付けた
   (`pack_play_bundles.py --print-tag` / `--tag`)。
3. `bldg_fetch --plan` で、建物の無いデータセットを飛ばす。

**2026-12-15 の追記**: `--compat`(gl_compatibility)だけ、昼が白っぽい
との user 報告で、`scripts/light_keys.gd` に `COMPAT_LIGHT_SCALE`(0.5。
太陽・環境光)と `COMPAT_HAZE_SCALE`(0.3。昼の霞)を足した(user が実機
で決めた値)。環境変数で上書きできる(試すとき用)。zip(preview-20261214-01)
には入っていない。次の Release から。

**次の作業**:
1. 別 PC・Windows での、今回の zip の動作確認(zip は開発機以外で未確認)。
2. 伊丹・大阪の都市追加の続き(上の未コミット)。
3. 前の節の「次の作業」(user の実機確認・F1〜F4 図解の説明の確認・
   機種ごとの砲口の値の分離・`indoor_render_check.gd` の frame 25)。
4. `pack_play_bundles.py` の運用上の落とし穴(75086bd の critic の指摘。
   直していない):
   - `--only` を `--tag` なしで使うと、別の版のフォルダに入り、zip の組が
     分かれる(使い方 17〜19 行も `--tag` を示していない)。
   - `--out` を替えて `--tag` を省くと、連番が進まない(`next_tag()` は
     `RELEASES_ROOT` の `play-*` と git のタグしか見ない)。
   - `git ls-remote` が失敗すると、黙って飛ばす(警告が無い)。
   - `--self-test` が `git ls-remote` でネットワークに出る(遅い・結果が
     origin しだい)。
   - `release-push` の手順 11・12 の片づけ(古いタグ・`play-<版>/` の
     削除)が、同日に作り直すときの版の印の使い回しを防ぐ手がかりを消す。
     同じ日に作り直すときは、`--tag` で次の連番を明示する。

**教訓**: スクラッチパッドのフォルダが無いと、`> ログ` のリダイレクトが
失敗して、コマンド自体が実行されない(最初の pack が、何もせず失敗した)。
先に `mkdir -p` する。

---

**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## 以前の節(2026-12-12。当時の最新: 標的カメラの規則・図解 4 ページ・Release preview-20261212)

**状態**: `flight-in-colony`。**`13702d7` まで push 済み**(origin と同じ)。
未コミットは、この節の追記だけ。Release は **`preview-20261212`**
(prerelease。遊ぶ用 6 zip・`edit-tools.zip`・`SHA256SUMS`。zip の元の
コミットは `ac1e532`、タグのコミットは README の `13702d7`)。古い
`preview-20261211` はタグごと消した。出力フォルダ
(`play-2026-12-09`・`play-2026-12-12`)も消した。ログインなしの取得と
SHA256SUMS の照合は OK。GitHub Pages(`docs/`。4 ページ + 目次)は公開済み
(https://kuma35.github.io/daily-flight-on-space-colony/)。

**この日の変更**:
1. 標的カメラ(リプレイの 9・0)の切り替え規則: 追う標的を状態で持つ。
   撃破は爆発が収まるまで待つ(敵機 2.2 秒・バルーン 0.9 秒)・手動や
   撃破以外の変更は即座・標的 0 は Chase。`f16_scene.gd` の
   `_tgt_cam_update`、検査 `tools/checks/target_cam_check.gd`。
   限界は `SPECS/replay.md`(書き出し開始のシークでリセット・待ちの
   途中へのシークは待ちを再現しない・手動の 9/0 が Chase になると見回し
   `;` は効かない)。
2. F2 で「室内」を選んだとき、案内の 1 行を出す(`menu_ui.gd`)。
3. `city.py purge` の表示を直した(残すものの列挙・`--yes` の案内)。
4. 図解 `docs/menus.html`(F1〜F4 メニューの一覧)を追加。リプレイの
   操作一覧に T・C、F9/F10 は「未割当」。artifact も同じ内容に更新済み
   (slug と対応表は `SPECS/docs-pages.md`)。

**次の作業**:
1. user の実機確認(`SPECS/pending-checks.md` 先頭の節: 標的カメラの
   規則 3 件・室内の案内・室内の向き・purge/restore)。F1〜F4 図解の、
   claude の推測で書いた説明(F1 の「建物の灯り」「自機を初期位置に戻す」、
   F2 のゲームモード 4 種、F4 の効果音の種類)を、user が見て直す。
2. 前の節の残り(段階 4 の F8・F5・Ctrl+F8、見回し、Chase L/R、書き出し中の
   表示、R5 音・R7、別 PC / Windows の確認)。
3. 機種ごとの砲口の値の分離(将来)。
4. 室内の `indoor_render_check.gd` は、2026-12-11 に回すと frame 25 の
   撮影が「読み込み中」に当たった(向きの変更との関係は未調査)。

**教訓**: push 前に `pending-checks.md` にホームの絶対パス(画像の参照)が
入っていたことがあった。メモに画像のパスを書くときは `~/Pictures/…` の形に。
artifact の URL は、必ずツールの応答(get_artifact)から取る(作り話を書かない)。

---

## 以前の節(2026-12-11)

**状態(当時)**: `7fb6a46` まで push 済み。Release は `preview-20261211`
(zip の元は `463aa34`、タグは README の `7fb6a46`)。


**今回の変更**:
1. k_f16 の砲口(ゲームの GUN の曳光弾)を、コックピット後ろの
   左側から、機軸と平行に出す(収束は削除)。`SPECS/gun-muzzle.md`
   (Blender の資料はリポジトリ外 `~/work/...-materials/`)。user
   が実機 OK。砲口の値は全機種共通 → 機種ごとに分けるのは将来。
2. リプレイ: 最短の長さ(F1)の保護をやめた(トラック・コメント
   つきでも、短ければ消す)。F7 に「リプレイを削除」(確認つき)・
   帯・色つきの行・色つきボタン・「再生(F6)」。F6 = 再生。
3. 標的カメラ: 9 = 標的から自機を見る(線の向こう側 26 m)、
   0 = 自機から標的を見る(HUD 非表示)。標的の位置は、描かれる機体と
   同じ時刻へ外挿(`GameRange.puppet_render_dt`)。9 の揺れは、user が
   実機で解消を確認。

**その後の作業(未コミット。メモ 3 件への対応)**:
1. 室内の初期の向きを窓(部屋の +Z)へ。`SceneRouter.INDOOR_SPAWN_BASIS`・
   `main.tscn` の Player・`reset_to_start`。検査 `indoor_spawn_check.gd`
   (新規)。`indoor_render_check.gd` は `PI +` を外した(ただし、この
   検査は、2026-12-11 に回したら、frame 25 の撮影が「読み込み中」の
   表示に当たっていた。向きの変更との関係は未確認(変更前に同じかも
   未確認。未調査)。
2. `city.py <都市> purge [--yes] / restore`(建物の生の GML = `bldg_raw_*`・
   `gml_cache` の削除と取り直し)。`SPECS/city-pipeline.md`「元データの
   削除と取り直し」。`city_check.py` にテスト。okutama2 の取り直しは、
   元と同一(`diff -rq`)。`plateau/` 直下の古い `*_bldg_raw*`(約 4.4 GB)
   は、user の指示で、手で消した(2026-12-11)。実データの purge は
   していない(user が都市ごとに実行する)。
3. メモ 1(9 カメ + 帯が標的に付いて見える)は、**コードは自機に追随**
   (帯の先頭 = 自機の 42.5 m 後ろ。実測)。標的が自機を追う対戦で、
   9 カメ(標的の 26 m 後ろ)の視線上に自機・帯の先頭が重なって見える
   だけ。user 決定: 直さない。SPECS/replay.md・docs/・artifact「リプレイの操作一覧」に [NOTE!] を足した(操作ヘルプには入れない。user 指示)。

**注意(教訓)**: push 前の確認で、`pending-checks.md` に、ホームの
絶対パス(画像の参照)が入っていたのを見つけ、未 push の 16
コミットを `filter-branch` で書き直した(公開済みの履歴には無かった)。
メモに画像のパスを書くときは `~/Pictures/…` の形にする。

**次の作業**:
1. user の実機確認(`SPECS/pending-checks.md` 先頭の節: 室内の向き・
   purge/restore)。メモ 1 の方針を決めて対応。
2. 前の節の残り(段階 4 の F8・F5・Ctrl+F8、見回し、Chase L/R、
   書き出し中の表示、R5 音・R7、別 PC / Windows の確認)。
3. (標的カメラの切り替え規則は、2026-12-12 に実装済み。撃破で待つ・
   手動は即座・標的 0 で Chase。実機確認待ち。`target_cam_check.gd`)
4. 機種ごとの砲口の値の分離(将来)。

---

**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## (当時の最新)2026-12-10 リプレイ段階 4・機能の整理・操作一覧

**状態**: `flight-in-colony`。作業ツリーはきれい。**未 push は
13 コミット**(origin は `17bdea0`)。最後の 3 つ: `bbc742b`(室内の
重力メニューと時間の速さ - ^ の削除)・`5247171`(k_f16 ラダー
の記録)・`d4695be`(段階 4・削除・キー変更・名称変更。大きい)。
critic のレビュー済み(指摘は修正済み)。push・Release は user の
指示待ち(「pushのみ」/「release付きpush」。事前に個人情報の確認)。

**今回の変更**:
1. リプレイ段階 4: Ctrl+F8 = 管制塔の固定カメラ(中は管制塔の
   建物を非表示)、Shift+F8 = 位置の登録、F5 = 飛行カメラ。F9(遠景)
   は削除(`scripts/colony_wireframe.gd` は部品として残した)。
2. **削除した機能**(復活の手順は `SPECS/removed-features.md`。基準
   コミット `3c1a362`): F9/F10 の被弾確認キー、演出の速さ
   PageUp/PageDown、再生の速さ ↑↓、時間の速さ - ^、室内の重力切り替え
   (通常/低/無重力)。無重力・低重力は、屋外の中心軸付近で使う。
3. キー変更: 自動カメラ R(旧 O)、イン点 I・アウト点 O(旧 9・0)。
   名称: 「帯」(デブリーフィング)、「地面」(旧「床」。識別子と物理・
   空港の「床からの高度」は替えていない。user への確認 2-3 は未回答)。
4. k_f16 のラダーを、前縁のヒンジ線に沿う斜めの軸に修正(rig.json は
   リポジトリ外。user が実機 OK)。
5. アーティファクト(Claude の画面。リポジトリ外): 「リプレイの操作
   一覧」「機体ごとの操作一覧」。JIS/US の切り替えつき(既定 JIS)。
   キーを変えたら、作り直す(元の HTML はスクラッチにあり、消える)。

**次の作業**:
1. user の実機確認: 見回し(`;`)と Free、Chase L/R、書き出し中の
   表示と終了確認、段階 4(F8・F5・Ctrl+F8 と建物の非表示)。確認後に
   `pending-checks.md` のメモを `[x]` にしてもらう。
2. push(user の指示で)。
3. 保留: (室内の機体パネルの案内は、2026-12-12 に対応済み。)
   `SPECS/replay.md` の限界に「飛行カメラ中の数字キー/F8 はトラックに
   書くが画面は飛行カメラのまま」を追記。管制塔の視点の高さ(28 m)の
   描画確認。`replay_export_check`・`replay_timeline_render_check` 等
   の画面つき検査は今回未実行(起動中の Godot が無いのを確かめてから)。
4. 前の節の残り(R5 音・R7・別 PC / Windows の確認)。

---

**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## (当時の最新)2026-12-09 リプレイ R4: 自機以外の記録・再生

**状態**: `flight-in-colony`。**`4ea91a5` まで、`17bdea0` まで
push 済み**(R4 は、この節のコミットで**コミット済み・push は
まだ**。作業ツリーはきれい。critic のレビュー済み・指摘 1〜5 を
修正済み)。Release は `preview-20261209`(R4 は含まない)。
headless の検査は全部 OK(`replay_world_check` を新規)。描画の検査
(`DISPLAY=:0`)と実機確認は、まだ(user が出先だった)。

**今回の変更**(仕様は `SPECS/replay.md` の「R4」):
1. 敵機・ゲームの MSL・曳光弾・爆発・バルーン・リングと、HUD の
   ゲーム表示(文字・CCIP・枠・シーカー・レーダー)を記録・再生
   (人形の `GameRange` が描く。`scripts/replay_world.gd` が補間)。
2. ファイル形式 4(形式 3 も読む)。ヘッダに `game_mode`。F7 の
   一覧にモード名。
3. 機体・ゲームモードを変えると、記録を新しいファイルに分ける
   (user 指示)。

**追加(同日)**: リプレイの**デブリーフィング**(再生中に 8。床から
見た経路と慣性系の経路の帯・まとめ。`SPECS/replay.md` の末尾)。
R4 の次のコミットで、コミット済み・push はまだ(critic のレビュー済み・
指摘 5 件を修正済み)。
ゲームの爆撃・救援物資の投下・空対地の機能は、作らない(自動判定で
止められた件。user に伝え済み)。

**次の作業**:
1. user の実機確認(`pending-checks.md` の 2026-12-09 の R4 と
   デブリーフィングの節)。
   画面の検査 `replay_timeline_render_check` 等も、Godot が起動して
   いないのを確かめてから回す。
2. push(user の指示で。「pushのみ」/「release付きpush」)。
3. 残りの候補: R5(音)・R7、別 PC・Windows での確認、
   既知の未対応(前の節の 3)。

---
**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## 2026-12-09 リプレイの時間軸・時刻の再現・書き出し(当時の最新)

**状態**: `flight-in-colony`。**`17bdea0` まで push 済み**
(origin と同じ。作業ツリーはきれい。この節のコミットを除く)。
Release は `preview-20261209`(prerelease。zip の元のコミットは
`53478dd`、タグのコミットは README のコミット `17bdea0`)。古い
`preview-20261207` はタグごと消した。zip のフォルダは
`~/work/daily-flight-on-space-colony-releases/play-2026-12-09/`
(古い `play-2026-12-07/` は消した)。実機確認は全部済み
(`pending-checks.md` は全項目 `[x]`)。critic のレビューは済み。

**今回の変更**(仕様は `SPECS/replay.md`):
1. R6 区間指定の動画の書き出し(別インスタンス + Movie Maker →
   ffmpeg で mp4)。9 / 0 / Backspace で区間。
2. 操作バーの時間軸(カメラの帯・O 由来 / 手動・区間・再生位置)
   と、カメラの凡例。
3. 一人称 ⇔ 外のカメラは、ブレンドせずカット。
4. 2 分未満の記録は残さない(F1 のメニュー。既定 120 秒)。
5. 記録した時刻の空で再生(日にちは 1 日目固定)。T で時間帯を送り、
   トラックの `clock_offset` に保存(書き出しにも効く)。
6. README に「リプレイ」の節を足した。

**次の作業**(user が決める。候補):
1. 別 PC・Windows での確認(今回の Release は、開発機以外では
   未確認)。
2. リプレイの続き: R4(敵機・ゲームの MSL・弾・爆発・標的・リング
   の再生)・R5(音)・R7。
3. 既知の未対応: トラックを指定しない書き出しは、最新トラックの
   カメラと時刻のずらしが効く(`replay_export.gd` のコメントと不一
   致。F7 からは必ずトラックを選ぶので実害は小さい)。Chase ↔ Lead
   のように機体の前後をまたぐブレンドは、機体の内部を通りうる。
   機体モデルの出典(CC BY)の全文が README から消えている
   (`CREDITS.md` に全文があるか、確認する)。

---

**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## 過去の引き継ぎ(2026-12-07 複数トラック・コメント・F7 選択画面。当時の最新)

**状態**: `flight-in-colony`。**`b88aa66` まで push 済み**
(origin と同じ。作業ツリーはきれい)。Release は
`preview-20261207`(prerelease。zip の元のコミットは `e3ef6d1`
`Bump config/version`、タグのコミットは README のコミット
`b88aa66`)。古い `preview-20261205` はタグごと消した。zip の
フォルダは `~/work/daily-flight-on-space-colony-releases/
play-2026-12-07/`(古い `play-2026-12-05/` は消した)。
critic のレビューは済み(直していない限界は `SPECS/replay.md` の
末尾)。検査は全部通っている。実機確認は済み(IME は決着)。
2026-12-07 に、ゲームの爆弾・目標まわりの未コミットの作業(
`bombing.md` の設計に基づく)を、user の指示で捨てて、
`b88aa66` に戻した。`bombing.md` は削除済み。**その件は忘れる**
(user 指示)。

**今回の変更**(仕様は `SPECS/replay.md` 末尾の節):
1. 1 つのリプレイに、カメラ・トラックを複数(`.dfrp.<日時>.cam`)。
   開くとき最新のコピーが作業用に。**最初に編集したとき**に新ファ
   イル。いじらなければ作らない。
2. F11 = 編集停止中 ⇔ 編集中(既定は編集中。操作はトラックに記録)。
   Backspace 廃止。Delete = いまより後のキーを消す。
3. コメント(1 行): リプレイ = `.dfrp.txt`、トラック = `.cam` の
   `comment`。
4. F7 = 選択画面(`scripts/replay_browser.gd`)。キー一覧・コメント
   編集・トラック削除・再生。
5. 図解のアーティファクト(第 2 版):
   https://claude.ai/artifact/EobCVEuNBz2RmAjx9T4jyU

**次の作業**(user が決める。候補):
1. 別 PC・Windows での確認(今回の Release は未確認と書いてある)。
2. リプレイの続き(R4・R5・R6 の書き出しなど、R7 の続き。
   `SPECS/replay.md`)。

---

**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## (当時の最新)2026-12-06 リプレイ R3・自動保存

**状態**: `flight-in-colony`。コミットは `532bf9f`(R1 記録・
R2 再生。**push していない**。origin は `d909dd9`)。それより
後の作業は**未コミット**(下記)。`SPECS/bombing.md` は user の
メモなので**コミットしない**。critic のレビューは済み(指摘は
対応済み。`SPECS/replay.md` の末尾に、直していない限界を記録)。
検査は `replay_check`・`replay_scene_check`・
`replay_camera_check`・`input_actions_check`・`menu_check`・
`standalone_check.sh` が通っている。**実機の確認は、まだ**
(`SPECS/pending-checks.md` の先頭 3 節)。

**未コミットの作業**(コミットは user の指示で。件名は英語・
本文は `JP:`。push 前は個人情報の確認):
1. **R3 カメラワーク**: `scripts/replay_camera.gd`(リグ 7 種)・
   `replay_camera_track.gd`(カメラ・トラック)・`f16_scene.gd`。
   F8 次のカメラ・**数字 1〜7 で直接選択**・O 自動・F11 REC・
   Backspace トラック ⇔ 手動・Delete 消去・ホイール = カメラ
   ごとのズーム。REC 中は左上に「● 録画中(00秒) F11 で終了」。
2. **速さは 2 種類**: ↑↓ = 編集用(保存しない)、PageUp/PageDown
   = 演出(REC 中だけ。トラックのキーの `speed`。書き出しに効く)。
3. **自動保存**(F5 の保存を置き換え。**F5 は空き**): 飛行を常に
   記録し、10 秒ごとに `user://replays/replay-<日時>.dfrp` へ
   追記。形式 3(塊の列)。上限 100 MB(古い順に消す)。F6 =
   いまのファイルを再生、F7 = 新しい順に開く(再生中にもう一度
   で 1 つ前)。カメラ・トラックは `.dfrp.cam` に自動保存。
4. **F1 のメニュー**に「リプレイ機能を使う」(既定 ON。Android は
   既定 OFF)と、操作バーを撮影に写す設定を移した。

**次の作業**(user の判断待ち):
1. user が実機で確認(`pending-checks.md`。引っかかり・F1 の
   メニュー・F6/F7・カメラ・REC・演出の速さ)。結果で直す。
2. 確認後、コミット(`git status` を見て、`bombing.md` を除く)。
3. R6(静止画・区間録画。別プロセスの Movie Maker。編集用の速さ
   = 1 倍、演出はトラックのとおり)→ R4(敵・MSL・弾)→ R5(音)
   → R7(ファイルの選択 UI・Android)。自由カメラ(種類 8)は
   未実装(キーは 8 を割り当てる想定)。

**教訓**:
1. 検査が user の本物の `user://replays` に書く・消す恐れが
   あった(critic が発見)。headless・検査用の設定では自動保存
   しない。`prune` は、フォルダを引数に取る。
2. `[` `]` はスロットルのキー。キーの空きは `input_actions_check`
   で確かめる(重複は SHARED_ACROSS_SCENES に理由つきで)。
3. 場面の検査で記録を `clear()` するときは、新しいファイルへ
   (`_fresh_file`)。ファイルの時刻が、単調でなくなるため。

---

**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## 2026-12-03 夕の引き継ぎ(当時の最新。2026-12-05 に状態を追記)

**状態**(2026-12-05 追記): `flight-in-colony`。**push 済み
(`d909dd9` まで)**。作業ツリーはきれい。2026-12-05 に push した分:
- `07aaa2b` 効果音(`SPECS/sound.md`。自作の合成音・F4 の音の
  メニュー。**全体の既定は OFF**。user の試聴で UI のクリック・
  リング以外は NG、外部の素材は別途検討中)。
  `SPECS/sound-handoff.md` は経緯として同じコミットに含めた。
- `98e18cb` EU の PLD の検討の記録(`SPECS/release.md`。何もしない)。
- `b85a421` 滑走路の番号(36/18・09/27)・HUD の G の後ろの SW/ASW・
  端の山の診断メッセージを通常は出さない。user の確認待ちは
  `SPECS/pending-checks.md`。
- `d909dd9` push の手順を、プロジェクトのスキル
  (`.claude/skills/push-only`・`release-push`)に書いた。スキルは
  git に載せない(`.git/info/exclude`。この PC だけ)。

Release は `preview-20261205` のまま(prerelease。`f1b13f4` から作った
遊ぶ用 6 種 + edit-tools + SHA256SUMS。上の 4 コミットは入っていない)。
古い `preview-20261202` はタグごと消した(user 指示。古い Release は
載せない)。

**この回にしたこと**(詳細は各ファイル):
- Android の UI の整理(`1d8a8eb`。user の実機確認済み)。☰ メニュー
  の項目の削除・チェックボックスを大きなトグルに、ゲームの MSL・GUN
  を左上に、VIEW・ILS-AUTO(トグル・点灯)のボタン、A-BRK を右の
  3 段目、時計を最上部(タップで次の時間帯)、状態表示・ロード画面の
  文字を大きく、F-16 の横の視野角を PC にそろえ、レーダーを右上へ。
  鏡面反射を Android で切った(白いちらつき・黒い四角の対策。
  `scripts/android/specular_off.gd`)。確認の記録は
  `SPECS/pending-checks-android.md`(すべて確認済み)。
- F-16 以外の空中の出発(`b00d4cf`・`1a10c1d`・`9990a33`。PC で
  user 確認済み)。固定翼機は、その地点で水平飛行できる最低限の速さ
  (1 G の失速速度の 1.2 倍・フラップ 0)と釣り合いのピッチ・推力・
  トリムで始める。ヘリはその場のホバー。`dev.cfg` の速さは F-16
  だけに効く。釣り合いは地点ごとにキャッシュ。検査は
  `tools/checks/air_start_check.gd`。詳細は `SPECS/aircraft-types.md`
  の「空中の出発の速さ」。

**次の作業**
1. 別 PC・Windows で `preview-20261205` の動作確認(未確認)。
1-1. 効果音: 外部の素材の検討(保留。user が別途)。決まれば
   `user://sounds/` で試して差し替え。PC の残りの確認と Android は
   `pending-checks.md`・`pending-checks-android.md` の「効果音」。
   全体 OFF でもループはミュートで回り続ける(Android の負荷を測る
   ときの注意。critic 2026-12-05)。
2. 保留(user 決定。今は直さない): 直結の機体(零戦・SPAD XIII)の
   自動トリム(`f16_fcs.gd` の `_auto_trim`)が、低速で機首下げへ
   発散する。`SPECS/aircraft-types.md` の「空中の出発の速さ」。
3. Android の残り:
   - F-16 の HUD の左下の文字・AOA の目盛りが、スロットル・ペダルに
     少し触れる。
   - ✈ のパネルが、起動時に開いていることがある(原因は未調査)。
   - 段階 E(発熱・長時間・ライフサイクル)、F(署名・README・アプリ
     内の出典)。他の機体(F-4EJ・零戦・SPAD・UH-1J)のタッチ操作は
     未確認(UH-1J のコレクティブの扱いなど)。
4. 前回からの残り(別 PC・Windows の確認、速度表示の既定値など)は、
   下の 2026-12-02 の節。

**Android の実機の起動**(地形は PC で軽くしたもの。
`/tmp/android_terrain` は再起動で消えるので、消えたら作り直す):
  `python3 -I tools/android_pack.py hamamatsu kurashiki2 okutama2 --out /tmp/android_terrain --lod2 3 --min-side 20 --min-height 20 --override okutama2:5:8`
  → `tools/android/build_perf_apk.sh --terrain-dir /tmp/android_terrain --flight --settings "render_scale=0.4;shadows=0" --ui "end_mountain=false;building_detail=false;help_visible=false;start_mode=0"`

**教訓**
- Adreno 710(Mobile レンダラー)では、材質の鏡面反射が化ける
  (舗装が真っ黒・壁や窓が高速に白く光る・黒い四角)。Android では
  鏡面反射を切る。
- 「操作できない」報告は、まず出発の条件を疑う。ヘリが前へ加速
  しないのは、制御則ではなく、`dev.cfg` の F-16 向けの速さ
  (150 m/s)で始まっていたためだった。
- 新しい分岐を足したら、それを通る検査があるか確かめる
  (`f16_scene_check` は F-16 だけで、F-16 以外の出発を通らなかった)。

---

**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## 引き継ぎ 2026-12-03 朝(当時の最新)

**状態**: `flight-in-colony`。**未 push**(origin より 16 コミット先。最後は
handoff 更新のコミット。その前は `e784639`)。作業ツリーはきれい。

**Android 版(SH-54D)を進めた**。計画は `SPECS/android-plan.md`、計測は
`SPECS/android.md`、実機の確認は `SPECS/pending-checks-android.md`(PC 版の
`pending-checks.md` と分ける。user 指示)。
- 実機の起動(端末を USB でつなぐ。地形は PC で軽くしたもの):
  `python3 -I tools/android_pack.py hamamatsu kurashiki2 okutama2 --out /tmp/android_terrain --lod2 3 --min-side 20 --min-height 20 --override okutama2:5:8`
  → `tools/android/build_perf_apk.sh --terrain-dir /tmp/android_terrain --flight --settings "render_scale=0.4;shadows=0" --ui "end_mountain=false;building_detail=false;help_visible=false;start_mode=0"`
  (`/tmp/android_terrain` は再起動で消える。消えたら作り直す)。
- タッチ操作(`scripts/android/touch_controls.gd`。`tools/android/flight_stats.gd`
  が root に置く)は、操縦の対象で配置を替える:
  - F-16: スティック・ラダー・スロットル(初期は下端。空中スタートは触るまで
    出発の推力)、ボタンはゲームの GUN・ゲームの MSL・A-BRK(トグル。
    再スタートで OFF)・GEAR・VIEW・CENTER。W-BRK・FLAP・TGT・HUD のボタンは
    消して自動にした(接地中の THR 0% で自動ブレーキ。速さに応じて段階的)。
  - ロボット・ビークル: スティック = 前後と向き、スロットル = BOOST、
    ボタンは UP・DOWN・CENTER とビークルだけ GEAR(走行 ⇔ 飛行)。効かない
    ボタン・BOOST は暗く描く。
  - 見回しは画面の中央だけ(F-16 の追尾視点はピンチでズームも)。Android では、
    タッチから作られるマウスの動きでは見回さない。色は HUD の色に合わせる。
- 実機の確認待ちの項目: `pending-checks-android.md` の先頭の節
  「ロボット・ビークルのタッチ操作」の残り(スティック・BOOST・UP/DOWN・
  見回し)。ほかの節は、すべて確認済み。
- 既知: 端末が落ちるのは、他アプリのメモリ圧迫(lmkd)が原因らしい
  (YouTube 等を閉じると落ちない)。

**次の作業**
1. ロボット・ビークルのタッチ操作の実機確認(user)。
2. 左下の状態表示とメッセージの帯が、スロットル・スティックと重なる件。
3. push(事前に個人情報を確認)。
4. Android の残りの段階: E(発熱・長時間・ライフサイクル)、F(署名・
   README・アプリ内の出典)。他の機体(F-4EJ・零戦・SPAD・UH-1J)の
   タッチ操作は未確認(UH-1J のコレクティブの扱いなど)。
5. 前回からの残り(別 PC・Windows の確認、速度表示の既定値など)は、
   下の 2026-12-02 の節。

**教訓**
- Sonnet 5.5 の safeguard が、ゲームの GUN・MSL・標的の語を兵器開発と
  誤解して止めた。応答・計画・依頼文・コミットでは「ゲームの GUN」の
  ように、ゲーム内のものと明記する(user 指示)。
- adb の `input` では 2 本指(ピンチ)を再現できない。実機の確認は user に頼む。
- 自動ブレーキを全量で掛けると、着陸直後の高速で機首が下がって墜落する
  (自動着陸と同じ、速さに応じた掛け方を使う)。

---

**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## 引き継ぎ 2026-12-02(当時の最新)

**状態**: `flight-in-colony`。**push 済み(`270809f`)**。作業ツリーはきれい。
Release `preview-20261202` は、UH-1J 入りの zip(遊ぶ用 6 種 + edit-tools +
SHA256SUMS)に差し替えた(同じタグ。`--clobber`。大きさは README の表と一致)。

**追加の機体は全部揃った**(F-4EJ・零戦・SPAD XIII・UH-1J。user の実機確認
OK。UH-1J の「補助なし」「着陸」も、2026-12-02 夜に OK)。

**この 2 日にやったこと**
- 零戦: 手放しで 3 点姿勢から浮くよう、車輪の位置・自動トリム(地上でも効く)・
  外観(主脚を描く・3 翅プロペラ。停止時とそれ以外で切り替え)を直した。
- F-16 の空力表(TP-1538)の読み合わせの修正をコミットした。
- SPAD XIII: 固定脚(`gear_fixed`)・外観(mgg8 の C.1・CC0。赤い翅を
  `prop_carve` で取り除き、濃い茶色の 2 翅に差し替え)・地上で外観を水平に
  見せる(`ground_visual_level`)・追尾カメラが地面の下へ潜らない(0.3 m)。
- UH-1J(ヘリ。段階 4): ヘリ用の自作の式(`F16Flight._evaluate_heli`)・
  `"fcs": "heli"`(補助あり・なしをメニューで切り替え。`UiState.heli_assist`)・
  スキッド(`mu_skid`)・ホイールブレーキ無し(`wheel_brake` 0)・ヘリ用の HUD・
  回るロータ(`AircraftVisual.add_rotor`)・外観は manilov.ap の Uh1(CC BY。
  mgg8 の UH-1H(CC0)は、ロータが胴体のメッシュに含まれるので不採用)。
  根拠は `AIRCRAFT.md` の末尾。`SPECS/aircraft-types.md` の段階 4。
- 2026-12-02 夜(UH-1J の確認のあと): 速度テープを、機首方向の符号つき(後進は
  負)+ `LAT`(横方向)にした。F2 メニューのチェック(`UiState.heli_signed_speed`、
  既定オン)で、従来の全体の速さに戻せる。補助なしのペダル中立のテール推力を
  コレクティブに応じて減らした(着陸後に回り続けない。`q_neutral`)。ロータは、
  地上でコレクティブ 0 になると約 15 秒で止まる(外観だけ。`_rotor_spin`。
  推力には影響しない)。コミット `7a292ad`。critic の指摘(視点で止まる・高度テープの
  負目盛り)は直した。
- `SPECS/android-plan.md`(Android 版の計画案。ターゲット SH-54D)を足した
  (`270809f`)。リポジトリは分けない案。user への質問 5 つは未回答。**保留**。
- Release を `preview-20261202` に作り直した(UH-1J 入り)。

**次の作業(順序は user 決定)**
1. 別 PC・Windows の動作確認(Release の zip を渡す手順を案内する)。
   Windows 版は、実行ファイルの形式の確認までで、起動は未確認。
2. 速度表示(符号つき・全体)の既定値を、使ってみて決める。
3. Android 版: `SPECS/android-plan.md` の採否と質問への回答(保留中)。
4. その他: Wayland ドライバでスロットルのキーが効かない件(既知・未解決。
   `--display-driver wayland` を付けない運用。`README.md`)。F-16 の空力表の
   CY・Cl の δa/δr の表(約 1,500 セル)は、比べられていない。UH-1J の
   既知の制限: 地上のロール抑え(`f16_gear.gd` の `ROLL_HOLD_K`)が F-16 向けの
   まま・オートローテーションの再突入(着地の引き起こし)は簡略・HUD の
   ヘリ用はヘリパッド・ILS 無し。空港のヘリパッドは無い。

**リポジトリの外のデータ**(消さない)
- `user://models/{k_f16,f4ej,a6m,spad13,uh1j}/`: 取り込み済みの外観(k_f16 の
  `rig.json` に `airbrake`)。`user://model_sources/{f4ej,a6m,spad13,spad13_b,
  uh1j,uh1j_a_unused}/`: 取り込み用の元の zip(`spad13_b` = 不採用の Flying
  Circus、`uh1j_a_unused` = 不採用の mgg8 の UH-1H)。
- `~/work/daily-flight-on-space-colony-data/aircraft-sources/`: FlightGear 等の
  元の zip(参考用)。`~/work/daily-flight-on-space-colony-releases/play-<日付>/`: 作った
  Release の zip(古い日付は、消してよい)。

**教訓**
- 外観モデルの部品が胴体のメッシュに含まれる(ロータ・プロペラなど)ときは、
  三角形の重心の範囲で取り除く(`remove_prop_mesh`。モデルごとの範囲は
  `rig.json` の `prop_carve`)。別部品のモデルは、`rig.json` の `hide` で足りる。
- 外観が水平な姿勢で作られた尾輪式(SPAD)は、物理の 3 点姿勢と合わないので、
  地上では外観を主脚まわりに回して水平に見せる(`ground_visual_level`)。
- ヘリは、中立のサイクリックを、ホバーの釣り合い(トリム)にしておく。補助は、
  トリムの残りだけを打ち消す(二重に打ち消すと、手放しで流れ続ける)。
- critic のレビューは毎回、重大でない食い違い(文書・0 割り・設定の逆効果)を
  見つけた。コミット前に、必ず回す。

---

**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## 引き継ぎ(2026-12-01)(当時の最新)

**状態**: `flight-in-colony`。push 済みは `8603c8c` まで(Release
`preview-20261130b`)。**未 push のコミットが 2 つ**: `5c7f6c1`(零戦の
調査の記録)・`96fcdc7`(F-16 のエアブレーキ。user 確認 OK でクローズ)。
push の前に、CLAUDE.md の「push 前の個人情報の確認」をやる。

**この日にやったこと**
- F-16 のエアブレーキ: 外観モデルのメッシュから板を切り出し、閉じて
  いる間は元の絵のまま、開くと中身の詰まった楔として蝶番のまわりに
  回す(`scripts/aircraft_airbrake.gd`・`SPECS/aircraft-visual.md`)。
  データは、モデルの `rig.json` の `airbrake`(リポジトリの外)。
- F-4EJ・零戦: エアブレーキの板の動きは F-16 だけ。F-4EJ は抗力と
  HUD の表示だけ、零戦はエアブレーキ無し。
- 零戦(段階 2)を実装(**未コミット**): プロペラ推力・反トルク・
  直結の操縦(自動トリム・荷重の戻し)・尾輪式の脚・外観(manilov.ap の
  A6m3、CC BY)。`SPECS/aircraft-types.md` の段階 2。
- F-4EJ の脚の寸法を、FlightGear の F-4(YASim。GPL)の寸法で見直し
  (**未コミット**。`data/aircraft/f4ej.json`)。
- F-16 の空力表(`data/f16_aero/tp1538_table3.json`)を、FlightGear の
  F-16(JSBSim)の表と独立に読み合わせ、食い違った 367 セルを PDF の
  画像で確認して直した(**未コミット**。333 セル変更。食い違いは 34
  セルだけ。`AIRCRAFT.md` の末尾・`tools/aero_extract/`)。

**未コミットの変更(実機確認待ち。確認が済んだ分から、分けてコミット)**
1. 零戦: `data/aircraft/{a6m.json,models/a6m.json,rigs/a6m.json}`・
   `f16_fcs.gd` の direct モード・`f16_flight.gd` のプロペラ・
   `f16_gear.gd` の尾輪の操向・`aircraft_flight_check` ほか。
2. F-4EJ の脚の見直し(`f4ej.json`)・`f16_scene.gd` の出発の高度
   (`flight.WHEEL_Z`)・検査の分け方(`f16_ground_check`)。
3. F-16 の空力表の修正 + `tools/aero_extract/{crosscheck_jsbsim,
   jsbsim_tables,review_sheet}.py` + `f16_fcs_check` の閾値(1.3°)。
4. 文書: `AIRCRAFT.md`・`CREDITS.md`・`README.md`・
   `SPECS/aircraft-types.md`・`pending-checks.md`(零戦・F-4EJ の項目)。
   コミットは、1・2・3 の順に分ける(4 は、それぞれに添える)。
user は「まだ確認中」(2026-12-01)。結果(OK・症状)を聞いてから。

**リポジトリの外のデータ**(消さない。`aircraft-sources/README.txt`)
- `~/work/daily-flight-on-space-colony-data/aircraft-sources/`: ダウン
  ロードした元の zip(外観 4・FlightGear の飛行モデル 4)。
- `user://models/{k_f16,f4ej,a6m}/`: 取り込み済みの外観。k_f16 の
  `rig.json` に `airbrake` を足した(元の内容は一時フォルダにあったが、
  消えているかもしれない。配布の `model-k_f16.zip` は、作り直すときに
  この `rig.json` を含む)。
- `user://model_sources/{f4ej,a6m}/`: 取り込み用の元の zip。

**次の作業**
1. 零戦・F-4EJ・F-16 の空力表の確認結果を聞き、分けてコミット → push
   (個人情報の確認)→ 配布の zip を作り直して Release(F-16 の板・F-4EJ・
   零戦の外観(`model-a6m.zip`)が入る。`pack_release_data.py` は、
   `data/aircraft/models/*.json` の外観を、ライセンスが OK なら自動で
   詰める)。README の zip の大きさ・Release の本文(動作確認の文言は
   README と同じ)を更新。
2. 追加の機体の続き: SPAD XIII(段階 3)・UH-1J(段階 4。ヘリは別の力学)。
   外観は user がダウンロード(候補の調査から)。
3. F-16 の空力表: 比べられなかった CY・Cl の δa/δr の表(約 1,500
   セル)の標本照合(必要なら)。
4. 既知の制限(`SPECS/aircraft-types.md`): F-4EJ のスピンワード(09)は
   離陸不可・自動着陸は F-16 のみ・「最終進入から」の出発は F-16 の値・
   零戦は主脚の無い外観(尾輪だけ出し入れ)・プロペラは円盤で回らない。

---

**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## 引き継ぎ(2026-11-30 夜。当時の最新)

**状態**: `flight-in-colony`。**追加の機体の段階 0・1(F-4EJ)を実装し、user の実機確認 OK**
(`SPECS/aircraft-types.md`・`pending-checks.md` の 2026-11-30)。機種の諸元は
`data/aircraft/<id>.json`、空力は式型 `aero_simple.gd`、外観は
`tools/models/import_model.py`(元の zip は `user://model_sources/<id>/`)。✈ メニューの
F16 の右に F-4EJ・零戦・SPAD XIII・UH-1J のトグル(Alt+5〜8)。データ(諸元 + 外観)が
揃わない機種は薄く・キー無効。F-4EJ だけ揃っている。

**次の作業**: 段階 2 = 零戦 A6M。プロペラ推力・反トルク・尾輪式の脚(諸元の `wheels`
で表せる)・式型の空力・外観(user がダウンロード)。SPAD XIII・UH-1J が続く(ヘリは
別の力学)。user の確認待ち: F-4EJ の着陸の AOA の帯(6.5〜10.5°)の見え方。
既知の制限: スピンワード(09)は F-4EJ で離陸不可・自動着陸は F-16 のみ(`aircraft-types.md`)。

---

**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## 引き継ぎ(2026-11-30)(当時の最新)

**11-30**: full の zip に、浜松・倉敷の LOD2 の衝突判定の分割と、倉敷の建物の
非表示の設定を同梱(`user_cfg_entries`)。Release `preview-20261130`
(prerelease)を作った(旧 `preview-20261129` も残してある)。push 前の
個人情報の確認を、CLAUDE.md に記録。下の 11-29 の内容は、そのまま有効。

**済み(2026-11-30。preview-20261130 の本文を README に合わせた。旧 20261129 は直さない=user 決定)**: GitHub の Release(preview)の
本文の「動作確認」の文言が、README.md の動作確認の表・注記とずれている。
README に合わせて Release の本文を直す(`gh release edit preview-20261130
-F <本文>`。旧 `preview-20261129` も同様か user に確認)。直したら、
Release の本文を作る元(本文のひな形)があれば、それも README に揃える。

---

**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## 引き継ぎ(2026-11-29)(当時の最新)

**状態**: `flight-in-colony`。**リポジトリは 2026-11-29 に公開(PUBLIC)にした**
(user の指示)。トピック `godot`・`flight-simulator`・`space-colony`・`f-16`、
Secret scanning と push protection を有効、Issues は有効のまま。
Release `preview-20261129`(prerelease)は匿名で取れる(遊ぶ用 zip 6 種 +
`edit-tools.zip` + `SHA256SUMS`)。ブランチ・タグは push 済み。作業ツリーはきれい。

**11-29 に終わったこと**
- 別 PC の動作確認を README の表に反映(ProBook・ENVY・ZENBOOK 4 GB)。
- 端の山の側の名前を north → south に入れ替え(富士山 = x が負の端)。
  データは `user://endcap/south/`。
- lite に空港だけの平らな陸(`terrain/airport-only/`)。空港の敷地の内側は、
  地形のメッシュを張らない(`terrain_mesh.gd`。深度のちらつき対策)。
- 既定: HUD 色 = 赤、進入パスのリング = ON。full の zip に `home.cfg`。
  展開フォルダは `daily-flight-play-full` / `-lite`。
- 公開前の監査(`SPECS/release.md` の末尾)。問題なし。

**次の作業**: `SPECS/pending-checks.md` の未チェック(コース・コース作成モード・
敵機と対戦。user が後で確認)。公開後の Issues・動作報告への対応。
Release の zip は、コードを変えたら作り直す(`tools/pack_play_bundles.py`)。

---

**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## 引き継ぎ(2026-11-26。当時の最新)

**状態**: `flight-in-colony`。直前のコミットは `d3b2290`(空港 段階 2)。
**空港 段階 3 と着陸の練習の補助を、11-26 にコミット済み(user の GO。push は未)**。
headless のチェックは全部 OK(f16_flight・fcs・scene・ground・ils・
autoland・airport・input_actions・menu・versus・enemy・aircraft_rig・
spawn・travel・terrain・air_race・missile・standalone)。

**11-26 に終わったこと**: user のメモに対応。
- VS をテープ式に(`hud_f16.gd` の `_draw_vs`)。許容降下率の太い線・
  ILS 3° の ◁。metric の目盛り数字を直した。
- **ILS 自動着陸のデモ**(U キー。`scripts/f16_autoland.gd`)。操縦入力・
  脚上げで即解除。完了後は全ブレーキで保持(操縦入力で解除)。
  開始条件: 接地点の手前 1500 m 以上・縦 1°・横 2.5° 以内。
  `autoland_check.gd`(36・18・27・ずれた位置)。
- 地上のエルロン水平保持は、ブレーキ中に発散したので**削除**。
  代わりに**差動ブレーキ**(`f16_gear.gd` の BRAKE_DIFF)。
- critic のレビュー(15 件)のうち 8 件を直した。

**critic の指摘で未対応**(`pending-checks.md` にも書いた):
- 4: 強いブレーキ中の方向不安定(前輪の横力)。短い最終進入だと墜落しうる。
- 9: 差動ブレーキ・前輪操向の入力 `f.yaw` にヨーダンパーの項が混ざる。
- 12: 駐機保持中も約 0.03 m/s でクリープ(静止摩擦が 0)。
- 10・13・14・15: 表示・コメントのずれ、チェックの穴(DONE 後の保持・
  レバーの引き継ぎ・G での解除のテスト)。

**11-27(未コミット)**: **離陸の機首上げを、空力で自然に**(user 報告・仕様: 離陸速度で自然に浮き始め、少し引くと浮く、押すと地上滑走を続ける)。`f16_fcs.gd`(地上モードと空中の制御則の混合・地上の迎角の上限・手放しの基準荷重・スティックの意味の移行)・`f16_flight.gd`(`ground_latch`・`air_time()`)・`f16_autoland.gd`(接地後のステアリング)。検査 `takeoff_probe_check.gd`(合否つき + 診断)。09 の離陸が 約 1080 m → 約 1510 m に延びた(滑走路には収まる)。critic の指摘(09 の回帰・離地後の脚上げ・低速の地上モード)は直した。実機確認待ち(`pending-checks.md`)。**この変更は、前のコミット待ちの作業(27 の自動着陸の中止・36/18 の修正・最終進入・ILS の範囲)と、別のファイル(f16_fcs.gd・f16_flight.gd・f16_autoland.gd の一部)で、重なる所は f16_autoland.gd だけ**。

**11-26 夜(未コミット。user の決定: 27 の自動着陸は中止)**: 27 の自動着陸は中止(U は 27 で断る。ILS・リング・ILS の範囲 6 / 9 km は手動のために残す)。36 / 18 の自動着陸の接地後の修正(ブレーキを段階的に・機首の角度のフィードバック。行列試験 `autoland_matrix_check.gd` が全部成功)。出発に「最終進入 36 / 18 / 27」。自動着陸の記録 `user://autoland_log.txt`。**次**: critic のレビュー → user の確認 → コミット。実機確認は `pending-checks.md`。詳細は `SPECS/airport.md`。

**11-26 夕(user 確認 OK: リングで手動着陸できた)**: user 指示「手動着陸がうまくいかない。条件を緩和」。墜落の理由の HUD 表示・`TD` 沈下率・メニュー「着陸の練習」(進入パスのリング `approach_rings.gd`・尻もち緩和・沈下上限 6 m/s。既定 off)を追加(`SPECS/airport.md` 末尾付近・`pending-checks.md` 段階 3)。headless のチェックは全部 OK(`hud_check.gd` は headless で `get_width` のエラー=従来どおり)。**描画の確認(リング)は未実施**(起動中の Godot があったため。`ils_render_check.gd` にリングを足すのは未)。critic のレビューは済み(7 件のうち 5 件を直した。27 のリングの遠い側は user 決定でそのまま)。地上走行の範囲(芝・空港外の地形も走れる。河は対象外)を仕様として記録した。

**次の作業**:
1. (済み 2026-11-26)コミット。critic の未対応の指摘 4・9・12(強いブレーキ中の方向不安定・差動ブレーキ入力のヨーダンパー混入・駐機のクリープ)は、既知の限界のまま。
2. 実機確認(`pending-checks.md` の段階 3)。特に自動着陸 U の 36・18・27。
3. 段階 4(対戦の弾薬・ミサイルの補給)は未着手。

---

**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## 2026-11-25 の引き継ぎ(当時の最新)

**状態**: `flight-in-colony`。`d5b7df4` まで(エンドの山の
確認済みの印)。このセッションでは、文書だけを変更(未コミット)。

**11-25 に終わったこと**:
- **エンドの山**(北 = 富士山。`6694769`)。陸との接合・衝突・
  山の範囲の建物の自動非表示・メニューの ON/OFF まで実装済み。
  user の実機確認 OK。`SPECS/end-mountain.md`。
- **河の橋の撤去の実機確認**も済み(`pending-checks.md`)。
- **決定**: 陸を差し替えても、山との接合は**読み込み時に都度
  計算**(固定で切る案・事前計算の案は見送り。
  `end-mountain.md`「陸の差し替えと接合」)。
- `Claude-Session:` の行は残す(11-25 決定。下の 11-23 の節)。

- **空港 段階 1**(`SPECS/airport.md`。コミット済み): 1 つの空港に、軸方向(3000 m)と円周方向(2500 m)の滑走路 2 本が
  十字に交差。敷地も十字。誘導路・エプロン・格納庫 4 棟・管制塔・芝。固定のレイアウト(`scripts/airport.gd`)。置き場所は
  `python3 tools/city.py <都市> airport`(地図ツール)。okutama2 は x = 9770 に置き済み(plans とライブラリ)。番号は HUD の
  方位に合わせた(+x 向き = 36)。critic のレビューを 2 回受け、指摘は直した(進入路の障害物だけ、段階 3 へ)。
  実機確認待ち(`pending-checks.md`)。段階 2 以降(脚・フラップ・地上の物理・離着陸の制御則・ILS 風の HUD・補給)は未着手。

- **空港 段階 1**: user 実機確認 OK(コミット `597cf10`)。**空港は浜松(セクタ 4、x = 300 m)に置いた**(`plans/hamamatsu_airport.json`)。奥多摩は進入が困難で「置かない」にした(user 決定 2026-11-25)。進入路の障害物の判定は段階 3 の課題(`airport.md`「置き場所の決定」)。
- **空港 段階 3**(**未コミット**): 地上の物理(`f16_gear.gd`。車輪 3 点・ブレーキ B・墜落の条件)・制御則の地上モードと着陸形態の表・✈ メニューの「出発」・ILS 風の HUD(`airport.gd` の `ils_*`・`f16_scene.gd` の `_update_ils`・`hud_f16.gd`。I キーで手動)・AOA・VS・地図ツールの進入路の警告。VS のテープ・ILS 自動着陸のデモ(U キー。`f16_autoland.gd`)・誘導路網の見直し・差動ブレーキを足した(2026-11-26。user のメモ)。critic のレビューで、離地・接地の舵の跳び・ハードランディングの抜け道・墜落の判定(脚を出したときだけ硬い点)などを直した。実機確認待ち(`pending-checks.md` の段階 3)。段階 4(対戦の補給)は未着手。
- **空港 段階 2**(user 確認 OK。コミット `d3b2290`): G = 脚、L = フラップ(ALT FLAPS)。脚の抗力 ΔCD 0.02、後縁フラップ(最大 20°)の ΔCL・ΔCD・ΔCm は近似(`AIRCRAFT.md`)。外観は表示の切り替え(rig.json の `gear`。user の k_f16 の rig.json を更新、元は `.bak-20261125`)。HUD に `GEAR`・`FLAP`。実機確認待ち(`pending-checks.md`)。

**次の作業**:
- 空港の段階 3(地上の物理(車輪 3 点のばね・ダンパー)・離着陸の制御則・墜落の条件・滑走路からの出現・ブレーキ)。段階 2 の実機確認が先。
- 重さの計測(Intel HD 630。`f16_perf.gd` に三人称と山を足す)。
  低性能 PC で、陸の読み込み(接合)が重くないかも見る。
- 河(窓のセクタ)の短縮: 詳細を検討してから(user 決定)。
- コース作成モードの既知の問題(`pending-checks.md` の
  2026-11-18)。
- 山の ON/OFF で、バルーン等の配置は更新しない
  (`end-mountain.md` の未実装)。
- user 決定待ち: リポジトリの公開、PLATEAU 由来データの配布。

---

**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## 2026-11-23 の引き継ぎ(当時の最新)

**状態**: `flight-in-colony`。`7a9d6ea`(okutama2 の追加)まで
**push 済み**(origin と同期)。この引き継ぎの更新だけが未コミット。

**11-23 に終わったこと**:
- **okutama2**(奥多摩を valley 型で作り直し)。`city.py init
  okutama2 奥多摩 --pick 1` → 計画は okutama と同じ位置(向き
  69.5°、中心 35.8137, 139.1402 = 元の帯を 11010 m ずらした位
  置。`okutama_initial_plan.json` と同じ)→ `all`。check OK 17、
  建物 361 棟(旧 okutama は 357 棟)、LOD2 なし。
  **valley の通し実行は、これで済んだ**。
- 割り当て: セクタ 0 = kurashiki2、**2 = okutama2**、**4 =
  hamamatsu**(hamamatsu2 は枠から外れ、ライブラリに残る)。
  ユーザーが実機で OK(`pending-checks.md`)。
- `7a9d6ea` は、コミットメッセージの `Claude-Session:` の行を、
  **除かずに push した**。ユーザー決定(11-23): **そのまま残す**
  (書き換えない)。
  **方針の変更(2026-11-25 ユーザー決定)**: 以後も、この行は
  **除かず、残す**(公開リポジトリでも。Claude Code が履歴を
  検索しやすくするため。セッションは共有していないので、URL
  から会話は辿れない)。11-22 までの「push 前に除く」は、やめた。

**次の作業**:
- 11-22 の「次の作業」のうち、`valley` の通し実行は済み。残り
  (河の橋の撤去の実機確認、重さの計測、コース作成モードの既知の
  問題、公開・配布の決定待ち)は有効。
- okutama2 に LOD2 が欲しければ `city.py okutama2 lod2-map`。

---

**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## 2026-11-22 の引き継ぎ(当時の最新)

**状態**: `flight-in-colony`。`1f0b922`(河の橋の撤去)まで、
**push 済み**(origin と同期。作業ツリーはクリーン)。11-20 以降
の 3 日分のコミットは、すべて入っている。

**11-21〜11-22 に終わったこと**(コミットの件名は `git log`):
- 11-20 の自機の外観(追尾視点 V・HUD Y)、メニューの 3 分割
  (F1〜F3)、操作一覧 `SPECS/input.md`、P を「その場に静止」へ、
  F-16 追尾のホイール・マウス見回し、スクリーンショット(F12)、
  LOD2 の衝突判定の分割・フットプリント方式(U / I)。ユーザーの
  実機確認は済み(`pending-checks.md`)。
- **渓谷の型 `params.valley`**(`752697a`): 奥多摩と同じ処理
  (地形は平面、湖の水面だけ円筒)を `city.py` に統合。
  `SPECS/city-pipeline.md` の「渓谷の型」。奥多摩の地域格子で、
  現行データと一致を確認。**実データを `city.py` で通した実行は
  未**(次の渓谷でやる)。
- **hamamatsu2**(浜松市天竜区。PLATEAU の範囲外 → `--gsi` の標高
  タイル + 2021 年の写真、建物なし、円筒)を作り、セクタ 4 に割り当
  て。ユーザーが実機で OK。AI なしの手動手順の実例にもなった
  (init → plan → doctor → all → assign)。
- **河(採光窓セクタ)は歩ける・走れる**(`03ec793`): 岸へ押し戻す
  `constrain_to_land` を廃止。**河の橋は全部撤去**(`1f0b922`)。
  今後の橋は、陸の地形にあったものを、ユーザーの指示で架ける
  (`_add_arc_strip` の `solid` を使える)。河の側から橋へ上がれない・
  崖の縁へ戻れない所は、ビークルの飛行で越える(許容)。
- push 前に、`Claude-Session:` の行をコミットメッセージから除いた
  (11-13 の方針と同じ)。

**次の作業**:
- 実機確認の残り(`pending-checks.md`): 河の橋の撤去(河 3 か所に
  橋が無く、道・建物・歩行に異常が無いか)、`valley` の通し実行。
- 次の渓谷の都市で `"params": {"valley": true}` を試す(PLATEAU の
  水部モデルがある都市)。
- 11-20 の「次の作業」(重さの計測、コース作成モードの既知の問題)
  は、そのまま有効。
- ユーザー決定待ち: リポジトリの公開(`release.md`)、PLATEAU 由来
  データの配布の実装(GitHub Releases。`INQUIRY-LICENSE.md` §6.3)。

---

**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## 2026-11-20 の引き継ぎ(当時の最新)

**状態**: `flight-in-colony`。`cc22d27`(コース作成モード)のあと、**未コミット**の作業あり(push はしない)。

**この日に終わったこと**:
- コース作成モードをコミット(`cc22d27`)。critic の指摘のうち、削除の確認の紐づけ・取り消しの照合・文言を直した。**未対応の指摘は `pending-checks.md` の 2026-11-18 の「既知の問題」**(`do_course` の上書き、`pull_course` の退避、`.bak` など)。
- F-2 の追加は**保留**(メモリ `project_f2-on-hold.md`。外観モデルの候補調査つき)。
- 自機の外観用の F-16 モデルを調査(`AIRCRAFT.md`「自機の外観用: 高ポリ 2 つと FlightGear 版の実物調査」。k.botond431 の出所は、流用の証拠なし・確証なし)。
- **自機の外観を実装**(未コミット): V で追尾視点、Y で HUD、☰「自機の外観」、舵面が動く(`rig.json`)。モデルは**リポジトリに入れない**(ユーザー指示)。詳細は `SPECS/aircraft-visual.md`。検査は `aircraft_rig_check.gd`(モデル不要)・`aircraft_rig_render_check.gd`。実機確認は `pending-checks.md` の 2026-11-20。

**次の作業**:
- 実機確認の結果(外観の向き・舵面の符号・脚庫の扉・重さ)に応じて、`rig.json`(利用者のデータ)やコードを直す。
- 重さの計測(Intel HD 630。`f16_perf.gd` に三人称を足す)。敵機への適用は、計測してから。
- コース作成モードの実機確認と、その既知の問題(上)。ほかは 11-18 以前の「次の作業」のとおり。

---

**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## 2026-11-18 の引き継ぎ(当時の最新)

**状態**: `flight-in-colony`。`3b9da1e`(確認済みの印)のあと、**未コミット**の作業あり(push はしない)。

**この日に終わったこと**:
- ユーザーが 11-17 の 2 節ほか 29 項目を実機確認(`pending-checks.md` に日付つき)。
- **PLATEAU の無い場所の陸**(標高タイル + 航空写真、建物なし)を実装。`init <名前> <地名> --gsi`。`tools/gsi/dem_fetch.py`・`dem_to_region.py` が `region/` を作り、下流は変更なし。詳細は `city-pipeline.md` の「PLATEAU の無い場所」。笠岡で通し実行(`all`・`check` OK)。ゲームでの確認は未(`pending-checks.md` の 2026-11-18)。

- **コース作成モード**(☰「コースを作る」。屋外で地面を狙って、リング・バルーンを置く。高さ・向きの既定 = ビークルの高度・向き)を実装。`course_maker.gd`、`terrain-godot.md` の「コース作成モード」。
  ライブラリと枠の `course.json` へ書き、F-16 は乗るたびに読み直すので、再起動なしで反映。`city.py <都市> course --pull` で plans(git)へ書き戻す。実機確認は `pending-checks.md` の 2026-11-18。

**次の作業**:
- 上の実機確認(コース作成モード・笠岡)。笠岡の仮の計画は、ユーザーの計画に置き換わった。高度 0 の既定を `auto:5` にした(低い丘が消える問題。`city-pipeline.md`)。
- (後回し)標高タイルの帯に PLATEAU の建物を載せる。PLATEAU の地形が一部だけある場所の扱い(帯ごとに一方だけ)。
- 11-17 の「次の作業」(配布の実装、既存都市の再生成の確認など)は、そのまま有効。

---

**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## 2026-11-17 の引き継ぎ(当時の最新)

**状態**: `flight-in-colony`。前回(11-15)のコミット
(`d2ca15a`)のあと、**未コミット**の作業あり(push はしない)。
作業ツリーに、下の変更と、kurashiki2 の設定・計画ファイル
(`tools/plateau/cities/kurashiki2.json` など)がある。

**この日に終わったこと**:
- kurashiki2 の手作業の結果の問題(`city-pipeline-sample-
  kurashiki2.md`)に対応。起動時の警告の原因は、(1) LOD2 の画像
  が `.png`・`.jpeg` の名前のまま JPEG で書かれていた
  (`lod2_to_strip.py` を修正、既存データも改名)、(2) `home.cfg`
  が無い `kurashiki` を指していた(`pick_home.py` で kurashiki2
  の 1916 番に書き直した)。窓の向き・高さは、ユーザーが実機で OK。
- `city.py init`・`add` が、CREDITS.md に出典の行を自動で足す。
- **ゲーム内のホームの選択モード**(☰ メニューの「ホームを選ぶ」。
  キーの割り当ては無い)を実装。`terrain-godot.md` の「ホームの
  選択モード」。検査は `home_select_check.gd`・
  `home_select_render_check.gd`。実機確認は `pending-checks.md` の
  2026-11-17。

- **建物の表示・非表示の選択モード**(☰ メニュー。LOD1 の豆腐・
  LOD2 を消す。衝突も無し。`terrain-godot.md` の同名の節、
  `user-data.md` の `hidden_buildings.cfg`)。検査は
  `hide_building_check.gd`・`hide_building_render_check.gd`。
- ホーム選択の取消は、選ぶ直前の屋外へ戻る。窓の開口に見えない
  当たり判定の板を足した(窓から外へ出られた)。

- **PLATEAU への問い合わせ B に回答が来た**(2026-11-16 受信。
  承認等の手続は不要・出典のみ)。`INQUIRY-LICENSE.md` §6.1 に、
  出所(ヘッダの抜粋)と本文(宛名・宛先は伏せ字)を記録した。
  メールのソース(base64 の本文)は、宛名を含むので保存していない。

- 質問 3 の「原典資料リスト(CSV)」を、8 データセットの配布 ZIP で
  確認し、`INQUIRY-LICENSE.md` §6.2 に記録した(倉敷・早島の地形は
  基盤地図情報、奥多摩の建物の高さに国土地理院長承認の成果、浜松・
  湖西は静岡県の点群データ)。
- ユーザー決定: PLATEAU 由来の加工データは、サイズが大きいので、
  別管理を続ける(§6.3)。配布は、初期の組み合わせを同梱し、他都市
  はオプションで追加ダウンロード(想定)。

- リポジトリの公開は**見送り**(ユーザー決定。もっと作り込んで
  から)。検討の記録は `SPECS/release.md`(案 1〜4 の比較、推奨=
  そのまま公開、公開前の手順)。ユーザー名・ホスト名・一時フォル
  ダのパスの軽微な残りは、作業ツリーから直した。

**次の作業**:
- 決定済み(2026-11-17): 配布は GitHub Releases の都市別 zip +
  manifest(実装はまだ。履歴にデータを入れない)。倉敷市・早島町の
  地形の出典に基盤地図情報(国土地理院)を併記(`CREDITS.md` に足した)。
- 静岡県の点群データ(VIRTUAL SHIZUOKA)の利用条件は確認済み
  (`INQUIRY-LICENSE.md` §6.2.1。CC BY 4.0/ODbL のデュアル。CC BY
  4.0 を選び、`CREDITS.md` に出典を併記。湖西市のデータセットの特定は
  しない=県には聞かない)。`SPEC.md`・`SPECS/` の集計値と plans は、
  残す(ユーザー OK)。
- ユーザーの実機確認(上。`pending-checks.md` の 2026-11-17 の 2 節)。結果に応じて直す。
- 既存の都市(倉敷・奥多摩・豊橋)は、`city.py <都市> terrain` が
  「古い」と表示する(点群の読み取り版が変わったため)。再生成する
  かは、ユーザーに確認する(11-15 から持ち越し)。
- ホーム選択のジョイスティック対応は、見送り(キー・マウスが形に
  なってから)。

---

**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## 2026-11-15 の引き継ぎ(当時の最新)

**状態**: `flight-in-colony` にコミット済み(push は、ユーザー
の指示があるまでしない)。作業ツリーは、コミット後に clean。

**この日に終わったこと**(詳細は `city-pipeline.md`):
- `city.py init` は、セクタを決めない(未割り当て)。`list`・
  `slots`・`assign 0=kurashiki 2=okutama 4=hamamatsu`・
  `unassign` を追加(割り当ては軽い処理。先に全部を検査)。
- LOD2 の地図のボタン・`lod2-scan`・`add` の複数指定・`remove`、
  浜松の標高点(点群)の地形に対応。
- 浜松: 地形・建物・写真・LOD2(77 棟)を作り、セクタ 4 に割り
  当てて、ユーザーがゲームで確認した(抜けなし)。
- LOD2 の変換のバグを修正: 面の要素に複数のポリゴンがあると、
  2 つ目以降が穴として消えていた(`lod2_to_strip.py`)。

**次の作業**:
- 既存の都市(倉敷・奥多摩・豊橋)は、点群の読み取り版
  (READER_VERSION)が変わったため、`city.py <都市> terrain` が
  「古い」と表示する。再生成するかは、ユーザーに確認する。
- 浜松の割り当て(セクタ 4)と見た目の確認は済み。他のセクタ
  (0・2)に浜松以外を置く場合は、`assign` を使う。

---

**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## 2026-11-14 の引き継ぎ(当時の最新)

**状態**: 作業ツリーに未コミットあり(下の「この日に終わったこ
と」の分)。push 済みの最新は、前の節の記録のとおり。

**この日に終わったこと**:
- **ユーザー決定: 航空写真を 2 m に(倉敷・奥多摩・豊橋の 3 地形に適用済み)。さらに細かい写真は、今回は採用しない。** 詳細と計測は、下の項目と `terrain-godot.md` の D5。
- ユーザーの問い「地形の切り出しツールで見た高精度の航空写真を、
  ゲーム内でも使えるか。負荷は」を検討し、倉敷で計測した。結果は
  `terrain-godot.md` の D5「解像度を上げた計測(2026-11-14)」。
- 要点: ツールの地図は約 0.5 m/画素(ズーム 18〜19、実行時に表
  示)、ゲームは 6 m/画素。**取得済みのズーム 16 のタイルから
  `--cell 2` で焼き直すだけで 2 m にできる**(追加ダウンロードな
  し)。フレーム時間は変わらず(31.3 → 31.6 ms)、読み込み +0.7
  秒、テクスチャのメモリ +121 MB/セクタ。低空で道路・家並みが見
  分けられるようになる。
- **別 PC の動作確認用キット**: `tools/package_test_kit.sh <名前>`(整備済み。使い方は `snapshot.md`)。作ったキット: `~/work/daily-flight-on-space-colony-releases/2m-photo-kit/`(2 m の写真 3 地形。約 200 MB)。
- 新規 `tools/checks/terrain_photo_perf.gd`(6 m と 2 m の比較。
  比較用フォルダ `user://terrain_photo_6m`・
  `user://terrain_photo_2m` を作ってから実行。終わったら消す)。
- **実データを変えた**: `user://terrain/` の 3 地形の `photo.webp` と
  `meta.json` の `sources.gsi_photo`。`provenance.sqlite` に、焼き 3 件を追加
  (未コミット)。元の 6 m 版は、データ置き場の元の帯に残してある。

**2026-11-14 追記(奥多摩の地形のずらし。実機確認は一旦 OK。コミット・push 済み)**: 青梅市へ
の延長は、ユーザーが中止した(飯能市は PLATEAU が無く入れない)。
奥多摩の地形を軸の始め側へ 11.01 km ずらし、東(x +4〜+15 km)を空
けた(`tools/plateau/strip_shift.py`。`user://terrain/okutama` に
配置済み。退避は
`~/work/daily-flight-on-space-colony-data/backup/okutama_before_shift_20261114/`)。
**空いた所に、独立した人工の地形を作る(ユーザー。後で)**。詳細は
`terrain-design.md`・`pending-checks.md` の 2026-11-14。そのほか:
`cut_planner.py` が旧い単一の帯の枠と `--plan` の初期の枠に対応、
`public_meta.py` に青梅市、`INQUIRY-LICENSE.md` に青梅市の行、
`terrain_check.gd` を `axial_shift_m` に対応、
`terrain_render_check.gd` に環境変数 `TERRAIN_FRAMES`(読み込み中
の画面を撮らないよう、待つフレーム数)。

**2026-11-14 追記(雲は取りやめ)**: 雲の試作(平らな層 2 枚)は、
ユーザーが実機で見て違和感が大きいので**却下**。コードは、未コミッ
トのうちに戻した。空気遠近法も、当面いままでどおり。理由と、再提
案するときの注意は `scenery.md` の「雲は取りやめ」。

**2026-11-14 追記(都市の追加の仕組み。未コミット)**: どの都市でも
切り出せるように、`tools/city.py`(設定 + コマンド)・
`tools/city_slots.py`(都市の選択)・`map_server.py`(地図の保存を plans/
へ直接)を作った。詳細は `city-pipeline.md`。**実データを移行した**:
`user://terrain/` の 3 都市は、ライブラリ(`user://terrain_library/`)の
リンクになった(元は `<データ置き場>/backup/terrain_legacy_*_20261114/`)。
豊橋を設定だけで作り直して、既存のデータと**完全一致**を確認(AI なしで
回せる実証)。critic の指摘(別 PC 用キットのリンク・install 後の枠・
map_server の CSRF ほか 19 件)は、直した。
**2026-11-14 追記(続き)**: 全国の PLATEAU の索引(`catalog.py`・`city.py catalog build`。307 市区町村。ZIP の目次だけ。約 3 分)と、隣接都市の絞り込み(`suggest`)・追加(`add`)を作った。
`init` → `plan` → `suggest` → `add` で、任意の都市を中心に、隣の市まで足せる。笠岡市は PLATEAU が無い(0 件)。
**2026-11-14 追記(LOD2 の複数の市・サブフォルダ)**: `lod2_to_strip.py` が複数の市の ZIP に対応(`--zip <市>=<URL>`)。画像は市ごとのサブフォルダ
`lod2/<市>/tex0001.jpg`、`lod2.json` は統合の 1 つ(建物ごとに `source`)。ゲーム側 `terrain_lod2.gd` は、相対パス(`safe_rel`)を読む(平らな名前も可。既存データはそのまま)。
豊橋で回帰確認(差 0・画像一致)。`city.py` の段階の状態は、出力のファイルが無ければ「未」(置き場の鍵が変わったとき)。詳細は `city-pipeline.md` の「LOD2(複数の市)」。
**浜松は、あなたの範囲の決定の待ち**: `! python3 tools/city.py hamamatsu plan`
(ブラウザで帯を決めて保存 → Ctrl-C)。そのあと私が terrain 以降を回す。
`doctor` で分かったこと: 建物は `lod0FootPrint`(対応した)、地形は 8 桁
メッシュ、LOD2 はテクスチャなし(形状は約 1 %)。

**次の作業**:
00. 浜松の切り出し範囲の決定(上)。決まったら、terrain・strip・bldg・photo を回し、建物の足切りの値を相談 → LOD2 の選定 → install → city_slots.py use hamamatsu → ゲームで確認。
0. 空いた東側(x +4〜+15 km)の人工地形(ユーザー。後で)。奥多摩のずらしの実機確認は、一旦 OK(2026-11-14)。
1. 2 m の 3 地形の実機確認(奥多摩・豊橋。`pending-checks.md` の
   2026-11-14)。許容できなければ 6 m に戻せる(データ置き場の元の
   帯の `photo.webp`。手順は `terrain-godot.md` の D5)。
2. (今回は採用しない)さらに細かく(1 m = ズーム 17、0.5 m = ズーム 18)したいなら、1
   枚に収まらない(上限 16384 画素)ので、メッシュの分割とストリー
   ミングが要る。大きな実装なので、計測と、2 m の採否が先。
3. メモリ: 3 地形を同時に読むと、テクスチャが 1630 MB(2 m)。写真以外が大きい(LOD2 の画像など。内訳は未調査)。Android を見据えるなら、VRAM 圧縮
   (`PortableCompressedTexture2D` など)。
4. 前の節の「次の作業の候補」も有効(ミサイルの続き、地形 3 区間
   の残り、公開の準備)。

---

**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## 2026-11-13 終了時点の引き継ぎ(当時の最新)

**状態**: この引き継ぎのコミットの 1 つ前は `e4d5881`(以降は
`git log`)。作業ツリーはきれい。GitHub の**非公開**リポジトリ
`kuma35/daily-flight-on-space-colony`(デフォルトブランチ
`flight-in-colony`)へ push 済み。`master` は push していない。リ
モートは `origin` だけ(`life` は外した)。

**この日に終わったこと**(ユーザーの実機確認 OK):
- 公開時の出典表記: `CREDITS.md`・ゲーム内のクレジット画面(☰ メ
  ニュー)・地形データの `meta.json` の `sources`・
  `credits_check.gd`。詳細は `terrain-license.md` の「実装メモ
  (2026-11-12)」。
- 敵機の外観を、出所の疑いがある Sketchfab の F-16 から、**自作
  の粗いジェット機**に差し替えた(`AIRCRAFT.md` の「使用モデルの
  出典」の決定)。自機の外観は、必要になったときに再考する。
- 本作は **MIT**(`LICENSE`・`README.md`)。PLATEAU 問い合わせ B
  は、回答なしで push する(`INQUIRY-LICENSE.md` §6.5)。建物
  ID(UUID)は残す。湖西市・豊川市の利用条件も確認済み。
- push の前に、`git filter-repo` で、作者メールを
  noreply(`2225531+kuma35@users.noreply.github.com`)に、履歴内の
  ホームの絶対パスを `~` に、`Claude-Session:` の行を削除し
  た。**コミットのハッシュは全部変わった** (文書内のハッシュは置
  換済み。元プロジェクトの分岐点 `8602e48` は `49d7580`)。ローカ
  ルの `user.email` は noreply。書き換え前の全体は
  `~/work/daily-flight-on-space-colony-backup-pre-rewrite/`(元の
  gmail が残る。**公開後に消す**)。

**次の作業の候補**(優先順はユーザーが決める):
1. **ユーザーの実機確認**: `pending-checks.md` の、ミサイル・レ
   ーダー(2026-11-12。9 項目)ほか、`[ ]` のもの。結果を聞いて、
   数値を調整する。
2. **ミサイルの続き**: 敵機のミサイル、自機のフレア(仕組みはある
   が、呼ぶ側とキーが無い)、開発用 `F10` の見直し、捕捉の音、対
   戦モードの HUD の続き。負荷の計測(`f16_perf.gd`)。
3. **地形(3 区間の切り出し)の残り**: `lod2_map.py` の区間対応、
   ゲームでの表示確認、写真の焼き直し、計画 JSON からの取得・切
   り出しの汎用化(下の 2026-11-11 の節)。
4. **公開(public)への準備**。条件: **配布できるバイナリ(エクスポ
   ートしたもの)ができてから、ユーザーが希望する**(それまで非公
   開のまま)。公開の前に行う作業:
   - 作業の中断・再開のためのメモ(`SPECS/handoff.md`・
     `SPECS/pending-checks.md`)は公開しない。(1) リポジトリから
     外し、(2) `git filter-repo --invert-paths` で履歴からも消
     し、(3) 他の文書のリンク(`SPEC.md`・`CLAUDE.md` など)を直
     し、(4) ローカルには残して `.gitignore` に入れる。ハッシュ
     がまた変わるので、文書内のハッシュを置換し、**先にバックア
     ップを取る**(今回と同じ手順)。
   - `INQUIRY-LICENSE.md` と `CLAUDE.md` は、ユーザーが「公開不
     要」と言っていないのでそのまま(公開前に、もう一度確認す
     る)。端末の機種・ジョイスティックの名前は残す(リファレンス
     のハード)。
   - エクスポートの設定に、`CREDITS.md` を「非リソースのファイ
     ル」のフィルタへ足す(`terrain-license.md`)。
   - 配布するデータには `meta_dev.json` を入れない。
   - 公開後に、書き換え前のバックアップを消す。
5. 以前からの候補: 多摩川に沿ったエアレースのコース。ライセンス
   回答(PLATEAU B)が来たときの対応(`INQUIRY-LICENSE.md` §6 に追
   記)。

**教訓**:
- 画面を出すチェック(`DISPLAY=:0 godot4 ...`)の前に、起動中の
  Godot がないか `pgrep` で確かめる。
- critic の指摘は、実測で裏づけてから直す(誤りの指摘が混ざること
  がある)。
- 検査は「どう実装しても通る」形にしない(差し替えの検査は、その
  場で作った `.glb` を読む形にした)。

---

**(これより後ろは過去の引き継ぎ。特に必要なときだけ読む)**

## 2026-11-12〜13 実施済みの指示と経過(公開時の出典表記・公開準備・敵機モデル差し替え。**済み**。上の「最新の引き継ぎ」に要点を移した)

**進捗(2026-11-12 追記。下位モデルが実施。2026-11-13 に実機確認 OK・コミット)**: 下の 2 の 1〜5
を実施した。詳細は `terrain-license.md` の「実装メモ(2026-11-12)」。
`user://terrain/` の 3 地形は移行ツールで直した(控えあり)。
検査: `credits_check`・`terrain_*`・`menu` ほか OK。**残り**: ユーザーの
実機確認(`pending-checks.md` の「クレジット画面と出典の表記」)、
コミット、(ユーザー判断)F-16 モデルの出所・本作のライセンス(g)・README.md。
**2026-11-13 追記(公開準備。ユーザー決定)**: 本作のライセンスは MIT
(`LICENSE`・`README.md`・`CREDITS.md` を作成)。B は回答なしで push する。
**push 先は GitHub の非公開リポジトリ**(公開への切り替えは、精査のあと、
ユーザーの指示で)。建物 ID(UUID)は残す。作者メール(gmail)は、push の前に
GitHub の noreply へ履歴ごと書き換える(`git filter-repo`。ハッシュが全部変わる
ので、文書内の短いハッシュ(`49d7580` ほか)を置き換える)。
手順: 精査(結果をユーザーに提示)→ OK → バックアップ → 書き換え → push。
**2026-11-13 追記(push 済み)**: GitHub の**非公開**リポジトリ
`kuma35/daily-flight-on-space-colony` へ `flight-in-colony` を push した
(デフォルトブランチ。`master` は push していない)。push の前に、
`git filter-repo` で、作者メールを noreply
(`2225531+kuma35@users.noreply.github.com`)に、履歴内のホームの絶対パスを `~` に、
`Claude-Session:` の行を削除した。**コミットのハッシュは全部変わった**
(文書内のハッシュは置換済み。元プロジェクトの分岐点 `8602e48` は `49d7580`)。
`life` リモートは外した(元プロジェクトのフォルダには触っていない)。
書き換え前の全体は `~/work/daily-flight-on-space-colony-backup-pre-rewrite/`
(`all.bundle` と `dot-git`。公開するまで残す)。ローカルの `user.email` は
noreply にした。
**公開(public)へ切り替えるとき**: 端末の機種(`FOR-ANDROID.md`)・手元のファイル名・
内部の経緯の文書(`INQUIRY-LICENSE.md`・`handoff.md`・`pending-checks.md`)を
見せてよいか判断する。同梱データには `meta_dev.json` を入れない。CREDITS.md の
湖西市・豊川市の利用条件は確認した(2026-11-13。`INQUIRY-LICENSE.md` §2 の表。3 市と同じ文言)。
`tools/checks/aircraft_check.gd`(履歴に無い `assets/` のモデルを指す、元プロジェクトの名残)は、2026-11-13 に削除した。
**公開(public)への切り替えの条件と、事前の作業(2026-11-13 ユーザー決定)**:
- **時期**: 配布できるバイナリ(エクスポートしたもの)ができるようになってから、ユーザーが希望する。
  それまで非公開のまま。
- 端末の機種・ジョイスティックの名前は、**残す**(リファレンスのハードとして)。
- **公開しないもの**: 作業の中断・再開のためのメモ(`SPECS/handoff.md`・
  `SPECS/pending-checks.md`)。公開の前に、
  (1) リポジトリから外し、(2) `git filter-repo --invert-paths` で履歴からも消し、
  (3) 他の文書のリンク(`SPEC.md`・`CLAUDE.md` など)を直し、(4) ローカルには残して
  `.gitignore` に入れる。ハッシュが変わるので、文書内のハッシュを置換する
  (今回の手順を参照: 公開前の書き換えの前に、バックアップを取る)。
  `INQUIRY-LICENSE.md` と `CLAUDE.md` は、ユーザーが「公開不要」と言っていない
  ので、そのまま(公開前に、もう一度確認する)。
- 公開後に、書き換え前のバックアップ(`~/work/daily-flight-on-space-colony-backup-pre-rewrite/`。
  元の gmail が残る)を**消す**(ユーザー決定)。
- 配布するデータには `meta_dev.json` を入れない。
以下は、元の指示(そのまま残す)。

**2026-11-13 追記(実機確認 OK・コミット済み)**: 敵機の外観を、Sketchfab の F-16 モデル
(出所を確認できず)から、自作の粗いジェット機に差し替えた(ユーザー決定)。
詳細は `AIRCRAFT.md` の「使用モデルの出典」の「決定(2026-11-13)」。
下の方にある「外観は Carlos.Maciel のモデル」という記述は、当時のもの。
実機確認は `pending-checks.md` の「敵機の外観を自作のモデルに差し替え」。
グローバルの `~/.claude/CLAUDE.md` に「プランモードの提案」を足した
(計画・検討・調査の依頼では、Shift+Tab を 1 行で提案する)。

**作業: 公開時の出典表記の実装**。下位モデル(opusplan)が実施する
前提で、仕様書を用意してある。コミット `36d3b44` 以降、作業ツ
リーはクリーン。

1. `SPECS/terrain-license.md` の「公開に必要なこと(2026-11-12 全面
   改訂。実施の仕様書)」を全部読む。文面の正本は同節の 1、場所は
   2 の表、検査は 3、順序と条件は 4。
2. 4 の「1. いつでもできる」だけを、次の順で実施する。
   1. 各地形の `meta.json` に `sources` を書く(2(d))。同時に、同梱
      物から位置座標と出所の手がかりを除く: `center_lat_lon`・
      `source_grid` は開発用の別ファイルへ、LOD2 テクスチャ名の
      3 次メッシュ番号は連番へ。対象ツール: `strip_cut.py`・
      `strip_pieces.py`・`strip_segments.py`・`bldg_to_strip.py`・
      `lod2_to_strip.py`・`photo_bake.py`。ゲーム側の読み込みが
      壊れないことを `tools/checks/` で確認。
   2. `CREDITS.md`(リポジトリの根。2(b))。冒頭に 1 行の短い版。
   3. ゲーム内のクレジット画面(2(a))。`res://CREDITS.md` を表示し、
      別ページで `Engine.get_license_text()`。メニューにボタン。
      **キーの直書き禁止**(`scripts/input_actions.gd` の表だけ)。
      エクスポートの非リソースのフィルタに `CREDITS.md` を足す
      手順を文書に残す(`export_presets.cfg` は gitignore)。
   4. `tools/checks/credits_check.gd`(3 の必須語と、`user://terrain/
      */meta.json` の都市名が `CREDITS.md` にあること)。GRUS 判定は
      `tools/gsi/` に python で。
   5. `data/f16_aero/README.md` の NTRS 利用条件を確認して記録
      (Web で当該ページを読む)。
3. **しないこと**: push、外部リモートの追加、公開ページの作成、
   問い合わせ A・B の再送の提案、案 Y(利用者が各自取得)の再提案、
   本作のコードライセンスの決定(ユーザー判断。`LICENSE` は作らず
   に聞く)。
4. 3 ファイル以上を変えたら、終わる前に critic でレビュー(CLAUDE.md
   のルール)。実機確認が要る項目は `pending-checks.md` に追記。

## 2026-11-12 追記: 地理データのライセンス再調査(Fable で精査)

ユーザーの依頼で、国土地理院・PLATEAU の一次資料(測量法の条
文、承認取扱要領、公共測量の技術的助言、二次利用ガイドライン
令和 7 年版、パンフレット、タイル一覧、PDL1.0、倉敷市の承認ペー
ジ)を精読した。結論と根拠は `INQUIRY-LICENSE.md` **§8**。要点:

- **地理院タイル(標高・航空写真)は基本測量成果以外(区分 2)で、
  承認・申請は不要。出典表示だけでよく、加工して同梱しても同
  じ** → **問い合わせ A は送らない(ユーザー判断「放置」)**。
  §1・§6・§7 もその旨に更新した。
- PLATEAU は公共測量成果だが、本ゲームの形(地図でない・正確さ
  を要しない・同梱物から座標を除く)は 43・44 条の承認の対象外に
  なる見込み(判断は自治体)。44 条
  4 項の「公共測量成果を使用した旨」をクレジットに入れる。最終
  判断は自治体で、**B の回答待ちは継続**(push 禁止の運用は、2026-11-13 に解除。回答なしで push する)。
- 起動都度の取得やキャッシュに法的な利点は無い。**同梱のまま**。
- クレジット文案は §8.5。
- **ユーザー判断(同日)**: A は放置(追わない)。生成データは B の回
  答まで外部フォルダのまま(NAS に毎晩バックアップあり)。**生成
  用の小さな設定 JSON(切り出し計画・LOD2 の picks・numbers・
  adjust)は `tools/plateau/plans/` へ移してリポジトリ管理**にし
  た。`lod2_map.py` は picks・numbers を plans/ から読み書き(旧
  い場所は読むだけ。`--land` は出力名から推定)。文書のパスも更
  新。critic のレビュー済み(指摘 11 件に対応。CLAUDE.md 37 行の
  古い A の条件も直した)。**公開時の表記の仕様書**を
  `terrain-license.md` の「公開に必要なこと」に書いた(下位モデ
  ルが実施する前提。クレジット画面・`CREDITS.md`・`meta.json` の
  `sources`・座標の除去・検査)。コミット済み(2026-11-12)。

## 2026-11-12 追記: ミサイル・レーダー(その日のセッション終了時点)

**状態**: ~~未コミット~~ → **コミット済み**(`47c6925`。2026-11-12 追記。下の記述は当時のもの)。push は
していない(PLATEAU の回答待ち)。ユーザーは 2026-11-12 に実機
(`godot4 --path .`)を起動したが、**結果の報告はまだ**。

**入ったもの**: F-16 のミサイル(AIM-9 風)とレーダーの簡易模擬。
- 新規: `scripts/f16_missile.gd`(シーカー・発射・飛行・命中)、
  `scripts/f16_radar.gd`(探知と、レーダー画面の座標)、
  `tools/checks/missile_check.gd`(headless)。
- 変更: `scripts/f16_scene.gd`・`scripts/hud_f16.gd`(接続・表示)、
  `scenes/help_ui_f16.tscn`、`tools/checks/weapons_check.gd`(HUD の
  行が `GUN n MSL n DMG n%` になった分)。
- 決定(ユーザー)と数値は `weapons.md` の「ミサイルの決定と実装
  (2026-11-12)」: レーダー画面は右下、威力 120(当たれば撃墜)、
  ロック時だけ発射、ルーキーはフレア無し、IRST は作らない。
- 検査: `missile`・`weapons`・`versus`・`enemy`・`f16_scene`・
  `input_actions` が OK。critic のレビュー済み(指摘は対応済み。
  見送った 3 件は `weapons.md` の「既知の制約」)。

**2026-11-12 追記(実機確認のメモへの対応。未コミット)**:
ミサイルが見えない件を直した。本体を箱で描き倍率つき、煙は
まだら半透明の帯(炎は廃止。発射位置から 200 m 先から)に
した(`f16_scene.gd` の `_update_missile_visual`)。倍率は
`GameSettings` の `missile_scale`・`smoke_scale`
(`user://settings.cfg` を作成済み)。レーダーは全周(扇の外は
薄い空き四角。`F16Radar.OUTSIDE`)。敵機撃墜の爆発を新設
(`explosion_scale`、既定 2 倍)。`missile_check` ほか OK、
描画 PNG で見た目を確認。実機確認はまだ。HUD の `ENEMY` は撃墜数/全数に変更。敵機のガン・ミサイルの命中ダメージは設定(`enemy_gun_damage` 3 %、`enemy_missile_damage` 30 %)。

**残り作業**(上から順の想定。優先順はユーザーが決める):

1. **ユーザーの実機確認**: `pending-checks.md` の「2026-11-12
   ミサイル・レーダー」の 9 項目。結果を聞いて、数値を調整する
   (`f16_missile.gd`・`f16_radar.gd` の定数。当たりやすさは
   `GIMBAL_MAX`・`TRACK_RATE_MAX`・`A_REF`・`BURN_TIME`、レーダー
   画面の場所は `hud_f16.gd` の `radar_corner`)。
2. **コミット**: ミサイルの分と、地形(3 区間)の分を、分けるか
   まとめるかを、ユーザーに聞く(未回答)。コミットの直前の critic
   は、ミサイルの分は済み(確認後は、再度呼ばない)。地形の分は、
   まだ。
3. **未確認のまま残したこと**(Claude):
   - (解決済み 2026-11-12: 本体の箱と煙の帯に変え、実機 OK)飛行中の
     ミサイルの 3D の軌跡は、描画で確かめていない。1 px
     の線なので、遠くで見えにくければ、太さのある形に変える。
   - **誘導の計算(比例航法の式と符号、見かけの力の打ち消し、
     横加速度の上限)は、critic がレビューできなかった**(critic 側
     が途中で止められた)。裏づけは、検査(直進・3G 旋回・
     スピンワードの標的に命中、真横に横切る標的は外れる、30 G
     以下)だけ。
   - 負荷は計測していない(`f16_perf.gd` に、ミサイル飛行中の場面
     を足す)。
   - `menu_check.gd` は、結果の行を拾えず未確認(今回の変更とは
     無関係のはず)。
4. **ミサイルの続き**(未着手): 敵機のミサイルと、自機のフレア
   (仕組み `F16Missile.flare` はあるが、呼ぶ側が無い。キーの追加が
   要る)、開発用 `F10`(自機の被弾 30 %。
   設定 `enemy_missile_damage`)の見直し、捕捉の音(音がまだ無い)、
   対戦モードの HUD の続き(F-16 を参考に)。
5. **地形(3 区間の切り出し)の残り**: 下の 2026-11-11 の追記の
   未完の項目(`lod2_map.py` の区間対応、ゲームでの表示確認、写真の
   焼き直し、計画 JSON からの取得・切り出しの汎用化)。
6. 以前からの候補: 多摩川に沿ったエアレースのコース、公開用の外観
   モデル、ライセンス回答(PLATEAU B)が来たときの対応(下の
   2026-11-09 の「次の作業の候補」)。

**教訓**(このセッション):
- 画面を撮る一時スクリプトは、読み込み中ダイアログが消えるまで
  待つ(5 フレームでは、ダイアログが写った。90 フレームで OK)。
- 「どう実装しても通る検査」に注意(「押し続けても 1 発だけ」は、
  同時に 1 発の制限だけで通っていた。critic の指摘)。

## 2026-11-11 追記: 陸の幅 3.14 km・豊橋の切り直し・切り出し計画ツール(ユーザーのメモから)

- [x] (2026-11-11 Claude 対応)**陸の幅を 3 km → 3.14 km**(R·π/3)。新しく作る・作り直すときから。いままでのデータ(3 km の片)はそのまま使える(meta の `piece_width_m` を読む)。`terrain-design.md` の「陸の幅は 3.14 km」。
- [x] (2026-11-11 Claude 対応)豊橋の基本方針「田園地帯を含む」を削除(`terrain-design.md`。豊橋は切り直し)。
- [x] (2026-11-11 Claude 対応: v1。ユーザーの確認待ち)豊橋を、豊橋駅・R6 豊橋市 LOD2.0 整備範囲・豊橋市瓦町・豊橋市豊清町を含む範囲で、最適の角度(方位 122°)で切り出した。
  ユーザーの計画(中心 ≒ 豊橋駅・長さ 30 km)から。**豊橋市の地形だけ(湖西市の部分は地形なし・建物なし)**。`toyohashi_plan` に切り替え済み。`terrain-design.md` の「豊橋の切り直し v1」。
- [x] (2026-11-11 Claude 対応: 第 1 段)地形切り出しの**計画の地図**: `tools/plateau/cut_planner.py`・`cut_coverage.py`。`~/work/daily-flight-on-space-colony-data/plateau/toyohashi_cut_planner.html`(`! xdg-open …`)。
  提案の帯(橙。ドラッグ・入力で、中心・方位・長さ、軸の反転)、いまの切り出し、目印、LOD1/LOD2/地形のデータの範囲(豊橋市 + 湖西市)、帯にかかるメッシュ数。「計画を保存」→ `toyohashi_cut_plan.json`。
- [ ] 汎用ツールの続き: **計画(JSON)からの取得・切り出し**(単独の帯の中心・方位の指定 = `strip_cut.py` の拡張、建物・航空写真・LOD2 の取り込み。片の方位の自由化)。
- [x] (2026-11-11 Claude 対応。ユーザーの確認待ち)**複数 LOD1 エリアの連結**: 豊橋市 + 湖西市 + 豊川市を、1 つの地域格子へ(`tools/plateau/dem_mosaic_multi.py`。キャッシュ・並列)。`toyohashi_multi` に切り替え済み。`terrain-design.md` の「豊橋の複数エリア連結版 `multi`」。
- [ ] **複数エリア連結のうえで、片の切り出し**(ユーザーのメモ): 角度は任意、1 つの陸は**最大 30 km × 3.14 km**、1 つの陸を**複数の場所から(3 区間程度)**持ってこられるようにする。
  LOD2 の指定・斜面の指定(`lod2_map.py`・`slope_map.py`・`--force-include`)も、複数エリアに対応させる。計画の地図(`cut_planner.py`)を、帯 1 本から、最大 3 区間(各区間の中心・方位・長さ)に拡張する。
  - 進捗(2026-11-11): バックエンド実装済み = `tools/plateau/strip_segments.py`(計画 JSON の `segments`、最大 3 区間・各区間の中心/方位/長さ。`--plan` の複数指定も可)。`meta.json` に `segments` を書き、`bldg_fetch.py`・`bldg_to_strip.py`(`piece_frames`)・`strip_geometry.py`・`dem_mosaic_multi.py`・`slope_map.py`・`terrain_buildings.gd` が読む。豊橋の実データ 2 区間で帯と建物の変換まで確認(`--self-test` と `terrain_buildings_check.gd` も追加)。`cut_planner.py` の 3 区間の UI も実装済み(画面の確認待ち)。**未**: ゲームでの表示確認、写真の焼き直し、`lod2_map.py` の区間対応(帯 1 本の前提が残っていないか確認)。
- 2026-11-12 critic のレビュー: 中央寄せ(合計 30 km 未満)で区間 1 が
  伸びる不具合を直した(`segment_rows`。自己検査に経路を追加)。
  「区間を足す」の下限(100 m)と保存の許容も直した。**見送り**(計画
  ツールの UI まわり。必要になったら): 目印の一覧がブラウザの保存に
  負ける(`--landmarks`)、読み込んだ計画を `fixOverlaps` が黙って
  動かす、読み込み時の検査が無い、ドラッグ中に区間が跳ねる疑い、
  区間つきの計画を `strip_cut.py --plan` に渡すと区間 1 だけを使う。
- 詳細・位置関係は `terrain-design.md` の「切り出し計画ツール」。

---

**(これより後ろは 2026-11-09 以前の、古い引き継ぎ。特に必要なときだけ読む)**

## 2026-11-09 追記: 建物の詳細化の調査・決定と、次の作業

**状態**: コミット済み(この追記を含む)。push はしていない(PLATEAU の
回答待ち)。奥多摩湖の尾根・エアレースは実機確認 OK、対戦モードの敵機は
「後で確認」(`pending-checks.md`)。

**2026-11-10 追記(当時の最新)**: 倉敷の鶴形山・向山の標高が出ない件(平面の貼り付けで、中心線から離れた低い地形が切り抜かれる)。
**地形(起伏)の貼り付け方は場所ごと**(奥多摩 = 平面(断崖対策。奥多摩限定)、**倉敷・豊橋 = 円筒に決定**(2026-11-10。ユーザー))。
円筒案は、ゲームが読む `user://terrain/kurashiki/`・`toyohashi/` に**切り替え済み**(平面は `user://terrain_variants/` に残してある)。
豊橋は、ユーザーの実機確認 OK(2026-11-10)。切り替え: `python3 -I tools/terrain_variant.py use <kurashiki|toyohashi> plane|cylinder`。足切りの例外(`--force-include`)を実装。建物の再評価
(平面と円筒の数)・足切りを大きさだけにした場合の数は、`terrain-design.md` の「地形(起伏)の貼り付け方は、場所ごとに決める」。
**斜面の建物: 案 4「めり込ませる」を試験実装済み(未コミット)。国芳館・誓願寺は個別調整(`cylinder_adj` に切り替え済み。ユーザーの確認待ち)**。
豊橋の斜面の建物の簡易地図(ローカルの HTML。`slope_map.py`)を作った。
**ユーザー判断待ち**: 案 4 でよいか。建物の足切りをどうするか(今の値 / 辺 10 m だけ)。確認項目は `pending-checks.md` の 2026-11-10 の節。
未コミット(ツール・Godot・文書・検査)が溜まっている。

**この日の調査と決定**(詳細は `terrain-godot.md` の「建物の足切りの例外と LOD2」):
- **足切りは現状のまま**(倉敷・豊橋は辺 10 m・高さ 12 m 以上など)。足切りなしは
  しない(倉敷 約 7.1 万棟・豊橋 約 9.2 万棟。衝突判定が全棟総当たりで成り立たない。
  未計測の見積もり)。
- **建物の詳細化(LOD2 化)は、ユーザーが地図の HTML(`kurashiki_lod2_map.html`)で選んだものだけ**
  (名前つき 7 棟・名前なし 42 棟のどちらも選ぶ。名前なしには名前を付けられる。2026-11-09 に、「名前つき全部」から変更)。
  **実装した**(**元に戻せる**: メニュー「建物の詳細(LOD2)」)。選んだ `picks.json` を `lod2_to_strip.py --picks` に渡して
  作り直し、`user://terrain/kurashiki/lod2/` へ置き換える。現在 `user://` にあるのは、ユーザーが選んだ 48 棟(2026-11-09。1 回目 15 棟 + 2 回目 33 棟)。
  決定は `tools/plateau/plans/kurashiki_lod2_picks.json`(2026-11-12 に移動。以前は `plateau/` の下)に置き、開き直して変更できる。**豊橋・奥多摩は後回し**(ユーザー)。
  調べた結果: 豊橋は採用された LOD2 が 0 棟(帯の外・足切り)、奥多摩は LOD2 なし(`terrain-godot.md`)。
  足切りの例外(`bldg_to_strip.py --force-include`)は、2026-11-10 に実装済み(picks の建物の small・slope を無視)。豊橋は、採用された LOD2 が 0 棟。
- PLATEAU の配布 ZIP には、建物の LOD2 の形状とテクスチャ jpg がある(倉敷の
  美観地区付近と豊橋の駅東側など)。手元の `*_bldg_raw/` は gml だけで jpg は無い
  (必要な分を `remote_zip.py` で 1 枚ずつ取れる)。
- **鉄道(線路・ホーム)の専用モデルは、3 都市に無い**。駅舎は建物としてあるが、倉敷駅は
  名前なし。**道路は使わない**(2026-11-09。高架橋の区分はあるが、高さ 0 の板)。
- **LOD2 の組み込み(2026-11-09 実装。未コミット)**: `tools/plateau/lod2_to_strip.py`・`lod2_map.py`、
  `scripts/terrain_lod2.gd`、`colony_props.gd`、`UiState.building_detail`・メニュー、検査 `terrain_lod2_check.gd`・
  `lod2_render_check.gd`。実機確認は `pending-checks.md` の「倉敷の LOD2(選んだ 48 棟)をゲームに組み込み」。
- 最初の試作(倉敷市立美術館): `tools/plateau/lod2_extract.py`・
  `tools/checks/lod2_building_check.gd`。描いた PNG で、形の大枠・テクスチャの向きは正しい(屋根の穴は塞がる。既知の制約)。

**論点(未決・ユーザー判断待ち)**:
1. 試作のコード `lod2_extract.py`: `lod2_to_strip.py` が三角形分割を借りている。残す。
2. 最初の試作 `lod2_extract.py` の既知の制約(巻き順が未整理・面の穴を無視)は、`lod2_to_strip.py` で解決済み(穴は橋渡し、外向きの並び)。
   `lod2_extract.py` は、三角形分割(`ear_clip`)の部品としてだけ使う。
3. 駅のホーム・線路を出したくなったら、別の素材(OSM・地理院の地図)とライセンス確認が要る
   (今はやらない)。

**次の作業の候補**(優先順は、ユーザーが決める):
1. 対戦モードの敵機の確認(ユーザー。`pending-checks.md` の「敵機と対戦モード」)。
2. **ミサイル**(Shift・ボタン 1。同時に 1 発。当面は機体に描画しない)。設計は `weapons.md`。
3. 対戦モードの HUD の続き(F-16 を参考に)、敵機のミサイル。
4. 多摩川に沿ったエアレースのコース(川の中心線を地図を見ながら決める。`user://courses/tamagawa.json`)。
5. 公開用の外観モデルの用意(Caelin の 830 三角形など。ユーザーがログインしてダウンロード)。
6. **ユーザーが地図で選んだ建物(`picks.json`)の LOD2 化**(手順は `terrain-godot.md` の「データの置き場所と作り直しの手順」)。
   足切りの例外(LOD2 のない建物を箱で足す)は、必要になったとき。豊橋の LOD2 は、必要になったとき。
7. ライセンス回答(PLATEAU B)が来たとき: `INQUIRY-LICENSE.md` §6 に追記、公開物のクレジット更新、
   国土地理院への問い合わせ A(文案は差し替え済み・未送信)の送付を判断。

## 2026-11-07 追記: セッション終了時のまとめ

**状態**: 作業ツリーはきれい(コミット済み。最新 `5a00e66`)。push は
していない(PLATEAU の回答待ち。`INQUIRY-LICENSE.md`)。検査は、`enemy`・
`versus`・`weapons`・`f16_scene`・`air_race` ほか、すべて通っている。

**この 2 日(2026-11-06〜07)で入ったもの**(新しい順の主なコミット):
- 奥多摩湖の水面補正(`b55afb1`・`3e3f304`・`4e17d0b`): `tools/plateau/lake_level.py`。
  湖面を床からの高さ一定にし、岸は崖、水面が高い所は 600 m まで延長、
  帯の縁に水を堰き止める尾根(山)。補正済みデータは `user://terrain/okutama` へ
  コピー済み(元データの退避: `~/work/daily-flight-on-space-colony-data/backup/
  okutama_before_lake_20261107/`)。詳細は `terrain-design.md` の「奥多摩湖の水面補正」。
- 敵機と対戦モード(`0d9a3d7`): `scripts/enemy_f16.gd`(F-16 の物理で飛ぶルーキー)、
  `scripts/aircraft_visual.gd`(外観の読み込み・差し替え)。メニュー「対戦(敵機)」。
- 武器(`f913923`・`3de14d0`): ガン(曳光弾は 3D、CCIP、標的の選択 = 刻印3/R、TD ボックス)、
  射撃練習(バルーン)、被弾の演出(F9/F10 は開発用キー)、エアレース(リング。仮の直線コース)。
- 操縦の感度(`bba893b`): メニュー「操縦の感度」。既定は「やや低」。
- 外観モデル(`4159f79`・`5c42f43`): Carlos.Maciel の F16-C(CC BY 4.0)を .blend → .glb に変換
  (`tools/models/blend_to_glb_f16c.py`)。**出所の確認ができていない**(ゲーム素材流用の疑い)
  ので、公開物には入れない。台帳は `AIRCRAFT.md` の「使用モデルの出典」。

**ユーザーの実機確認がまだのもの**(`pending-checks.md`): 奥多摩湖の尾根の見え方(縁から水があふれない、
湖が広がり過ぎない)、対戦モードの敵機(場所が分かる・追尾して撃つ・ガンが当たる・強さ)、エアレースのリング。

**次の作業の候補**:
1. 奥多摩湖の尾根の確認(ユーザーの報告待ち。調整は `lake_level.py` の `--edge-wall`・`--edge-band`・
   `--edge-margin`・`--edge-taper`・`--extend-max`。直したら `terrain-design.md` の「適用の手順」でコピー)。
2. **ミサイル**(Shift・ボタン 1。同時に 1 発。当面は機体に描画しない)。
3. 対戦モードの HUD の続き(F-16 を参考に)、敵機のミサイル。
4. 多摩川に沿ったエアレースのコース(川の中心線を地図を見ながら決める。`user://courses/tamagawa.json`)。
5. 公開用の外観モデル(Caelin の 830 三角形など。ユーザーがログインしてダウンロード)。

**敵機まわりの知識**(`weapons.md` の「実装状況」):
- 巡回は荒い(反スピンワードの旋回で体感重力がほぼ 0)ので、自機から 4 km 以上離れていれば出発点へ戻す。
- 敵機の物理は 30 Hz、外観は描画のたびに外挿。計測: 敵機 3 機で物理 1 ステップ +約 3 ms。
- 既知の制約: 地形の陰を判定しない、自機が墜落して再開するまで敵機が止まる、モデルのテクスチャが重い。

**環境・運用の変更**(`~/.claude`。リポジトリ `78e5e1f`・`601bde3`・`5303800`):
- **desaki フック**(`hooks/desaki_mode.py`): 発言ごとに、出先/通常のモードを判定して Claude へ文言を届け、
  画面にも出す。ON になるのは `/desaki` か、発言全体が「出先」などの宣言のときだけ。「自宅に戻った」で終了。
- **critic**: `agents/critic.md` が `model: opus` を指定済み。**Agent ツールの `model` は指定しない**
  (指定すると下がる)。環境変数 `CLAUDE_CODE_SUBAGENT_MODEL`(Haiku)は、モデル未指定のサブエージェントだけに効く。
- `emacs-buffer-guard.py`(Emacs の未保存の編集がある所への書き込みを止める)を改良済み。
- プロジェクトの `autoMode` は `.claude/settings.local.json`(追跡外。`git push` は日常操作から外してある)。
- **帰宅後は出先の流儀を使わない**(記憶: `feedback_desaki-ends-at-home`)。

**注意点・教訓**:
- 画面を出すチェック(`DISPLAY=:0 godot4 ...`)の前に、起動中の Godot がないか `pgrep` で確かめる。
- 奥多摩湖: 水面を無制限に延長すると帯の 37 km2 が水没した(下流の谷まで連結)。必ず上限を付ける。
- 敵機の AI: バンクだけで旋回すると、反スピンワードで曲がれず、壁に当たった。「揚力の向きを目標へ向けて引く」則にした。
- critic の指摘は、実測で裏づけてから直す(今回も、誤りの指摘が混ざっていた)。

## 2026-11-06 追記: F-16 の武器・エアレース・感度

- ジョイスティック(ロボット・ビークル。HAT は F-16 と同じ挙動)、
  F-16 の**エアレース**(リング。仮の直線コース)、**ガン**(曳光弾
  を 3D、着弾予想点 CCIP)、**射撃練習**(バルーン)、**標的の選択**
  (刻印3・R、TD ボックス)、**被弾の演出**(F9・F10 の開発用キー)、
  **操縦の感度**(メニュー。既定「やや低」)を実装。設計と決定は SPEC.md
  の[武器と標的の設計(案)](SPECS/weapons.md)。実機確認は
  `pending-checks.md` の 2026-11-06 の各節(確認済みの印あり)。
- **敵機**(2026-11-06): 対戦モードを実装(未コミットのうちは `pending-checks.md` の「敵機と対戦モード」)。外観は Carlos.Maciel のモデル(差し替え可。`AIRCRAFT.md`)。
- **未着手(次の作業)**: 多摩川に沿ったコース(川の中心線を地図
  を見て決める。`user://courses/tamagawa.json`)、**ミサイル**(同時に
  1 発)、**ミサイル**の続きと、**対戦モードの HUD**(F-16 を参考に)。F-16 の外観モデルは `AIRCRAFT.md` の「外観モデルの入手候補」
  (GPL を受け入れるかのユーザー判断待ち)。
- ジョイスティックの軸・ボタンの対応(Cyborg V.1)は `pending-checks.md`
  の「ジョイスティックの軸・ボタンのすり合わせ」。ボタン 0 ガン・1
  ミサイル・2 標的選択・3 車両交代・4 上昇・5 下降。

## 2026-11-05 追記(3): メモの 4 件(D7 相当。未コミット)

- 建物の灯りのメニュー ON/OFF、起動時の最大化、ロボット・ビークルの
  ジョイスティック、建物の屋根の地面(`building_ground.gd`)を実装。
  `terrain-godot.md` の「建物の屋根の地面」「ジョイスティックと
  ウィンドウ」、`pending-checks.md` の D6 の節の先頭。
- 検査: `building_ground_check.gd`(新規)、`input_actions_check.gd`・
  `menu_check.gd`(追記)。

## 2026-11-05 追記(2): 屋内の建物・歩行・端の壁・一時停止

- 屋内の建物(倉敷 443 番・最上階。窓の上辺が屋根の 2 m 下)・屋外の地形・ロボット/ビークルの地形上の歩行・
  夜の建物の発光・両端の壁の色分け・P キーの全体の一時停止を実装した
  (D6。未コミット。ユーザーの実機確認待ち)。`pending-checks.md` の D6 の節、
  `terrain-godot.md` の D6。
- 屋内の建物は `user://home.cfg`(リポジトリの外。個人の設定)。
  `tools/plateau/pick_home.py` で選べる。
- 倉敷の中心(軸方向 0・角度 0)は、地形が約 25 m の丘の上。

## 2026-11-05 追記: 航空写真のテクスチャ

- 航空写真(地理院タイル)のテクスチャを実装した(D5。未コミット)。
  ユーザーの実機確認待ち(`pending-checks.md` の D5 の節)。詳細は
  `terrain-godot.md` の D5。出所は、開発用の SQLite
  (`tools/gsi/provenance.sqlite`)。
- 問い合わせ A(標高タイル+航空写真)の文案は、`INQUIRY-LICENSE.md`
  §3 A に差し替え済み。**未送信(ユーザーが確認して送る)**。
- 道路・鉄道は後回し(ユーザー判断 2026-11-05)。**道路は 2026-11-09 に「使わない」へ変更**(ユーザー判断。高架橋の簡易モデル化も見送り)。

## 2026-11-04 追記: 建物・文書の分割・倉敷と豊橋

- 奥多摩の建物(D3)はコミット済み(`234bd63`)、ユーザー確認 OK。
  `SPEC.md` は目次になり、各章は `SPECS/`(`5a0be28`)。
- **倉敷(セクタ 0)・豊橋(セクタ 4)の切り出しと、複数の地形(D4)
  を実装した。未コミット。ユーザーの実機確認待ち**(`pending-checks.md`
  の D4 の節)。詳細は `terrain-godot.md` の D4。
- ユーザー判断待ち: ★6(高度 0)を、標高 0 m から `--zero auto:60`
  へ見直した件(Claude の提案)。
- 次の作業の候補: D4 の実機確認と調整(片のつなぎ目・建物の数・
  橋の端)、森(D3 の残り。PLATEAU に植生なし → 別の案)、雲・遠景
  (`scenery.md`)。PLATEAU の回答待ち(push 禁止は、2026-11-13 に解除)。

## 2026-11-03 追記: ライセンス回答待ちと作業の残り

- **PLATEAU への問い合わせ B を 2026-11-03 に送信済み。回答待
  ち(目安 1〜2 週間)**。送信本文・分担・記録は
  `INQUIRY-LICENSE.md`。
  **(2026-11-13 に変更: 回答なしで push する)**(自宅内+ユーザー
  の Android のみ)。PLATEAU 由来のデータはリポジトリへ入れず、
  コードと分けて置く(`INQUIRY-LICENSE.md` §6.5)。
- 回答が来たら: ユーザーが回答を貼る → `INQUIRY-LICENSE.md`
  §6 に追記 → 条件に従い公開物のクレジットと本書を更新 → A(国土
  地理院。標高タイルを使う場合だけ)を送るか判断。
  回答が条件つき・不許可だった場合は、PLATEAU の代替(Copernicus
  / SRTM の標高、建物は別案)を `terrain-license.md` の「D0 ライセンスの結果」表か
  ら再検討する。
- 回答待ちの間に進められる作業(どれも外部へ出さない): 下の「次の
  作業(段階 C の残り)」の 1〜3(実機確認・ジョイス
  ティック・制御則)。
  地形の取り込み試作(段階 D の設計・試作)は、データをリポジトリ
  外に置く前提で可。公開物の作成(クレジット画面・スナップショッ
  ト公開)は回答後。
- 未決(ユーザー): 標高の取得元(PLATEAU 地形のみ+B 回答待ち / 標
  高タイルも使う(A は不要と確認・放置。2026-11-12) /
  Copernicus・SRTM)。`INQUIRY-LICENSE.md` §7。
- 未コミットの作業は、この記録をコミットした時点で無
  い(`git status` で確認)。

---

**(これより後ろは 2026-10-30 時点の「状態」「次の作業」と、そのころの教訓。とても古い。特に必要なときだけ読む)**

## 状態

- コミット済み(新しい順): `cdbd3ef` 衝突判定・シーン組み込み・
  ジョイスティック・HUD スロットル / `dfee043` 飛行の場面 /
  `873bf0f` 制御則 / `6e83c48` 空力モデルと運動方程式 /
  `21bd94f` 空力データ / `6280e31` 入力のアクション化 /
  `ff574c7` 計測・品質設定 / `1026265` 計画。
- **コミット済み(下の `git log` を見る。2026-10-30、critic のレ
  ビュー済み)**: 衝突判
  定(`scripts/colony_collision.gd`、`colony_props.gd` が判定デー
  タを積む、`f16_flight.gd` が判定)/ HUD のスロットル(%)/
  `scene_router` への組み込み(屋外で `B` → F-16、F-16 で `E` →
  屋外)/ ジョイスティック(`input_actions.gd` の
  `JOY_*`、`tools/joystick_probe.gd`)/ 計測
  `tools/checks/f16_perf.gd`。
- 起動: `godot4 --path . res://scenes/f16.tscn`、または、通常起
  動(部屋)→ `E` で屋外 → `B` で F-16。F-16 で `E` を押すと屋外へ
  戻る(出現位置は屋外の既定)。
  操作: `I` 押す / `K` 引く / `J` `L` ロール / `Z` `X` ペダル /
  `PageUp` `PageDown` スロットル。ジョイスティックがあれば、軸
  0 ロール・軸 1 ピッチ・軸 3 ひねり(ペダル)・軸 2 レバー(スロッ
  トル)(Saitek Cyborg V.1 で確認。機種で違う)。
  ジョイスティックの値(遊び 0.12 を除いて 0〜1 に引き伸ばした
  量)とキーのランプは足し合わせる(ドリフトしてもキーが効く)。レ
  バーは絶対位置で、場面に入った(またはキーで動かした)位置から
  0.05 以上動かすまで使わない。
  スティックとスロットルが別デバイス(HOTAS)な
  ら、`input_actions.gd` の `JOY_DEVICE` にスティックのデバイス
  番号を指定する。
- 検査(headless):
  `f16_aero`、`f16_flight`、`f16_fcs`、`f16_scene`、`f16_travel`(屋
  外 ⇔
  F-16)、`input_actions`、`settings`、`bash tools/checks/standalone_check.sh`。
  描画: `f16_render_check`、`f16_perf`。

## 飛行込みの計測(2026-10-30。winston、1280x720、`tools/checks/f16_perf.gd`)

| 場面 | 平均 ms | p95 ms | 最悪 ms |
|---|---|---|---|
| 水平飛行(高度 200 m) | 17.2 | 19.1 | 22.0 |
| 引ききってロール(機動中) | 14.9 | 17.5 | 19.1 |
| 住宅地の低空(高度 25 m) | 16.4 | 18.3 | 19.7 |

- 物理 1 ステップ(制御則 + 運動方程式 + 衝突、機動中)は約
  900 µs。1 フレーム(目標 41.7 ms)の 2.2%。24fps だと 1 フレーム
  に 2〜3 ステップ回るので、約 2.7 ms。
- 屋外シーン(飛行なし)のベースラインと同程度(平均 13〜16 ms)。飛
  行モデルが足す負担は、フレーム時間の中で目立たない。GPU 律速
  は変わらない。
- 条件の限界: 景観は箱組みの簡素なもの。地形・都市・森・雲
  を足す前の値。

## 次の作業(段階 C の残り)

1. **ユーザーが実機で確かめる**(「実機確認待ち」章の
   「2026-10-30 衝突判定・ジョイスティック・屋外との行き来」)。
2. ~~ジョイスティックの軸の番号と向きの確認~~: 済
   み(2026-10-30。Saitek Cyborg V.1 の軸と、2026-11-01 の HAT。
   他機種は `joystick_probe.gd` で確かめて `input_actions.gd`
   を合わせる)。
3. 制御則の調整(手応えは、作り込みの中で行う。ユーザー保
   留)。`q_ref` の機動のレートとヨーの washout は 2026-11-03 に
   対応済み(`AIRCRAFT.md`)。バンク 60° の荷重の追従は
   2026-11-03 に調査し、直さない(ゲインのトレードオ
   フ。`AIRCRAFT.md`)。引き始めの過渡的な 9G 超過(約 0.2 s、バン
   ク 80° で 10.0G)は**直さない**(ユーザー判断 2026-11-03: 実機
   の F-16 は終極荷重が 9G の 1.5 倍で、超過時は着陸後に点検。実
   機の操縦制御に合わせる。`AIRCRAFT.md`)。
4. ~~視点を動かす操作(見回し)~~: 実装済み(2026-11-01。実機確認
   OK。下の「見回し」参照)。真後ろ(check six)用のキー
   は、今後検討。
5. 地形(段階 D)。衝突は、地形の簡略化した高さの表を事前に作る形
   にする(上の方針)。

## 注意点・教訓

- **空力データは未検証の抽出**(文字認識)。独立した標本照合 5 回
  で、補正していない部分は 97.5% 一致だったが、照合した表は
  37 表中 16 表。全体の誤りの割合は 3〜5% 程度と
  推定(確かな数字ではない)。残る誤りは、スキャンの横線ノイズが通
  る行の符号と、数字 1 桁の読み違い。ライセンス(NTRS の利用条件
  欄)は未確認。公開前に確認すること。
  抽出に使った仮想環境(`rapidocr-onnxruntime`)は、セッションの一
  時フォルダにあって、もう無い。再抽出するなら、導入の許可を改め
  て取る(許可は 2026-10-30 の一回限り)。
- **自己評価に頼らない**: 抽出データは、自分の「読めた割合」では
  良く見えたのに、独立した標本照合で 63% だった。重要な数字は、
  別の評価者に、元の資料と照合させる。
- **検査の条件が、物理に合っているかを疑う**: 円周方向の飛行の
  「釣り合い」は、直線飛行の条件で解くと、軸方向だけ正しく、他は
  10 秒で墜落する誤った解になった
  (円周に沿って一定高度で飛ぶには、軸向きに `u²/r` の加速度と、
  一定のピッチレート `|u|/r` が要る)。制御則のピッチレートの
  フィードバックも、同じ理由で、
  経路に沿うのに必要なレートとの差にかける。
- **Godot**: `class_name` は `--script` 実行では認識されな
  い(`preload` を使う)。型のない値からの `:=` は型を推論できず、
  パースエラーになる。`Vector3` は単精度
  (半径 3000 m の位置で約 0.25 mm 刻み)。`%e` の書式は使えな
  い(`String.num_scientific()`)。`Input.action_press()` は
  `_unhandled_input` に届かない。
- **実機のジョイスティックを接続していると、`f16_scene_check` の
  「レバーを動かさない間は、スロットルが変わらない」が揺れてい
  た**(2026-11-03。8 回中 2〜3 回 NG。変更前のコミット
  でも同じ頻度)。
  **解決済み(2026-11-03)**: 検査が注入する擬似の軸を、実機と別の
  デバイス番号(`TEST_JOY_DEVICE` = 9)にし、軸のアクションをその
  擬似デバイスだけに反応させた(`_isolate_from_real_joystick`。検
  査の中だけで、アプリの割り当ては変えない)。
  原因は、実機の軸の値(レバーの位置・ノイズ)が、注入した値と同じ
  デバイスとして混ざったこと。直した後は、実機を接続したまま
  14 回流して、NG 0 回。
- ユーザーが出先(リモート)のときは、画面もファイルも見られず、手
  元の操作も頼めない。結果はチャットに書き、確認待ちは「実機確認
  待ち」章に、実行コマンドつきで残す。
