"""Remap building row numbers in the user's settings after the building table was rebuilt.

JP: 建物の表(buildings.f32)を作り直すと、行番号がずれる。行番号を持つ個人の設定(`home.cfg` の `building`、`hidden_buildings.cfg` の
`rows`・`offsets`、`lod2_colliders.cfg` の行)を、古い表の建物と同じ建物(位置・大きさが一致する新しい表の行)へ、付け替える。

使い方:
    python3 -I tools/plateau/remap_rows.py <地形の名前> <古い地形のフォルダ> [--new <新しい地形のフォルダ>] [--apply]

  地形の名前 = 設定の `terrain` / 節の名前(例: kurashiki2)。古いフォルダ = 作り直す前に控えた buildings.f32 を含むフォルダ。
  新しいフォルダの既定 = `user://terrain_library/<地形の名前>`。--apply が無ければ、対応表を出すだけ(何も書かない)。
  --apply で、`home.cfg` と `hidden_buildings.cfg` を、`.bak-remap` の控えを作ってから書き換える(控えが既にあれば止まる)。
  対応する行が無い建物(足切りで消えた・形が変わった)は、警告して落とす(`home.cfg` は、ホームが落ちるなら書き換えない)。

照合: 軸方向 a(1 m 以内)・角度 θ(弧長で 1 m 以内)・幅と奥行き(0.5 m 以内)が一致する、最も近い行。高さは見ない(高さを直した建物も、同じ建物として対応づける)。
"""
import json
import math
import os
import re
import shutil
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import paths  # noqa: E402

STRIDE = 9
RADIUS = 3000.0
TOL_A = 1.0
TOL_ARC = 1.0
TOL_SIZE = 0.5


def load_table(folder):
    """Return the building table (N, 9) of a terrain folder (JP: 地形のフォルダの buildings.f32)."""
    p = os.path.join(folder, "buildings.f32")
    if not os.path.exists(p):
        sys.exit("buildings.f32 が無い: %s" % folder)
    return np.fromfile(p, dtype="<f4").reshape(-1, STRIDE).astype(np.float64)


def match_rows(old, new):
    """Return {old row: new row} for the buildings found in both tables (JP: 位置・大きさが一致する行の対応)."""
    out = {}
    order = np.argsort(new[:, 0])
    a_sorted = new[order, 0]
    for i, r in enumerate(old):
        lo = np.searchsorted(a_sorted, r[0] - TOL_A)
        hi = np.searchsorted(a_sorted, r[0] + TOL_A)
        best, best_d = None, 1e9
        for j in order[lo:hi]:
            c = new[j]
            arc = abs(c[1] - r[1]) * math.pi / 180.0 * RADIUS
            if arc > TOL_ARC or abs(c[3] - r[3]) > TOL_SIZE or abs(c[4] - r[4]) > TOL_SIZE:
                continue
            d = abs(c[0] - r[0]) + arc
            if d < best_d:
                best, best_d = int(j), d
        if best is not None:
            out[i] = best
    return out


def _section_lines(lines, section):
    """Return (start, end) line indexes of the section body (JP: 節の本体の行の範囲)."""
    start = None
    for k, ln in enumerate(lines):
        if ln.strip() == "[%s]" % section:
            start = k + 1
        elif start is not None and ln.startswith("["):
            return start, k
    return (start, len(lines)) if start is not None else (None, None)


def _get(lines, section, key):
    s, e = _section_lines(lines, section)
    if s is None:
        return None
    for k in range(s, e):
        m = re.match(r"^%s\s*=\s*(.*)$" % re.escape(key), lines[k])
        if m:
            return m.group(1).strip().strip('"')
    return None


def _set(lines, section, key, value, quoted):
    s, e = _section_lines(lines, section)
    text = '%s="%s"' % (key, value) if quoted else "%s=%s" % (key, value)
    for k in range(s, e):
        if re.match(r"^%s\s*=" % re.escape(key), lines[k]):
            lines[k] = text
            return
    lines.insert(e, text)


