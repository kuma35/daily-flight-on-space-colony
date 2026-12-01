#!/usr/bin/env python3
"""Cross-check data/f16_aero/tp1538_table3.json against the FlightGear F-16 JSBSim tables (read only).

JP: OCR で作った TP-1538 の表(`data/f16_aero/tp1538_table3.json`。UNVERIFIED)を、FlightGear の F-16(JSBSim。GPLv2。
同じ TP-1538 を出典とする)の表で、**独立に読み合わせる**(2026-11-30)。GPL の数値は写さない。実行時に読んで、一致率と不一致のセルを出すだけ。
どちらが正しいかは、この検査では決められない(FlightGear 側も転記の誤りを含みうる)。不一致のセルは、元の PDF(画像)で確かめる。

使い方:
    python3 tools/aero_extract/crosscheck_jsbsim.py <jsb-aerodynamics-block15.xml> [--tol 0.0015] [--cells]
"""
import argparse
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, HERE)
import jsbsim_tables as jt  # noqa: E402

# (coefficient, condition) → (JSBSim の表の名前, 折れ点)。dh の表は、折れ点つき
NAME_MAP = {}
for _c, _t in (("CX", "Cx"), ("CZ", "Cz"), ("Cm", "Cm")):
    for _d in (-25, -10, 0, 10, 25):
        NAME_MAP[(_c, "dh=%d" % _d)] = ("table/" + _t, float(_d))
    NAME_MAP[(_c + "_lef", "")] = ("table/%s_lef" % _t, None)
for _c in ("Cn", "Cl"):
    for _d in (-25, 0, 25):
        NAME_MAP[(_c, "dh=%d" % _d)] = ("table/" + _c, float(_d))
    NAME_MAP[(_c + "_lef", "")] = ("table/%s_lef" % _c, None)
    NAME_MAP[(_c, "da=20")] = ("table/%s_da" % _c, None)
    NAME_MAP[(_c + "_lef", "da=20")] = ("table/%s_da-lef" % _c, None)
    NAME_MAP[(_c, "dr=30")] = ("table/%s_dr" % _c, None)
NAME_MAP[("CY", "")] = ("table/Cy", None)
NAME_MAP[("CY_lef", "")] = ("table/Cy_lef", None)
NAME_MAP[("CY", "da=20")] = ("table/Cy_da", None)
NAME_MAP[("CY_lef", "da=20")] = ("table/Cy_da-lef", None)
NAME_MAP[("CY", "dr=30")] = ("table/Cy_dr", None)


def _grid(t, th, mat):
    """Yield (i, j, ours, theirs) over the shared (alpha, beta) grid."""
    al = {round(v, 3): i for i, v in enumerate(th["rows"])}
    be = {round(v, 3): j for j, v in enumerate(th["cols"])}
    for i, alpha in enumerate(t["alpha_deg"]):
        for j, beta in enumerate(t["beta_deg"]):
            ti = al.get(round(alpha, 3))
            tj = be.get(round(beta, 3))
            if ti is None or tj is None:
                continue
            yield i, j, t["values"][i][j], mat[ti][tj], alpha, beta


def _median(xs):
    xs = sorted(xs)
    return xs[len(xs) // 2] if xs else float("nan")


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("xml")
    ap.add_argument("--tol", type=float, default=0.0015)
    ap.add_argument("--cells", action="store_true", help="不一致のセルを全部出す")
    a = ap.parse_args()
    ours = json.load(open(os.path.join(ROOT, "data/f16_aero/tp1538_table3.json"), encoding="utf-8"))
    theirs = jt.parse_tables(a.xml)
    by_key = {(t["coefficient"], t["condition"]): t for t in ours["tables"]}
    tot = {"cells": 0, "match": 0, "ours_null": 0}
    print("凡例: 絶対値で比べた一致率 → (FlightGear の表が、基準の表との差を s 倍にしていると仮定して比べた一致率。s は中央値で推定)")
    for t in ours["tables"]:
        key = (t["coefficient"], t["condition"])
        m = NAME_MAP.get(key)
        if m is None or m[0] not in theirs:
            print("%-8s %-8s 対応する表なし" % key)
            continue
        th = theirs[m[0]]
        mat = th["data"].get(m[1])
        if mat is None:
            continue
        cells = [c for c in _grid(t, th, mat) if c[2] is not None]
        ok = [c for c in cells if abs(c[2] - c[3]) <= max(a.tol, 0.01 * abs(c[3]))]
        tot["cells"] += len(cells)
        tot["match"] += len(ok)
        tot["ours_null"] += sum(1 for c in _grid(t, th, mat) if c[2] is None)
        line = "%-8s %-8s 絶対値: %3.0f%%" % (key + (100.0 * len(ok) / max(len(cells), 1),))
        # 基準の表(こちらの dh=0 または基準なしの表)との差で比べる
        base_t = None
        base_th = None
        if key[1].startswith("dh=") and key[1] != "dh=0":
            base_t = by_key.get((key[0], "dh=0"))
            base_th = th["data"].get(0.0)
        if base_t is not None and base_th is not None:
            ratios = []
            for i, j, v, w, al_, be_ in cells:
                v0 = base_t["values"][i][j]
                w0 = base_th[[round(x, 3) for x in th["rows"]].index(round(al_, 3))][[round(x, 3) for x in th["cols"]].index(round(be_, 3))]
                if v0 is not None and abs(v - v0) > 0.01:
                    ratios.append((w - w0) / (v - v0))
            sc = _median(ratios)
            n2 = ok2 = 0
            for i, j, v, w, al_, be_ in cells:
                v0 = base_t["values"][i][j]
                if v0 is None:
                    continue
                w0 = base_th[[round(x, 3) for x in th["rows"]].index(round(al_, 3))][[round(x, 3) for x in th["cols"]].index(round(be_, 3))]
                n2 += 1
                if abs((v0 + sc * (v - v0)) - w) <= max(a.tol, 0.01 * abs(w)):
                    ok2 += 1
            line += " → s=%.3f で %3.0f%%" % (sc, 100.0 * ok2 / max(n2, 1))
        print(line)
    print("\n絶対値の全体: 一致 %d / %d(%.1f%%)・こちらの未読 %d" % (tot["match"], tot["cells"], 100.0 * tot["match"] / max(tot["cells"], 1), tot["ours_null"]))


if __name__ == "__main__":
    main()
