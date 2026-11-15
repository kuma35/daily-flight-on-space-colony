"""Print elevation and slope statistics of one PLATEAU relief (dem) GML.

JP: PLATEAU の CityGML 配布 ZIP の中の地形ファイル(udx/dem/*.gml)を 1 つ、
ZIP 全体を取らずにストリームで読み、標高と傾斜の分布を出す。
地形は三角網(TIN)で、緯度経度(JGD2011、EPSG:6697)+標高。
分位は、三角形を水平に投影した面積で重みづけしている。急斜面は実際の表面積より
軽く数えるので、傾斜の分位は、実面積で見るより低めに出る。

使い方(まず `remote_zip.py` で dem のファイル名を調べる):
    python3 -I tools/plateau/dem_stats.py <CityGML ZIP の URL> udx/dem/<名前>.gml

規模の目安(2026-11-02 に測った 4 区画。4 分割された区画): 約 5.7 km x 4.6 km、
圧縮 15〜50 MB、解凍後 0.2〜0.7 GB、約 140〜215 万三角形。分割されていない区画は、
もっと大きいことがある(奥多摩の 533951 は、圧縮 72 MB、解凍後 866 MB)。
メモリは、三角形ごとに 9 個の float64(72 バイト)を保持するぶんと、統計の作業用配列
(その数倍)。奥多摩 533950_00(177 万三角形)で、ピークは実測 約 541 MB、所要 約 13 秒
(`/usr/bin/time -v`、2026-11-02)。
"""
import json
import math
import os
import re
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from remote_zip import open_zip  # noqa: E402

CHUNK = 16 * 1024 * 1024
# 閉じタグが来ないまま溜めてよい上限。壊れたデータで、メモリを使い切らないため。
MAX_PENDING = 256 * 1024 * 1024
# 属性つき(srsDimension など)の posList も拾う。
POSLIST = re.compile(rb"<gml:posList[^>]*>([^<]*)</gml:posList>")
CLOSE_TAG = b"</gml:posList>"
QUANTILES = [0.01, 0.05, 0.25, 0.5, 0.75, 0.95, 0.99]
M_PER_DEG_LAT = 111132.0
M_PER_DEG_LON_EQ = 111320.0


