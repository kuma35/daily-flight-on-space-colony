import numpy as np
from PIL import Image
from run_all2 import YS, XS, PITCH

TEMPLATE = (np.asarray(Image.open('pages/p052.png').convert('L')) < 140).astype(np.float32)
H, W = TEMPLATE.shape
XLO, XHI = 150, 2950   # ラベル列から最右列の外まで

def prof_y(a):  # 縦方向の分布(各行の横方向の合計)
    return a[:, XLO:XHI].sum(axis=1)

def prof_x(a, y0, y1):  # 横方向の分布
    return a[max(0, int(y0)):int(y1), :].sum(axis=0)

def ncc_lag(t, p, maxlag):
    """t を p に重ねる lag(t[i] ≈ p[i - lag])と相関を返す。"""
    n = len(t); t = (t - t.mean()) / (t.std() + 1e-6); p = (p - p.mean()) / (p.std() + 1e-6)
    F = np.fft.rfft(t, 2 * n) * np.conj(np.fft.rfft(p, 2 * n))
    c = np.fft.irfft(F, 2 * n) / n
    best, bl = -9, 0
    for lag in range(-maxlag, maxlag + 1):
        v = c[lag] if lag >= 0 else c[2 * n + lag]
        if v > best: best, bl = v, lag
    return float(best), bl

TY = prof_y(TEMPLATE)
Y0, Y1 = YS[0] - 40, YS[-1] + 40
TX = prof_x(TEMPLATE, Y0, Y1)

def register(img):
    """画像 (PIL L) に対し (相関, dx, dy) を返す。雛形座標 = ページ座標 + (dx, dy)。"""
    a = (np.asarray(img) < 140).astype(np.float32)
    sc, lag = ncc_lag(TY, prof_y(a), 700)       # t[i] ≈ p[i - lag]  → ページ y = 雛形 y - lag … dy = lag
    dy = lag
    px = prof_x(a, Y0 - dy, Y1 - dy)
    sx, lx = ncc_lag(TX, px, 400)
    return min(sc, sx), lx, dy, sc, sx
