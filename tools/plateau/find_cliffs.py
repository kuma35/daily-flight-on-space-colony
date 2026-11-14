"""List the cliffs that the robot cannot climb, and write a development start position next to one of them.

JP: ロボット・ビークルが登れない崖(描画メッシュの節(30 m)の間で、傾きが約 60° を超える所。`ColonyPhysics.MAX_CLIMB_SLOPE` = 1.7)を、
地形の高さの表(`user://terrain/<名前>/height.f32`)から探して、一覧にする。崖の手前(低い側)の位置と向きを出し、
`--write` で、その 1 つを、開発用の屋外の開始位置(`user://dev.cfg` の `[outdoor_start]`。ロボットが立った状態で、屋外から始まる)にする。

使い方:
    python3 -I tools/plateau/find_cliffs.py <地形の名前(都市名)> [--near-center] [--list 10] [--pick K] [--write] [--off]
    python3 -I tools/plateau/find_cliffs.py --self-test
  --near-center: セクタの中心線(角度 0)に近い崖から(既定は、段差の大きい順)。--list N: N 件の表(既定 10)。
  --pick K: 表の K 番(1 起点)の崖(既定 1)。--write: dev.cfg の [outdoor_start] に書く(ほかの項目は消さない)。--off: [outdoor_start] を無効にする(enabled = false)。
低い側のセルに立ち、崖(高い側)のほうを向く。立つ位置は、崖の手前 20 m(軸方向の崖)・同じ角度の列(角度方向の崖は、弧長 20 m)。
dev.cfg の場所: `<ユーザーデータ>/dev.cfg`(`paths.py`。既定 `~/.local/share/godot/app_userdata/Daily Flight on Space Colony`。環境変数 `FLIGHT_USERDATA`。リポジトリの外。個人の設定)。
"""
import math
import os
import sys

import json

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import paths  # noqa: E402

USER = paths.user_dir()
NODE_CELLS = 3                        # 描画メッシュの節の間隔(セル。terrain_step 3 = 30 m)
CLIFF_RISE = 51.0                     # 30 m で 51 m = 傾き 1.7(約 60°)
CELL = 10.0
R = 3000.0


def find(name):
    """Return the cliff list [(rise, axis, a_low_m, theta_low_deg, a_high_m, theta_high_deg, h_low, h_high)] (axis 0 = axial, 1 = angular).

    JP: 崖の一覧。(段差(30 m)、方向(0 = 軸方向、1 = 角度方向)、低い側の軸方向 m・角度度、高い側の同、低い側・高い側の高さ)。
    """
    folder = paths.terrain_path(name)
    meta = json.load(open(os.path.join(folder, "meta.json"), encoding="utf-8"))
    h = np.fromfile(os.path.join(folder, "height.f32"), "<f4").reshape(meta["axial_cells"], meta["angle_cells"])
    out = []
    d_ax = h[NODE_CELLS:, :] - h[:-NODE_CELLS, :]
    for i, j in np.argwhere(np.abs(d_ax) > CLIFF_RISE):
        lo, hi = (i, i + NODE_CELLS) if d_ax[i, j] > 0 else (i + NODE_CELLS, i)
        out.append((abs(float(d_ax[i, j])), 0, (lo + 0.5) * CELL - 15000.0, (j + 0.5) * 60.0 / 314 - 30.0,
                    (hi + 0.5) * CELL - 15000.0, (j + 0.5) * 60.0 / 314 - 30.0, float(h[lo, j]), float(h[hi, j])))
    d_an = h[:, NODE_CELLS:] - h[:, :-NODE_CELLS]
    for i, j in np.argwhere(np.abs(d_an) > CLIFF_RISE):
        lo, hi = (j, j + NODE_CELLS) if d_an[i, j] > 0 else (j + NODE_CELLS, j)
        out.append((abs(float(d_an[i, j])), 1, (i + 0.5) * CELL - 15000.0, (lo + 0.5) * 60.0 / 314 - 30.0,
                    (i + 0.5) * CELL - 15000.0, (hi + 0.5) * 60.0 / 314 - 30.0, float(h[i, lo]), float(h[i, hi])))
    return out


