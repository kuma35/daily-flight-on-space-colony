# 機体の追加(F-4EJ・零戦・SPAD XIII・UH-1J。2026-11-30)

user 指示(2026-11-30): F-16 のほかに、日本で採用された機体を加える。
フライトモデルがある、または年代・性能から大雑把に模擬できるもの。
詳細な外観モデルつき。計画の全文は、当時の計画ファイルから要点だけ
ここに写した。

## 決定

- 機種(user 選択): ジェット戦闘機 = **F-4EJ**、第二次大戦の単葉機 =
  **零戦 A6M**、第一次大戦の複葉機 = **SPAD XIII**(陸軍 丙式一型)、
  回転翼機 = **UH-1J**。「レシプロ・回転翼は後回し」(2026-10-28)は解除。
- 段階: 0 共通化 → 1 F-4EJ → 2 零戦 → 3 SPAD → 4 UH-1J(ヘリは別の
  力学が要るので最後)。段階ごとに、実機確認とコミットを挟む。
- **メニュー**: ✈ の機体のトグルを横に広げ、F16 の右に追加の機種が続く。
  キーは Alt+5(F-4EJ)・Alt+6(零戦)・Alt+7(SPAD)・Alt+8(UH-1J)。
- **追加の機体の外観はオプション**(F-16 と違い、無くてもよい)。
  ライセンスが OK なら配布に同梱する。同梱できないものは、各自が
  ダウンロードして所定のフォルダへ置けば、AI なしで機械的に取り込める
  ようにする(`tools/models/import_model.py`。段階 1 で作る)。
- **選べる条件**: 飛行データ(`data/aircraft/<id>.json`)と外観
  (諸元の `visual` のフォルダに、`user://models/` のモデル)の**両方が
  揃った機体だけ**。どちらかが無ければ、トグルを薄く(disabled)し、
  Alt+数字も効かせない。検査は**起動時のみ**(`AircraftSpec.is_available_at_startup` が、最初の判定を覚える)。
- 空力は、根拠の強さを機体ごとに `AIRCRAFT.md` に記録する(数表 > 試験
  報告の性能値 > 公表の諸元からの推定)。OCR の数表は独立した標本照合を。

## 段階 0 の実装(2026-11-30。未コミット)

- `data/aircraft/f16.json`: F-16 の諸元。`scripts/aircraft_spec.gd` が読む
  (`load_spec`・`list_names`・`EXTRA`・`is_available`)。
- `F16Flight` の質量・慣性・推力・舵角・フラップ・脚の抗力・翼面積などを
  `const` から `var` にした(名前は同じ)。`Flight.new(physics, spec)` /
  `apply_spec(spec)` が、諸元のキー(変数名の小文字)で上書きする。
  F-16 の既定値は変数側に残り、`f16.json` と同じ値
  (`aircraft_spec_check.gd` が照合)。
- 飛行の場面は `SceneRouter.aircraft_type` の機種で開く
  (`f16_scene.gd` の `aircraft_type`)。メニューは `VEHICLE_EXTRA0 = 4` 以降
  を追加の機種に割り当てる。
- 検査: `aircraft_spec_check`(諸元・選べる条件)、`menu_keyboard_check`
  (データ無しの機種のトグルが薄い・Alt+5 が効かない)。既存 21 本は、
  改修前と同じ結果(時間・行番号のみ差)。

## 段階 0 の残り(未実装)

- 脚(`f16_gear.gd` の `WHEELS` など)・FCS(`f16_fcs.gd`)・開始の
  トリム(`f16_scene.gd` の `START_*`)・自動着陸の諸元化。
- 式型の空力(`aero_simple.gd`)、プロペラ推力、尾輪式、FCS の型の選択。
- `ui.cfg` に最後に乗った機種を保存するか。

## 段階 1: F-4EJ の調査(2026-11-30)

**空力データ**(一次資料の探索。F-16 の TP-1538 のような機体全体の数表は、見つからない):

- Heffley & Jewell, "Aircraft Handling Qualities Data", NASA CR-2144
  (1972。NTRS 19730003312): **F-4C** の質量・慣性・次元つきの微係数・
  操舵の特性を、10 の飛行条件(進入を含む)で載せる。機体の数表
  ではなく、線形の微係数。本文は未読(次の作業)。
- NASA TN D-7721(Coe・Newsom, 1974): F-4 の模型の、高迎角の
  ヨー微係数(風洞)。
- AEDC-TR-74-75: F-4C の外部搭載物の影響(縦の安定)。
- → 方針: 式型の空力(`aero_simple.gd`)を、CR-2144 の微係数と
  公表の諸元・性能(失速速度・最大速度)で合わせる。根拠の強さは
  「試験報告の線形微係数 + 推定」。

**外観モデル**(F-4EJ の塗装・仕様のものは、無料・再配布可で見つからない。
TurboSquid の F-4EJ 改は有償・編集用途のみ):

- "F4" by manilov.ap: CC BY 4.0、40.5k 三角形、2017、汎用(米軍系)。
  https://sketchfab.com/3d-models/f7d8189af9fb40db9b4968830aabe29e
- "McDonnell Douglas F-4 Phantom II" by andertan: CC BY 4.0、62.7k
  三角形、2024、汎用(米軍系)。
  https://sketchfab.com/3d-models/mcdonnell-douglas-f-4-phantom-ii-1ea38a66a59048529d27b24a570c5e07
- どちらも、形式(glTF か)・動翼の部品の分かれ方・テクスチャは、
  ページに書かれていない(ダウンロードして確かめる)。
