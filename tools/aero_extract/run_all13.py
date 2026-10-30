import json, os, sys, time
import numpy as np
from PIL import Image
sys.path.insert(0, '.')
from run_all2 import YS, XS, PITCH, good
from run_all3 import corr_peak
from tight import read_tight, read_tight_retry
from run_all6 import line_ys
from run_all10 import anchor_register, choose, probe
from fix import resolve_signed

CZ_PAGES = {58, 59, 60, 61, 62}      # CZ は迎角 10° 以上で必ず負(揚力)。この事前知識を使う(文書に明記)
ALPHA_10_ROW = 6

LEF_PAGES = {56, 63, 70, 75, 77, 83, 85, 92, 94}
PITCH_A = YS[2] - YS[0]          # 1 迎角ぶん(2 行)の高さ
X_MID = (XS[0] + XS[9]) / 2

def estimate_skew(img, dx, dy, ly):
    """左右の列の行の高さの差(ページの傾き)を、行方向のインク分布の相互相関で求める。 px/px を返す。"""
    a = (np.asarray(img) < 140).astype(np.float32)
    y0 = int(max(0, ly[0] - 30)); y1 = int(min(a.shape[0], ly[27] + 30))
    xl0, xl1 = int(XS[0] - dx - 100), int(XS[3] - dx + 100)
    xr0, xr1 = int(XS[6] - dx - 100), int(XS[9] - dx + 100)
    pl = a[y0:y1, xl0:xl1].sum(axis=1); pr = a[y0:y1, xr0:xr1].sum(axis=1)
    if pl.std() < 1e-6 or pr.std() < 1e-6: return 0.0
    pl = (pl - pl.mean()) / pl.std(); pr = (pr - pr.mean()) / pr.std()
    c = np.correlate(pr, pl, 'full'); n = len(pl)
    best, bk = -9, 0
    for k in range(-22, 23):
        v = c[k + n - 1]
        if v > best: best, bk = v, k
    dxc = ((XS[6] + XS[9]) / 2) - ((XS[0] + XS[3]) / 2)
    return bk / dxc

def parity_score(ink, dx, ly, skew):
    """右端の列(β=30)は、下段の行(2 行目)にだけ値がある。その列の文字の量が、下段の行で多く上段の行で少ないほど 1 に近い。
    1 行ずれた位置合わせだと、逆になって負になる。"""
    cx = XS[9] - dx; vals = []
    for i in range(40):
        y = int(ly[i] + skew * (XS[9] - X_MID))
        x0 = int(max(0, cx - 60)); x1 = int(min(ink.shape[1], cx + 60))
        y0 = int(max(0, y - 13)); y1 = int(min(ink.shape[0], y + 13))
        vals.append(ink[y0:y1, x0:x1].sum() if y1 > y0 and x1 > x0 else 0)
    ev = np.mean(vals[0::2]); od = np.mean(vals[1::2])
    return (od - ev) / (od + ev + 1.0)

def read_grid(img, ink, dx, dy, skew):
    ly = line_ys(img, dx, dy)
    first = [[read_tight(img, ink, XS[c] - dx, ly[i] + skew * (XS[c] - X_MID)) for c in range(9 if i % 2 == 0 else 10)] for i in range(40)]
    ok_line = [sum(good(t) for t, _ in row) / len(row) for row in first]
    n_alpha = 0
    for a in range(20):
        if ok_line[2*a] >= 0.5 or ok_line[2*a+1] >= 0.5: n_alpha = a + 1
    goodfrac = sum(sum(good(t) for t, _ in first[i]) for i in range(2 * n_alpha)) / max(1, sum(len(first[i]) for i in range(2 * n_alpha)))
    return ly, first, n_alpha, goodfrac

