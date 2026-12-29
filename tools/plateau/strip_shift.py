"""Shift a finished land strip (and its buildings, photo) along the colony axis.

JP: 切り出し済みの帯(`strip_cut.py` + `lake_level.py` の出力)を、軸方向(コロニーの x)にずらす。
地形の写像は軸方向に不変(平面の地形の点を、そのまま円筒の内側へ置く)なので、高さ・フラグ・写真の列、建物の軸方向の位置を
ずらすだけで、作り直したのと同じになる。ずらして空いた側は、今の床のまま(高さ 0、フラグ 0、写真は透明)。
ずらす向きの外へはみ出した地形は、切り捨てる(元から、帯の端の外には地形がない)。

  --shift-m N : N m だけ、軸の始め(x = −15 km 側。奥多摩では西)へずらす(負なら、終わり側)。格子の升(10 m)と、画像の 1 画素(写真 2 m・6 m など)の倍数。
  --to-start  : 地形がある範囲の始めが、軸の始め(−15 km)に来るようにずらす(N は自動)。

メモ: ずらすと、帯の中心(`strip_center_grid_m`)は、軸に沿って N m だけ終わり側へ動く(地形の点 → 帯の座標が N m 引かれる)。
帯の `meta.json` と建物の `buildings.json` の両方を、同じ値に直す(Godot の `terrain_buildings.gd` が、2 つの一致を確かめる)。

使い方:
    python3 -I tools/plateau/strip_shift.py <帯のフォルダ> <出力の帯のフォルダ> (--shift-m N | --to-start)
        [--bldg <建物のフォルダ> <出力の建物のフォルダ>] [--force]
    python3 -I tools/plateau/strip_shift.py --self-test
出力は git の外へ(PLATEAU 由来)。元のフォルダは変えない。
"""
import json
import math
import os
import shutil
import sys

import numpy as np
from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from dem_to_grid import check_outside_git  # noqa: E402
from strip_cut import drop_ends  # noqa: E402

Image.MAX_IMAGE_PIXELS = None
IMAGES = ("preview.png", "photo.webp", "photo_preview.png")      # 横 = 軸方向の画像


def shift_array(a, cells):
    """Shift axis 0 toward the start by `cells` (zero fill).

    JP: 軸方向(0 軸)を、始め側へ cells 升ずらす(空いた側は 0)。
    """
    out = np.zeros_like(a)
    if cells >= 0:
        out[:a.shape[0] - cells] = a[cells:]
    else:
        out[-cells:] = a[:a.shape[0] + cells]
    return out


def shift_image(path_in, path_out, frac):
    """Shift an image (horizontal = axial) toward the start by `frac` of its width; vacated pixels are transparent.

    JP: 画像(横 = 軸方向)を、幅の frac だけ始め側(左)へずらす。空いた側は透明(RGBA。写真なし)か黒(RGB)。
    """
    im = Image.open(path_in)
    px = frac * im.size[0]
    if abs(px - round(px)) > 1e-6:
        sys.exit("画像 %s の幅 %d で、ずらす量が整数画素にならない(%.4f)" % (os.path.basename(path_in), im.size[0], px))
    px = int(round(px))
    out = Image.new(im.mode, im.size, (0, 0, 0, 0) if im.mode == "RGBA" else (0, 0, 0))
    if px >= 0:
        out.paste(im.crop((px, 0, im.size[0], im.size[1])), (0, 0))
    else:
        out.paste(im.crop((0, 0, im.size[0] + px, im.size[1])), (-px, 0))
    save = {"quality": 90, "method": 4} if path_out.endswith(".webp") else {}
    out.save(path_out, **save)


def covered_start_m(flags, cell_m, length_m):
    """Axial position (m, centred) of the first covered row.

    JP: 地形がある最初の行の軸方向の位置(m。中心が 0)。
    """
    rows = np.nonzero((flags & 1).any(axis=1))[0]
    return float(rows.min() * cell_m - length_m / 2)


