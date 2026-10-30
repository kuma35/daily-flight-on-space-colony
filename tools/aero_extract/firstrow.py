import numpy as np
from run_all2 import YS, XS, PITCH

def first_data_y(img, dx, dy_guess):
    """見出しの BETA 行(2 行)のあと、ALPHA 行(データ列には何も無い)の空白をはさんで、最初のデータ行が来る。
    その空白を手がかりに、最初のデータ行の y を直接求める。見つからなければ None。"""
    a = (np.asarray(img) < 140).astype(np.float32)
    H, W = a.shape
    x0 = int(max(0, XS[0] - dx - 100)); x1 = int(min(W, XS[9] - dx + 100))
    ylo = int(max(0, YS[0] - dy_guess - 330)); yhi = int(min(H, YS[0] - dy_guess + 160))
    prof = a[ylo:yhi, x0:x1].sum(axis=1)
    prof = np.convolve(prof, np.ones(5) / 5, mode='same')
    on = prof > 0.25 * prof.max()
    runs = []; s = None
    for i, v in enumerate(on):
        if v and s is None: s = i
        if not v and s is not None:
            if i - s >= 8: runs.append((ylo + s, ylo + i))
            s = None
    if len(runs) < 3: return None
    cent = [(a_ + b_) / 2 for a_, b_ in runs]
    gaps = np.diff(cent)
    # 通常の行間(約 41px)より明らかに大きい空白(約 80px)が、見出しとデータの境目
    k = [i for i, g in enumerate(gaps) if g > 62]
    if not k: return None
    return float(cent[k[0] + 1])
