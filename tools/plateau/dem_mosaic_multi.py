"""Rasterize the relief (dem) files of several PLATEAU ZIPs into one regional height grid, with a per-file cache.

JP: 複数の市(PLATEAU の配布 ZIP)の地形ファイル(udx/dem/*.gml)を、1 つの地域の格子にまとめる(`dem_mosaic.py` の複数 ZIP・キャッシュ・並列版。
2026-11-11。豊橋市 + 湖西市 + 豊川市の連結用)。切り出し計画(`cut_planner.py` の JSON)の帯にかかるファイルだけを選ぶ。

  キャッシュ: ファイルごとに、10 m の格子へ足し込んだ結果(面積の重み・面積 × 高さ。小さな npz)を保存する。**生の GML は保存しない**。
    固定の格子(緯度 34.0°・経度 137.0° を原点とする絶対の格子。換算は緯度 34.75° の値で固定)で足し込むので、別の切り出し・別の地域格子でも再利用できる。
    ダウンロードは、ファイルごとに 1 回だけ(キャッシュがあれば、読まない。ZIP の中のファイルの CRC・大きさが同じときだけ有効)。中断しても、続きから再開できる。
    置き場所: `<データ置き場>/cache/dem/<市の名前>/<メンバー名>.npz`(git の外。データ置き場は `paths.py`。環境変数 `FLIGHT_DATA`)。全国の格子のキャッシュは、名前に `.g<基準緯度>` を足す。
  負荷: 接続は、並列数(既定 3)だけ。各プロセスは、ファイルの間に待ち時間(既定 0.5 秒)を入れる。
  出力: `dem_mosaic.py` と同じ形式(`height.npy` `mask.npy` `water.npy` `meta.json` `preview.png`)。meta の `sources` に、市ごとのファイル数・出所。
    原点は、固定の格子の升に合わせる(原点 = 選んだファイルの範囲の南西の角を、升の単位に切り下げたもの)。
  メッシュコード: 豊橋市・豊川市 = `523712_dem_6697_op.gml`(2 次メッシュ 6 桁、または `_00` `_05` `_50` `_55` の 4 分割)、
    湖西市 = `523704231_dem_6697_op.gml`(3 次メッシュ 8 桁 + 4 分割 1 桁。1 = 南西、2 = 南東、3 = 北西、4 = 北東)、
    浜松市 = `51377588_dem_6697_op.gml`(3 次メッシュ 8 桁。分割なし。2026-11-14 に対応)と、`513775894_dem_6697_lod3_op.gml`(9 桁・LOD3。解凍後 3.6 TB で使わない)。
  地形の種類(`--dem-kind`): `std`(既定。ファイル名に `lod3` を含まないもの)、`lod3`(含むもの)、`any`(両方。重なる所は二重に足されるので、通常は使わない)。
    市ごとに変えるなら、`--kind <市の名前>=<種類>`(何度でも)。
  格子の原点・縮尺(2026-11-14 に汎用化): 西・南の都市でも動くよう、既定は、全国をおおう固定の格子(緯度 20.0°・経度 120.0° を原点)。
    換算(m / 度)は、計画の中心の緯度を 0.25° 単位に丸めた緯度(基準緯度)の値で固定する(縮尺 1:1 の決定。丸めの誤差は 0.1 % 未満)。
    **これまでの豊橋(基準緯度 34.75°・原点 34.0°/137.0°)のキャッシュは、そのまま使える**(選んだファイルがすべて原点の北東にあり、基準緯度が 34.75° のときだけ、旧い原点を使う)。
    キャッシュには、原点・換算も記録する(合わないキャッシュは使わない)。

使い方:
    python3 -I tools/plateau/dem_mosaic_multi.py <計画 JSON> <出力フォルダ> <市の名前>=<ZIP の URL> [<市の名前>=<ZIP の URL> ...] [--cell 10] [--procs 3] [--sleep 0.5]
        [--cache <キャッシュのフォルダ>] [--pad-m 700] [--dem-kind std|lod3|any] [--kind <市の名前>=<種類>] [--dry-run] [--force]
  --dry-run: 取得せず、選んだファイル数・サイズ・キャッシュ済みの数だけを出す。
**出力先とキャッシュは、git の作業ツリーの外**。
"""
import datetime
import json
import math
import os
import re
import sys
import time
import zlib

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from dem_mosaic import mesh_bounds as mesh_bounds_2nd  # noqa: E402
from dem_stats import read_dem  # noqa: E402
from dem_to_grid import (LICENSE_NOTE, _fill_holes, _tool_version, check_outside_git, meters_per_degree,  # noqa: E402
                         write_output)
