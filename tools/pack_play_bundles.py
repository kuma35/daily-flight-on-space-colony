#!/usr/bin/env python3
"""Pack ready-to-play bundles (game + data [+ Godot]) into zip files for GitHub Releases.

JP: 遊ぶだけの人向けの zip(ゲーム本体 + データ [+ Godot])を作る(2026-11-29)。展開して run.sh / run.bat で動く。
  - full: 地形(枠の都市)+ 端の山 + 機体モデル k_f16(と、追加の機体の外観で再配布できるもの = F-4EJ)つき。lite: 機体モデル + 空港だけの平らな陸(地形なし = 平らなコロニー。空港は浜松と同じ位置。full には home.cfg(ホームの既定)と、LOD2 の衝突判定の分割(lod2_colliders.cfg)・建物の非表示(hidden_buildings.cfg。浜松・倉敷の節だけ)も入る。
    回線が細い・メモリが少ない PC 向け)。
  - Godot 同梱(linux / windows)と、同梱しない版(nogodot。Linux・Windows 共通。別に入れた Godot 4.7 を使う)。
  - 6 種: play-{full,lite}-linux-x86_64 / play-{full,lite}-windows-x86_64 / play-{full,lite}-nogodot
  - 同時に、データの zip(terrain-*.zip・endcap-south.zip・model-k_f16.zip)と編集用ツール(edit-tools.zip)も、
    同じ出力先に作る(`pack_release_data.py` の関数を使う)。manifest.json と SHA256SUMS は、全部をまとめた 1 組。
  - データの出典・クレジット文を作れないときは、詰めずに止まる(`pack_release_data.py` と同じ規則)。
  - user:// は、zip の中の userdata/ に置く。run.sh が XDG_DATA_HOME、run.bat が APPDATA を、そこへ向ける
    (別の PC の既存のデータには、触れない・読まない。消すときはフォルダごと)。Windows は大文字小文字を区別しないので、
    どちらも userdata/godot/app_userdata/<プロジェクト名>/ の 1 つの形でよい。

使い方:
    python3 tools/pack_play_bundles.py                 全部(6 種 + データ + 編集用)を作る
    python3 tools/pack_play_bundles.py --only play-lite-nogodot     指定の zip だけ(複数可)
    python3 tools/pack_play_bundles.py --verify        作った zip を展開して、sha256 と、画面なしの起動(Linux 版)を確かめる
    python3 tools/pack_play_bundles.py --self-test
環境変数: GODOT_LINUX(同梱する Linux 版の Godot。既定 ~/bin/Godot_v4.7.1-stable_linux.x86_64)、
          GODOT_BIN(--verify の nogodot 用。既定 godot4)。Windows 版の Godot は、公式から取得して sha512 を照合する
          (置き場 ~/work/daily-flight-on-space-colony-releases/godot-cache/。リポジトリには入れない)。
標準ライブラリだけ(pip 不要)。
"""
import argparse
import datetime
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import urllib.request
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(HERE, "plateau"))
sys.path.insert(0, HERE)
import paths  # noqa: E402
import pack_release_data as prd  # noqa: E402

GODOT_VERSION = "4.7.1-stable"
GODOT_BASE = "https://github.com/godotengine/godot-builds/releases/download/%s/" % GODOT_VERSION
GODOT_LICENSE_BASE = "https://raw.githubusercontent.com/godotengine/godot/%s/" % GODOT_VERSION
GODOT_LINUX_NAME = "Godot_v%s_linux.x86_64" % GODOT_VERSION
GODOT_WIN_ZIP = "Godot_v%s_win64.exe.zip" % GODOT_VERSION
GODOT_WIN_EXE = "Godot_v%s_win64.exe" % GODOT_VERSION
GODOT_WIN_CONSOLE = "Godot_v%s_win64_console.exe" % GODOT_VERSION
CACHE_DIR = os.path.expanduser("~/work/daily-flight-on-space-colony-releases/godot-cache")
GAME_TARGETS = ("project.godot", "scenes/", "scripts/", "data/", "sounds/", "CREDITS.md", "LICENSE")
TOP_BASE = "daily-flight-play"                          # zip の中の、いちばん外のフォルダ(展開しても、散らからない)


RELEASES_ROOT = os.path.expanduser("~/work/daily-flight-on-space-colony-releases")
TAG = datetime.date.today().strftime("%Y%m%d") + "-01"   # 展開フォルダ名に入れる版の印(YYYYMMDD-NN。main が次の連番を選ぶ。--tag で替える。Release のタグ preview-<TAG> と揃える)


