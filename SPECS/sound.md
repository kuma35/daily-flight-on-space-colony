# 効果音(2026-12-05。実装済み・user の実機確認待ち)

`SPECS/sound-handoff.md`(user が Gemini → Claude チャットで作った
作業指示書)を、このプロジェクトに合わせて改良したもの。

## Context

ゲームに音が 1 つも無い(`AudioStream` の使用 0 件、バス設定なし)。
user が Gemini → Claude チャットで作った作業指示書
`SPECS/sound-handoff.md` を、このプロジェクトの実情(機体定義は JSON、
リソースをインポートせず実行時に読む流儀、ゲームの MSL は IR / RDR の
2 種、P は静止ホールドで一時停止ではない、など)に合わせて直し、
実装できる計画にする。

user の決定(2026-12-05):
- 範囲に「脚・接地・墜落の音」「敵機の音(位置つき)」を加える。
  屋外のロボット・ビークル固有の音(足音・モーター)、エアブレーキ・
  フラップ専用の音は後回し(屋外でもゲームの GUN・MSL の音は鳴る)。
- 外部の録音は、まず使わない。全部 `tools/gen_sfx.py` で自作。
  差し替えの仕組み(同名のファイルがあれば優先)だけ作る。

## 元の指示書から変える点(理由つき)

1. **`.tres` の Resource をやめ、機体の JSON に `"sound"` を足す**。
   機体はすべて `data/aircraft/*.json`(`aircraft_spec.gd` が読む)で
   定義しており、ここに揃える。武器の音も、GUN の種類名だけを機体の
   JSON に書き、音の表は `scripts/sound_profiles.gd`(定数の辞書)に置く。
2. **WAV は Godot のインポートに頼らず、`AudioStreamWAV.load_from_file()`
   で実行時に読む**。このプロジェクトは `.import` を 1 つも追跡しておらず、
   遊ぶ用の zip は `git ls-files` の生ファイルから作る
   (`tools/pack_play_bundles.py` の `GAME_TARGETS`)。ループは
   `loop_mode` / `loop_begin` / `loop_end` を読み込み後に設定する。
3. **置き場所は `sounds/`(リポジトリ直下)**。生成物は自作(MIT)なので
   リポジトリに入れる。22050 Hz・モノラル・16 bit で、全体を数 MB 以内に。
   外部素材の差し替えは `user://sounds/<同名>.wav` を優先(機体モデルと
   同じ流儀。リポジトリに入れない)。`assets/sfx_raw/` は作らない。
4. **ミサイルは IR / RDR の 2 種**(AIM-9 だけではない)。
   シーカー音は `f16_missile.gd` の `Seeker { NONE, TRACK, LOCK }` に
   合わせる: TRACK = 低いうなり、LOCK = 高い音。IR と RDR で高さを変える。
5. **「一時停止」は P の静止ホールド(`TimeState.paused`)と、メニュー
   (`UiState.menu_open`)**。`get_tree().paused` は使っていない。
   ホールド中はループ音を止め、メニュー中は下げる。
6. **出典は既存の `CREDITS.md`(ゲーム内のクレジット画面と共通)へ 1 行**:
   「効果音: 自作(tools/gen_sfx.py)」。新しい CREDITS は作らない。
7. **調査・計画承認のタスク(元の 1・2)は済み**(この計画)。
   GDScript のみ・Godot 4.7.1・Python 3.12 + numpy(既存の requirements)。
8. 失速警報(F-16・F-4EJ のみ)・GUN の音の流用(F-16・F-4EJ・UH-1J は
   M61)は、元の指示書の user 決定のまま。

## 構成

