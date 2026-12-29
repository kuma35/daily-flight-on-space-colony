#!/usr/bin/env python3
"""Paste World Gacha terrain into a land (a derived land in the library).

JP: ワールドガチャ(https://oyasumi-gamedev.com/tools/worldgacha/)の書き出し(高さの 16-bit PNG + 地図の GeoJSON)を、
既存の陸の「地形が無い所・高さ 0 の所」へ貼った、**派生の陸**を、ライブラリ `user://terrain_library/<新しい名前>/` に作る(2026-12-20。`SPECS/worldgacha.md`)。
元の陸は変えない。ゲームで使うときは、`python3 tools/city.py assign <新しい名前> <セクタ>`(いつでも取り替えられる)。

使い方(`.venv` で。`bash tools.sh python3 tools/gacha/gacha.py ...`。普通は `python3 tools/city.py <都市> gacha`):
    gacha.py import <名前> <map.geojson> <height.png>     書き出しを `user://gacha_sources/<名前>/` に取り込む(標高の範囲は、GeoJSON のヘッダとファイル名 h30.9-155.9m の両方で検査)
    gacha.py make <計画.json | 計画の名前> [--force]       計画(`tools/gacha/plans/<元>_gacha_<名前>.json`)どおりに、貼り付けを番号順に貼って、ライブラリに作る
    gacha.py check <新しい陸>                              出来上がりの検査(大きさ・建物・出典)
    gacha.py plan [<計画の名前>] [--base 元の陸] [--name 名前] [--port N] [--no-browser]
                                                          地図のページ(右に設定ペイン)を開いて、複数のガチャ地形の位置・向き・切り抜きを決める(保存すると計画の JSON。「保存して貼る」で make まで)。
                                                          計画の名前があれば、それを開く。無ければ --base から新しい計画(名前 = --name、省けば g1, g2, …)。新しい陸 = <元>_gacha_<名前>
    gacha.py list                                         取り込んだ書き出しと、計画・派生の陸の一覧
    gacha.py --self-test

計画(JSON。v2。旧い 1 つ分の形も読める):
    {"version": 2, "base": "okutama2", "name": "g1", "as": "okutama2_gacha_g1",
     "pastes": [                                                番号 1, 2, … = 並び順。先の番号が優先(後のものは、先に貼ったセルに貼れない)
       {"gacha": "danchi",                                      取り込んだ書き出しの名前
        "place": {"a_m": 5000, "s_m": 0, "bearing_deg": 90},    貼る位置(切り抜きの中心 → 陸の軸方向 a(m。x)・円周方向 s(m。セクタの中心から。スピンワードが正))と、軸方向がガチャの地図のどちらを向くか(方位。北 0°・東 90°。右 = スピンワード。鏡像にならない)
        "crop": {"x": [-1000, 1000], "y": [-1000, 1000]},      切り抜く範囲(ガチャの座標。東 x・北 y。m。中心が原点)。最大 ±2000(4 km。サイトは 10 km まで)
        "base_m": "auto", "feather_m": 300,                     高さの基準(床 = この標高。auto = 切り抜きの中の最低)・縁を 0 へ下げる幅(m)
        "paste": "free_or_zero",                                貼る所: free = 地形が無い所だけ / free_or_zero = 加えて、高さ 0 の所(湖・川を除く)
        "ponds": true, "rivers": false}],                       池(湖のフラグ)・川(川のフラグ)を足すか
     "ground_paint": true,                                       地面の写真(photo.webp)に、道路・線路・田・森・公園などを描くか
     "buildings": {"mode": "city", "max_count": 3000}}           建物の足切り: city = 元の陸の設定(city.py と同様)/ all = 全部出す(斜面の許容は 15 m)/ custom(+ min_side, min_height, max_spread)。max_count は貼り付けごと

地形の貼り付け方は、円筒に沿わせる(標高 − 基準 = 床からの高さ。倉敷の cylinder と同じ)。**ゲームの形式(height.f32 / flags.u8 / buildings.f32 / photo.webp / meta.json)は変えない**。
"""
import datetime
import hashlib
import json
import math
import os
import re
import shutil
import sys
import tempfile

import numpy as np
from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "plateau"))
sys.path.insert(0, HERE)                                   # python -I(city.py が使う)でも、planner を読めるように
import paths  # noqa: E402
from strip_cut import drop_ends  # noqa: E402

R = 3000.0                                  # コロニーの半径(m)
FLAG_COVERED, FLAG_CUT, FLAG_LAKE, FLAG_RIVER = 1, 2, 4, 8
PLANS = os.path.join(HERE, "plans")
STRIDE = 9                                  # buildings.f32 の 1 棟の値の数
GENERATOR = "World Gacha (oyasumi-gamedev.com)"   # ワールドガチャの GeoJSON のヘッダ worldgacha.generator


class GachaError(Exception):
    """A user-facing error (JP: 利用者に見せる失敗)."""


def sources_dir(name=None):
    """Return the folder of imported exports (JP: 取り込んだ書き出しの置き場)."""
    d = os.path.join(paths.user_dir(), "gacha_sources")
    return os.path.join(d, name) if name else d


def library_dir(name):
    """Return the library folder of a land (JP: ライブラリの陸のフォルダ)."""
    return os.path.join(paths.user_dir(), "terrain_library", name)


def _check_name(name):
    if not re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9_\-]*", name or ""):
        raise GachaError("名前は英数字・_・- だけ: %r" % name)


def foreign_warning(generator):
    """Return a warning for data not made by World Gacha, or "" (JP: ワールドガチャ以外のデータなら警告文。取り込みは止めない)."""
    if generator == GENERATOR:
        return ""
    return ("警告: ワールドガチャのデータではありません(generator = %r)。取り込みはできます。自分で遊ぶのは問題ありません。"
            "公開・配布(push・Release)には、ライセンス・許諾を確認できるまで入れないでください" % generator)


def source_entry(name, info, now):
    """Make the meta.json source record of a pasted export (JP: 貼った書き出しの出典の記録)."""
    e = {"name": name, "generator": info.get("generator"), "region": info.get("region"), "seed": info.get("seed"), "size_m": info.get("size_m"),
         "sha256_png": info.get("sha256_png"), "sha256_geojson": info.get("sha256_geojson"), "pasted_at": now}
    if foreign_warning(info.get("generator")):
        e.update(tool="不明(ワールドガチャ以外)", license_unconfirmed=True, note="ライセンス・許諾は未確認。公開・配布しない")
    else:
        e.update(tool="ワールドガチャ(MIYADAIKU)", url="https://oyasumi-gamedev.com/tools/worldgacha/", note="架空の地形・街(外部の地図データは使っていない。クレジットは任意)")
    return e


# --- 取り込み ------------------------------------------------------------------------------------------------

def cmd_import(name, geojson, png):
    """Copy an export into the sources folder and record its elevation range (JP: 書き出しを取り込み、標高の範囲を記録する)."""
    _check_name(name)
    with open(geojson, encoding="utf-8") as f:
        gj = json.load(f)
    head = gj.get("worldgacha") or {}
    rng = head.get("elevation_m") or {}
    lo, hi = rng.get("min"), rng.get("max")
    m = re.search(r"h(-?[\d.]+)-(-?[\d.]+)m", os.path.basename(png))
    if lo is None or hi is None:
        if not m:
            raise GachaError("標高の範囲が分からない(GeoJSON のヘッダ worldgacha.elevation_m も、PNG のファイル名 h<最小>-<最大>m も無い)")
        lo, hi = float(m.group(1)), float(m.group(2))
    elif m and (abs(float(m.group(1)) - lo) > 0.11 or abs(float(m.group(2)) - hi) > 0.11):
        raise GachaError("GeoJSON(標高 %.1f〜%.1f m)と PNG のファイル名(%s〜%s m)の標高の範囲が合わない。別の生成(シード・大きさ)の組み合わせではないか" % (lo, hi, m.group(1), m.group(2)))
    im = Image.open(png)
    if im.mode not in ("I;16", "I"):
        raise GachaError("高さの PNG が 16-bit グレースケールでない(mode=%s)" % im.mode)
    if im.size[0] != im.size[1]:
        raise GachaError("高さの PNG が正方形でない(%dx%d)" % im.size)
    size_m = float(head.get("size_m") or (gj.get("bbox") or [-2000, 0, 2000, 0])[2] * 2)
    bb = gj.get("bbox")
    if bb and head.get("size_m") and abs((bb[2] - bb[0]) - size_m) > 0.01 * size_m:
        raise GachaError("GeoJSON の bbox の幅(%.0f m)と size_m(%.0f m)が合わない" % (bb[2] - bb[0], size_m))
    dest = sources_dir(name)
    os.makedirs(dest, exist_ok=True)
    shutil.copy2(geojson, os.path.join(dest, "map.geojson"))
    shutil.copy2(png, os.path.join(dest, "height.png"))
    info = {"name": name, "seed": head.get("seed"), "region": head.get("region"), "size_m": size_m, "elev_min_m": float(lo), "elev_max_m": float(hi),
            "png_size": list(im.size), "features": len(gj.get("features", [])), "generator": head.get("generator"),
            "sha256_geojson": _sha(geojson), "sha256_png": _sha(png), "imported": datetime.datetime.now().astimezone().isoformat(timespec="seconds")}
    with open(os.path.join(dest, "source.json"), "w", encoding="utf-8") as f:
        json.dump(info, f, ensure_ascii=False, indent=1)
        f.write("\n")
    print("取り込んだ: %s(地域 %s・シード %s・%.0f m 四方・標高 %.1f〜%.1f m・PNG %dx%d・地物 %d)" % (
        dest, info["region"], info["seed"], size_m, lo, hi, im.size[0], im.size[1], info["features"]))
    if foreign_warning(info["generator"]):
        print(foreign_warning(info["generator"]))


