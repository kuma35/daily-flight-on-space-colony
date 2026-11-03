# FOR-ANDROID.md — Android 対応の調査結果

調査日: 2026-10-25
調査方法: Context7 (`/godotengine/godot-docs` の 4.7 ブランチ)
と、このリポジトリの現状確認。
出典の記載がない「判断」は、調査結果をもとにした私(Claude)の推測
であり、実機では未検証。

## 1. 結論

- **Godot 4.7 は Android へのエクスポートを公式にサポートしてい
  る。** 技術的には対応可能。
- 現在のプロジェクト設定は **Forward+**
  (`config/features=PackedStringArray("4.7", "Forward Plus")`)。
  Godot のドキュメントでは、Mobile レンダラーは「モバイルプラッ
  トフォームで既定」とされている。
  また Godot 4.4 以降は、Vulkan が使えない端末では
  Compatibility(OpenGL)に自動で切り替わる
  (`rendering/rendering_device/fallback_to_opengl3`
  で止められる)。
  つまり Forward+ のままでも Android では動きうるが、**見た目が
  意図と変わる**。
  明示的に Mobile か Compatibility を選んで確認する価値がある(実
  機での確認が必要)。
  (「Forward+ のままだと Android で動かない」という意味ではな
  い。既定の挙動は実機で未確認)
- 描画は、コードを読んだ範囲では Android 非対応の機
  能(VoxelGI、SDFGI、SSIL など)を使っていない。
  レンダラーの切り替え自体の障害は小さい見込み。
- **最大の作業は入力まわり**で、現状はキーボード・マウス前提。
  タッチ操作の設計が要る。
- テスト端末は SH-54D (Snapdragon 6 Gen 1) と BMSE A11PRO
  (Unisoc T7255)。§7 参照。

## 2. 環境構築(出典: Godot 4.7 ドキュメント)

- JDK 17 (OpenJDK)。エディタ設定の `Java SDK Path` に指定する。
- Android SDK。`platform-tools/adb` を含むディレクトリを
  `Android SDK Path` に指定する。
  Linux では、ディストリビューションのリポジトリ版は古いことが多
  いので使わない。
- `sdkmanager` で入れるコンポーネント(ドキュメントの例):
  `platform-tools`、`build-tools;35.0.1`、`platforms;android-35`、`cmdline-tools;latest`、
  `cmake;3.10.2.4988404`、`ndk;28.1.13356709`
- エクスポートテンプレートを入れる。
- **Gradle Build** を有効にするかどうかは、プラグインを使うかど
  うかで決まる。
  - 有効にすると、エクスポートのたびに Gradle が新しいテンプレー
    トを生成する。
  - 注意: Gradle ビルドでは、`_` で始まる**フォルダ**内のアセッ
    トは APK に入らない。
    (`_` で始まる*ファイル名*は問題ない)
  - 現状のプロジェクトにプラグインはない。まずは Gradle なしで試
    せる見込み。
- 署名:
  - デバッグ用はエディタが自動で扱う。
  - 配布(Google Play)用には release キーストアが必要。
    `keytool -v -genkey -keystore mygame.keystore -alias mygame -keyalg RSA -validity 10000`
    パスワードは英数字だけにする(ドキュメントの注意)。
  - 本プロジェクトは「フリー配布のみ」の方針なので、当面はデバッ
    グ署名か自前の署名で足りる。
- 実機への転送: ワンクリックデプロイが使える。
  USB デバッグを有効にした端末をつなぐと、デバッグ付きで書き出
  して実行する。
  複数台つないだ場合は選択を求められる。
- 同じパッケージ名で署名違いのアプリが端末に入っていると「Could
  not install to device.」になる。
  その場合は端末側のアプリを先に削除する。

## 3. レンダラーの選択

出典: Godot 4.7 `tutorials/rendering/renderers.rst` ほか。

| 項目 | Compatibility | Mobile | Forward+ (現状) |
|---|---|---|---|
| 描画ドライバ | OpenGL (ES 3.0) | Vulkan | Vulkan |
| 想定 | 古い・低性能な端末、最も広い対応範囲 | 新しいモバイル端末 | デスクトップ |
| 機能 | 2D と基本的な 3D | ほとんどの機能(モバイル HW の制約あり) | 全機能 |
| HDR | なし(トーンマップ済み sRGB で保持) | あり | あり |
| ReflectionProbe | メッシュあたり2個 | 8個 | 無制限 |
| VoxelGI / SDFGI / SSIL | 非対応 | 非対応 | 対応 |
| 描画の基本コスト | 低い(拡大時のコストは高い) | 中 | 最も高い |

