"""Map PLATEAU LOD1 buildings onto a strip made by strip_cut.py, dropping the ones that cross its boundary.

JP: PLATEAU の建築物(LOD1。CityGML の `udx/bldg/*.gml`)を、`strip_cut.py` が作った帯の上に置く(段階 D1 の「次の作業」3)。
各建物の足跡(lod0RoofEdge。無ければ lod0FootPrint)と高さ(measuredHeight)から、向きつきの箱 1 つ(最小面積の長方形 + 高さ)を作り、
帯の座標(軸方向 a、角度 θ)に写して、床からの高さ(帯の高さの表から)を決める。
次の建物は**省く**(SPEC.md の変形の設計: 境界にかかった建物は、可能なら省く):
  outside  足跡の角が、帯(軸方向 ±15 km、角度 ±30°)の外へ出る
  nocover  足跡の標本点が、地形のない所(被覆なし)にかかる(境界にかかる建物)
  water    足跡の標本点が、湖・川にかかる
  slope    足跡の中で帯の高さが大きく違う(--max-spread m。箱が浮く・埋まる)
  cut      足跡の標本点が、床に切り抜かれた所にかかる(`--allow-cut` で許す: 平野の都市は、地形が床より低くて「切り抜き」になる。
           その建物は床の上に置く)
  small    足跡の短い辺が --min-side m 未満、または高さが --min-height m 未満(判定は outside などより先。理由別の数は、この順で数える)
  bad      足跡が読めない(点が 3 つ未満、高さなし)
既定の閾値(2 / 6 / 6)は、建物をアクセント扱いにして、起伏のある地形では条件に合わないものをばっさり削る方針(2026-11-04。ユーザー)。
奥多摩では約 370 棟になる(網羅しない)。

使い方:
    python3 -I tools/plateau/bldg_to_strip.py <地域格子のフォルダ> <帯のフォルダ> <建物 GML のフォルダ> <出力フォルダ> [--max-spread 2] [--min-side 6] [--min-height 6] [--allow-cut] [--force-include picks.json] [--force]
    --force-include: **足切りの例外**。picks.json(建物の gml:id の配列、または {id, name} の配列。`lod2_map.py` の出力)の建物は、
                     small(辺・高さ)と slope(フットプリント内の高さの差)の足切りを無視して置く(山腹のように、斜面の建物も詳細化したいとき)。
                     帯の外・地形のない所・湖や川にかかる建物は、例外でも置けない(床より下を切り抜いた所は、`--allow-cut` が無いと置けない)。
                     meta.json の counts.forced = 指定されて置かれた数(例外が効いたかは問わない。足切りを通る建物も数える)。
                     **斜面の建物は、低い側が浮く**: 箱の底を下げる量は、Godot 側の `SINK_MAX`(6 m)で頭打ち(段差 6 m 超の建物が対象)
    python3 -I tools/plateau/bldg_to_strip.py --self-test

出力フォルダ:
    buildings.npy  float32 の (棟数, 9)。列 = [a(軸方向の位置 m。0 = 帯の中心)、theta_deg(角度。0 = セクタの中心。スピンワードが正)、
                   floor_h(床からの高さ m。箱の底)、width(軸方向に近い辺の長さ m)、depth(横の辺の長さ m)、height(箱の高さ m)、
                   yaw_deg(width の辺が軸方向となす角。−90〜90°。スピンワード側へ回るのが正)、source_index(元の建物の通し番号)、
                   spread(足跡内の帯の高さの差 m。箱の底を下へ延ばす量の目安)]
    buildings.json Godot が帯(地形の meta.json)と合っているかを確かめる値(向き・k・高度 0・帯の中心)
    buildings.f32  Godot で読む生の配列: little-endian の float32、buildings.npy と同じ並び(1 棟 9 個)
    meta.json      パラメータ・省いた数(理由別)・統計・出典・ライセンスの状況
    omitted.npy    省いた建物の (a, theta_deg, 理由の番号) ― 確認用
**出力先は git の外**(`check_outside_git`)。PLATEAU 由来のデータなので、回答待ちの間は、リポジトリへ入れない。
"""
import datetime
import glob
import json
import math
import os
import re
import shutil
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from dem_to_grid import LICENSE_NOTE, _tool_version, check_outside_git  # noqa: E402
import public_meta  # noqa: E402

R = 3000.0
LENGTH = 30000.0
SECTOR_DEG = 60.0
FLAG_COVERED, FLAG_CUT, FLAG_LAKE, FLAG_RIVER = 1, 2, 4, 8
REASONS = ["kept", "outside", "nocover", "cut", "water", "slope", "small", "bad"]

BUILDING = re.compile(r"<bldg:Building .*?</bldg:Building>", re.S)
GML_ID = re.compile(r'<bldg:Building [^>]*gml:id="([^"]*)"')
HEIGHT = re.compile(r"<bldg:measuredHeight[^>]*>([-0-9.eE+]+)</bldg:measuredHeight>")
LOD0 = re.compile(r"<bldg:lod0RoofEdge>.*?</bldg:lod0RoofEdge>", re.S)
LOD0_FOOT = re.compile(r"<bldg:lod0FootPrint>.*?</bldg:lod0FootPrint>", re.S)      # 浜松市(2023 年度)は、lod0RoofEdge が無く、lod0FootPrint だけ(2026-11-14)
SOLID = re.compile(r"<bldg:lod1Solid>.*?</bldg:lod1Solid>", re.S)
POSLIST = re.compile(r"<gml:posList[^>]*>([^<]*)</gml:posList>")


