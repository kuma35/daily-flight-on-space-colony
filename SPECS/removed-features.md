# 削除した機能(復活の手順つき)

削除した機能の記録。**復活は「コミット ID のこの部分を復活させろ」で足りる**ように、
削除の直前のコミットと、該当のコードの場所を書く。

## 開発用の被弾キー F9 / F10(2026-12-10 削除。user 指示)

- **何だったか**: 通常の飛行(F-16 の場面。debug ビルドのみ)で、F9 = 敵機のガン 1 発ぶん
  (設定 `enemy_gun_damage`、既定 3 %)、F10 = 敵機のミサイル 1 発ぶん
  (`enemy_missile_damage`、既定 30 %)の被弾を、自機に与える。被弾の演出
  (DMG の増加・赤フラッシュ・100 % で暗転 → 初期位置・0 %)を、敵機が入るまで試すためのキー。
- **削除した理由**: 敵機が入り(対戦モード)、不要になったため。
- **削除の直前のコミット**: `3c1a362`(このコミットのコードに、キーが残っている)。
- **復活の手順**: `git show 3c1a362:scripts/input_actions.gd` の `debug_hit_gun` / `debug_hit_missile`
  (2 行 + コメント。KEY_F9 / KEY_F10)と、`git show 3c1a362:scripts/f16_scene.gd` の
  `_unhandled_input` の `debug_hit_gun` / `debug_hit_missile` の分岐(4 行。`take_damage(_visual_scale("enemy_gun_damage"))` と
  `take_damage(_visual_scale("enemy_missile_damage"))`)を、同じ場所へ戻す。
  `take_damage`・設定 `enemy_gun_damage` / `enemy_missile_damage` は残してある(敵機の被弾に使う)。
- **注意**: F9 は、リプレイでは、円筒の遠景用だった(これも削除済み。`SPECS/replay.md`)。
  復活させるときは、キーが空いているかを `tools/checks/input_actions_check.gd` で確かめる。

## リプレイの演出の速さ(PageUp / PageDown。2026-12-10 削除。user 指示)

- **何だったか**: リプレイの編集中、PageUp / PageDown で、再生の速さ(スロー・早送り。0.25 / 0.5 / 1 / 2 / 4 倍)
  を、その時刻のキーの `speed` に記録した(0.4 秒かけて移る)。トラックに従う再生と、動画の書き出しに効いた。
  実効の進み = 編集用の速さ(↑↓。保存しない)× 演出の速さ。画面の CAM 行に「演出 x0.5」、
  F7 のキー一覧に「演出 x…」が出た。編集停止中(F11)は断った。
- **削除した理由**: 実装したが、使わなかったため(user)。
- **削除の直前のコミット**: `3c1a362`(このコミットのコードに、演出の速さが全部ある。段階 4 の未コミットの変更は含まない)。
- **復活の手順**(`git show 3c1a362:<ファイル>` で、該当の部分を戻す):
  - `scripts/input_actions.gd`: `replay_fx_slower`(KEY_PAGEDOWN)・`replay_fx_faster`(KEY_PAGEUP)。
    `tools/checks/input_actions_check.gd` の `SHARED_ACROSS_SCENES` に、`course_pitch_up` / `replay_fx_faster`・
    `course_pitch_down` / `replay_fx_slower` の 2 組(F-16 のスロットルと同じキー)。
  - `scripts/replay_camera_track.gd`: `FX_SPEEDS`、`set_speed()`。(`speed` の項目・`FX_MIN` / `FX_MAX`・
    `evaluate` の `speed` の補間は、互換のため残してある。)
  - `scripts/f16_scene.gd`: `_fx_speed_now()`、`_cam_fx_step()`、`_replay_physics` の
    `advance(delta * _fx_speed_now())`、`_replay_input` の 2 分岐、CAM 行の `fx_text`、
    ズームで足すキーの速さの引き継ぎ(`_cam_zoom_apply` 付近の `set_key(..., speed, spot)`)。ヘルプ文の「PgUp/PgDn = 演出の速さ」。
  - `scripts/replay_browser.gd`: キー一覧の「演出 x…」。
  - 検査: `replay_camera_check.gd` の `_test_fx_speed()`、`replay_scene_check.gd` の「演出の速さ」の節。
  - 文書: `README.md` の PageUp / PageDown の行、`SPECS/replay.md` の「速さは 2 種類」の節。

## リプレイの再生の速さ変更・巻き戻し(↑ ↓。2026-12-10 削除。user 指示)

