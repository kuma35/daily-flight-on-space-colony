#!/usr/bin/env python3
"""Make contact sheets of the cells where the OCR table and the FlightGear table disagree (for a human to read off the printed value).

JP: OCR の表と FlightGear の表が食い違うセルの、PDF 上の画像(切り出し)を並べた一覧画像を作る(2026-11-30)。
人が、画像に印刷されている数字を読んで、どちらが正しいかを決める。FlightGear の数値は、この道具の出力(画像のラベル・一時ファイル)にだけ出る。リポジトリに保存しない。

使い方:
    python3 tools/aero_extract/review_sheet.py <jsb-aerodynamics-block15.xml> <ページ画像のフォルダ(hi51.png など。300 dpi グレー)> <出力フォルダ> [--per-sheet 24]
出力: sheet_01.png ...、mismatches.json(通し番号 → 表・セル・こちらの値・FlightGear 由来の候補)
"""
import argparse
import json
import os
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, HERE)
import jsbsim_tables as jt  # noqa: E402
import crosscheck_jsbsim as cc  # noqa: E402
from geo2 import load, geom  # noqa: E402

SCALE_DH = 1.25                                         # FlightGear の δh の表は、δh=0 との差を 1.25 倍にしている(crosscheck_jsbsim.py)
SKIP = {("CY", "da=20"), ("CY_lef", "da=20"), ("CY", "dr=30"), ("Cl", "da=20"), ("Cl_lef", "da=20"), ("Cl", "dr=30")}


def crop_cell(a, first, pitch, cols, i, j):
    """Return the boolean ink image of cell (i, j) (JP: セルの切り出し。cell.py の cellcomps と同じ位置の決め方)."""
    line = 2 * i + (0 if j < 9 else 1)
    c = j if j < 9 else j - 9
    y = int(round(first + line * pitch))
    x0 = cols[c][0] - 40
    x1 = cols[c][1] + 5
    prof = a[y - 20:y + 21, x0 + 40:x1].sum(1)
    if prof.sum() > 0:
        on = prof > 3
        best = None
        s = None
        for k, v in enumerate(list(on) + [False]):
            if v and s is None:
                s = k
            if not v and s is not None:
                cen = (s + k - 1) / 2 - 20
                if k - s >= 8 and (best is None or abs(cen) < abs(best)):
                    best = cen
                s = None
        if best is not None:
            y = int(round(y + best))
    return a[y - 17:y + 17, x0:x1]


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("xml")
    ap.add_argument("pages")
    ap.add_argument("out")
    ap.add_argument("--per-sheet", type=int, default=24)
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    ours = json.load(open(os.path.join(ROOT, "data/f16_aero/tp1538_table3.json"), encoding="utf-8"))
    th = jt.parse_tables(a.xml)
    by = {(t["coefficient"], t["condition"]): t for t in ours["tables"]}
    items = []
    for ti, t in enumerate(ours["tables"]):
        key = (t["coefficient"], t["condition"])
        if key in SKIP:
            continue
        m = cc.NAME_MAP.get(key)
        if m is None or m[0] not in th:
            continue
        tb = th[m[0]]
        mat = tb["data"].get(m[1])
        if mat is None:
            continue
        scaled = key[1].startswith("dh=") and key[1] != "dh=0"
        base = tb["data"].get(0.0) if scaled else None
        rows = {round(v, 3): i for i, v in enumerate(tb["rows"])}
        colsd = {round(v, 3): j for j, v in enumerate(tb["cols"])}
        for i, alpha in enumerate(t["alpha_deg"]):
            for j, beta in enumerate(t["beta_deg"]):
                ri = rows.get(round(alpha, 3))
                cj = colsd.get(round(beta, 3))
                if ri is None or cj is None:
                    continue
                w = mat[ri][cj]
                cand = w if not scaled else base[ri][cj] + (w - base[ri][cj]) / SCALE_DH
                v = t["values"][i][j]
                if v is None or abs(v - cand) > max(0.0015, 0.01 * abs(cand)):
                    items.append({"table": ti, "key": "%s|%s" % key, "i": i, "j": j, "alpha": alpha, "beta": beta, "ours": v, "cand": round(cand, 5)})
    print("食い違いのセル: %d" % len(items))
    # 画像
    cache = {}
    crops = []
    for n, it in enumerate(items):
        t = ours["tables"][it["table"]]
        if it["table"] not in cache:
            arr = load(t, a.pages)
            cache[it["table"]] = (arr,) + geom(t, arr)
        arr, first, pitch, cols = cache[it["table"]]
        try:
            crops.append(crop_cell(arr, first, pitch, cols, it["i"], it["j"]))
        except IndexError:                                      # 列の検出に失敗した表(列が 10 本に満たない)
            crops.append(np.zeros((34, 300), dtype=bool))
            it["no_crop"] = True
        it["n"] = n + 1
    per = a.per_sheet
    for s in range(0, len(items), per):
        batch = list(zip(items[s:s + per], crops[s:s + per]))
        zoom = 2
        cw = 330 * zoom // 1
        ch = (34 + 16) * zoom
        ncol = 2
        try:
            font = ImageFont.load_default(size=15)
        except TypeError:
            font = ImageFont.load_default()
        nrow = (len(batch) + ncol - 1) // ncol
        sheet = Image.new("L", (cw * ncol, ch * nrow), 255)
        d = ImageDraw.Draw(sheet)
        for k, (it, cr) in enumerate(batch):
            x = (k % ncol) * cw
            y = (k // ncol) * ch
            img = Image.fromarray((~cr * 255).astype("uint8"))
            img = img.resize((img.width * zoom, img.height * zoom))
            sheet.paste(img, (x + 2, y + 22))
            d.text((x + 2, y + 2), "#%d %s a=%g b=%g  OCR=%s  FG=%s" % (it["n"], it["key"], it["alpha"], it["beta"], "null" if it["ours"] is None else "%.5f" % it["ours"], "%.5f" % it["cand"]), fill=0, font=font)
            d.rectangle([x, y, x + cw - 1, y + ch - 1], outline=160)
        sheet.save(os.path.join(a.out, "sheet_%02d.png" % (s // per + 1)))
    json.dump(items, open(os.path.join(a.out, "mismatches.json"), "w"), ensure_ascii=False, indent=0)
    print("シート: %d 枚(%s)" % ((len(items) + per - 1) // per, a.out))


if __name__ == "__main__":
    main()
