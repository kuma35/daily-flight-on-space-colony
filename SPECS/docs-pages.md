# 操作の図解ページ(GitHub Pages。`docs/`)

(2026-12-11 user 指示で公開。以後、機能を変えるたびに更新する)

ゲームの操作とリプレイ機能を、キーボードの図などで説明する単一 HTML
4 ページ(+ 目次)。GitHub Pages で公開する(`flight-in-colony` ブランチの
`docs/`)。外部ファイル・外部通信は無い(CSS・JS は HTML の中)。

公開 URL: `https://kuma35.github.io/daily-flight-on-space-colony/`

| ファイル | ページ | artifact(user のみが見られる別コピー) |
|---|---|---|
| `docs/index.html` | 目次 | (無い) |
| `docs/aircraft-keys.html`(2 章に、機体ごとの写真 `docs/img/aircraft-<機種>.jpg` と模擬度を足した。2026-12-18) | 機体ごとの操作一覧 | `1c1bbe8d-4558-4f69-ab1e-2d3ed05bafa6` |
| `docs/menus.html` | F1〜F4 メニューの一覧 | `ad46397e-1e4e-4490-97bf-8184bde21a68` |
| `docs/replay-keys.html` | リプレイの操作一覧 | `cbad8e89-9642-4712-b74f-c596152eba9b` |
| `docs/camera-track.html` | リプレイのカメラ・トラック 図解(第 2 版) | `6fc8175f-3bae-4d73-bc79-572b971ccd8b` |
| `docs/city-add.html`(2026-12-18 にコミット。`docs/index.html` のカードも同時。「0. 準備」は tools.sh) | 都市の追加(city.py)の手順(2026-12-16) | `86c1612b-ebba-449d-a33d-e6dbbb04a6ab`(artifact 版は「引用モード」つき。下の注) |
| `docs/physics.html`(2026-12-18。引用モードなし・`claude:search` なし) | スペースコロニー内の物理(高度・向きによる重力、ホイールブレーキ、コリオリによる針路のずれ) | `8d657f0d-28a9-496c-a9da-0ae45fbbffa8`(引用モードつき) |

## 更新の運用(user 決定 2026-12-11。常設)

**操作・機能を変えたら、同じ作業の中で、4 ページを更新する。**

1. `docs/*.html` を直す(**正本**。git で版管理する)。
2. 同じ変更を、artifact へも当てる(`edit_version`。user が artifact でも
   見ているため。HTML が大きく変わったときは `publish_version`)。
3. 同じコミットに含める。完了報告に「図解も更新」と書く。

どの変更が、どのページに効くか:

| 変更 | 直すページ |
|---|---|
| キーの割り当て・操作(飛行・歩行・エディット) | aircraft-keys(`R(...)` の表。機種の違いの表も) |
| 機体の追加・装置の有無(脚・フラップ・エアブレーキなど) | aircraft-keys(`PROF`・機種ごとの違いの表) |
| リプレイのキー・ボタン・F7 の画面・F1 の設定 | replay-keys(`K`・5 章・6 章) |
| リプレイのカメラの種類・トラック・編集停止・保存の規則 | camera-track(模型・5 章・追記)と replay-keys |
| F1〜F4 のメニューの項目・ツールチップ・機体ごとの出る項目(`scripts/menu_ui.gd`・`scenes/menu_ui.tscn`) | menus(`ITEMS`・`KEYS`・`show` の機体の集合) |
| ジョイスティックの割り当て | aircraft-keys(3 章)。リプレイは replay-keys(4 章) |
| `tools/city.py` のコマンド・段階・引数の変更 | city-add(流れ図 `S`・各章のコマンド例。正本は `SPECS/city-pipeline.md`) |
| 機体の外観・模擬度(動翼・エアブレーキ・脚・GUN・MSL・HUD)の変更、機種の追加 | aircraft-keys(2 章「機体ごとの模擬度」。写真は `tools/checks/aircraft_photo_render_check.gd` で撮り直す。出典も足す) |
| 重力・コリオリ・ブレーキの物理(`scripts/colony_physics.gd`・`f16_flight.gd`・`f16_autoland.gd`)の変更 | physics(式・表・図 7 つ。数字は理論値で、ゲームの実測との比較は未実施) |

## 書き方の注意

- 公開ページなので、**個人情報を書かない**(氏名・メール・ホームのパス・
  PC の呼び名)。内輪の言い回し(「claude と一緒に」など)も避ける。
- 確認: `grep -rnE '/home/|C:\\Users|@[A-Za-z0-9.-]+\.[a-z]{2,}' docs/`、
  外部通信(`fetch(`・`<script src`・`http://`)が無いこと。
