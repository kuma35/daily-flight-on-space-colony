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

## 段階 0 の残り(2026-11-30 に、F-4EJ に要る分は実装。零戦以降に要る分は未)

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

## 段階 1: F-4EJ の実装(2026-11-30。未コミット)

- **外観**: manilov.ap の "F4"(CC BY 4.0)。取り込みは `tools/models/import_model.py f4ej`(元の zip は `user://model_sources/f4ej/`。手順は `data/aircraft/models/f4ej.json`。sha256 の照合・安全な展開・`rig.json` と `credit.txt` の生成)。対応表 `data/aircraft/rigs/f4ej.json`(向き yaw_deg 236.7・脚 20 ノード)。動翼は動かさない。全長 19.2 m に合わせる(`create_rigged(name, length)`)。
- **飛行**: `data/aircraft/f4ej.json`(諸元・車輪・硬い点・開始の釣り合い・FCS の上限)。空力は式型 `aero_simple.gd`(`"aero": "simple"`)。`F16Flight` の車輪・硬い点・開始の釣り合い・失速の CL も var 化(`wheels`・`hard_points`・`START_*`・`STALL_CL_MAX`)。FCS は `apply_spec`(荷重・迎角・ロールレート・水平尾翼の速度の上限)。
- 開始の釣り合いは `tools/checks/aircraft_trim.gd`(`AC=<id>`)で求める(F-16 の値を再現することを確認)。
- **選べる条件**: 諸元の json と外観(`visual` のモデル)が揃った機種だけ(`AircraftSpec.is_available_at_startup`)。F-4EJ は揃っている(Alt+5)。
- **配布**: `pack_release_data.py` が、ライセンスが再配布を許す(CC BY など)外観を `model-f4ej.zip` にし、遊ぶ用の zip(full・lite)に同梱する。
- **検査**: `aircraft_flight_check`(手放し・全引き・ロール・失速)、`menu_keyboard_check`(Alt+5 で F-4EJ の場面・質量)。`f16_ground_check` は `AC=f4ej` で諸元を差し替えて実行できる。
- **制限**: 空力は推定(`AIRCRAFT.md`)。スピンワード(09)の離陸は不可。自動着陸は 36 / 18 で可(2026-12-19。下の「自動着陸の機種対応」)。F-4EJ のモデルは米軍仕様の汎用 F-4。HUD は F-16 のまま。
- **HUD の着陸の表示(2026-11-30。user の質問)**: VS の許容帯は、接地の沈下速度の上限(既定 4.5 m/s・緩和 6.0 m/s)で、**機種ごとの諸元 `hard_landing_sink`・`hard_landing_sink_relaxed`**(user 指摘: 空母に着艦する海軍機は大きな値でよい)。F-4EJ は既定のまま。**AOA の進入の帯は機種ごと**(諸元の `aoa_band_low/high`。F-16 は従来の 11〜15°。F-4EJ は、このモデルで進入速度(約 75 m/s = 1.3 Vs・脚・フラップ最大)の迎角が約 8.3° なので 6.5〜10.5°)。進入の迎角は `LAND=1 V=75 AC=f4ej` の `aircraft_trim.gd` で求める。
- **既知の制限(critic の指摘 2026-11-30)**: 「最終進入から」の出発の速度・スロットル(`FINAL_START_*`)は F-16 の値のまま(F-4EJ では進入速度を保てないことがある。手動で調整)。車輪の定数(ストローク・底づき・ロールの抑え・前輪の舵角)は F-16 のまま。対戦モードの敵機は F-16 で、自機が F-4EJ のときは、敵用に F-16 の FCS を別に作る。`aircraft_flight_check` は、対戦・離陸を見ない(離陸は `AC=f4ej` で `f16_ground_check` を手動で)。

## 段階 2: 零戦 A6M の調査(2026-11-30。未実装)

**外観モデルの候補**(ページで確認した範囲。形式・部品の分かれ方は、ダウンロードして確かめる):

- **A: "A6m3" by manilov.ap** — CC BY 4.0、24.3k 三角形、2017-01。F4(同じ作者・同じ書き出しの形)なので、`import_model.py` と対応表の作り方がそのまま使える見込み。型式は A6M3(32 型。翼端が切れた型)。https://sketchfab.com/3d-models/a6m3-5db42f9a1fda4c5492561b61f87a9058
- **B: "Mitsubishi A6M5 Zero" by Ivon852** — **CC BY-SA 4.0**(同じ条件での配布が条件。改変したモデルも CC BY-SA で配る)、14.3k 三角形、2021-10、Blockbench の低ポリ(部品が分かれている可能性が高い)。A6M5(52 型)。https://sketchfab.com/3d-models/mitsubishi-a6m5-zero-70e4bfd962ee443aafba30af8b4e6637
- C: "HighPoly Mitsubishi A6M Zero" by DrastrArt — 454.1k 三角形(重すぎる)、ライセンス・ダウンロードの表示なし。**対象外**。
- CGTrader の無料品("Low Poly A6M2 Zero" ほか)は、マーケットの独自ライセンス(CC ではない)。**同梱しない**(各自の取得なら可だが、規約を読む)。