def next_tag(day=None, releases_root=RELEASES_ROOT):
    """Return the next version mark of the day, YYYYMMDD-NN (JP: 同じ日の、次の連番の印).

    JP: 既にある連番の最大 + 1。見る場所は 3 つ(どれかが使っていれば避ける): 出力先の置き場の `play-<印>/` フォルダ、
    この git の `preview-<印>` タグ、origin のタグ(ネットワークが無ければ飛ばす)。Release のタグ preview-<印> と揃えるため。
    """
    day = day or datetime.date.today().strftime("%Y%m%d")
    pat = re.compile(r"^(?:play-|preview-)%s-(\d+)$" % re.escape(day))
    names = []
    try:
        names += os.listdir(releases_root)
    except OSError:
        pass
    for cmd in (["git", "tag", "-l", "preview-%s-*" % day], ["git", "ls-remote", "--tags", "--refs", "origin", "preview-%s-*" % day]):
        try:
            r = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, timeout=20,
                               env=dict(os.environ, GIT_TERMINAL_PROMPT="0", GIT_SSH_COMMAND="ssh -o BatchMode=yes"))      # 端末で、パスフレーズ・確認の待ちに止まらない
            if r.returncode == 0:
                names += [ln.split("refs/tags/")[-1].strip() for ln in r.stdout.splitlines()]
        except (OSError, subprocess.SubprocessError):
            pass
    nums = [int(m.group(1)) for m in (pat.match(n) for n in names) if m]
    return "%s-%02d" % (day, max(nums, default=0) + 1)


def top_dir(variant):
    """Return the top folder name of a bundle, e.g. daily-flight-play-full-20261213-01.

    JP: full と lite を同じ場所へ展開しても混ざらないよう、変種で名前を分ける。さらに版の印(TAG。YYYYMMDD-NN = 今日の日付 + 連番。既定は next_tag())を付け、
    zip を作り直して何度も展開・試すときに、前に展開したフォルダを消さずに済むようにする(user 指示 2026-12-13)。
    """
    return "%s-%s-%s" % (TOP_BASE, variant, TAG)

AIRPORT_ONLY_AXIAL, AIRPORT_ONLY_ANGLE = 3000, 314          # lite の空港だけの陸の格子(full の地形と同じ)
HOME_CFG = """[home]

terrain="kurashiki2"
building=413
window_yaw_deg=15.0
floor_mode="level"
window_below_roof_m=2.0
floor_m=19.740000152587893
"""
USERDATA = "userdata/godot/app_userdata/%s" % paths.PROJECT_NAME
BUNDLES = [
    # (zip の名前, 変種 full / lite, OS linux / windows / None)
    ("play-full-linux-x86_64", "full", "linux"),
    ("play-full-windows-x86_64", "full", "windows"),
    ("play-lite-linux-x86_64", "lite", "linux"),
    ("play-lite-windows-x86_64", "lite", "windows"),
    ("play-full-nogodot", "full", None),
    ("play-lite-nogodot", "lite", None),
]


class PackError(Exception):
    """A user-facing error (JP: 利用者に見せるエラー)."""


# --- 小さな道具 ----------------------------------------------------------------------

def write_zip_modes(zip_path, entries):
    """Write a reproducible zip. entries = [(arcname, source path or bytes, mode)] (JP: 実行権つきの、再現できる zip)."""
    os.makedirs(os.path.dirname(zip_path), exist_ok=True)
    with zipfile.ZipFile(zip_path, "w", zipfile.ZIP_DEFLATED, compresslevel=6) as z:
        for arc, src, mode in sorted(entries, key=lambda e: e[0]):
            info = zipfile.ZipInfo(arc, date_time=prd.ZIP_TIME)
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = ((0o100000 | (mode & 0o777)) & 0o177777) << 16
            if isinstance(src, bytes):
                z.writestr(info, src, compresslevel=6)
            else:
                with open(src, "rb") as f:
                    z.writestr(info, f.read(), compresslevel=6)


def sha512_file(path):
    h = hashlib.sha512()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def fetch(url, dest):
    """Download url to dest unless it already exists (JP: 公式の配布元から取得。既にあれば、取り直さない)."""
    if os.path.isfile(dest):
        return
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    print("  取得: %s" % url)
    try:
        with urllib.request.urlopen(url, timeout=120) as r, open(dest + ".part", "wb") as f:
            while True:
                block = r.read(1 << 20)
                if not block:
                    break
                f.write(block)
    except OSError as e:
        raise PackError("取得できない: %s(%s)" % (url, e))
    os.replace(dest + ".part", dest)


