# Android対応の検討記録(2026-10-25)

詳細な調査結果は `FOR-ANDROID.md` 参照。ここには経緯と
結論だけを記す。

## 経緯

1. TODO の「Android対応検討(use context7)」を受けて調査した。
2. このプロジェクトが Godot 4.7(Forward+)であることを確認し、
   Context7 の Godot 4.7 ドキュメントで、エクスポート手順・レン
   ダラー・軽量化手段・入力を調べた。
3. 調査結果を `FOR-ANDROID.md` に記入した。
4. ユーザーの手元の Android 端末が分かったので、仕様を調べて
   `FOR-ANDROID.md` に追記した。
   - シャープ SH-54D(AQUOS sense8): Snapdragon 6 Gen 1(docomo 公
     式)、RAM 6GB、Android 13(発売時。シムラボ)
   - BMSE A11PRO: Unisoc T7255(8コア)、実 RAM 8GB(実 RAM とは別
     に拡張分(仮想)が最大28GB)、Android 16、
     10.51インチ 1920×1200、90Hz。GPU の記載なし。
     (出典: https://amaviser.com/bmse/ とユーザーが購入した
     Amazon のページ)

## 検討

- **対応可否**: Godot 4.7 は Android エクスポートを公式サポート
  しており、技術的には可能。
- **レンダラー**: 現状は Forward+。Godot の既定ではモバイルは
  Mobile で描画され、
  Vulkan が使えない端末は Compatibility に自動で切り替わ
  る(4.4 以降)ので、
  Forward+ のままでも動きうるが見た目が変わる。明示的に選んで確
  認する価値がある。
  - Mobile(Vulkan): 新しめの端末向け。機能の制約が少ない。
  - Compatibility(OpenGL ES 3.0): 古い端末も含められるが、影つき
    ライトの見た目が変わり、
    HDR が使えず、多くのポストプロセスも使えない(ドキュ
    メントより)。
  - この PC でも `rendering_method` を切り替えれば、見た目を事前
    に比べられる。
- **現状のシーン**: 自作シェーダー、コンピュートシェー
  ダー、VoxelGI / SDFGI / SSIL は使っていない。
  glow / SSAO などの Environment 機能も、`.tscn` を grep した範
  囲では見つからなかった
  (スクリプトから実行時に Environment を操作している箇所はあ
  る)。切り替えの障害は小さい見込み。
  MultiMesh と `cast_shadow = OFF` はすでに使っている。
- **入力**: キーボード・マウス前提で、InputMap のアクションも
  使っていない。ここが最大の作業。
  キー直書き(`player_controller.gd`、`vehicle_controller.gd` ほ
  か)をアクションに置き換え、
  タッチ UI を作る必要がある。4.7 のドキュメントに
  `VirtualJoystick` があるが、使えるかは未検証。
- **今後の負荷**: 地形・ビル・森が最も重い。MultiMesh(使用中)、
  可視範囲、メッシュ LOD、
  オクルージョンカリング、遠景の平面テクスチャを、最初から前
  提に設計する。
  コロニーは約 30km 規模なので、モバイル GPU での深度精
  度(z-fighting)にも注意(推測)。
- **端末の役割(案)**: SH-54D は Mobile の確認用、A11PRO は
  Compatibility の確認用(最低ライン)に使うのが妥当と見ている。両
  端末の GPU / Vulkan 対応は未確認。
  A11PRO は画面が大きく GPU が弱いと見られるので、3D の描画解像
  度を下げる余地を残す。

## 結果

> 2026-10-28 注: PC 先行・Android は後に決定したため、この節の「次の作業案」は Android 版を作る時点まで保留。
> 軽量化の設計(MultiMesh・可視範囲など)を最初から前提にするのは PC の目標のためにも行うが、
> 簡略化の選択肢は計測してから作る(開発原則)。

- **決定ではなく方針**: Android 対応は可能。まず Mobile と
  Compatibility を比べて決める。
  レンダラーの最終決定は実機確認後。
- **未確認**: A11PRO の GPU と Vulkan 対応、SH-54D の GPU
  と Vulkan 対応、
  端末内蔵センサーの実機での動作(ドキュメント上は
  `Input.get_accelerometer()` などが使える。Android では
  プロジェクト設定で有効化が要る)、エクスポートテンプレー
  トの入手方法。
- **次の作業案**:
  1. この PC で Mobile と Compatibility に切り替えて、見た目と速
     度を比べる。
  2. キー入力を InputMap のアクションにまとめる(デスクトップの動
     作は変えない)。
  3. `emulate_touch_from_mouse` で、操縦と歩行のタッチ UI
     を試作する。
  4. 環境構築をして、空のシーンを SH-54D と A11PRO で動かし、GPU
     / Vulkan 対応を確認する。
  5. 地形・ビル・森の設計に、軽量化手段を最初から入れる。