| ファイル | 役目 |
|---|---|
| `tools/gen_sfx.py`(新) | numpy で全 WAV を `sounds/` に生成。乱数は種固定で再現可能。`--check` でループの継ぎ目(端の値と傾き)を検査 |
| `sounds/*.wav`(新) | 生成物 |
| `scripts/sound_manager.gd`(新、autoload `SoundManager`) | バス作成(コードで Master / Engine / Wind / Warning / Weapon / Explosion / UI)、WAV の読み込みとキャッシュ、`play_sfx(name)`、同時発音数の上限、ホールド・メニュー・音量の反映 |
| `scripts/aircraft_sound.gd`(新) | 自機の連続音(エンジン・AB・風切り・ロータ)と、脚・接地・墜落・失速ホーン。`F16Flight` の状態を**読むだけ** |
| `scripts/sound_profiles.gd`(新) | エンジン種別・GUN の種類 → WAV 名・ピッチ範囲の表 |
| `data/aircraft/*.json`(5 件) | `"sound": {"engine": "jet_f16", "afterburner": true, "stall_horn": true, "gun": "m61"}` など |
| `scripts/f16_scene.gd` | `AircraftSound` を作って毎フレーム状態を渡す。`reset_to_start()` で止める |
| `scripts/game_range.gd` | `step_fire` の gun の押下・解除 → GUN の開始・ループ・終了。ミサイル発射・`spawn_explosion`(大きさで小・大)・リング通過(`race_update`)で `SoundManager` を呼ぶ。屋外(`colony_scene.gd`)でも同じ経路で鳴る |
| `scripts/enemy_f16.gd` | `AudioStreamPlayer3D` のエンジン音(距離減衰)と、敵の GUN 発射音 |
| `scripts/ui_state.gd`・`scripts/menu_ui.gd`・`scenes/`(メニューの場面) | **F4 の音のメニューを新設**(user 指示 2026-12-05)。左上のアイコン列(☰ ✈ ✎)の右に、**スピーカーを横から見た絵**のアイコン(user 指示 2026-12-05。箱 + 開いたコーンの形。字のフォントに頼らず `_draw` の多角形で描き、HUD の色に合わせる)。中身は「効果音 全体」の ON/OFF と、種類ごとの ON/OFF のトグル: エンジン・風切り・ゲームの GUN・ゲームの MSL(シーカー・発射)・爆発・リング通過・失速ホーン・脚と接地・墜落・敵機・UI。`ui.cfg` に保存。全体 OFF のときは個別のトグルを薄くする(値は保つ)。種類はバス(またはプレーヤーの組)に対応させ、OFF はバスのミュート |
| `scripts/input_actions.gd` | `menu_sound`: [KEY_F4](F1〜F3 のメニューと同じ並び。F4 は空き) |
| `project.godot` | autoload に `SoundManager` を 1 行(**変更前に user に確認**) |
| `tools/pack_play_bundles.py` | `GAME_TARGETS` に `"sounds/"` |
| `tools/android/build_perf_apk.sh` | `include_filter` に `sounds/*.wav` |
| `CREDITS.md` | 効果音の 1 行 |
| `tools/checks/sound_check.gd`(新) | 下の確認 |
| `SPECS/sound.md`(新)・`SPEC.md` | この計画を仕様の章にする(`sound-handoff.md` は経緯として残す。user 決定 2026-12-05) |

## 生成する音(gen_sfx.py)

- エンジンのループ: `jet_f16`・`jet_f4ej`(音色を変える)・`ab`(アフターバーナーの重ね)・
  `radial_a6m`(空冷星型。爆発間隔のパルス列)・`v8_spad13`(液冷 V8。不規則さ)・
  `turbine_uh1j` + `rotor_uh1j`(ブレードスラップ。約 10.8 Hz = 324 rpm × 2 枚)
- `wind`(風切り。ノイズ + 帯域フィルタ)
- `seeker_track`・`seeker_lock`(IR / RDR はピッチで差をつける)
- `gun_m61_start/loop/end`・`gun_20mm_*`・`gun_77mm_*`(零戦は 20 mm と 7.7 mm を
  混ぜる 1 種でよい)・`gun_ww1_*`
