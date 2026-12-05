#!/bin/bash
# Android 実機の性能計測用 APK を作り、端末に入れて、起動し、結果を表示する。
#
# 使い方: tools/android/build_perf_apk.sh [--terrain] [--args "--render-scale=0.5"] [--flight]
#   --terrain  `user://terrain/` の都市(枠。シンボリックリンクは実体にして)を端末へ送る
#   --flight   計測でなく、F-16 を飛ばす(仮想スティックのタッチ操作。フレーム時間は画面と logcat。
#              終了は端末のホーム/戻る。`adb logcat -s godot:I` で 5 秒ごとの値が読める)
#   --settings 端末の user://settings.cfg を書く(例 "render_scale=0.5;photo_scale=0.5")。
#              Android のメモリ対策。
#   --ui       端末の user://ui.cfg [ui] を書く(例 "end_mountain=false;building_detail=false;help_visible=false")。値は true/false/数値
#   --terrain-dir DIR  --terrain の代わりに、DIR(`tools/android_pack.py` の出力。<DIR>/<都市>/)を端末の user://terrain/ へ送る
#   --args     端末の user://perf_args.txt に書く(設定項目の上書き。`;` 区切りで複数)
# 前提: USB デバッグで接続済みの端末 1 台、エクスポートテンプレート 4.7.1、
#       Android SDK(エディタ設定の android_sdk_path)。
# 作業コピーは一時フォルダに作る(project.godot の main_scene と export_presets.cfg を
# 書き換えるので、リポジトリは触らない)。署名は Godot のデバッグ用キーストア。
set -eu
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
PKG=jp.example.dailyflight.perf
TERRAIN=0
FLIGHT=0
SETTINGS=""
UI=""
TERRAIN_DIR=""
ARGS=""
while [ $# -gt 0 ]; do
  case "$1" in
    --terrain) TERRAIN=1 ;;
    --flight) FLIGHT=1 ;;
    --settings) shift; SETTINGS="$1" ;;
    --terrain-dir) shift; TERRAIN_DIR="$1"; TERRAIN=1 ;;
    --ui) shift; UI="$1" ;;
    --args) shift; ARGS="$1" ;;
    *) echo "不明な引数: $1" >&2; exit 2 ;;
  esac
  shift
done

W="$(mktemp -d)"
trap 'rm -rf "$W"' EXIT
rsync -a --exclude=.git --exclude=.godot "$REPO/" "$W/"
cd "$W"
# 戻る(ジェスチャー・ボタン)で終了しない。終了は、☰ メニューの Exit(画面の端のスワイプで、うっかり終了しないように)
sed -i 's#^config/name=.*#&\nconfig/quit_on_go_back=false#' project.godot
MAIN=perf_main
[ "$FLIGHT" = 1 ] && MAIN=flight_main
sed -i "s#^run/main_scene=.*#run/main_scene=\"res://tools/android/$MAIN.tscn\"#" project.godot
cat >> project.godot <<'CFG'

[rendering]

renderer/rendering_method="mobile"
renderer/rendering_method.mobile="mobile"
textures/vram_compression/import_etc2_astc=true
CFG
cat > export_presets.cfg <<CFG
[preset.0]

name="Android"
platform="Android"
runnable=true
export_filter="all_resources"
include_filter="CREDITS.md,sounds/*.wav"
exclude_filter="SPECS/*,tools/aero_extract/*,tools/plateau/*,tools/gsi/*,tools/models/*,tools/endcap/*"
export_path=""

[preset.0.options]

gradle_build/use_gradle_build=false
package/unique_name="$PKG"
package/name="DailyFlightPerf"
package/signed=true
architectures/arm64-v8a=true
architectures/armeabi-v7a=false
architectures/x86=false
architectures/x86_64=false
version/code=1
version/name="0.0"
CFG
godot4 --headless --path . --import >/dev/null 2>&1 || true
godot4 --headless --path . --export-debug Android "$W/perf.apk" 2>&1 | grep -E "^ERROR|Signed" | grep -v "icon" || true

adb install -r "$W/perf.apk" | tail -1
adb shell am force-stop "$PKG"
# user:// はアプリ内部の files/(デバッグ APK なので run-as で書ける)。
TMP=/data/local/tmp/perf_stage
adb shell "rm -rf $TMP; mkdir -p $TMP"
if [ -n "$ARGS" ]; then
  echo "$ARGS" | tr ';' '\n' > "$W/perf_args.txt"
  adb push "$W/perf_args.txt" "$TMP/" >/dev/null
fi
if [ "$TERRAIN" = 1 ]; then
  UD="${FLIGHT_USERDATA:-$HOME/.local/share/godot/app_userdata/Daily Flight on Space Colony}"
  if [ -n "$TERRAIN_DIR" ]; then cp -rL "$TERRAIN_DIR" "$W/terrain"; else cp -rL "$UD/terrain" "$W/terrain"; fi
  adb push "$W/terrain" "$TMP/" | tail -1
fi
if [ -n "$SETTINGS" ]; then
  { echo "[quality]"; echo "$SETTINGS" | tr ';' '\n'; } > "$W/settings.cfg"
  adb push "$W/settings.cfg" "$TMP/" >/dev/null
fi
if [ -n "$UI" ]; then
  { echo "[ui]"; echo "$UI" | tr ';' '\n'; } > "$W/ui.cfg"
  adb push "$W/ui.cfg" "$TMP/" >/dev/null
fi
adb shell "run-as $PKG sh -c 'rm -rf files/terrain files/perf_args.txt files/settings.cfg files/ui.cfg; cp -r $TMP/* files/'"
adb shell "rm -rf $TMP"
adb logcat -c
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
if [ "$FLIGHT" = 1 ]; then
  echo "起動した。端末で F-16 を飛ばす。値は: adb logcat -s godot:I"
  exit 0
fi
echo "計測中(約 1〜2 分)..."
for _ in $(seq 1 60); do
  sleep 5
  OUT="$(adb logcat -d -s godot:I | grep -E "ベースライン|GPU:|メモリ|視点|陸地|高度|中心軸" || true)"
  echo "$OUT" | grep -q "中心軸" && break
done
echo "$OUT" | sed 's/^.*godot *: //'