import paths  # noqa: E402
from paths import cache_dir as _cache_dir  # noqa: E402
from remote_zip import open_zip  # noqa: E402

# 旧い格子(豊橋の、2026-11-11 のキャッシュ)。選んだファイルがすべて原点の北東にあり、基準緯度が 34.75° のときだけ使う
LEGACY_LAT0, LEGACY_LON0, LEGACY_REF_LAT = 34.0, 137.0, 34.75
# 全国の格子の原点(度)。日本のどこでも、原点の北東になる
GLOBAL_LAT0, GLOBAL_LON0 = 20.0, 120.0
REF_LAT_STEP = 0.25
READER_VERSION = 2                   # 地形ファイルの読み方の版。2 = 標高点(gml:pos)の地形も読む(浜松市。2026-11-15)。1 = 三角形だけ(標高点のファイルは、空のキャッシュになっていた)
R = 3000.0
HALF_W = math.pi * R / 3 / 2
DEFAULT_CACHE = _cache_dir("dem")
NAME_3RD = re.compile(r"(?:^|/)(\d{8})(\d)_dem_\d+(?:_lod\d)?(?:_op)?\.gml$")      # 9 桁(3 次メッシュ + 4 分割)。LOD3 の名前(`_lod3_op`)も、範囲は同じ
NAME_3RD_FULL = re.compile(r"(?:^|/)(\d{8})_dem_\d+(?:_lod\d)?(?:_op)?\.gml$")       # 8 桁(3 次メッシュ。分割なし)


class Lattice:
    """The fixed lattice of the cache: origin (deg) and the conversion (m per degree) at a reference latitude.

    JP: キャッシュの固定の格子。原点(度)と、基準緯度での換算(m / 度)。キャッシュに記録し、合わないものは使わない。
    """

    def __init__(self, lat0, lon0, ref_lat):
        self.lat0, self.lon0, self.ref_lat = lat0, lon0, ref_lat
        self.m_lat, self.m_lon = meters_per_degree(ref_lat)

    @property
    def tag(self):
        """Cache file suffix ('' for the legacy lattice) (JP: キャッシュのファイル名の接尾辞。旧い格子は空)."""
        return "" if (self.lat0, self.lon0, self.ref_lat) == (LEGACY_LAT0, LEGACY_LON0, LEGACY_REF_LAT) else ".g%.2f" % self.ref_lat

    def key(self):
        """Return the identity tuple (JP: 同じ格子かの比較用)."""
        return (round(self.lat0, 6), round(self.lon0, 6), round(self.ref_lat, 6))


def ref_latitude(plan):
    """Return the reference latitude: the plan's centre latitude rounded to 0.25 degrees (JP: 基準緯度)."""
    segs = plan.get("segments") or [{"center": plan["center"]}]
    lat = sum(g["center"]["lat"] for g in segs) / len(segs)
    return round(lat / REF_LAT_STEP) * REF_LAT_STEP


def choose_lattice(plan, bounds):
    """Choose the lattice for the chosen files (JP: 選んだファイルの範囲 bounds = [(lat_min, lon_min, lat_max, lon_max), ...] に合う格子)."""
    ref = ref_latitude(plan)
    if abs(ref - LEGACY_REF_LAT) < 1e-9 and bounds and min(b[0] for b in bounds) >= LEGACY_LAT0 and min(b[1] for b in bounds) >= LEGACY_LON0:
        return Lattice(LEGACY_LAT0, LEGACY_LON0, LEGACY_REF_LAT)
    return Lattice(GLOBAL_LAT0, GLOBAL_LON0, ref)