def start_for(cliff, sector):
    """Return (angle_deg, axial_m, heading_deg) for the robot standing 20 m before the cliff, facing it.

    JP: 崖の手前 20 m に立ち、崖を向くロボットの (角度[度。セクタの中心 + θ]、軸方向[m]、向き[度。0 = +軸方向、90 = スピンワード側])。
    """
    rise, axis, a_lo, t_lo, a_hi, t_hi, h_lo, h_hi = cliff
    if axis == 0:
        toward = 1.0 if a_hi > a_lo else -1.0
        return sector * 60.0 + t_lo, a_lo - toward * 20.0, 0.0 if toward > 0 else 180.0
    toward = 1.0 if t_hi > t_lo else -1.0
    back_deg = math.degrees(20.0 / R)
    return sector * 60.0 + t_lo - toward * back_deg, a_lo, 90.0 if toward > 0 else -90.0


def set_keys(path, section, values, create):
    """Set keys of one section of a Godot ConfigFile by editing the lines; return True if anything was written.

    JP: Godot の ConfigFile(dev.cfg)の 1 つの節のキーを、行ごとに書き換える。**ほかの節・コメント・書式は、そのまま残す**(configparser で
    書き直すと、コメントが消え、重複キーや複数行の値で止まる)。節が無ければ、create なら末尾に足し、でなければ何もしない(False)。
    """
    lines = []
    if os.path.exists(path):
        with open(path, encoding="utf-8") as f:
            lines = f.read().split("\n")
    header = "[%s]" % section
    start = next((i for i, l in enumerate(lines) if l.strip() == header), None)
    if start is None:
        if not create:
            return False
        if lines and lines[-1] != "":
            lines.append("")
        lines += [header] + ["%s=%s" % (k, v) for k, v in values.items()]
    else:
        end = next((i for i in range(start + 1, len(lines)) if lines[i].strip().startswith("[")), len(lines))
        remaining = dict(values)
        for i in range(start + 1, end):
            key = lines[i].split("=", 1)[0].strip() if "=" in lines[i] and not lines[i].lstrip().startswith((";", "#")) else None
            if key in remaining:
                lines[i] = "%s=%s" % (key, remaining.pop(key))
        insert_at = end
        while insert_at > start + 1 and lines[insert_at - 1].strip() == "":
            insert_at -= 1
        for k, v in remaining.items():
            lines.insert(insert_at, "%s=%s" % (k, v))
            insert_at += 1
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines).rstrip("\n") + "\n")
    return True


def self_test():
    """Self test of the dev.cfg editing (JP: dev.cfg の書き換えの自己検査). Return the number of failures."""
    import tempfile
    fails = 0

    def check(name, ok):
        nonlocal fails
        print(("  OK " if ok else "  NG ") + name)
        fails += 0 if ok else 1

    d = tempfile.mkdtemp()
    path = os.path.join(d, "dev.cfg")
    with open(path, "w", encoding="utf-8") as f:
        f.write('; 開発用の設定\n[f16_start]\nangle_deg=120.0 ; 湖の上\nname="a;b"\n\n[outdoor_start]\n# コメント\nenabled=false\nangle_deg=0.0\n')
    check("節が有る: 値を書き換え、足りないキーを足す", set_keys(path, "outdoor_start", {"enabled": "true", "axial_m": "-4980.0"}, create=True))
    text = open(path, encoding="utf-8").read()
    check("ほかの節([f16_start])・コメント・行末のコメント・引用符つきの値が残る", all(s in text for s in ("; 開発用の設定", "angle_deg=120.0 ; 湖の上", 'name="a;b"', "# コメント")))
    check("enabled が true になり、axial_m が足される(節の中)", "enabled=true" in text and text.index("axial_m=-4980.0") > text.index("[outdoor_start]"))
    check("節が無いとき create=False は何もしない(False)", set_keys(path, "no_such", {"x": "1"}, create=False) is False)
    check("節が無いとき create=True は末尾に足す", set_keys(path, "new_section", {"x": "1"}, create=True) and open(path, encoding="utf-8").read().rstrip().endswith("[new_section]\nx=1"))
    check("ファイルが無くても、create=True で作れる", set_keys(os.path.join(d, "new.cfg"), "outdoor_start", {"enabled": "true"}, create=True))
    return fails


