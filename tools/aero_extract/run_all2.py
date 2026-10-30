import json, os, sys, time
import numpy as np
from PIL import Image
sys.path.insert(0, '.')
from rapidocr_onnxruntime import RapidOCR
from cells import anchors
from fix import digits_of, to_grid, resolve
from parse_table import split_tokens, as_value

eng = RapidOCR()
VARIANTS = [(2, 0.46, 20), (3, 0.50, 22), (2, 0.40, 18), (3, 0.44, 16), (4, 0.48, 20)]

# 雛形: ページ 52 の格子
YS, XA, XB, _, _ = anchors('pages/p052.json')
PITCH = float(np.median(np.diff(XB)))
XS = list(XB)
TEMPLATE_IMG = Image.open('pages/p052.png').convert('L')

def ink_small(img, k=4):
    a = (np.asarray(img.resize((img.width // k, img.height // k), Image.BILINEAR)) < 140).astype(np.float32)
    return a - a.mean()

T_INK = ink_small(TEMPLATE_IMG)

def shift_to_template(img, k=4):
    """雛形(p052)に重ねるための平行移動 (dx, dy) を、位相相関で求める。"""
    a = ink_small(img, k)
    h = min(a.shape[0], T_INK.shape[0]); w = min(a.shape[1], T_INK.shape[1])
    F = np.fft.fft2(T_INK[:h, :w]) * np.conj(np.fft.fft2(a[:h, :w]))
    r = np.fft.ifft2(F / (np.abs(F) + 1e-6)).real
    iy, ix = np.unravel_index(np.argmax(r), r.shape)
    if iy > h // 2: iy -= h
    if ix > w // 2: ix -= w
    return ix * k, iy * k      # 雛形の座標 + (これ) = このページの座標 ではなく、雛形 = ページ + (dx,dy)

def refine(path, dx, dy):
    """OCR の検出位置と雛形の格子の残差(中央値)で、ずれを補正する。"""
    items = split_tokens(json.load(open(path)))
    rs_x, rs_y = [], []
    for it in items:
        if as_value(it['text']) is None: continue
        px, py = it['x'] + dx, it['y'] + dy        # 雛形の座標系へ
        j = int(np.argmin([abs(px - x) for x in XS])); i = int(np.argmin([abs(py - y) for y in YS]))
        if abs(px - XS[j]) < PITCH * 0.3 and abs(py - YS[i]) < 20:
            rs_x.append(px - XS[j]); rs_y.append(py - YS[i])
    if len(rs_x) < 20: return dx, dy, len(rs_x)
    return dx - float(np.median(rs_x)), dy - float(np.median(rs_y)), len(rs_x)

def ocr_rec(img, scale):
    im = img.resize((img.width * scale, img.height * scale), Image.LANCZOS)
    pad = Image.new('L', (im.width + 40, im.height + 40), 255); pad.paste(im, (20, 20))
    res, _ = eng(np.array(pad.convert('RGB')), use_det=False, use_cls=False, use_rec=True)
    return (res[0][0], float(res[0][1])) if res else ('', 0.0)

def good(t):
    d = digits_of(t); return d is not None and d.endswith('0')

def read_cell(page_img, cx, y):
    first = None
    for k, (scale, wf, hh) in enumerate(VARIANTS):
        box = (int(cx - PITCH * wf), int(y - hh), int(cx + PITCH * wf), int(y + hh))
        t, s = ocr_rec(page_img.crop(box), scale)
        if first is None: first = (t, s)
        if good(t): return t, s, k
    return first[0], first[1], -1

if __name__ == '__main__':
    os.makedirs('out', exist_ok=True); os.makedirs('titles', exist_ok=True)
    for page in range(int(sys.argv[1]), int(sys.argv[2]) + 1):
        jp, pp = f'pages/p{page:03d}.json', f'pages/p{page:03d}.png'
        if not os.path.exists(jp) or os.path.exists(f'out/p{page:03d}.json'): continue
        img = Image.open(pp).convert('L'); t0 = time.time()
        dx, dy = shift_to_template(img); dx, dy, nres = refine(jp, dx, dy)
        # 雛形座標 = ページ座標 + (dx,dy) なので、ページ座標 = 雛形座標 - (dx,dy)
        cells = []; retried = 0
        for i, y in enumerate(YS):
            row = []
            for c in range(9 if i % 2 == 0 else 10):
                t, s, k = read_cell(img, XS[c] - dx, y - dy)
                retried += (k != 0); row.append((t, s))
            cells.append(row)
        g, sg, raw = to_grid(cells); v, flags = resolve(g, sg)
        readable = 1 - int(np.isnan(v).sum()) / 380
        json.dump({'page': page, 'shift': [float(dx), float(dy)], 'residual_tokens': int(nres), 'readable': readable,
                   'values': [[None if np.isnan(a) else round(float(a), 5) for a in r] for r in v],
                   'flags': flags.tolist(), 'raw': raw, 'unread': int(np.isnan(v).sum()), 'retried': int(retried)},
                  open(f'out/p{page:03d}.json', 'w'), ensure_ascii=False)
        img.crop((int(1000 - dx), int(440 - dy), int(2300 - dx), int(600 - dy))).save(f'titles/p{page:03d}.png')
        print(page, f'ずれ({dx:+.0f},{dy:+.0f}) 読めた割合 {readable:.0%} 未読 {int(np.isnan(v).sum())} 再試行 {retried} 外れ値 {int(flags.sum()) - int(np.isnan(v).sum())}  {time.time()-t0:.0f}s', flush=True)