def read_triangles(zf, name):
    """Return (triangles, skipped): an (N, 3, 3) lat/lon/height array and a count.

    JP: posList は 1 三角形ぶん(4 点 = 12 個の値。最後は始点の繰り返し)。
    値が 12 個でないものは数えて捨てる(件数は呼び出し側が表示する)。
    チャンクの境目で posList が切れないよう、最後の閉じタグまでを処理して、
    残りを次へ持ち越す。
    """
    parts = []
    skipped = 0
    with zf.open(name) as e:
        rest = b""
        while True:
            chunk = e.read(CHUNK)
            if not chunk:
                break
            buf = rest + chunk
            last = buf.rfind(CLOSE_TAG)
            if last < 0:
                rest = buf
                if len(rest) > MAX_PENDING:
                    raise ValueError("閉じタグが見つからないまま %d MB に達した" %
                                     (len(rest) // 1048576))
                continue
            cut = last + len(CLOSE_TAG)
            matches = list(POSLIST.finditer(buf[:cut]))
            arr = np.empty((len(matches), 9))
            n = 0
            for m in matches:
                v = np.array(m.group(1).split(), dtype=float)
                if v.size == 12:
                    arr[n] = v[:9]
                    n += 1
                else:
                    skipped += 1
            parts.append(arr[:n])
            rest = buf[cut:]
    if not parts:
        return np.empty((0, 3, 3)), skipped
    return np.concatenate(parts).reshape(-1, 3, 3), skipped


POINT_CLOSE = b"</gml:pos>"
POINT = re.compile(rb"<gml:pos[^>]*>([^<]*)</gml:pos>")


def read_points(zf, name):
    """Return (points, skipped): an (N, 3) lat/lon/height array of the `gml:pos` points of a mass-point DEM file.

    JP: 標高点(`gml:pos` の点群)の地形ファイルを読む(浜松市の標準の地形はこの形式。約 1 m 間隔)。TIN でない地形。
    値が 3 個でないものは数えて捨てる。チャンクの境目で切れないよう、最後の閉じタグまでを処理して、残りを持ち越す。
    """
    parts, skipped = [], 0
    with zf.open(name) as e:
        rest = b""
        while True:
            chunk = e.read(CHUNK)
            if not chunk:
                break
            buf = rest + chunk
            last = buf.rfind(POINT_CLOSE)
            if last < 0:
                rest = buf
                if len(rest) > MAX_PENDING:
                    raise ValueError("閉じタグが見つからないまま %d MB に達した" % (len(rest) // 1048576))
                continue
            cut = last + len(POINT_CLOSE)
            found = POINT.findall(buf[:cut])
            if found:
                flat = np.array(b" ".join(found).split(), dtype=float)
                if flat.size == 3 * len(found):
                    parts.append(flat.reshape(-1, 3))
                else:                                          # 値が 3 個でない点が混じる(まれ): 1 点ずつ確かめる
                    for f in found:
                        v = f.split()
                        if len(v) == 3:
                            parts.append(np.array(v, dtype=float).reshape(1, 3))
                        else:
                            skipped += 1
            rest = buf[cut:]
    if not parts:
        return np.empty((0, 3)), skipped
    return np.concatenate(parts), skipped


def read_dem(zf, name):
    """Read a dem GML once, whichever form it has; return (kind, array, skipped).

    JP: 地形ファイルを、形式を見分けて、**1 回だけ**読む(kind = "triangles"(TIN。(N, 3, 3))/ "points"(標高点。(N, 3)))。
    先頭の 2 MB を見て、`gml:posList` があれば TIN、`gml:pos` があれば標高点。どちらも見えなければ、TIN → 標高点の順に試す(まれ)。
    以前は、TIN で読んで 0 件だったときに、標高点でもう一度読んでいた(ダウンロードが 2 倍)。
    """
    with zf.open(name) as e:
        head = e.read(2 * 1048576)
    if b"<gml:posList" in head:
        tris, skipped = read_triangles(zf, name)
        return "triangles", tris, skipped
    if re.search(rb"<gml:pos[ >]", head):
        pts, skipped = read_points(zf, name)
        return "points", pts, skipped
    tris, skipped = read_triangles(zf, name)
    if len(tris):
        return "triangles", tris, skipped
    pts, sk2 = read_points(zf, name)
    return "points", pts, skipped + sk2


def weighted_quantiles(vals, weights, qs):
    """Weighted quantiles.

    JP: 重みつき分位。
    """
    i = np.argsort(vals)
    v = vals[i]
    c = np.cumsum(weights[i])
    c /= c[-1]
    return [float(v[min(np.searchsorted(c, q), len(v) - 1)]) for q in qs]


def stats(T):
    """Compute the statistics dict for (N, 3, 3) lat/lon/height triangles.

    JP: 緯度経度を、区画の中央の緯度で m に直して計算する(区画が小さいので十分)。
    """
    lat0 = T[:, :, 0].mean()
    mx = M_PER_DEG_LON_EQ * math.cos(math.radians(lat0))
    x = (T[:, :, 1] - T[:, :, 1].min()) * mx
    y = (T[:, :, 0] - T[:, :, 0].min()) * M_PER_DEG_LAT
    h = T[:, :, 2]
    a = np.stack([x[:, 1] - x[:, 0], y[:, 1] - y[:, 0], h[:, 1] - h[:, 0]], 1)
    b = np.stack([x[:, 2] - x[:, 0], y[:, 2] - y[:, 0], h[:, 2] - h[:, 0]], 1)
    n = np.cross(a, b)
    nz = np.abs(n[:, 2])
    nn = np.linalg.norm(n, axis=1)
    ok = nn > 0
    slope = np.degrees(np.arccos(np.clip(nz[ok] / nn[ok], 0, 1)))
    area = 0.5 * nz  # 水平に投影した面積
    return {
        "triangles": int(len(T)),
        "extent_m": [float(x.max()), float(y.max())],
        "projected_area_km2": float(area.sum() / 1e6),
        "h_min": float(h.min()),
        "h_max": float(h.max()),
        "h_quantiles": dict(zip(map(str, QUANTILES),
                                weighted_quantiles(h.mean(1), area, QUANTILES))),
        "slope_deg_quantiles": dict(zip(map(str, QUANTILES),
                                        weighted_quantiles(slope, area[ok], QUANTILES))),
        "edge_len_median_m": float(np.median(np.linalg.norm(a[:, :2], axis=1))),
    }


def main():
    url, name = sys.argv[1], sys.argv[2]
    tris, skipped = read_triangles(open_zip(url), name)
    if len(tris) == 0:
        sys.exit(f"三角形が 1 つも読めなかった (値が 12 個でない posList: {skipped})")
    out = {"file": name, "skipped_poslists": skipped}
    out.update(stats(tris))
    print(json.dumps(out, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
