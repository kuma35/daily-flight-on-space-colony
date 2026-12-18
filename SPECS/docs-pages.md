# 操作の図解ページ(GitHub Pages。`docs/`)

(2026-12-11 user 指示で公開。以後、機能を変えるたびに更新する)

ゲームの操作とリプレイ機能を、キーボードの図などで説明する単一 HTML
4 ページ(+ 目次)。GitHub Pages で公開する(`flight-in-colony` ブランチの
`docs/`)。外部ファイル・外部通信は無い(CSS・JS は HTML の中)。

公開 URL: `https://kuma35.github.io/daily-flight-on-space-colony/`

| ファイル | ページ | artifact(user のみが見られる別コピー) |
|---|---|---|
| `docs/index.html` | 目次 | (無い) |
| `docs/aircraft-keys.html` | 機体ごとの操作一覧 | `1c1bbe8d-4558-4f69-ab1e-2d3ed05bafa6` |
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