# 「標高込みの measuredHeight」の判定: 高さのある建物のうち、この割合以上で measuredHeight = 底の標高 + lod1Solid の高さ(誤差 ELEV_TOL m 以内)なら、
# その GML は measuredHeight に標高が加わっているとみなす(早島町 2024 年度で 7805 棟の 100%。倉敷市 1%、岡山市 0%)。
# 底の標高が 0 m に近い建物は、普通の高さでも一致するので、判定の標本にしない(ELEV_MIN_BASE)。1 棟だけの呼び出しでは、標本が足りず判定しない(ELEV_MIN_SAMPLES)。
ELEV_FRACTION = 0.9
ELEV_TOL = 0.1
ELEV_MIN_BASE = 1.0
ELEV_MIN_SAMPLES = 5


def parse_buildings(text, fix_elevation=True):
    """Return a list of (footprint (N, 2) lat/lon, height m, base elevation m or None) from one GML text.

    JP: 1 つの GML から、建物ごとに (足跡の緯度経度(最後の点 = 始点は除く)、高さ、足元の標高(lod1Solid の最小の高さ)) を返す。
    足跡が読めない建物は、足跡を None にして返す(数えるため)。高さが無い建物は高さを NaN にする。
    fix_elevation が真で、その GML が「標高込みの measuredHeight」(`elevated_height_file`)なら、高さを lod1Solid の高さ(最大 − 最小)で代える。
    """
    out, solid_h = _parse_buildings(text)
    parse_buildings.last_elevated = fix_elevation and elevated_height_file(out, solid_h)       # run() が、直したファイルを数えるために読む
    if parse_buildings.last_elevated:
        out = [(fp, (sh if sh is not None and sh > 0 else float("nan")), base) for (fp, _h, base), sh in zip(out, solid_h)]
    return out


def elevated_height_file(blds, solid_h):
    """Return True if measuredHeight of this GML includes the ground elevation (height = base + solid height).

    JP: この GML の measuredHeight が、標高込み(屋根の標高 = 底の標高 + lod1Solid の高さ)かを判定する。blds = `_parse_buildings` の結果、solid_h = lod1Solid の高さの配列。
    """
    n = hit = 0
    for (fp, h, base), sh in zip(blds, solid_h):
        if base is None or sh is None or sh <= 0 or not np.isfinite(h) or h <= 0 or base < ELEV_MIN_BASE:
            continue
        n += 1
        if abs(h - (base + sh)) < ELEV_TOL:
            hit += 1
    return n >= ELEV_MIN_SAMPLES and hit >= ELEV_FRACTION * n


def _parse_buildings(text):
    """Return ([(footprint, measuredHeight, base)], [lod1Solid height or None]) (JP: 標高込みの判定のため、lod1Solid の高さも返す)."""
    out = []
    solid_h = []
    for m in BUILDING.finditer(text):
        b = m.group(0)
        hm = HEIGHT.search(b)
        height = float(hm.group(1)) if hm else float("nan")
        fp = None
        lm = LOD0.search(b) or LOD0_FOOT.search(b)          # 屋根の縁を優先。無ければ、地面の足跡(わずかに屋根と違う)
        if lm:
            pm = POSLIST.search(lm.group(0))
            if pm:
                v = np.array(pm.group(1).split(), dtype=np.float64)
                if v.size % 3 == 0 and v.size >= 9:
                    pts = v.reshape(-1, 3)[:, :2]
                    if np.allclose(pts[0], pts[-1]):
                        pts = pts[:-1]
                    if len(pts) >= 3:
                        fp = pts
        base = None
        sh = None
        sm = SOLID.search(b)
        if sm:
            zs = []
            for pm in POSLIST.finditer(sm.group(0)):
                v = np.array(pm.group(1).split(), dtype=np.float64)
                if v.size % 3 == 0 and v.size:
                    zs.append(v.reshape(-1, 3)[:, 2].min())
            if zs:
                base = float(min(zs))
                tops = [np.array(pm.group(1).split(), dtype=np.float64)[2::3].max() for pm in POSLIST.finditer(sm.group(0))
                        if len(pm.group(1).split()) % 3 == 0 and pm.group(1).split()]
                if tops and max(tops) - base > 0:
                    sh = float(max(tops) - base)
                # measuredHeight が欠測(−9999 など)のときは、lod1Solid の高さ(最大 − 最小)で代える(奥多摩 2025 年度で 524 棟、3 m の仮の値)
                if not (np.isfinite(height) and height > 0) and sh is not None:
                    height = sh
        out.append((fp, height, base))
        solid_h.append(sh)
    return out, solid_h


