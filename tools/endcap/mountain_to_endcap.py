"""Build the end-cap mountain data (height field + aerial photo) for the colony from a surveyed mountain.

JP: 計測済みの山(`mountain_survey.py`)から、コロニーのエンド(北・南)に貼る山のデータを作る(段階 2)。
写像(高さは 1:1、水平だけ縮める): 山頂からの水平距離 ρ・方位 θ の点の標高 z に対し、
  - 高度 a = clamp(z − z_b, 0, H)(z_b = 計測の底の標高、H = min(2500, 山頂 − z_b))。軸からの距離 r = 3000 − a。
  - エンドからの距離 d = k·ρ(k = setback / 麓の平均半径)。コロニーの角度 φ = θ + φ0(θ は北 0°・東回り。左右反転しない。下の注。φ0 は `--face` で、どの陸にどの面を向けるかから決める)。
  → エンドの壁の近くの、円筒の内壁の上の**高さの場**(角度 φ × エンドからの距離 d → 高度 a)。陸と同じ向きの扱いができる。
  注: 床に立って端の山を見る人は、増える φ が左手になる(実際に南から山を見て、方位が増える(西)ほうが左手なのと同じ)ので、写像は鏡にならない。
出力(既定 `user://endcap/<north|south>/` = `~/.local/share/godot/app_userdata/Daily Flight on Space Colony/endcap/<側>/`。git の外):
  - `height.f32`: float32、形 (n_phi, n_d)、行 = 角度 φ(θ = i·360/n_phi。φ0 は足していない)、列 = d(j·d_step)。値 = 高度 a(m)。
  - `photo.webp`: 平面の航空写真(北が上・東が右)。1 画素 = tex_cell m の ρ の平面(山の実の水平距離)。UV = 0.5 + (ρ sinθ, −ρ cosθ) / (2·tex_half)。
  - `meta.json`: 寸法・k・底の標高・出典。
標高は dem5a → dem5b → dem5c → dem10b(升ごとに優先順)、写真は `photo_fetch.fetch_tile`(年度別。無ければ全国最新写真)。

使い方:
    python3 -I tools/endcap/mountain_to_endcap.py fuji [--side south] [--setback 2500] [--face 2=90] [--out DIR] [--dry-run] [--sleep 0.25]
    python3 -I tools/endcap/mountain_to_endcap.py --set-face south 2=90        (作り直さずに、向きだけ変える。既定の保存先の meta.json だけを書き換える。--out は効かない)
    --face SECTOR=方位: 山のどの側がどの陸を向くか。「セクタ SECTOR の陸には、山の方位(北 0°・東回り)の面を向ける」。
      例: 奥多摩(セクタ 2)には、富士山の東の面を向ける = 2=90。向きは山全体で 1 つ(山は輪なので、1 つの陸に面を決めれば、他の陸の面も決まる)。
    python3 -I tools/endcap/mountain_to_endcap.py --self-test
"""
import datetime
import json
import math
import os
import sys

import numpy as np
from PIL import Image
from scipy.ndimage import map_coordinates

HERE = os.path.dirname(os.path.abspath(__file__))
GSI = os.path.join(os.path.dirname(HERE), "gsi")
sys.path.insert(0, HERE)
sys.path.insert(0, GSI)
sys.path.insert(0, os.path.join(os.path.dirname(HERE), "plateau"))
import paths  # noqa: E402
import dem_fetch  # noqa: E402
import mountain_survey as ms  # noqa: E402
import photo_bake  # noqa: E402
import photo_fetch  # noqa: E402
import provdb  # noqa: E402

DEFAULT_OUT = os.path.join(paths.user_dir(), "endcap")          # OS ごとの user://(Linux は ~/.local/share/godot/app_userdata/...)
SURVEY_DIR = ms.OUT_DIR
LAYERS = ("dem5a", "dem5b", "dem5c", "dem10b")
N_PHI = 720                      # 角度の分割(0.5° おき)
D_STEP = 10.0                    # エンドからの距離の間隔(m)
DEM_CELL = 10.0                  # 標高の格子(m)
TEX_SIZE = 4096                  # 写真の一辺(画素)
PHOTO_ZOOM = 15
FLAG_COVERED = 1


