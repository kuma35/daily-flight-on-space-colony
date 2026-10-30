"""セル単位の再認識。行・列の位置は、完全に検出できた行(9 値と 10 値)から推定する。"""
import json, sys
import numpy as np
from PIL import Image
from parse_table import parse_page, split_tokens

def anchors(path):
    """(行の y 配列 40 本, 列の x 配列 A 9 本, B 10 本) を返す。"""
    dl = parse_page(path)
    assert len(dl) == 40, len(dl)
    ys = [y for y, _ in dl]
    xa, xb = [], []
    for y, vals in dl:
        xs = sorted(it['x'] for it, _ in vals)
        if len(xs) == 9: xa.append(xs)
        if len(xs) == 10: xb.append(xs)
    return ys, np.median(np.array(xa), axis=0), np.median(np.array(xb), axis=0), len(xa), len(xb)

if __name__ == '__main__':
    ys, xa, xb, na, nb = anchors(sys.argv[1])
    print('行 y:', [round(y) for y in ys[:6]], '... ピッチ', round(np.median(np.diff(ys)), 1))
    print(f'A 列 x ({na} 行から):', [round(x) for x in xa], '間隔', round(float(np.median(np.diff(xa))), 1))
    print(f'B 列 x ({nb} 行から):', [round(x) for x in xb], '間隔', round(float(np.median(np.diff(xb))), 1))