def main():
    """Command line entry point (see the module docstring for usage)."""
    argv = sys.argv[1:]
    if argv and argv[0] == "--self-test":
        r = self_test()
        print("find_cliffs 自己検査: %s" % ("OK" if r == 0 else "NG %d 件" % r))
        sys.exit(1 if r else 0)
    opts = {"--list": "10", "--pick": "1"}
    flags = {k: False for k in ("--near-center", "--write", "--off")}
    pos = []
    i = 0
    while i < len(argv):
        if argv[i] in flags:
            flags[argv[i]] = True
            i += 1
        elif argv[i] in opts:
            opts[argv[i]] = argv[i + 1] if i + 1 < len(argv) else sys.exit("%s の値が無い" % argv[i])
            i += 2
        elif argv[i].startswith("--"):
            sys.exit("未知のオプション: %s\n%s" % (argv[i], __doc__))
        else:
            pos.append(argv[i])
            i += 1
    cfg_path = os.path.join(USER, "dev.cfg")
    if flags["--off"]:
        if not os.path.exists(cfg_path) or not set_keys(cfg_path, "outdoor_start", {"enabled": "false"}, create=False):
            print("[outdoor_start] は、dev.cfg に無かった(何も変えていない): %s" % cfg_path)
        else:
            print("[outdoor_start] を無効にした: %s" % cfg_path)
        return
    if not pos:
        sys.exit(__doc__)
    name = pos[0]
    if not os.path.exists(os.path.join(paths.terrain_path(name), "meta.json")):
        sys.exit("地形が無い: %s(meta.json が無い)" % paths.terrain_path(name))
    SECTOR = {name: int(json.load(open(os.path.join(paths.terrain_path(name), "meta.json"), encoding="utf-8"))["sector"])}
    cliffs = find(name)
    if not cliffs:
        sys.exit("崖が無い")
    key = (lambda c: (abs(c[3]), -c[0])) if flags["--near-center"] else (lambda c: -c[0])
    cliffs.sort(key=key)
    # 近い崖(同じ段差・同じ軸方向 500 m 以内)は、1 つにまとめる
    shown, seen = [], []
    for c in cliffs:
        tag = (c[1], round(c[2] / 500.0), round(c[3] / 2.0))
        if tag in seen:
            continue
        seen.append(tag)
        shown.append(c)
    n = int(opts["--list"])
    print("%s(セクタ %d)の、登れない崖(30 m で 51 m 超 = 傾き 約 60° 超)。同じ所の連続は 1 つにまとめた。全部で %d 箇所" % (name, SECTOR[name], len(cliffs)))
    print("  #  方向    段差(30 m)   低い側(高さ)         高い側(高さ)        立つ位置 → 角度[°] / 軸方向[m] / 向き[°]")
    for k, c in enumerate(shown[:n], 1):
        ang, ax, hd = start_for(c, SECTOR[name])
        print("%3d  %s  %6.0f m   a=%7.0f θ=%6.2f (%5.1f m)  a=%7.0f θ=%6.2f (%5.1f m)  → %7.2f / %7.0f / %5.0f" % (
            k, "軸方向" if c[1] == 0 else "角度方向", c[0], c[2], c[3], c[6], c[4], c[5], c[7], ang, ax, hd))
    if flags["--write"]:
        pick = int(opts["--pick"])
        if not 1 <= pick <= len(shown):
            sys.exit("--pick は 1〜%d" % len(shown))
        ang, ax, hd = start_for(shown[pick - 1], SECTOR[name])
        os.makedirs(os.path.dirname(cfg_path), exist_ok=True)
        set_keys(cfg_path, "outdoor_start", {"enabled": "true", "angle_deg": "%.4f" % ang, "axial_m": "%.1f" % ax, "heading_deg": "%.1f" % hd}, create=True)
        print("書いた: %s の [outdoor_start](%s の %d 番の崖 = 角度 %.4f° / 軸方向 %.1f m / 向き %.1f°)" % (cfg_path, name, pick, ang, ax, hd))


if __name__ == "__main__":
    main()