def file_bounds(name):
    """Return (lat_min, lon_min, lat_max, lon_max) of a dem file from its name, or None."""
    b = mesh_bounds_2nd(name)
    if b is not None:
        return b
    m8 = NAME_3RD_FULL.search(name)
    if m8:                                              # 8 桁(3 次メッシュ。分割なし)
        code = m8.group(1)
        lat = int(code[0:2]) / 1.5 + int(code[4]) * 5 / 60 + int(code[6]) * 30 / 3600
        lon = 100.0 + int(code[2:4]) + int(code[5]) * 7.5 / 60 + int(code[7]) * 45 / 3600
        return lat, lon, lat + 30 / 3600, lon + 45 / 3600
    m = NAME_3RD.search(name)
    if not m:
        return None
    code, q = m.group(1), int(m.group(2))
    if q not in (1, 2, 3, 4):
        return None
    lat = int(code[0:2]) / 1.5 + int(code[4]) * 5 / 60 + int(code[6]) * 30 / 3600
    lon = 100.0 + int(code[2:4]) + int(code[5]) * 7.5 / 60 + int(code[7]) * 45 / 3600
    dlat, dlon = 30 / 3600 / 2, 45 / 3600 / 2
    if q in (3, 4):
        lat += dlat
    if q in (2, 4):
        lon += dlon
    return lat, lon, lat + dlat, lon + dlon


def in_strip(plan, lat, lon, pad):
    """Whether a point is inside the strip of the plan (or any of its segments), widened by pad metres (JP: 計画の帯(区間つきなら、どれかの区間)の中か)."""
    segs = plan.get("segments") or [{"center": plan["center"], "bearing_deg": plan["bearing_deg"], "length_m": plan.get("length_m", 30000.0)}]
    for g in segs:
        lat0, lon0, b = g["center"]["lat"], g["center"]["lon"], math.radians(g["bearing_deg"])
        mlat, mlon = 111000.0, 111320.0 * math.cos(math.radians(lat0))
        dx, dy = (lon - lon0) * mlon, (lat - lat0) * mlat
        a = dx * math.sin(b) + dy * math.cos(b)
        xr = dx * math.cos(b) - dy * math.sin(b)
        if abs(a) <= g.get("length_m", 30000.0) / 2 + pad and abs(xr) <= HALF_W + pad:
            return True
    return False


def cache_path(cache_dir, city, member, lat=None):
    """Return the cache file path of a member (JP: メンバーのキャッシュのパス。lat = 格子 Lattice。旧い格子は接尾辞なし)."""
    tag = lat.tag if lat is not None else ""
    return os.path.join(cache_dir, city, os.path.basename(member) + tag + ".npz")


def cache_valid(path, info, lat):
    """Whether the cache file matches the member's CRC, size, cell and lattice (JP: キャッシュが、メンバーの CRC・大きさ・格子と合うか。
    原点・換算の記録が無い古いキャッシュは、旧い格子のものとみなす)."""
    if not os.path.exists(path):
        return False
    try:
        with np.load(path) as z:
            key = (round(float(z["lat0"]), 6), round(float(z["lon0"]), 6), round(float(z["ref_lat"]), 6)) if "lat0" in z.files else (
                LEGACY_LAT0, LEGACY_LON0, LEGACY_REF_LAT)
            if "reader" not in z.files and "triangles" in z.files and int(z["triangles"]) == 0:        # 読み方の版 1 で、三角形が 0 のキャッシュ(標高点のファイルが空になったもの)は、読み直す
                return False
            return int(z["crc"]) == info["crc"] and int(z["size"]) == info["size"] and float(z["cell"]) == info["cell"] and key == lat.key()
    except (OSError, ValueError, KeyError):
        return False


