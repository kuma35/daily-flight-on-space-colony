"""out13/*.json(run_all13.py の出力)から data/f16_aero/tp1538_table3.json を作る。品質等級と見出しの対応をつける。

JP: 見出し(係数と条件)の対応は、見出し画像を目で見て決めた(◎)か、前後の並びから推定した(△)もの。
使い方: python3 tools/aero_extract/build_dataset.py OUT_DIR OUT.json
その後に、符号の補正(signs2.py の結果を apply_signs.py で適用)と postprocess.py を順に実行した。
"""
import json, glob, sys, collections

ALPHAS = [-20,-15,-10,-5,0,5,10,15,20,25,30,35,40,45,50,55,60,70,80,90]
BETAS = [-30,-25,-20,-15,-10,-8,-6,-4,-2,0,2,4,6,8,10,15,20,25,30]
T = {51:('CX','dh=-25','◎'),52:('CX','dh=-10','◎'),53:('CX','dh=0','◎'),54:('CX','dh=10','◎'),55:('CX','dh=25','◎'),56:('CX_lef','','◎'),
     58:('CZ','dh=-25','◎'),59:('CZ','dh=-10','◎'),60:('CZ','dh=0','◎'),61:('CZ','dh=10','◎'),62:('CZ','dh=25','◎'),63:('CZ_lef','','◎'),
     65:('Cm','dh=-25','△'),66:('Cm','dh=-10','◎'),67:('Cm','dh=0','◎'),68:('Cm','dh=10','◎'),69:('Cm','dh=25','◎'),70:('Cm_lef','','◎'),
     74:('CY','','◎'),75:('CY_lef','','△'),76:('CY','da=20','◎'),77:('CY_lef','da=20','◎'),78:('CY','dr=30','◎'),
     80:('Cn','dh=-25','◎'),81:('Cn','dh=0','◎'),82:('Cn','dh=25','◎'),83:('Cn_lef','','△'),84:('Cn','da=20','◎'),85:('Cn_lef','da=20','△'),86:('Cn','dr=30','◎'),
     89:('Cl','dh=-25','◎'),90:('Cl','dh=0','◎'),91:('Cl','dh=25','◎'),92:('Cl_lef','','◎'),93:('Cl','da=20','◎'),94:('Cl_lef','da=20','◎'),95:('Cl','dr=30','◎')}
LEF = {56, 63, 70, 75, 77, 83, 85, 92, 94}

def main(src, dst):
    tables = []; tot = un = 0
    for f in sorted(glob.glob(src + '/p*.json')):
        d = json.load(open(f))
        if not d.get('standard'): continue
        p = d['page']; coef, cond, conf = T.get(p, ('?', '', '?')); n = len(d['values']); cells = n * 19
        frac = d['unread'] / cells; expected = 14 if p in LEF else 20
        g = 'A' if frac <= 0.03 else ('B' if frac <= 0.10 else 'C')
        if n < expected: g = 'C'
        tot += cells; un += d['unread']
        tables.append({'pdf_page': p, 'coefficient': coef, 'condition': cond, 'title_confidence': conf, 'quality': g,
            'unread_fraction': round(frac, 3), 'alpha_deg': ALPHAS[:n], 'beta_deg': BETAS, 'alpha_rows_read': n, 'unread_cells': d['unread'],
            'rotated_scan': bool(d['rotated']), 'deskew_deg': round(d.get('deskew_deg', 0.0), 2), 'values': d['values'], 'suspect': d['flags']})
    out = {'source': 'NASA TP-1538 (Nguyen et al., 1979), Table III. NTRS 19800005879',
           'status': 'UNVERIFIED: 文字認識(OCR)による抽出', 'note': '有効範囲はマッハ約 0.6 未満(報告書の記述)。係数は無次元。迎角・横滑りは度',
           'cells_total': tot, 'cells_unread': un, 'tables': tables}
    json.dump(out, open(dst, 'w'), ensure_ascii=False, separators=(',', ':'))
    print(len(tables), '表', tot, 'セル 未読', un, collections.Counter(t['quality'] for t in tables))

if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2])
