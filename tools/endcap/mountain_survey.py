"""Survey candidate mountains for the colony end caps (north / south).

JP: コロニーの両端(北・南のエンド)に貼る山の候補を、地理院の標高タイルで計測する(段階 1。貼り付けはしない)。
写像(`SPECS/` の「エンドの山」で決めた方針): 高さは 1:1、水平だけ縮める。
  - 山頂 S の標高 z_S。底の標高 z_b = max(z_S − 2500, 麓の標高)。コロニーの高度 a = z − z_b(0〜H、H = min(2500, z_S − z_b))。
  - 軸からの距離 r = 3000 − a。エンドからのセットバック x = k·ρ(ρ = 山頂からの水平距離)。
  - k は、麓の等高線(z_b)の平均半径 ρ_f が x = 2500 m(既定 `--setback`)になる倍率。
計るもの: 麓の半径 ρ_f(方位 36 本)の平均・最小・最大、実の平均傾斜と、縮めた後の傾斜(平均・p90・最大・急な面の割合)、
周方向の伸び縮み(高度 H の 25/50/75 % で r / (k·ρ))。
標高は DEM10B(z14。約 10 m)。サーバーに負担をかけない(`dem_fetch.DemCache`: キャッシュ・出所の記録・間隔 0.25 秒)。
出力は、リポジトリの外 `~/work/daily-flight-on-space-colony-data/endcap/survey/`。

使い方:
    python3 -I tools/endcap/mountain_survey.py [--only fuji,daisen] [--dry-run] [--layers dem10b] [--cell 30] [--setback 2500] [--sleep 0.25] [--refresh]
    python3 -I tools/endcap/mountain_survey.py --self-test
"""
import json
import math
import os
import sys
import time

import numpy as np
from scipy.ndimage import map_coordinates, uniform_filter1d

HERE = os.path.dirname(os.path.abspath(__file__))
GSI = os.path.join(os.path.dirname(HERE), "gsi")
sys.path.insert(0, GSI)
import dem_fetch  # noqa: E402
import dem_to_region  # noqa: E402
import photo_fetch  # noqa: E402
import provdb  # noqa: E402

OUT_DIR = os.path.expanduser("~/work/daily-flight-on-space-colony-data/endcap/survey")
RADIUS = 3000.0                  # コロニーの半径(m)
H_MAX = 2500.0                   # 山の高さの上限(高度。それより上は構造体)
N_AZ = 36                        # 方位の本数
D_RHO = 50.0                     # 断面の間隔(m)
SMOOTH_M = 200.0                 # 傾斜を測る前の平滑化(m)
M_LAT = 111132.0                 # 1 度あたりの m(緯度方向。計測用の近似)


def m_lon(lat):
    """Metres per degree of longitude at lat (JP: 経度 1 度の m。計測用の近似)."""
    return 111320.0 * math.cos(math.radians(lat))


def fetch_dem(lat, lon, radius_m, layers, cache, log=print, dry_run=False):
    """Fetch the elevation tiles around (lat, lon) and return the mosaics [(layer, z, array, x0, y0)] (dry_run: tile counts per layer).

    JP: 山頂の周りの標高タイルを、層の優先順に取る。dry_run なら、枚数だけ数えて None を返す。
    """
    out = []
    for layer in layers:
        z = dem_fetch.LAYERS[layer][1]
        n = 2.0 ** z
        dlat, dlon = radius_m / M_LAT, radius_m / m_lon(lat)
        x0, y0 = photo_fetch.tile_xy(lat + dlat, lon - dlon, z)
        x1, y1 = photo_fetch.tile_xy(lat - dlat, lon + dlon, z)
        half = 0.5 * math.hypot(*[40075016.0 * math.cos(math.radians(lat)) / n] * 2)
        todo = []
        for ty in range(int(math.floor(y0)), int(math.floor(y1)) + 1):
            for tx in range(int(math.floor(x0)), int(math.floor(x1)) + 1):
                tlat, tlon = dem_fetch.tile_center(z, tx, ty)
                if math.hypot((tlat - lat) * M_LAT, (tlon - lon) * m_lon(lat)) <= radius_m + half:
                    todo.append((tx, ty))
        log("  層 %s(z%d): タイル %d 枚" % (layer, z, len(todo)))
        if dry_run:
            out.append(len(todo))
            continue
        tiles = {}
        for tx, ty in todo:
            arr = cache.get(layer, tx, ty)
            if arr is not None:
                tiles[(tx, ty)] = arr
        if tiles:
            m, mx0, my0 = dem_to_region.mosaic(tiles, z)
            out.append((layer, z, m, mx0, my0))
    return out


