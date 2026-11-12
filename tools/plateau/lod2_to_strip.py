"""Convert picked PLATEAU LOD2 buildings into meshes in the strip frame of the game.

JP: PLATEAU の建築物(LOD2)のうち、ユーザーが指定した建物だけを、ゲームの帯の座標(箱と同じ座標系)の
三角形メッシュ(+ テクスチャ jpg)にする。ゲームは、指定した建物の箱を、このメッシュに差し替えて描く
(衝突判定は箱のまま。メニューの「建物の詳細(LOD2)」で、箱に戻せる)。SPECS/terrain-godot.md の「建物の足切りの例外と LOD2」。

前提: 指定した建物は、`bldg_to_strip.py` の出力(`buildings.npy`)に入っている(足切りを通った)建物。
入っていない建物は、今は取り込まない(足切りの例外は未実装)。

指定: --name <建物の名前(完全一致)> / --id <CityGML の建物の gml:id> を何度でも、または --picks <JSON ファイル>
(`[{"id": "bldg_...", "name": "付けた名前"}, ...]`。地図の HTML が書き出す。`name` が空なら GML の名前。`["bldg_...", ...]` の配列も読む)。

使い方:
    python3 -I tools/plateau/lod2_to_strip.py <地域格子> <帯> <建物 GML のフォルダ> <bldg_to_strip の出力> <出力フォルダ> \\
        --zip-url <配布 ZIP の URL> [--name 名前]... [--id ID]... [--picks picks.json] [--adjust adjust.json] [--max-texture 1024] [--raw] [--skip-missing] [--force]
    --max-texture: テクスチャの長辺の上限(px。既定 1024。0 で縮小しない)。豊橋の LOD2 は、画像が大きい(最大 8192 px。全 203 棟で、縮小しないと GPU のメモリ 約 4.9 GB)ので、縮小する
    --adjust: 個別調整(`tools/plateau/plans/<地形名>_lod2_adjust.json`。`terrain_pads.py` の説明)。sink_m = LOD2 の底を床から下げる量(m)を、lod2.json に書く
    --skip-missing: 足切りを通っていない建物(地形を作り直して、表から外れたもの)は、警告して飛ばす(既定は、止まる)
    --raw: テクスチャの明るさを補正しない(既定は、箱のクリーム色=昼光色へ寄せる)

出力フォルダ(git の外。PLATEAU 由来):
    lod2.json   建物ごとの {name, gml_id, row(buildings.f32 の行), a, theta, width, depth, height, parts[]}。
                parts[] = {image(jpg のファイル名または ""), positions([x,y,z,...]), uvs([u,v,...]), indices([i,j,k,...])}。
                局所座標(箱の底の中心が原点。x = スピンワード(右)、y = 上、z = −軸方向。y = 0 は LOD2 の最も低い点)。
                三角形の頂点順は、外向きが表になる(Godot の表 = 時計回り)。
    tex<連番>.jpg   テクスチャ(配布 ZIP の udx/bldg/<メッシュ>_bldg_6697_appearance/ から。名前は出てきた順の連番。
                    3 次メッシュ番号を含めない = 同梱物から位置の手がかりを除く。2026-11-12)
    lod2.json の sources   出典(PLATEAU の都市・年度・データセットのページ。`--zip-url` から)
Godot へは、このフォルダの中身を `user://terrain/<地形名>/lod2/` へ手でコピーする。
"""
import glob
import json
import math
import os
import re
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bldg_to_strip as B  # noqa: E402
from dem_to_grid import check_outside_git  # noqa: E402
from lod2_extract import ear_clip  # noqa: E402
import lod2_extract as lod2_extract_mod  # noqa: E402
import public_meta  # noqa: E402

# 昼光色への補正(ゲームの箱 TERRAIN_BUILDING_COLOR = クリーム色に寄せる。ユーザー要望 2026-11-09:
# 暗く見えるのは画像も昼光色に合わせ、画像のディテールが飛ばない範囲で)。
# 単調なガンマ曲線で、使われている画素の平均の明るさを TARGET_MEAN へ持ち上げる(白に張り付かない = 飛ばない)。
# そのあと、輝度を保ったまま、クリーム色へ TINT の割合だけ寄せる。--raw で、補正しない。
CREAM = (0.86, 0.84, 0.79)
TARGET_MEAN = 0.78
MIN_GAMMA = 0.45
TINT = 0.4

