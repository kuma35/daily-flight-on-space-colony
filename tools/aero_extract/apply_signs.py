"""signs2.py が出した符号の検出結果(signs2.json)を、データに適用する。曖昧でない検出が現在の符号と食い違うセルだけ反転する。

JP: 標本照合で、この検出が示した反転の約 84% が本物の誤りだった(誤爆がある)。そのため、適用のあとに
postprocess.py で、孤立した符号の反転を戻す。
使い方: python3 tools/aero_extract/apply_signs.py data.json signs2.json
"""
import json, sys
d = json.load(open(sys.argv[1])); sg = json.load(open(sys.argv[2])); total = 0
for t in d['tables']:
    fl = []
    for (i, j, v, s, amb) in sg.get(str(t['pdf_page']), []):
        if amb or s == 'empty': continue
        cur = t['values'][i][j]
        if cur is None or abs(abs(cur) - abs(v)) > 1e-9: continue
        if (s == '+' and cur < 0) or (s == '-' and cur > 0):
            t['values'][i][j] = -cur; fl.append([i, j]); total += 1
    for r in t['values']:
        for j, x in enumerate(r):
            if x is not None and x == 0: r[j] = 0.0
    t['sign_corrected_cells'] = fl
d['sign_correction'] = {'cells_flipped': total}
json.dump(d, open(sys.argv[1], 'w'), ensure_ascii=False, separators=(',', ':'))
print('反転したセル数:', total)