def build_height_field(z, n, cell, rho_f_max, k, zb, h, n_phi=N_PHI, d_step=D_STEP, margin=1.05):
    """Return (a[n_phi, n_d], n_d) by sampling the DEM grid z (centre = summit at (n, n)) on the (theta, d) grid.

    JP: 山頂が中心(行 n・列 n)の標高の格子 z から、(θ, d) の高度 a = clamp(z − z_b, 0, H) を引く(双線形)。d = k·ρ。
    列数は、麓の最大半径(× margin)までの d。それより外は 0(床)。
    """
    d_max = k * rho_f_max * margin
    n_d = int(math.ceil(d_max / d_step)) + 1
    theta = np.radians(np.arange(n_phi) * 360.0 / n_phi)
    rho = (np.arange(n_d) * d_step) / k
    rows = n - (rho[None, :] * np.cos(theta[:, None])) / cell
    cols = n + (rho[None, :] * np.sin(theta[:, None])) / cell
    zz = map_coordinates(z, [rows, cols], order=1, mode="nearest")
    return np.clip(zz - zb, 0.0, h).astype(np.float32), n_d


def texture_geometry(lat0, lon0, tex_half, size, rho_limit):
    """Return the geo dict for photo_bake.sample_texture: lat/lon of the texels (axis 0 = east, axis 1 = south) inside rho_limit.

    JP: 平面の写真の画素の緯度経度。軸 0 = 東向きの列、軸 1 = 南向きの行(`sample_texture` は (列, 行) を取り、(行, 列, 4) を返す)。
    山頂から rho_limit より遠い画素は、flags = 0(写真を焼かない)。
    """
    cell = 2.0 * tex_half / size
    c = (np.arange(size) + 0.5) * cell - tex_half                 # 山頂からの東向きの距離(列)
    r = tex_half - (np.arange(size) + 0.5) * cell                 # 山頂からの北向きの距離(行。行 0 = 北)
    east = c[:, None] * np.ones((1, size))
    north = np.ones((size, 1)) * r[None, :]
    lat = lat0 + north / ms.M_LAT
    lon = lon0 + east / ms.m_lon(lat0)
    flags = np.where(np.hypot(east, north) <= rho_limit, FLAG_COVERED, 0).astype(np.uint8)
    return {"lat": lat, "lon": lon, "flags": flags}, cell


def parse_face(text):
    """Parse 'SECTOR=AZIMUTH' and return (sector, azimuth_deg, phi0_deg) (JP: 「セクタ=方位」を読み、φ0 = セクタの中心角 − 方位 を返す).

    セクタ s の中心の角度は s·60°(`ColonyPhysics.sector_of`)。そこに、山の方位 θ の面が来るように、φ = θ + φ0 とする。
    """
    try:
        sec, az = text.split("=")
        sec, az = int(sec), float(az)
    except ValueError:
        sys.exit("--face は「セクタ=方位」(例 2=90)")
    if sec not in range(6):
        sys.exit("セクタは 0〜5")
    return sec, az, (sec * 60.0 - az) % 360.0


def set_face(out_root, side, text):
    """Rewrite the face setting of an existing meta.json (JP: 作り直さずに、向き(face・phi0_deg)だけを書き換える)."""
    path = os.path.join(os.path.expanduser(out_root), side, "meta.json")
    with open(path, encoding="utf-8") as f:
        meta = json.load(f)
    sec, az, phi0 = parse_face(text)
    meta["face"] = {"sector": sec, "azimuth_deg": az}
    meta["phi0_deg"] = phi0
    with open(path, "w", encoding="utf-8") as f:
        json.dump(meta, f, ensure_ascii=False, indent=1)
    print("%s: セクタ %d の陸に、山の方位 %.0f° の面を向ける(phi0 = %.0f°)" % (side, sec, az, phi0))


def photo_tiles(geo, zoom):
    """The set of (x, y) tiles that the covered texels touch (JP: 被覆の画素がかかるタイル)."""
    cov = geo["flags"] > 0
    px, py = photo_fetch.tile_xy(geo["lat"][cov], geo["lon"][cov], zoom)
    return sorted({(int(a), int(b)) for a, b in zip(np.floor(px), np.floor(py))})