BUILDING_ID = re.compile(r'<bldg:Building [^>]*gml:id="([^"]*)"')
NAME = re.compile(r"<gml:name>([^<]*)")
SURFACES = (("RoofSurface", "roof"), ("WallSurface", "wall"), ("GroundSurface", "ground"))
# JP: リングの gml:id は、無いデータもある(豊橋。2026-11-11)。無いリングは、UV を引けないので、テクスチャなしの面(箱と同じ色)になる
RING = re.compile(r'<gml:(exterior|interior)>\s*<gml:LinearRing(?: gml:id="([^"]*)")?>\s*<gml:posList>([^<]*)</gml:posList>', re.S)


def daylight(data, max_side=0):
    """Return jpg bytes of the image brightened toward the daylight cream colour.

    JP: 画像の明るさを昼光色(箱のクリーム色)へ寄せた jpg のバイト列を返す。使われていない画素(真っ白・真っ黒の余白)は
    平均に入れない。ディテールは、補正前後の輝度の標準偏差の比を表示して確かめる。
    """
    import io
    from PIL import Image
    img = Image.open(io.BytesIO(data)).convert("RGB")
    if max_side and max(img.size) > max_side:             # 長辺を max_side px までに縮小(UV は 0〜1 なので、そのまま使える)
        k = max_side / max(img.size)
        img = img.resize((max(1, round(img.size[0] * k)), max(1, round(img.size[1] * k))), Image.LANCZOS)
    a = np.asarray(img, dtype=np.float32) / 255.0
    lum = a @ np.array([0.2126, 0.7152, 0.0722], dtype=np.float32)
    used = (lum > 0.02) & (lum < 0.995)
    if used.sum() < 100:
        return data
    mean = float(lum[used].mean())
    gamma = 1.0
    if mean < TARGET_MEAN:
        gamma = max(MIN_GAMMA, math.log(TARGET_MEAN) / math.log(max(mean, 1e-3)))
    b = np.power(a, gamma)
    lb = b @ np.array([0.2126, 0.7152, 0.0722], dtype=np.float32)
    cream = np.array(CREAM, dtype=np.float32)
    cream = cream / float(cream @ np.array([0.2126, 0.7152, 0.0722], dtype=np.float32))
    b = np.clip(b * (1.0 - TINT) + lb[..., None] * cream * TINT, 0.0, 1.0)
    out_l = b @ np.array([0.2126, 0.7152, 0.0722], dtype=np.float32)
    print("  補正: 平均の明るさ %.2f → %.2f(ガンマ %.2f)、輝度の標準偏差の比 %.2f(1 に近いほどディテールが残る)" % (
        mean, float(out_l[used].mean()), gamma, float(out_l[used].std() / max(lum[used].std(), 1e-6))))
    buf = io.BytesIO()
    Image.fromarray((b * 255.0 + 0.5).astype(np.uint8)).save(buf, "JPEG", quality=92, subsampling=0)
    return buf.getvalue()


def newell(pts):
    """Return the (unnormalised) normal of a 3D polygon (Newell's method)."""
    nx = ny = nz = 0.0
    n = len(pts)
    for i in range(n):
        x1, y1, z1 = pts[i]
        x2, y2, z2 = pts[(i + 1) % n]
        nx += (y1 - y2) * (z1 + z2)
        ny += (z1 - z2) * (x1 + x2)
        nz += (x1 - x2) * (y1 + y2)
    return nx, ny, nz


def _seg_cross(p, q, r, s):
    """Return True if the 2D segments pq and rs cross properly (shared endpoints do not count)."""
    def o(a, b, c):
        return (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])
    d1, d2, d3, d4 = o(p, q, r), o(p, q, s), o(r, s, p), o(r, s, q)
    return (d1 * d2 < -1e-12) and (d3 * d4 < -1e-12)


def _inside(pt, poly):
    """Return True if the 2D point is inside the polygon (ray casting)."""
    x, y = pt
    inside = False
    n = len(poly)
    for i in range(n):
        x1, y1 = poly[i]
        x2, y2 = poly[(i + 1) % n]
        if (y1 > y) != (y2 > y) and x < (x2 - x1) * (y - y1) / (y2 - y1) + x1:
            inside = not inside
    return inside