**飛行データの候補**:

- FlightGear の A6M2(GPLv2+、JSBSim・YASim の飛行モデルあり)。wiki は 403 で読めなかった。FGAddon(GPL)に空力のパラメータがあるはず。**GPL の数値の流用は、出典を明記すれば可**だが、そのモデルの空力の根拠も推定の可能性がある(読んで確かめる)。
- 米軍による捕獲機(アクタン・ゼロ)の試験の報告(1942-43)に、失速・速度・上昇率の性能値がある(原文の入手は未確認)。
- 公表の諸元(栄 12 型 940 hp・翼面積 22.4 m²・翼幅 12.0 m・全長 9.06 m・自重 1,680 kg・全備 約 2,400 kg・最高速度 約 530 km/h)で、式型の空力と、プロペラの推力(出力 × 効率 ÷ 速度)を合わせる。

## 段階 2: 零戦 A6M の実装(2026-11-30)

- **外観**: manilov.ap の "A6m3"(CC BY 4.0)。`import_model.py a6m`。機首は -Z・向きの補正なし。方向舵だけ動く。プロペラは円盤(回さない)。主脚が無い(尾輪だけ出し入れ)。
- **飛行**: `data/aircraft/a6m.json`。プロペラ推力(`prop_power`・`prop_eta`・`prop_static`・`prop_torque`)・開始の速さ(`start_speed` 100 m/s)・直結の FCS(`"fcs": "direct"`。自動トリム・荷重の自動の戻し・高速の舵の絞り `direct_vref`)・尾輪式の脚(`wheels` の並びは、尾輪・主脚)。検査は `aircraft_flight_check`(直結用の判定を含む)。
- 検査の補助: `f16_ground_check` に、F-16 以外の離陸の操縦(諸元の `test_v_rot`・`test_pitch_deg`。翼を水平に保つ・離地後はピッチを保つ)を足した。
- 制限: 着陸の検査は、尾輪式の軟着陸(ブレーキなし)だけ(`f16_ground_check`)。ほかは F-16 用の手順(AC=a6m では NG が出る)。自動着陸は 36 / 18 で可(2026-12-19)。HUD は F-16 のまま(ジェット機の表示)。

## 元データの保存場所(2026-11-30)

user がダウンロードした元の zip は、リポジトリの外 `~/work/daily-flight-on-space-colony-data/aircraft-sources/` に、内容が分かるサブフォルダ名で保存した(外観のモデル 4 件 = 使用 2・候補 2、FlightGear の飛行モデル 3 件(A6M2・F-4・F-16)= 参考)。一覧・sha256・取得元・フォルダ名の読み方は、同じフォルダの `README.txt`。ゲームに取り込むときは `user://model_sources/<id>/` へ置いて `import_model.py <id>`。

- **FlightGear の F-16(JSBSim。GPLv2。2026-11-30 に保存。450 MB)**: 空力の出典は、このゲームと同じ NASA TP-1538 と、**高迎角(50° 以上)の NASA TN D-8176**。ファイル中に「TP-1538 の前縁フラップの向きは、文書の誤りだと思う」というコメントがある(`jsb-aerodynamics-block15.xml`)。**使い道(2026-11-30 実施。`AIRCRAFT.md` 末尾)**: (1) 文字認識の表を、この数表で独立に読み合わせ、食い違った 367 セルを PDF の画像で確認して直した(333 セルを変更)、(2) 前縁フラップの向き: 報告書どおりで変更なし、(3) 迎角 50° 以上: TP-1538 の表に含まれていて、TN D-8176 は不要。


## 段階 3: SPAD XIII の実装(2026-12-01。進行中)