if __name__ == '__main__':
    os.makedirs('out13', exist_ok=True); os.makedirs('titles13', exist_ok=True)
    for page in range(int(sys.argv[1]), int(sys.argv[2]) + 1):
        out = f'out13/p{page:03d}.json'
        if os.path.exists(out): continue
        t0 = time.time(); img0 = Image.open(f'pages/p{page:03d}.png').convert('L')
        from deskew import best_angle
        from anchor import find as find_anchors, REF
        from run_all4 import detect
        prev = {}
        for dname in ('out12', 'out11'):
            if os.path.exists(f'{dname}/p{page:03d}.json'): prev = json.load(open(f'{dname}/p{page:03d}.json')); break
        rot0 = bool(prev.get('rotated', False))
        upright = img0.rotate(180) if rot0 else img0
        ang = best_angle(upright)
        img_d = upright.rotate(ang, resample=Image.BICUBIC, fillcolor=255) if abs(ang) > 0.25 else upright
        aa = find_anchors(detect(img_d))
        if len(aa) == 2:
            dx_ = (REF['BETA'][0] - aa['BETA'][0] + REF['ALPHA'][0] - aa['ALPHA'][0]) / 2; dy_ = REF['ALPHA'][1] - aa['ALPHA'][1]
            sc = probe(img_d, dx_, dy_); how = 'deskew%+.2f' % ang
            img, dx, dy, ncc = img_d, float(dx_), float(dy_), 0.0
        else:
            sc, how, img, dx, dy, ncc = 0.0, 'deskew-noanchor', img_d, 0.0, 0.0, 0.0
        if rot0: how += '+r180'
        info = {'page': page, 'how': how, 'probe': sc, 'rotated': rot0, 'deskew_deg': float(ang)}
        if sc < 0.45:
            info['standard'] = False; json.dump(info, open(out, 'w'))
            print(page, f'非標準 最良 {how} probe {sc:.0%}', flush=True); continue
        ink = np.asarray(img) < 140
        ly0 = line_ys(img, dx, dy); skew0 = estimate_skew(img, dx, dy, ly0)
        expected = 14 if page in LEF_PAGES else 20
        DXC = ((XS[6] + XS[9]) / 2) - ((XS[0] + XS[3]) / 2)

        def score(n, gf): return (n * gf) if n <= expected else -1.0

        LINE_P = YS[1] - YS[0]
        # 傾きの候補(1 行ぶんずつ)のうち、右端の列の偶奇が合うもの(偶奇スコアが高い)を選ぶ
        cand = []
        for m in (-1, 0, 1):
            s2 = skew0 + m * LINE_P / DXC
            ly2, first2, n2, gf2 = read_grid(img, ink, dx, dy, s2)
            par = parity_score(ink, dx, ly2, s2)
            cand.append((par > 0.3, score(n2, gf2) * (1 if par > 0.3 else 0.3), s2, ly2, first2, n2, gf2, par))
        cand.sort(key=lambda c: (c[0], c[1]), reverse=True)
        _, _, skew, ly, first, n_alpha, gf, par_ = cand[0]
        if score(n_alpha, gf) < 0.85 * expected:
            # 傾きが探索範囲の上限に張り付いている・周期のずれの可能性: 1 行ぶん(約 41px)ずらした傾きも試す
            best_s = (score(n_alpha, gf), skew, ly, first, n_alpha, gf)
            for d in (PITCH_A / 2 / DXC, -PITCH_A / 2 / DXC, PITCH_A / DXC, -PITCH_A / DXC):
                s2 = skew0 + d
                ly2, first2, n2, gf2 = read_grid(img, ink, dx, dy, s2)
                if score(n2, gf2) > best_s[0]: best_s = (score(n2, gf2), s2, ly2, first2, n2, gf2)
            _, skew, ly, first, n_alpha, gf = best_s
        kbest = 0
        if score(n_alpha, gf) < 0.85 * expected:
            for k in (2, 1, 3, -1, -2, -3):
                ly_k, first_k, n_k, gf_k = read_grid(img, ink, dx, dy + k * PITCH_A, skew)
                if score(n_k, gf_k) > score(n_alpha, gf):
                    kbest, n_alpha, gf, ly, first = k, n_k, gf_k, ly_k, first_k
        info.update({'shift': [float(dx), float(dy + kbest * PITCH_A)], 'row_shift_k': kbest, 'skew': float(skew), 'n_alpha': n_alpha, 'goodfrac': gf})
        dy = dy + kbest * PITCH_A
        raw = [[None]*19 for _ in range(n_alpha)]; retried = 0
        for i in range(2 * n_alpha):
            a_ = i // 2; off = 0 if i % 2 == 0 else 9
            for c, (t, s_) in enumerate(first[i]):
                if not good(t):
                    t, s_ = read_tight_retry(img, ink, XS[c] - dx, ly[i] + skew * (XS[c] - X_MID)); retried += 1
                raw[a_][off + c] = t
        v, flags = resolve_signed(raw, force_neg_from_row=(ALPHA_10_ROW if page in CZ_PAGES else None))
        info.update({'standard': True, 'values': [[None if np.isnan(x) else round(float(x), 5) for x in r] for r in v],
                     'flags': flags.tolist(), 'raw': raw, 'unread': int(np.isnan(v).sum()), 'retried': int(retried)})
        json.dump(info, open(out, 'w'), ensure_ascii=False)
        print(page, f'標準 {how} 行数{n_alpha}/{expected} 行ずれ補正k={kbest} 傾き{skew*1000:+.1f}‰ 未読 {int(np.isnan(v).sum())}/{v.size} 読めた割合 {gf:.0%} {time.time()-t0:.0f}s', flush=True)
