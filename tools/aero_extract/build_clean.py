"""[未使用・参考] tp1538_table3.json から、補間済みの格子(20 迎角 × 19 横滑り)を作る。コミットしたデータには含まれない(補間は使う側で決める)。
旧版のデータを前提にした部分(`?` の除外、重複キーの選別)が残っている。

JP: 未読セルは同じ行の左右の読めたセルから線形補間(β の値に比例)。行がまるごと未読なら上下の行から補間。
読めた行数が 20 行に満たない表は、最後の読めた行を延長する(迎角の大きい側。粗い近似)。
補間したセルは filled、延長した行数は extended_rows に記録する。
使い方: python3 tools/aero_extract/build_clean.py IN.json OUT.json
"""
import json, sys
import numpy as np

ALPHAS = [-20,-15,-10,-5,0,5,10,15,20,25,30,35,40,45,50,55,60,70,80,90]
BETAS = [-30,-25,-20,-15,-10,-8,-6,-4,-2,0,2,4,6,8,10,15,20,25,30]

def fill_row(row):
    v = np.array([np.nan if x is None else x for x in row], float)
    ok = ~np.isnan(v)
    if ok.sum() == 0: return v, ok
    if (~ok).any():
        v[~ok] = np.interp(np.array(BETAS)[~ok], np.array(BETAS)[ok], v[ok])
    return v, ok

def clean_table(t):
    rows = []; filled = []
    for r in t['values']:
        v, ok = fill_row(r); rows.append(v); filled.append(~ok)
    g = np.array(rows); fm = np.array(filled)
    # 行がまるごと未読: 上下の行から補間
    bad = np.isnan(g).all(axis=1)
    if bad.any():
        good = np.where(~bad)[0]; al = np.array(ALPHAS[:len(g)], float)
        for j in range(g.shape[1]):
            g[bad, j] = np.interp(al[bad], al[good], g[good, j])
        fm[bad, :] = True
    ext = 20 - len(g)
    if ext > 0:
        g = np.vstack([g, np.repeat(g[-1:], ext, axis=0)]); fm = np.vstack([fm, np.ones((ext, 19), bool)])
    return g, fm, max(ext, 0)

def main(src, dst):
    d = json.load(open(src)); out = {}
    for t in d['tables']:
        if t['coefficient'] == '?' or t['condition'] == '?': continue
        key = f"{t['coefficient']}|{t['condition']}"
        g, fm, ext = clean_table(t)
        item = {'pdf_page': t['pdf_page'], 'title_confidence': t['title_confidence'], 'values': np.round(g, 5).tolist(),
                'filled': int(fm.sum()), 'unread_original': t['unread_cells'], 'extended_rows': ext}
        if key not in out or item['unread_original'] < out[key]['unread_original']: out[key] = item
    json.dump({'alpha_deg': ALPHAS, 'beta_deg': BETAS, 'source': d['source'], 'status': d['status'] + '(補間・延長済み)',
               'tables': out}, open(dst, 'w'), ensure_ascii=False, separators=(',', ':'))
    for k, v in out.items():
        print(f"{k:14s} p{v['pdf_page']:3d} {v['title_confidence']} 補間 {v['filled']:3d} 延長行 {v['extended_rows']:2d}")

if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2])
