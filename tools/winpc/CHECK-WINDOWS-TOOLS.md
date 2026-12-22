# Windows 実機での編集用ツールの確認(Actions で確かめられない分だけ)— Claude への作業指示

`edit-tools.zip` の自己検査(`--self-test` 27 本)は、GitHub Actions の Windows ランナーで済んでいる。
ここでは、**実機でしか確かめられない 5 項目だけ**を確かめる。**コードは直さない。実行して、結果をファイルに残すだけ**
(直すのは、開発 PC の Claude)。

## 0. 前提

- 共有フォルダ(Remmina)は `\\tsclient\xfer`(名前が違えば user に聞く)。**PowerShell のコマンドでは、`Microsoft.PowerShell.Core\FileSystem::\\tsclient\xfer` の形で書く**(`\\tsclient\...` だけでは通らない環境がある。user 確認済み)。
- **パスにハイフンを含むときは、必ず `" "` で囲む**。展開先は `C:\dfsc_tools`(ハイフン無し)。
- 結果の置き場 `$R`(§1 の `setup-tools.bat` が作る。最後に `\\tsclient\xfer\results\tools-<日時>\` へコピー)。
- **項目 2 は画面(Godot の窓)を使う**。Remmina で接続していない状態(実機の前でローカルにログイン)で行う。
  流れ: Remmina 接続中に zip をローカルへコピーして切断 → 実機の前で全項目を実行 → 再接続して結果を xfer へコピー。
- ゲームのユーザーデータ `%APPDATA%\Godot\app_userdata\Daily Flight on Space Colony\` が既にあれば、**触らず user に知らせる**
  (項目 2 は、環境変数 `FLIGHT_USERDATA` を別の場所に向けて行う)。

## 使い方(これだけ)

PowerShell で、次の 1 行を実行する(コピペ 1 回):

```powershell
& "Microsoft.PowerShell.Core\FileSystem::\\tsclient\xfer\win-tools-kit\go.bat"
```

`go.bat` が、キット(`setup-tools.bat`・`check-tools.ps1`・`edit-tools.zip`)を `C:\dfsc_work` へコピーし、
ツールを `C:\dfsc_tools` に展開し(済みなら飛ばす。やり直すときは末尾に ` fresh`)、項目 1・3・4・5 と、項目 2 の置き場の確認を順に実行し(ゲームが都市を読むかは手で確かめる)、
結果を `C:\dfsc_tools_results\<日時>\`(と、共有の `results\tools-<日時>\`)に書く。
途中で聞かれるのは 2 つだけ: 項目 4 で「Godot を起動して Enter」「Godot を閉じて Enter」、項目 5 で「ブラウザが開いたか(y/n)」。
**項目 4 は、Godot(ゲームかエディタ)を、手元で起動して閉じる必要がある**(Remmina 接続中でもよい)。無ければ `s` で飛ばす。

---

以下は、手で 1 つずつ実行するときの参考(`go.bat` を使うなら読まなくてよい)。

## 1. 展開と環境

`setup-tools.bat` を、**ローカルへコピーして**実行する(cmd は `\\tsclient\...` を作業フォルダにできず、その場の実行は失敗する):

```powershell
New-Item -ItemType Directory -Force "C:\dfsc_work" | Out-Null
$S = "Microsoft.PowerShell.Core\FileSystem::\\tsclient\xfer\win-tools-kit"
Copy-Item "$S\setup-tools.bat" "C:\dfsc_work\setup-tools.bat"
Copy-Item "$S\edit-tools.zip" "C:\dfsc_work\edit-tools.zip"
C:\dfsc_work\setup-tools.bat
```

(一般ユーザーは、`C:\` の直下にファイルを作れない。フォルダは作れる。だから `C:\dfsc_work` を使う。)

各段階で `[1]`〜`[6]` が出る。`FAILED [n]` が出たら、その行を user に伝える。
`edit-tools.zip` を `C:\dfsc_tools` に展開し(既にあれば `C:\dfsc_tools_old_<日時>` に名前を変える。消さない)、
結果のフォルダ `C:\dfsc_tools_results\<日時>` を作る(場所は `C:\dfsc_tools_results\last.txt` にも書く)。
終わると、起動元で動きが変わる(バッチが、起動元を判別する):

- **PowerShell から実行したとき**: 新しい窓は開かない。表示される 2 行を、その PowerShell で実行する:
  ```powershell
  cd C:\dfsc_tools\daily-flight-tools
  $R = Get-Content C:\dfsc_tools_results\last.txt
  ```
- **cmd・ダブルクリックのとき**: ツールのフォルダで、新しいコマンドプロンプトが開く(環境変数 `R` = 結果のフォルダ)。`powershell` と打つと PowerShell になり、`$R = $env:R` で `$R` を作る。

窓を閉じたあとは、`$R = Get-Content C:\dfsc_tools_results\last.txt`(以降の手順の `$R`)。

**文字化け対策**: PowerShell でツールの出力をファイルへ(`*>`)にするときは、窓ごとに最初に 1 回 `[Console]::OutputEncoding = [System.Text.Encoding]::UTF8` を実行する(しないと、日本語が化ける。user の実機で確認済み)。

## 2. 実機の 5 項目(各結果を `$R\report.md` に。成功・失敗・出た文言)

1. **実際の Python で `tools.bat` が動く**: python.org か Python install manager で入れた Python(`py -3 --version`)で
   `.\tools.bat python --version`。`.venv` の作成・pip install が通ること。出力を `$R\env.txt` に。
2. **ゲームが、ツールで置いた都市を読む**: 遊ぶ用の zip を展開したフォルダ(無ければ user に聞く)で確かめる。
   先に `$env:FLIGHT_USERDATA = $null`(残っていると、こちらが優先されて `FLIGHT_PLAY` が無視される)。
   `$env:FLIGHT_PLAY = "<展開したフォルダ>"` を指定して、`.\tools.bat python tools\city_slots.py slots` が、そのフォルダの `userdata` を表示すること。
   次に、そのフォルダの `run.bat` でゲームを起動して、都市が出るかを見る。
3. **開発者モードなしの一般ユーザーで、コピーに切り替わる**: 設定の「開発者モード」が**オフ**で、管理者でない状態の PowerShell で、
   ライブラリに適当な都市(`city_slots.py` の自己検査が作るものでよい)を置いて `use` を実行し、「シンボリックリンクを作れないので、コピーに切り替える」の警告が出てコピーされること。
   (開発者モードがオンなら、その旨を書く。)
4. **Godot 起動中の `use` が止まる**: Godot(ゲームでもエディタでもよい)を起動したまま `.\tools.bat python tools\city_slots.py use <都市>` を実行 →
   「Godot が動いている」旨で止まること。Godot を閉じてから、もう一度で通ること。
5. **地図のページがブラウザで開く**: `.\tools.bat python tools\city.py <都市> plan` など、地図を出すコマンドで、既定のブラウザに地図が開くこと
   (開いた画面のスクリーンショットは不要。開いた・開かないだけ)。

## 3. 結果を渡す

```powershell
Copy-Item -Recurse "$R" "Microsoft.PowerShell.Core\FileSystem::\\tsclient\xfer\results\tools-$(Split-Path $R -Leaf)"
```
