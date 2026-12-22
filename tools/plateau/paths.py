"""Where the data and the game's user data live (shared by the tools).

JP: ツールが使う場所を 1 か所で決める(都市の固有値・固定の個人パスを、各ツールに書かない)。
  - データ置き場(PLATEAU 由来の生データ・帯・建物・写真。git の外): 環境変数 `FLIGHT_DATA`、なければ
    `~/work/daily-flight-on-space-colony-data/plateau`(これまでの置き場。2026-11-14 以降もそのまま)。
  - ゲームのユーザーデータ(Godot の `user://`): 環境変数 `FLIGHT_USERDATA`。なければ `FLIGHT_PLAY`(遊ぶ用の zip を
    展開したフォルダ)の中の `userdata/`。どちらも無ければ Godot の既定
    (Linux: `$XDG_DATA_HOME` または `~/.local/share` の `godot/app_userdata/Daily Flight on Space Colony`。
    Windows: `%APPDATA%\\Godot\\app_userdata\\Daily Flight on Space Colony`)。
"""
import os
import sys

PROJECT_NAME = "Daily Flight on Space Colony"


def data_root():
    """Return the data root directory (JP: データ置き場)."""
    return os.path.expanduser(os.environ.get("FLIGHT_DATA") or "~/work/daily-flight-on-space-colony-data/plateau")


def user_dir():
    """Return the game's user data directory, i.e. user:// (JP: ゲームのユーザーデータ)."""
    env = os.environ.get("FLIGHT_USERDATA")
    if env:
        return os.path.expanduser(env)
    play = os.environ.get("FLIGHT_PLAY")
    if play:                                              # 遊ぶ用の zip は、run.sh / run.bat が user:// を中の userdata/ へ向ける
        play = os.path.abspath(os.path.expanduser(play.strip('"')))
        if not os.path.isdir(os.path.join(play, "game")):  # 指定違いのまま、別の場所へ書かない
            raise SystemExit("FLIGHT_PLAY は、遊ぶ用の zip を展開したフォルダ(game/ がある)を指定する: %s" % play)
        godot = "Godot" if sys.platform == "win32" else "godot"  # win-ok: OS ごとの Godot のフォルダ名
        return os.path.join(play, "userdata", godot, "app_userdata", PROJECT_NAME)
    if sys.platform == "win32":                           # Godot の既定: %APPDATA%\\Godot\\app_userdata\\<名前>
        base = os.environ.get("APPDATA") or os.path.expanduser("~/AppData/Roaming")
        return os.path.join(base, "Godot", "app_userdata", PROJECT_NAME)
    if sys.platform == "darwin":
        return os.path.join(os.path.expanduser("~/Library/Application Support"), "Godot", "app_userdata", PROJECT_NAME)
    base = os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share")  # win-ok: Linux の既定
    return os.path.join(base, "godot", "app_userdata", PROJECT_NAME)


def cache_dir(kind):
    """Return the cache directory of a kind, e.g. 'dem' (JP: キャッシュの置き場)."""
    return os.path.join(data_root(), "cache", kind)


def terrain_path(name):
    """Return the folder of a terrain by name: user://terrain/<name> (in use) or user://terrain_library/<name> (stored).

    JP: 地形の名前(都市名)から、フォルダを返す。ゲームが読む `user://terrain/<名前>`(あれば)、なければ、しまってある
    `user://terrain_library/<名前>`。どちらも無ければ、前者(存在しないパス)を返す。
    """
    used = os.path.join(user_dir(), "terrain", name)
    lib = os.path.join(user_dir(), "terrain_library", name)
    return used if os.path.isdir(used) or not os.path.isdir(lib) else lib


def mp_context():
    """Return a multiprocessing context: fork where it exists, else spawn (JP: 並列処理の context。fork があれば fork、Windows は spawn).

    JP: 環境変数 `FLIGHT_MP_START=spawn` で、Linux でも spawn を強制できる(Windows と同じ条件の検査用。`tools/checks/tools_selftest.py`)。
    """
    import multiprocessing as mp
    want = os.environ.get("FLIGHT_MP_START")
    if want not in mp.get_all_start_methods():
        want = "fork" if "fork" in mp.get_all_start_methods() else "spawn"
    return mp.get_context(want)


def console_safe():
    """Make printing Japanese never crash on a narrow console encoding (JP: 日本語の print が、端末の文字コードで落ちないようにする).

    JP: リダイレクト・パイプ(端末でない)のときは UTF-8 にする(ログを読めるように)。端末のときは文字コードを変えず、
    表せない文字を `?` にする。Windows の Python 3.12 は、パイプの既定が cp1252 で、日本語の print が UnicodeEncodeError になる。
    """
    for st in (sys.stdout, sys.stderr):
        if hasattr(st, "reconfigure"):
            try:
                if st.isatty():
                    st.reconfigure(errors="replace")
                else:
                    st.reconfigure(encoding="utf-8", errors="replace")
            except (OSError, ValueError):
                pass