def build_grid(lat, lon, radius_m, cell, mosaics):
    """Return the elevation grid (rows = north→south, metres, sea/no data = 0) centred on (lat, lon).

    JP: 山頂の周りの正方形の格子(行 0 = 北)。層の優先順に、無い所だけ次の層で埋める。どの層も無い所(海)は 0 m。
    """
    n = int(math.ceil(radius_m / cell))
    ys = (n - np.arange(2 * n + 1)) * cell                    # 行 0 = 北(+y)
    xs = (np.arange(2 * n + 1) - n) * cell
    lat_g = lat + ys[:, None] / M_LAT * np.ones((1, 2 * n + 1))
    lon_g = lon + xs[None, :] / m_lon(lat) * np.ones((2 * n + 1, 1))
    z = np.full(lat_g.shape, np.nan, np.float32)
    for _layer, zz, m, x0, y0 in mosaics:
        v = dem_to_region.sample_layer(m, x0, y0, zz, lat_g, lon_g)
        fill = np.isnan(z) & ~np.isnan(v)
        z[fill] = v[fill]
    z = np.where(np.isnan(z), 0.0, z).astype(np.float32)
    return z, n


def find_summit(z, n, cell, within_m=2000.0):
    """Return (row, col) of the highest cell within `within_m` of the centre (JP: 中心から within_m 以内の最高点)."""
    r = int(within_m / cell)
    sub = z[n - r:n + r + 1, n - r:n + r + 1]
    i, j = np.unravel_index(int(np.argmax(sub)), sub.shape)
    return n - r + i, n - r + j


def polar_profiles(z, srow, scol, cell, rho_max):
    """Return profiles[az, i] = elevation along the ray of azimuth az (N_AZ rays) at rho = i * D_RHO (bilinear).

    JP: 山頂から方位 N_AZ 本の断面(間隔 D_RHO)を、格子から線形補間で引く。方位 0 = 北、時計回り。
    """
    rho = np.arange(0.0, rho_max + 1e-6, D_RHO)
    az = np.radians(np.arange(N_AZ) * 360.0 / N_AZ)
    rows = srow - (rho[None, :] * np.cos(az[:, None])) / cell
    cols = scol + (rho[None, :] * np.sin(az[:, None])) / cell
    prof = map_coordinates(z, [rows, cols], order=1, mode="nearest").astype(np.float64)
    return rho, prof


def smooth(prof):
    """Smooth along rho by a moving average of SMOOTH_M (JP: 断面を、ρ の向きに平滑化する)."""
    w = max(1, int(round(SMOOTH_M / D_RHO)))
    return uniform_filter1d(prof, size=w, axis=1, mode="nearest")


def first_crossing(rho, prof, level):
    """Per ray, the first rho (outward) where elevation <= level; NaN if never (JP: 麓の半径。外向きに初めて level 以下になる ρ)."""
    below = prof <= level
    out = np.full(prof.shape[0], np.nan)
    for a in range(prof.shape[0]):
        idx = np.argmax(below[a]) if below[a].any() else -1
        if idx > 0:
            # 線形補間で、交点を求める
            z0, z1 = prof[a, idx - 1], prof[a, idx]
            t = (z0 - level) / (z0 - z1) if z0 != z1 else 0.0
            out[a] = rho[idx - 1] + t * (rho[idx] - rho[idx - 1])
        elif idx == 0:
            out[a] = 0.0
    return out


