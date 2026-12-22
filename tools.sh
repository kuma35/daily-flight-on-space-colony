#!/usr/bin/env bash
# tools/(地形の追加・編集)用の Python 環境(.venv)を用意して使う。
#   bash tools.sh                                     .venv が有効な shell に入る(exit で戻る)
#   bash tools.sh python3 tools/city.py plan osaka    .venv で、そのコマンドを 1 回だけ実行する
#   source tools.sh                                   今の shell で .venv を有効にする
# 遊ぶ用の zip の地形を編集するときは、展開したフォルダを FLIGHT_PLAY に指定する(ツールが、その中の userdata/ を使う):
#   FLIGHT_PLAY=~/daily-flight-play-full-<版> bash tools.sh python3 tools/city_slots.py slots
# 初回だけ .venv を作って、requirements.txt のライブラリ(numpy・scipy・Pillow)を入れる。
# requirements.txt が変わったら、入れ直す。
_tool_main() {
	local here req stamp
	here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || return 1
	req="${here}/requirements.txt"
	stamp="${here}/.venv/.requirements.sha256"
	local made=0
	if [ ! -x "${here}/.venv/bin/python" ]; then
		made=1
		command -v python3 >/dev/null || { echo "python3 が見つからない(Python 3.12 を入れてください)" >&2; return 1; }
		echo "[tools.sh] .venv フォルダに python venv 仮想環境を作ります" >&2
		python3 -m venv "${here}/.venv" || {
			echo "venv が作れない。Ubuntu / Debian なら: sudo apt install python3-venv" >&2
			[ "$made" = 1 ] && [ ! -e "${here}/.venv/bin/python" ] && rm -rf "${here}/.venv"; return 1; }
	fi
	if [ "$(sha256sum "$req" | cut -d' ' -f1)" != "$(cat "$stamp" 2>/dev/null)" ]; then
		echo "[tools.sh] python venv 仮想環境にPyPIライブラリを入れます(numpy・scipy・Pillow)" >&2
		"${here}/.venv/bin/python" -m pip install -r "$req" || return 1
		sha256sum "$req" | cut -d' ' -f1 > "$stamp"
	fi
}
_tool_main || { return 1 2>/dev/null || exit 1; }
unset -f _tool_main
_TOOL_HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ "${BASH_SOURCE[0]}" != "$0" ]; then
	# source された: 今の shell で有効にする
	# shellcheck disable=SC1091
	. "${_TOOL_HERE}/.venv/bin/activate"
	echo "[tools.sh] python venv 仮想環境を有効にしました(deactivate で戻る)" >&2
else
	cd "$_TOOL_HERE" || exit 1
	export VIRTUAL_ENV="${_TOOL_HERE}/.venv" PATH="${_TOOL_HERE}/.venv/bin:${PATH}"
	unset PYTHONHOME
	if [ $# -gt 0 ]; then exec "$@"; fi
	echo "[tools.sh] python venv 仮想環境を有効にします(exit で戻る)" >&2
	# ~/.bashrc を読んだあとで activate する(プロンプトに (.venv) が出る)
	exec bash --rcfile <(printf '%s\n' '[ -f ~/.bashrc ] && . ~/.bashrc' ". '${_TOOL_HERE}/.venv/bin/activate'") -i
fi