def remap_home(path, land, mapping, apply):
    """Remap home.cfg's building (JP: ホームの建物の行を付け替える)。Return a status string."""
    if not os.path.exists(path):
        return "home.cfg が無い(飛ばす)"
    lines = open(path, encoding="utf-8").read().split("\n")
    if _get(lines, "home", "terrain") != land:
        return "home.cfg は、別の地形(%s)のホーム(飛ばす)" % _get(lines, "home", "terrain")
    old = int(_get(lines, "home", "building") or -1)
    if old not in mapping:
        return "NG ホームの建物(行 %d)は、新しい表に対応する建物が無い。home.cfg は書き換えない" % old
    new = mapping[old]
    if apply:
        _set(lines, "home", "building", str(new), False)
        _backup_and_write(path, lines)
    return "ホームの建物: 行 %d → %d" % (old, new)


def remap_hidden(path, land, mapping, new_count, apply):
    """Remap hidden_buildings.cfg's rows and offsets (JP: 非表示・底の調節の行を付け替える)。Return a status list."""
    if not os.path.exists(path):
        return ["hidden_buildings.cfg が無い(飛ばす)"]
    lines = open(path, encoding="utf-8").read().split("\n")
    if _section_lines(lines, land)[0] is None:
        return ["hidden_buildings.cfg に [%s] が無い(飛ばす)" % land]
    out = []
    rows = [int(x) for x in (_get(lines, land, "rows") or "").split(",") if x]
    new_rows = []
    for r in rows:
        if r in mapping:
            new_rows.append(mapping[r])
            out.append("非表示: 行 %d → %d" % (r, mapping[r]))
        else:
            out.append("警告: 非表示の行 %d は、新しい表に対応する建物が無い。落とす" % r)
    offs = []
    for tok in (_get(lines, land, "offsets") or "").split(","):
        parts = tok.split(":")
        if len(parts) < 2:
            continue
        r = int(parts[0])
        if r in mapping:
            offs.append(":".join([str(mapping[r])] + parts[1:]))
            out.append("底の調節: 行 %d → %d" % (r, mapping[r]))
        else:
            out.append("警告: 底の調節の行 %d は、新しい表に対応する建物が無い。落とす" % r)
    if apply:
        _set(lines, land, "count", str(new_count), False)
        _set(lines, land, "rows", ",".join(str(x) for x in sorted(new_rows)), True)
        if offs or _get(lines, land, "offsets") is not None:
            _set(lines, land, "offsets", ",".join(offs), True)
        _backup_and_write(path, lines)
    return out


def remap_lod2_colliders(path, land, mapping, new_count, apply):
    """Remap lod2_colliders.cfg's rows (JP: LOD2 の衝突判定の分割の行を付け替える)。Return a status list.

    JP: 行ごとに、次のキー `b<行>`(箱)・`i<行>`(寄せる量)・`p<行>`(細かさ)・`w<行>`(向き)・`m<行>`(方式)・`o<行>`(向きつきの箱。方式 1)・`q<行>`(凸多角柱の部品。方式 2)がある。箱は建物の座標系の値なので、
    対応した建物で LOD2 の形が変わっていれば合わなくなる(その建物は、ゲームで選び直す)。
    """
    if not os.path.exists(path):
        return ["lod2_colliders.cfg が無い(飛ばす)"]
    lines = open(path, encoding="utf-8").read().split("\n")
    s, e = _section_lines(lines, land)
    if s is None:
        return ["lod2_colliders.cfg に [%s] が無い(飛ばす)" % land]
    out = []
    entries = {}
    kept = []
    for ln in lines[s:e]:
        m = re.match(r"^([bipwomq])(\d+)\s*=", ln)
        if m:
            entries.setdefault(int(m.group(2)), []).append((m.group(1), ln.split("=", 1)[1]))
        elif not re.match(r"^count\s*=", ln):
            kept.append(ln)
    new_lines = ["count=%d" % new_count]
    taken = set()
    for row in sorted(entries):
        if row not in mapping:
            out.append("警告: LOD2 の衝突判定の分割の行 %d は、新しい表に対応する建物が無い。落とす" % row)
            continue
        if mapping[row] in taken:                          # 2 つの古い行が、同じ新しい行に対応した: 先の 1 つだけ(キーが二重にならないように)
            out.append("警告: LOD2 の衝突判定の分割の行 %d は、行 %d と同じ新しい行に対応する。落とす" % (row, mapping[row]))
            continue
        taken.add(mapping[row])
        for key, value in sorted(entries[row]):
            new_lines.append("%s%d=%s" % (key, mapping[row], value))
        out.append("LOD2 の衝突判定の分割: 行 %d → %d" % (row, mapping[row]))
    if apply:
        lines[s:e] = new_lines + kept
        _backup_and_write(path, lines)
    return out