def analyze(rho, prof, summit_m_hint=None, base_m=None, setback=2500.0):
    """Analyse the ray profiles and return the survey dict (JP: 断面から、計測の結果を計算する).

    prof は平滑前の断面。底の標高 z_b は base_m があればそれ、無ければ max(z_S − 2500, 麓の自動推定)。
    """
    zs = float(prof[:, 0].mean())
    ps = smooth(prof)
    minima = ps.min(axis=1)
    auto_foot = float(np.percentile(minima, 90))     # 9 割の方位で麓の等高線が閉じる高さ
    zb_cut = zs - H_MAX
    if base_m is not None:
        zb = float(base_m)
        zb_how = "指定"
    else:
        zb = max(zb_cut, auto_foot)
        zb_how = "高さ 2500 m で切る" if zb == zb_cut else "麓の自動推定(9 割の方位で等高線が閉じる高さ)"
    h = zs - zb
    h_used = min(h, H_MAX)
    rf = first_crossing(rho, ps, zb)
    valid = ~np.isnan(rf)
    res = {"summit_z_m": zs, "base_z_m": zb, "base_how": zb_how, "height_m": h_used, "auto_foot_m": auto_foot,
           "rho_f_valid_rays": int(valid.sum())}
    if valid.sum() < N_AZ * 0.8:
        res["note"] = "麓の等高線が、半径の上限までに閉じない方位が多い。rho_max か base_m を見直す"
    if not valid.any():
        return res
    rf_mean = float(np.nanmean(rf))
    k = setback / rf_mean
    res.update({
        "rho_f_mean_m": rf_mean, "rho_f_min_m": float(np.nanmin(rf)), "rho_f_max_m": float(np.nanmax(rf)),
        "rho_f_cv": float(np.nanstd(rf) / rf_mean),                       # 円からのずれの目安(0 = 完全な円)
        "rho_f_by_azimuth_m": [None if np.isnan(v) else round(float(v), 1) for v in rf],
        "k": k, "shrink": 1.0 / k,
        "real_mean_slope_deg": math.degrees(math.atan(h_used / rf_mean)),
        "squeezed_mean_slope_deg": math.degrees(math.atan(h_used / setback)),
    })
    # 縮めた後の傾斜: 麓の内側(ρ <= ρ_f)の各点の dz / (k dρ)。面積の重みは ρ(平面図の周の長さ)
    dz = np.gradient(ps, D_RHO, axis=1)
    sl = np.degrees(np.arctan(np.abs(dz) / k))
    mask = np.zeros_like(sl, dtype=bool)
    w = np.zeros_like(sl)
    for a in range(N_AZ):
        if np.isnan(rf[a]):
            continue
        mask[a] = (rho <= rf[a]) & (rho > 0) & (ps[a] >= zb) & (ps[a] <= zb + H_MAX)
        w[a] = rho
    sel = sl[mask]
    ww = w[mask]
    order = np.argsort(sel)
    cum = np.cumsum(ww[order]) / ww.sum()
    res.update({
        "squeezed_slope_p50_deg": float(sel[order][np.searchsorted(cum, 0.5)]),
        "squeezed_slope_p90_deg": float(sel[order][np.searchsorted(cum, 0.9)]),
        "squeezed_slope_max_deg": float(sel.max()),
        "area_over_45_deg": float(ww[sel > 45].sum() / ww.sum()),
        "area_over_60_deg": float(ww[sel > 60].sum() / ww.sum()),
    })
    # 周方向の伸び縮み: 高度 a の等高線の平均半径 ρ(a) に対し、r / (k ρ(a))(1 = 周の長さが合う)
    st = {}
    for frac in (0.25, 0.5, 0.75):
        a_alt = h_used * frac
        ra = first_crossing(rho, ps, zb + a_alt)
        if not np.isnan(ra).all():
            st["%d" % round(frac * 100)] = {"altitude_m": a_alt, "rho_m": float(np.nanmean(ra)),
                                            "circumference_ratio": (RADIUS - a_alt) / (k * float(np.nanmean(ra)))}
    res["stretch"] = st
    # 平均の断面(図の重ね描き用)。100 m おき。縮めた後の x = k·ρ
    step = int(100 / D_RHO)
    keep = np.arange(0, len(rho), step)
    res["mean_profile"] = {"rho_m": [float(v) for v in rho[keep]],
                           "z_mean_m": [round(float(v), 1) for v in ps.mean(axis=0)[keep]],
                           "z_min_m": [round(float(v), 1) for v in ps.min(axis=0)[keep]],
                           "z_max_m": [round(float(v), 1) for v in ps.max(axis=0)[keep]]}
    return res


def thumbnail(z, srow, scol, cell, half_m, size=48):
    """Return a size x size block-mean elevation thumbnail (int metres) around the summit (JP: 山頂の周りのサムネイル(平面の等高線の図用))."""
    ys = (np.arange(size) + 0.5) / size * 2 * half_m - half_m
    rows = srow - ys[:, None] / cell * np.ones((1, size))
    cols = scol + ys[None, :] / cell * np.ones((size, 1))
    t = map_coordinates(z, [rows, cols], order=1, mode="nearest")
    return [[int(round(float(v))) for v in row] for row in t]


