import json, os, sys, time
import numpy as np
from PIL import Image
sys.path.insert(0, '.')
from run_all2 import (YS, XS, PITCH, T_INK, ink_small, refine, ocr_rec, good, VARIANTS,
                      to_grid, resolve, digits_of)

def corr_peak(img, k=4):
    a = ink_small(img, k)
    h = min(a.shape[0], T_INK.shape[0]); w = min(a.shape[1], T_INK.shape[1])
    F = np.fft.fft2(T_INK[:h, :w]) * np.conj(np.fft.fft2(a[:h, :w]))
    r = np.fft.ifft2(F / (np.abs(F) + 1e-6)).real
    iy, ix = np.unravel_index(np.argmax(r), r.shape); peak = float(r[iy, ix])
    if iy > h // 2: iy -= h
    if ix > w // 2: ix -= w
    return peak, ix * k, iy * k

def read_once(img, cx, y):
    box = (int(cx - PITCH * 0.46), int(y - 20), int(cx + PITCH * 0.46), int(y + 20))
    return ocr_rec(img.crop(box), 2)

def read_retry(img, cx, y):
    first = None
    for scale, wf, hh in VARIANTS:
        box = (int(cx - PITCH * wf), int(y - hh), int(cx + PITCH * wf), int(y + hh))
        t, s = ocr_rec(img.crop(box), scale)
        if first is None: first = (t, s)
        if good(t): return t, s
    return first

if __name__ == '__main__':
    os.makedirs('out3', exist_ok=True); os.makedirs('titles3', exist_ok=True)
    for page in range(int(sys.argv[1]), int(sys.argv[2]) + 1):
        out = f'out3/p{page:03d}.json'
        if os.path.exists(out): continue
        img0 = Image.open(f'pages/p{page:03d}.png').convert('L'); t0 = time.time()
        img180 = img0.rotate(180)
        p0, dx0, dy0 = corr_peak(img0); p1, dx1, dy1 = corr_peak(img180)
        rot = p1 > p0
        img, (dx, dy) = (img180, (dx1, dy1)) if rot else (img0, (dx0, dy0))
        if not rot:
            dx, dy, _ = refine(f'pages/p{page:03d}.json', dx, dy)
        # 1 回目: 全セルを 1 通りで読み、迎角の行数を決める
        first = []
        for i, y in enumerate(YS):
            ncol = 9 if i % 2 == 0 else 10
            first.append([read_once(img, XS[c] - dx, y - dy) for c in range(ncol)])
        ok_line = [sum(good(t) for t, _ in row) / len(row) for row in first]
        n_alpha = 0
        for a in range(20):
            if ok_line[2*a] >= 0.6 and ok_line[2*a+1] >= 0.6: n_alpha += 1
            else: break
        info = {'page': page, 'rotated': bool(rot), 'peak0': p0, 'peak180': p1,
                'shift': [float(dx), float(dy)], 'n_alpha': n_alpha}
        if n_alpha < 5:
            info.update({'standard': False}); json.dump(info, open(out, 'w'))
            print(page, f'非標準 向き{"180" if rot else "0"} 行数{n_alpha} 相関 {p0:.2f}/{p1:.2f} {time.time()-t0:.0f}s', flush=True); continue
        # 2 回目: 読めなかったセルだけ再試行
        cells = []; retried = 0
        for i in range(2 * n_alpha):
            row = []
            for c, (t, s) in enumerate(first[i]):
                if not good(t):
                    t, s = read_retry(img, XS[c] - dx, YS[i] - dy); retried += 1
                row.append((t, s))
            cells.append(row)
        # 到達しなかった下の行は NaN のままの 20 行格子にしないよう、n_alpha 行だけ復元する
        g = np.full((n_alpha, 19), np.nan); sg = np.zeros((n_alpha, 19), int)
        from fix import sign_of
        raw = [[None]*19 for _ in range(n_alpha)]
        for i, row in enumerate(cells):
            a = i // 2; off = 0 if i % 2 == 0 else 9
            for c, (t, s) in enumerate(row):
                j = off + c; raw[a][j] = t; d = digits_of(t)
                if d is not None and d[-1] == '0': g[a, j] = int(d) / 1e5; sg[a, j] = sign_of(t)
        v, flags = resolve(g, sg)
        info.update({'standard': True, 'values': [[None if np.isnan(x) else round(float(x), 5) for x in r] for r in v],
                     'flags': flags.tolist(), 'raw': raw, 'unread': int(np.isnan(v).sum()), 'retried': retried})
        json.dump(info, open(out, 'w'), ensure_ascii=False)
        img.crop((int(1000 - dx), int(440 - dy), int(2300 - dx), int(600 - dy))).save(f'titles3/p{page:03d}.png')
        print(page, f'標準 向き{"180" if rot else "0"} 行数{n_alpha} 未読 {int(np.isnan(v).sum())}/{v.size} 外れ値 {int(flags.sum()) - int(np.isnan(v).sum())} {time.time()-t0:.0f}s', flush=True)
