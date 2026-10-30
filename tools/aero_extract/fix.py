"""セル認識結果の補正。数字の抽出 → 符号の決定 → 外れ値の検出。
JP: 値は 5 桁小数で末尾 0。符号と外れ値は、隣のセル(迎角方向・横滑り方向)との連続性で判断する。"""
import re, json, sys
import numpy as np
from parse_table import FIX

def digits_of(t):
    """文字列から値の数字列を取り出す。5 桁(小数のみ)か、整数部 1 桁つきの 6 桁。取れなければ None。
    JP: CZ など 1 を超える値は `1.18300` のように整数部が付く(6 桁)。"""
    s = ''.join(FIX.get(c, c) for c in t)
    m = re.search(r'(\d)\s*[.,·。]\s*(\d{5})(?!\d)', s)
    if m and m.group(1) in '12' and m.group(2).endswith('0'):
        return m.group(1) + m.group(2)                 # 整数部つき(1.xxxxx / 2.xxxxx)
    d = re.sub(r'[^0-9]', '', s)
    if len(d) == 5: return d
    if len(d) == 6 and d.endswith('0') and d[0] in '01' and not m: return d[:5]  # ごみの 1 桁
    return None

def sign_of(t):
    s = t.strip()
    if s.startswith('-') or s.startswith('=') or s.startswith('~'): return -1
    if s.startswith('+') or s.startswith('*'): return +1
    return 0   # 不明

# 20 迎角 × 19 横滑りの格子へ並べ替える。A 行は β=-30..-2(9 列)、B 行は β=0..30(10 列)。
def to_grid(cells):
    g = np.full((20, 19), np.nan); sg = np.zeros((20, 19), int); raw = [[None]*19 for _ in range(20)]
    for i, row in enumerate(cells):
        a = i // 2; off = 0 if i % 2 == 0 else 9
        for c, (t, s) in enumerate(row):
            j = off + c; raw[a][j] = t
            d = digits_of(t)
            if d is not None and d[-1] == '0':   # 末尾が 0 でない読みは信用しない
                g[a, j] = int(d) / 1e5; sg[a, j] = sign_of(t)
    return g, sg, raw

def neighbors(m, a, j):
    v = []
    for da, dj in ((-1,0),(1,0),(0,-1),(0,1)):
        x, y = a+da, j+dj
        if 0 <= x < m.shape[0] and 0 <= y < m.shape[1] and not np.isnan(m[x, y]): v.append(m[x, y])
    return v

def resolve(g, sg, thr=0.02, rounds=6):
    """符号付きの値 v に直し、外れ値の位置を返す。"""
    v = np.where(np.isnan(g), np.nan, g * np.where(sg == 0, 1, sg))   # 符号不明は + 仮置き
    for _ in range(rounds):
        changed = False
        for a in range(v.shape[0]):
            for j in range(v.shape[1]):
                if np.isnan(g[a, j]): continue
                nb = neighbors(v, a, j)
                if not nb: continue
                p = float(np.median(nb))
                best = min((g[a, j], -g[a, j]), key=lambda c: abs(c - p))
                if abs(best - v[a, j]) > 1e-12 and abs(best - p) < abs(v[a, j] - p) - 1e-12:
                    v[a, j] = best; changed = True
        if not changed: break
    flags = np.zeros_like(v, bool)
    for a in range(v.shape[0]):
        for j in range(v.shape[1]):
            if np.isnan(v[a, j]): flags[a, j] = True; continue
            nb = neighbors(v, a, j)
            if nb and abs(v[a, j] - float(np.median(nb))) > max(thr, 0.06 * abs(float(np.median(nb)))): flags[a, j] = True
    return v, flags

if __name__ == '__main__':
    cells = json.load(open(sys.argv[1]))
    g, sg, raw = to_grid(cells)
    v, flags = resolve(g, sg)
    print('未読(NaN):', int(np.isnan(v).sum()), ' 外れ値の疑い:', int(flags.sum()) - int(np.isnan(v).sum()), '/ 380')
    for a in range(20):
        print(f'{a:2d}', ' '.join(('*' if flags[a, j] else ' ') + (f'{v[a, j]:+.4f}' if not np.isnan(v[a, j]) else '  nan  ') for j in range(19)))


def mags_of(t):
    """セルの文字列から、あり得る大きさ(絶対値)の候補を返す。[小数のみ, 整数部つき] のうち読めたもの。
    JP: 整数部らしき 1 文字は、符号の誤認識(- が 1 に化ける等)のことがあるので、両方を候補にする。"""
    s = ''.join(FIX.get(c, c) for c in t)
    out = []
    m = re.search(r'(\d)\s*[.,·。]\s*(\d{5})(?!\d)', s)
    if m and m.group(2).endswith('0'):
        out.append(int(m.group(2)) / 1e5)
        if m.group(1) in '12': out.append(int(m.group(1) + m.group(2)) / 1e5)
        return out
    d = re.sub(r'[^0-9]', '', s)
    if len(d) == 5 and d.endswith('0'): return [int(d) / 1e5]
    if len(d) == 6 and d.endswith('0') and d[0] in '01': return [int(d[:5]) / 1e5]
    return []

