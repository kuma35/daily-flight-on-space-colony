"""抽出したデータの後処理(周囲との整合性による補正)。

JP: 文字認識と符号検出の誤りを、物理と連続性の事前知識で直す。補正したセルは、表ごとに記録する。
 a) 孤立した符号の反転を戻す: 上下左右の 3 つ以上のセルがすべて同じ符号で、このセルだけ逆、かつ大きさが近い。
 b) 桁違いの外れ値を未読(null)にする(CZ 以外): 周囲の中央値から 0.12 以上離れ、かつ周囲の 4 倍を超える。
 c) 反対称のはずの係数(CY、Cn、Cl の、水平尾翼角だけの表と CY の基本表)の β=0 は 0 にする(対称な形態では横の力・モーメントは 0)。
使い方: python3 tools/aero_extract/postprocess.py data/f16_aero/tp1538_table3.json
"""
import json, sys
import numpy as np

def nb(v, i, j, n):
    out = []
    for di, dj in ((-1, 0), (1, 0), (0, -1), (0, 1)):
        a, b = i + di, j + dj
        if 0 <= a < n and 0 <= b < 19 and v[a][b] is not None: out.append(v[a][b])
    return out

def run(path):
    d = json.load(open(path)); tot = {'sign': 0, 'outlier': 0, 'beta0': 0}
    for t in d['tables']:
        v = t['values']; n = len(v); t['repaired_sign_cells'] = []; t['nulled_outlier_cells'] = []; t['zeroed_beta0_cells'] = []
        # b) 桁違いの外れ値(先に処理して、a の判断を乱さない)
        if t['coefficient'] != 'CZ':
            for i in range(n):
                for j in range(19):
                    x = v[i][j]
                    if x is None: continue
                    ns = nb(v, i, j, n)
                    if len(ns) < 2: continue
                    med = float(np.median(ns))
                    if abs(x - med) > 0.12 and abs(x) > 4 * max(abs(med), 0.02):
                        v[i][j] = None; t['nulled_outlier_cells'].append([i, j]); tot['outlier'] += 1
        # a) 孤立した符号の反転
        for i in range(n):
            for j in range(19):
                x = v[i][j]
                if x is None or x == 0: continue
                ns = [y for y in nb(v, i, j, n) if abs(y) >= 0.02]
                if len(ns) < 3: continue
                if all((y > 0) != (x > 0) for y in ns):
                    m = float(np.mean([abs(y) for y in ns]))
                    if abs(abs(x) - m) <= 0.5 * m:
                        v[i][j] = -x; t['repaired_sign_cells'].append([i, j]); tot['sign'] += 1
        # c) β=0 の対称性
        sym = (t['coefficient'] in ('Cn', 'Cl') and t['condition'].startswith('dh=')) or (t['coefficient'] == 'CY' and t['condition'] == '')
        if sym:
            j0 = t['beta_deg'].index(0)
            for i in range(n):
                if v[i][j0] not in (None, 0.0):
                    v[i][j0] = 0.0; t['zeroed_beta0_cells'].append([i, j0]); tot['beta0'] += 1
        # 未読の集計を更新
        t['unread_cells'] = sum(x is None for r in v for x in r); t['unread_fraction'] = round(t['unread_cells'] / (n * 19), 3)
    d['cells_unread'] = sum(t['unread_cells'] for t in d['tables'])
    d['postprocess'] = {'description': '孤立した符号の反転を戻す / 桁違いの外れ値を null にする(CZ 以外) / 反対称な係数の β=0 を 0 にする', 'counts': tot}
    json.dump(d, open(path, 'w'), ensure_ascii=False, separators=(',', ':'))
    return tot

if __name__ == '__main__':
    print(run(sys.argv[1]))
