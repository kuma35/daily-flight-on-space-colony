#!/usr/bin/env bash
# 成果スナップショットを作成する。
#
# JP: 起動に必要なファイルだけをリリース用フォルダにコピーし、版の情報と操作一覧を
#     書いた README.md を生成して、単体で起動できることを確認する。
#     ユーザーが希望したときに実行する。
#
# 使い方: tools/snapshot.sh [-f] <フェイズ名> [一行説明]
#   例:   tools/snapshot.sh hud-f16 "F-16 風 HUD を追加"
#
# -f を付けると上書き等の確認を省く(端末以外から実行する場合に必要)。

set -euo pipefail

# 元プロジェクト(daily-life-on-space-colony)の保存先とは分ける。同名のフェイズを上書きしないため。
RELEASE_ROOT="${HOME}/work/daily-flight-on-space-colony-releases"
GODOT="${GODOT:-godot4}"
# 起動に必要なものだけ。ドキュメントと git 履歴は含めない。
TARGETS=(project.godot scenes scripts data sounds CREDITS.md)   # CREDITS.md: クレジット画面が res://CREDITS.md を読む

FORCE=0

usage() {
	cat >&2 <<'USAGE'
使い方: tools/snapshot.sh [-f] <フェイズ名> [一行説明]
  例:   tools/snapshot.sh hud-f16 "F-16 風 HUD を追加"

  -f  上書き等の確認を省く
USAGE
	exit 1
}

# JP: 端末から実行されていなければ read できないので、-f を促して中止する。
confirm() {
	local prompt="$1"
	[ "$FORCE" = "1" ] && return 0
	if [ ! -t 0 ]; then
		echo "確認が必要ですが対話できません。-f を付けて実行してください: ${prompt}" >&2
		return 1
	fi
	local answer
	read -r -p "${prompt} [y/N] " answer
	[ "$answer" = "y" ] || [ "$answer" = "Y" ]
}

while getopts ":f" opt; do
	case "$opt" in
		f) FORCE=1 ;;
		*) usage ;;
	esac
done
shift $((OPTIND - 1))

[ $# -ge 1 ] || usage
PHASE="$1"
SUMMARY="${2:-}"

# スクリプトをどこから呼んでも動くようリポジトリのルートへ移動する。
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

DEST="${RELEASE_ROOT}/${PHASE}"

# JP: 未コミットの変更を含めて保存すると、README に記録する元コミットと中身がずれる。
if ! git diff-index --quiet HEAD --; then
	echo "警告: コミットされていない変更があります。" >&2
	git status --short >&2
	confirm "このまま保存しますか?" || { echo "中止しました。" >&2; exit 1; }
fi

if [ -e "$DEST" ]; then
	confirm "${DEST} は既にあります。上書きしますか?" || { echo "中止しました。" >&2; exit 1; }
	rm -rf "$DEST"
fi

mkdir -p "$DEST"
cp -r "${TARGETS[@]}" "$DEST"/

COMMIT="$(git rev-parse --short HEAD)"
SUBJECT="$(git log -1 --format=%s)"
TODAY="$(date +%Y-%m-%d)"
# JP: 操作一覧はゲーム内表示から抜き出す。README と二重に管理しないため。
CONTROLS="$(for f in scenes/help_ui.tscn scenes/help_ui_colony.tscn; do
	[ -f "$f" ] || continue
	sed -n '/^text = "/,/"$/p' "$f" | sed 's/^text = "//; s/"$//'
	echo
done)"

{
	echo "# daily-flight-on-space-colony — ${PHASE} スナップショット"
	echo
	echo "${PHASE} 完了時点の、そのまま起動できる状態を保存したもの。"
	[ -n "$SUMMARY" ] && { echo; echo "${SUMMARY}"; }
	echo
	echo "- 作成日: ${TODAY}"
	echo "- 元リポジトリ: \`${REPO_ROOT}\`"
	echo "- 元コミット: \`${COMMIT}\` \"${SUBJECT}\""
	echo
	echo "このフォルダは保存用。**編集しないこと。** 開発は元リポジトリで行う。"
	echo
	echo "## 起動方法"
	echo
	echo '~~~sh'
	echo "godot4 --path ."
	echo '~~~'
	echo
	echo "初回起動時のみ、インポートキャッシュ(\`.godot/\`)の生成で少し待つ。"
	echo
	echo "## 操作"
	echo
	echo '~~~'
	echo "${CONTROLS}"
	echo '~~~'
	echo
	echo "## 含まれていないもの"
	echo
	echo "開発用のドキュメント(\`CLAUDE.md\` / \`SPEC.md\` / \`SPECS/\`)と git 履歴は含まない。"
	echo "仕様や判断の経緯は元リポジトリを参照。"
} > "${DEST}/README.md"

echo "単体起動を確認中..."
LOG="$(mktemp)"
trap 'rm -f "$LOG"' EXIT
if ! "$GODOT" --headless --quit-after 90 --path "$DEST" > "$LOG" 2>&1; then
	echo "起動に失敗しました:" >&2
	cat "$LOG" >&2
	exit 1
fi
# JP: Godot はスクリプトエラーでも終了コード 0 を返すことがあるので出力も見る。
if grep -qE "ERROR|SCRIPT ERROR" "$LOG"; then
	echo "起動時にエラーが出ました:" >&2
	cat "$LOG" >&2
	exit 1
fi

# 確認で生成されたインポートキャッシュは保存対象ではないので消す。
rm -rf "${DEST}/.godot"

echo "作成しました: ${DEST}"
echo "起動: ${GODOT} --path ${DEST}"
echo "CLAUDE.md の「成果スナップショット」の表に ${PHASE} / ${TODAY} / ${COMMIT} を追記してください。"