def survey_mountain(m, layers, cell, setback, cache, log=print):
    """Survey one mountain of the candidate table (JP: 候補の山 1 つを計測して、結果の dict を返す)."""
    rho_max = float(m["rho_max_m"])
    radius = rho_max + 3000.0
    mosaics = fetch_dem(m["lat"], m["lon"], radius, layers, cache, log)
    if not mosaics:
        raise SystemExit("標高タイルが 1 枚も取れなかった: " + m["name"])
    z, n = build_grid(m["lat"], m["lon"], radius, cell, mosaics)
    srow, scol = find_summit(z, n, cell)
    rho, prof = polar_profiles(z, srow, scol, cell, rho_max)
    res = analyze(rho, prof, base_m=m.get("base_m"), setback=setback)
    slat = m["lat"] + (n - srow) * cell / M_LAT
    slon = m["lon"] + (scol - n) * cell / m_lon(m["lat"])
    res.update({"name": m["name"], "display": m["display"], "summit_lat": slat, "summit_lon": slon,
                "summit_hint_z_m": m.get("summit_m"), "rho_max_m": rho_max, "cell_m": cell, "setback_m": setback,
                "layers": list(layers)})
    if "rho_f_mean_m" in res:
        res["thumbnail_half_m"] = 1.3 * res["rho_f_mean_m"]
        res["thumbnail"] = thumbnail(z, srow, scol, cell, res["thumbnail_half_m"])
    res["source"] = ("国土地理院 地理院タイル(標高タイル)を加工して作成。https://maps.gsi.go.jp/development/ichiran.html")
    return res


def self_test():
    """Check the analysis with an artificial cone and a cone with a ridge (JP: 人工の円錐で、計測を理論値と照合する。ネットワークは使わない)."""
    cell = 50.0
    n = 400                                                   # 半径 20 km
    ys, xs = np.mgrid[-n:n + 1, -n:n + 1]
    rr = np.hypot(ys, xs) * cell
    # 円錐: 山頂 3000 m、傾斜 20°(tan = 0.36397)
    t = math.tan(math.radians(20.0))
    z = np.maximum(3000.0 - rr * t, 0.0).astype(np.float32)
    rho, prof = polar_profiles(z, n, n, cell, 15000.0)
    res = analyze(rho, prof, setback=2500.0)
    h = 2500.0
    rf = h / t
    assert abs(res["summit_z_m"] - 3000.0) < 1.0, res["summit_z_m"]
    assert abs(res["base_z_m"] - 500.0) < 1.0, res["base_z_m"]
    assert abs(res["rho_f_mean_m"] - rf) < 100.0, (res["rho_f_mean_m"], rf)    # 平滑化と間隔の分の誤差
    assert res["rho_f_cv"] < 0.01, res["rho_f_cv"]
    assert abs(res["real_mean_slope_deg"] - 20.0) < 1.0, res["real_mean_slope_deg"]
    assert abs(res["squeezed_mean_slope_deg"] - 45.0) < 1e-6
    k = 2500.0 / res["rho_f_mean_m"]
    exp = math.degrees(math.atan(t / k))                       # 縮めた後の傾斜 = atan(tan / k)
    assert abs(res["squeezed_slope_p50_deg"] - exp) < 1.0, (res["squeezed_slope_p50_deg"], exp)
    assert abs(res["squeezed_slope_max_deg"] - exp) < 2.0
    assert res["area_over_60_deg"] == 0.0
    # 高度 50 % の周の比 = (3000 − 1250) / (k · ρ(50%))
    s50 = res["stretch"]["50"]
    assert abs(s50["circumference_ratio"] - (3000.0 - 1250.0) / (k * s50["rho_m"])) < 1e-9
    # 低い山(高さ 900 m): 底は麓の自動推定(平地 0 m)、高さ = 山頂 − 底
    z2 = np.maximum(900.0 - rr * t, 0.0).astype(np.float32)
    rho, prof = polar_profiles(z2, n, n, cell, 15000.0)
    r2 = analyze(rho, prof, setback=2500.0)
    assert abs(r2["base_z_m"]) < 1.0 and abs(r2["height_m"] - 900.0) < 1.0, r2["base_z_m"]
    assert abs(r2["squeezed_mean_slope_deg"] - math.degrees(math.atan(900.0 / 2500.0))) < 1e-6
    # 楕円の山(東西 2 倍): 麓の半径の cv が大きい
    z3 = np.maximum(3000.0 - np.hypot(ys, xs / 2.0) * cell * t, 0.0).astype(np.float32)
    rho, prof = polar_profiles(z3, n, n, cell, 19000.0)
    r3 = analyze(rho, prof, setback=2500.0)
    assert r3["rho_f_cv"] > 0.2, r3["rho_f_cv"]
    # 緯度経度 → 格子の向き(行 0 = 北、列は東へ増える)と山頂の補正
    zz = np.zeros((101, 101), np.float32)
    zz[30, 70] = 100.0                                         # 北へ 20 升・東へ 20 升
    assert find_summit(zz, 50, 10.0, within_m=500.0) == (30, 70)
    print("self-test: OK")