def _backup_and_write(path, lines):
    bak = path + ".bak-remap"
    if os.path.exists(bak):
        sys.exit("控え %s が既にある。確かめて消してから、やり直す" % bak)
    shutil.copy2(path, bak)
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines))


def main():
    """Command line entry point (see the module docstring)."""
    argv = sys.argv[1:]
    apply = "--apply" in argv
    argv = [a for a in argv if a != "--apply"]
    new_dir = None
    if "--new" in argv:
        k = argv.index("--new")
        new_dir = os.path.expanduser(argv[k + 1])
        del argv[k:k + 2]
    if len(argv) != 2:
        sys.exit(__doc__)
    land, old_dir = argv[0], os.path.expanduser(argv[1])
    new_dir = new_dir or os.path.join(paths.user_dir(), "terrain_library", land)
    old, new = load_table(old_dir), load_table(new_dir)
    user = paths.user_dir()
    hidden_path = os.path.join(user, "hidden_buildings.cfg")
    lod2_path = os.path.join(user, "lod2_colliders.cfg")
    if os.path.exists(lod2_path):                        # lod2_colliders.cfg も同じ(hidden_buildings.cfg に無い地形だけが、二重に付け替わらないように)
        ll = open(lod2_path, encoding="utf-8").read().split("\n")
        c = _get(ll, land, "count")
        if c is not None and int(c) != len(old):
            sys.exit("lod2_colliders.cfg の [%s] の count=%s が、古い表の棟数 %d と違う(適用済み、または別の表)。何も書かない" % (land, c, len(old)))
    if os.path.exists(hidden_path):                      # 二重の適用・別の古い表の指定を止める: 記録の count は、古い表の棟数のはず
        hl = open(hidden_path, encoding="utf-8").read().split("\n")
        c = _get(hl, land, "count")
        if c is not None and int(c) != len(old):
            sys.exit("hidden_buildings.cfg の [%s] の count=%s が、古い表の棟数 %d と違う(適用済み、または別の表)。何も書かない" % (land, c, len(old)))
    if apply:                                            # 控えは、書く前に全部確かめる(半端に書かない)
        for f in ("home.cfg", "hidden_buildings.cfg", "lod2_colliders.cfg"):
            if os.path.exists(os.path.join(user, f + ".bak-remap")):
                sys.exit("控え %s.bak-remap が既にある。確かめて消してから、やり直す。何も書かない" % f)
    mapping = match_rows(old, new)
    print("古い表 %d 棟、新しい表 %d 棟、対応 %d 棟" % (len(old), len(new), len(mapping)))
    print(remap_home(os.path.join(user, "home.cfg"), land, mapping, apply))
    for ln in remap_hidden(os.path.join(user, "hidden_buildings.cfg"), land, mapping, len(new), apply):
        print(ln)
    for ln in remap_lod2_colliders(os.path.join(user, "lod2_colliders.cfg"), land, mapping, len(new), apply):
        print(ln)
    print("書き換えた" if apply else "(対応表を出しただけ。書き換えるなら --apply)")


if __name__ == "__main__":
    main()