追加の注意:
- Compatibility では、影つきのライトの扱いが違う。
  1パス目に影つき DirectionalLight3D を1灯まで描き、後続パスで影
  つき Omni/Spot を1灯ずつ描く。
  影つきライトは sRGB 空間でブレンドされるため、**見た目がデスク
  トップと変わる**。
- Compatibility では多くのポストプロセスが使えない。
- Mobile はタイルベースレンダリングの GPU に最適化されている。
- Android で Vulkan が使える端末なら **Mobile** を第一候補にす
  る(モバイルでの既定でもある)。
  新しいモバイル端末向けで、機能の制約が少ない。
- Vulkan 非対応の古い端末まで対象にするなら **Compatibility**。
  ただし見た目の再調整が要る。
- 現状のシーンのライトとフォグ:
  - `room.tscn`: `DirectionalLight3D` と `OmniLight3D`(どちらも
    `shadow_enabled = true`)、フォグ。
  - `colony.tscn`:
    `DirectionalLight3D`(`shadow_enabled = true`)とフォグ。
  - 影つきの Omni は `room.tscn` だけ。Compatibility にすると、
    屋内の影つき Omni と、屋外の影つき DirectionalLight の見た目
    が調整点になりそう。
- `project.godot` の `rendering/renderer/rendering_method` を
  `mobile` か `gl_compatibility` にすれば切り替えられる。
  (エディタ右上のレンダラー名からも切り替えられる。Forward+ ↔
  Mobile は調整が少なく、Compatibility は調整が多い)
  デスクトップでも動くので、**Android に出す前にこの PC
  (winston) で見た目を比べられる**。
  `project.godot` には `rendering_method` の指定が無く、既定の
  Forward+ になっている。
  モバイル用には別の設定 `rendering_method.mobile` があり、ド
  キュメント上は Mobile が既定とされる(実機では未確認)。

## 4. このプロジェクトの現状と Android への影響

現状の確認結果(スクリプト・シーンを grep した範囲):

- 自作シェーダー(`ShaderMaterial` / `.gdshader`)は使っていない。
  移植上のリスクが小さい。
- コンピュートシェーダーや `RenderingDevice` の直接利用はない。
- `glow`、`ssao`、`ssr`、`volumetric_fog` などの Environment 機
  能は、シーン(`.tscn`)に見つからなかった。
- 使っているのは DirectionalLight3D、OmniLight3D、フォ
  グ、`emission`、`cast_shadow = OFF` (遠景など)。
- `cast_shadow = OFF` にしている箇所がある。モバイルでも有利。
  内壁本体(`colony_shell.gd:70`、30km 先まで影を計算
  させないため)、
  MultiMesh の板(`colony_shell.gd:210`)、街
  灯(`colony_shell.gd:288`)、`colony_props.gd:297`。
- `MultiMeshInstance3D` はすでに使ってい
  る(`colony_shell.gd`、`colony_view.gd`)。
- `emission` は機体(`aircraft_model.gd`)のほ
  か、`player.tscn`、`vehicle.tscn`、`colony_shell.gd`(unshaded)、`colony_view.gd`
  で使っている。
- 機体モデルは、プリミティブの組み合わせの簡易モデ
  ル(`aircraft_model.gd`)で、ポリゴンは少ない。

→ 現状は軽量な構成で、レンダラーさえ選べば Android でも動
く可能性が高い。

要注意なのは、**今後入れる予定の SPEC.md の項目**。

- 地形・ビル群・森(都市部、森部、山と渓谷部)は、点数が多くなる。
  モバイルの GPU では最もきつい部分になる。
- コロニーは約 30km 規模(`colony_shell.gd` のコメント)。
  モバイル GPU では、深度バッファや float の精度が足りず、遠景で
  z-fighting やジッタが出るおそれがある。
  (推測。実機では未確認。Near/Far の設定や座標の原点
  の取り方に注意)
- 公開地理データ(標高・ビル高さ)から作る場合、データ量とメモリ
  が問題になる。

## 5. 描画の軽量化手段(Godot のドキュメントより)

SPEC.md の「見えない部分は描画しない」「遠景は縮小版」に対応する
機能。Android でも有効。