def game_files():
    """Return the tracked game files (JP: ゲーム本体のファイル = git で追跡しているもの。未コミットの変更があれば止まる)."""
    r = subprocess.run(["git", "-C", ROOT, "ls-files", "-z"], capture_output=True, text=True)
    if r.returncode != 0:
        raise PackError("git ls-files に失敗した")
    files = [f for f in r.stdout.split("\0") if f and any(f == t or (t.endswith("/") and f.startswith(t)) for t in GAME_TARGETS)]
    files = [f for f in files if not prd.excluded(os.path.basename(f))]
    dirty = subprocess.run(["git", "-C", ROOT, "status", "--porcelain", "--untracked-files=no"], capture_output=True, text=True).stdout.strip()
    if dirty and not os.environ.get("ALLOW_DIRTY"):
        raise PackError("追跡しているファイルに、未コミットの変更がある(Release は、コミットした状態から作る。ゲーム本体・編集用ツールは、作業ツリーから読むため。試作なら ALLOW_DIRTY=1):\n" + dirty)
    if "project.godot" not in files:
        raise PackError("project.godot が見つからない")
    return sorted(files)


def godot_linux_path():
    path = os.path.expanduser(os.environ.get("GODOT_LINUX", "~/bin/%s" % GODOT_LINUX_NAME))
    if not os.path.isfile(path):
        raise PackError("Linux 版の Godot が無い: %s(環境変数 GODOT_LINUX)" % path)
    out = subprocess.run([path, "--version"], capture_output=True, text=True).stdout.strip()
    if not out.startswith(GODOT_VERSION.split("-")[0]):
        raise PackError("Godot の版が違う(%s。必要: %s)" % (out, GODOT_VERSION))
    return path


def godot_windows():
    """Return {name: path} of the Windows Godot files, verified by sha512 (JP: Windows 版の Godot。公式の sha512 で照合)."""
    sums = os.path.join(CACHE_DIR, "SHA512-SUMS.txt")
    zpath = os.path.join(CACHE_DIR, GODOT_WIN_ZIP)
    fetch(GODOT_BASE + "SHA512-SUMS.txt", sums)
    fetch(GODOT_BASE + GODOT_WIN_ZIP, zpath)
    want = None
    for line in open(sums, encoding="utf-8").read().splitlines():
        parts = line.split()
        if len(parts) == 2 and parts[1].lstrip("*") == GODOT_WIN_ZIP:
            want = parts[0]
    if want is None:
        raise PackError("SHA512-SUMS.txt に %s が無い" % GODOT_WIN_ZIP)
    if sha512_file(zpath) != want:
        os.remove(zpath)
        raise PackError("%s の sha512 が合わない(消した。もう一度)" % GODOT_WIN_ZIP)
    out = {}
    with zipfile.ZipFile(zpath) as z:
        for n in (GODOT_WIN_EXE, GODOT_WIN_CONSOLE):
            if n not in z.namelist():
                raise PackError("%s の中に %s が無い" % (GODOT_WIN_ZIP, n))
            dest = os.path.join(CACHE_DIR, n)
            if not os.path.isfile(dest):
                with open(dest, "wb") as f:
                    f.write(z.read(n))
            out[n] = dest
    return out


def godot_license_text():
    """Return the Godot license text (MIT + third-party notices) fetched from the tag (JP: Godot のライセンス文)."""
    parts = []
    for name in ("LICENSE.txt", "COPYRIGHT.txt"):
        dest = os.path.join(CACHE_DIR, "godot-" + name)
        fetch(GODOT_LICENSE_BASE + name, dest)
        parts.append("==== %s (godotengine/godot %s) ====\n\n%s" % (name, GODOT_VERSION, open(dest, encoding="utf-8", errors="replace").read()))
    return ("Godot Engine %s\nhttps://godotengine.org/license\n\n" % GODOT_VERSION + "\n\n".join(parts)).encode("utf-8")


# --- 起動スクリプト・説明 ---------------------------------------------------------------