def rasterize_points(pts, lat, cell):
    """Bin mass points (lat, lon, height) onto the lattice; return (w, h, r0, c0, n) like the triangle path.

    JP: 標高点を格子の升に集める。升に点があれば、重み = 升の面積(三角形の面積の重みと同じ単位。升を覆う三角形の面積の合計に相当)、高さ = 点の平均。
    戻り値は、三角形の経路と同じ形(w、h = 重み × 高さ、r0、c0、点の数)。点が無ければ、空。
    """
    if len(pts) == 0:
        return np.zeros((0, 0)), np.zeros((0, 0)), 0, 0, 0
    x = (pts[:, 1] - lat.lon0) * lat.m_lon
    y = (pts[:, 0] - lat.lat0) * lat.m_lat
    hh = pts[:, 2]
    ok = np.isfinite(x) & np.isfinite(y) & np.isfinite(hh) & (x >= 0) & (y >= 0)
    if not ok.any():
        return np.zeros((0, 0)), np.zeros((0, 0)), 0, 0, 0
    ix = (x[ok] / cell).astype(np.int64)
    iy = (y[ok] / cell).astype(np.int64)
    r0, c0 = int(iy.min()), int(ix.min())
    rows, cols = int(iy.max()) - r0 + 1, int(ix.max()) - c0 + 1
    idx = (iy - r0) * cols + (ix - c0)
    count = np.bincount(idx, minlength=rows * cols).astype(np.float64)
    hsum = np.bincount(idx, weights=hh[ok], minlength=rows * cols)
    occupied = count > 0
    mean = np.zeros_like(count)
    mean[occupied] = hsum[occupied] / count[occupied]
    w = np.where(occupied, cell * cell, 0.0).reshape(rows, cols)
    return w, (w * mean.reshape(rows, cols)), r0, c0, int(ok.sum())


_ZIPS = {}


def _worker(job):
    """Download one member, rasterize it onto the fixed lattice and save the cache (JP: 1 ファイルを取得・足し込み・保存)."""
    city, url, member, info, cache_dir, sleep_s, lat = job
    path = cache_path(cache_dir, city, member, lat)
    if cache_valid(path, info, lat):
        return city, member, 0, 0.0, True
    zf = _ZIPS.get(url)
    if zf is None:
        zf = _ZIPS[url] = open_zip(url)
    t0 = time.time()
    kind, tris, skipped = read_dem(zf, member)                              # TIN か標高点(gml:pos)かを見分けて、1 回だけ読む
    cell = info["cell"]
    if kind == "points":
        w, h, r0, c0, n = rasterize_points(tris, lat, cell)
    elif len(tris) == 0:
        w, h, r0, c0, n = np.zeros((0, 0)), np.zeros((0, 0)), 0, 0, 0
    else:
        x = (tris[:, :, 1] - lat.lon0) * lat.m_lon
        y = (tris[:, :, 0] - lat.lat0) * lat.m_lat
        hh = tris[:, :, 2]
        area = 0.5 * np.abs((x[:, 1] - x[:, 0]) * (y[:, 2] - y[:, 0]) - (x[:, 2] - x[:, 0]) * (y[:, 1] - y[:, 0]))
        cx, cy, ch = x.mean(1), y.mean(1), hh.mean(1)
        ok = np.isfinite(cx) & np.isfinite(cy) & np.isfinite(ch) & (cx >= 0) & (cy >= 0)
        ix = (cx[ok] / cell).astype(np.int64)
        iy = (cy[ok] / cell).astype(np.int64)
        r0, c0 = int(iy.min()), int(ix.min())
        rows, cols = int(iy.max()) - r0 + 1, int(ix.max()) - c0 + 1
        idx = (iy - r0) * cols + (ix - c0)
        w = np.bincount(idx, weights=area[ok], minlength=rows * cols).reshape(rows, cols)
        h = np.bincount(idx, weights=area[ok] * ch[ok], minlength=rows * cols).reshape(rows, cols)
        n = int(len(tris))
        del x, y, hh, area, cx, cy, ch, ok, ix, iy, idx
    del tris
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = path + ".tmp.npz"
    np.savez_compressed(tmp, w=w, h=h, r0=r0, c0=c0, crc=info["crc"], size=info["size"], cell=cell, triangles=n, skipped=skipped, reader=READER_VERSION,
                        lat0=lat.lat0, lon0=lat.lon0, ref_lat=lat.ref_lat,
                        url=url, member=member, fetched=datetime.datetime.now().astimezone().isoformat(timespec="seconds"))
    os.replace(tmp, path)
    time.sleep(sleep_s)
    return city, member, n, time.time() - t0, False