def merge_holes(outer, holes, drop_axis):
    """Merge hole rings into the outer ring by bridges; return the merged list of (xyz, uv).

    JP: 外周の頂点と穴の頂点を橋(同じ点を 2 回通る)でつなぎ、穴のある面を 1 つの輪にする。
    ring の各要素は (xyz, uv)。2D 投影は、drop_axis(法線の主軸)を落とす。
    橋は、外周と穴のどの辺とも交わらない最短の組を選ぶ。見つからない穴は、無視する(塞がる)。
    """
    keep = [k for k in range(3) if k != drop_axis]

    def p2(v):
        return (v[0][keep[0]], v[0][keep[1]])

    def area(r):
        return sum(p2(r[i])[0] * p2(r[(i + 1) % len(r)])[1] - p2(r[(i + 1) % len(r)])[0] * p2(r[i])[1] for i in range(len(r)))

    outer = list(outer)
    if area(outer) < 0:
        outer.reverse()
    holes = [list(h) for h in holes]
    for h in holes:
        if area(h) > 0:             # 穴は、外周と逆向き
            h.reverse()
    # 右端の穴から順に
    holes.sort(key=lambda h: -max(p2(v)[0] for v in h))
    for h in holes:
        best = None
        edges = [(p2(outer[i]), p2(outer[(i + 1) % len(outer)])) for i in range(len(outer))]
        for hh in holes:                      # まだつないでいない穴の辺も、橋が横切ってはいけない
            edges += [(p2(hh[i]), p2(hh[(i + 1) % len(hh)])) for i in range(len(hh))]
        outer2 = [p2(v) for v in outer]
        for i, ov in enumerate(outer):
            for j, hv in enumerate(h):
                a, b = p2(ov), p2(hv)
                d = (a[0] - b[0]) ** 2 + (a[1] - b[1]) ** 2
                if best is not None and d >= best[0]:
                    continue
                if any(_seg_cross(a, b, e0, e1) for e0, e1 in edges):
                    continue
                if not _inside(((a[0] + b[0]) / 2, (a[1] + b[1]) / 2), outer2):      # 凹の外周で、橋が外を通らない
                    continue
                best = (d, i, j)
        if best is None:
            print("警告: 穴の橋が見つからない(穴が塞がる)")
            continue
        _, i, j = best
        outer = outer[:i + 1] + h[j:] + h[:j + 1] + outer[i:]
    return outer


def triangulate(outer, holes):
    """Triangulate a planar polygon with holes; return triangles (index triples) and the vertex list.

    JP: 面(穴つき)を三角形にする。三角形の頂点順は、面の法線(外周の向き)を表にそろえる(CityGML は、外周が外から見て反時計回り)。
    """
    n = newell([v[0] for v in outer])
    ax = max(range(3), key=lambda k: abs(n[k]))
    ring = merge_holes(outer, holes, ax) if holes else list(outer)
    tris = ear_clip([v[0] for v in ring])
    out = []
    for a, b, c in tris:
        t = newell([ring[a][0], ring[b][0], ring[c][0]])
        if t[0] * n[0] + t[1] * n[1] + t[2] * n[2] < 0:
            b, c = c, b
        out.append((a, b, c))
    return out, ring


def find_picks(files, names, ids):
    """Return {gml_id: (global index, building xml, name, file)} for the picked buildings."""
    found = {}
    idx = 0
    for path in files:
        text = open(path, encoding="utf-8").read()
        for m in B.BUILDING.finditer(text):
            b = m.group(0)
            i, idx = idx, idx + 1
            gid = BUILDING_ID.search(b)
            nm = NAME.search(b)
            gid = gid.group(1) if gid else "(id なし #%d)" % i       # id が無い建物どうしを混ぜない
            nm = nm.group(1).strip() if nm else ""
            if gid in ids or (nm and nm in names):
                found.setdefault(gid, []).append((i, b, nm, path, text))
    return found


