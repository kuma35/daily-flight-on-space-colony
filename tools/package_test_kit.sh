#!/usr/bin/env bash
# 別の PC で動作確認するための、持ち出しキットを作る(Linux 向け)。
#
# JP: ゲーム本体(game/)・地形データ(userdata/)・Godot の実行ファイル(godot/)・起動スクリプト(run.sh)・
#     整合性の一覧(MANIFEST.sha256)を、1 つのフォルダにまとめる。フォルダごと別 PC へコピーして、`bash run.sh` で動く。
#     `tools/snapshot.sh`(保存用の成果スナップショット。地形データは含まない)とは別の用途。詳細は SPECS/snapshot.md。
#
# 使い方: tools/package_test_kit.sh [オプション] [名前]
#   名前          省略すると test-<日付>。作る先は ~/work/daily-flight-on-space-colony-releases/<名前>-kit/
#   --force       作る先が既にあれば、消して作り直す(<名前>-kit だけを消す。上の置き場の外は消さない)
#   --no-godot    Godot の実行ファイルを入れない(別 PC に Godot 4.7 が入っているとき。run.sh は PATH の godot4 を使う)
#   --no-terrain  地形のデータを入れない(部屋・屋外・平らな床の確認だけ。小さくなる)
#   --tar         できたキットを <名前>-kit.tar.gz にも固める(権限が消える USB メモリ・転送向け)
#   --skip-verify 作ったあとの起動の確認(headless)を省く
#   -h, --help    この説明
#   環境変数: GODOT_BIN(入れる Godot。既定 ~/bin/Godot_v4.7.1-stable_linux.x86_64)、
#             RELEASE_ROOT(置き場。検査用)、USER_DATA(元のユーザーデータ。検査用)
#
# 設計:
#   - ユーザーデータ(user://)は、キットの userdata/ に置く。run.sh が XDG_DATA_HOME をそこへ向けるので、別 PC の
#     既存のデータ(~/.local/share/godot/)を読まず、書かない。消すときは、フォルダごと消せばよい。
#   - 地形データは user://terrain/ からコピーする。開発用の meta_dev.json(座標・絶対パス)は入れない。
#   - ドキュメント(CLAUDE.md / SPEC.md / SPECS/)と git 履歴は入れない。出典は game/CREDITS.md。
#     キットは自分の PC 間の動作確認用(配布しない。地形は PLATEAU・地理院タイル由来で、各出典の条件に従う)。
#   - 別 PC で `bash run.sh --verify` を実行すると、コピーが壊れていないか(MANIFEST.sha256)を確かめられる。

set -euo pipefail

RELEASE_ROOT="${RELEASE_ROOT:-${HOME}/work/daily-flight-on-space-colony-releases}"
GODOT_BIN="${GODOT_BIN:-${HOME}/bin/Godot_v4.7.1-stable_linux.x86_64}"
PROJECT_NAME="Daily Flight on Space Colony"                  # project.godot の config/name。user:// のフォルダ名になる
USER_DATA="${USER_DATA:-${HOME}/.local/share/godot/app_userdata/${PROJECT_NAME}}"
TARGETS=(project.godot scenes scripts data sounds CREDITS.md LICENSE)

usage() { sed -n '2,/^set -euo/p' "${BASH_SOURCE[0]}" | sed '$d' | sed 's/^# \{0,1\}//'; }

WITH_GODOT=1; WITH_TERRAIN=1; FORCE=0; MAKE_TAR=0; VERIFY=1; NAME=""
for a in "$@"; do
	case "$a" in
		--no-godot) WITH_GODOT=0 ;;
		--no-terrain) WITH_TERRAIN=0 ;;
		--force) FORCE=1 ;;
		--tar) MAKE_TAR=1 ;;
		--skip-verify) VERIFY=0 ;;
		-h|--help) usage; exit 0 ;;
		-*) echo "不明なオプション: $a(--help で説明)" >&2; exit 1 ;;
		*) NAME="$a" ;;
	esac