- **MultiMeshInstance3D**: 森やビルなど同種の大量オブジェクト
  を1回の描画で出す(すでに内壁の板などで使用中)。
  - 遠く離れたインスタンスは別ノードに分ける。
    MultiMesh は個々のインスタンス単位ではカリングされず、ノード
    単位になる。
  - MultiMesh では、全インスタンスが同じ LOD レベルで描かれ
    る(ノードの最も近い点が基準)。
- **メッシュ LOD** (自動生成を含む): 距離に応じて頂
  点数を減らす。
- **可視範囲 (visibility range / HLOD)**:
  `visibility_range_begin` / `visibility_range_end` で、
  距離に応じて表示・非表示を切り替える。遠景の縮小版への切り
  替えに使える。
- **オクルージョンカリング**: `OccluderInstance3D` で遮蔽
  物を設定する。
  プロジェクト設定
  `rendering/occlusion_culling/use_occlusion_culling` を有効にす
  る必要がある。
  CPU(Embree)でラスタライズするため、**CPU が非力な端末では
  負担になる**。
  動く遮蔽物は未対応。コロニー内の建物が遮蔽物になる場合は有効
  かもしれない。
- **テクスチャ圧縮**: Android 向けは ETC2 / ASTC(ド
  キュメントより)。
  有効にする設定の場所(プロジェクト設定かエクスポート設定
  か)は**未確認**。
  現状のプロジェクトはテクスチャをほぼ使っていない(頂点カラーと
  単色マテリアル中心)ので、優先度は低い。
- **遠景を平面テクスチャにする** (SPEC.md の案): 3D ジオメトリを
  使わないので、モバイルで最も安い。
  コロニーの反対側の陸地を見上げる場面に向く。

## 6. 入力(最大の作業)

現状はキーボードとマウスが前提:

- `player_controller.gd`: `Input.MOUSE_MODE_CAPTURED` でマウス
  ルック、`Input.is_physical_key_pressed` で移動。
- `vehicle_controller.gd`: 飛行・ドローン操作の本
  体。WASD、Space、Ctrl、Shift、矢印キー、`F`(モード切
  替)、`V`、`C`、`ESC`。
- 視点・メニュー: `V`、`C`、`ESC` は
  `player_controller.gd:88-93` と
  `vehicle_controller.gd:110-117`、
  メニューは `menu_ui.gd`。
- そのほか:
  `colony_scene.gd`(`G`、`E`)、`gravity_state.gd`(`1`/`2`/`3`)、
  `time_state.gd`(`P`、`,`、`.`、`T`)、`indoor_scene.gd`、`hud_preview.gd`。
- `project.godot` に `[input]` セクションがない。InputMap のアク
  ションを使っていない。

Android に対応するには:

1. キー直書きを InputMap のアクションに置き換える(キーボード、
   タッチ、ゲームパッドで共通化できる)。
2. タッチ入力: `InputEventScreenTouch` /
   `InputEventScreenDrag` を使う。
   `input_devices/pointing/emulate_touch_from_mouse` を有効にす
   ると、**PC 上でタッチ操作を試せる**。
3. **`VirtualJoystick`**: 4.7 のドキュメントにタッチ画面用の仮想
   ジョイスティックのコントロールがある。
   操縦(ピッチ・ロール・スロットル)や歩行の入力に使える見込み。
   (4.7 のドキュメントで確認したのみ。実際に使えるかは未検証)
4. 傾きセンサー(端末を傾けて操縦): `Input.get_accelerometer()` /
   `get_gyroscope()` / `get_gravity()` が使える
   (Android と iOS のみ。それ以外では常にゼロのベクトルを返す)。
   Android では、プロジェクト設定
   `input_devices/sensors/enable_accelerometer` /
   `enable_gyroscope` /
   `enable_gravity` を有効にする必要がある。エディタ実行中は値が
   取れず、エクスポートした端末で読む。
   (出典: Godot 4.7 ドキュメントの `Input` クラス。実
   機では未検証)
5. HUD (F-16 風) は画面サイズに応じたレイアウトとフォントサイズ
   の調整が要る。
6. ESC キー(メニュー)に相当する画面上のボタンが要る。

## 7. テスト用の Android 端末(2026-10-25 追記)

ユーザーの手元の端末は2台。`MY-PC.md` には未記載なので、別途追記
するのがよさそう。