def min_area_rect(pts):
    """Return (cx, cy, w, d, yaw) of the minimum-area rectangle of points (N, 2); w along yaw, d across.

    JP: 点の最小面積の長方形(辺の向きを、足跡の辺の向きから総当たり)。(中心 x, y、yaw の向きの辺の長さ w、直交する辺 d、yaw(rad))。
    w >= d になるようにそろえる。
    """
    best = None
    n = len(pts)
    for i in range(n):
        e = pts[(i + 1) % n] - pts[i]
        L = math.hypot(e[0], e[1])
        if L < 1e-9:
            continue
        ux, uy = e[0] / L, e[1] / L
        p = pts[:, 0] * ux + pts[:, 1] * uy
        q = -pts[:, 0] * uy + pts[:, 1] * ux
        w, d = p.max() - p.min(), q.max() - q.min()
        if best is None or w * d < best[0]:
            cp, cq = 0.5 * (p.max() + p.min()), 0.5 * (q.max() + q.min())
            best = (w * d, cp * ux - cq * uy, cp * uy + cq * ux, w, d, math.atan2(uy, ux))
    if best is None:
        c = pts.mean(axis=0)
        return float(c[0]), float(c[1]), 0.0, 0.0, 0.0
    _, cx, cy, w, d, yaw = best
    if d > w:
        w, d = d, w
        yaw += math.pi / 2
    return cx, cy, w, d, yaw


def fold_yaw(yaw_rad):
    """Return a box yaw in degrees folded into [-90, 90) (a rectangle looks the same after 180 degrees).

    JP: 長方形は 180° 回しても同じなので、向きを −90〜90° に畳む。帯の座標 (a, xr) で測った向きなので、
    軸方向から**スピンワード側(xr が増える側)へ回るのが正**。
    """
    return (math.degrees(yaw_rad) + 90.0) % 180.0 - 90.0


def theta_deg(xr, z_base, strip):
    """Return the floor angle (degrees) of a point xr metres to the right of the strip centre line, at height z_base.

    JP: 帯の中心線から右へ xr m、高さ z_base(高度 0 基準)の点の、床の角度(度)。地形の貼り付け方(`terrain_mapping`)で違う:
    plane(平面。既定): θ = atan2(xr, R − z)(中心から見た見かけの角度)。cylinder(円筒に沿わせる): θ = xr / R(弧の長さ)。
    """
    if strip.get("mapping", "plane") == "cylinder":
        return np.degrees(np.asarray(xr, dtype=np.float64) / R)
    return np.degrees(np.arctan2(xr, R - z_base))


def strip_coords(x, y, lx, ly, bearing_deg):
    """Return (a, xr): the position along the strip axis and to the right (spinward), in metres.

    JP: 地域格子の座標 (東 x, 北 y) の点を、帯の中心 (lx, ly) からの (軸方向 a、右(スピンワード側)への横 xr) にする。
    `strip_cut.py` の X = lx + a·ux − xr·nx, Y = ly + a·uy − xr·ny の逆。
    """
    t = math.radians(bearing_deg)
    ux, uy = math.sin(t), math.cos(t)
    nx, ny = -uy, ux
    dx, dy = x - lx, y - ly
    return dx * ux + dy * uy, -(dx * nx + dy * ny)


def default_frame(strip):
    """Return the coordinate frame of a single strip (JP: 1 本の帯の座標系)."""
    return {"lx": strip["lx"], "ly": strip["ly"], "bearing": strip["bearing"], "a_off": 0.0, "a_half": LENGTH / 2}


def piece_frames(strip_meta):
    """Return the frame of every piece of a strip made by strip_pieces.py (None for a single strip).

    JP: `strip_pieces.py` の帯(片 3 つ)の、片ごとの座標系。片の中心(東の縁 − 1.5 km、北端 − 5 km)、向き = 南向き(bearing)、
    a_off = 片の中心の軸方向の位置(片 p は −15 km + 10 km x p + 5 km)、a_half = 片の長さの半分。
    """
    if "segments" in strip_meta:                           # 区間つきの帯(`strip_segments.py`): 区間ごとの中心・向き・長さ
        w = math.pi * 3000.0 / 3
        return [{"lx": g["center_grid_m"][0], "ly": g["center_grid_m"][1], "bearing": g["bearing_deg"],
                 "a_off": -LENGTH / 2 + g["a_start_m"] + g["length_m"] / 2, "a_half": g["length_m"] / 2, "half_w": w / 2}
                for g in strip_meta["segments"]]
    if "pieces" not in strip_meta:
        return None
    w, l = strip_meta["piece_width_m"], strip_meta["piece_length_m"]
    return [{"lx": p["piece_east"] - w / 2, "ly": p["y_top"] - l / 2, "bearing": strip_meta["bearing_deg"],
             "a_off": -LENGTH / 2 + l * (k + 0.5), "a_half": l / 2, "half_w": w / 2} for k, p in enumerate(strip_meta["pieces"])]


