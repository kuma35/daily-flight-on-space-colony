# 成果スナップショット

使い方と保存済み一覧は `CLAUDE.md` の「成果スナップショット」参
照。ここには `tools/snapshot.sh` の詳細を記す。

## スクリプトがやること

- 動作に必要なファイルのみコピー (`project.godot` / `scenes/` /
  `scripts/` / `data/` / `CREDITS.md`)。`data/` は 2026-10-30 に追
  加(F-16 の空力データ)
- 版の識別(日付・元コミット)と起動方法・操作一覧を書いた
  `README.md` を生成
  - 操作一覧は `scenes/help_ui.tscn` と
    `scenes/help_ui_colony.tscn` から抜き出すので、ゲーム内表示
    と食い違わない
- headless で単体起動を確認し、エラーが出たら中止
- 確認で生成された `.godot/` を削除

追跡済みファイルに未コミットの変更があると警告する(README に記録
する元コミットと中身がずれるため)。未追跡ファイルは警告されない
ので、保存前に `git status` で確認する。
端末以外から実行する場合は確認を省く `-f` が必要。

## 方針

- ドキュメント(`CLAUDE.md` / `SPEC.md` / `SPECS/`)と git 履歴は含めない
- リポジトリ**外**に置く。作業中に誤って編集するのを避け、同じ
  コードが git 履歴に二重に入るのを防ぐため
- 作成後、`CLAUDE.md` の保存済みの表に追記する

## 別 PC の動作確認用キット(`tools/package_test_kit.sh`)

別の PC で動作確認するために、**地形データつきで、そのまま動
く**フォルダを作る(2026-11-14 に整備。ユーザーが、都度作る運
用)。上の `tools/snapshot.sh` は、保存用で、地形データを含まな
い。別の用途。

```sh
tools/package_test_kit.sh 2m-photo            # → ~/work/daily-flight-on-space-colony-releases/2m-photo-kit/
tools/package_test_kit.sh --force 2m-photo    # 同じ名前を作り直す
tools/package_test_kit.sh --tar 2m-photo      # tar.gz にも固める
tools/package_test_kit.sh --help              # オプションの一覧
```

- オプション: `--force`(同名のキットを消して作り直す。置き場の下
  の `<名前>-kit` だけを消す)、`--no-godot`(Godot の実行ファイル
  を入れない)、`--no-terrain`(地形データを入れない)、`--tar`、
  `--skip-verify`。環境変数 `GODOT_BIN`・`RELEASE_ROOT`・
  `USER_DATA`。
- 中身: `game/`(`project.godot`・`scenes/`・`scripts/`・`data/`
  ・`CREDITS.md`・`LICENSE`)、`userdata/`(user:// の代わり。
  `terrain/` を元のユーザーデータからコピー。**`meta_dev.json`
  は入れない**)、`godot/`(Linux x86_64 の実行ファイル)、
  `run.sh`、`MANIFEST.sha256`、`README.txt`、
  `userdata/dev.cfg.sample`。ドキュメントと git 履歴は入れない。
- **別 PC の既存のデータには触れない**: `run.sh` が
  `XDG_DATA_HOME` をキットの `userdata/` に向ける。消すときは、
  フォルダごと消す。
- 別 PC で: フォルダごとコピー → `bash run.sh --verify`(コピーが
  壊れていないか)→ `bash run.sh`(F-16 の場面から:
  `bash run.sh res://scenes/f16.tscn`)。Windows の PC は、
  `README.txt` に手順。
- 作るときの確認: 起動の確認(headless。使い捨ての複製で行い、キ
  ットの `userdata/` は汚さない)と、`MANIFEST.sha256` の確認。作
  業ツリーに未コミットの変更があると、警告し、README の元コミッ
  トに「(未コミットの変更あり)」と書く。
- 大きさ: 約 200 MB(Godot 138 MB、地形データ 57 MB)。
  `--no-godot --no-terrain` なら 1 MB 未満。