def main():
    """Command-line entry (JP: コマンドライン)."""
    args = sys.argv[1:]
    if "--self-test" in args:
        self_test()
        return
    if args and args[0] == "--set-face":
        if len(args) != 3 or args[1] not in ("north", "south"):
            sys.exit(__doc__)
        set_face(DEFAULT_OUT, args[1], args[2])
        return
    opts = {"--side": "south", "--setback": "2500", "--face": "0=0", "--out": DEFAULT_OUT, "--sleep": "0.25", "--years": "%d-2007" % datetime.date.today().year}
    flags = {"--dry-run": False}
    pos = []
    i = 0
    while i < len(args):
        a = args[i]
        if a in flags:
            flags[a] = True
        elif a in opts and i + 1 < len(args):
            opts[a] = args[i + 1]
            i += 1
        elif a.startswith("--"):
            sys.exit("不明な引数: %s\n%s" % (a, __doc__))
        else:
            pos.append(a)
        i += 1
    if len(pos) != 1 or opts["--side"] not in ("north", "south"):
        sys.exit(__doc__)
    name = pos[0]
    face_sector, face_az, phi0 = parse_face(opts["--face"])
    with open(os.path.join(SURVEY_DIR, name + ".json"), encoding="utf-8") as f:
        sv = json.load(f)
    setback = float(opts["--setback"])
    rho_f_mean, rho_f_max = sv["rho_f_mean_m"], sv["rho_f_max_m"]
    k = setback / rho_f_mean
    zb, h = sv["base_z_m"], sv["height_m"]
    lat0, lon0 = sv["summit_lat"], sv["summit_lon"]
    rho_cut = rho_f_max * 1.05
    tex_half = rho_cut * 1.02
    print("%s: 山頂 %.0f m、底 %.0f m、高さ %.0f m、k = %.4f(縮める %.2f 倍)、麓の半径 平均 %.0f / 最大 %.0f m、d の最大 %.0f m" % (
        sv["display"], sv["summit_z_m"], zb, h, k, 1.0 / k, rho_f_mean, rho_f_max, k * rho_cut))
    out_dir = os.path.join(os.path.expanduser(opts["--out"]), opts["--side"])
    geo, tex_cell = texture_geometry(lat0, lon0, tex_half, TEX_SIZE, rho_cut)
    tiles = photo_tiles(geo, PHOTO_ZOOM)
    dem_counts = ms.fetch_dem(lat0, lon0, rho_cut + 1500.0, LAYERS, None, dry_run=True)
    print("標高タイル(層 %s): %s 枚。写真タイル(z%d): %d 枚。写真の 1 画素 = %.1f m" % (",".join(LAYERS), dem_counts, PHOTO_ZOOM, len(tiles), tex_cell))
    if flags["--dry-run"]:
        return
    db = provdb.connect()
    http = photo_fetch.Http(float(opts["--sleep"]))
    cache = dem_fetch.DemCache(db, http)
    mosaics = ms.fetch_dem(lat0, lon0, rho_cut + 1500.0, LAYERS, cache)
    z, n = ms.build_grid(lat0, lon0, rho_cut + 1500.0, DEM_CELL, mosaics)
    a, n_d = build_height_field(z, n, DEM_CELL, rho_f_max, k, zb, h)
    print("高さの場: %d x %d(角度 x d)、a の範囲 %.0f〜%.0f m" % (a.shape[0], a.shape[1], a.min(), a.max()))
    # 写真
    y_hi, y_lo = [int(v) for v in opts["--years"].split("-")]
    years = list(range(y_hi, y_lo - 1, -1))
    parents = {}
    got = {}
    pcache = provdb.DEFAULT_CACHE
    for t, (x, y) in enumerate(tiles, 1):
        sid = photo_fetch.fetch_tile(db, http, pcache, parents, PHOTO_ZOOM, x, y, years, False)
        got[sid] = got.get(sid, 0) + 1
        if t % 50 == 0 or t == len(tiles):
            print("  写真 [%d/%d] %s" % (t, len(tiles), dict(sorted(got.items(), key=lambda kv: str(kv[0])))), flush=True)
    rows = db.execute("SELECT x, y, role, local_path FROM tiles WHERE z = ? AND status = 200 AND role IN ('main', 'fill')", (PHOTO_ZOOM,)).fetchall()
    tl = {}
    for x, y, role, p in rows:
        if os.path.exists(os.path.join(pcache, p)):
            tl.setdefault((x, y), [None, None])[0 if role == "main" else 1] = p
    tl = {kk: tuple(v) for kk, v in tl.items() if v[0] is not None and kk in set(tiles)}
    img, used = photo_bake.sample_texture(geo, PHOTO_ZOOM, tl, pcache)
    photo_bake.dilate_rgb(img)
    os.makedirs(out_dir, exist_ok=True)
    a.astype("<f4").tofile(os.path.join(out_dir, "height.f32"))
    Image.fromarray(img, "RGBA").save(os.path.join(out_dir, "photo.webp"), "WEBP", quality=80, method=4)
    by_source = {}
    for (x, y, role), cnt in used.items():
        row = db.execute("SELECT source_id FROM tiles WHERE z=? AND x=? AND y=? AND role=? AND status=200", (PHOTO_ZOOM, x, y, role)).fetchone()
        key = row[0] if row else "?"
        by_source[key] = by_source.get(key, 0) + cnt
    meta = {
        "side": opts["--side"], "mountain": name, "display": sv["display"], "summit_lat": lat0, "summit_lon": lon0,
        "summit_z_m": sv["summit_z_m"], "base_z_m": zb, "height_m": h, "setback_m": setback, "k": k,
        "rho_f_mean_m": rho_f_mean, "rho_f_max_m": rho_f_max,
        "n_phi": N_PHI, "n_d": n_d, "d_step_m": D_STEP, "d_max_m": (n_d - 1) * D_STEP, "phi0_deg": phi0,
        "face": {"sector": face_sector, "azimuth_deg": face_az},
        "tex_size": TEX_SIZE, "tex_half_m": tex_half, "tex_cell_m": tex_cell, "photo_zoom": PHOTO_ZOOM,
        "axes": "height.f32 = float32 (n_phi, n_d)。行 = θ(北 0°・東回り。i·360/n_phi)、列 = d(j·d_step。エンドの壁からの距離)。値 = 高度 a(m)。"
                "コロニーの角度 φ = θ + phi0(phi0 = face.sector × 60° − face.azimuth_deg。face = 「セクタ ○ の陸に、山の方位 ○° の面を向ける」。作り直さずに `--set-face` で変えられる)。"
                "軸からの距離 r = 3000 − a。ρ = d / k。写真 UV = 0.5 + (ρ sinθ, −ρ cosθ) / (2·tex_half)",
        "sources": {"gsi_dem": {"layers": list(LAYERS), "dataset": "dem5a / dem5b / dem5c / dem10b(升ごとに優先順)", "credit": provdb.CREDIT_GSI},
                    "gsi_photo": {"zoom": PHOTO_ZOOM, "credit": provdb.CREDIT_GSI, "texels_by_source": by_source,
                                  "years": "%d-%d(年度別。無ければ全国最新写真)" % (y_hi, y_lo)}},
        "built_at": provdb.now(), "tool": "tools/endcap/mountain_to_endcap.py",
    }
    with open(os.path.join(out_dir, "meta.json"), "w", encoding="utf-8") as f:
        json.dump(meta, f, ensure_ascii=False, indent=1)
    print("保存: %s(height %.1f MB、photo %.1f MB)。DEM 取得 %d・キャッシュ %d" % (
        out_dir, os.path.getsize(os.path.join(out_dir, "height.f32")) / 1e6, os.path.getsize(os.path.join(out_dir, "photo.webp")) / 1e6,
        cache.stats["fetched"], cache.stats["cached"]))


