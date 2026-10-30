#!/usr/bin/env bash
# 実行時に元プロジェクト(daily-life-on-space-colony)やそのフォルダを参照していないことを確かめる。
#
# JP: 本プロジェクトは開発中は元プロジェクトを参照してよいが、動作・実行では一切参照しない(CLAUDE.md)。
#     1. 実行に必要なファイル(project.godot / scenes / scripts)に、元プロジェクトを指す記述が無いか調べる
#     2. それらだけを別の場所へコピーして、単体で起動できるか確かめる
#     3. strace があれば、起動中に元プロジェクトのパスへアクセスしていないかも確かめる
#
# 使い方: tools/checks/standalone_check.sh      (headless で動く。描画は不要)

set -euo pipefail

cd "$(dirname "$0")/../.."
GODOT="${GODOT:-godot4}"
TARGETS=(project.godot scenes scripts data)
FAILED=0

echo "[1] 参照の検索(元プロジェクト名・絶対パス・親ディレクトリ・file://)"
# JP: コメントで元プロジェクトの章を説明している箇所は、パス風でなければ引っかからない。
PATTERN='daily-life|daily_life|Daily Life|/home/|~/|\.\./|file://'
if grep -rnE "$PATTERN" "${TARGETS[@]}" --include='*.gd' --include='*.tscn' --include='*.tres' --include='project.godot'; then
	echo "  NG: 上の記述が見つかった(コメントだけなら、パス風に見えない書き方へ直す)"
	FAILED=1
else
	echo "  OK: 見つからない"
fi

echo "[2] 実行に必要なファイルだけを別の場所へコピーして起動"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
cp -r "${TARGETS[@]}" "$WORK/"
LOG="$WORK/run.log"
if (cd "$WORK" && "$GODOT" --headless --quit-after 120 --path . > "$LOG" 2>&1); then
	if grep -qE "^(ERROR|SCRIPT ERROR)" "$LOG"; then
		echo "  NG: 起動したがエラーが出た"
		grep -E "^(ERROR|SCRIPT ERROR)" "$LOG" | head
		FAILED=1
	else
		echo "  OK: エラー無しで起動した"
	fi
else
	echo "  NG: 起動に失敗した"
	tail -5 "$LOG"
	FAILED=1
fi

echo "[3] コピーしたファイルだけで、F-16 の空力データを読めるか"
mkdir -p "$WORK/tools/checks"
cp tools/checks/f16_aero_check.gd "$WORK/tools/checks/"
if (cd "$WORK" && "$GODOT" --headless --path . --script res://tools/checks/f16_aero_check.gd > "$WORK/aero.log" 2>&1) && grep -q "F16Aero チェック: OK" "$WORK/aero.log"; then
	echo "  OK: データを読めて、チェックが通った"
else
	echo "  NG: コピーした環境で、F-16 の空力データのチェックが通らない"
	tail -5 "$WORK/aero.log"
	FAILED=1
fi

echo "[4] 起動中のファイルアクセス(strace)"
if command -v strace > /dev/null; then
	TRACE="$WORK/strace.txt"
	(cd "$WORK" && strace -f -e trace=openat,open,stat,newfstatat,readlink -o "$TRACE" \
		"$GODOT" --headless --quit-after 120 --path . > /dev/null 2>&1) || true
	if grep -q "daily-life" "$TRACE"; then
		echo "  NG: 元プロジェクトのパスにアクセスした"
		grep -o '"[^"]*daily-life[^"]*"' "$TRACE" | sort -u | head
		FAILED=1
	else
		echo "  OK: 元プロジェクトのパスへのアクセス無し"
	fi
else
	echo "  (strace が無いので省略)"
fi

if [ "$FAILED" -eq 0 ]; then
	echo "独立性チェック: OK"
else
	echo "独立性チェック: NG"
	exit 1
fi