def main():
    """Command line entry point."""
    argv = sys.argv[1:]
    names, ids, picks, zip_url, force, raw, skip_missing, adjust_path, max_tex = set(), set(), None, None, False, False, False, None, 1024
    pos = []
    i = 0
    while i < len(argv):
        a = argv[i]
        if a in ("--name", "--id", "--picks", "--zip-url", "--adjust", "--max-texture"):
            if i + 1 >= len(argv):
                sys.exit("%s の値が無い" % a)
            v = argv[i + 1]
            if a == "--name":
                names.add(v)
            elif a == "--id":
                ids.add(v)
            elif a == "--picks":
                picks = v
            elif a == "--adjust":
                adjust_path = v
            elif a == "--max-texture":
                max_tex = int(v)
            else:
                zip_url = v
            i += 2
        elif a == "--force":
            force = True
            i += 1
        elif a == "--raw":
            raw = True
            i += 1
        elif a == "--skip-missing":
            skip_missing = True
            i += 1
        elif a.startswith("--"):
            sys.exit("未知のオプション: %s\n%s" % (a, __doc__))
        else:
            pos.append(a)
            i += 1
    if len(pos) != 5:
        sys.exit(__doc__)
    adjust = json.load(open(os.path.expanduser(adjust_path), encoding="utf-8")) if adjust_path else {}      # 個別調整(sink_m など)
    for gid_, a_ in adjust.items():
        if isinstance(a_, dict) and "sink_m" in a_:
            v_ = a_["sink_m"]
            if isinstance(v_, bool) or not isinstance(v_, (int, float)) or not math.isfinite(v_) or not 0.0 <= v_ <= 40.0:
                sys.exit("adjust.json の sink_m が不正(0〜40 の数): %s %r" % (gid_, v_))
    given = {}                  # gml:id → ユーザーが付けた名前(地図の HTML の入力。空なら GML の名前のまま)
    if picks:
        for x in json.load(open(os.path.expanduser(picks), encoding="utf-8")):
            if isinstance(x, dict):
                ids.add(x["id"])
                if x.get("name"):
                    given[x["id"]] = x["name"]
            else:
                ids.add(x)
    if not (names or ids):
        sys.exit("建物の指定が無い(--name / --id / --picks)")
    grid_dir, strip_dir, gml_dir, bs_dir, out_dir = [os.path.expanduser(p).rstrip("/") for p in pos]
    check_outside_git(out_dir)
    if os.path.exists(out_dir) and os.listdir(out_dir) and not force:
        sys.exit("出力先が空でない: %s (上書きするなら --force)" % out_dir)
    files = sorted(glob.glob(os.path.join(gml_dir, "*_bldg_*.gml")))
    strip = B.load_strip(strip_dir, grid_dir)
    table = np.load(os.path.join(bs_dir, "buildings.npy"))
    row_of = {int(r[7]): k for k, r in enumerate(table)}

    found = find_picks(files, names, ids)
    exist = glob.glob(os.path.join(out_dir, "tex[0-9][0-9][0-9][0-9].*"))
    tex_start = max([int(os.path.basename(f)[3:7]) for f in exist] + [0])         # 同じ出力先に別の実行の画像が残っていても、連番がぶつからないように続きから振る
    if any(f.endswith(".jpg") and not os.path.basename(f).startswith("tex") for f in glob.glob(os.path.join(out_dir, "*.jpg"))):
        print("警告: 出力先に、古い名前(メッシュ番号つき)の jpg が残っている。同梱前に消すこと(位置の手がかり): %s" % out_dir)
    result, images, alias = [], {}, {}                  # alias: 元の画像のパス → 同梱するファイル名(連番)
    for gid, hits in found.items():
        if len(hits) != 1:
            sys.exit("同じ ID の建物が複数ある: %s" % gid)
    # 名前が複数の建物に当たったら止める(--id で指定し直す)
    by_name = {}
    for gid, (h,) in found.items():
        if h[2] in names:
            by_name.setdefault(h[2], []).append(gid)
    for nm in names:
        if nm not in by_name:
            sys.exit("名前の建物が見つからない: %s" % nm)
        if len(by_name[nm]) > 1:
            sys.exit("名前が複数の建物に当たる: %s → %s(--id で指定する)" % (nm, by_name[nm]))
    for gid in ids:
        if gid not in found:
            sys.exit("ID の建物が見つからない: %s" % gid)

    for gid, ((gi, b, nm, path, text),) in found.items():
        if gi not in row_of:
            if skip_missing:
                print("警告: この建物は、足切りを通っていない(buildings.npy に無い)ので飛ばす: %s %s" % (given.get(gid, nm), gid))
                continue
            sys.exit("この建物は、足切りを通っていない(buildings.npy に無い): %s %s(今は、足切りを通った建物だけ取り込む。--skip-missing で飛ばせる)" % (nm, gid))
        row = row_of[gi]
        trow = table[row]
        # --- フットプリント → 帯の座標(bldg_to_strip.run と同じ手順)。長方形の中心 (cx, cy) を原点にする ---
        fps = B.parse_buildings(b)
        fp = fps[0][0]
        xy = np.column_stack([(fp[:, 1] - strip["o_lon"]) * strip["m_lon"], (fp[:, 0] - strip["o_lat"]) * strip["m_lat"]])
        frame = None
        if strip["frames"] is not None:
            cxy = xy.mean(axis=0)
            best = None
            for fr in strip["frames"]:
                a_l, xr_l = B.strip_coords(cxy[0], cxy[1], fr["lx"], fr["ly"], fr["bearing"])
                if abs(a_l) < fr["a_half"] and abs(xr_l) < 1800.0 and (best is None or abs(xr_l) < best[0]):
                    best = (abs(xr_l), fr)
            frame = best[1] if best else None
        frame = frame or B.default_frame(strip)
        ax = np.array([B.strip_coords(x, y, frame["lx"], frame["ly"], frame["bearing"]) for x, y in xy])
        cx, cy, w, d, yaw = B.min_area_rect(ax)
        if abs((cx + frame["a_off"]) - trow[0]) > 0.5 or abs(w - trow[3]) > 0.5:
            sys.exit("表の行とこの建物が合わない(buildings.npy を作り直した?): %s" % nm)

        # --- LOD2 の面 → 局所座標 ---
        faces = []        # (kind, [rings]) ring = [(lat, lon, h)], 先頭が外周
        ring_ids = {}
        for tag, kind in SURFACES:
            for s in re.findall(r"<bldg:%s[ >].*?</bldg:%s>" % (tag, tag), b, re.S):      # 面の要素に属性が無い(`<bldg:WallSurface>`)データもある
                rings = []
                for typ, rid, pl in RING.findall(s):
                    v = [float(x) for x in pl.split()]
                    pts = [(v[k], v[k + 1], v[k + 2]) for k in range(0, len(v), 3)]
                    if pts[0] == pts[-1]:
                        pts = pts[:-1]
                    rings.append((typ, rid, pts))
                if rings and rings[0][0] == "exterior":
                    faces.append((kind, rings))
        if not faces:
            sys.exit("LOD2 の面が無い(LOD1 だけの建物): %s" % nm)
        base_h = min(p[2] for _, rs in faces for r in rs for p in r[2])
        # テクスチャ座標(この建物のリングだけ)
        all_ids = {r[1] for _, rs in faces for r in rs}
        uv_of, img_of = {}, {}
        for m in re.finditer(r"<app:ParameterizedTexture>(.*?)</app:ParameterizedTexture>", text, re.S):
            s = m.group(1)
            im = re.search(r"<app:imageURI>([^<]*)", s)
            if im is None:
                continue
            img = im.group(1)
            for rid, co in re.findall(r'<app:textureCoordinates ring="#([^"]*)">([^<]*)<', s):
                if rid in all_ids:
                    v = [float(x) for x in co.split()]
                    uv = [(v[k], 1.0 - v[k + 1]) for k in range(0, len(v) - 1, 2)]      # 画像の上が v = 0
                    if len(uv) >= 2 and uv[0] == uv[-1]:
                        uv = uv[:-1]
                    uv_of[rid] = uv
                    img_of[rid] = img

        def local(p):
            x = (p[1] - strip["o_lon"]) * strip["m_lon"]
            y = (p[0] - strip["o_lat"]) * strip["m_lat"]
            a, xr = B.strip_coords(x, y, frame["lx"], frame["ly"], frame["bearing"])
            return (xr - cy, p[2] - base_h, -(a - cx))

        parts = {}        # 画像 → {positions, uvs, indices}
        up_ok = up_n = 0
        dropped_before = lod2_extract_mod.DROPPED[0]
        for kind, rings in faces:
            conv = []
            image = ""
            for typ, rid, pts in rings:
                uv = uv_of.get(rid)
                if uv is not None and len(uv) != len(pts):
                    uv = None
                if uv is not None:
                    image = img_of[rid]
                elif image:
                    print("警告: 面の一部のリング(穴)に UV が無い(その頂点は (0,0)): %s" % nm)
                conv.append([(local(p), uv[k] if uv else (0.0, 0.0)) for k, p in enumerate(pts)])
            try:
                tris, ring = triangulate(conv[0], conv[1:])
            except Exception as e:             # 退化した面
                print("警告: 面を三角形にできない(%s): %s" % (kind, e))
                continue
            part = parts.setdefault(image, {"positions": [], "uvs": [], "indices": []})
            base = len(part["positions"]) // 3
            for pos_, uv_ in ring:
                part["positions"] += [round(pos_[0], 3), round(pos_[1], 3), round(pos_[2], 3)]
                part["uvs"] += [round(uv_[0], 4), round(uv_[1], 4)]
            for a_, b_, c_ in tris:
                # Godot の表は時計回りなので、外向き(反時計回り)の並びを逆にして出す
                part["indices"] += [base + a_, base + c_, base + b_]
                nrm = newell([ring[a_][0], ring[b_][0], ring[c_][0]])
                if kind == "roof":
                    up_n += 1
                    up_ok += 1 if nrm[1] > 0 else 0
        if lod2_extract_mod.DROPPED[0] > dropped_before:
            print("警告: %s: 三角形分割で、退化した頂点を %d 個捨てた(面に欠けがあるかもしれない)" % (given.get(gid, nm) or gid, lod2_extract_mod.DROPPED[0] - dropped_before))
        out_parts = []
        for image, pd in parts.items():
            fname = ""
            if image:
                fname = alias.get(image)
                if fname is None:                                      # 3 次メッシュ番号を含む元の名前は同梱しない(位置の手がかり)。出てきた順の連番にする
                    fname = alias[image] = "tex%04d%s" % (tex_start + len(alias) + 1, os.path.splitext(image)[1].lower() or ".jpg")
                    images[fname] = "udx/bldg/" + image
            out_parts.append({"image": fname, **pd})
        ntri = sum(len(p["indices"]) // 3 for p in out_parts)
        print("%s: 行 %d、三角形 %d、画像 %s、屋根の法線が上向き %d/%d" % (nm or gid, row, ntri, sorted({p["image"] for p in out_parts}), up_ok, up_n))
        result.append({
            "name": given.get(gid, nm), "gml_id": gid, "row": row, "a": float(trow[0]), "theta": float(trow[1]),
            "width": float(trow[3]), "depth": float(trow[4]), "height": float(trow[5]), "parts": out_parts,
            **({"sink_m": float(adjust[gid]["sink_m"])} if gid in adjust and "sink_m" in adjust[gid] else {}),
        })

    import lod2_extract
    if lod2_extract.DROPPED[0]:
        print("警告: 三角形分割で、退化した頂点を %d 個捨てた(面に欠けがあるかもしれない)" % lod2_extract.DROPPED[0])
    for gid_, a_ in adjust.items():                      # 綴りの間違いで、黙って無視されないように
        if isinstance(a_, dict) and "sink_m" in a_ and gid_ not in found:
            print("警告: adjust.json の %s(%s)は、選んだ建物にない。sink_m を無視する" % (gid_, a_.get("name", "")))
    os.makedirs(out_dir, exist_ok=True)
    if images:
        if not zip_url:
            sys.exit("テクスチャを取るには --zip-url が要る")
        import remote_zip
        z = remote_zip.open_zip(zip_url)
        names_in_zip = z.namelist()
        for fname, inner in images.items():
            inner = next((n for n in names_in_zip if n.endswith(inner)), inner)      # ZIP に最上位のフォルダがあっても読む
            data = z.read(inner)
            if not raw:
                print("画像:", fname)
                data = daylight(data, max_tex)
            with open(os.path.join(out_dir, fname), "wb") as f:
                f.write(data)
            print("画像:", fname, len(data), "バイト")
    with open(os.path.join(out_dir, "lod2.json"), "w", encoding="utf-8") as f:
        json.dump({"version": 1, "buildings": result,
                   "sources": {"plateau": [e for e in [public_meta.plateau_entry(zip_url)] if e], "tool": "tools/plateau/lod2_to_strip.py"}},
                  f, ensure_ascii=False, allow_nan=False)
    print("保存:", out_dir, "(%d 棟)" % len(result))


if __name__ == "__main__":
    main()