- `missile_launch`・`explosion_small`・`explosion_large`
- `ring_pass`・`stall_horn`・`ui_click`・`ui_deny`
- `gear_move`(脚の出し入れ)・`touchdown`(タイヤ)・`skid_touch`(UH-1J)・`crash`

## 状態 → 音の対応(読み取る値)

- エンジン: `F16Flight.throttle`(コレクティブ兼用)→ `pitch_scale`・`volume_db` を
  `lerp` で平滑化。AB は `throttle > MIL_THROTTLE` かつ `afterburner` の機体だけ。
  ヘリはロータの回転(既存の `_rotor_spin` の値)で `rotor` の音量・ピッチ。
- 風切り: 対気速度の 2 乗に比例(上限あり)。エアブレーキ・脚・フラップの開度で少し強める。
- 失速ホーン: `stall_horn` の機体だけ。空中(`not wow`)で、速度 < 失速速度
  (`f16_scene.gd` の `stall_speed`)× 1.2。閾値は実機確認で調整。
- 脚: `gear_down` の変化(`gear_fixed` の機体は鳴らさない)。接地: `wow` が偽→真の
  瞬間、沈下速度で音量。墜落: `crashed` が真になった瞬間に `crash` + `explosion_large`、
  全ループ停止。
- 視点: 一人称と追尾視点で、エンジンの音量・こもり具合(Engine バスの
  ローパス)を変える。自機の音は 2D、敵機は 3D。

## 実装の順(段階ごとに check を回す)

1. `gen_sfx.py` と `sounds/`、`--check` が通る。
2. `SoundManager`(autoload)・バス・`play_sfx`・ホールド/メニュー。
   F4 の音のメニュー(全体・個別の ON/OFF、`ui.cfg`)。アイコン
   (スピーカーの横向きの絵)は、描画のチェックで PNG を見て確かめる。
3. 自機の連続音(5 機)と、失速ホーン・脚・接地・墜落。
4. ゲームの GUN(開始・ループ・終了。連打で破綻しない状態機械)・MSL(シーカー・発射)・
   爆発・リング通過。屋外のロボット・ビークルでも鳴ることを確認。
5. 敵機の 3D 音。
6. UI(クリック・拒否)。拒否は既存の「断る」箇所(例: 27 で U)から呼ぶ。
7. パッケージ(`pack_play_bundles.py`・Android の filter)・`CREDITS.md`・
   `SPECS/sound.md`・`pending-checks.md`(PC)・`pending-checks-android.md`。

## 確認

- `python3 tools/gen_sfx.py --check`: 全ファイルの再生成とループの継ぎ目。
- `godot4 --headless --path . --script res://tools/checks/sound_check.gd`(新):
  全 WAV が `load_from_file` で読める・ループ設定がある/5 機の JSON の `"sound"` が
  表にある/スロットル → ピッチが単調/GUN の押下・解除の高速の繰り返しで、
  解除後にプレーヤーが止まる/ホールド・墜落・`reset_to_start` でループが止まる/
  失速ホーンが F-16・F-4EJ だけ/ファイルが無くても落ちない/
  全体 OFF・個別 OFF で該当のバスがミュートされ、`ui.cfg` から戻る。
- 既存の `tools/checks/*.gd`(`f16_scene_check`・`air_start_check` など)と
  `tools/checks/standalone_check.sh` が通る。
- user の実機確認(PC。`pending-checks.md` にまとめて記入): 各機でスロットルの
  上下・視点切り替え・ゲームの GUN・MSL・リング・失速・着陸・墜落・P・
  F4 の音のメニュー(全体と個別の ON/OFF)。
- Android(SH-54D)の実機確認は最後に一括(`pending-checks-android.md`):
  音が出る・遅延・負荷。`sounds/` が APK に入っていること(`.gdignore` の要否は、
  ここで APK の中身を見て決める)。

## 後回し(記録)

- 屋外のロボットの足音・ビークルのモーター音、エアブレーキ・フラップ専用の音。
- 外部の CC0 録音への差し替え(仕組みだけ先に作る。素材探しの一覧 `SFX_WANTED` も後で)。
- F-16 の音声警告(いわゆる Betty)など、ホーン以外の警報。

