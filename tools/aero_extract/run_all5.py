import json, os, sys, time
import numpy as np
from PIL import Image
sys.path.insert(0, '.')
from run_all2 import YS, XS, PITCH, good, digits_of
from run_all3 import corr_peak, read_once, read_retry
from run_all4 import detect, value_tokens
from fix import sign_of, resolve

def token_shift(vt):
    """数値トークンから (dx, dy)。x は列の周期、y は最初の行で決める。"""
    if len(vt) < 40: return None
    r = [((it['x'] - XS[0] + PITCH / 2) % PITCH) - PITCH / 2 for it in vt]
    dx = -float(np.median(r))
    ys = sorted(it['y'] for it in vt)
    lines, cur = [], [ys[0]]
    for y in ys[1:]:
        if y - cur[-1] > 18: lines.append(cur); cur = []
        cur.append(y)
    lines.append(cur)
    lines = [l for l in lines if len(l) >= 6]
    if not lines: return None
    return dx, float(YS[0] - np.mean(lines[0]))

def probe(img, dx, dy, nlines=6):
    """先頭の数行だけ読んで、読めた割合を返す。"""
    ok = tot = 0
    for i in range(nlines):
        for c in range(9 if i % 2 == 0 else 10):
            t, _ = read_once(img, XS[c] - dx, YS[i] - dy); ok += good(t); tot += 1
    return ok / tot

def choose(page, img0):
    cands = []
    _, dx, dy = corr_peak(img0); cands.append(('fft0', img0, dx, dy))
    ts = token_shift(value_tokens(json.load(open(f'pages/p{page:03d}.json'))))
    if ts: cands.append(('tok0', img0, ts[0], ts[1]))
    img1 = img0.rotate(180); _, dx, dy = corr_peak(img1); cands.append(('fft180', img1, dx, dy))
    best = None
    for name, im, dx, dy in cands:
        sc = probe(im, dx, dy)
        if best is None or sc > best[0]: best = (sc, name, im, dx, dy)
        if sc >= 0.8: break
    if best[0] < 0.6:                       # 上下逆さのページ: 回して検出し直す
        ts = token_shift(value_tokens(detect(img1)))
        if ts:
            sc = probe(img1, *ts)
            if sc > best[0]: best = (sc, 'tok180', img1, ts[0], ts[1])
    return best

if __name__ == '__main__':
    os.makedirs('out5', exist_ok=True); os.makedirs('titles5', exist_ok=True)
    for page in range(int(sys.argv[1]), int(sys.argv[2]) + 1):
        out = f'out5/p{page:03d}.json'
        if os.path.exists(out): continue
        t0 = time.time(); img0 = Image.open(f'pages/p{page:03d}.png').convert('L')
        sc, how, img, dx, dy = choose(page, img0)
        info = {'page': page, 'how': how, 'probe': sc, 'shift': [float(dx), float(dy)], 'rotated': how.endswith('180')}
        if sc < 0.6:
            info['standard'] = False; json.dump(info, open(out, 'w'))
            print(page, f'非標準 最良 {how} {sc:.0%}  {time.time()-t0:.0f}s', flush=True); continue
        first = []
        for i, y in enumerate(YS):
            first.append([read_once(img, XS[c] - dx, y - dy) for c in range(9 if i % 2 == 0 else 10)])
        ok_line = [sum(good(t) for t, _ in row) / len(row) for row in first]
        n_alpha = 0
        for a in range(20):
            if ok_line[2*a] >= 0.6 and ok_line[2*a+1] >= 0.6: n_alpha += 1
            else: break
        info['n_alpha'] = n_alpha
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
                     'flags': flags.tolist(), 'raw': raw, 'unread': int(np.isnan(v).sum()), 'retried': int(retried)})
        json.dump(info, open(out, 'w'), ensure_ascii=False)
        img.crop((int(1000 - dx), int(440 - dy), int(2300 - dx), int(600 - dy))).save(f'titles5/p{page:03d}.png')
        print(page, f'標準 {how} 行数{n_alpha} 未読 {int(np.isnan(v).sum())}/{v.size} 外れ値 {int(flags.sum()) - int(np.isnan(v).sum())} {time.time()-t0:.0f}s', flush=True)
