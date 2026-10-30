import json, os, sys, time
import numpy as np
from PIL import Image
sys.path.insert(0, '.')
from rapidocr_onnxruntime import RapidOCR
from run_all2 import YS, XS, PITCH, ocr_rec, good, VARIANTS, digits_of
from run_all3 import read_once, read_retry
from parse_table import split_tokens, as_value
from fix import sign_of, resolve
eng = RapidOCR()

def detect(img):
    res, _ = eng(np.array(img.convert('RGB')))
    return [{'text': t, 'score': float(s), 'x': float(sum(p[0] for p in b)/4), 'y': float(sum(p[1] for p in b)/4),
             'x0': float(min(p[0] for p in b)), 'x1': float(max(p[0] for p in b))} for b, t, s in (res or [])]

def value_tokens(items):
    return [it for it in split_tokens(items) if as_value(it['text']) is not None]

def register(vt):
    """数値トークンから (dx, dy) を求める。雛形座標 = ページ座標 + (dx, dy)。"""
    ys = sorted(it['y'] for it in vt)
    # 行にまとめる
    lines, cur = [], [ys[0]]
    for y in ys[1:]:
        if y - cur[-1] > 18: lines.append(cur); cur = []
        cur.append(y)
    lines.append(cur)
    lines = [l for l in lines if len(l) >= 4]
    y_first = float(np.mean(lines[0]))
    # 左端: 各行の最小 x の中央値(先頭 12 行)
    left = []
    for l in lines[:12]:
        m = np.mean(l)
        xs = [it['x'] for it in vt if abs(it['y'] - m) <= 18]
        left.append(min(xs))
    return float(XS[0] - np.median(left)), float(YS[0] - y_first)

if __name__ == '__main__':
    os.makedirs('out4', exist_ok=True); os.makedirs('titles4', exist_ok=True)
    for page in range(int(sys.argv[1]), int(sys.argv[2]) + 1):
        out = f'out4/p{page:03d}.json'
        if os.path.exists(out): continue
        t0 = time.time()
        img = Image.open(f'pages/p{page:03d}.png').convert('L')
        vt = value_tokens(json.load(open(f'pages/p{page:03d}.json'))); rot = False
        if len(vt) < 150:
            img2 = img.rotate(180); vt2 = value_tokens(detect(img2))
            if len(vt2) > len(vt): img, vt, rot = img2, vt2, True
        info = {'page': page, 'rotated': rot, 'n_value_tokens': len(vt)}
        if len(vt) < 80:
            info['standard'] = False; json.dump(info, open(out, 'w'))
            print(page, f'非標準(数値トークン {len(vt)})', flush=True); continue
        dx, dy = register(vt); info['shift'] = [dx, dy]
        first = []
        for i, y in enumerate(YS):
            ncol = 9 if i % 2 == 0 else 10
            first.append([read_once(img, XS[c] - dx, y - dy) for c in range(ncol)])
        ok_line = [sum(good(t) for t, _ in row) / len(row) for row in first]
        n_alpha = 0
        for a in range(20):
            if ok_line[2*a] >= 0.6 and ok_line[2*a+1] >= 0.6: n_alpha += 1
            else: break
        info['n_alpha'] = n_alpha
        if n_alpha < 5:
            info['standard'] = False; json.dump(info, open(out, 'w'))
            print(page, f'非標準 行数{n_alpha}', flush=True); continue
        g = np.full((n_alpha, 19), np.nan); sg = np.zeros((n_alpha, 19), int)
        raw = [[None]*19 for _ in range(n_alpha)]; retried = 0
        for i in range(2 * n_alpha):
            a = i // 2; off = 0 if i % 2 == 0 else 9
            for c, (t, s) in enumerate(first[i]):
                if not good(t):
                    t, s = read_retry(img, XS[c] - dx, YS[i] - dy); retried += 1
                j = off + c; raw[a][j] = t; d = digits_of(t)
                if d is not None and d[-1] == '0': g[a, j] = int(d) / 1e5; sg[a, j] = sign_of(t)
        v, flags = resolve(g, sg)
        info.update({'standard': True, 'values': [[None if np.isnan(x) else round(float(x), 5) for x in r] for r in v],
                     'flags': flags.tolist(), 'raw': raw, 'unread': int(np.isnan(v).sum()), 'retried': retried})
        json.dump(info, open(out, 'w'), ensure_ascii=False)
        img.crop((int(1000 - dx), int(440 - dy), int(2300 - dx), int(600 - dy))).save(f'titles4/p{page:03d}.png')
        print(page, f'標準 {"180°" if rot else "0°"} 行数{n_alpha} 未読 {int(np.isnan(v).sum())}/{v.size} 外れ値 {int(flags.sum()) - int(np.isnan(v).sum())} {time.time()-t0:.0f}s', flush=True)
