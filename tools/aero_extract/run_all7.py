import json, os, sys, time
import numpy as np
from PIL import Image
sys.path.insert(0, '.')
from run_all2 import YS, XS, PITCH, good, digits_of
from run_all3 import corr_peak, read_once, read_retry
from run_all6 import line_ys, probe
from reg1d import register
from fix import sign_of, resolve

def choose(img0):
    img1 = img0.rotate(180)
    r0 = register(img0); r1 = register(img1)
    cands = sorted([('r0', img0, r0), ('r180', img1, r1)], key=lambda c: -c[2][0])
    cands += [('fft0', img0, (0,) + corr_peak(img0)[1:]), ('fft180', img1, (0,) + corr_peak(img1)[1:])]
    best = None
    for name, im, r in cands:
        sc = probe(im, r[1], r[2])
        if best is None or sc > best[0]: best = (sc, name, im, r[1], r[2], r[0])
        if sc >= 0.8: break
    return best

if __name__ == '__main__':
    os.makedirs('out7', exist_ok=True); os.makedirs('titles7', exist_ok=True)
    for page in range(int(sys.argv[1]), int(sys.argv[2]) + 1):
        out = f'out7/p{page:03d}.json'
        if os.path.exists(out): continue
        t0 = time.time(); img0 = Image.open(f'pages/p{page:03d}.png').convert('L')
        sc, how, img, dx, dy, ncc = choose(img0)
        info = {'page': page, 'how': how, 'probe': sc, 'ncc': ncc, 'shift': [float(dx), float(dy)], 'rotated': how.endswith('180')}
        if sc < 0.5:
            info['standard'] = False; json.dump(info, open(out, 'w'))
            print(page, f'非標準 最良 {how} probe {sc:.0%} ncc {ncc:.2f} {time.time()-t0:.0f}s', flush=True); continue
        ly = line_ys(img, dx, dy)
        first = [[read_once(img, XS[c] - dx, ly[i]) for c in range(9 if i % 2 == 0 else 10)] for i in range(40)]
        ok_line = [sum(good(t) for t, _ in row) / len(row) for row in first]
        n_alpha = 0
        for a in range(20):
            if ok_line[2*a] >= 0.5 or ok_line[2*a+1] >= 0.5: n_alpha = a + 1
        info['n_alpha'] = n_alpha
        g = np.full((n_alpha, 19), np.nan); sg = np.zeros((n_alpha, 19), int)
        raw = [[None]*19 for _ in range(n_alpha)]; retried = 0
        for i in range(2 * n_alpha):
            a = i // 2; off = 0 if i % 2 == 0 else 9
            for c, (t, s) in enumerate(first[i]):
                if not good(t):
                    t, s = read_retry(img, XS[c] - dx, ly[i]); retried += 1
                j = off + c; raw[a][j] = t; d = digits_of(t)
                if d is not None and d[-1] == '0': g[a, j] = int(d) / 1e5; sg[a, j] = sign_of(t)
        v, flags = resolve(g, sg)
        info.update({'standard': True, 'values': [[None if np.isnan(x) else round(float(x), 5) for x in r] for r in v],
                     'flags': flags.tolist(), 'raw': raw, 'unread': int(np.isnan(v).sum()), 'retried': int(retried)})
        json.dump(info, open(out, 'w'), ensure_ascii=False)
        img.crop((int(1000 - dx), int(440 - dy), int(2300 - dx), int(600 - dy))).save(f'titles7/p{page:03d}.png')
        print(page, f'標準 {how} 行数{n_alpha} 未読 {int(np.isnan(v).sum())}/{v.size} 外れ値 {int(flags.sum()) - int(np.isnan(v).sum())} probe {sc:.0%} {time.time()-t0:.0f}s', flush=True)
