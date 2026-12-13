# GitHub リポジトリの公開の検討(2026-11-17)

**2026-11-29: 公開(PUBLIC)にした(ユーザーの指示。末尾の監査を参照)。**
以下の「決定(2026-11-17)」は、当時の記録。

**決定(2026-11-17 ユーザー): 公開は今は見送る。もっと作り込
んでから再検討する。** この章は、検討の記録(案の比較・推奨・
公開前の手順)。再検討のときは、ここから始める。

## 状況(2026-11-17 に調べた事実)

- `kuma35/daily-flight-on-space-colony` は**非公開**(2026-11-13
  に push)。129 コミット、作者・コミッターは noreply の 1 人、
  パックは 4.6 MiB。
- 履歴に**バイナリは 1 件も無い**(モデル・画像・点群・格子を一
  度も入れていない)。最大の blob は `tools/gsi/provenance.sqlite`
  (約 1.4 MB)。秘密情報の形(トークン・鍵・パスワード)も無い。
- 11-13 に、履歴のメール・ホームの絶対パス・`Claude-Session` を
  消した。そのあとに入った軽微なもの(ログに貼ったシェルのプロン
  プトのユーザー名、`/tmp/claude-…` のパス、`handoff.md` の説明
  文)は、2026-11-17 に作業ツリーから直した(履歴には残る。通常
  のコミットで直すだけにした)。
- PLATEAU 由来のデータ(格子・写真・建物の表・LOD2)は、リポジ
  トリに無い(別管理)。公開しても、ゲームは「データ無し」で起
  動し、`tools/` で作る(README に書いてある)。
- 出典・ライセンスは整備済み: `CREDITS.md`(PLATEAU 8 データ
  セット、基盤地図情報、静岡県の点群、地理院タイル)、`LICENSE`
  (MIT)、`AIRCRAFT.md`(使用モデルの出典の台帳。いまは使用モデ
  ルなし)、NASA TP-1538 のデータ(`data/f16_aero/`。米国政府
  資料)。問い合わせの記録は `INQUIRY-LICENSE.md`。
- 内部の作業文書(`CLAUDE.md`・`SPEC.md`・`SPECS/`・
  `INQUIRY-LICENSE.md`)が入っている。個人の連絡先は無い。

## 案の比較

**案 1: 非公開と公開を別々に作る(非公開から公開へ出す)**
- 全履歴の「クローン」は、履歴ごと公開で、案 2 と同じ。意味があ
  るのは、公開側へ**選んだものだけ**を出す形(許可リストの書き
  出し)。
- 利点: 内部文書・作業の経緯を非公開に保てる。許可リストで中身
  が決まるので、うっかり混ざらない。
- 欠点: 2 つのリポジトリの同期が続く(書き出しのスクリプトと、
  公開のたびの手順)。履歴を絞った複製は、フォークと相性が悪い。
  貢献が一方通行になる。公開側だけの修正が、ずれる。
- 向く場合: 内部文書を見せたくない・経緯を隠したいとき。その場
  合は、公開側を**履歴なしの新しいリポジトリ**にして、書き出しで
  更新する。

**案 2: 今の非公開をそのまま公開にする**
- 利点: 最も簡単。履歴・課題・経緯がそのまま残り、貢献も受けや
  すい。ライセンス調査の記録(`INQUIRY-LICENSE.md`)を見せるこ
  とが、データの扱いの透明性になる。履歴は小さく、バイナリ・秘
  密情報が無く、リスクは低い。ゲームの追加データを Releases で
  配る方針(`INQUIRY-LICENSE.md` §6.3)には、**匿名でダウンロード
  できる**公開リポジトリが都合がよい(非公開の Releases は認証が
  要る)。
- 欠点: 履歴の全部が永久に公開される(キャッシュ・フォークで消
  せない)。内部の運用文書も出る。公開後に見つかった問題は、取り
  返しにくい。

**案 3: データの配布用リポジトリだけを公開する**
- Releases の都市別 zip・manifest・出典の文だけを置く公開リポジ
  トリを作る。コードのリポジトリは非公開のままでもよい。
- 利点: データの配布を先に始められる。コードの公開と切り離せる。
- 欠点: コードが非公開だと、利用者は遊べない。結局、コードも公開
  する段階が来る。