- 描画の確認: `google-chrome --headless=new --no-sandbox --screenshot=… file://…/docs/<名前>.html`
  で撮れる(2026-12-11 に、4 ページとも JS が動くことを確認)。JS の構文は
  `<script>` の中身を取り出して `node --check`。
- 「ゲームの GUN・MSL」の表記を守る(CLAUDE.md の運用)。

## 経緯

- 2026-12-11: 3 ページ(artifact)を、個人情報の確認のうえ `docs/` へ。
  artifact 固有の `<meta name="claude:search">` は除いた。カメラ・トラックの
  導入文の「claude と一緒に直していく前提」は、「機能の変更に合わせて
  更新していく」に直した。Pages は、`flight-in-colony` の `docs/` から。
- 2026-12-12: 「F1〜F4 メニューの一覧」(`menus.html`)を足した(user 指示。
  artifact を先に作って user が確認 → `docs/` へ。メニューの項目・説明は、
  `scripts/menu_ui.gd` と `scenes/menu_ui.tscn` のラベル・ツールチップから)。
- 2026-12-16: 「都市の追加(city.py)」(`city-add.html`)を足した(user 指示)。
  Docs 型と HTML 版の試作を比べ、**HTML 版に決定**(Docs の書き出しは、
  未承認の提案・画像・中央寄せ・コメントが落ち、手順も多い)。
  **artifact 版だけ、右下の「引用モード」つき**(箇所・選択した文をクリックすると、
  引用がクリップボードにコピーされ、claude への入力欄に貼って指示できる。
  user はコメントより楽、という要望)。`docs/` 版は、このモードと
  `<meta name="claude:search">` を除く。生成: スクラッチパッドの `build.py`
  (消える。`docs/city-add.html` を正本として直し、artifact へは同じ変更 +
  引用モードを `edit_version` で当てる)。スクリーンショットは浜松の例
  (`planner.html`・`lod2_map.html` を headless Chrome で撮り、JPEG で埋め込み)。
  ゲームのエディット画面の画像は未(撮れていない)。

- 2026-12-18: aircraft-keys の 2 章に、「機体ごとの模擬度」を足した
  (user 指示)。写真は、出発 = 空中の水平飛行を、機体の左斜め前から撮ったゲームの画面
  (`DISPLAY=:0 godot4 --path . --script res://tools/checks/aircraft_photo_render_check.gd -- <機種> 0.9 0.9 0.25 <保存先>`。
  UH-1J だけ `0.65 0.65 0.22`)。幅 960 px の JPEG にして `docs/img/` へ。
  artifact には、同じ画像をファイル(`img/…`)として添えた(artifact 版は
  `<meta name="claude:search">` つき)。外観モデルの出典(CC BY 4.0)を、
  ページの下に書いた(`AIRCRAFT.md` の台帳・`CREDITS.md` と同じ内容)。

- 2026-12-18: **引用モードは artifact 版だけ**(user 指示。GitHub に公開する
  `docs/` の HTML 版には入れない。docs 版に共通スクリプトを入れて試したが、
  取り消した)。artifact 版は、5 つ全部に付けた(aircraft-keys・menus・
  replay-keys・camera-track を、この日に追加。city-add・physics は既存)。
  **artifact を新しく作る・全面に作り直すときも、引用モード(右下のボタン。
  ページごとの CSS 変数の名前の違いは `var(--ink,var(--fg,…))` のフォールバック)
  を入れる**。ボタン・リンク・タブなどの操作は、モード中もそのまま働く。
- 2026-12-18: F-4EJ の写真で、前脚の扉・ランプ類(`stvorka_nos`・`steklo` ほか 8 個)が、脚上げでも残って
  いたので、user の外観モデルの `rig.json`(`user://models/f4ej/`。リポジトリ外。元は `rig.json.bak-20261218`)の
  `gear` に足して、写真を撮り直した(ゲームでも、脚上げで消える)。
- 2026-12-18: F-4EJ の主脚のハッチ(左右の後輪。`stvork_gl`・`stvork_gl01`)は、蝶番で閉じる案をやめた
  (user 決定。形から蝶番を決められず、アニメーションも要らない)。脚上げでは、ハッチを `gear` で隠し、
  胴体下面の凹みは、`rig.json` の `patches`(新設)の板で、周りの面と同じ高さに埋める(輪郭だけ残る)。
  写真(`docs/img/aircraft-f4ej.jpg`)と artifact の画像も差し替え。
- 2026-12-18: F-4EJ のノーズギアは、扉 `Object01` を `rig.json` の `surfaces`(`source: gear_up`)で閉じ、前の扉 `stvorka_nos` は捨てて、`patches` の `strip` でつなぐ(`SPECS/aircraft-visual.md`)。