def shift_strip(src, dst, shift_m, bldg=None, bldg_dst=None):
    """Write the shifted strip (and buildings) and return a report dict.

    JP: ずらした帯(と建物)を書く。
    """
    meta = json.load(open(os.path.join(src, "meta.json"), encoding="utf-8"))
    cell, length = meta["cell_m"], meta["length_m"]
    cells = shift_m / cell
    if abs(cells - round(cells)) > 1e-9:
        sys.exit("ずらす量 %.3f m が、格子(%.0f m)の倍数でない" % (shift_m, cell))
    cells = int(round(cells))
    for name in IMAGES:                                     # 書き始める前に、画像の幅で整数画素にずれるか確かめる(途中で止めて書きかけを残さない)
        pth = os.path.join(src, name)
        if os.path.exists(pth):
            px = shift_m / length * Image.open(pth).size[0]
            if abs(px - round(px)) > 1e-6:
                sys.exit("画像 %s の幅 %d で、ずらす量 %.0f m が整数画素にならない(画素の大きさの倍数にする)" % (name, Image.open(pth).size[0], shift_m))
    os.makedirs(dst)
    height = shift_array(np.load(os.path.join(src, "height.npy")), cells)
    flags0 = np.load(os.path.join(src, "flags.npy"))
    flags = shift_array(flags0, cells)
    lost = int((flags0 & 1).sum() - (flags & 1).sum())    # 帯の外へ出て切り捨てた被覆の升
    if lost:
        print("警告: 帯の外へはみ出して、地形(被覆)の升 %d を切り捨てた" % lost)
    drop_ends(height)
    meta["end_drop"] = True
    np.save(os.path.join(dst, "height.npy"), height)
    np.save(os.path.join(dst, "flags.npy"), flags)
    height.astype("<f4").tofile(os.path.join(dst, "height.f32"))
    flags.astype("u1").tofile(os.path.join(dst, "flags.u8"))
    frac = shift_m / length
    for name in IMAGES:
        if os.path.exists(os.path.join(src, name)):
            shift_image(os.path.join(src, name), os.path.join(dst, name), frac)
    if os.path.exists(os.path.join(src, "photo.json")):
        pj = json.load(open(os.path.join(src, "photo.json"), encoding="utf-8"))
        pj["axial_shift_m"] = pj.get("axial_shift_m", 0.0) + shift_m
        json.dump(pj, open(os.path.join(dst, "photo.json"), "w", encoding="utf-8"), ensure_ascii=False, indent=1)
    b = math.radians(meta["bearing_deg"])
    cx, cy = meta["strip_center_grid_m"]
    center = [cx + shift_m * math.sin(b), cy + shift_m * math.cos(b)]
    meta["strip_center_grid_m"] = center
    meta["axial_shift_m"] = meta.get("axial_shift_m", 0.0) + shift_m
    rows = np.nonzero((flags & 1).any(axis=1))[0]
    meta.setdefault("stats", {})["covered_axial_range_km"] = [round(float(rows.min() * cell - length / 2) / 1000, 2),
                                                               round(float((rows.max() + 1) * cell - length / 2) / 1000, 2)]
    meta["stats"]["covered_fraction"] = float((flags & 1).mean())
    meta["shift_note"] = ("軸方向に %.0f m、軸の始め側へずらした(strip_shift.py)。strip_center_grid_m は、元から軸に沿って %.0f m 終わり側。"
                          "ずらして空いた側は床のまま" % (meta["axial_shift_m"], meta["axial_shift_m"]))
    json.dump(meta, open(os.path.join(dst, "meta.json"), "w", encoding="utf-8"), ensure_ascii=False, indent=1)
    report = {"center": center, "covered_km": meta["stats"]["covered_axial_range_km"], "buildings": None}
    if bldg:
        report["buildings"] = shift_buildings(bldg, bldg_dst, shift_m, center, meta, flags, cell, length)
    return report


def shift_buildings(src, dst, shift_m, center, strip_meta, flags, cell, length):
    """Shift the axial position of the buildings; drop none (check they stay on covered cells).

    JP: 建物の軸方向の位置(a_m)をずらす。建物は省かない(ずらした位置が、地形のある升の上かを確かめる)。
    """
    os.makedirs(dst)
    arr = np.load(os.path.join(src, "buildings.npy"))
    arr[:, 0] -= shift_m
    np.save(os.path.join(dst, "buildings.npy"), arr)
    arr.astype("<f4").tofile(os.path.join(dst, "buildings.f32"))
    if os.path.exists(os.path.join(src, "omitted.npy")):
        om = np.load(os.path.join(src, "omitted.npy"))
        om[:, 0] -= shift_m
        np.save(os.path.join(dst, "omitted.npy"), om)
    na, nt = flags.shape
    ai = np.clip(((arr[:, 0] + length / 2) / cell).astype(int), 0, na - 1)
    ti = np.clip(((arr[:, 1] + 30.0) / 60.0 * nt).astype(int), 0, nt - 1)
    off = int(((flags[ai, ti] & 1) == 0).sum())
    out_of_strip = int((np.abs(arr[:, 0]) > length / 2).sum())
    if out_of_strip:
        print("警告: 帯(±%.0f km)の外へ出た建物が %d 棟ある(省いていない。確認する)" % (length / 2000, out_of_strip))
    bj = json.load(open(os.path.join(src, "buildings.json"), encoding="utf-8"))
    bj["strip_center_grid_m"] = center
    json.dump(bj, open(os.path.join(dst, "buildings.json"), "w", encoding="utf-8"), ensure_ascii=False)
    sm_path = os.path.join(src, "meta.json")
    if os.path.exists(sm_path):
        m = json.load(open(sm_path, encoding="utf-8"))
        if isinstance(m.get("strip"), dict) and "strip_center_grid_m" in m["strip"]:
            m["strip"]["strip_center_grid_m"] = center
        m["axial_shift_m"] = m.get("axial_shift_m", 0.0) + shift_m
        if isinstance(m.get("stats"), dict) and "a_range_km" in m["stats"]:
            m["stats"]["a_range_km"] = [round(float(arr[:, 0].min()) / 1000, 2), round(float(arr[:, 0].max()) / 1000, 2)]
        json.dump(m, open(os.path.join(dst, "meta.json"), "w", encoding="utf-8"), ensure_ascii=False, indent=1)
    return {"count": int(len(arr)), "off_covered": off, "a_range_m": [float(arr[:, 0].min()), float(arr[:, 0].max())]}