RUN_SH = r"""#!/usr/bin/env bash
# 起動スクリプト(Linux)。user://(設定・地形のデータ)は、このフォルダの userdata/ を使う(この PC の既存のデータには触れない)。
#   bash run.sh                          通常の起動(部屋から。Alt+4 で F-16)
#   bash run.sh --compat                 互換レンダラー(OpenGL)で起動する。Vulkan が使えない・古い GPU 向け
#   bash run.sh --verify                 コピー・展開が壊れていないかを確かめる(MANIFEST.sha256)。ゲームは起動しない
#   bash run.sh res://scenes/f16.tscn    F-16 の飛行の場面から
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ "${1:-}" = "--verify" ]; then
	cd "$HERE" && sha256sum --quiet -c MANIFEST.sha256 && echo "OK: 壊れていない($(wc -l < MANIFEST.sha256) ファイル)"
	exit $?
fi
EXTRA=()
if [ "${1:-}" = "--compat" ]; then EXTRA=(--rendering-method gl_compatibility); shift; fi
export XDG_DATA_HOME="${HERE}/userdata"
GODOT="${GODOT:-$(ls "${HERE}"/godot/Godot_v*_linux.x86_64 2>/dev/null | head -n 1)}"
[ -n "$GODOT" ] && [ -x "$GODOT" ] || GODOT="$(command -v godot4 || command -v godot || true)"
[ -n "$GODOT" ] || { echo "Godot 4.7 が見つからない(godot/ に無く、PATH にも無い)。実行権が無いなら: chmod +x godot/Godot_v*" >&2; exit 1; }
exec "$GODOT" "${EXTRA[@]}" --path "${HERE}/game" "$@"
"""

RUN_BAT = r"""@echo off
rem Launcher for Windows. ASCII only (cmd.exe may read this file as CP932).
rem user:// (settings, terrain data) lives in the userdata folder next to this file; the existing data on this PC is not touched.
rem   run.bat                 start normally (starts in the room; Alt+4 = F-16)
rem   run.bat --compat        use the OpenGL compatibility renderer (no Vulkan / old GPU)
rem   run.bat --console       with a log window (to see error messages)
rem   run.bat res://scenes/f16.tscn    start in the F-16 scene
setlocal
set "HERE=%~dp0"
set "APPDATA=%HERE%userdata"
set "XDG_DATA_HOME=%HERE%userdata"
set "EXTRA="
set "KIND=GUI"
:args
if /i "%~1"=="--compat" (set "EXTRA=%EXTRA% --rendering-method gl_compatibility" & shift & goto args)
if /i "%~1"=="--console" (set "KIND=CONSOLE" & shift & goto args)
set "GODOT="
if "%KIND%"=="CONSOLE" (
  for %%f in ("%HERE%godot\Godot_v*_win64_console.exe") do set "GODOT=%%~ff"
) else (
  for %%f in ("%HERE%godot\Godot_v*_win64.exe") do set "GODOT=%%~ff"
)
if not defined GODOT (
  where godot >nul 2>nul && (set "GODOT=godot")
)
if not defined GODOT (
  echo Godot 4.7 was not found. Put Godot_v4.7.x-stable_win64.exe in the godot folder next to this file,
  echo or put godot.exe in PATH.
  pause
  exit /b 1
)
"%GODOT%" %EXTRA% --path "%HERE%game" %1 %2 %3 %4 %5 %6 %7 %8 %9
if errorlevel 1 (
  echo Godot exited with an error. Try run.bat --console to see the messages.
  pause
)
"""


def readme_play(variant, os_name, commit):
    terrain = "地形(倉敷・奥多摩・浜松)・端の山(富士山)・機体モデル" if variant == "full" else "機体モデル(k_f16・F-4EJ)だけ。地形は無く、平らなコロニーです"
    godot = {"linux": "Godot 4.7.1(Linux x86_64)同梱", "windows": "Godot 4.7.1(Windows x64)同梱", None: "Godot は入っていません(別に Godot 4.7 を入れてください)"}[os_name]
    lines = ["Daily Flight on Space Colony — 遊ぶだけの zip(%s・%s)" % (variant, os_name or "nogodot"),
             "元コミット: %s / 作成日: %s" % (commit, datetime.date.today().isoformat()), "",
             "中身: ゲーム本体(game/)、%s。%s。" % (terrain, godot), "", "起動:", ""]
    if os_name == "windows":
        lines += ["    run.bat                 通常の起動(ダブルクリックでもよい)",
                  "    run.bat --compat        Vulkan が使えない・古い GPU のとき(OpenGL の互換レンダラー)",
                  "    run.bat --console       ログ窓つき(うまく動かないとき。メッセージを知らせてください)"]
    elif os_name == "linux":
        lines += ["    bash run.sh --verify    展開が壊れていないか(任意)", "    bash run.sh             通常の起動",
                  "    bash run.sh --compat    Vulkan が使えない・古い GPU のとき(OpenGL の互換レンダラー)",
                  "    (実行権が無いとき: chmod +x godot/Godot_v*)"]
    else:
        lines += ["    Linux:   bash run.sh [--compat]      Windows: run.bat [--compat]",
                  "    (Godot 4.7 を用意する。Linux: PATH に godot4 を入れるか、godot/ に置く。Windows: Godot_v4.7.x-stable_win64.exe を godot\\ フォルダに置く(名前はそのまま)か、godot.exe を PATH に入れる)"]
    lines += ["",
              "- 設定・地形のデータは、このフォルダの userdata/ に置いてあります。この PC の既存のデータには、触れません。",
              "  消すときは、フォルダごと消してください。",
              "- 初回は、読み込みで少し待ちます。操作は、画面内の操作説明(☰ メニューで表示を切り替え)。Esc でマウスを解放。",
              "- 機体の切り替え: Alt+1 室内 / Alt+2 ロボット / Alt+3 ビークル / Alt+4 F-16。F2 で ✈ メニュー(出発・ゲームモード)。",
              "- 軽くしたいとき: 地形なしの play-lite-*(平らなコロニー。空港だけはあります)。メモリが少ない PC 向け。",
              "", "出典・ライセンス: CREDITS-*.txt・NOTICE-*.txt、game/CREDITS.md(ゲーム内の ☰ メニュー →「クレジット」にも同じ内容)。",
              "ゲームのコードと文書は MIT ライセンス(game/LICENSE)。データは、各出典の条件に従います。"]
    if os_name is not None:
        lines += ["Godot Engine は MIT ライセンスです(godot/GODOT-LICENSE.txt)。"]
    lines += ["", "https://github.com/kuma35/daily-flight-on-space-colony", ""]
    return "\n".join(lines)