**案 4: 案 2 + 公開前の整理 + 段階的な公開**
- 案 2 を取り、公開前に整理する(下の手順)。README・クレジット・
  Releases の準備が整ってから公開する。個人の運用部分(`CLAUDE.md`
  など)は、必要なら整理して README から案内する。

## 推奨

**案 2(必要なら案 4 の整理を付ける)**。履歴にバイナリ・秘密情報
が無く、個人情報の整理も済んでいて、リスクが小さい。データを
Releases で配る方針に、公開リポジトリが要る。2 つのリポジトリの
同期の手間と、貢献の分断を避けられる。内部文書を見せたくないとき
だけ、案 1。

## 公開の前にやること(再検討のとき)

公開の切り替えそのものは、**ユーザーの指示で**行う。

1. 履歴と作業ツリーの最終監査(読み取り): 秘密情報・個人情報
   (ユーザー名・ホスト名・一時フォルダのパス)・第三者の素材・大
   きなファイル。見つけたものは、通常のコミットで直すか、履歴を書
   き換えるか、ユーザーが決める。
2. README を公開向けに整える: 概要・動かし方・**データの入手**
   (`tools/` で作る、または Releases の都市別 zip)・ライセンス
   (MIT)・出典(`CREDITS.md`)・開発中の注意・貢献の方針。
3. 出典・ライセンスの最終確認: `CREDITS.md` の全項目、`LICENSE`、
   NASA データの注記、Godot のライセンス(クレジット画面)。
   `credits_check` で検査。
4. リポジトリの設定(公開の直前): Issues(有効のまま)・Wiki(無
   効のまま)・Discussions・Actions(使っていない)・既定ブランチ
   の名前(`flight-in-colony` か `main`)・説明文とトピック・
   Secret scanning の有効化。
5. Releases の準備(別の作業): 都市別 zip・manifest の形式
   (`INQUIRY-LICENSE.md` §6.3)。公開のあとでもよい。
6. 公開(public への切り替え): `gh repo edit --visibility public`
   または GitHub の設定画面。切り替え後は、元に戻しても、キャッ
   シュ・フォークは消えない。

## 検証(公開の前)

- 履歴全体の検索(秘密情報・ユーザー名・パス・メール)が 0 件。
- `credits_check`・`city.py <都市> check`・
  `tools/checks/standalone_check.sh` が OK。
- 別の場所へ `git clone` して、README の手順(データ無しの起動)
  が動く。


## 配布データ(2026-11-27)

`tools/pack_release_data.py` が、枠の都市(A)・+ ツール(B)・個別の都市を、zip と `manifest.json`・`SHA256SUMS` にする。出典を作れないデータは詰めない。機体モデル k_f16 は、CC BY 4.0 の表示つきで同梱(user の決定)。GitHub Releases への登録と、リポジトリを public にするのは、user の指示で別に行う。README.md は、日本語(2026-11-27)。

### 遊ぶ用の zip(2026-11-29)