def classify(fp_xy, height, base_z, strip, opts, frame=None):
    """Return (reason, record or None) for one building.

    JP: 建物 1 棟を、置く / 省くに分ける。fp_xy = 足跡の (東 x, 北 y)(m)。strip = 帯の情報の dict。
    frame = 座標系(片ごとの帯のとき、建物が入る片のもの。省略すると 1 本の帯)。a は frame の中心からの軸方向の位置で、
    frame["a_off"] を足して、帯全体の軸方向の位置にする。
    """
    frame = frame or default_frame(strip)
    if fp_xy is None or not np.isfinite(height) or height <= 0:
        return "bad", None
    lx, ly, bearing = frame["lx"], frame["ly"], frame["bearing"]
    ax = np.array([strip_coords(x, y, lx, ly, bearing) for x, y in fp_xy])        # (N, 2) = (a, xr)
    cx, cy, w, d, yaw = min_area_rect(ax)
    if w <= 0 or d <= 0:
        return "bad", None
    if d < opts["min_side"] or height < opts["min_height"]:
        return "small", None
    # 長方形の四隅と中心を、帯の標本点にする(足跡の角もまとめて)
    ux_, uy_ = math.cos(yaw), math.sin(yaw)
    corners = []
    for sw in (-0.5, 0.5):
        for sd in (-0.5, 0.5):
            corners.append((cx + sw * w * ux_ - sd * d * uy_, cy + sw * w * uy_ + sd * d * ux_))
    pts = np.vstack([ax, np.array(corners), [[cx, cy]]])
    half_a = LENGTH / 2                                   # 表の添字用(帯全体の長さの半分)
    a_off, a_half = frame["a_off"], frame["a_half"]
    # 角度: 床の高さ z(平面)のとき、横 xr の点は θ = atan2(xr, R − z)。z は足元の標高(高度 0 基準)
    z_base = base_z - strip["zero"] + strip["k"]
    theta = theta_deg(pts[:, 1], z_base, strip)
    if (np.abs(pts[:, 0]) >= a_half).any() or (np.abs(theta) >= SECTOR_DEG / 2).any():
        return "outside", None
    na, nt = strip["height"].shape
    ia = np.clip(((pts[:, 0] + a_off + half_a) / (LENGTH / na)).astype(int), 0, na - 1)
    it = np.clip(((theta + SECTOR_DEG / 2) / (SECTOR_DEG / nt)).astype(int), 0, nt - 1)
    # 足跡の内側も調べる(長方形の内側を格子で)
    gs = np.linspace(-0.5, 0.5, 5)
    inner = [(cx + sw * w * ux_ - sd * d * uy_, cy + sw * w * uy_ + sd * d * ux_) for sw in gs for sd in gs]
    inner = np.array(inner)
    th_in = theta_deg(inner[:, 1], z_base, strip)
    ia2 = np.clip(((inner[:, 0] + a_off + half_a) / (LENGTH / na)).astype(int), 0, na - 1)
    it2 = np.clip(((th_in + SECTOR_DEG / 2) / (SECTOR_DEG / nt)).astype(int), 0, nt - 1)
    ia_all, it_all = np.concatenate([ia, ia2]), np.concatenate([it, it2])
    if strip.get("strip_meta", {}).get("end_drop") and (ia_all.min() == 0 or ia_all.max() == na - 1):
        return "outside", None                            # 端の 1 行は床へ落とす行(strip_cut.drop_ends)。そこにかかる建物は置かない
    fl = strip["flags"][ia_all, it_all]
    if not (fl & FLAG_COVERED).all():
        return "nocover", None
    if (fl & FLAG_CUT).any() and not opts.get("allow_cut"):
        return "cut", None
    if (fl & (FLAG_LAKE | FLAG_RIVER)).any():
        return "water", None
    hs = strip["height"][ia_all, it_all]
    spread = float(hs.max() - hs.min())
    if spread > opts["max_spread"]:
        return "slope", None
    c_a, c_th = float(cx + a_off), float(theta_deg(cy, z_base, strip))
    floor_h = float(strip["height"][int(np.clip((c_a + half_a) / (LENGTH / na), 0, na - 1)),
                                     int(np.clip((c_th + SECTOR_DEG / 2) / (SECTOR_DEG / nt), 0, nt - 1))])
    return "kept", (c_a, c_th, floor_h, float(w), float(d), float(height), fold_yaw(yaw), spread)


def load_strip(strip_dir, grid_dir):
    """Load the strip tables and parameters (JP: 帯の高さ・flags・パラメータを読む)."""
    with open(os.path.join(strip_dir, "meta.json"), encoding="utf-8") as f:
        sm = json.load(f)
    with open(os.path.join(grid_dir, "meta.json"), encoding="utf-8") as f:
        gm = json.load(f)
    lx, ly = sm.get("strip_center_grid_m", [0.0, 0.0])         # 片ごとの帯には、帯の中心が無い(片の座標系は piece_frames)
    return {
        "lx": lx, "ly": ly, "bearing": sm["bearing_deg"], "zero": sm["zero_elevation_m"], "k": sm["k_m"],
        "height": np.load(os.path.join(strip_dir, "height.npy")), "flags": np.load(os.path.join(strip_dir, "flags.npy")),
        "o_lat": gm["origin_lat_deg"], "o_lon": gm["origin_lon_deg"], "m_lat": gm["m_per_deg_lat"], "m_lon": gm["m_per_deg_lon"],
        "strip_meta": sm, "frames": piece_frames(sm), "mapping": sm.get("terrain_mapping", "plane"),
    }