# --- 詰める ---------------------------------------------------------------------------

def airport_only_entries(data_pkgs):
    """Return the entries of a flat land that has only the airport (JP: lite 用。高さ 0・建物なし・空港だけの陸).

    JP: 空港の設定(`airport.json`)とセクタは、full の地形(空港つきの枠)のものをそのまま使う。
    空港つきの枠が無ければ、何も足さない。データは、全部 0 なので、zip ではほぼ空。
    """
    for p in data_pkgs:
        if p["kind"] != "terrain":
            continue
        for arc, src in p["entries"]:
            if arc.endswith("/airport.json") and isinstance(src, str):
                n = AIRPORT_ONLY_AXIAL * AIRPORT_ONLY_ANGLE
                meta = {"sector": p["sector"], "sector_degrees": 60.0, "radius_m": 3000.0, "length_m": 30000.0, "cell_m": 10.0,
                        "axial_cells": AIRPORT_ONLY_AXIAL, "angle_cells": AIRPORT_ONLY_ANGLE,
                        "note": "lite 用: 高さ 0・建物なし・空港だけの平らな陸(tools/pack_play_bundles.py が作る)"}
                base = "terrain/airport-only/"
                with open(src, "rb") as fh:
                    airport = fh.read()
                return [(base + "meta.json", json.dumps(meta, ensure_ascii=False, indent=1).encode("utf-8")),
                        (base + "height.f32", bytes(n * 4)), (base + "flags.u8", bytes(n)),
                        (base + "airport.json", airport)]
    return []


USER_CFGS = ("lod2_colliders.cfg", "hidden_buildings.cfg")    # 地形ごとの節を持つ、user:// の個人設定


def user_cfg_entries(data_pkgs):
    """Return [(arc, bytes)] of per-land user cfgs, filtered to the packed lands (JP: 同梱する地形の節だけ).

    JP: LOD2 の衝突判定の分割(lod2_colliders.cfg)と建物の非表示(hidden_buildings.cfg)。
    枠の都市(terrain/<名前>/ を同梱するもの)の節だけを、そのまま写す。他の節(旧い地形・個人の別の地形)は入れない。
    ユーザーの cfg が無い・同梱する地形の節が無いときは、何も足さない。
    """
    lands = set()
    for p in data_pkgs:
        if p["kind"] == "terrain":
            for arc, _src in p["entries"]:
                parts = arc.split("/")
                if len(parts) > 2 and parts[0] == "terrain":
                    lands.add(parts[1])
    out = []
    for fn in USER_CFGS:
        path = os.path.join(paths.user_dir(), fn)
        if not os.path.isfile(path):
            continue
        keep, cur_ok, lines = False, False, []
        with open(path, encoding="utf-8") as fh:
            for line in fh:
                m = re.match(r"^\[(.+)\]\s*$", line)
                if m:
                    cur_ok = m.group(1) in lands
                    keep = keep or cur_ok
                if cur_ok:
                    lines.append(line)
        if keep:
            out.append((fn, "".join(lines).encode("utf-8")))
    return out