def self_test():
    """Check the helpers on small synthetic data.

    JP: 小さな合成データで、ずらす処理を自己検査する。
    """
    a = np.arange(10, dtype=np.float32).reshape(10, 1) * np.ones((1, 3), np.float32)
    s = shift_array(a, 3)
    assert (s[:7, 0] == np.arange(3, 10)).all() and (s[7:] == 0).all()
    s = shift_array(a, -2)
    assert (s[2:, 0] == np.arange(8)).all() and (s[:2] == 0).all()
    f = np.zeros((10, 3), np.uint8)
    f[4:, :] = 1
    assert covered_start_m(f, 10.0, 100.0) == -10.0
    import tempfile
    d = tempfile.mkdtemp()
    im = Image.new("RGBA", (10, 2), (255, 0, 0, 255))
    im.save(os.path.join(d, "a.png"))
    shift_image(os.path.join(d, "a.png"), os.path.join(d, "b.png"), 0.3)
    o = np.array(Image.open(os.path.join(d, "b.png")))
    assert o[0, 6, 3] == 255 and o[0, 7, 3] == 0
    shutil.rmtree(d)
    print("自己検査 OK")


def main():
    """Command line entry point."""
    argv = sys.argv[1:]
    if argv == ["--self-test"]:
        return self_test()
    force = "--force" in argv
    argv = [x for x in argv if x != "--force"]
    shift, to_start, bl, pos, i = None, False, None, [], 0
    while i < len(argv):
        if argv[i] == "--shift-m":
            shift = float(argv[i + 1]); i += 2
        elif argv[i] == "--to-start":
            to_start = True; i += 1
        elif argv[i] == "--bldg":
            bl = (os.path.expanduser(argv[i + 1]), os.path.expanduser(argv[i + 2])); i += 3
        else:
            pos.append(os.path.expanduser(argv[i])); i += 1
    if len(pos) != 2 or (shift is None) == (not to_start):
        sys.exit(__doc__)
    src, dst = pos
    check_outside_git(os.path.dirname(os.path.abspath(dst)))
    if bl:
        check_outside_git(os.path.dirname(os.path.abspath(bl[1])))
    same = [(a, b) for a, b in [(src, dst)] + ([(bl[0], bl[1])] if bl else []) if os.path.realpath(a) == os.path.realpath(b)]
    if same:
        sys.exit("出力先が元と同じ: %s(元のデータを消してしまう)" % same[0][0])
    for p in [dst] + ([bl[1]] if bl else []):
        if os.path.exists(p):
            if not force:
                sys.exit("出力先がある: %s(上書きは --force)" % p)
            shutil.rmtree(p)
    if to_start:
        meta = json.load(open(os.path.join(src, "meta.json"), encoding="utf-8"))
        shift = covered_start_m(np.load(os.path.join(src, "flags.npy")), meta["cell_m"], meta["length_m"]) + meta["length_m"] / 2
    rep = shift_strip(src, dst, shift, *(bl or (None, None)))
    print("ずらした量: %.0f m(始め側へ)→ %s" % (shift, dst))
    print("帯の中心(格子 m): %.1f, %.1f / 地形がある範囲(km): %s" % (rep["center"][0], rep["center"][1], rep["covered_km"]))
    if rep["buildings"]:
        print("建物: %(count)d 棟、軸方向 %(a_range_m)s m、地形のない升の上: %(off_covered)d" % rep["buildings"])


if __name__ == "__main__":
    main()
