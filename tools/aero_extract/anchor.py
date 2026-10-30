import json, re
import numpy as np
from PIL import Image
from run_all4 import detect

W, H = 3271, 2525
REF = {'BETA': (556.0, 627.0), 'ALPHA': (568.0, 711.0)}   # ページ 52 の位置(雛形)

def find(items):
    out = {}
    for it in items:
        t = it['text'].upper().replace(' ', '')
        if 'BETA' not in out and re.search(r'BETA|BFTA|RETA|8ETA|BETR', t): out['BETA'] = (it['x'], it['y'])
        if 'ALPHA' not in out and re.search(r'ALPHA|ALPH|LPHA', t): out['ALPHA'] = (it['x'], it['y'])
    return out

def register(page, img0):
    """BETA と ALPHA の文字の位置から (回転するか, dx, dy) を求める。見つからなければ None。"""
    a = find(json.load(open(f'pages/p{page:03d}.json')))
    cands = []
    if len(a) == 2: cands.append((False, a))
    img180 = img0.rotate(180)
    # 上下逆のページ: 回転前の座標で右下寄りに出る。座標を反転して使う
    for rot, aa in cands[:]:
        pass
    res = []
    for rot, aa in cands:
        # 雛形(左上寄り)と比べて右下に出ていたら逆さまとみなす
        if aa['ALPHA'][0] > 1800:
            aa = {k: (W - v[0], H - v[1]) for k, v in aa.items()}; rot = True
        res.append((rot, aa))
    if not res:
        b = find(detect(img180))
        if len(b) == 2: res.append((True, b))
    if not res: return None
    rot, aa = res[0]
    dx = REF['BETA'][0] - aa['BETA'][0]; dy = REF['ALPHA'][1] - aa['ALPHA'][1]
    dx2 = REF['ALPHA'][0] - aa['ALPHA'][0]
    return rot, float((dx + dx2) / 2), float(dy), aa