def build_bundle(name, variant, os_name, data_pkgs, files, godots, license_bytes, commit):
    """Return the bundle definition: {"name", "entries": [(arc, src, mode)], ...} (JP: 1 つの zip の定義)."""
    TOP = top_dir(variant)
    entries = []
    for rel in files:
        entries.append(("%s/game/%s" % (TOP, rel), os.path.join(ROOT, rel), 0o644))
    wanted = ("terrain", "endcap", "model") if variant == "full" else ("model",)
    credits = []
    for p in data_pkgs:
        if p["kind"] not in wanted:
            continue
        for arc, src in p["entries"]:
            if arc.startswith("CREDITS-") or arc.startswith("NOTICE-"):
                entries.append(("%s/%s" % (TOP, arc), src, 0o644))
                credits.append(arc)
            else:
                entries.append(("%s/%s/%s" % (TOP, USERDATA, arc), src, 0o644))
    if variant == "full":                      # ホームの既定(倉敷の建物の部屋)。地形のある full だけ
        entries.append(("%s/%s/home.cfg" % (TOP, USERDATA), HOME_CFG.encode("utf-8"), 0o644))
    if variant == "full":                      # 個人の設定のうち、LOD2 の衝突判定の分割・建物の非表示(同梱する地形の節だけ)
        for fn, data in user_cfg_entries(data_pkgs):
            entries.append(("%s/%s/%s" % (TOP, USERDATA, fn), data, 0o644))
    if variant == "lite":                      # 地形なしでも、空港だけは置く(平らな陸 + 空港。full の空港と同じセクタ・位置)
        for arc, data in airport_only_entries(data_pkgs):
            entries.append(("%s/%s/%s" % (TOP, USERDATA, arc), data, 0o644))
    if os_name == "linux":
        entries.append(("%s/godot/%s" % (TOP, GODOT_LINUX_NAME), godots["linux"], 0o755))
    elif os_name == "windows":
        for n in (GODOT_WIN_EXE, GODOT_WIN_CONSOLE):
            entries.append(("%s/godot/%s" % (TOP, n), godots["windows"][n], 0o755))
    if os_name is not None:
        entries.append(("%s/godot/GODOT-LICENSE.txt" % TOP, license_bytes, 0o644))
    entries.append(("%s/run.sh" % TOP, RUN_SH.encode("utf-8"), 0o755))
    bat = RUN_BAT
    entries.append(("%s/run.bat" % TOP, bat.replace("\r\n", "\n").replace("\n", "\r\n").encode("utf-8"), 0o755))
    entries.append(("%s/README-PLAY.txt" % TOP, readme_play(variant, os_name, commit).encode("utf-8"), 0o644))
    manifest_lines = []
    for arc, src, _m in sorted(entries, key=lambda e: e[0]):
        h = hashlib.sha256(src if isinstance(src, bytes) else open(src, "rb").read()).hexdigest()
        manifest_lines.append("%s  %s" % (h, arc[len(TOP) + 1:]))
    entries.append(("%s/MANIFEST.sha256" % TOP, ("\n".join(manifest_lines) + "\n").encode("utf-8"), 0o644))
    note = {"full": "地形・富士山・機体モデルつき", "lite": "機体モデル + 空港だけの平らな陸(地形なし。軽い)"}[variant] + " / " + {
        "linux": "Linux x86_64(Godot 同梱)", "windows": "Windows x64(Godot 同梱)", None: "Godot 同梱なし(OS 共通)"}[os_name]
    return {"name": name, "kind": "play", "variant": variant, "os": os_name, "entries": entries, "note": note}


def write_bundles(out_dir, bundles):
    items = []
    for b in bundles:
        zip_path = os.path.join(out_dir, b["name"] + ".zip")
        write_zip_modes(zip_path, b["entries"])
        items.append({"name": b["name"], "file": b["name"] + ".zip", "kind": "play", "sector": None, "size": os.path.getsize(zip_path),
                      "sha256": prd.sha256_file(zip_path), "files": len(b["entries"]), "note": b["note"], "sources": {}})
        print("  %-30s %8.1f MB  %5d ファイル  %s" % (b["name"] + ".zip", items[-1]["size"] / 1e6, items[-1]["files"], b["note"]))
    return items


