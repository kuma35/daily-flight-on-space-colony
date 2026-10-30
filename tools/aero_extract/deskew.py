import numpy as np
from PIL import Image

def best_angle(upright, lo=-5.0, hi=5.0, step=0.2, k=4):
    """行の濃度分布(行方向の合計)が最も鋭くなる回転角(度。PIL.rotate の向き)を探す。"""
    small = upright.resize((upright.width // k, upright.height // k), Image.BILINEAR)
    best, ba = -1, 0.0
    a = lo
    while a <= hi + 1e-9:
        r = small.rotate(a, resample=Image.BILINEAR, fillcolor=255)
        arr = (np.asarray(r) < 140).astype(np.float32)
        h, w = arr.shape
        prof = arr[int(h * 0.2):int(h * 0.95), int(w * 0.12):int(w * 0.92)].sum(axis=1)
        sharp = float((prof ** 2).sum())
        if sharp > best: best, ba = sharp, a
        a += step
    # 粗い探索のあと、最良角の周りを細かく
    lo2, hi2 = ba - step, ba + step; a = lo2
    while a <= hi2 + 1e-9:
        r = small.rotate(a, resample=Image.BILINEAR, fillcolor=255)
        arr = (np.asarray(r) < 140).astype(np.float32); h, w = arr.shape
        prof = arr[int(h * 0.2):int(h * 0.95), int(w * 0.12):int(w * 0.92)].sum(axis=1)
        sharp = float((prof ** 2).sum())
        if sharp > best: best, ba = sharp, a
        a += step / 4
    return ba