def run(strip, files, opts):
    """Classify every building of the GML files; return (records (M, 9), omitted (K, 3), counts, total).

    JP: GML 群の全建物を、置く / 省くに分ける。records は [a, θ°, 床の高さ, w, d, 高さ, yaw°, 元の通し番号, 足跡内の高さの差]。
    """
    recs, omitted = [], []
    counts = {r: 0 for r in REASONS}
    idx = 0
    elevated_files = opts.setdefault("elevated_files", [])           # measuredHeight が標高込みだった GML(高さを lod1Solid の高さで代えた)
    force_ids = set(opts.get("force_ids") or ())
    relaxed = dict(opts, max_spread=1e9, min_side=0.0, min_height=0.0)
    for path in files:
        with open(path, encoding="utf-8") as f:
            text = f.read()
        gml_ids = [(GML_ID.search(m.group(0)) or [None, ""])[1] for m in BUILDING.finditer(text)]
        blds = parse_buildings(text)
        if parse_buildings.last_elevated:
            elevated_files.append(os.path.basename(path))
        for (fp, height, base), gid in zip(blds, gml_ids):
            i = idx
            idx += 1
            if fp is None or base is None:
                counts["bad"] += 1
                continue
            xy = np.column_stack([(fp[:, 1] - strip["o_lon"]) * strip["m_lon"], (fp[:, 0] - strip["o_lat"]) * strip["m_lat"]])
            frame = None
            if strip["frames"] is not None:                    # 片ごとの帯: 足跡の中心が入る片の座標系を使う(どの片にも入らなければ outside)
                cxy = xy.mean(axis=0)
                best = None
                for fr in strip["frames"]:
                    a_l, xr_l = strip_coords(cxy[0], cxy[1], fr["lx"], fr["ly"], fr["bearing"])
                    # 軸方向は片の長さの中。横は、中心線に最も近い片(片の境の近くで、同じ地面が 2 つの片に写るので、近い方に置く)。
                    # 横は、地形が床より低いとき、床の端(θ = ±30°)で中心から約 ±1732 m まで写る(strip_pieces.py の説明)。θ の検査は classify が行う
                    if abs(a_l) < fr["a_half"] and abs(xr_l) < 1800.0 and (best is None or abs(xr_l) < best[0]):
                        best = (abs(xr_l), fr)
                frame = best[1] if best else None
                if frame is None:
                    counts["outside"] += 1
                    continue
            forced = gid in force_ids
            # JP: 足切りの例外(ユーザーが指定した建物。2026-11-10): small(辺・高さ)と slope(フットプリント内の高さの差)は無視する。
            #     フットプリントが帯の外・地形のない所・湖・川にかかる建物は、例外でも置けない
            reason, rec = classify(xy, height, base, strip, relaxed if forced else opts, frame)
            counts[reason] += 1
            if forced and rec is not None:
                counts["forced"] = counts.get("forced", 0) + 1
            if rec is not None:
                a, th, fh, w, d, h, yaw, spread = rec
                recs.append([a, th, fh, w, d, h, yaw, i, spread])
            elif reason != "bad":
                x, y = xy.mean(axis=0)
                fr = frame or default_frame(strip)
                a, xr = strip_coords(x, y, fr["lx"], fr["ly"], fr["bearing"])
                a += fr["a_off"]
                omitted.append([a, float(theta_deg(xr, base - strip["zero"] + strip["k"], strip)), REASONS.index(reason)])
    return (np.array(recs, np.float32).reshape(-1, 9), np.array(omitted, np.float32).reshape(-1, 3), counts, idx)