def self_test():
    """Check file names, the lattice choice and the cache validity on small data (JP: ファイル名・格子の選び方・キャッシュの有効判定を自己検査する)."""
    import tempfile
    # 8 桁(浜松 = 51377588。3 次メッシュ。30 秒 × 45 秒)
    b = file_bounds("udx/dem/51377588_dem_6697_op.gml")
    assert b is not None and abs((b[2] - b[0]) - 30 / 3600) < 1e-12 and abs((b[3] - b[1]) - 45 / 3600) < 1e-12, b
    assert abs(b[0] - (51 / 1.5 + 7 * 5 / 60 + 8 * 30 / 3600)) < 1e-9 and abs(b[1] - (100 + 37 + 5 * 7.5 / 60 + 8 * 45 / 3600)) < 1e-9, b
    assert 34.4 < b[0] < 34.9 and 137.5 < b[1] < 137.8, b                      # 浜松市の付近
    assert file_bounds("udx/dem/523712_dem_6697_op.gml") is not None            # 6 桁(従来)
    assert file_bounds("udx/dem/533966_dem_6697.gml") is not None               # `_op` の付かない名前(厚木市・宮代町など)
    assert file_bounds("udx/dem/523903_dem_6697_00.gml") is not None            # `_op` の付かない 4 分割
    assert file_bounds("udx/dem/53390278_dem_6697_lod2_op.gml") is not None     # 細かい地形(LOD2 の名前。厚木市)
    assert file_bounds("udx/dem/523704231_dem_6697_op.gml") is not None         # 9 桁(従来)
    assert file_bounds("udx/dem/523704231_dem_6697_lod3_op.gml") == file_bounds("udx/dem/523704231_dem_6697_op.gml")   # LOD3 の名前も、範囲は同じ(std か lod3 かは --dem-kind が名前で分ける)
    # 格子: 基準緯度の丸め
    plan_tyh = {"center": {"lat": 34.7628, "lon": 137.3877}}
    assert abs(ref_latitude(plan_tyh) - 34.75) < 1e-9
    plan_ksr = {"center": {"lat": 34.60, "lon": 133.77}}
    assert abs(ref_latitude(plan_ksr) - 34.5) < 1e-9
    # 旧い格子は、豊橋(すべて原点の北東・基準緯度 34.75°)だけ
    assert choose_lattice(plan_tyh, [(34.7, 137.3, 34.8, 137.4)]).tag == ""
    assert choose_lattice(plan_tyh, [(33.9, 137.3, 34.0, 137.4)]).tag != ""     # 原点の南にはみ出す → 全国の格子
    assert choose_lattice(plan_ksr, [(34.5, 133.7, 34.6, 133.8)]).tag == ".g34.50"
    g = choose_lattice(plan_ksr, [(34.5, 133.7, 34.6, 133.8)])
    assert g.lat0 == GLOBAL_LAT0 and g.lon0 == GLOBAL_LON0
    # 西・南でも、升の座標が正になる(倉敷 東経 133.7°)
    assert (133.7 - g.lon0) * g.m_lon > 0 and (34.5 - g.lat0) * g.m_lat > 0
    # キャッシュの有効判定: 記録の無い古いキャッシュは、旧い格子として扱う
    d = tempfile.mkdtemp()
    old = os.path.join(d, "a.npz")
    np.savez_compressed(old, crc=1, size=2, cell=10.0)
    info = {"crc": 1, "size": 2, "cell": 10.0}
    legacy, glob = Lattice(LEGACY_LAT0, LEGACY_LON0, LEGACY_REF_LAT), Lattice(GLOBAL_LAT0, GLOBAL_LON0, 34.75)
    assert cache_valid(old, info, legacy) and not cache_valid(old, info, glob)
    new = os.path.join(d, "b.npz")
    np.savez_compressed(new, crc=1, size=2, cell=10.0, lat0=GLOBAL_LAT0, lon0=GLOBAL_LON0, ref_lat=34.75)
    assert cache_valid(new, info, glob) and not cache_valid(new, info, legacy)
    assert not cache_valid(new, {"crc": 9, "size": 2, "cell": 10.0}, glob)
    empty_v1 = os.path.join(d, "c.npz")                  # 読み方の版 1 で、三角形が 0(標高点のファイルが空になったもの)→ 読み直す
    np.savez_compressed(empty_v1, crc=1, size=2, cell=10.0, triangles=0)
    assert not cache_valid(empty_v1, info, legacy)
    ok_v1 = os.path.join(d, "e.npz")                     # 読み方の版 1 で、三角形が 1 以上のキャッシュ(豊橋・湖西の既存)は、そのまま使える
    np.savez_compressed(ok_v1, crc=1, size=2, cell=10.0, triangles=5)
    assert cache_valid(ok_v1, info, legacy)
    empty_v2 = os.path.join(d, "f.npz")                  # 読み方の版 2 で、本当に空のファイルは、そのまま(読み直さない)
    np.savez_compressed(empty_v2, crc=1, size=2, cell=10.0, triangles=0, reader=READER_VERSION)
    assert cache_valid(empty_v2, info, legacy)
    # 標高点の升への集計: 升 1 つに 3 点(10, 20, 30 m)→ 重み = 升の面積、高さ = 平均 20 m。別の升に 1 点
    lt = Lattice(GLOBAL_LAT0, GLOBAL_LON0, 35.0)
    base_lat, base_lon = GLOBAL_LAT0 + 1000.0 / lt.m_lat, GLOBAL_LON0 + 1000.0 / lt.m_lon
    pts = np.array([[base_lat + 1 / lt.m_lat, base_lon + 1 / lt.m_lon, 10.0], [base_lat + 2 / lt.m_lat, base_lon + 3 / lt.m_lon, 20.0],
                    [base_lat + 3 / lt.m_lat, base_lon + 5 / lt.m_lon, 30.0], [base_lat + 15 / lt.m_lat, base_lon + 15 / lt.m_lon, 7.0]])
    w, hw, r0, c0, n = rasterize_points(pts, lt, 10.0)
    assert n == 4 and r0 == 100 and c0 == 100 and w.shape == (2, 2), (n, r0, c0, w.shape)
    assert w[0, 0] == 100.0 and abs(hw[0, 0] / w[0, 0] - 20.0) < 1e-9 and w[1, 1] == 100.0 and abs(hw[1, 1] / w[1, 1] - 7.0) < 1e-9 and w[0, 1] == 0.0
    assert rasterize_points(np.empty((0, 3)), lt, 10.0)[4] == 0
    assert cache_path("/c", "x", "udx/dem/a.gml", legacy) == os.path.join("/c", "x", "a.gml.npz") and cache_path("/c", "x", "udx/dem/a.gml", glob) == os.path.join("/c", "x", "a.gml.g34.75.npz")
    print("自己検査 OK")


