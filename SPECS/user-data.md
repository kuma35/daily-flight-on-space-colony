# ユーザーデータ `user://ui.cfg`(2026-11-01)

メニュー(☰)で変える UI の設定。保存先は
`~/.local/share/godot/app_userdata/Daily Flight on Space Colony/ui.cfg`。
**リポジトリには入れない**(個人の設定で、アプリは `user://` のこ
こしか読まない。ユーザー指示 2026-11-01)。
読み書きは `scripts/ui_state.gd`(Autoload `UiState`)。品質設定の
`settings.cfg`(`GameSettings`)とは別のファイル。

```ini
[ui]

help_visible=true
messages_visible=true
game_mode=0
hud_color_preset=2
hud_units=0
airbrake_button=4
building_lights=true
building_detail=true
stick_feel=1
aircraft_visual="k_f16"
```

| キー | 型 | 範囲 | 既定 | 意味 |
|---|---|---|---|---|
| `help_visible` | bool | true / false | true | 操作説明を表示するか(2026-11-21 から保存。メニュー ☰「操作説明を表示」) |
| `messages_visible` | bool | true / false | true | 案内役のメッセージを表示するか(同上。☰「メッセージを表示」) |
| `game_mode` | int | 0〜3 | 0 | F-16 のモード(2026-11-21 から保存。0 通常飛行 / 1 エアレース / 2 射撃練習 / 3 対戦)。メニュー ✈ の F-16 の項目 |
| `target_button` | int | 0〜6 | 2 | 標的選択(R)のジョイスティックのボタン番号(`InputActions.set_target_button`。保存は 2026-11 以前から。表への記載漏れを 2026-11-21 に補った) |
| `hud_color_preset` | int | 0〜2 | 0 | F-16 の HUD の色。0 = 緑、1 = アンバー、2 = 赤(`HudF16.ColorPreset` の GREEN / AMBER / RED。CUSTOM(3)は保存しない) |
| `hud_units` | int | 0〜1 | 0 | F-16 の HUD の速度・高度の単位(2026-11-03)。0 = ノット(kt)・フィート(ft)(実機と同じ)、1 = km/h・メートル(m)(`HudF16.Units` の IMPERIAL / METRIC)。メニュー(☰)「HUD の単位」で切り替え。速度・高度テープの下に、主単位と括弧の中に別の単位の値を出す(`kt(432km/h)` `ft(300m)` / `km/h(233kt)` `m(984ft)`) |
| `building_lights` | bool | true / false | true | 夜の建物の灯り(自己発光)(2026-11-05)。メニュー(☰)「建物の灯り(夜)」で切り替え。false のときは発光なし(昼と同じ見た目) |
| `building_detail` | bool | true / false | true | 指定した建物(LOD2。倉敷の、地図で選んだ LOD2 の建物など)を、詳細な形・テクスチャで描くか(2026-11-09)。メニュー(☰)「建物の詳細(LOD2)」で切り替え。false のときは、従前どおり箱(重いときに戻す用)。見た目だけで、衝突判定は変わらない |
| `stick_feel` | int | 0〜3 | **1** | F-16 の**ジョイスティックの軸**の感度(2026-11-06。キーのランプには掛けない)。0 標準 / 1 やや低(既定。ジョイスティックの中央付近が敏感すぎる、というユーザーの指摘で標準から変更) / 2 低 / 3 最低。メニュー(☰)「操縦の感度」。出力 = 最大 × ((1 − expo) × x + expo × x³)。種類ごとの [expo, 最大] は `UiState.STICK_FEEL`: 0 = [0, 1]、1 = [0.5, 1]、2 = [0.7, 1]、3 = [0.85, 1]。最大は全部 1(全開の舵は変えない。下げると旋回の G・ロールレートが足りなくなる)。ピッチ・ロール・ペダルの軸に掛ける |
| `aircraft_visual` | string | 機体のフォルダ名 | `"k_f16"`(ユーザー指示 2026-11-20。項目が無いときだけ。「自作」を選ぶと空が保存され、空のまま) | 自機の外観のフォルダ名(2026-11-20。`user://models/<名前>/`。空 = 自作の粗いジェット機。フォルダが無ければ、既定の名前でも自作に戻る)。メニュー(☰)「自機の外観」(F-16 の場面だけ)で、`user://models/` の下のフォルダ一覧から選ぶ。名前は、パスの区切り・`.` 始まり・`:` を含まない(`AircraftVisual.is_valid_name`。不正な値は空に丸める)。フォルダが無くなっても、自作のジェット機へ戻るだけ(エラーにしない)。詳細は [自機の外観](SPECS/aircraft-visual.md) |
| `airbrake_button` | int | 0〜6 | 4 | エアブレーキのジョイスティックのボタン番号(`InputActions.set_airbrake_button`)。範囲 0〜6 はユーザー指定。キーは `H` 固定で、ここでは変えない |

- ファイルが無い・キーが無いときは既定値。範囲外の値は範囲内へ丸
  める(`clampi`)。壊れていて読めないときも既定値で始まる。
- 書くときは、メモリ上の全項目を毎回書き直
  す(`UiState._save()`)。片方だけ変えても、もう片方は消えない。
  保存に失敗したら警告を出す。
- 保存先は `UiState.cfg_path` で差し替えられる。検
  査(`input_actions_check`、`f16_scene_check`)は
  `user://ui_check.cfg` に差し替え、利用者の
  `ui.cfg` を触らない。
- 項目を足すときは `UiState` の変数・`set_*`・`_save()`・読み込
  み(`_ready`)に足し、この表にも書く。
- 操作説明・メッセージ・F-16 のモードは、2026-11-21(ユーザー指示)
  から保存する(終了しても覚える)。`ui.cfg` を消せば、全項目が既定値に戻る。

# ユーザーデータ `user://hidden_buildings.cfg`(2026-11-17)

メニュー(☰)「建物の表示・非表示を選ぶ」で非表示にした、地形の建物
(LOD1 の箱・LOD2)の記録。個人の設定なのでリポジトリに入れない。
読み書きは `scripts/hidden_buildings.gd`。

```ini
[kurashiki2]
count=2100
rows="12,34"
offsets="56:3.50:5,78:-1.00:6"
```

| キー | 意味 |
|---|---|
| 節名 | 地形のフォルダ名(`user://terrain/<名前>`) |
| `count` | そのときの建物の数(`buildings.f32` の行数)。今の数と違うと、その地形の記録は無視する(地形の作り直しで、行番号が変わるため。警告を出す) |
| `rows` | 非表示の行番号(カンマ区切り。昇順で保存する) |
| `offsets` | 底の高さの調節(2026-11-17)。「行番号:調節量 m:基準の番号」のカンマ区切り。調節量 > 0 は上げる。基準の番号は `ColonyProps.REF_NAMES`(0 中心 / 1 フットプリントの最低 / 2 平均 / 3 最高 / 4 周囲の平均 / 5 周囲の最高 / 6 手動)。`count` が合わないと、`rows` と同じく無視 |

- 切り替えのたびに、その地形の節だけ書き直す(他の地形は残す)。
  非表示も調節も空になったら節を消す(`save_land`。`save_rows` は調節を残す)。
- 書式の誤りがあるファイルは、上書きしない(保存に失敗して、非表示は元に戻る)。
- 検査は `HiddenBuildings.path` を一時ファイルに差し替える。
