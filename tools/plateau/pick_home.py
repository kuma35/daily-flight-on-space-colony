"""Pick the building that the indoor room belongs to, and write user://home.cfg.

JP: 屋内(部屋)を置く建物を選び、`home.cfg`(Godot の `user://home.cfg`)に書く。倉敷の中心(片 1 の中心 = 軸方向 0、角度 0)に近い建物のうち、
部屋(10.2 m 角、高さ 10 m)が入る大きさで、地面が平らな所のものを、近い順に出す。

使い方:
    python3 -I tools/plateau/pick_home.py <buildings.npy のフォルダ(<名前>_bldg_strip)> --terrain kurashiki [--view] [--list 12] [--pick 1] [--write] [--yaw 0]
        [--floor-mode top|ground] [--below-roof 2.0]
  --list N: 候補を N 件、表で出す(既定 12)。--pick K: その表の K 番(1 起点)を選ぶ(既定 1)。--write: home.cfg を書く(無ければ、表を出すだけ)。
  --yaw: 窓の向きを、建物の向きから回す度数(既定 0。180 で反対側)。
  --view: 見晴らし順(高い建物 x 周囲の建物の多さ。窓の向きごとの、前方の建物の数も出す)。無ければ、倉敷の中心に近い順(1 階用)。
  --floor-mode: top(最上階。既定)か ground(1 階)。--below-roof: top のとき、屋根から窓の上辺までの距離(m。既定 2)。
候補の条件(中心順): 短辺 >= 13 m(部屋 10.2 m + 壁の余裕)、高さ >= 11 m、足跡内の高さの差(spread) <= 1.5 m、床の高さ(floor_h) <= 8 m(丘の上を避ける)。
見晴らし順の条件: 短辺 >= 13 m、高さ >= 20 m、spread <= 3 m、床 <= 10 m。点数 = 高さ x √(半径 400 m 以内の建物の数 + 1)。
中心からの距離 = 軸方向 a と、角度 θ の弧長(3000 m x θ)から。
home.cfg の書き込み先は `<ユーザーデータ>/home.cfg`(`paths.py`。既定は Linux の Godot のユーザーデータ `~/.local/share/godot/app_userdata/Daily Flight on Space Colony`。環境変数 `FLIGHT_USERDATA`。リポジトリの外。個人の設定)。
"""
import math
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import paths  # noqa: E402

CFG_PATH = os.path.join(paths.user_dir(), "home.cfg")
ROOM = 10.2


def candidates(table):
    """Return the candidate rows sorted by the distance from the centre (a = 0, theta = 0).

    JP: 条件に合う行を、中心(a = 0, θ = 0)からの距離の近い順に返す。table の列: a, θ°, 床の高さ, 幅, 奥行き, 高さ, yaw°, 元の番号, 段差。
    """
    a, th, floor_h, w, d, h, _, _, spread = (table[:, i] for i in range(9))
    ok = (np.minimum(w, d) >= ROOM + 2.8) & (h >= ROOM + 1.0) & (spread <= 1.5) & (floor_h <= 8.0)
    idx = np.nonzero(ok)[0]
    dist = np.hypot(a[idx], np.radians(th[idx]) * 3000.0)
    return idx[np.argsort(dist)], dist[np.argsort(dist)]


def view_candidates(table):
    """Return candidate rows ranked by the view: tall buildings among many buildings.

    JP: 見晴らしの順(高い建物ほど、周りに建物が多いほど、上)。戻り値: (行の並び, 半径 400 m 以内の建物の数, 全建物の座標)。
    """
    a, th, floor_h, w, d, h, _, _, spread = (table[:, i] for i in range(9))
    pts = np.column_stack([a, np.radians(th) * 3000.0])
    diff = pts[:, None, :] - pts[None, :, :]
    dens = (np.hypot(diff[:, :, 0], diff[:, :, 1]) < 400.0).sum(axis=1) - 1
    ok = (np.minimum(w, d) >= 13.0) & (h >= 20.0) & (spread <= 3.0) & (floor_h <= 10.0)
    idx = np.nonzero(ok)[0]
    score = h[idx] * np.sqrt(dens[idx] + 1.0)
    return idx[np.argsort(-score)], dens, pts


