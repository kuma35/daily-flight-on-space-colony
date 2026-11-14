"""Where the data and the game's user data live (shared by the tools).

JP: ツールが使う場所を 1 か所で決める(都市の固有値・固定の個人パスを、各ツールに書かない)。
  - データ置き場(PLATEAU 由来の生データ・帯・建物・写真。git の外): 環境変数 `FLIGHT_DATA`、なければ
    `~/work/daily-flight-on-space-colony-data/plateau`(これまでの置き場。2026-11-14 以降もそのまま)。
  - ゲームのユーザーデータ(Godot の `user://`): 環境変数 `FLIGHT_USERDATA`、なければ Godot の既定
    (`$XDG_DATA_HOME` または `~/.local/share` の `godot/app_userdata/Daily Flight on Space Colony`)。
"""
import os

PROJECT_NAME = "Daily Flight on Space Colony"


def data_root():
    """Return the data root directory (JP: データ置き場)."""
    return os.path.expanduser(os.environ.get("FLIGHT_DATA") or "~/work/daily-flight-on-space-colony-data/plateau")


def user_dir():
    """Return the game's user data directory, i.e. user:// (JP: ゲームのユーザーデータ)."""
    env = os.environ.get("FLIGHT_USERDATA")
    if env:
        return os.path.expanduser(env)
    base = os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share")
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