def resolve_alts(raw, thr=0.02, rounds=8):
    """raw: 文字列の行列(行=迎角 / 列=横滑り)。候補と符号を、隣のセルとの連続性で決める。"""
    n = len(raw)
    cands = {}; sgn = {}
    for a in range(n):
        for j in range(19):
            t = raw[a][j]
            if t is None: continue
            m = mags_of(t)
            if m:
                if len(m) == 1 and m[0] < 1:
                    # JP: 整数部が別の記号に化けたセル(`!.10300` など)のために、+1 / +2 した候補も持たせる。
                    # 隣のセルの大きさに合うものが選ばれる(隣が小さければ元の値のまま)。
                    m = [m[0], m[0] + 1.0, m[0] + 2.0]
                cands[(a, j)] = m; sgn[(a, j)] = sign_of(t)
    v = np.full((n, 19), np.nan)
    for (a, j), m in cands.items():
        # JP: 整数部らしき数字が読めているときは、整数部つきを初期値にする(小数のみを初期値にすると、
        # 表全体が「1 未満」で自己整合してしまい、整数部の欠落を直せない)。符号が読めなければ負(CZ は大半が負)から始める。
        v[a, j] = (m[0] if len(m) == 3 else m[-1]) * (sgn[(a, j)] or (-1 if len(m) == 2 else 1))
    for _ in range(rounds):
        changed = False
        for (a, j), m in cands.items():
            nb = neighbors(v, a, j)
            if not nb: continue
            p = float(np.median(nb))
            mm = m
            if max(m) - min(m) >= 0.9:
                # JP: 整数部の候補(差が 1 以上)の選択は、同じ迎角の行全体の中央値の大きさを基準にする。
                # 隣の 4 セルは、同じ領域で一緒に読み誤っていることがあるため。符号は、このあと隣のセルで決める。
                row = [abs(v[a, k]) for k in range(19) if k != j and not np.isnan(v[a, k])]
                if len(row) >= 8:
                    pr = float(np.median(row)); mm = [min(m, key=lambda c: abs(c - pr))]
            signs = [sgn[(a, j)]] if sgn[(a, j)] else [1, -1]
            best = min((c * sg for c in mm for sg in signs), key=lambda c: abs(c - p))
            if abs(best - v[a, j]) > 1e-12 and abs(best - p) < abs(v[a, j] - p) - 1e-12:
                v[a, j] = best; changed = True
        if not changed: break
    flags = np.zeros_like(v, bool)
    for a in range(n):
        for j in range(19):
            if np.isnan(v[a, j]): flags[a, j] = True; continue
            nb = neighbors(v, a, j)
            if nb and abs(v[a, j] - float(np.median(nb))) > max(thr, 0.06 * abs(float(np.median(nb)))): flags[a, j] = True
    return v, flags


NEG_MARKS = '-=~—–一−'

def has_neg_marker(t):
    s = t.strip().lstrip('\'"`‘’“”:;,. ')
    return len(s) > 0 and s[0] in NEG_MARKS

def resolve_signed(raw, thr=0.02, force_neg_from_row=None):
    """符号は、`-` が読めたセルを根拠に決める。近傍(迎角 ±1 行、横滑り ±3 列)の過半数に `-` があれば負、なければ正。
    JP: 実際の表では、正の値は符号なし(.81500)、負の値は `-` つき。符号なしを「不明」として隣に合わせると、
    負の領域の判断が正の領域へ広がってしまう(CZ の迎角が負の側で大量に反転した)。
    大きさ(整数部の候補)の選択は、同じ迎角の行全体の中央値の大きさで決める。"""
    n = len(raw)
    cands = {}; marked = {}
    for a in range(n):
        for j in range(19):
            t = raw[a][j]
            if t is None: continue
            m = mags_of(t)
            if not m: continue
            if len(m) == 1 and m[0] < 1:
                m = [m[0], m[0] + 1.0, m[0] + 2.0]
            cands[(a, j)] = m; marked[(a, j)] = has_neg_marker(t)
    # 1. 大きさ: 候補が複数あるセルは、行全体の中央値(候補が 1 つのセルだけで作る)に近いものを選ぶ
    mag = {}
    for (a, j), m in cands.items():
        mag[(a, j)] = m[0] if len(m) == 3 else m[-1]          # 暫定: 小数のみ由来は小さい方、整数部が読めたものは整数部つき
    for _ in range(3):
        for (a, j), m in cands.items():
            if max(m) - min(m) < 0.9: continue
            row = [mag[(a, k)] for k in range(19) if k != j and (a, k) in mag]
            if len(row) >= 8:
                pr = float(np.median(row)); mag[(a, j)] = min(m, key=lambda c: abs(c - pr))
    # 2. 符号
    v = np.full((n, 19), np.nan)
    for (a, j), mg in mag.items():
        if marked[(a, j)]: neg = True
        elif force_neg_from_row is not None and a >= force_neg_from_row: neg = True
        else:
            win = [(x, y) for x in range(max(0, a - 1), min(n, a + 2)) for y in range(max(0, j - 3), min(19, j + 4))
                   if (x, y) != (a, j) and (x, y) in cands]
            neg = len(win) >= 3 and sum(marked[w] for w in win) / len(win) >= 0.5
        v[a, j] = -mg if neg else mg
    # 3. 疑わしいセル(隣との差が大きい)
    flags = np.zeros_like(v, bool)
    for a in range(n):
        for j in range(19):
            if np.isnan(v[a, j]): flags[a, j] = True; continue
            nb = neighbors(v, a, j)
            if nb and abs(v[a, j] - float(np.median(nb))) > max(thr, 0.06 * abs(float(np.median(nb)))): flags[a, j] = True
    return v, flags
