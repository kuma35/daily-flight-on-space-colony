"""Extract one LOD2 building (shape + texture UV) from a PLATEAU CityGML.

JP: PLATEAU の建築物 CityGML から、名前(gml:name)で指定した 1 棟の LOD2 形状
(屋根・壁・床の面)とテクスチャ座標(UV)を取り出し、局所座標(m。東=x、
上=y、南=z。Godot の右手系・y 上)の三角形リスト(JSON)にする。
試作(2026-11-09)。公開物には入れない(PLATEAU の回答待ち)。

使い方:
    python3 -I tools/plateau/lod2_extract.py <gml> <名前の部分一致> <出力 json>

出力 JSON: origin(緯度, 経度, 標高), image(jpg の相対パス。無ければ null),
positions(x,y,z の列), uvs(u,v の列。v は画像の上が 0 に変換済み),
indices, kinds(三角形ごとに roof/wall/ground)。
テクスチャの無い面の UV は (0,0) で、kind を見て色を塗る。

既知の制約(試作): (1) 面の穴(gml:interior)は無視する(穴が塞がる。倉敷市立美術館の
屋根に 1 つ)。(2) 1 棟が複数の画像を参照すると、最後の画像を採る(別画像の面に
誤った UV が付く)。(3) 三角形の巻き順はそろえていない(両面描画で見る)。
"""
import json
import math
import re
import sys

R_EARTH = 6378137.0
## ear_clip が、退化(共線・重複の点)で捨てた頂点の数(呼び出し側が、0 でなければ警告する)
DROPPED = [0]


def _tri_area2(a, b, c):
    """Return twice the signed area of a 2D triangle."""
    return (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])


def _in_tri(p, a, b, c):
    """Return True if point p is inside (or on) the 2D triangle abc."""
    d1 = _tri_area2(p, a, b)
    d2 = _tri_area2(p, b, c)
    d3 = _tri_area2(p, c, a)
    neg = d1 < 0 or d2 < 0 or d3 < 0
    pos = d1 > 0 or d2 > 0 or d3 > 0
    return not (neg and pos)


def ear_clip(pts3):
    """Triangulate a planar 3D polygon (ring without closing point).

    JP: 面の法線の主軸で 2D に落として耳切り。凹多角形に対応。三角形の頂点番号の列を返す。
    """
    n = len(pts3)
    if n < 3:
        return []
    # Newell 法の法線
    nx = ny = nz = 0.0
    for i in range(n):
        x1, y1, z1 = pts3[i]
        x2, y2, z2 = pts3[(i + 1) % n]
        nx += (y1 - y2) * (z1 + z2)
        ny += (z1 - z2) * (x1 + x2)
        nz += (x1 - x2) * (y1 + y2)
    ax = max(range(3), key=lambda k: abs((nx, ny, nz)[k]))
    keep = [k for k in range(3) if k != ax]
    p2 = [(p[keep[0]], p[keep[1]]) for p in pts3]
    # 2D で反時計回りになるよう、向きをそろえる
    area = sum(_tri_area2((0, 0), p2[i], p2[(i + 1) % n]) for i in range(n))
    idx = list(range(n))
    if area < 0:
        idx.reverse()
    tris = []
    guard = 0
    while len(idx) > 3 and guard < 10000:
        guard += 1
        found = False
        m = len(idx)
        for k in range(m):
            i0, i1, i2 = idx[k - 1], idx[k], idx[(k + 1) % m]
            a, b, c = p2[i0], p2[i1], p2[i2]
            if _tri_area2(a, b, c) <= 1e-12:
                continue
            # 橋渡しで重複した頂点(座標が耳の頂点と同じ)は、内側とみなさない
            if any(_in_tri(p2[j], a, b, c) for j in idx
                   if j not in (i0, i1, i2)
                   and p2[j] not in (a, b, c)):
                continue
            tris.append((i0, i1, i2))
            idx.pop(k)
            found = True
            break
        if not found:
            # 退化(共線の点・重複点など): 耳の面積が最小の頂点を落として続行
            m = len(idx)
            k = min(range(m), key=lambda q: abs(_tri_area2(
                p2[idx[q - 1]], p2[idx[q]], p2[idx[(q + 1) % m]])))
            idx.pop(k)
            DROPPED[0] += 1
    if len(idx) == 3:
        tris.append(tuple(idx))
    return tris