def main():
    """Command line entry point."""
    argv = sys.argv[1:]
    if argv == ["--self-test"]:
        return self_test()
    opts = {"--cell": "10", "--procs": "3", "--sleep": "0.5", "--cache": DEFAULT_CACHE, "--pad-m": "700", "--dem-kind": "std"}
    flags = {"--dry-run": False, "--force": False}
    kinds = {}
    pos = []
    i = 0
    while i < len(argv):
        if argv[i] == "--kind":
            k, _, v = argv[i + 1].partition("=")
            kinds[k] = v
            i += 2
        elif argv[i] in opts:
            opts[argv[i]] = argv[i + 1]
            i += 2
        elif argv[i] in flags:
            flags[argv[i]] = True
            i += 1
        else:
            pos.append(argv[i])
            i += 1
    if len(pos) < 3:
        sys.exit(__doc__)
    plan = json.load(open(os.path.expanduser(pos[0]), encoding="utf-8"))
    out_dir = os.path.expanduser(pos[1]).rstrip("/")
    sources = {}
    for a in pos[2:]:
        name, _, url = a.partition("=")
        if not url:
            sys.exit("<市の名前>=<URL> の形で指定する: %s" % a)
        sources[name] = url
    cell, procs, sleep_s, cache_dir, pad = float(opts["--cell"]), int(opts["--procs"]), float(opts["--sleep"]), os.path.expanduser(opts["--cache"]), float(opts["--pad-m"])
    check_outside_git(out_dir)
    check_outside_git(cache_dir)
    if os.path.exists(out_dir) and os.listdir(out_dir) and not flags["--force"] and not flags["--dry-run"]:
        sys.exit("出力先が空でない: %s (上書きするなら --force)" % out_dir)
    # --- 選ぶファイル ---
    picked, chosen = [], {}
    ref = ref_latitude(plan)
    m_lat_ref, m_lon_ref = meters_per_degree(ref)
    for city, url in sources.items():
        kind = kinds.get(city, opts["--dem-kind"])
        if kind not in ("std", "lod3", "any"):
            sys.exit("--dem-kind は std / lod3 / any: %s" % kind)
        zf = open_zip(url)
        n_all = 0
        for info in zf.infolist():
            if "/dem/" not in info.filename or not info.filename.endswith(".gml"):
                continue
            is_lod3 = re.search(r"_lod\d", os.path.basename(info.filename)) is not None        # 細かい地形(LOD2・LOD3 の名前)。std には入れない
            if (kind == "std" and is_lod3) or (kind == "lod3" and not is_lod3):
                continue
            n_all += 1
            b = file_bounds(info.filename)
            if b is None:
                continue
            half_diag = 0.5 * math.hypot((b[2] - b[0]) * m_lat_ref, (b[3] - b[1]) * m_lon_ref)
            if in_strip(plan, (b[0] + b[2]) / 2, (b[1] + b[3]) / 2, pad + half_diag):
                meta = {"crc": info.CRC, "size": info.file_size, "csize": info.compress_size, "cell": cell}
                chosen.setdefault(city, []).append((info.filename, b, meta))
                picked.append((city, url, info.filename, meta))
        print("%s: 地形ファイル(種類 %s)%d 個のうち、帯にかかる %d 個" % (city, kind, n_all, len(chosen.get(city, []))), flush=True)
    if not picked:
        sys.exit("帯にかかる地形ファイルが 1 つも無い(地形の種類・計画の位置・ZIP を確認する)")
    lattice = choose_lattice(plan, [b for v in chosen.values() for _, b, _ in v])
    print("格子: 原点 緯度 %.1f°・経度 %.1f°、基準緯度 %.2f°(%.2f m/度・%.2f m/度)%s" % (
        lattice.lat0, lattice.lon0, lattice.ref_lat, lattice.m_lat, lattice.m_lon, "(旧い格子。これまでのキャッシュを使う)" if lattice.tag == "" else ""), flush=True)
    jobs = [(c, u, m, meta, cache_dir, sleep_s, lattice) for c, u, m, meta in picked]
    todo = [j for j in jobs if not cache_valid(cache_path(cache_dir, j[0], j[2], lattice), j[3], lattice)]
    csz = sum(j[3]["csize"] for j in todo) / 1e9
    usz = sum(j[3]["size"] for j in todo) / 1e9
    print("選んだファイル %d 個(キャッシュ済み %d、取得する %d 個。圧縮 %.2f GB・解凍後 %.1f GB)。見積もり: ダウンロード %.0f 秒 + 解析 %.0f 秒(1 プロセス。並列 %d で割る)" % (
        len(jobs), len(jobs) - len(todo), len(todo), csz, usz, csz * 1e3 / 14.0, usz * 1e3 / 63.0, procs), flush=True)
    if flags["--dry-run"]:
        return
    # --- 取得・足し込み(並列) ---
    t0 = time.time()
    done = 0
    ctx = paths.mp_context()
    with ctx.Pool(procs) as pool:
        for city, member, n, sec, cached in pool.imap_unordered(_worker, todo, chunksize=1):
            done += 1
            el = time.time() - t0
            eta = el / done * (len(todo) - done)
            print("  [%d/%d] %s %s: 三角形 %.1f M、%.0f 秒(経過 %.0f 秒、残り 約 %.0f 秒)" % (done, len(todo), city, os.path.basename(member), n / 1e6, sec, el, eta), flush=True)
    # --- 地域格子へまとめる ---
    lat_min = min(b[0] for v in chosen.values() for _, b, _ in v)
    lon_min = min(b[1] for v in chosen.values() for _, b, _ in v)
    lat_max = max(b[2] for v in chosen.values() for _, b, _ in v)
    lon_max = max(b[3] for v in chosen.values() for _, b, _ in v)
    r_lo = int(math.floor((lat_min - lattice.lat0) * lattice.m_lat / cell))
    c_lo = int(math.floor((lon_min - lattice.lon0) * lattice.m_lon / cell))
    r_hi = int(math.ceil((lat_max - lattice.lat0) * lattice.m_lat / cell))
    c_hi = int(math.ceil((lon_max - lattice.lon0) * lattice.m_lon / cell))
    rows, cols = r_hi - r_lo, c_hi - c_lo
    print("地域格子: 北緯 %.4f〜%.4f、東経 %.4f〜%.4f → %d x %d 升(%.0f m)" % (lat_min, lat_max, lon_min, lon_max, rows, cols, cell), flush=True)
    wsum = np.zeros((rows, cols))
    hsum = np.zeros((rows, cols))
    per_city, tri_total, skipped_total = {}, 0, 0
    for city, items in chosen.items():
        for member, b, meta in items:
            with np.load(cache_path(cache_dir, city, member, lattice)) as z:
                w, h, r0, c0 = z["w"], z["h"], int(z["r0"]), int(z["c0"])
                tri_total += int(z["triangles"])
                skipped_total += int(z["skipped"])
            if w.size == 0:
                continue
            rr0, cc0 = r0 - r_lo, c0 - c_lo
            ra, rb = max(rr0, 0), min(rr0 + w.shape[0], rows)
            ca, cb = max(cc0, 0), min(cc0 + w.shape[1], cols)
            if ra >= rb or ca >= cb:
                continue
            wsum[ra:rb, ca:cb] += w[ra - rr0:rb - rr0, ca - cc0:cb - cc0]
            hsum[ra:rb, ca:cb] += h[ra - rr0:rb - rr0, ca - cc0:cb - cc0]
        per_city[city] = {"files": len(items), "csize_bytes": sum(m["csize"] for _, _, m in items), "url": sources[city]}
    if not (wsum > 0).any():
        sys.exit("面積が正の三角形が 1 つも無い")
    mask = wsum > 0
    height = np.zeros((rows, cols))
    np.divide(hsum, wsum, out=height, where=mask)
    height, water, _, _ = _fill_holes(height, mask, cell, float("inf"))
    origin_lat = lattice.lat0 + r_lo * cell / lattice.m_lat
    origin_lon = lattice.lon0 + c_lo * cell / lattice.m_lon
    meta = {
        "origin_lat_deg": origin_lat, "origin_lon_deg": origin_lon, "center_lat_deg": origin_lat + rows * cell / lattice.m_lat / 2,
        "cell_m": cell, "rows": rows, "cols": cols, "m_per_deg_lat": lattice.m_lat, "m_per_deg_lon": lattice.m_lon,
        "lattice": {"lat0": lattice.lat0, "lon0": lattice.lon0, "ref_lat": lattice.ref_lat},
        "extent_m": [cols * cell, rows * cell], "triangles": tri_total, "sources": per_city,
        "mask_true_fraction": float(mask.mean()), "h_min": float(height.min()), "h_max": float(height.max()),
        "axes": "行 0 = 最も南、列 0 = 最も西。x = 東、y = 北。標高は m(元データの標高値のまま)。換算は固定(基準緯度 %.2f° の値)" % lattice.ref_lat,
        "cell_semantics": "升 (r, c) = x in [c*cell, (c+1)*cell)、y in [r*cell, (r+1)*cell)。原点 = 固定の格子(緯度 %.1f°・経度 %.1f°、cell の整数倍)の升の角。" % (lattice.lat0, lattice.lon0) +
                          "値は、重心がその升に入った三角形の、水平に投影した面積による重みつき平均(ファイル・市をまたいで足し込む)",
        "fill": "mask=False の升: 最も近い実測の升の値で埋めた(複製)。湖の判定はしない(water.npy は全部 False)。",
        "plan": os.path.abspath(os.path.expanduser(pos[0])), "skipped_poslists": skipped_total,
        "retrieved": datetime.datetime.now().astimezone().isoformat(timespec="seconds"),
        "tool": "tools/plateau/dem_mosaic_multi.py (git %s)" % _tool_version(), "license_note": LICENSE_NOTE,
    }
    write_output(out_dir, height.astype(np.float32), mask, water, meta, cell, flags["--force"])
    print(json.dumps({k: meta[k] for k in ("rows", "cols", "cell_m", "triangles", "mask_true_fraction", "h_min", "h_max")}, ensure_ascii=False, indent=1))
    print("保存:", os.path.abspath(out_dir))


if __name__ == "__main__":
    main()