| 端末 | 種別 | SoC | RAM | OS | 備考 |
|---|---|---|---|---|---|
| シャープ SH-54D (AQUOS sense8、ドコモ版) | スマホ | Snapdragon 6 Gen 1 | 6GB | Android 13(発売時) | 6.1インチ有機EL、FHD+ |
| BMSE A11PRO | タブレット | Unisoc T7255 (8コア、最大1.8GHz) | 実 8GB(実 RAM とは別に、拡張分(仮想)が最大28GB) | Android 16 | 10.51インチ 1920×1200、90Hz、6000mAh。GPU は記載なし |

出典:
[docomo 公式 SH-54D スペック](https://www.docomo.ne.jp/support/product/sh54d/spec.html)(SoC、
画面)、
[シムラボ](https://www.simlabo.jp/docomo/?p=2578)(RAM、OS。公式
ページでは確認できていない)、
[amaviser の BMSE ページ](https://amaviser.com/bmse/)(SoC、RAM、OS、
画面、バッテリー)と、
ユーザーが購入した Amazon のページ(URL なし。ユーザーの申告で
「実 RAM 8GB + 拡張28GB、8コア T7255」)。
T7255 の「8コア、最大1.8GHz」は amaviser の記載。

- **SH-54D**: ミドルレンジの SoC。GPU は Adreno 710 と思われる
  が、これは私の推測で、出典は無い。
  Vulkan 対応と見られるので、**Mobile レンダラーを第一候補**にで
  きそう(実機で未確認)。
  ただしミドルレンジなので、影・フォグ・大量オブジェクトは控えめ
  にする想定が安全。
- **BMSE A11PRO**: Unisoc T7255 の廉価タブレット。
  - 実 RAM 8GB は十分だが、拡張 28GB はストレージを使う仮想 RAM
    なので、メモリ量の目安には数えない。
  - GPU の記載がなく、Vulkan に対応しているかも分からない。
    廉価な SoC なので SH-54D より弱いと見るのが安全だが、これは
    推測で根拠となる数値は無い。
  - 画面が 1920×1200 と大きい。弱い GPU でこの解像度を描くのが一
    番の負担になりそう。
    3D の描画解像度を下げる(`scaling_3d/scale`)余地を
    残しておく。
  - Android 16 なので OS は新しい。
  - **A11PRO は Compatibility レンダラーの確認用**(最低ラインの
    測定用)として使うのが妥当と思われる。
  - GPU / Vulkan の対応は、GPU 情報を出すアプリで確認する
    必要がある。
- 2台あるので、「SH-54D で Mobile、A11PRO で Compatibility」の
  比較ができる。
  A11PRO で動けば、Android 全般で動くと見てよい最低
  ラインになる。

## 8. 未確認・要確認の事項

- **A11PRO の GPU と Vulkan 対応**(§7)。確認できたら、レンダラー
  の結論を更新する。
- SH-54D の GPU と Vulkan 対応の実機確認(§7)。
- 実機でのフレームレート。この PC (winston, i5-7400) より、端末
  が速いか遅いか。
- 発熱・バッテリー。長時間の飛行では影響が出る。
- メモリ。地理データを使う場合の使用量。
- 端末内蔵センサーの実機での動作(読み方自体は §6-4 のとおり)。
- `tools/snapshot.sh` は `project.godot scenes scripts` だけ
  をコピーする。
  Android 用に `export_presets.cfg` とアイコンを含めるか
  は別途決める。
- 4.7 を使うため、エクスポートテンプレートは同じバージョンのもの
  が要る。入手方法は未確認。

## 9. 次の作業案

1. この PC で `rendering_method` を `mobile` と
   `gl_compatibility` に切り替えて、見た目と速度を比べる。
   (Android 実機がなくてもできる。影・フォグの見え方
   の確認が目的)
2. キー入力を InputMap のアクションにまとめる。デスクトップの動
   作は変えない。
3. エミュレートしたタッチ(`emulate_touch_from_mouse`)で、操縦と
   歩行のタッチ UI を試作する。
4. 環境構築(§2)をして、空のシーンを SH-54D と A11PRO で動か
   し、A11PRO の GPU / Vulkan 対応(§8)も確認する。
5. 地形・ビル・森を作る段階で、MultiMesh、可視範囲、LOD(§5)を最
   初から前提にして設計する。
