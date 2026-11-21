# スクリーンショット(2026-11-21。ユーザー指示)

**F12** で、いまの画面を撮る(メニュー・HUD も写る)。**Alt+F12** で、画面の表示(メニュー・パネル・操作説明・メッセージ・HUD・時計)を消して撮る。
どの場面でも、メニュー中・P の静止中も撮れる。撮った画像は、フォルダに保存し、**同時にクリップボードにも入れる**。左下に 3 秒、保存先を出す。

実装: `scripts/screenshot.gd`(Autoload `Screenshot`)。

## 方針・決定

- **キーは F12 / Alt+F12 だけ**(ユーザー判断)。GNOME(Wayland)は PrtSc・Alt+PrtSc を、シェルが先に受け取る(標準のスクリーンショット)ので、ゲームには届かない。
  アクション `screenshot`(物理キー F12。修飾キーを無視する)に、押されたイベントの `alt_pressed` で、通常 / 消去を分ける。
- **保存先**: Pictures フォルダの下の、ゲーム名のフォルダ(`OS.get_system_dir(SYSTEM_DIR_PICTURES)` + `config/name`。無ければ作る)。
  Pictures が分からない環境では、`user://screenshots`。**`user://` の外へ書く、唯一の例外**(`principles.md`。ユーザー指示)。
- **ファイル名**: `dfosc-<yyyymmdd>-<連番>.png`(`dfosc` = Daily Flight On Space Colony。ユーザー確認)。連番は、同じ日付の既存ファイルの最大の番号 + 1(0 埋めなし。欠番は埋めない。別の日付・形式の違うファイルは数えない)。例: `dfosc-20261121-1.png`。
- **クリップボード**: Godot 4.7 は、画像をクリップボードへ入れる API が無い(`clipboard_get_image` はあるが、`set` は無い)。**外部のコマンド**を呼ぶ: Wayland なら `wl-copy --type image/png`、だめなら `xclip -selection clipboard -t image/png`。
  どちらも無ければ、保存だけ(通知に「クリップボードには入れられなかった」)。`wl-copy` は、この PC に入っている(`wl-clipboard`)。
  **失敗したこと(2026-11-21。ユーザーの実機で発覚 → critic が原因を特定)**: `sh -c <命令> sh <パス>` の位置引数(`$1`)で、ファイルを渡していたら、クリップボードに入らなかった。
  **原因: Godot の `OS.execute` は、引数を二重引用符で包んだ命令行を、外側のシェルへ通す**(出力の配列の有無に関わらず)。そのため、(1)`$1` などは外側のシェルが先に展開して(位置引数は渡らない)、
  (2)パスを命令に埋め込む方式(単一引用符で囲む)は、`` ` `` を含むパスで命令が実行され、`$` は展開され、`"` では壊れる(実測)。最初の修正(埋め込み)は、これを直せていなかった。
  headless の検査は、命令の文字列しか見ず、気づけなかった。
  **今の方式**: パスを環境変数 `DFOSC_SHOT` で渡し、命令の中の `$` は `\$` にして、外側のシェルに展開させない。内側のシェルは、`set -f; IFS=;`(glob しない・分割しない)で `$DFOSC_SHOT` を展開する。
  特殊文字(スペース・`$`・`` ` ``・`'`・`"`・`\`)のパスを、実際にシェルに通す検査がある(`screenshot_check.gd`)。実際に `wl-copy` で入れて、`wl-paste` で読み戻し、元の PNG と一致することも確かめた。
  `xsel` は、文字列しか扱えず(MIME を宣言できない)、画像のクリップボードには使えない。
  命令は、標準出力・エラーを閉じる(wl-copy・xclip は、クリップボードを保つ残留プロセスを作り、出力の管が閉じないと `OS.execute` が戻らない)。
- **消去(Alt+F12)**: 全 `CanvasLayer` の `visible` を控えて false にし、描画を待って撮り、元に戻す(元から隠れていたものは、隠れたまま)。
  場面の暗転・読み込み表示(`SceneRouter` の下)と、自分の通知は除く。通知は、撮ったあとに出す。
- 暗転中(`SceneRouter.busy`)と、撮影中は、受け付けない。headless は描かない(`frame_post_draw` が来ない・画像が取れない)ので、撮らずに戻る。

## 検査

- `tools/checks/screenshot_check.gd`(headless): ファイル名の連番、画像の保存、消去と復元、クリップボードの命令、撮影の後始末。
- `tools/checks/screenshot_render_check.gd`(描画が要る。`DISPLAY=:0 godot4 --path . --script res://tools/checks/screenshot_render_check.gd --resolution 800x500`。**起動中の Godot が無いことを確認してから**): 実際に PNG ができ、画面と同じ大きさ、消した画像は上部が違う。保存先は `user://` に差し替える。
- `input_actions_check.gd`(F12 が重複していない)、`standalone_check.sh`(`~/` `/home/` を書いていない)。

## 注意・今後

- ウィンドウと同じ大きさで撮る(拡大はしない)。高解像度での撮影・範囲の指定は、今回は無い。
- F-16 追尾視点のホイール・ズーム(`aircraft-visual.md`)と組み合わせると、機体の鑑賞用の写真が撮れる(P で静止 → ホイールで寄る → Alt+F12)。