def parse(gml_path, name_part):
    """Return (building xml, whole-file text)."""
    text = open(gml_path, encoding="utf8").read()
    for b in re.findall(r"<bldg:Building .*?</bldg:Building>", text, re.S):
        m = re.search(r"<gml:name>([^<]*)", b)
        if m and name_part in m[1]:
            return b, text
    raise SystemExit("建物が見つからない: " + name_part)


def main():
    gml, name, out = sys.argv[1:4]
    b, text = parse(gml, name)

    # --- リング(面の外周)を種類つきで集める ---
    rings = []  # (ring_id, kind, [(lat,lon,h),...])
    for kind_tag, kind in (("RoofSurface", "roof"), ("WallSurface", "wall"),
                           ("GroundSurface", "ground")):
        for s in re.findall(r"<bldg:%s .*?</bldg:%s>" % (kind_tag, kind_tag),
                            b, re.S):
            for rid, pl in re.findall(
                    r'<gml:exterior>\s*<gml:LinearRing gml:id="([^"]*)">'
                    r"\s*<gml:posList>([^<]*)</gml:posList>", s, re.S):
                v = [float(x) for x in pl.split()]
                pts = [(v[i], v[i + 1], v[i + 2]) for i in range(0, len(v), 3)]
                if pts[0] == pts[-1]:
                    pts = pts[:-1]
                rings.append((rid, kind, pts))
    ring_ids = {r[0] for r in rings}

    # --- テクスチャ(この建物の面を参照するもの) ---
    uv_of = {}
    image = None
    for m in re.finditer(
            r"<app:ParameterizedTexture>(.*?)</app:ParameterizedTexture>",
            text, re.S):
        s = m[1]
        img = re.search(r"<app:imageURI>([^<]*)", s)[1]
        for rid, co in re.findall(
                r'<app:textureCoordinates ring="#([^"]*)">([^<]*)<', s):
            if rid in ring_ids:
                v = [float(x) for x in co.split()]
                uv = [(v[i], v[i + 1]) for i in range(0, len(v), 2)]
                if uv[0] == uv[-1]:
                    uv = uv[:-1]
                uv_of[rid] = uv
                if image not in (None, img):
                    print("警告: 複数の画像", image, img)
                image = img

    # --- 局所座標へ ---
    lat0 = sum(p[0] for r in rings for p in r[2]) / sum(len(r[2]) for r in rings)
    lon0 = sum(p[1] for r in rings for p in r[2]) / sum(len(r[2]) for r in rings)
    h0 = min(p[2] for r in rings for p in r[2])
    kx = math.radians(1) * R_EARTH * math.cos(math.radians(lat0))
    ky = math.radians(1) * R_EARTH

    positions, uvs, indices, kinds = [], [], [], []
    skipped = 0
    for rid, kind, pts in rings:
        p3 = [((p[1] - lon0) * kx, p[2] - h0, -(p[0] - lat0) * ky)
              for p in pts]
        uv = uv_of.get(rid)
        if uv is not None and len(uv) != len(pts):
            uv = None
        tris = ear_clip(p3)
        if not tris:
            skipped += 1
            continue
        base = len(positions)
        for i, p in enumerate(p3):
            positions.append([round(c, 3) for c in p])
            if uv:
                uvs.append([uv[i][0], round(1.0 - uv[i][1], 4)])
            else:
                uvs.append([0.0, 0.0])
        for a, bb, c in tris:
            indices.append([base + a, base + bb, base + c])
            kinds.append(kind)

    res = {"name": name, "origin": [lat0, lon0, h0],
           "image": image, "positions": positions, "uvs": uvs,
           "indices": indices, "kinds": kinds}
    json.dump(res, open(out, "w", encoding="utf-8"), ensure_ascii=False)
    print("面", len(rings), "三角形", len(indices), "頂点", len(positions),
          "UV あり面", len(uv_of), "スキップ", skipped, "画像", image)
    xs = [p[0] for p in positions]
    ys = [p[1] for p in positions]
    zs = [p[2] for p in positions]
    print("大きさ(m): 東西 %.1f 高さ %.1f 南北 %.1f" % (
        max(xs) - min(xs), max(ys) - min(ys), max(zs) - min(zs)))


if __name__ == "__main__":
    main()