def self_test():
    """Self test with synthetic data (JP: 合成データの自己検査). Return the number of failures."""
    fails = 0

    def check(name, ok):
        nonlocal fails
        print(("OK  " if ok else "NG  ") + name)
        fails += 0 if ok else 1

    # 長方形: 30 度回した 20 x 8 の箱
    th = math.radians(30)
    c, s = math.cos(th), math.sin(th)
    pts = np.array([(100 + px * c - py * s, 50 + px * s + py * c) for px, py in [(-10, -4), (10, -4), (10, 4), (-10, 4)]])
    cx, cy, w, d, yaw = min_area_rect(pts)
    check("min_area_rect 中心・辺・向き", abs(cx - 100) < 1e-6 and abs(cy - 50) < 1e-6 and abs(w - 20) < 1e-6 and abs(d - 8) < 1e-6
          and abs(fold_yaw(yaw) - 30) < 1e-6)
    check("fold_yaw は 180° で同じ", abs(fold_yaw(math.radians(210)) - 30) < 1e-9 and abs(fold_yaw(math.radians(-100)) - 80) < 1e-9)
    # 座標: 北向き(bearing 0)の帯では、a = 北、xr = 東(右)
    a, xr = strip_coords(10, 100, 0, 0, 0)
    check("strip_coords 北向きで a = 北、xr = 東", abs(a - 100) < 1e-9 and abs(xr - 10) < 1e-9)
    a, xr = strip_coords(100, 10, 0, 0, 90)
    check("strip_coords 東向きで a = 東、xr = 南", abs(a - 100) < 1e-9 and abs(xr + 10) < 1e-9)
    # 合成した帯: 全部被覆の平らな床(高さ 0)、中央に湖
    na, nt = 3000, 314
    flags = np.full((na, nt), FLAG_COVERED, np.uint8)
    flags[:, :10] = 0                       # 角度 −30° 側に、地形のない縁
    flags[1700:1720, 150:160] |= FLAG_LAKE      # 軸方向 = 2000〜2200 m、角度 ≈ −0.4〜0.6° のあたり
    strip = {"lx": 0.0, "ly": 0.0, "bearing": 90.0, "zero": 0.0, "k": 0.0,
             "height": np.zeros((na, nt), np.float32), "flags": flags}
    opts = {"min_side": 0.0, "min_height": 0.0, "max_spread": 6.0}

    def square(ea, er, half=10.0):
        # bearing 90°: a = 東、xr = 南。(東, 北) = (ea, −er)
        return np.array([(ea - half, -er - half), (ea + half, -er - half), (ea + half, -er + half), (ea - half, -er + half)])

    r, rec = classify(square(0, 0), 20.0, 0.0, strip, opts)
    check("中央の建物は置く(底 0、高さ 20)", r == "kept" and abs(rec[2]) < 1e-6 and abs(rec[5] - 20) < 1e-6 and abs(rec[3] - 20) < 1e-6)
    r, _ = classify(square(14995, 0), 20.0, 0.0, strip, opts)
    check("軸方向の端にかかる建物は outside", r == "outside")
    r, _ = classify(square(0, -R * math.tan(math.radians(29.0))), 20.0, 0.0, strip, opts)
    check("角度の端(−30° に近い)で被覆なし側にかかる建物は省く", r in ("nocover", "outside"))
    r, _ = classify(square(0, R * math.tan(math.radians(30.0)) + 100), 20.0, 0.0, strip, opts)
    check("角度 30° を越える建物は outside", r == "outside")
    r, _ = classify(square(-14800 + 0, 0), 20.0, 0.0, strip, opts)
    check("(確認)端から 200 m 内側は置く", r == "kept")
    # 湖: 軸方向の升 1700..1720 → a = −15000 + 1710 * 10 = 2100 m、角度の升 150..160 → 約 −0.4°〜+0.6°
    r, _ = classify(square(2100, 0), 20.0, 0.0, strip, opts)
    check("湖にかかる建物は water", r == "water")
    r, _ = classify(square(0, 0), float("nan"), 0.0, strip, opts)
    check("高さなしは bad", r == "bad")
    strip2 = dict(strip)
    h2 = np.zeros((na, nt), np.float32)
    h2[1495:1505, :] = 0
    h2[1500, 150:] = 20.0                    # 足跡の中で 20 m の段差
    strip2["height"] = h2
    r, _ = classify(square(0, 0, 30.0), 20.0, 0.0, strip2, opts)
    check("段差が大きい建物は slope", r == "slope")
    r, _ = classify(square(0, 0, 3.0), 20.0, 0.0, strip, {"min_side": 10.0, "min_height": 0.0, "max_spread": 6.0})
    check("短い辺が min_side 未満は small", r == "small")
    # 片ごとの帯: piece_frames の位置と、allow_cut(床に切り抜かれた所の建物を置く)
    smeta = {"bearing_deg": 180.0, "piece_width_m": 3000.0, "piece_length_m": 10000.0,
             "pieces": [{"piece_east": 9000.0, "y_top": 20000.0}, {"piece_east": 6000.0, "y_top": 18000.0}, {"piece_east": 3000.0, "y_top": 16000.0}]}
    fr = piece_frames(smeta)
    check("piece_frames: 3 片、片 p の軸方向の中心 = −10 / 0 / +10 km、中心 = (東の縁 − 1.5 km、北端 − 5 km)",
          len(fr) == 3 and [f["a_off"] for f in fr] == [-10000.0, 0.0, 10000.0] and (fr[1]["lx"], fr[1]["ly"]) == (4500.0, 13000.0))
    check("piece_frames: 片の無い帯は None", piece_frames({"bearing_deg": 69.5}) is None)
    flags_c = np.full((na, nt), FLAG_COVERED | FLAG_CUT, np.uint8)
    strip_c = dict(strip, flags=flags_c)
    r, _ = classify(square(0, 0), 20.0, 0.0, strip_c, opts)
    check("切り抜き(cut)の所の建物は、既定では省く", r == "cut")
    r, rec = classify(square(0, 0), 20.0, 0.0, strip_c, dict(opts, allow_cut=True))
    check("allow_cut なら、床(高さ 0)の上に置く", r == "kept" and abs(rec[2]) < 1e-6)
    # 片 1(中心 (4500, 13000)、軸方向 0)の中で、北 1 km・西 800 m の建物の軸方向の位置 = −1000 m、θ > 0
    fr1 = fr[1]
    pt_e, pt_n = fr1["lx"] - 800.0, fr1["ly"] + 1000.0
    sq = np.array([(pt_e - 10, pt_n - 10), (pt_e + 10, pt_n - 10), (pt_e + 10, pt_n + 10), (pt_e - 10, pt_n + 10)])
    r, rec = classify(sq, 20.0, 0.0, strip, opts, fr1)
    check("片 1 の建物: a = −1000 m + 片の中心(0)、θ > 0", r == "kept" and abs(rec[0] + 1000.0) < 1.0 and rec[1] > 0.0)
    # GML の読み
    gml = ("<bldg:Building gml:id='x'><bldg:measuredHeight uom='m'>12.5</bldg:measuredHeight>"
           "<bldg:lod0RoofEdge><gml:MultiSurface><gml:posList>35.0 139.0 0 35.0 139.001 0 35.001 139.001 0 35.001 139.0 0 35.0 139.0 0</gml:posList>"
           "</gml:MultiSurface></bldg:lod0RoofEdge><bldg:lod1Solid><gml:posList>35.0 139.0 500 35.0 139.001 512.5</gml:posList></bldg:lod1Solid>"
           "</bldg:Building>")
    got = parse_buildings(gml)
    check("parse_buildings: 足跡 4 点・高さ 12.5・足元 500", len(got) == 1 and got[0][0].shape == (4, 2) and got[0][1] == 12.5 and got[0][2] == 500.0)
    got = parse_buildings("<bldg:Building gml:id='y'><bldg:lod0RoofEdge><gml:posList>1 2 0 3 4 0</gml:posList></bldg:lod0RoofEdge></bldg:Building>")
    got_fp = parse_buildings("<bldg:Building gml:id='f'><bldg:lod0FootPrint><gml:posList>35.0 139.0 0 35.0 139.001 0 35.001 139.001 0 35.001 139.0 0 35.0 139.0 0</gml:posList></bldg:lod0FootPrint></bldg:Building>")
    check("lod0RoofEdge が無ければ、lod0FootPrint の足跡を読む", len(got_fp) == 1 and got_fp[0][0] is not None and len(got_fp[0][0]) == 4)
    check("parse_buildings: 足跡が短い建物は足跡 None・高さ NaN", len(got) == 1 and got[0][0] is None and math.isnan(got[0][1]))
    # 標高込みの measuredHeight(早島町): 底 100 m・lod1Solid の高さ 6 m・measuredHeight 106 m の建物が 25 棟 → 高さを 6 m に直す。普通のファイルは直さない
    def _bld(i, mh, z0, zh):
        return ("<bldg:Building gml:id='b%d'><bldg:measuredHeight uom='m'>%s</bldg:measuredHeight><bldg:lod0RoofEdge><gml:posList>35.0 139.0 0 35.0 139.001 0 35.001 139.001 0 35.001 139.0 0 35.0 139.0 0</gml:posList></bldg:lod0RoofEdge>"
                "<bldg:lod1Solid><gml:posList>35.0 139.0 %s 35.0 139.001 %s</gml:posList></bldg:lod1Solid></bldg:Building>" % (i, mh, z0, z0 + zh))
    elev = "".join(_bld(i, 106.0, 100.0, 6.0) for i in range(25))
    plain = "".join(_bld(i, 6.0, 100.0, 6.0) for i in range(25))
    check("標高込みの GML は、高さを lod1Solid の高さ(6 m)に直す", all(abs(b[1] - 6.0) < 1e-6 for b in parse_buildings(elev)))
    check("標高込みの判定を切ると、直さない(106 m のまま)", all(abs(b[1] - 106.0) < 1e-6 for b in parse_buildings(elev, fix_elevation=False)))
    check("普通の GML は直さない", all(abs(b[1] - 6.0) < 1e-6 for b in parse_buildings(plain)))
    check("1 棟だけの呼び出しは、標本が足りず直さない", abs(parse_buildings(_bld(0, 106.0, 100.0, 6.0))[0][1] - 106.0) < 1e-6)
    check("底が 0 m に近い建物は、標高込みの判定の標本にしない", abs(parse_buildings("".join(_bld(i, 6.0, 0.0, 6.0) for i in range(25)))[0][1] - 6.0) < 1e-6)
    # 出力先の防止策
    try:
        check_outside_git(os.path.dirname(os.path.abspath(__file__)))
        check("リポジトリの内側は止まる", False)
    except SystemExit:
        check("リポジトリの内側は止まる", True)
    return fails