def main():
    """Command-line entry (JP: コマンドライン)."""
    args = sys.argv[1:]
    if "--self-test" in args:
        self_test()
        return
    opts = {"--only": "", "--layers": "dem10b", "--cell": "30", "--setback": "2500", "--sleep": "0.25"}
    flags = {"--dry-run": False, "--refresh": False}
    i = 0
    while i < len(args):
        a = args[i]
        if a in flags:
            flags[a] = True
        elif a in opts and i + 1 < len(args):
            opts[a] = args[i + 1]
            i += 1
        else:
            sys.exit("不明な引数: %s\n%s" % (a, __doc__))
        i += 1
    layers = [s for s in opts["--layers"].split(",") if s]
    for name in layers:
        if name not in dem_fetch.LAYERS:
            sys.exit("不明な層: " + name)
    with open(os.path.join(HERE, "candidates.json"), encoding="utf-8") as f:
        mountains = json.load(f)["mountains"]
    only = [s for s in opts["--only"].split(",") if s]
    if only:
        mountains = [m for m in mountains if m["name"] in only]
    if not mountains:
        sys.exit("対象の山が無い")
    if flags["--dry-run"]:
        total = 0
        for m in mountains:
            print(m["display"])
            c = fetch_dem(m["lat"], m["lon"], m["rho_max_m"] + 3000.0, layers, None, dry_run=True)
            total += sum(c)
        print("合計 %d 枚(キャッシュ済みの分は取らない。1 枚 約 50〜100 KB)" % total)
        return
    db = provdb.connect()
    cache = dem_fetch.DemCache(db, photo_fetch.Http(float(opts["--sleep"])), refresh=flags["--refresh"])
    os.makedirs(OUT_DIR, exist_ok=True)
    results = []
    t0 = time.time()
    for m in mountains:
        print("== %s" % m["display"])
        r = survey_mountain(m, layers, float(opts["--cell"]), float(opts["--setback"]), cache)
        with open(os.path.join(OUT_DIR, m["name"] + ".json"), "w", encoding="utf-8") as f:
            json.dump(r, f, ensure_ascii=False)
        results.append(r)
        print("   山頂 %.0f m、底 %.0f m(%s)、高さ %.0f m、ρ_f 平均 %s m、実の傾斜 %s°→縮めた後 p50 %s° / 最大 %s°" % (
            r["summit_z_m"], r["base_z_m"], r["base_how"], r["height_m"],
            "%.0f" % r["rho_f_mean_m"] if "rho_f_mean_m" in r else "–",
            "%.1f" % r["real_mean_slope_deg"] if "real_mean_slope_deg" in r else "–",
            "%.0f" % r["squeezed_slope_p50_deg"] if "squeezed_slope_p50_deg" in r else "–",
            "%.0f" % r["squeezed_slope_max_deg"] if "squeezed_slope_max_deg" in r else "–"))
    table = [{k: v for k, v in r.items() if k not in ("thumbnail", "mean_profile", "rho_f_by_azimuth_m")} for r in results]
    with open(os.path.join(OUT_DIR, "all.json"), "w", encoding="utf-8") as f:
        json.dump(table, f, ensure_ascii=False, indent=1)
    print("取得 %d・キャッシュ %d・無し %d。%.0f 秒" % (cache.stats["fetched"], cache.stats["cached"], cache.stats["missing"], time.time() - t0))


if __name__ == "__main__":
    main()