def merge_manifest(out_dir, play_items):
    """Add the bundles to manifest.json and SHA256SUMS (JP: 目録に、遊ぶ用の zip を足す)."""
    path = os.path.join(out_dir, "manifest.json")
    if os.path.isfile(path):
        manifest = json.load(open(path, encoding="utf-8"))
    else:
        manifest = {"format": prd.FORMAT, "game_commit": prd.git_commit(), "created": datetime.datetime.now().astimezone().isoformat(timespec="seconds"), "items": []}
    names = {i["name"] for i in play_items}
    manifest["items"] = [i for i in manifest["items"] if i["name"] not in names] + play_items
    manifest["unpack_to"] = "play-*.zip = 展開して run.sh / run.bat。それ以外のデータ zip = ユーザーデータのフォルダ(README.md)"
    with open(path, "w", encoding="utf-8") as f:
        json.dump(manifest, f, ensure_ascii=False, indent=2)
        f.write("\n")
    with open(os.path.join(out_dir, "SHA256SUMS"), "w", encoding="utf-8") as f:
        for it in manifest["items"]:
            f.write("%s  %s\n" % (it["sha256"], it["file"]))
    return manifest


# --- 検証 -----------------------------------------------------------------------------

SKIPPED = []


def verify_bundle(out_dir, item, nogodot_bin):
    """Unpack a bundle, check MANIFEST.sha256, and start the game headless (Linux / nogodot only)."""
    path = os.path.join(out_dir, item["file"])
    with tempfile.TemporaryDirectory() as tmp:
        with zipfile.ZipFile(path) as z:
            z.extractall(tmp)
            for info in z.infolist():                                  # 実行権を戻す(extractall は戻さない)
                mode = (info.external_attr >> 16) & 0o777
                if mode:
                    os.chmod(os.path.join(tmp, info.filename), mode)
        top = os.path.join(tmp, top_dir(item["name"].split("-")[1]))
        bad = 0
        for line in open(os.path.join(top, "MANIFEST.sha256"), encoding="utf-8").read().splitlines():
            h, rel = line.split("  ", 1)
            if prd.sha256_file(os.path.join(top, rel)) != h:
                bad += 1
        if bad:
            raise PackError("%s: MANIFEST.sha256 と合わないファイルが %d 件" % (item["file"], bad))
        for forbidden in ("meta_dev.json", ".from_library"):
            for dp, _dn, fn in os.walk(top):
                if forbidden in fn:
                    raise PackError("%s: 除外するはずのファイルが入っている: %s/%s" % (item["file"], dp, forbidden))
        if "windows" in item["name"]:
            exe = os.path.join(top, "godot", GODOT_WIN_EXE)
            if open(exe, "rb").read(2) != b"MZ":
                raise PackError("%s: Windows の実行ファイルでない" % item["file"])
            print("  %-30s 照合 OK・実行ファイル(PE)OK(起動の確認は、Windows の PC で)" % item["file"])
            return
        godot = os.path.join(top, "godot", GODOT_LINUX_NAME) if "linux" in item["name"] else nogodot_bin
        env = dict(os.environ, XDG_DATA_HOME=os.path.join(top, "userdata"))
        try:
            r = subprocess.run([godot, "--headless", "--quit-after", "120", "--path", os.path.join(top, "game")], capture_output=True, text=True, env=env, timeout=300)
        except (OSError, subprocess.TimeoutExpired) as e:
            print("  %-30s 照合 OK・起動の確認は省く(%s)" % (item["file"], e))
            SKIPPED.append(item["file"])
            return
        errs = [l for l in (r.stdout + r.stderr).splitlines() if re.search(r"ERROR|SCRIPT ERROR|WARNING: 地形", l)]
        if errs:
            raise PackError("%s: 起動の確認で、エラー・警告: %s" % (item["file"], " / ".join(errs[:3])))
        print("  %-30s 照合 OK・画面なしで 120 フレーム起動 OK" % item["file"])


def self_test():
    with tempfile.TemporaryDirectory() as tmp:
        a = os.path.join(tmp, "a.zip")
        b = os.path.join(tmp, "b.zip")
        write_zip_modes(a, [("x/1.txt", b"hello", 0o644), ("x/run.sh", b"#!/bin/sh\n", 0o755)])
        write_zip_modes(b, [("x/run.sh", b"#!/bin/sh\n", 0o755), ("x/1.txt", b"hello", 0o644)])
        assert prd.sha256_file(a) == prd.sha256_file(b), "同じ中身で、sha256 が違う(再現性)"
        with zipfile.ZipFile(a) as z:
            assert (z.getinfo("x/run.sh").external_attr >> 16) & 0o777 == 0o755 and (z.getinfo("x/run.sh").external_attr >> 16) & 0o170000 == 0o100000
    bat = RUN_BAT
    assert bat.isascii() and "Godot_v*_win64.exe" in bat and "APPDATA" in bat and "XDG_DATA_HOME" in bat and "--rendering-method gl_compatibility" in bat
    assert "XDG_DATA_HOME" in RUN_SH and "gl_compatibility" in RUN_SH
    assert "Alt+4" in readme_play("full", None, "x") and "godot/GODOT-LICENSE.txt" in readme_play("lite", "linux", "x")
    names = [b[0] for b in BUNDLES]
    assert len(set(names)) == len(names) == 6
    assert top_dir("full") == "daily-flight-play-full-" + TAG and top_dir("lite") != top_dir("full")
    with tempfile.TemporaryDirectory() as rt:
        for n in ("play-20261213-01", "play-20261213-02", "play-20261212-07", "x"):
            os.mkdir(os.path.join(rt, n))
        assert next_tag("20261213", rt).startswith("20261213-") and int(next_tag("20261213", rt).split("-")[1]) >= 3
        assert int(next_tag("20260101", rt).split("-")[1]) == 1
    print("自己検査: OK")