- **飛行**: `data/aircraft/spad13.json`(完了。根拠は `AIRCRAFT.md`)。固定脚(`gear_fixed`。`f16_flight.gd`・`f16_scene.gd` の G の処理)・フラップ無し(0 割り防止)。検査は、`aircraft_spec_check`・`aircraft_flight_check` が通った。`f16_ground_check`(AC=spad13)は、F-16 前提の数値の NG と、全引きのまま離地すると失速して墜落する NG が出る(複葉機として許容。`AIRCRAFT.md`)。
- **外観**: mgg8「SPAD S.XIII C.1」(CC0・132k 面)に決めた(2026-12-01。Flying Circus はデフォルメで不採用)。`data/aircraft/models/spad13.json`・`rigs/spad13.json`(yaw 180。舵面なし)。車輪・プロペラ・尾橇は胴体に含まれる。諸元の `visual_offset`(重心 = 外観の中心の前 1.5 m)と、車輪・硬い点は、外観の実測から(物理の尾橇の接地点は、機首上げ約 7° の 3 点姿勢になるよう、橇の先端より高くした。外観は、車輪と橇の先端が水平な姿勢で作られているので、地上では、主脚の接地点まわりに機首を下げて、外観を水平に見せる(諸元の `ground_visual_level`。`f16_scene.gd` の `_update_view`)。FlightGear の外観(.ac・GPLv2)は使わない。
- 外観を取り込むと(`import_model.py spad13`)、メニューの SPAD XIII が選べる(Alt+7)。

## 段階 4: UH-1J の実装(2026-12-02。進行中)

- **飛行**: `data/aircraft/uh1j.json`。ヘリ用の自作の式(`F16Flight._evaluate_heli`。諸元の `rotor_radius` > 0 で有効。空力の表・プロペラ推力の代わり)。操縦は `"fcs": "heli"`(`F16FCS._update_heli`)。コレクティブ = スロットル(キー [ ] とレバー)。HUD は `"hud": "heli"`(FPM・Mach・AOA・失速速度・ILS を出さない。THR → COL)。固定脚(`gear_fixed`)= スキッド(`mu_skid` で滑る摩擦)。根拠は `AIRCRAFT.md`。
- **操縦の補助**: ✈ メニューの UH-1J のページのチェック(`UiState.heli_assist`。既定 on)。on = スティックが姿勢の指令・ペダルが回頭レートの指令・反トルクは自動。off = サイクリック・テールロータを直接(user 決定 2026-12-02)。
- **外観**: manilov.ap の「Uh1」(CC BY・約 26k 面)に決めた。mgg8 の Bell UH-1H(CC0)は、ロータが胴体のメッシュに含まれるので不採用。`rigs/uh1j.json`(yaw 180。元の羽根 4 つを隠す)。回る羽根は諸元の `rotors`(主ロータ = 上向きの軸・テールロータ = 右向きの軸。`AircraftVisual.add_rotor`)。地上でコレクティブ 0 のときは、ゆっくり回って羽根が見える。それ以外は、速く回って、半透明の円盤が出る。
- **出発**: 最終進入からの出発(36F など)は、ヘリでは使わない(空中・滑走路の出発は使える)。


## 空中の出発の速さ(2026-12-03)

- F-16 以外は、空中の出発を機種に合わせる(`f16_scene.gd` の
  `_type_air_start_speed`・`_apply_air_trim`)。固定翼機は、その
  地点で水平飛行できる最低限の速さ(1 G の失速速度の 1.2 倍。
  フラップ 0・脚は上げ)で、迎角・推力・トリムを釣り合いで解く。
  ヘリは、その場のホバー(推力 = その地点の重さ)。`dev.cfg` の
  速さは F-16 だけに効く(ヘリが 150 m/s で始まり、減速し続けた
  のが発端。user 報告)。
- 解いた釣り合いは、機種・出発の地点と向きをキーにキャッシュする
  (`_air_trim_cache`。static なので、機種の切り替えで場面を作り
  直しても、ふつうは残る。屋外を経て空に戻っても、1 回解き直す
  だけ)。実行中に諸元の json を書き換えても古い解が残るので、
  諸元を調整するときは再起動する。再スタートのたびの計算
  (PC で約 8 ms)を、2 回目から省く(約 1 ms。user 指摘
  2026-12-03)。ヘリは軽いのでキャッシュしない。
- 検査: `tools/checks/air_start_check.gd`(headless。F-4EJ・零戦・
  SPAD XIII・UH-1J で場面を作り、空中から出発する。速さ・ピッチ・
  スロットル・脚とフラップ、2 回目の出発(キャッシュ)が同じこと、
  手放し 8 秒で高度 ±15 m 以内)。`f16_scene_check` は F-16 だけ
  なので、この分岐を通らない(critic の指摘 2026-12-03)。
- **保留(user 決定 2026-12-03。記録だけ、今は直さない)**: 直結の
  機体(零戦・SPAD XIII)の自動トリム(`f16_fcs.gd` の
  `_auto_trim`)は、速さに追従してトリムを動かし、経路角を保つ。
  そのため低速では、速さの安定が無くなり、機首下げへ発散する
  (手放しで SPAD XIII は約 12 秒で機首が下がり始め、30 秒で
  230 m 落ちる)。目標の迎角の計算に、尾翼の揚力・推力の成分を
  足しても、良くならなかった(試して戻した)。直すなら、速さの
  安定を残す形(例: 目標を出発時の速さに固定する・追従を遅く
  する)を検討する。


## 自動着陸の機種対応(2026-12-19 user 要望)

- **F-4EJ・零戦・SPAD XIII**: ILS 36 / 18 の自動着陸(U)。`f16_autoland.gd` を、機体(`reset(thr, f, direct, v_base)`)の値で動かす。進入速度 = 着陸形態(フラップ最大)の 1 G の失速速度 × 1.35(F-16 は従来の 80 m/s)。フレア高度 = 進入速度 × 0.175。
- **直結の FCS(零戦・SPAD)**: 操縦桿 = 舵角なので、縦・横にレート(ピッチ・ロール)の減衰を足したゲイン(`D_K_*`)。
- **尾輪式(零戦・SPAD)**: 地上は機首上げの 3 点姿勢(零戦 約 10.3°・SPAD 約 7.0°。`ground_pitch_deg`)。フレアで機首を 3 点姿勢へ寄せ(`TAIL_FLARE_K`)、接地後も 3 点姿勢の角度を保つ。ブレーキは遅くなってから・上限 0.5(前のめりを避ける)。ブレーキの無い機体・エアブレーキの無い機体は、諸元(`WHEEL_BRAKE`・`AIRBRAKE_CD`)で見る。
- **UH-1J**(新規 `heli_autoland.gd`): ILS を使わず、**2 本の滑走路の交差点**(`Airport.crossing()`)へ。着陸帯に正対し、**進入角 9° のパス**を保って、なめらかに減速し、地上ホバー(重心 3 m)から接地(垂直降下はしない。user 指示: オートローテーションの安全・セットリング・ウィズ・パワーの回避)。低速(10 m/s 未満)は降下速度の上限 1.5 m/s。開始は着陸帯の 300 m〜5 km 以内・進入角 15° 以内の高さ。体感の重力が小さい向きは、減速を弱めて早く始める。**仮の値**(`GLIDE_DEG`・`V_CRUISE`・`A_DEC` など)は user の実機確認で直す。
- 検査: `autoland_check.gd`・`autoland_matrix_check.gd`(環境変数 `AC=f4ej|a6m|spad13`)・`heli_autoland_check.gd`。
- **接地の直前の姿勢合わせ**(2026-12-19 user 要望。コリオリを打ち消すバンクのまま降りるが、最後だけ両輪を同時に接地させる): 電波高度が「車輪の高さ + 1.2 m」以下の間、バンクを 0°・機首を滑走路の向きへ、姿勢を直接補間する(`f16_autoland.gd` の `align_attitude`。時定数 約 0.12 s。ピッチ角・速度ベクトルは変えない。ロール・ヨーの角速度も 0 へ寄せ、自動着陸のロール入力は 0)。`f16_scene.gd` の `_step_autoland` から呼ぶ。headless 試験(`autoland_check.gd`): 左右の主脚の接地の時刻差 約 0.2 s → 0.00〜0.02 s、接地のバンク 約 ±4〜14° → 0.5° 以下(F-16・F-4EJ・零戦・SPAD。`NOALIGN=1` で、合わせ無しと比べられる)。ヘリは対象外。
- **針路の係数の速さ補正**(2026-12-19): 旋回率は g / 速さ × バンクなので、遅い機体(SPAD 約 30 m/s)は、F-16 と同じ `K_HDG` だと、針路 → バンクの制御が強すぎて、バンクが左右に振れ続けた(user 報告)。`K_HDG` を `min(1, v_基準 / 80)` 倍にして収まった。行列試験は、F-16・零戦 90/90、SPAD 89/90(初期バンク −34°・低さ −35 m の極端な 1 件が、ハードランディング)。
- **UH-1J の最終進入からの出発**(2026-12-19): メニューの「最終進入 36 / 18 / 27」を UH-1J で選ぶと、2 本の滑走路の交差点の 1.5 km 手前・仰角 7°・25 m/s(進入の向きへ)から始まる(`f16_scene.gd` の `_heli_final_start`)。U で、ヘリの自動着陸(`HeliAutoland`)をすぐ体験できる。