done
NAME="${NAME:-test-$(date +%Y%m%d)}"
case "$NAME" in
	*/*|*..*|"") echo "名前に / や .. は使えない: $NAME" >&2; exit 1 ;;
esac

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"
DEST="${RELEASE_ROOT}/${NAME}-kit"
UD="${DEST}/userdata/godot/app_userdata/${PROJECT_NAME}"

if [ "$WITH_TERRAIN" = "1" ] && [ ! -d "${USER_DATA}/terrain" ]; then
	echo "地形のデータが無い: ${USER_DATA}/terrain(入れないなら --no-terrain)" >&2; exit 1
fi
if [ "$WITH_GODOT" = "1" ] && [ ! -x "$GODOT_BIN" ]; then
	echo "Godot の実行ファイルが無い: $GODOT_BIN(入れないなら --no-godot)" >&2; exit 1
fi
if [ -e "$DEST" ]; then
	if [ "$FORCE" = "1" ]; then
		# JP: 消すのは、置き場の下の <名前>-kit だけ(名前は上で検査済み。DEST が空・ルートにならないよう :? で守る)
		echo "既にあるので、消して作り直す: $DEST"
		rm -rf "${DEST:?}"
	else
		echo "既にあります。作り直すなら --force: $DEST" >&2; exit 1
	fi
fi
if ! git diff-index --quiet HEAD --; then
	echo "警告: コミットされていない変更があります(キットには、作業ツリーの今の状態が入ります)。" >&2
	git status --short >&2
fi

mkdir -p "${DEST}/game" "$UD"
cp -r "${TARGETS[@]}" "${DEST}/game/"
if [ "$WITH_TERRAIN" = "1" ]; then
	mkdir -p "${UD}/terrain"
	# JP: 枠(terrain/)の中身は、ライブラリへのシンボリックリンクのことがある(city_slots.py)。-h でリンクの先を実ファイルとして入れる(別の PC にはリンクの先が無い)。
	# .from_library はこの PC の絶対パスを含むので除く(meta_dev.json と同じ理由)
	( cd "${USER_DATA}/terrain" && tar chf - --exclude='meta_dev.json' --exclude='.from_library' . ) | ( cd "${UD}/terrain" && tar xf - )
fi
if [ "$WITH_GODOT" = "1" ]; then
	mkdir -p "${DEST}/godot"
	cp "$GODOT_BIN" "${DEST}/godot/"
fi

COMMIT="$(git rev-parse --short HEAD)"
SUBJECT="$(git log -1 --format=%s)"
DIRTY=""; git diff-index --quiet HEAD -- || DIRTY="(未コミットの変更あり)"

cat > "${DEST}/run.sh" <<'RUN'
#!/usr/bin/env bash
# 起動スクリプト。user://(設定・地形のデータ)は、このフォルダの userdata/ を使う(この PC の既存のデータには触れない)。
#   bash run.sh                        通常の起動(部屋から。E で屋外、B で F-16)
#   bash run.sh res://scenes/f16.tscn  F-16 の飛行の場面から
#   bash run.sh --verify               コピーが壊れていないかを確かめる(MANIFEST.sha256)。ゲームは起動しない
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ "${1:-}" = "--verify" ]; then
	cd "$HERE" && sha256sum --quiet -c MANIFEST.sha256 && echo "OK: コピーは壊れていない($(wc -l < MANIFEST.sha256) ファイル)"
	exit $?
fi
export XDG_DATA_HOME="${HERE}/userdata"
GODOT="${GODOT:-$(ls "${HERE}"/godot/Godot_v*_linux.x86_64 2>/dev/null | head -n 1)}"
[ -n "$GODOT" ] && [ -x "$GODOT" ] || GODOT="$(command -v godot4 || true)"
[ -n "$GODOT" ] || { echo "Godot 4.7 が見つからない(godot/ に無く、PATH にも無い)。実行権が無いなら: chmod +x godot/Godot_v*" >&2; exit 1; }
exec "$GODOT" --path "${HERE}/game" "$@"
RUN
chmod +x "${DEST}/run.sh"

cat > "${DEST}/userdata/dev.cfg.sample" <<'CFG'
# 開始位置の例。使うなら、このファイルを次の名前にコピーする(F-16 の場面で効く):
#   userdata/godot/app_userdata/Daily Flight on Space Colony/dev.cfg
# 倉敷の低空(2 m の航空写真の見え方を見る)。豊橋は angle_deg=240.0 axial_m=-952.0 altitude_m=100.0。
# 奥多摩は山が高いので angle_deg=120.0 axial_m=-1500.0 altitude_m=700.0 ほど(100 m だと地面の中)。
[f16_start]
angle_deg=0.0
axial_m=-2000.0
altitude_m=100.0
speed_ms=150.0
heading=1
CFG

cat > "${DEST}/README.txt" <<README
daily-flight-on-space-colony 動作確認キット(${NAME})
作成日: $(date +%Y-%m-%d) / 元コミット: ${COMMIT} "${SUBJECT}" ${DIRTY}
中身: ゲーム本体 game/、$( [ "$WITH_TERRAIN" = "1" ] && echo "地形データ(倉敷・奥多摩・豊橋)" || echo "地形データなし(平らな床)" )、$( [ "$WITH_GODOT" = "1" ] && echo "Godot 実行ファイル godot/" || echo "Godot なし(PATH の godot4 を使う)" )

このフォルダごと、別の Linux PC(x86_64)へコピーして、次で起動する:

    bash run.sh --verify               # コピーが壊れていないか(任意)
    bash run.sh                        # 通常の起動(部屋から。E で屋外、B で F-16)
    bash run.sh res://scenes/f16.tscn  # F-16 の飛行の場面から

- 初回は、インポートのキャッシュ(game/.godot/)の生成で、少し待つ。
- 設定・地形のデータは、このフォルダの userdata/ に置いてある。この PC の既存のデータ
  (~/.local/share/godot/)には、触れない。消すときは、フォルダごと消せばよい。
- 実行権が無いとき(FAT の USB メモリ経由など): bash run.sh で動く。Godot は chmod +x godot/Godot_v*。
- 開始位置を変える: userdata/dev.cfg.sample を読んで、dev.cfg にコピーする。
- 操作: 起動後の画面内の操作説明(☰ メニューで表示を切り替え)。Esc でマウスを解放。
- 確認してほしいこと: 起動時間(3 地形を同時に読むと、Intel HD 630 で場面の生成に約 9 秒)、メモリ
  (テクスチャが約 1.6 GB)、フレームの滑らかさ、低空の写真の見え方。
- Windows の PC: Godot 4.7.1 の Windows 版を別に入れ、userdata/godot/app_userdata/${PROJECT_NAME}/ を
  %APPDATA%\\Godot\\app_userdata\\${PROJECT_NAME}\\ へコピーして、Godot を --path game で起動する。

出典(ゲーム内の ☰ メニュー →「クレジット」にも同じ内容): game/CREDITS.md
このキットは、自分の PC 間の動作確認用。配布しない(地形のデータは、各出典の条件に従う)。
README

# 整合性の一覧(別 PC で bash run.sh --verify)。MANIFEST.sha256 自身は含めない
( cd "$DEST" && find . -type f ! -name MANIFEST.sha256 -print0 | LC_ALL=C sort -z | xargs -0 sha256sum > MANIFEST.sha256 )

if [ "$VERIFY" = "1" ]; then
	# JP: 起動の確認。ユーザーデータは、使い捨ての複製で行う(キットの userdata/ に、設定などを書かせない)
	if [ "$WITH_GODOT" = "1" ]; then VGODOT="${DEST}/godot/$(basename "$GODOT_BIN")"; else VGODOT="$(command -v godot4 || true)"; fi
	if [ -z "$VGODOT" ]; then
		echo "起動の確認を省く(Godot が見つからない)" >&2
	else
		TMPD="$(mktemp -d)"
		trap 'rm -rf "${TMPD:?}"' EXIT
		cp -r "${DEST}/userdata" "${TMPD}/userdata"
		echo "起動を確認中(headless)..."
		LOG="${TMPD}/log.txt"
		if ! ( cd "$TMPD" && XDG_DATA_HOME="${TMPD}/userdata" "$VGODOT" --headless --quit-after 120 --path "${DEST}/game" > "$LOG" 2>&1 ); then
			echo "起動に失敗しました:" >&2; cat "$LOG" >&2; exit 1
		fi
		if grep -qE "ERROR|SCRIPT ERROR|WARNING: 地形" "$LOG"; then
			echo "起動時にエラー・警告が出ました:" >&2; cat "$LOG" >&2; exit 1
		fi
		# 起動の確認で作られたインポートキャッシュは、キットに残さない(別 PC で作り直す)
		rm -rf "${DEST:?}/game/.godot"
		# 検証は、MANIFEST の対象を変えない(.godot は一覧にない)
		( cd "$DEST" && sha256sum --quiet -c MANIFEST.sha256 ) && echo "OK: 起動の確認、一覧(MANIFEST.sha256)の確認"
	fi
fi

if [ "$MAKE_TAR" = "1" ]; then
	tar czf "${DEST}.tar.gz" -C "$RELEASE_ROOT" "${NAME}-kit"
	echo "固めました: ${DEST}.tar.gz($(du -h "${DEST}.tar.gz" | cut -f1))"
fi

echo "作成しました: ${DEST}($(du -sh "$DEST" | cut -f1))"
echo "別 PC へ: フォルダごとコピーして、cd <フォルダ> && bash run.sh --verify && bash run.sh"