def self_test():
    """Check the mapping with an artificial cone (JP: 人工の円錐で、写像を理論値と照合する。ネットワークは使わない)."""
    cell, n = 10.0, 1200
    ys, xs = np.mgrid[-n:n + 1, -n:n + 1]
    rr = np.hypot(ys, xs) * cell
    t = math.tan(math.radians(20.0))
    z = np.maximum(3000.0 - rr * t, 0.0).astype(np.float32)
    h, zb = 2500.0, 500.0
    rf = h / t
    k = 2500.0 / rf
    a, n_d = build_height_field(z, n, cell, rf, k, zb, h)
    assert a.shape == (N_PHI, n_d)
    assert abs(float(a[:, 0].min()) - h) < 1e-3 and abs(float(a[:, 0].max()) - h) < 1e-3, "山頂(d = 0)は全方位で H"
    j = int(round(2500.0 / D_STEP))
    assert float(a[:, j].max()) < 2.0, ("麓(d = setback)で高度 0", float(a[:, j].max()))
    j2 = int(round(1250.0 / D_STEP))                             # d = 1250 m → ρ = 3866 m → a = 2500 − ρ·tan = 1090.7
    exp = h - (1250.0 / k) * t
    assert abs(float(a[0, j2]) - exp) < 5.0 and abs(float(a[360, j2]) - exp) < 5.0, (float(a[0, j2]), exp)
    # 方位の向き: 北(θ = 0)の隣に山を足すと、θ = 0 の列に出る
    z2 = z.copy()
    z2[n - 100:n - 80, n - 5:n + 5] += 800.0                     # 北へ 800〜1000 m
    a2, _ = build_height_field(z2, n, cell, rf, k, zb, h)
    jj = int(round(k * 900.0 / D_STEP))
    assert a2[0, jj] > a2[360, jj] + 100.0, (a2[0, jj], a2[360, jj])            # 北(θ = 0°)に出て、南(180°)には出ない
    # 写真の幾何: 北が行 0、東が列の増える向き
    geo, cell_t = texture_geometry(35.0, 138.0, 1000.0, 100, 1000.0)
    lat, lon, fl = geo["lat"], geo["lon"], geo["flags"]
    assert lat[50, 0] > lat[50, 99] and lon[99, 50] > lon[0, 50]
    assert fl[0, 0] == 0 and fl[50, 50] == FLAG_COVERED and abs(cell_t - 20.0) < 1e-9
    print("self-test: OK")


if __name__ == "__main__":
    main()
