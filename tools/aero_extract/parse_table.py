"""NASA TP-1538 Table III の 1 ページ分の文字認識結果(JSON)から、迎角×横滑りの表を復元する。

JP: 迎角 20 段、横滑り 19 列(1 つの迎角に 2 行: 9 値 + 10 値)。値は必ず小数 5 桁で末尾が 0。
列の位置は見出し行(BETA)の座標から決める。疑わしいセルには flag を付け、後で目視・再認識する。
"""
import json, re, sys

ALPHAS = [-20,-15,-10,-5,0,5,10,15,20,25,30,35,40,45,50,55,60,70,80,90]
BETA_A = [-30,-25,-20,-15,-10,-8,-6,-4,-2]
BETA_B = [0,2,4,6,8,10,15,20,25,30]

# 文字認識で数字が化けやすい文字 → 数字
FIX = {'A':'8','B':'8','R':'8','O':'0','o':'0','D':'0','Q':'0','n':'0','U':'0',
       'I':'1','l':'1','!':'1','|':'1','i':'1','}':'1','t':'1','j':'1',
       '?':'2','P':'2','Z':'2','S':'5','s':'5','F':'5','q':'9','g':'9','b':'6','G':'6','T':'7','Y':'7'}

def norm(t):
    t = t.replace(' ', '')
    out = ''.join(FIX.get(c, c) for c in t)
    return out

DATA_RE = re.compile(r'^([-+=*])?\.?\d{5}$|^([-+=*])?\.\d{5}$')

def as_value(t):
    """データ値らしければ (数値, 疑わしいか) を返す。そうでなければ None。"""
    n = norm(t)
    neg = n.startswith(('-', '=', '~'))
    body = n.lstrip('-+=*~`\'"°.,:;_ ')
    body = body.replace('.', '').replace(',', '')
    if not re.fullmatch(r'\d{5}', body):
        return None
    val = int(body) / 100000.0
    return (-val if neg else val, not body.endswith('0'))

def split_tokens(items):
    out = []
    for it in items:
        parts = it['text'].split()
        if len(parts) <= 1:
            out.append(dict(it)); continue
        w = it['x1'] - it['x0']; tot = sum(len(p) for p in parts); pos = it['x0']
        for p in parts:
            pw = w * len(p) / tot
            d = dict(it); d['text'] = p; d['x0'] = pos; d['x1'] = pos + pw; d['x'] = pos + pw/2
            out.append(d); pos += pw
    return out

def cluster_lines(items, tol=18):
    items = sorted(items, key=lambda r: r['y'])
    lines, cur = [], []
    for it in items:
        if cur and it['y'] - cur[-1]['y'] > tol:
            lines.append(cur); cur = []
        cur.append(it)
    if cur: lines.append(cur)
    return lines

def parse_page(path):
    items = split_tokens(json.load(open(path)))
    lines = cluster_lines(items)
    # データ値らしい行(値が 6 個以上)だけを取り出す。
    data_lines = []
    for ln in lines:
        vals = [(it, as_value(it['text'])) for it in ln]
        vals = [(it, v) for it, v in vals if v is not None]
        if len(vals) >= 5:
            data_lines.append((sum(it['y'] for it, _ in vals)/len(vals), vals))
    return data_lines

if __name__ == '__main__':
    dl = parse_page(sys.argv[1])
    print(len(dl), '行のデータ行 (期待 40)')
    for y, vals in dl:
        print(f"y={y:6.0f} n={len(vals):2d} ", ' '.join(f"{v[0]:+.5f}{'?' if v[1] else ' '}" for _, v in vals))
