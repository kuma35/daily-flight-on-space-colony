#!/usr/bin/env bash
# 起動スクリプト(Linux)。リポジトリ(clone)と、遊ぶ用の zip の両方で使う。
#   bash run.sh                          通常の起動(部屋から。Alt+4 で F-16)
#   bash run.sh --compat                 互換レンダラー(OpenGL)で起動する。Vulkan が使えない・古い GPU 向け
#   bash run.sh --verify                 (zip 版のみ)コピー・展開が壊れていないかを確かめる(MANIFEST.sha256)。ゲームは起動しない
#   bash run.sh res://scenes/f16.tscn    F-16 の飛行の場面から
# zip 版(game/ がある): user://(設定・地形のデータ)は、このフォルダの userdata/ を使う(この PC の既存のデータには触れない)。
# リポジトリ版(game/ が無い): user:// は、この PC の Godot の通常の場所を使う。Godot は $GODOT か、PATH の godot4 / godot。
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ -d "${HERE}/game" ]; then ZIP=1; GAME="${HERE}/game"; else ZIP=0; GAME="${HERE}"; fi
if [ "${1:-}" = "--verify" ]; then
	[ "$ZIP" = 1 ] || { echo "--verify は zip 版用です(リポジトリ版には MANIFEST.sha256 はありません)" >&2; exit 1; }
	cd "$HERE" && sha256sum --quiet -c MANIFEST.sha256 && echo "OK: 壊れていない($(wc -l < MANIFEST.sha256) ファイル)"
	exit $?
fi
EXTRA=()
if [ "${1:-}" = "--compat" ]; then EXTRA=(--rendering-method gl_compatibility); shift; fi
if [ "$ZIP" = 1 ]; then
	export XDG_DATA_HOME="${HERE}/userdata"
	GODOT="${GODOT:-$(ls "${HERE}"/godot/Godot_v*_linux.x86_64 2>/dev/null | head -n 1)}"
fi
[ -n "${GODOT:-}" ] && [ -x "$GODOT" ] || GODOT="$(command -v godot4 || command -v godot || true)"
[ -n "$GODOT" ] || { echo "Godot 4.7 が見つからない(godot/ に無く、PATH にも無い)。実行権が無いなら: chmod +x godot/Godot_v*" >&2; exit 1; }
exec "$GODOT" "${EXTRA[@]}" --path "${GAME}" "$@"
