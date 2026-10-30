"""画像を目で見て確認された値を、データに取り込む(出所を記録する)。

JP: 5 回目の標本照合(独立した評価者が、スキャン画像の値を目で読んで JSON と比べた)で、誤りと確認されたセルと、
後処理で null にしたセルの真の値。ここに書いた値は、画像に印刷されている値(NASA TP-1538 Table III)。
形式: (PDF ページ, 行, 列, 画像の値)。None は、判読が割れたため未読にする。
使い方: python3 tools/aero_extract/apply_manual.py data/f16_aero/tp1538_table3.json
"""
import json, sys

MANUAL = [
    # p55 CX dh=25: α=15 の行(横線ノイズ)は、画像ではすべて正。α=0 の 2 セルは符号を誤って反転していた
    (55, 7, 8, None), (55, 7, 12, None), (55, 7, 13, None), (55, 7, 14, None), (55, 7, 16, None), (55, 7, 17, None), (55, 7, 18, None),
    (55, 4, 17, -0.0877), (55, 4, 18, -0.0799), (55, 4, 1, -0.0889),
    (91, 19, 17, -0.0425), (94, 10, 15, -0.0442), (77, 8, 9, 0.0192),
    (76, 19, 9, -0.006), (76, 19, 0, 0.2833), (76, 4, 10, -0.0128),
    (51, 0, 1, -0.1853), (56, 5, 15, 0.0013),
    (67, 13, 15, None),                          # 判読が割れた(-.12340 か -.12240)ので未読にする
    # 後処理で null にした 10 セルの真の値(画像)
    (54, 9, 12, 0.0999), (70, 5, 9, -0.0128), (70, 6, 13, -0.0049), (80, 10, 11, -0.005), (80, 13, 12, -0.0442),
    (82, 10, 9, 0.0), (83, 6, 0, -0.0926), (84, 1, 3, -0.0384), (92, 1, 11, -0.003), (93, 19, 12, -0.009),
]
# 上の p55 α=15 の行(7 セル)は、現在の値の絶対値(正)にする
ABS_FIX = {(55, 7, 8), (55, 7, 12), (55, 7, 13), (55, 7, 14), (55, 7, 16), (55, 7, 17), (55, 7, 18)}

def run(path):
    d = json.load(open(path)); by = {t['pdf_page']: t for t in d['tables']}; n = 0
    for t in d['tables']: t['manual_corrections'] = []
    for p, i, j, v in MANUAL:
        t = by[p]; old = t['values'][i][j]
        if (p, i, j) in ABS_FIX and old is not None: v = abs(old)
        t['values'][i][j] = v; t['manual_corrections'].append([i, j, old, v]); n += 1
    for t in d['tables']:
        t['unread_cells'] = sum(x is None for r in t['values'] for x in r)
        t['unread_fraction'] = round(t['unread_cells'] / (len(t['values']) * 19), 3)
        exp = 14 if t['coefficient'].endswith('_lef') else 20
        t['quality'] = 'A' if t['unread_fraction'] <= 0.03 else ('B' if t['unread_fraction'] <= 0.10 else 'C')
        if len(t['values']) < exp: t['quality'] = 'C'
    d['cells_unread'] = sum(t['unread_cells'] for t in d['tables'])
    d['manual_corrections'] = {'description': '5 回目の標本照合で、画像から読み取られた値を取り込んだ', 'cells': n}
    json.dump(d, open(path, 'w'), ensure_ascii=False, separators=(',', ':'))
    return n

if __name__ == '__main__':
    print('取り込んだセル数:', run(sys.argv[1]))