## 実装の記録(2026-12-05)

計画からの違いと、実装で分かったこと。確認待ちは
`pending-checks.md`(PC)・`pending-checks-android.md`。

- **メニューを開いている間も、ループの音を一時停止**する(計画では
  「下げる」)。このゲームは、メニュー中に飛行が止まるため。P の静止
  も同じ。`SoundManager._process` が、グループ `sfx_loop` をまとめて
  止める。
- GUN の音の種類は `m61`・`a6m`(20 mm と 7.7 mm を混ぜた 1 種)・
  `ww1` の 3 つ。名前は `gun_<種類>_start / _loop / _end`。
- ゲームの MSL を撃てないとき(ロック前・積んでいない・撃ち尽くし)
  は、拒否の音(`ui_deny`)。自動着陸(U)を断るときも同じ
  (`_say_autoland(..., true)`)。
- 一人称のこもりは、エンジンのバスの低域通過(2500 Hz)。風切りは、
  追尾視点で少し大きく。
- F4 のアイコンは、`menu_ui.gd` の `SpeakerIcon`(`_draw` の多角形。
  箱 + コーン)。全体 OFF で赤い斜線。Android は ✎ を出さないので、
  ✎ の位置に置く。
- **`SoundManager` を名前で使うスクリプト(`game_range.gd`・
  `aircraft_sound.gd`・`menu_ui.gd`)を、`--script` の検査で
  `preload` すると、コンパイルに失敗する**(autoload の名前が決まる
  前にコンパイルされるため)。検査では、実行時に `load` する
  (`sound_check.gd`)。
- 生成した WAV は 30 件・約 1.7 MB(22050 Hz・モノラル・16 bit)。
  `tools/gen_sfx.py --check` で、作り直した結果が同じか・ループの
  継ぎ目に段差が無いかを確かめる。
- パッケージ: `pack_play_bundles.py`・`snapshot.sh`・
  `package_test_kit.sh` の対象に `sounds/`、Android の
  `include_filter` に `sounds/*.wav`。
- **書き出した版(Android の APK)には、生の WAV が入らない見込み**
  (`build_perf_apk.sh` の `--import` で `.import` ができ、取り込んだ
  版だけが入る。critic の指摘)。そのときは、取り込んだリソースを
  `ResourceLoader.load` で読み、複製してループを設定する
  (`SoundManager.stream`)。実機で鳴るかは未確認。
- critic の指摘で直した点: 屋外で OFF にしたとき(`clear()`)にシー
  カー・GUN のループが残る、撃ち始めの音の枠が使い回された後に別の
  音を止める、Android で F4 の枠が画面に収まらない(縦のスクロール)、
  位置つきの音の上限(`max_db` 12 dB)、地上の小さな跳ねで接地の音
  (0.5 秒以上の空中・沈下 0.3 m/s 以上のときだけ)。

### user の試聴の結果と、当面の扱い(2026-12-05)

- UI のクリック音は OK。リングの通過音は「もう少し低音で」→ 2 音
  を 1 オクターブ下げた(440 → 660 Hz)。**それ以外は NG**。
- 外部の素材を探した(CC0 の Freesound・OpenGameArt、効果音ラボ
  の規約)が、しっくりくるものが無く、**別途検討を続ける**(保留)。
  効果音ラボは、ゲームの効果音としての同梱・GitHub での公開は可だ
  が、**改変した音源の配布は禁止**(ループに切り出した版を同梱でき
  ない。元の MP3 のまま同梱し、加工は実行時にする必要がある)。CC
  ではない独自の規約で、MIT の対象外と明記が要る。
- そのため **F4 の効果音の全体の既定を OFF** にした
  (`UiState.SOUND_ON_DEFAULT`。user 指示)。ui.cfg に保存した値が
  あれば、そちらが優先。