- **何だったか**: リプレイ再生中の ↑ ↓ で、再生の速さを表(−4, −2, −1, −0.5, 0.25, 0.5, 1, 2, 4, 8 倍。負 = 巻き戻し)
  の隣へ移した。画面の最上段に「x0.5」のように速さが出た。端に着くと、再生の向きの端だけで止まった。
- **削除した理由**: 使わなかったため(user)。←→ の 5 秒送り・戻しと、Space の再生 / 停止の組み合わせで足りる。
- **削除の直前のコミット**: `3c1a362`。
- **復活の手順**(`git show 3c1a362:<ファイル>`):
  - `scripts/replay_player.gd`: `SPEEDS`・`DEFAULT_SPEED_INDEX`・`speed_index`・`speed()`・`faster()`・`slower()`、
    `advance` の `dt * speed()` と、端の止め方(速さの符号)、`toggle_play` の向きの扱い。
  - `scripts/input_actions.gd`: `replay_faster`(KEY_UP)・`replay_slower`(KEY_DOWN)。
    `tools/checks/input_actions_check.gd` の許可表に、`stick_push` / `replay_faster`・`stick_pull` / `replay_slower`。
  - `scripts/f16_scene.gd`: `_replay_input` の 2 分岐、`_update_replay_ui` の「x…」の表示、ヘルプ文と通知の「↑↓ 速さ」。
  - 検査: `replay_check.gd` の「巻き戻し」の節、`replay_scene_check.gd` の「↑ で速くなる」。

## キーの付け替えと名称(2026-12-10。user 指示。削除ではなく変更の記録)

- 自動でカメラを作る: `O` → **`R`**(Round の意味)。時間軸のラベル・CAM 行も「O」→「R」。
- 書き出しのイン点・アウト点: `9` / `0` → **`I` / `O`**。
- デブリーフィング(`8`)の名称 → **帯**(コードの名前 `replay_debrief`・`replay_debrief.gd` は変えない)。

## 時間の速さ(- / ^ キー。2026-12-10 削除。user 指示)

- **何だったか**: `-` で時間を遅く、`^`(US 配列の `=`)で速く、1・4・16・60 倍の 4 段階(`TimeState.SCALE_STEPS`)。
  時計の横に「x4」のように倍率が出た。リプレイ再生中は無効だった。
- **削除した理由**: 使っていないため(user)。
- **削除の直前のコミット**: `3c1a362`。
- **復活の手順**: `git show 3c1a362:scripts/input_actions.gd` の `time_slower`(KEY_MINUS)・`time_faster`(KEY_EQUAL)、
  `git show 3c1a362:scripts/time_state.gd` の `SCALE_STEPS`・`_scale_index`・`_shift_scale()`・`_unhandled_input` の 2 分岐、
  画面の操作説明 `scenes/help_ui*.tscn` の「- ^ 時間の速さ」。`time_scale` の変数と、時計の倍率の表示(`clock_ui.gd`)は、検査が使うので残してある。

## 室内の重力の切り替え(通常 / 低重力 / 無重力。2026-12-10 削除。user 指示)

- **何だったか**: ✈ メニューの「室内」(Alt+1)のページにあった「重力(室内)」の項目(通常重力 9.8 / 低重力 2.0 / 無重力 0 m/s²)。
  選ぶと、案内役がセリフを出した。キーは 2026-11-21 に廃止済みで、メニューだけが残っていた。
- **削除した理由**: 初期のテスト用で、今は必要ない(user)。重力の変更は不要。
  **無重力・低重力が要るときは、屋外の中心軸付近にロボットを置く**(屋外は回転で重力が決まる)。
- **削除の直前のコミット**: `3c1a362`。
- **復活の手順**: `git show 3c1a362:` の `scripts/gravity_state.gd`(`GravityMode`・`LOW_GRAVITY`・`ZERO_GRAVITY`・
  `current_mode`・`set_mode()`・`gravity_changed`)、`scripts/menu_ui.gd`(`gravity_option` と、その接続・選択)、
  `scenes/menu_ui.tscn`(`IndoorPage` / `GravityRow`)、`scripts/guide.gd`(`GRAVITY_LINES`・`_on_gravity_changed`)、
  `scripts/indoor_scene.gd` の `reset_to_start` の `set_mode(NORMAL)`、`tools/checks/room_check.gd` の `set_mode(ZERO)`。
  屋内(FIXED)の重力は、いまは 9.8 m/s² の定数(`gravity_vector`)。