def main():
    """Command line entry point (see the module docstring for usage)."""
    argv = sys.argv[1:]
    if argv and argv[0] == "--self-test":
        sys.exit(1 if self_test() else 0)
    force = "--force" in argv
    allow_cut = "--allow-cut" in argv
    argv = [a for a in argv if a not in ("--force", "--allow-cut")]
    force_ids = set()
    if "--force-include" in argv:                          # 足切りの例外: picks.json(建物の gml:id の配列、または {id, name} の配列)
        k = argv.index("--force-include")
        if k + 1 >= len(argv):
            sys.exit("--force-include の値が無い")
        for x in json.load(open(os.path.expanduser(argv[k + 1]), encoding="utf-8")):
            force_ids.add(x["id"] if isinstance(x, dict) else x)
        del argv[k:k + 2]
    opts_in = {"--max-spread": "2", "--min-side": "6", "--min-height": "6"}
    pos = []
    i = 0
    while i < len(argv):
        if argv[i] in opts_in:
            if i + 1 >= len(argv):
                sys.exit("%s の値が無い" % argv[i])
            opts_in[argv[i]] = argv[i + 1]
            i += 2
        elif argv[i].startswith("--"):
            sys.exit("未知のオプション: %s\n%s" % (argv[i], __doc__))
        else:
            pos.append(argv[i])
            i += 1
    if len(pos) < 4:
        sys.exit(__doc__)
    grid_dir, strip_dir, gml_dir, out_dir = [os.path.expanduser(p).rstrip("/") for p in pos[:4]]
    try:
        opts = {"max_spread": float(opts_in["--max-spread"]), "min_side": float(opts_in["--min-side"]), "min_height": float(opts_in["--min-height"]), "allow_cut": allow_cut,
                "force_ids": sorted(force_ids)}
    except ValueError as e:
        sys.exit("オプションの値が数値でない: %s" % e)
    check_outside_git(out_dir)
    if os.path.exists(out_dir) and os.listdir(out_dir) and not force:
        sys.exit("出力先が空でない: %s (上書きするなら --force)" % out_dir)
    if os.path.exists(out_dir) and os.listdir(out_dir) and not {"meta.json", "buildings.npy"} <= set(os.listdir(out_dir)):
        sys.exit("出力先が、このツールの出力に見えない(meta.json と buildings.npy が無い)ので、--force でも消さない: %s" % out_dir)
    files = sorted(glob.glob(os.path.join(gml_dir, "*_bldg_*.gml")))
    if not files:
        sys.exit("建物の GML が無い: %s" % gml_dir)
    strip = load_strip(strip_dir, grid_dir)
    print("建物 GML %d ファイル、帯 向き %.1f°、高度 0 = 標高 %.1f m" % (len(files), strip["bearing"], strip["zero"]), flush=True)
    recs, omitted, counts, total = run(strip, files, opts)
    elevated = opts.get("elevated_files") or []
    if elevated:
        print("measuredHeight が標高込みの GML %d ファイル(高さは lod1Solid の高さで代えた): %s ..." % (len(elevated), ", ".join(elevated[:3])))
    print("建物 %d 棟 → 置く %d 棟" % (total, counts["kept"]))
    for r in REASONS[1:]:
        print("  省く %-8s %d" % (r, counts[r]))
    tmp = out_dir + ".tmp"
    shutil.rmtree(tmp, ignore_errors=True)
    os.makedirs(tmp)
    table = recs.astype(np.float32)
    np.save(os.path.join(tmp, "buildings.npy"), table)
    with open(os.path.join(tmp, "buildings.json"), "w", encoding="utf-8") as f:       # Godot が、帯と合っているかを確かめる(帯の作り直しで古い建物を読まないため)
        sm = strip["strip_meta"]
        side = {"bearing_deg": sm["bearing_deg"], "k_m": sm["k_m"], "zero_elevation_m": sm["zero_elevation_m"], "count": int(len(recs)),
                "terrain_mapping": sm.get("terrain_mapping", "plane")}
        if "segments" in sm:                                    # 区間つきの帯(strip_segments.py): 区間の中心・向き・長さ
            side["segments"] = sm["segments"]
        elif "pieces" in sm:                                    # 片ごとの帯: 中心の代わりに、片の位置
            side["pieces"] = sm["pieces"]
        else:
            side["strip_center_grid_m"] = sm["strip_center_grid_m"]
        json.dump(side, f, allow_nan=False)
    table.astype('<f4').tofile(os.path.join(tmp, "buildings.f32"))       # Godot 用の生の配列(1 棟 9 個)
    np.save(os.path.join(tmp, "omitted.npy"), omitted)
    stats = {}
    if len(recs):
        stats = {"height_m": [float(recs[:, 5].min()), float(np.median(recs[:, 5])), float(recs[:, 5].max())],
                 "footprint_w_m_median": float(np.median(recs[:, 3])), "footprint_d_m_median": float(np.median(recs[:, 4])),
                 "floor_h_m_max": float(recs[:, 2].max()), "spread_m_p95": float(np.percentile(recs[:, 8], 95)),
                 "a_range_km": [float(recs[:, 0].min() / 1000), float(recs[:, 0].max() / 1000)]}
    meta = {
        "columns": ["a_m", "theta_deg", "floor_h_m", "width_m", "depth_m", "height_m", "yaw_deg", "source_index", "spread_m"], "count": int(len(recs)),
        "model": "足跡(lod0RoofEdge)の最小面積の長方形 + measuredHeight の高さの箱。底は帯の高さの表(strip_cut.py)から。箱は鉛直(放射方向)",
        "yaw": "width の辺が軸方向となす角(−90〜90°)。スピンワード側へ回るのが正", "params": {k: v for k, v in opts.items() if k not in ("force_ids", "elevated_files")}, "force_include_count": len(opts.get("force_ids") or ()), "total": total,
        "height_from_solid_files": len(opts.get("elevated_files") or ()),
        "counts": counts, "stats": stats, "strip": os.path.abspath(strip_dir), "source_gml": os.path.abspath(gml_dir),
        "retrieved": datetime.datetime.now().astimezone().isoformat(timespec="seconds"),
        "tool": "tools/plateau/bldg_to_strip.py (git %s)" % _tool_version(),
        "license_note": LICENSE_NOTE.replace("地形モデル(LOD1、TIN)を格子に変換して作成した", "建築物モデル(LOD0/LOD1)を箱に変換して作成した"),
    }
    if not (strip.get("strip_meta", {}).get("sources")):
        print("警告: 帯の meta.json に sources が無い(古い帯)。出典が空になる。tools/plateau/migrate_public_meta.py で帯を直してから作ること")
    public_meta.write_meta(tmp, meta, {**(strip.get("strip_meta", {}).get("sources") or {}), "tool": meta["tool"]})      # 同梱する meta.json(出典は帯のものを引き継ぐ)と、開発用の meta_dev.json
    if os.path.exists(out_dir):
        shutil.rmtree(out_dir)
    os.replace(tmp, out_dir)
    print("保存:", out_dir)


if __name__ == "__main__":
    main()