def _sha(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


class Gacha:
    """An imported export: the height grid (m, north up) and the map features (JP: 取り込んだ書き出し)."""

    def __init__(self, elev, size_m, features):
        self.elev = np.asarray(elev, dtype=np.float64)       # (行 = 北から南, 列 = 西から東)。格子点(端の点が ±size/2)
        self.size_m = float(size_m)
        self.features = features
        self.n = self.elev.shape[0]

    @classmethod
    def load(cls, name):
        d = sources_dir(name)
        sp = os.path.join(d, "source.json")
        if not os.path.exists(sp):
            raise GachaError("取り込んでいない: %s(gacha.py import)" % name)
        with open(sp, encoding="utf-8") as f:
            info = json.load(f)
        raw = np.array(Image.open(os.path.join(d, "height.png"))).astype(np.float64)
        elev = info["elev_min_m"] + raw / 65535.0 * (info["elev_max_m"] - info["elev_min_m"])
        with open(os.path.join(d, "map.geojson"), encoding="utf-8") as f:
            feats = json.load(f).get("features", [])
        g = cls(elev, info["size_m"], feats)
        g.info = info
        return g

    def sample(self, x, y):
        """Bilinear height (m) at (x east, y north) (JP: 標高(m)を双一次補間で取る。範囲外は端の値)."""
        step = self.size_m / (self.n - 1)
        col = np.clip((np.asarray(x) + self.size_m / 2) / step, 0, self.n - 1)
        row = np.clip((self.size_m / 2 - np.asarray(y)) / step, 0, self.n - 1)
        r0 = np.minimum(np.floor(row).astype(int), self.n - 2)
        c0 = np.minimum(np.floor(col).astype(int), self.n - 2)
        fr, fc = row - r0, col - c0
        e = self.elev
        return (e[r0, c0] * (1 - fr) * (1 - fc) + e[r0, c0 + 1] * (1 - fr) * fc + e[r0 + 1, c0] * fr * (1 - fc) + e[r0 + 1, c0 + 1] * fr * fc)


# --- 合成 ----------------------------------------------------------------------------------------------------

def default_plan(plan):
    """Fill the defaults of a plan (JP: 計画の既定値を埋める)."""
    p = json.loads(json.dumps(plan))
    p.setdefault("place", {})
    p["place"].setdefault("a_m", 0.0)
    p["place"].setdefault("s_m", 0.0)
    p["place"].setdefault("bearing_deg", 90.0)
    p.setdefault("crop", {"x": [-1000, 1000], "y": [-1000, 1000]})
    p.setdefault("base_m", "auto")
    p.setdefault("feather_m", 300.0)
    p.setdefault("paste", "free_or_zero")
    p.setdefault("ponds", True)
    p.setdefault("rivers", False)
    p.setdefault("ground_paint", True)
    b = p.setdefault("buildings", {})
    b.setdefault("min_side", 4.0)
    b.setdefault("min_height", 3.0)
    b.setdefault("max_spread", 2.5)
    b.setdefault("max_count", 3000)
    if p["paste"] not in ("free", "free_or_zero"):
        raise GachaError("paste は free か free_or_zero")
    return p


class Frame:
    """Gacha (x east, y north) <-> land (a, s): the axis points to the bearing b (clockwise from north), s is to its right (spinward).

    JP: ガチャの座標(東 x・北 y)と、陸の (軸方向 a, 円周方向 s) の変換。軸方向がガチャの方位 b(北 0°・東 90°)を向き、右(スピンワード)が s の正。
    a = a0 + dx sin b + dy cos b、s = s0 + dx cos b − dy sin b(dx, dy = 切り抜きの中心から)。b = 90° で、東が軸方向・北が左(s の負) = 地図が普通の向きに見える。鏡像にならない(SPECS/terrain-design.md の「右 = スピンワード」)。
    """

    def __init__(self, plan):
        c = plan["crop"]
        self.cx, self.cy = 0.5 * (c["x"][0] + c["x"][1]), 0.5 * (c["y"][0] + c["y"][1])
        self.a0, self.s0 = float(plan["place"]["a_m"]), float(plan["place"]["s_m"])
        b = math.radians(float(plan["place"]["bearing_deg"]))
        self.cb, self.sb = math.cos(b), math.sin(b)

    def to_land(self, x, y):
        dx, dy = np.asarray(x) - self.cx, np.asarray(y) - self.cy
        return self.a0 + self.sb * dx + self.cb * dy, self.s0 + self.cb * dx - self.sb * dy

    def to_gacha(self, a, s):
        da, ds = np.asarray(a) - self.a0, np.asarray(s) - self.s0
        return self.cx + self.sb * da + self.cb * ds, self.cy + self.cb * da - self.sb * ds


def _smooth(t):
    t = np.clip(t, 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def compose(base_h, base_f, meta, gacha, plan, base_has_lod2=False, base_buildings=None, locked=None):
    """Paste the gacha terrain into the height / flags tables; return (height, flags, mask, new buildings, base buildings kept, info).

    JP: 高さの表(軸方向, 角度)・flags に、ガチャの地形を貼る。mask = 貼ったセル。locked = 先の貼り付けのセル(貼らない)。建物は、貼った範囲の中の元の建物を外し(元に LOD2 があれば外さない)、ガチャの建物を足す。
    """
    plan = default_plan(plan)
    na, nt = base_h.shape
    cell = float(meta.get("cell_m", 10.0))
    fr = Frame(plan)
    h = base_h.astype(np.float32).copy()
    fl = base_f.copy()
    # 窓(貼る範囲を囲む、陸のセルの長方形)を求める
    cx_ = plan["crop"]["x"]
    cy_ = plan["crop"]["y"]
    corners = [(x, y) for x in cx_ for y in cy_]
    ca, cs_ = fr.to_land(np.array([c[0] for c in corners]), np.array([c[1] for c in corners]))
    ang0 = float(meta.get("angle_range_deg", [-30.0, 30.0])[0])
    ax0 = float(meta.get("axial_range_m", [-15000.0, 15000.0])[0])
    dang = (float(meta.get("angle_range_deg", [-30.0, 30.0])[1]) - ang0) / nt            # 度 / セル
    s_of_j = lambda j: R * np.radians(ang0 + (np.asarray(j) + 0.5) * dang)        # noqa: E731 セル j の中心の円周方向 s(m)
    i_lo = max(0, int(math.floor((ca.min() - ax0) / cell)) - 1)
    i_hi = min(na - 1, int(math.ceil((ca.max() - ax0) / cell)) + 1)
    s_all = s_of_j(np.arange(nt))
    j_idx = np.nonzero((s_all >= cs_.min() - cell) & (s_all <= cs_.max() + cell))[0]
    if i_hi < i_lo or len(j_idx) == 0:
        raise GachaError("貼る範囲が、陸の外(軸方向 %.0f〜%.0f m・円周方向 %.0f〜%.0f m)" % (ca.min(), ca.max(), cs_.min(), cs_.max()))
    j_lo, j_hi = int(j_idx.min()), int(j_idx.max())
    ii = np.arange(i_lo, i_hi + 1)
    jj = np.arange(j_lo, j_hi + 1)
    A = (ax0 + (ii + 0.5) * cell)[:, None] * np.ones((1, len(jj)))
    S = np.ones((len(ii), 1)) * s_all[jj][None, :]
    X, Y = fr.to_gacha(A, S)
    d_edge = np.minimum.reduce([X - cx_[0], cx_[1] - X, Y - cy_[0], cy_[1] - Y])
    inside = d_edge > 0.0
    half = gacha.size_m / 2
    inside &= (np.abs(X) <= half) & (np.abs(Y) <= half)                   # 書き出しの範囲の外は貼らない
    bf = base_f[i_lo:i_hi + 1, j_lo:j_hi + 1]
    bh = base_h[i_lo:i_hi + 1, j_lo:j_hi + 1]
    free = (bf & FLAG_COVERED) == 0
    if plan["paste"] == "free_or_zero":
        free |= ((bf & (FLAG_LAKE | FLAG_RIVER)) == 0) & (bh < 0.5)
    if locked is not None:                                                    # 先の貼り付けのセルには貼らない(先の番号が優先)
        free &= ~locked[i_lo:i_hi + 1, j_lo:j_hi + 1]
    mask = inside & free
    elev = gacha.sample(X, Y)
    if plan["base_m"] == "auto":
        if not inside.any():
            raise GachaError("貼る範囲が、書き出しの範囲の外")
        base = float(elev[inside].min())
    else:
        base = float(plan["base_m"])
    feather = max(float(plan["feather_m"]), 1e-6)
    w = _smooth(d_edge / feather)
    newh = np.maximum(elev - base, 0.0) * w
    newf = np.full(newh.shape, FLAG_COVERED, dtype=np.uint8)
    # 池・川(ガチャの GeoJSON のポリゴン・線を、窓のセルへ描く)
    shape = (len(jj), len(ii))                     # 画像は (幅 = 軸方向, 高さ = 円周方向)

    def to_px(pts):
        a, s = fr.to_land(np.array([p[0] for p in pts]), np.array([p[1] for p in pts]))
        return [(float((aa - ax0) / cell - 0.5 - i_lo), float((ss / R - math.radians(ang0)) / math.radians(dang) - 0.5 - j_lo)) for aa, ss in zip(a, s)]
    pond_cells = np.zeros(newh.shape, bool)
    river_cells = np.zeros(newh.shape, bool)
    n_pond = n_river = 0
    for f in gacha.features:
        p = (f.get("properties") or {})
        g = (f.get("geometry") or {})
        if plan["ponds"] and p.get("kind") == "pond" and g.get("type") == "Polygon":
            im = Image.new("L", (shape[1], shape[0]), 0)
            ImageDraw.Draw(im).polygon(to_px(g["coordinates"][0]), fill=1)
            m = np.array(im).T.astype(bool)
            if m.any():
                pond_cells |= m
                n_pond += 1
                lvl = float(elev[m].min())
                newh[m] = max(lvl - base, 0.0)
        elif plan["rivers"] and p.get("layer") == "river" and g.get("type") == "LineString":
            im = Image.new("L", (shape[1], shape[0]), 0)
            wpx = max(1, int(round(float(p.get("width", 10.0)) / cell)))
            ImageDraw.Draw(im).line(to_px([c[:2] for c in g["coordinates"]]), fill=1, width=wpx)
            m = np.array(im).T.astype(bool)
            if m.any():
                river_cells |= m
                n_river += 1
    newf[pond_cells] |= FLAG_LAKE
    newf[river_cells & ~pond_cells] |= FLAG_RIVER
    sub_h = h[i_lo:i_hi + 1, j_lo:j_hi + 1]
    sub_f = fl[i_lo:i_hi + 1, j_lo:j_hi + 1]
    sub_h[mask] = newh[mask].astype(np.float32)
    sub_f[mask] = newf[mask]
    full_mask = np.zeros(base_h.shape, bool)
    full_mask[i_lo:i_hi + 1, j_lo:j_hi + 1] = mask
    info = {"base_m": base, "cells": int(mask.sum()), "pond_polygons": n_pond, "river_lines": n_river, "window": [i_lo, i_hi, j_lo, j_hi]}
    new_b, kept, binfo = _buildings(gacha, plan, fr, h, fl, full_mask, meta, ax0, ang0, dang, base_buildings, base_has_lod2)
    info.update(binfo)
    return h, fl, full_mask, new_b, kept, info


def _buildings(gacha, plan, fr, h, fl, mask, meta, ax0, ang0, dang, base_buildings, base_has_lod2):
    """Make the building rows (JP: ガチャの建物の行を作る。最小面積の長方形 + 高さの箱)."""
    import bldg_to_strip
    opt = plan["buildings"]
    na, nt = h.shape
    cell = float(meta.get("cell_m", 10.0))
    cx_, cy_ = plan["crop"]["x"], plan["crop"]["y"]

    def cell_of(a, s):
        i = int(np.clip(math.floor((a - ax0) / cell), 0, na - 1))
        j = int(np.clip(math.floor((math.degrees(s / R) - ang0) / dang), 0, nt - 1))
        return i, j
    cands, counts = [], {"small": 0, "outside": 0, "water": 0, "slope": 0, "bad": 0, "notpasted": 0}
    for f in gacha.features:
        p = (f.get("properties") or {})
        g = (f.get("geometry") or {})
        if p.get("layer") != "building" or g.get("type") != "Polygon":
            continue
        fp = np.array(g["coordinates"][0][:-1], dtype=np.float64)
        if len(fp) < 3 or float(p.get("height", 0)) <= 0:
            counts["bad"] += 1
            continue
        c = fp.mean(axis=0)
        if not (cx_[0] < c[0] < cx_[1] and cy_[0] < c[1] < cy_[1]):
            counts["outside"] += 1
            continue
        a, s = fr.to_land(fp[:, 0], fp[:, 1])
        cxx, cyy, w, d, yaw = bldg_to_strip.min_area_rect(np.column_stack([a, s]))
        if w <= 0 or d <= 0:
            counts["bad"] += 1
            continue
        height = float(p["height"])
        if d < opt["min_side"] or height < opt["min_height"]:
            counts["small"] += 1
            continue
        ux, uy = math.cos(yaw), math.sin(yaw)
        pts = [(cxx, cyy)] + [(cxx + sw * w * ux - sd * d * uy, cyy + sw * w * uy + sd * d * ux) for sw in (-0.5, 0.5) for sd in (-0.5, 0.5)]
        cells = [cell_of(pa, ps) for pa, ps in pts]
        if not all(mask[i, j] for i, j in cells):
            counts["notpasted"] += 1
            continue
        if any(fl[i, j] & (FLAG_LAKE | FLAG_RIVER) for i, j in cells):
            counts["water"] += 1
            continue
        hs = [float(h[i, j]) for i, j in cells]
        spread = max(hs) - min(hs)
        if spread > opt["max_spread"]:
            counts["slope"] += 1
            continue
        a_c, s_c = pts[0]
        theta = math.degrees(s_c / R)
        cands.append([a_c, theta, hs[0], w, d, height, bldg_to_strip.fold_yaw(yaw), 0.0, spread])
    rows = np.array(cands, dtype=np.float64).reshape(-1, STRIDE)
    total = len(rows)
    if total > opt["max_count"]:                           # 大きい・高い建物を先に残し、残りは、固定の乱数で間引く
        big = (rows[:, 5] >= 12.0) | (rows[:, 3] * rows[:, 4] >= 150.0)
        keep = list(np.nonzero(big)[0][:opt["max_count"]])
        rest = np.nonzero(~big)[0]
        room = opt["max_count"] - len(keep)
        if room > 0 and len(rest):
            rng = np.random.RandomState(1)
            keep += list(rng.choice(rest, size=min(room, len(rest)), replace=False))
        rows = rows[sorted(keep)]
    # 元の建物: 貼った範囲の中のものを外す(元に LOD2 があれば、行の番号が変わるので外さない)
    kept = base_buildings if base_buildings is not None else np.zeros((0, STRIDE), np.float32)
    removed = 0
    if len(kept) and not base_has_lod2:
        keep_mask = np.ones(len(kept), bool)
        for k, r in enumerate(kept):
            i, j = cell_of(float(r[0]), math.radians(float(r[1])) * R)
            if mask[i, j]:
                keep_mask[k] = False
        removed = int((~keep_mask).sum())
        kept = kept[keep_mask]
    base_n = len(kept)
    rows[:, 7] = 1.0e6 + np.arange(len(rows))              # 元の番号の欄: ガチャの建物の印(元の建物の番号と重ならない)
    return rows.astype(np.float32), kept, {"buildings_candidates": total, "buildings_added": int(len(rows)), "buildings_omitted": counts,
                                           "base_buildings_removed": removed, "base_buildings_kept": base_n,
                                           "base_buildings_not_removed_lod2": bool(base_has_lod2 and len(kept) > 0)}


# --- 計画(v2)・名前 --------------------------------------------------------------------------------------------

PASTE_KEYS = ("gacha", "place", "crop", "base_m", "feather_m", "paste", "ponds", "rivers")
SINK_MAX = 15.0                              # scripts/terrain_buildings.gd の SINK_MAX(これを超える段差の建物は、ゲームが沈められない)
BLDG_DEFAULT = {"max_spread": 15.0, "min_side": 10.0, "min_height": 12.0}          # city.py の DEFAULT_PARAMS["bldg"](設定が読めないときだけ)
BLDG_MODES = ("city", "all", "custom")


def derived_name(base, name):
    """Return the name of the derived land: <base>_gacha_<name> (JP: 派生の陸の名前)."""
    return "%s_gacha_%s" % (base, name)


def next_auto_name(base):
    """Return the first unused g1, g2, ... for the base land (JP: 元の陸ごとに、未使用の g1, g2, … の名前)."""
    n = 1
    while True:
        cand = "g%d" % n
        as_ = derived_name(base, cand)
        if not os.path.exists(os.path.join(PLANS, as_ + ".json")) and not os.path.isdir(library_dir(as_)):
            return cand
        n += 1


def upgrade_plan(plan):
    """Convert a plan to the v2 form (pastes list); an old one-paste plan becomes a v2 with one paste (JP: 旧い計画(1 つ分)を、貼り付けの一覧(v2)に変える)."""
    p = json.loads(json.dumps(plan))
    if "pastes" in p:
        p["version"] = 2
        return p
    base, as_ = p.get("base"), p.get("as")
    v2 = {"version": 2, "base": base, "as": as_, "pastes": [{k: p[k] for k in PASTE_KEYS if k in p}],
          "ground_paint": p.get("ground_paint", True), "buildings": dict({"mode": "custom"}, **(p.get("buildings") or {}))}
    pre = "%s_gacha_" % base
    if as_ and base and as_.startswith(pre):
        v2["name"] = as_[len(pre):]
    else:
        v2["name"] = as_
        v2["legacy"] = True                                  # 旧い名前(_gacha_ を含まない)。名前の検査を免除する
    return v2


def normalize_plan(plan):
    """Fill the defaults of a v2 plan and validate the names (JP: v2 の計画の既定値を埋め、名前を検査する)."""
    p = upgrade_plan(plan)
    for k in ("base", "as"):
        if not p.get(k):
            raise GachaError("計画に %s が無い" % k)
        _check_name(p[k])
    _check_name(p.get("name") or "")
    if "_gacha_" in p["base"]:
        raise GachaError("派生の陸(%s)を、元にはできない(派生の重ねがけをしない。元の陸に、貼り付けを足す)" % p["base"])
    if p["as"] != derived_name(p["base"], p["name"]) and not p.get("legacy"):
        raise GachaError("as は %s(<元>_gacha_<名前>)" % derived_name(p["base"], p["name"]))
    if p["as"] == p["base"]:
        raise GachaError("as は、元の陸(base)と違う名前にする(元は変えない)")
    pastes = []
    for i, ps in enumerate(p["pastes"]):
        if not ps.get("gacha"):
            raise GachaError("貼り付け %d に gacha(書き出しの名前)が無い" % (i + 1))
        _check_name(ps["gacha"])
        d = default_plan(dict(ps))
        pastes.append({k: d[k] for k in PASTE_KEYS})
    p["pastes"] = pastes
    p["ground_paint"] = bool(p.get("ground_paint", True))
    b = p.setdefault("buildings", {})
    b.setdefault("mode", "city")
    if b["mode"] not in BLDG_MODES:
        raise GachaError("buildings.mode は %s のどれか" % "・".join(BLDG_MODES))
    b.setdefault("max_count", 3000)
    if b["mode"] == "custom":
        b.setdefault("min_side", 4.0)
        b.setdefault("min_height", 3.0)
        b.setdefault("max_spread", 2.5)
    else:
        for k in ("min_side", "min_height", "max_spread"):
            b.pop(k, None)
    return p


def _reject_derived(base_dir):
    """Refuse a derived land as the base (JP: 派生の陸(meta に derived_from)を、元にしない。重ねがけをしない)."""
    with open(os.path.join(base_dir, "meta.json"), encoding="utf-8") as f:
        if json.load(f).get("derived_from"):
            raise GachaError("派生の陸(%s)は、元にできない(元の陸に貼り付けを足す)" % os.path.basename(base_dir))


def city_bldg_params(base):
    """Return the building thresholds of the base land's city config (JP: 元の陸の設定(city.py)の、建物の足切り。読めなければ既定)."""
    try:
        sys.path.insert(0, os.path.join(HERE, ".."))
        import city
        b = city.load_config(base)["params"]["bldg"]
        return {k: float(b[k]) for k in ("min_side", "min_height", "max_spread")}
    except Exception:                                        # noqa: BLE001  設定が無い・読めない陸は、既定の値
        return {k: BLDG_DEFAULT[k] for k in ("min_side", "min_height", "max_spread")}


def resolve_bldg(plan):
    """Return the thresholds for the plan's building mode (JP: 建物の足切り(min_side・min_height・max_spread・max_count)を、モードから決める)."""
    b = plan["buildings"]
    if b["mode"] == "city":
        v = city_bldg_params(plan["base"])
    elif b["mode"] == "all":
        v = {"min_side": 0.0, "min_height": 0.0, "max_spread": SINK_MAX}
    else:
        v = {k: float(b[k]) for k in ("min_side", "min_height", "max_spread")}
    v["max_count"] = int(b["max_count"])
    return v


def single_plan(plan, k):
    """Make the one-paste form (what compose takes) of paste k (JP: k 番目の貼り付けを、compose が受ける 1 つ分の形にする)."""
    d = json.loads(json.dumps(plan["pastes"][k]))
    d["ground_paint"] = plan["ground_paint"]
    d["buildings"] = resolve_bldg(plan)
    return default_plan(d)


# --- make / check / list -------------------------------------------------------------------------------------

def load_plan(arg):
    """Read a plan by path or by name (JP: 計画を、パスか名前で読む)."""
    path = arg if os.path.exists(arg) else os.path.join(PLANS, arg if arg.endswith(".json") else arg + ".json")
    if not os.path.exists(path):
        raise GachaError("計画が無い: %s" % arg)
    with open(path, encoding="utf-8") as f:
        return json.load(f), path


def cmd_make(arg, force=False):
    """Make the derived land in the library, pasting every gacha of the plan in order (JP: 計画どおりに、貼り付けを番号順にすべて貼って、ライブラリに作る)."""
    plan_raw, plan_path = load_plan(arg)
    plan = normalize_plan(plan_raw)
    if not plan["pastes"]:
        raise GachaError("貼り付けが 1 つも無い(ページで「足す」)")
    base_dir = library_dir(plan["base"])
    if not os.path.isdir(base_dir):
        raise GachaError("元の陸がライブラリに無い: %s" % base_dir)
    _reject_derived(base_dir)
    dest = library_dir(plan["as"])
    if os.path.exists(dest) and not force:
        raise GachaError("すでにある: %s(作り直すなら --force。古いほうは .bak-日時 へ退避する)" % dest)
    with open(os.path.join(base_dir, "meta.json"), encoding="utf-8") as f:
        meta = json.load(f)
    na, nt = int(meta["axial_cells"]), int(meta["angle_cells"])
    base_h = np.fromfile(os.path.join(base_dir, "height.f32"), dtype="<f4").reshape(na, nt)
    base_f = np.fromfile(os.path.join(base_dir, "flags.u8"), dtype=np.uint8).reshape(na, nt)
    bp = os.path.join(base_dir, "buildings.f32")
    cur_b = np.fromfile(bp, dtype="<f4").reshape(-1, STRIDE) if os.path.exists(bp) else None
    has_lod2 = os.path.isdir(os.path.join(base_dir, "lod2"))
    gachas = {}
    h, fl = base_h, base_f
    locked = np.zeros((na, nt), bool)                          # 先の貼り付けのセル(後の貼り付けは、ここに貼れない。先の番号が優先)
    new_bs, infos, photo_pastes = [], [], []
    for k, ps in enumerate(plan["pastes"]):
        sp = single_plan(plan, k)
        if ps["gacha"] not in gachas:
            gachas[ps["gacha"]] = Gacha.load(ps["gacha"])
        g = gachas[ps["gacha"]]
        h, fl, mask, nb, cur_b, info = compose(h, fl, meta, g, sp, has_lod2, cur_b, locked)
        if mask.sum() == 0:
            raise GachaError("貼り付け %d(%s)の貼れるセルが 0(範囲が、すでに地形のある所・先の貼り付けだけ、または陸の外)" % (k + 1, ps["gacha"]))
        nb = nb.copy()
        nb[:, 7] = 1.0e6 * (k + 1) + np.arange(len(nb))        # 元の番号の欄: ガチャの建物の印(元の建物の番号と重ならない)
        new_bs.append(nb)
        locked |= mask
        info["gacha"] = ps["gacha"]
        infos.append(info)
        photo_pastes.append((mask, g, Frame(sp)))
    kept = cur_b if cur_b is not None else np.zeros((0, STRIDE), np.float32)
    allb = np.vstack([kept.astype(np.float32).reshape(-1, STRIDE)] + new_bs)
    tmp = dest + ".tmp"
    if os.path.exists(tmp):
        shutil.rmtree(tmp)
    shutil.copytree(base_dir, tmp)                           # 元の陸をそのまま複製してから、変えるものだけ書き換える
    try:
        h = drop_ends(np.array(h, dtype=np.float32))
        meta["end_drop"] = True
        h.astype("<f4").tofile(os.path.join(tmp, "height.f32"))
        fl.tofile(os.path.join(tmp, "flags.u8"))
        if len(allb) or os.path.exists(os.path.join(tmp, "buildings.f32")):       # 空でも書く(元の建物を全部外したとき、複製した元の表が残らないように)
            allb.astype("<f4").tofile(os.path.join(tmp, "buildings.f32"))
            bj = os.path.join(tmp, "buildings.json")
            if os.path.exists(bj):
                with open(bj, encoding="utf-8") as f:
                    b = json.load(f)
                b["count"] = int(len(allb))
                with open(bj, "w", encoding="utf-8") as f:
                    json.dump(b, f, ensure_ascii=False)
        paint_counts = _paint_photo(tmp, photo_pastes, fl, h, meta, plan["ground_paint"])
        now = datetime.datetime.now().astimezone().isoformat(timespec="seconds")
        meta.setdefault("sources", {})["worldgacha"] = [source_entry(n, g.info, now) for n, g in gachas.items()]
        for n, g in gachas.items():
            if foreign_warning(g.info.get("generator")):
                print("%s: %s" % (n, foreign_warning(g.info.get("generator"))))
        meta["worldgacha_plan"] = dict(plan, buildings_resolved=resolve_bldg(plan))
        meta["worldgacha_result"] = {"pastes": infos, "ground_painted": paint_counts}
        meta["derived_from"] = plan["base"]
        meta.setdefault("stats", {})["covered_fraction"] = float(((fl & FLAG_COVERED) != 0).mean())
        with open(os.path.join(tmp, "meta.json"), "w", encoding="utf-8") as f:
            json.dump(meta, f, ensure_ascii=False, indent=1)
            f.write("\n")
        if os.path.exists(dest):
            bak = dest + ".bak-" + datetime.datetime.now().strftime("%Y%m%d%H%M%S")
            os.replace(dest, bak)
            print("元の派生の陸を退避: " + bak)
    except BaseException:
        shutil.rmtree(tmp, ignore_errors=True)               # 途中で失敗したら、中途半端な .tmp を残さない
        raise
    os.replace(tmp, dest)
    print("作った: %s(貼り付け %d 個)" % (dest, len(infos)))
    for k, info in enumerate(infos):
        print("  貼り付け %d(%s): 貼ったセル %d(基準の標高 %.1f m)・池 %d・川 %d" % (k + 1, info["gacha"], info["cells"], info["base_m"], info["pond_polygons"], info["river_lines"]))
        print("    建物: 足した %d(候補 %d。省いた %s)・元の建物を外した %d" % (info["buildings_added"], info["buildings_candidates"], info["buildings_omitted"], info["base_buildings_removed"]))
    print("  地面に描いた地物: %s" % (", ".join("%s %d" % kv for kv in sorted(paint_counts.items())) or "なし"))
    print("  建物の足切り: %s" % resolve_bldg(plan))
    if any(i["base_buildings_not_removed_lod2"] for i in infos):
        print("  注意: 元の陸に LOD2 があるので、貼った範囲の元の建物は外していない(行の番号が変わるため)")
    print("  ゲームで使う: python3 tools/city.py assign %s <セクタ>(ゲームを終了してから)" % plan["as"])


COLOR_HEIGHT_MAX = 700.0                     # scripts/terrain_mesh.gd の COLOR_HEIGHT_MAX と同じ
PHOTO_CELL_M = 2.0                           # 写真が無い陸に新しく作る写真の 1 画素(m)
# 面(下から順)。キー = properties の kind(無ければ layer)
AREA_COLORS = [("open", (120, 160, 80)), ("paddy", (150, 175, 90)), ("park", (95, 160, 90)), ("wood", (45, 100, 50)), ("shrineWood", (45, 100, 50)),
               ("school", (150, 150, 140)), ("square", (130, 130, 135)), ("parking", (130, 130, 135)), ("platform", (170, 165, 155)),
               ("approach", (170, 165, 155)), ("cemetery", (110, 125, 100))]
ROAD_COLORS = {"primary": (90, 90, 95), "secondary": (90, 90, 95), "tertiary": (90, 90, 95), "residential": (90, 90, 95), "service": (90, 90, 95),
               "unclassified": (90, 90, 95), "expressway": (90, 90, 95), "track": (150, 130, 100), "footway": (170, 165, 155),
               "pedestrian": (170, 165, 155), "steps": (170, 165, 155)}
ROAD_DEFAULT_WIDTH = {"primary": 12.0, "secondary": 7.0, "tertiary": 6.0, "residential": 4.6, "service": 3.0, "unclassified": 5.0, "expressway": 14.0,
                      "track": 3.0, "footway": 2.0, "pedestrian": 3.0, "steps": 2.0}
RAIL_BALLAST = (120, 110, 100)
RAIL_RAIL = (60, 55, 50)


def _height_color(h):
    """Vertex colour of the terrain by height (same as terrain_mesh.gd _height_color), as uint8 RGB (JP: 地形の頂点色(`terrain_mesh.gd` と同じ式)。h は配列)."""
    t = np.clip(np.asarray(h, dtype=np.float64) / COLOR_HEIGHT_MAX, 0.0, 1.0)[..., None]
    c = [np.array(x) * 255.0 for x in ((0.24, 0.50, 0.27), (0.58, 0.63, 0.31), (0.51, 0.39, 0.27), (0.95, 0.95, 0.95))]
    out = np.where(t < 0.35, c[0] + (c[1] - c[0]) * (t / 0.35), np.where(t < 0.7, c[1] + (c[2] - c[1]) * ((t - 0.35) / 0.35), c[2] + (c[3] - c[2]) * ((t - 0.7) / 0.3)))
    return np.clip(out, 0, 255)


def _paint_photo(dest_dir, pastes, flags, height, meta, paint):
    """Make the photo transparent where terrain was pasted (the vertex colour shows) and paint roads, rails and land use on it.

    JP: 貼ったセルの写真(`photo.webp`)を、透明(α = 0。頂点色 = 既存の地形と同じ)にし、paint なら、ガチャの道路・線路・田・森・公園などを描く(α = 255)。
    pastes = [(mask, gacha, frame), ...](番号順)。写真の読み書きは 1 回(WebP の再圧縮の劣化を避ける)。
    α = 0 の画素の RGB は、その場の頂点色にする(ミップマップの縁に、色の縁取りが出ないように)。湖・川のセルは、α = 0 のまま(頂点色の青)。
    写真が無い陸は、2 m/画素の透明な写真を新しく作る。返り値 = 描いた地物の数(層ごと)。
    """
    p = os.path.join(dest_dir, "photo.webp")
    ax0, ax1 = [float(v) for v in meta.get("axial_range_m", [-15000.0, 15000.0])]
    ang0, ang1 = [float(v) for v in meta.get("angle_range_deg", [-30.0, 30.0])]
    if os.path.exists(p):
        arr = np.array(Image.open(p).convert("RGBA"))
    else:
        s0, s1 = R * math.radians(ang0), R * math.radians(ang1)
        arr = np.zeros((int(round((s1 - s0) / PHOTO_CELL_M)), int(round((ax1 - ax0) / PHOTO_CELL_M)), 4), np.uint8)
    counts = {}
    for mask, gacha, fr in pastes:
        _paint_one(arr, mask, flags, height, meta, gacha, fr, paint, counts)
    Image.fromarray(arr, "RGBA").save(p, "WEBP", quality=80, method=4, exact=True)       # exact: α = 0 の画素の RGB(頂点色)も残す
    return counts


def _paint_one(arr, mask, flags, height, meta, gacha, fr, paint, counts):
    """Paint one paste into the photo array in place (JP: 貼り付け 1 つぶんを、写真の配列へ描く。貼ったセルの窓だけを扱う)."""
    na, nt = mask.shape
    cell = float(meta.get("cell_m", 10.0))
    ax0, ax1 = [float(v) for v in meta.get("axial_range_m", [-15000.0, 15000.0])]
    ang0, ang1 = [float(v) for v in meta.get("angle_range_deg", [-30.0, 30.0])]
    dang = (ang1 - ang0) / nt
    s0, s1 = R * math.radians(ang0), R * math.radians(ang1)
    hgt, wid = arr.shape[0], arr.shape[1]                       # 縦 = 角度、横 = 軸方向
    pa, ps = (ax1 - ax0) / wid, (s1 - s0) / hgt                   # 1 画素(m)
    ii, jj = np.nonzero(mask)
    if len(ii) == 0:
        return
    c0 = max(0, int(math.floor((ax0 + ii.min() * cell - ax0) / pa)))
    c1 = min(wid, int(math.ceil(((ii.max() + 1) * cell) / pa)))
    r0 = max(0, int(math.floor((R * math.radians(ang0 + jj.min() * dang) - s0) / ps)))
    r1 = min(hgt, int(math.ceil((R * math.radians(ang0 + (jj.max() + 1) * dang) - s0) / ps)))
    cols, rows = np.arange(c0, c1), np.arange(r0, r1)
    ia = np.clip(((cols + 0.5) * pa / cell).astype(int), 0, na - 1)                                           # 画素の中心の、10 m セルの番号
    ja = np.clip(np.floor((np.degrees((s0 + (rows + 0.5) * ps) / R) - ang0) / dang).astype(int), 0, nt - 1)
    m = mask[np.ix_(ia, ja)].T                                      # (行, 列)
    water = (flags[np.ix_(ia, ja)].T & (FLAG_LAKE | FLAG_RIVER)) != 0
    ground = _height_color(height[np.ix_(ia, ja)].T)                # (行, 列, 3)
    paint_rgb = np.zeros(ground.shape, np.float64)
    paint_a = np.zeros(m.shape, np.float64)
    if paint:
        SS = 2
        cv = Image.new("RGBA", ((c1 - c0) * SS, (r1 - r0) * SS), (0, 0, 0, 0))
        dr = ImageDraw.Draw(cv)

        def px(coords):
            xs = np.array([c[0] for c in coords], float)
            ys = np.array([c[1] for c in coords], float)
            a, s = fr.to_land(xs, ys)
            return [(float(((aa - ax0) / pa - c0) * SS), float(((ss - s0) / ps - r0) * SS)) for aa, ss in zip(a, s)]

        def count(k):
            counts[k] = counts.get(k, 0) + 1
        polys = {}
        lines = []
        rails = []
        for f in gacha.features:
            pr = (f.get("properties") or {})
            g = (f.get("geometry") or {})
            layer = pr.get("layer")
            if g.get("type") == "Polygon" and layer in ("area", "wood"):
                polys.setdefault(pr.get("kind") or layer, []).append(g["coordinates"][0])
            elif g.get("type") == "LineString" and layer == "road" and pr.get("class") in ROAD_COLORS:
                lines.append((pr["class"], float(pr.get("width") or ROAD_DEFAULT_WIDTH[pr["class"]]), g["coordinates"]))
            elif g.get("type") == "LineString" and (layer == "rail" or pr.get("class") == "rail"):
                rails.append(g["coordinates"])
        for kind, col in AREA_COLORS:                                 # 面は下から
            for ring in polys.get(kind, []):
                dr.polygon(px(ring), fill=col + (255,))
                count(kind)
        order = ["footway", "pedestrian", "steps", "track", "service", "unclassified", "residential", "tertiary", "secondary", "primary", "expressway"]
        for cls in order:                                              # 細い道を下、太い道を上
            for c_, width, coords in lines:
                if c_ == cls:
                    dr.line(px(coords), fill=ROAD_COLORS[cls] + (255,), width=max(1, int(round(width / pa * SS))), joint="curve")
                    count("road:" + cls)
        for coords in rails:
            pts = px(coords)
            dr.line(pts, fill=RAIL_BALLAST + (255,), width=max(1, int(round(5.0 / pa * SS))), joint="curve")
            dr.line(pts, fill=RAIL_RAIL + (255,), width=max(1, int(round(2.0 / pa * SS))), joint="curve")
            count("rail")
        small = np.array(cv.resize((c1 - c0, r1 - r0), Image.LANCZOS)).astype(np.float64)
        paint_rgb, paint_a = small[..., :3], small[..., 3] / 255.0
    paint_a = np.where(water, 0.0, paint_a)
    sub = arr[r0:r1, c0:c1].astype(np.float64)
    rgb = paint_rgb * paint_a[..., None] + ground * (1.0 - paint_a[..., None])      # 描かない所(α = 0)の RGB は、頂点色
    sub[m, :3] = rgb[m]
    sub[m, 3] = (paint_a * 255.0)[m]
    arr[r0:r1, c0:c1] = np.clip(sub + 0.5, 0, 255).astype(np.uint8)


def cmd_check(name):
    """Check a derived land (JP: 派生の陸の検査)."""
    d = library_dir(name)
    ok, ng = [], []

    def expect(msg, cond):
        (ok if cond else ng).append(msg)
    expect("ライブラリにある: %s" % d, os.path.isdir(d))
    if os.path.isdir(d):
        with open(os.path.join(d, "meta.json"), encoding="utf-8") as f:
            meta = json.load(f)
        na, nt = int(meta["axial_cells"]), int(meta["angle_cells"])
        expect("height.f32 の大きさ = %d x %d x 4" % (na, nt), os.path.getsize(os.path.join(d, "height.f32")) == na * nt * 4)
        expect("flags.u8 の大きさ = %d x %d" % (na, nt), os.path.getsize(os.path.join(d, "flags.u8")) == na * nt)
        h = np.fromfile(os.path.join(d, "height.f32"), dtype="<f4")
        expect("高さがすべて有限", bool(np.isfinite(h).all()))
        bp = os.path.join(d, "buildings.f32")
        if os.path.exists(bp):
            sz = os.path.getsize(bp)
            expect("buildings.f32 が 1 棟 %d バイトの倍数" % (STRIDE * 4), sz % (STRIDE * 4) == 0)
            bj = os.path.join(d, "buildings.json")
            if os.path.exists(bj):
                with open(bj, encoding="utf-8") as f:
                    expect("buildings.f32 の棟数 = buildings.json の count", json.load(f).get("count") == sz // (STRIDE * 4))
        pp = os.path.join(d, "photo.webp")
        if os.path.exists(pp):
            w_, h_ = Image.open(pp).size
            want = float(meta.get("length_m", 30000.0)) / (math.radians(float(meta.get("sector_degrees", 60.0))) * float(meta.get("radius_m", R)))
            expect("photo.webp の縦横比 %.2f が地形(%.2f)と合う(誤差 2%% 以内)" % (w_ / h_, want), abs(w_ / h_ / want - 1.0) <= 0.02)
        wg = (meta.get("sources") or {}).get("worldgacha")
        expect("meta.json の sources.worldgacha に出典がある", bool(wg))
        credits = os.path.join(HERE, "..", "..", "CREDITS.md")
        text = open(credits, encoding="utf-8").read() if os.path.exists(credits) else ""
        expect("CREDITS.md に「ワールドガチャ」の行がある", "ワールドガチャ" in text)
    for m in ok:
        print("  OK " + m)
    for m in ng:
        print("  NG " + m)
    print("検査: %s(OK %d、NG %d)" % ("OK" if not ng else "NG", len(ok), len(ng)))
    return 0 if not ng else 1


def cmd_list():
    """List the imports and the derived lands (JP: 取り込んだ書き出しと、派生の陸の一覧)."""
    sd = sources_dir()
    print("取り込んだ書き出し(%s):" % sd)
    for n in sorted(os.listdir(sd)) if os.path.isdir(sd) else []:
        sp = os.path.join(sd, n, "source.json")
        if os.path.exists(sp):
            with open(sp, encoding="utf-8") as f:
                i = json.load(f)
            print("  %-20s 地域 %-10s シード %-10s %4.0f m・標高 %.1f〜%.1f m" % (n, i.get("region"), i.get("seed"), i.get("size_m"), i["elev_min_m"], i["elev_max_m"]))
    print("\n計画(%s)と、派生の陸:" % PLANS)
    for fn in sorted(os.listdir(PLANS)) if os.path.isdir(PLANS) else []:
        if fn.endswith(".json"):
            with open(os.path.join(PLANS, fn), encoding="utf-8") as f:
                p = upgrade_plan(json.load(f))
            made = os.path.isdir(library_dir(p.get("as", "")))
            print("  %-28s 元 %-12s ガチャ %-22s → %s %s" % (fn, p.get("base"), "+".join(x.get("gacha", "?") for x in p["pastes"]), p.get("as"), "(作成済み)" if made else "(未作成)"))


# --- 計画のページ ---------------------------------------------------------------------------------------------

def _colormap(v):
    """Map 0..1 to RGB (green -> brown -> white) (JP: 0〜1 を、緑 → 茶 → 白の色にする)."""
    v = np.clip(v, 0.0, 1.0)[..., None]
    c0, c1, c2 = np.array([40, 120, 60.0]), np.array([150, 115, 70.0]), np.array([245, 245, 245.0])
    return np.where(v < 0.6, c0 + (c1 - c0) * (v / 0.6), c1 + (c2 - c1) * ((v - 0.6) / 0.4))


def base_picture(base_h, base_f, step=2):
    """Picture of the base land (width = axial, height = angle): free = dark, zero-height = blue-grey (JP: 元の陸の絵。地形が無い所 = 暗い灰、高さ 0 の所 = 青灰、地形 = 高さの色、水 = 青)."""
    h = base_h[::step, :]
    f = base_f[::step, :]
    img = np.zeros(h.shape + (3,), np.float64)
    img[:] = (38, 38, 46)                                              # 地形が無い所(貼れる)
    cov = (f & FLAG_COVERED) != 0
    zero = cov & (h < 0.5)
    img[zero] = (66, 70, 96)
    hi = cov & ~zero
    vmax = max(float(h[hi].max()), 1.0) if hi.any() else 1.0
    img[hi] = _colormap(h[hi] / vmax)
    img[(f & (FLAG_LAKE | FLAG_RIVER)) != 0] = (50, 90, 220)
    return Image.fromarray(img.transpose(1, 0, 2).astype(np.uint8), "RGB")


def photo_picture(base_dir, bh, bf, width=7500):
    """JPEG bytes of the base land's aerial photo over the height picture (JP: 元の陸の航空写真(photo.webp)を、高さの絵の上に重ねた JPEG。写真が無ければ None。透明(α = 0)の所は高さの絵が見える)."""
    pp = os.path.join(base_dir, "photo.webp")
    if not os.path.exists(pp):
        return None
    import io as _io
    ph = Image.open(pp).convert("RGBA")
    h = max(1, int(round(width * ph.size[1] / ph.size[0])))
    base = base_picture(bh, bf, 1).resize((width, h), Image.NEAREST).convert("RGBA")
    base.alpha_composite(ph.resize((width, h), Image.LANCZOS))
    buf = _io.BytesIO()
    base.convert("RGB").save(buf, "JPEG", quality=85)
    return buf.getvalue()


def check_plan_factory(ctx_plan, source_names):
    """Return a function that validates a plan sent by the page (JP: ページから来た計画を検査する関数を返す)."""
    def num(v, what):
        if isinstance(v, bool) or not isinstance(v, (int, float)) or not math.isfinite(v):
            raise GachaError("%s が数でない" % what)

    def check(plan):
        if not isinstance(plan, dict):
            raise GachaError("計画が無い")
        for k in ("base", "as", "name"):
            if plan.get(k) != ctx_plan[k]:
                raise GachaError("%s は変えられない(%s)" % (k, ctx_plan[k]))
        if not isinstance(plan.get("pastes"), list) or len(plan["pastes"]) > 12:
            raise GachaError("貼り付けは、12 個まで")
        p = normalize_plan(plan)
        for i, ps in enumerate(p["pastes"]):
            tag = "貼り付け %d: " % (i + 1)
            if ps["gacha"] not in source_names:
                raise GachaError(tag + "取り込んでいない書き出し %s(gacha.py import)" % ps["gacha"])
            for key, val in (("a_m", ps["place"]["a_m"]), ("s_m", ps["place"]["s_m"]), ("bearing_deg", ps["place"]["bearing_deg"]), ("feather_m", ps["feather_m"])):
                num(val, tag + key)
            for ax in ("x", "y"):
                lo, hi = ps["crop"][ax]
                num(lo, tag + ax)
                num(hi, tag + ax)
                if not lo < hi:
                    raise GachaError(tag + "切り抜き %s の最小は最大より小さく" % ax)
            if ps["base_m"] != "auto":
                num(ps["base_m"], tag + "基準の標高")
        for k, v in p["buildings"].items():
            if k != "mode":
                num(v, "建物の %s" % k)
                if v < 0:
                    raise GachaError("建物の %s が 0 以上でない" % k)
        return p
    return check


def source_info(name):
    """Return source.json of an import (JP: 取り込んだ書き出しの source.json)."""
    sp = os.path.join(sources_dir(name), "source.json")
    if not os.path.exists(sp):
        raise GachaError("取り込んでいない: %s(gacha.py import)" % name)
    with open(sp, encoding="utf-8") as f:
        return json.load(f)


def source_picture(name):
    """Colour picture of an import's height (north up), without reading the GeoJSON (JP: 書き出しの高さの絵(GeoJSON は読まない))."""
    info = source_info(name)
    raw = np.array(Image.open(os.path.join(sources_dir(name), "height.png"))).astype(np.float64) / 65535.0
    return Image.fromarray(_colormap(raw).astype(np.uint8), "RGB")


def _src_summary(s):
    """Fields of an import that the page needs (JP: ページに渡す、書き出しの要約)."""
    return {"name": s["name"], "size_m": s["size_m"], "png_size": s["png_size"], "elev_min_m": s["elev_min_m"], "elev_max_m": s["elev_max_m"],
            "region": s.get("region"), "seed": s.get("seed")}


def list_sources():
    """Return the info of every imported export (JP: 取り込んだ書き出しの一覧)."""
    sd = sources_dir()
    out = []
    for n in sorted(os.listdir(sd)) if os.path.isdir(sd) else []:
        if os.path.exists(os.path.join(sd, n, "source.json")):
            out.append(source_info(n))
    return out


def cmd_plan(arg=None, base=None, name=None, gacha_name=None, port=8765, open_browser=True):
    """Open the planning page of a plan (existing, or new for a base land) (JP: 計画のページを開く。既存の計画か、元の陸から新しい計画)."""
    import contextlib
    import io as _io
    import planner
    path = None
    if arg:
        cand = arg if os.path.exists(arg) else os.path.join(PLANS, arg if arg.endswith(".json") else arg + ".json")
        if os.path.exists(cand):
            path = cand
        elif not base:
            raise GachaError("計画が無い: %s(新しく作るなら --base <元の陸>)" % arg)
        elif not name:
            name = arg                                       # 旧い呼び方 `plan <名前> --base …`: 名前として使う
    if path is None:
        if not base:
            raise GachaError("計画の名前か --base <元の陸> が要る")
        _check_name(base)
        if "_gacha_" in base:
            raise GachaError("派生の陸(%s)を、元にはできない" % base)
        name = name or next_auto_name(base)
        _check_name(name)
        path = os.path.join(PLANS, derived_name(base, name) + ".json")
    if os.path.exists(path):
        with open(path, encoding="utf-8") as f:
            plan = json.load(f)
        if base and upgrade_plan(plan)["base"] != base:
            raise GachaError("--base が、保存済みの計画(%s)と違う" % path)
    else:
        plan = {"version": 2, "base": base, "name": name, "as": derived_name(base, name), "pastes": []}
    if gacha_name:                                           # 旧い呼び方の互換: 最初の貼り付けにする
        _check_name(gacha_name)
        if not upgrade_plan(plan)["pastes"]:
            plan = upgrade_plan(plan)
            plan["pastes"].append({"gacha": gacha_name})
    plan = normalize_plan(plan)
    base_dir = library_dir(plan["base"])
    if not os.path.isdir(base_dir):
        raise GachaError("元の陸がライブラリに無い: %s" % base_dir)
    _reject_derived(base_dir)
    with open(os.path.join(base_dir, "meta.json"), encoding="utf-8") as f:
        meta = json.load(f)
    na, nt = int(meta["axial_cells"]), int(meta["angle_cells"])
    bh = np.fromfile(os.path.join(base_dir, "height.f32"), dtype="<f4").reshape(na, nt)
    bf = np.fromfile(os.path.join(base_dir, "flags.u8"), dtype=np.uint8).reshape(na, nt)
    sources = list_sources()
    for ps in plan["pastes"]:
        if ps["gacha"] not in [s["name"] for s in sources]:
            raise GachaError("計画の書き出し %s が、取り込まれていない(gacha.py import)" % ps["gacha"])
    pics = {}
    os.makedirs(PLANS, exist_ok=True)

    def gacha_png(n):
        if n not in pics:
            pics[n] = planner.png_bytes(source_picture(n))
        return pics[n]

    def save(p):
        with open(path, "w", encoding="utf-8") as f:
            json.dump(p, f, ensure_ascii=False, indent=1)
            f.write("\n")
        ctx["plan"] = p                                      # ページを開き直したとき、保存したものを返す
        return path

    def make(p):
        buf = _io.StringIO()
        with contextlib.redirect_stdout(buf):
            cmd_make(path, force=True)
        return buf.getvalue()
    names = {s["name"] for s in sources}
    summaries = [_src_summary(s) for s in sources]
    updir = tempfile.mkdtemp(prefix="gacha_upload_")

    def do_import(name, gj_name, png_name):
        """Import the uploaded files (JP: アップロードされた 2 ファイルを取り込む。同じ名前は上書きしない)"""
        _check_name(name)
        if os.path.exists(sources_dir(name)):
            raise GachaError("その名前は取り込み済み(別の名前にする。消すなら、%s を手で消す)" % sources_dir(name))
        gj, png = os.path.join(updir, os.path.basename(gj_name)), os.path.join(updir, os.path.basename(png_name))
        for f in (gj, png):
            if not os.path.isfile(f):
                raise GachaError("アップロードが無い: %s" % os.path.basename(f))
        buf = _io.StringIO()
        try:
            with contextlib.redirect_stdout(buf):
                cmd_import(name, gj, png)
        finally:
            for f in (gj, png):
                if os.path.isfile(f):
                    os.remove(f)
        names.add(name)
        summaries[:] = [_src_summary(s) for s in list_sources()]
        ctx["sources"] = summaries
        return buf.getvalue()
    ctx = {"plan": plan, "plan_path": path, "check_plan": check_plan_factory(plan, names), "save": save, "make": make, "upload_dir": updir, "import": do_import,
           "land": {"axial_range_m": meta.get("axial_range_m", [-15000.0, 15000.0]), "angle_range_deg": meta.get("angle_range_deg", [-30.0, 30.0]), "cell_m": meta.get("cell_m", 10.0)},
           "sources": summaries,
           "bldg_city": city_bldg_params(plan["base"]), "sink_max": SINK_MAX,
           "base_png": planner.png_bytes(base_picture(bh, bf, 1)), "photo_jpg": photo_picture(base_dir, bh, bf), "gacha_png": gacha_png}
    try:
        planner.serve(ctx, port, open_browser)
    finally:
        shutil.rmtree(updir, ignore_errors=True)


# --- 自己検査 ------------------------------------------------------------------------------------------------

def _raises(f):
    """Return True if f raises GachaError (JP: GachaError が出るなら True)."""
    try:
        f()
    except GachaError:
        return True
    return False


def self_test():
    """Self-test with synthetic data (JP: 合成したデータでの自己検査。ファイルは触らない)."""
    bad = []

    def check(name, cond):
        print("  %s %s" % ("OK" if cond else "NG", name))
        if not cond:
            bad.append(name)
    size, n = 400.0, 41                                   # 400 m 四方・10 m 間隔の格子点(端が ±200)
    xs = np.linspace(-size / 2, size / 2, n)
    elev = 100.0 + 0.1 * (xs[None, :] + 200.0) + 0.0 * xs[:, None]     # 東へ登る斜面(100〜140 m)
    feats = [{"type": "Feature", "geometry": {"type": "Polygon", "coordinates": [[[-10, -5], [10, -5], [10, 5], [-10, 5], [-10, -5]]]},
              "properties": {"layer": "building", "height": 9.0, "kind": "house"}},
             {"type": "Feature", "geometry": {"type": "Polygon", "coordinates": [[[100, 100], [102, 100], [102, 102], [100, 102], [100, 100]]]},
              "properties": {"layer": "building", "height": 9.0, "kind": "house"}},
             {"type": "Feature", "geometry": {"type": "Polygon", "coordinates": [[[-150, 100], [-130, 100], [-130, 120], [-150, 120], [-150, 100]]]},
              "properties": {"layer": "area", "kind": "pond"}}]
    g = Gacha(elev, size, feats)
    check("標高の読み: 西端 100 m・東端 140 m・中央 120 m", abs(g.sample(-200, 0) - 100) < 1e-6 and abs(g.sample(200, 0) - 140) < 1e-6 and abs(g.sample(0, 0) - 120) < 1e-6)
    na, nt = 3000, 314
    meta = {"cell_m": 10.0, "axial_cells": na, "angle_cells": nt, "axial_range_m": [-15000.0, 15000.0], "angle_range_deg": [-30.0, 30.0]}
    base_h = np.zeros((na, nt), np.float32)
    base_f = np.zeros((na, nt), np.uint8)
    base_h[:, 0:20] = 50.0                                # 西の端の細い帯は、元の地形(被覆あり・高さ 50)
    base_f[:, 0:20] |= FLAG_COVERED
    plan = {"place": {"a_m": 1000.0, "s_m": 0.0, "bearing_deg": 90.0}, "crop": {"x": [-150, 150], "y": [-150, 150]}, "feather_m": 50.0,
            "buildings": {"min_side": 4, "min_height": 3, "max_spread": 3.0, "max_count": 100}}
    h, fl, mask, nb, kept, info = compose(base_h, base_f, meta, g, plan)
    ic, jc = int((1000.0 + 15000.0) / 10.0), int(round((math.radians(0) * R) / 10.0 + 157))
    check("貼ったセルがある・基準は切り抜きの最低(105 m)", mask.sum() > 0 and abs(info["base_m"] - 105.0) < 1.0)
    check("中心の高さ = 標高 120 − 基準 105 ≒ 15 m(feather の内側)", abs(float(h[ic, jc]) - 15.0) < 1.0)
    check("縁(切り抜きの外)は貼らない・元の地形のセルは変わらない", (h[:, 0:20] == 50.0).all() and not mask[:, 0:20].any())
    check("貼ったセルは被覆フラグ", ((fl[mask] & FLAG_COVERED) != 0).all())
    check("池のセルに湖のフラグ", ((fl & FLAG_LAKE) != 0).any())
    check("建物 1 棟(小さい 2 m 角は省く)", len(nb) == 1 and info["buildings_omitted"]["small"] == 1)
    if len(nb):
        r = nb[0]
        check("建物: 中心 a = 1000・幅 20 × 奥行 10・高さ 9・yaw 0", abs(r[0] - 1000.0) < 1e-3 and abs(r[3] - 20.0) < 1e-3 and abs(r[4] - 10.0) < 1e-3 and abs(r[5] - 9.0) < 1e-3 and abs(r[6]) < 1e-3)
        check("建物の底 = その場の高さ", abs(r[2] - float(h[ic, jc])) < 1.0)
    fr0 = Frame(default_plan(plan))
    a_e, s_e = fr0.to_land(fr0.cx + 10.0, fr0.cy)
    a_n, s_n = fr0.to_land(fr0.cx, fr0.cy + 10.0)
    check("方位 90°(既定): 東 → +a・北 → −s(右 = スピンワード。鏡像でない)", abs(a_e - (fr0.a0 + 10.0)) < 1e-9 and abs(s_n - (fr0.s0 - 10.0)) < 1e-9 and abs(s_e - fr0.s0) < 1e-9 and abs(a_n - fr0.a0) < 1e-9)
    x_b, y_b = fr0.to_gacha(*fr0.to_land(37.0, -52.0))
    check("ガチャ → 陸 → ガチャで元に戻る", abs(x_b - 37.0) < 1e-9 and abs(y_b + 52.0) < 1e-9)
    # 軸方向を北へ(方位 0°): ガチャの東 → 陸の円周方向(右 = スピンワード)
    plan2 = dict(plan, place={"a_m": 1000.0, "s_m": 0.0, "bearing_deg": 0.0})
    h2, fl2, mask2, nb2, _, _ = compose(base_h, base_f, meta, g, plan2)
    check("方位 0°: 建物の yaw = ±90 に近い(幅の辺が円周方向)", len(nb2) == 1 and abs(abs(nb2[0][6]) - 90.0) < 1e-3)
    # paste = free_or_zero: 高さ 0 の被覆済みのセルにも貼る
    base_f2 = base_f.copy()
    base_f2[ic - 5:ic + 5, :] |= FLAG_COVERED
    _, _, m_free, _, _, _ = compose(base_h, base_f2, meta, g, dict(plan, paste="free"))
    _, _, m_zero, _, _, _ = compose(base_h, base_f2, meta, g, dict(plan, paste="free_or_zero"))
    check("free は、被覆済みのセルに貼らない・free_or_zero は、高さ 0 のセルに貼る", m_zero.sum() > m_free.sum())
    # 元の建物は、貼った範囲の中のものを外す
    ob = np.array([[1000.0, 0.0, 0, 10, 10, 10, 0, 5, 0], [5000.0, 0.0, 0, 10, 10, 10, 0, 6, 0]], np.float32)
    _, _, _, nb3, kept3, info3 = compose(base_h, base_f, meta, g, plan, False, ob)
    check("元の建物: 範囲の中の 1 棟を外し、外の 1 棟を残す", len(kept3) == 1 and kept3[0][0] == 5000.0 and info3["base_buildings_removed"] == 1)
    _, _, _, _, kept4, info4 = compose(base_h, base_f, meta, g, plan, True, ob)
    check("元に LOD2 があれば、元の建物を外さない(行の番号を変えない)", len(kept4) == 2)
    # 地面の写真: 道路・面を描く(10 m/画素の合成の写真 3000 x 314)
    import tempfile
    with tempfile.TemporaryDirectory() as td:
        ph = np.zeros((nt, na, 4), np.uint8)
        ph[:] = (1, 2, 3, 255)
        Image.fromarray(ph, "RGBA").save(os.path.join(td, "photo.webp"), "WEBP", lossless=True)
        road = {"type": "Feature", "geometry": {"type": "LineString", "coordinates": [[-140, 0, 100], [140, 0, 100]]},
                "properties": {"layer": "road", "class": "primary", "width": 30}}
        wood = {"type": "Feature", "geometry": {"type": "Polygon", "coordinates": [[[-140, 60], [-60, 60], [-60, 140], [-140, 140], [-140, 60]]]}, "properties": {"layer": "wood"}}
        g2 = Gacha(elev, size, [road, wood])
        plan_p = default_plan(dict(plan, crop={"x": [-150, 150], "y": [-150, 150]}, feather_m=0.0))
        h_, f_, m_, _, _, _ = compose(base_h, base_f, meta, g2, plan_p)
        cnt = _paint_photo(td, [(m_, g2, Frame(plan_p))], f_, h_, meta, True)
        out = np.array(Image.open(os.path.join(td, "photo.webp")).convert("RGBA"))
        fr_ = Frame(plan_p)
        a_c, s_c = fr_.to_land(0.0, 0.0)                       # 道路の中心線(y = 0)
        col = int((a_c - (-15000.0)) / 10.0)
        row = int((math.degrees(s_c / R) + 30.0) / (60.0 / nt))
        check("写真: 道路の上の画素は、舗装の色・α 255(WebP の非可逆の誤差を許す)", np.abs(out[row, col, :3].astype(int) - (90, 90, 95)).max() <= 6 and out[row, col, 3] >= 250)
        a_w, s_w = fr_.to_land(-100.0, 100.0)                  # 森の中
        rw, cw = int((math.degrees(s_w / R) + 30.0) / (60.0 / nt)), int((a_w + 15000.0) / 10.0)
        check("写真: 森の上の画素は、森の色", abs(int(out[rw, cw, 0]) - 45) <= 6 and out[rw, cw, 3] >= 250)
        a_o, s_o = fr_.to_land(100.0, -100.0)                  # 何も描かない所(貼った範囲の中)
        ro, co = int((math.degrees(s_o / R) + 30.0) / (60.0 / nt)), int((a_o + 15000.0) / 10.0)
        check("写真: 描かない所は α = 0(頂点色)・RGB は高さの色", out[ro, co, 3] <= 4 and out[ro, co, 1] > 80)
        check("写真: 貼った範囲の外は元のまま", np.abs(out[0, 0].astype(int) - (1, 2, 3, 255)).max() <= 6 and np.abs(out[nt - 1, na - 1].astype(int) - (1, 2, 3, 255)).max() <= 6)
        check("写真: 描いた数 = 道路 1・森 1", cnt.get("road:primary") == 1 and cnt.get("wood") == 1)
        Image.fromarray(ph, "RGBA").save(os.path.join(td, "photo.webp"), "WEBP", lossless=True)
        _paint_photo(td, [(m_, g2, Frame(plan_p))], f_, h_, meta, False)
        out2 = np.array(Image.open(os.path.join(td, "photo.webp")).convert("RGBA"))
        check("写真: ground_paint なしは、貼った範囲がすべて α = 0", (out2[:, :, 3][m_.T[:, :]] <= 4).all() if False else (out2[np.nonzero(m_.T)][:, 3] <= 4).all())
    with tempfile.TemporaryDirectory() as td2:
        _paint_photo(td2, [(m_, g2, Frame(plan_p))], f_, h_, meta, True)
        check("写真が無い陸: 2 m/画素の写真を新しく作る(15000 x 1571)", Image.open(os.path.join(td2, "photo.webp")).size == (15000, 1571))
    # 計画 v2・名前・足切り・複数の貼り付け
    v1 = {"base": "bb", "gacha": "gg", "as": "bb_old", "place": {"a_m": 1.0}, "buildings": {"min_side": 4, "min_height": 3, "max_spread": 2.5, "max_count": 10}}
    u1 = upgrade_plan(v1)
    check("v1 → v2: 貼り付け 1 つ・旧い名前は legacy・建物は custom の値を保つ", len(u1["pastes"]) == 1 and u1["legacy"] and u1["buildings"]["mode"] == "custom" and u1["buildings"]["min_side"] == 4)
    u2 = upgrade_plan(dict(v1, **{"as": "bb_gacha_k"}))
    check("v1 → v2: as が <元>_gacha_<名前> なら、名前を取り出す(legacy でない)", u2["name"] == "k" and not u2.get("legacy"))
    n1 = normalize_plan(v1)
    check("normalize: 旧い計画(legacy)は、as の検査を免除される", n1["as"] == "bb_old" and n1["pastes"][0]["place"]["bearing_deg"] == 90.0)
    ok_ = lambda f: _raises(f)                                                        # noqa: E731
    check("名前の検査: as が <元>_gacha_<名前> でない新しい計画は、エラー", ok_(lambda: normalize_plan({"base": "bb", "name": "k", "as": "bb_other", "pastes": []})))
    check("名前の検査: 派生の陸(_gacha_ を含む)は、元にできない", ok_(lambda: normalize_plan({"base": "bb_gacha_k", "name": "j", "as": "bb_gacha_k_gacha_j", "pastes": []})))
    check("自動の名前: 未使用の g1", next_auto_name("zz_selftest_none") == "g1")
    pn = normalize_plan({"base": "zz_none", "name": "t", "as": "zz_none_gacha_t", "pastes": [{"gacha": "x", "place": plan["place"], "crop": plan["crop"], "feather_m": 50.0}], "buildings": {"mode": "city"}})
    rc, ra = resolve_bldg(pn), resolve_bldg(dict(pn, buildings={"mode": "all", "max_count": 100}))
    check("足切り: city(設定の無い陸 = 既定 10 / 12 / 15)・all(0 / 0 / 15)", (rc["min_side"], rc["min_height"], rc["max_spread"]) == (10.0, 12.0, 15.0) and (ra["min_side"], ra["min_height"], ra["max_spread"]) == (0.0, 0.0, SINK_MAX))
    _, _, _, nb_c, _, _ = compose(base_h, base_f, meta, g, single_plan(pn, 0))
    pa_ = dict(pn, buildings={"mode": "all", "max_count": 100})
    _, _, _, nb_a, _, _ = compose(base_h, base_f, meta, g, single_plan(pa_, 0))
    check("建物: city は高さ 9 m・2 m 角を落とし、all は全部出す(2 棟)", len(nb_c) == 0 and len(nb_a) == 2)
    # 2 つ目の貼り付けは、先の貼り付けのセル(locked)に貼らない(縁の高さ 0 のセルを free_or_zero で奪わない)
    sp1 = single_plan(pn, 0)
    h1, f1, m1, _, _, _ = compose(base_h, base_f, meta, g, sp1)
    sp2 = default_plan(dict(sp1, place={"a_m": 1100.0, "s_m": 0.0, "bearing_deg": 90.0}))
    _, _, m2a, _, _, _ = compose(h1, f1, meta, g, sp2)
    _, _, m2b, _, _, _ = compose(h1, f1, meta, g, sp2, False, None, m1)
    check("複数の貼り付け: locked なしは、先の縁(高さ 0)を奪う・locked ありは、重ならない", (m2a & m1).any() and not (m2b & m1).any() and m2b.sum() > 0)
    check("出所の警告: ワールドガチャは無し・他と generator 無しは有り", not foreign_warning(GENERATOR) and foreign_warning("QGIS") and foreign_warning(None))
    check("出典の記録: ワールドガチャ以外は、未確認の印が付き、ワールドガチャと書かない",
          source_entry("x", {"generator": None}, "t")["license_unconfirmed"] and "MIYADAIKU" not in source_entry("x", {}, "t")["tool"]
          and "license_unconfirmed" not in source_entry("x", {"generator": GENERATOR}, "t"))
    print("ワールドガチャ自己検査: %s" % ("OK" if not bad else "NG %d 件" % len(bad)))
    return 1 if bad else 0


def main(argv):
    if not argv or argv[0] in ("-h", "--help"):
        print(__doc__)
        return 0
    try:
        cmd, rest = argv[0], argv[1:]
        force = "--force" in rest
        rest = [a for a in rest if a != "--force"]
        if cmd == "--self-test":
            return self_test()
        if cmd == "import" and len(rest) == 3:
            cmd_import(*rest)
        elif cmd == "make" and len(rest) == 1:
            cmd_make(rest[0], force)
        elif cmd == "check" and len(rest) == 1:
            return cmd_check(rest[0])
        elif cmd == "list":
            cmd_list()
        elif cmd == "plan":
            opts = {"--base": None, "--name": None, "--gacha": None, "--port": "8765"}
            nb = "--no-browser" in rest
            rest = [a for a in rest if a != "--no-browser"]
            pos = []
            i = 0
            while i < len(rest):
                if rest[i] in opts and i + 1 < len(rest):
                    opts[rest[i]] = rest[i + 1]
                    i += 2
                else:
                    pos.append(rest[i])
                    i += 1
            if len(pos) > 1 or (not pos and not opts["--base"]):
                print(__doc__)
                return 2
            cmd_plan(pos[0] if pos else None, opts["--base"], opts["--name"], opts["--gacha"], int(opts["--port"]), not nb)
        else:
            print(__doc__)
            return 2
    except GachaError as e:
        print("エラー: %s" % e)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