`tools/pack_play_bundles.py` が、**遊ぶだけの人向けの zip 6 種**(full / lite × Linux / Windows / Godot なし)を、データ zip・`edit-tools.zip`
と同じ出力先(`~/work/daily-flight-on-space-colony-releases/play-<版>/`。版は `YYYYMMDD-NN`)に作る。manifest.json と SHA256SUMS は、全部をまとめた 1 組。
- full = 地形(枠の 3 都市)+ 富士山 + k_f16。lite = k_f16 + 空港だけの平らな陸(`terrain/airport-only/`。地形なし = 平らなコロニー。full には `home.cfg`(ホームの既定)も入る。展開フォルダは `daily-flight-play-full-<版>` / `-lite-<版>`(2026-12-13 から。`<版>` = `YYYYMMDD-NN`(日付 + 連番)。Release のタグ `preview-<版>` と揃える。`--tag` を省略すると、`pack_play_bundles.py` が、今日の既存の最大の連番 + 1 を選ぶ(出力先の `play-<版>/`・git のタグ・origin のタグを見る)。`--print-tag` で、次の版だけ表示。作り直した zip を、前の展開を消さずに試せるように。user 指示。出力先の既定も `play-<版>/`。それ以前の版は版なし)。回線が細い・メモリが少ない PC 向け。user 指示)。
- Godot 4.7.1 同梱(Linux は ~/bin のもの、Windows は公式から取得して sha512 を照合。MIT ライセンス文を `godot/GODOT-LICENSE.txt` に同梱)と、同梱なし。
- full には、user の `lod2_colliders.cfg`(LOD2 の衝突判定の分割)と `hidden_buildings.cfg`(建物の非表示)の、同梱する地形(浜松・倉敷)の節だけも入る(2026-11-30。`user_cfg_entries`)。
- user:// は、zip の中の `userdata/` に置く(`run.sh` が XDG_DATA_HOME、`run.bat` が APPDATA を向ける)。`--compat` = 互換レンダラー(OpenGL。Vulkan が無い・古い GPU 向け)。
- **ゲーム本体に未コミットの変更があると、止まる**(Release は、コミットした状態から作る。試作は `ALLOW_DIRTY=1`)。
- **GitHub Release の置き場**: GitHub Release(prerelease)。当初は、リポジトリを非公開のままにして、ログインした user だけが取れる形だった(2026-11-29 user 決定)が、同じ日に公開にしたので、いまはログインなしで取れる。「Package」(GitHub Packages)は、zip には使わない。
- 実測(winston、F-16 の場面 40 秒): 既定の Vulkan で、full 最大 RSS 約 1.1 GB、lite 約 0.4 GB。`--compat`(OpenGL)で、約 0.9 GB / 0.4 GB。`--compat` は、起動・描画とも問題なし(zip から起動、描画は開発リポジトリで PNG を確認)。`run.bat` は、cmd.exe が日本語の Windows で CP932 として読むので、**ASCII だけ**(日本語を入れない)。**Windows 版・メモリ 4 GB の PC は、user が試す**(`pending-checks.md`)。
- **Release に載せる zip(2026-11-29 user 決定)**: 遊ぶ用 6 種 + `edit-tools.zip` + SHA256SUMS(載せるものだけにした版)。**個別のデータ zip(terrain-*・endcap-south・model-k_f16)は、載せない**(遊ぶ用に入っている。clone する人は、`play-full-nogodot.zip` の `userdata/` からコピー)。`manifest.json` も載せない(載せない zip を含むため)。
- **手順**(2026-12-05): push と Release の作成は、
  スキル `release-push`(`.claude/skills/release-push/SKILL.md`)。
  push だけは `push-only`。スキルは git に載せない
  (`.git/info/exclude`。開発用の PC だけにある)。

## 公開前の監査(2026-11-29。読み取りのみ)

**公開を止める問題は、見つからなかった**(k_f16 は user 了承済み)。181 コミット・作者は noreply の 1 人・pack 4.63 MiB。履歴のバイナリは `provenance.sqlite`(最大 3.4 MB)だけ。秘密情報の形は 0 件。作業ツリーにホームの絶対パス・個人メールは無い(履歴の 3 コミットのホームの絶対パスは、「`~` に直した」という記述の中だけ)。Release の zip(nogodot 2 種・edit-tools)にも、個人情報は無い。
user 決定(2026-11-29): 公開後のリポジトリ設定は、トピックを付ける(`godot`・`flight-simulator`・`space-colony`・`f-16`)・Secret scanning を有効にする・Issues は有効のまま・`SECURITY.md` と `CONTRIBUTING.md` は作らない。
残る判断(user): 履歴の `Claude-Session:`(36 件)を残すか。内部の運用文書・PC の呼び名(`winston`・`sevenstars`・`muratti`)が公開されてよいか。

## EU の製造物責任指令(PLD)の検討(2026-12-05。何もしない)

- 指令 (EU) 2024/2853。2026-12-08 より後に市場に出す製品に適用。
  ソフトウェアも製品に含む。
- **商業活動の外で開発・提供される無償の OSS は対象外**(第 2 条。
  前文 14: 公開リポジトリでの提供は「市場での提供」にあたらない)。
  このプロジェクト(MIT・無償・非営利・個人データを集めない)は
  これにあたる。
- 「EU では提供しない」の文言は足さない(user 決定)。理由: GitHub
  は地域で止められず実効性が薄い。PLD の責任は契約・表示で除けな
  い。
- **見直す条件**: 有償で売る(zip・ストア)/個人データと引き換え
  に提供(ログイン・利用統計の送信)/有料のサービスと結び付ける/
  寄付・スポンサーを始める(商業活動にあたるかは未調査)。
- 出典: EUR-Lex
  https://eur-lex.europa.eu/eli/dir/2024/2853/oj/eng 、
  IBA・CMS・Cleary Gottlieb の解説。法律の助言ではない。
