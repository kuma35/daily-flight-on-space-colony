import numpy as np
from PIL import Image
from run_all2 import PITCH, ocr_rec, good

def tight_bounds(ink, cx, y, hh=20, gap=22):
    """列の中心 cx の周りで、隣の数字との隙間(空白の列)で区切った 1 つの数字の塊の左右端を返す。"""
    H, W = ink.shape
    x0 = int(max(0, cx - 0.62 * PITCH)); x1 = int(min(W, cx + 0.62 * PITCH))
    y0 = int(max(0, y - hh)); y1 = int(min(H, y + hh))
    if x1 - x0 < 30 or y1 - y0 < 10: return None
    on = ink[y0:y1, x0:x1].sum(axis=0) >= 2
    runs = []; s = None
    for i, v in enumerate(on):
        if v and s is None: s = i
        if not v and s is not None: runs.append([s, i]); s = None
    if s is not None: runs.append([s, len(on)])
    merged = []
    for r in runs:
        if merged and r[0] - merged[-1][1] < gap: merged[-1][1] = r[1]
        else: merged.append(r)
    best = None
    for a, b in merged:
        ov = min(b, cx - x0 + 30) - max(a, cx - x0 - 30)   # 中心 ±30px との重なり
        if ov > 0 and (best is None or (b - a) > (best[1] - best[0])): best = (a, b)
    if best is None: return None
    return x0 + best[0], x0 + best[1]

def read_tight(img, ink, cx, y, scale=2, hh=20, margin=8, gap=22):
    tb = tight_bounds(ink, cx, y, hh, gap)
    if tb is None:
        box = (int(cx - PITCH * 0.46), int(y - hh), int(cx + PITCH * 0.46), int(y + hh))
    else:
        box = (tb[0] - margin, int(y - hh), tb[1] + margin, int(y + hh))
    return ocr_rec(img.crop(box), scale)

VARIANTS = [(2, 20, 8, 22), (3, 22, 10, 18), (2, 18, 6, 26), (3, 20, 12, 16), (4, 21, 8, 22)]

def read_tight_retry(img, ink, cx, y):
    first = None
    for scale, hh, margin, gap in VARIANTS:
        t, s = read_tight(img, ink, cx, y, scale, hh, margin, gap)
        if first is None: first = (t, s)
        if good(t): return t, s
    return first