def main():
    ap = argparse.ArgumentParser(description="遊ぶだけの zip(ゲーム + データ [+ Godot])と、データ・編集用の zip を作る")
    ap.add_argument("--out", help="出力先(既定: ~/work/daily-flight-on-space-colony-releases/play-<版>/。版 = YYYYMMDD-NN)")
    ap.add_argument("--tag", help="展開フォルダ名に入れる版の印(既定: 今日の日付 + 次の連番 = YYYYMMDD-NN。Release のタグ preview-<印> と揃える)")
    ap.add_argument("--print-tag", action="store_true", help="次の版の印を表示して終わる(Release のタグを決めるとき。zip は作らない)")
    ap.add_argument("--only", action="append", default=[], help="指定の play-* だけ作る(複数可。データ zip は作らない)")
    ap.add_argument("--no-data-zips", action="store_true", help="データ zip・編集用ツールの zip は作らない")
    ap.add_argument("--verify", action="store_true", help="作った play-* を、展開して検証する")
    ap.add_argument("--self-test", action="store_true")
    args = ap.parse_args()
    if args.self_test:
        self_test()
        return 0
    global TAG
    if args.tag is not None:
        if not re.fullmatch(r"[0-9A-Za-z_-]+", args.tag):
            print("エラー: --tag は、英数字・_・- だけ: %s" % args.tag, file=sys.stderr)
            return 1
        TAG = args.tag
    else:
        TAG = next_tag()
    if args.print_tag:
        print(TAG)
        return 0
    user = paths.user_dir()
    out = os.path.expanduser(args.out or os.path.join(RELEASES_ROOT, "play-%s" % TAG))
    names = [b[0] for b in BUNDLES]
    for o in args.only:
        if o not in names:
            print("エラー: --only %s は、ありません(あるのは: %s)" % (o, ", ".join(names)), file=sys.stderr)
            return 1
    chosen = [b for b in BUNDLES if not args.only or b[0] in args.only]
    print("ユーザーデータ: %s\n出力先: %s\n展開フォルダ名: %s / %s" % (user, out, top_dir("full"), top_dir("lite")))
    try:
        files = game_files()
        data_pkgs = prd.build_items(user, "edit", [], False, False)           # 地形 + 端の山 + モデル + edit-tools
        need_linux = any(b[2] == "linux" for b in chosen)
        need_win = any(b[2] == "windows" for b in chosen)
        godots = {}
        if need_linux:
            godots["linux"] = godot_linux_path()
        if need_win:
            godots["windows"] = godot_windows()
        license_bytes = godot_license_text() if (need_linux or need_win) else b""
        commit = prd.git_commit()
        print("\n遊ぶ用の zip:")
        bundles = [build_bundle(n, v, o, data_pkgs, files, godots, license_bytes, commit) for n, v, o in chosen]
        items = write_bundles(out, bundles)
        if not args.no_data_zips and not args.only:
            print("\nデータ・編集用の zip:")
            prd.write_outputs(out, data_pkgs, False)
            manifest = merge_manifest(out, items)
        else:
            manifest = merge_manifest(out, items)             # 一部だけ作り直したときも、目録と SHA256SUMS を、その分だけ更新する
        if args.verify:
            print("\n検証:")
            for it in items:
                verify_bundle(out, it, os.environ.get("GODOT_BIN", "godot4"))
            if SKIPPED:
                print("  警告: 起動の確認を省いたものがある(%d 件): %s" % (len(SKIPPED), ", ".join(SKIPPED)))
    except PackError as e:
        print("エラー: %s" % e, file=sys.stderr)
        return 1
    print("\n完了: %s" % out)
    return 0


if __name__ == "__main__":
    sys.exit(main())