def facing_counts(table, row, pts, radius=600.0):
    """Return the number of buildings within the radius and +-45 degrees ahead of the window, for yaw offsets 0 and 180.

    JP: 窓の前方(左右 45° 以内、半径 radius m)の建物の数。窓の向き = 奥行きの向き(幅の向き × 上。2 次元では (−sin yaw, cos yaw))。0 と 180 度の両方。
    """
    yaw = math.radians(table[row, 6])
    dep = np.array([-math.sin(yaw), math.cos(yaw)])
    v = pts - pts[row]
    dist = np.hypot(v[:, 0], v[:, 1])
    out = {}
    for name, dvec in (("0", dep), ("180", -dep)):
        ang = np.degrees(np.arccos(np.clip((v @ dvec) / np.maximum(dist, 1e-9), -1, 1)))
        out[name] = int(((dist > 0) & (dist < radius) & (ang < 45.0)).sum())
    return out


def main():
    """Command line entry point (see the module docstring for usage)."""
    argv = sys.argv[1:]
    opts = {"--terrain": None, "--list": "12", "--pick": "1", "--yaw": "0", "--floor-mode": "top", "--below-roof": "2.0"}
    write = "--write" in argv
    view = "--view" in argv
    argv = [x for x in argv if x not in ("--write", "--view")]
    pos = []
    i = 0
    while i < len(argv):
        if argv[i] in opts:
            opts[argv[i]] = argv[i + 1] if i + 1 < len(argv) else sys.exit("%s の値が無い" % argv[i])
            i += 2
        elif argv[i].startswith("--"):
            sys.exit("未知のオプション: %s\n%s" % (argv[i], __doc__))
        else:
            pos.append(argv[i])
            i += 1
    if not pos or opts["--terrain"] is None:
        sys.exit(__doc__)
    table = np.load(os.path.join(os.path.expanduser(pos[0]), "buildings.npy"))
    if opts["--floor-mode"] not in ("top", "ground"):
        sys.exit("--floor-mode は top か ground")
    if view:
        order, dens, pts = view_candidates(table)
        if len(order) == 0:
            sys.exit("条件に合う建物が無い")
        n = int(opts["--list"])
        print("見晴らしの候補(高さ x 周囲の建物の多さ順)。行番号 = buildings.f32 の行(0 起点)。前方 = 窓の前方 600 m・左右 45° の建物の数")
        print("  #  行番号    a[m]   θ[°]   幅x奥行き[m]   高さ[m]   400 m 以内   前方(yaw 0 / 180)")
        for k, r in enumerate(order[:n], 1):
            t = table[r]
            fc = facing_counts(table, r, pts)
            print("%3d  %6d  %7.0f  %6.2f   %5.1f x %4.1f   %6.1f   %8d   %4d / %4d" % (k, r, t[0], t[1], t[3], t[4], t[5], dens[r], fc["0"], fc["180"]))
    else:
        order, dist = candidates(table)
        if len(order) == 0:
            sys.exit("条件に合う建物が無い")
        n = int(opts["--list"])
    if view:
        pass
    else:
        print("候補(中心に近い順)。行番号 = buildings.f32 の行(0 起点)")
        print("  #  行番号   中心から   a[m]   θ[°]   床[m]   幅x奥行き[m]   高さ[m]   yaw[°]")
        for k, (r, dd) in enumerate(zip(order[:n], dist[:n]), 1):
            t = table[r]
            print("%3d  %6d  %8.0f m  %6.0f  %6.2f  %6.2f   %5.1f x %4.1f   %6.1f   %6.1f" % (k, r, dd, t[0], t[1], t[2], t[3], t[4], t[5], t[6]))
    if write:
        pick = int(opts["--pick"])
        if not 1 <= pick <= len(order):
            sys.exit("--pick は 1〜%d(候補の数)" % len(order))
        row = int(order[pick - 1])
        os.makedirs(os.path.dirname(CFG_PATH), exist_ok=True)
        with open(CFG_PATH, "w", encoding="utf-8") as f:
            f.write("[home]\n\nterrain=\"%s\"\nbuilding=%d\nwindow_yaw_deg=%s\nfloor_mode=\"%s\"\nwindow_below_roof_m=%s\n" % (
                opts["--terrain"], row, float(opts["--yaw"]), opts["--floor-mode"], float(opts["--below-roof"])))
        print("書いた: %s(%s の %d 番 = 表の %d 番)" % (CFG_PATH, opts["--terrain"], row, pick))


if __name__ == "__main__":
    main()
