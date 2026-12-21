#!/usr/bin/env python3
"""Airport editor: place the fixed airport layout on one land strip.

JP: 空港(固定のレイアウト。SPECS/airport.md)を、都市(帯)の上に置く編集ページを作る。
帯の航空写真(ライブラリの photo.webp)の上に、置けない所(地面が高い・湖・川・端の山)を色で示し、
空港の外形(滑走路・誘導路・エプロン・格納庫・管制塔)を、ドラッグして置く。置けない場所では、保存できない。
保存は、`city.py <都市> airport` が配るサーバー(`map_server.py`)へ。保存先は `tools/plateau/plans/<都市>_airport.json`。

使い方(普通は `python3 tools/city.py <都市> airport`):
    python3 tools/plateau/airport_editor.py <ライブラリのフォルダ> <出力 HTML> --city <名前> [--airport <既存の JSON>]
    python3 -I tools/plateau/airport_editor.py --self-test

ファイルの形(帯の座標。セクタに依存しない。ゲームは `scripts/airport.gd` の `load_file` が読む):
    {"version": 2, "angle_deg": 0.0, "axial_m": 5000.0, "reverse": false}
  1 つの空港に、軸方向の滑走路(3000 m。36/18)と円周方向の滑走路(2500 m。27/09)が十字に交差する。
  angle_deg = 空港の中心の、セクタの中心からの角度(-30〜30。スピンワードが正)、axial_m = 空港の中心のコロニーの x、
  reverse = 空港を 180° 回す(エプロン・格納庫の側と、円周方向の滑走路の位置が反対になる)。旧い形式の kind は、読み飛ばす。
  中身は、ユーザーが決めた位置だけ(PLATEAU の値を含まない)。置けるかの判定は、ゲームの `airport.gd` の `check_site` と同じ規則。
HTML は、開いたブラウザが Leaflet(cdnjs)を読み込む。
"""
import base64
import importlib.util
import io
import json
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
AXIAL_HALF = 15000.0
ANGLE_HALF = 30.0
STRIDE = 2                                     # 判定用の格子のまとめ方(セル。10 m × 2 = 20 m。ブロックの最大を使う)
MAX_GROUND = 0.1                               # 許す地面の高さ(m)。ゲームの `airport.gd` の MAX_GROUND と同じ


def _course_editor():
    """Load course_editor.py by path (JP: 同じフォルダの course_editor.py を、パスで読む。python -I でも動く)."""
    spec = importlib.util.spec_from_file_location("course_editor", os.path.join(HERE, "course_editor.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def _num(v, lo, hi, default):
    """Return float(v) clamped to [lo, hi], or default if it is not a number (JP: 数に直して範囲に収める)."""
    if isinstance(v, bool) or not isinstance(v, (int, float)):          # ゲームの `airport.gd` と同じ(文字列・真偽値は既定)
        return default
    x = float(v)
    if x != x or x in (float("inf"), float("-inf")):
        return default
    return min(max(x, lo), hi)


def normalize(obj):
    """Return a clean airport dict, or None (JP: 読んだ JSON を、範囲に収めた形にする。辞書でない・「置かない」(none)なら None)."""
    if not isinstance(obj, dict) or obj.get("none") is True:
        return None
    return {"version": 2, "angle_deg": round(_num(obj.get("angle_deg"), -ANGLE_HALF, ANGLE_HALF, 0.0), 4),
            "axial_m": round(_num(obj.get("axial_m"), -AXIAL_HALF, AXIAL_HALF, 0.0), 1), "reverse": obj.get("reverse") is True}


def mountain_zones(lib):
    """Return the end mountains' reach [{"side", "d_max_m"}] (JP: 端の山の範囲。`user://endcap/<north|south>/meta.json`)."""
    out = []
    base = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(lib))), "endcap")
    for side in ("north", "south"):
        p = os.path.join(base, side, "meta.json")
        if os.path.isfile(p):
            try:
                with open(p, encoding="utf-8") as f:
                    out.append({"side": side, "d_max_m": float(json.load(f)["d_max_m"])})
            except (OSError, ValueError, KeyError, TypeError):
                pass
    return out


def read_flags(lib, shape):
    """Read flags.u8 as an array of `shape`, or zeros (JP: flags.u8 を読む。無い・大きさが違えば 0)."""
    p = os.path.join(lib, "flags.u8")
    if os.path.isfile(p):
        a = np.fromfile(p, dtype="u1")
        if a.size == shape[0] * shape[1]:
            return a.reshape(shape)
    return np.zeros(shape, dtype="u1")


def _pool(a, fn):
    """Reduce 2x2 blocks with fn (np.max / np.any) so no cell is lost (JP: STRIDE × STRIDE のブロックを、最大・どれか、でまとめる。間引くと、幅 10 m の川・堤防を見落とす)."""
    nx, na = a.shape
    px, pa = (-nx) % STRIDE, (-na) % STRIDE
    if px or pa:
        a = np.pad(a, ((0, px), (0, pa)), mode="edge")
    return fn(a.reshape(a.shape[0] // STRIDE, STRIDE, a.shape[1] // STRIDE, STRIDE), axis=(1, 3))


def _pool_high(h):
    """Block max of heights, widened by one block (JP: 高さのブロックの最大を、隣のブロックまで広げる。ゲームの高さは双一次補間で、隣のセルの高さが混ざるため)."""
    p = _pool(h, np.max)
    q = np.pad(p, 1, mode="edge")
    out = p.copy()
    for dx in (0, 1, 2):
        for dy in (0, 1, 2):
            out = np.maximum(out, q[dx:dx + p.shape[0], dy:dy + p.shape[1]])
    return out


def blocked_overlay(h, fl):
    """Return a PNG (bytes) marking cells that cannot hold an airport (JP: 置けない所(高い・湖・川)を色で示す PNG。横 = 軸方向、縦 = 角度)."""
    from PIL import Image
    high = _pool_high(h) > MAX_GROUND
    water = _pool((fl & 12) != 0, np.max)
    rgba = np.zeros(high.shape + (4,), dtype="u1")
    rgba[high] = (220, 40, 40, 110)
    rgba[water] = (40, 80, 230, 140)
    img = Image.fromarray(np.transpose(rgba, (1, 0, 2)))        # 行 = 角度、列 = 軸方向
    buf = io.BytesIO()
    img.save(buf, "PNG")
    return buf.getvalue()


def grid_bytes(h, fl):
    """Pack a down-sampled grid for the page's check (JP: 判定用の格子。高さ(int16。0.1 m 単位・ブロックの最大を切り上げ)と、湖・川の印(u8))."""
    g = np.ceil(_pool_high(h) * 10.0).astype("<i2")
    w = _pool((fl & 12) != 0, np.max).astype("u1")
    return g, w


def build_html(city, lib, airport):
    """Return the editor page (JP: 編集ページの HTML)."""
    ce = _course_editor()
    meta, h = ce.read_strip(lib)
    fl = read_flags(lib, h.shape)
    g, w = grid_bytes(h, fl)
    jpg = ce.photo_jpeg(lib)
    data = {
        "city": city,
        "airport": normalize(airport),
        "grid": {"nx": int(g.shape[0]), "na": int(g.shape[1]), "stride": STRIDE, "cell_m": float(meta.get("cell_m", 10.0)),
                 "angle_cells": int(meta["angle_cells"]), "h64": base64.b64encode(g.tobytes()).decode("ascii"),
                 "w64": base64.b64encode(w.tobytes()).decode("ascii")},
        "blocked": "data:image/png;base64," + base64.b64encode(blocked_overlay(h, fl)).decode("ascii"),
        "mountains": mountain_zones(lib),
        "photo": ("data:image/jpeg;base64," + base64.b64encode(jpg).decode("ascii")) if jpg else "",
        "sector_degrees": float(meta.get("sector_degrees", 60.0)),
    }
    return PAGE.replace("/*DATA*/", "window.DATA = " + json.dumps(data, ensure_ascii=False) + ";", 1).replace("__CITY__", city)


PAGE = r"""<!doctype html>
<html lang="ja"><head><meta charset="utf-8"><title>空港の編集: __CITY__</title>
<meta name="viewport" content="width=device-width, initial-scale=1">
<link rel="stylesheet" href="https://cdnjs.cloudflare.com/ajax/libs/leaflet/1.9.4/leaflet.css">
<style>
body{margin:0;font:14px/1.4 sans-serif;display:flex;flex-direction:column;height:100vh}
#bar{padding:6px 8px;background:#223;color:#eee;display:flex;gap:6px;flex-wrap:wrap;align-items:center}
#bar button{padding:4px 8px}
#bar button.on{background:#fc3;font-weight:bold}
#main{flex:1;display:flex;min-height:0}
#map{flex:1;background:#111}
#side{width:340px;overflow:auto;padding:8px;border-left:1px solid #888;background:#f6f6f6}
#form label{display:block;margin:3px 0}
#form input[type=number]{width:100px}
.ok{color:#080;font-weight:bold}.ng{color:#b00;font-weight:bold}
.rw{color:#fff;font-weight:bold;font-size:13px;text-shadow:0 0 3px #000,0 0 3px #000;white-space:nowrap}
#st{padding:2px 8px;background:#eee;font-size:12px}
</style></head><body>
<div id="bar">
 <b>空港: __CITY__</b>
 <button id="rev">180° 回す</button>
 <button id="rm">空港を置かない(削除)</button>
 <button id="save">保存</button>
 <button id="savequit" style="display:none">保存して終了</button><button id="quit" style="display:none">保存せずに中断</button>
 <span id="msg"></span>
</div>
<div id="main"><div id="map"></div>
<div id="side"><div id="verdict"></div><hr><div id="form"></div><hr>
 <small>操作: 地図をクリックすると、空港の中心がそこへ動く。中心のマーカーはドラッグで動かす。数値でも直せる。<br>
 赤 = 地面が高い、青 = 湖・川、橙の帯 = 端の山。空港の敷地(緑の枠。軸方向の帯 3200 × 430 m と、円周方向の帯 200 × 2700 m の十字)が、これらにかかる・セクタの縁(0.5°)・軸方向の端(600 m)に近いと、置けない(保存できない)。<br>
 緑の点線 = 進入路(ILS の 36・18・27。3° の降下。端から、軸方向 12 km・円周方向 6 km まで。隣の陸の地形は見ない)。橙の実線と赤い印 = 地形が進入路に近い所の警告(必須ではない。保存はできる。コンバットピッチなどで進入できる)。<br>
 白 = 滑走路(軸方向 3000 m と、円周方向 2500 m の十字)、灰 = 誘導路、薄い灰 = エプロン、黒 = 格納庫・管制塔。エプロン・格納庫は、「180° 回す」で反対側へ。<br>
 滑走路の番号は、ゲームの HUD の方位に合わせる(+x 向き = 36、−x 向き = 18、スピンワード向き = 09、アンチスピンワード向き = 27)。円周方向は、アンチスピンワード(27)が離陸に有利(軽くなる)。<br>
 地図の横 = 軸方向(右が +x)、縦 = 角度(下がスピンワード側)。</small></div></div>
<div id="st">カーソル: -</div>
<script src="https://cdnjs.cloudflare.com/ajax/libs/leaflet/1.9.4/leaflet.js"></script>
<script>
/*DATA*/
const ARC = 3000 * Math.PI / 180, HALF_AX = 15000, HALF_AN = 30, END_CLEAR = 600, SECTOR_CLEAR = 0.5, MAX_GROUND = 0.1, STEP = 10;
const RWY_AX = 3000, RWY_CIRC = 2500, CROSS_S = -800, RWY_W = 45, END_MARGIN = 100, ARM_AX_T0 = -100, ARM_AX_T1 = 330, ARM_CIRC_S_LO = 100, ARM_CIRC_S_HI = 260, TAXI_END_EXT = 60, EXIT_START = 450, EXIT_LENGTH = 330, CIRC_TW_OFF = 180, TOWER_S = -560, TOWER_T = 215, CHECK_MARGIN = 30, ILS_TD = 300, ILS_GLIDE = 3, ILS_RANGE_AX = 12000, ILS_RANGE_CI = 6000, APPROACH_CLEAR = 30, TW_W = 23, TW_OFF = 180, APRON_DEPTH = 58.5;
const D = window.DATA;
let A = D.airport ? Object.assign({}, D.airport) : {version: 2, angle_deg: 0, axial_m: 0, reverse: false};
let placed = !!D.airport;
function b64(s, T) { const bin = atob(s), u = new Uint8Array(bin.length); for (let i = 0; i < bin.length; i++) u[i] = bin.charCodeAt(i); return new T(u.buffer); }
const GH = b64(D.grid.h64, Int16Array), GW = b64(D.grid.w64, Uint8Array);
function cellAt(axial, angle) {
  const i = Math.floor((axial + HALF_AX) / D.grid.cell_m / D.grid.stride);          // セルの番号 → まとめたブロックの番号
  const j = Math.floor((angle + HALF_AN) / (2 * HALF_AN / D.grid.angle_cells) / D.grid.stride);
  return Math.min(Math.max(i, 0), D.grid.nx - 1) * D.grid.na + Math.min(Math.max(j, 0), D.grid.na - 1);
}
const rad = d => d * Math.PI / 180, deg = r => r * 180 / Math.PI;
// 局所座標 (s, t) → {angle(セクタ中心から), axial}(airport.gd の to_world と同じ)
function toWorld(s, t) {
  if (A.reverse) { s = -s; t = -t; }
  return {angle: A.angle_deg + deg(t / 3000), axial: A.axial_m + s};
}
const toLL = (axial, angle) => [-angle * ARC, axial];
const fromLL = ll => ({axial: ll.lng, angle: -ll.lat / ARC});
function halfS() { return RWY_AX / 2 + END_MARGIN; }
// 敷地(十字): 軸方向の帯と、円周方向の帯(airport.gd の arms と同じ)
function arms() { const hs = halfS(), ht = RWY_CIRC / 2 + END_MARGIN;
  return [{s0: -hs, s1: hs, t0: ARM_AX_T0, t1: ARM_AX_T1}, {s0: CROSS_S - ARM_CIRC_S_LO, s1: CROSS_S + ARM_CIRC_S_HI, t0: -ht, t1: ht}]; }
// 置けるか(airport.gd の check_site と同じ規則)。置ければ ""、置けなければ理由
function check() {
  const lim = HALF_AX - END_CLEAR;
  for (const arm of arms()) { const s0 = arm.s0 - CHECK_MARGIN, s1 = arm.s1 + CHECK_MARGIN, t0 = arm.t0 - CHECK_MARGIN, t1 = arm.t1 + CHECK_MARGIN;   // 敷地の外 30 m まで調べる(地形の描画メッシュの補間)
  const ns = Math.ceil((s1 - s0) / STEP), nt = Math.ceil((t1 - t0) / STEP);
  for (let i = 0; i <= ns; i++) { const s = s0 + (s1 - s0) * i / ns;
    for (let j = 0; j <= nt; j++) { const t = t0 + (t1 - t0) * j / nt, w = toWorld(s, t);
      if (Math.abs(w.angle) > HALF_AN - SECTOR_CLEAR) return "セクタの縁に近い(角度 " + w.angle.toFixed(1) + "°)";
      if (Math.abs(w.axial) > lim) return "軸方向の端に近い(x = " + Math.round(w.axial) + " m)";
      const c = cellAt(w.axial, w.angle);
      if (GH[c] > MAX_GROUND * 10) return "地面が高い(約 " + (GH[c] / 10).toFixed(1) + " m。s = " + Math.round(s) + ", t = " + Math.round(t) + ")";
      if (GW[c]) return "湖か川にかかる(s = " + Math.round(s) + ", t = " + Math.round(t) + ")";
      for (const m of D.mountains) { if (m.side === "south" ? w.axial < -HALF_AX + m.d_max_m : w.axial > HALF_AX - m.d_max_m) return "端の山の範囲にかかる(x = " + Math.round(w.axial) + " m)"; }
    } } }
  return "";
}
// 進入路(ILS の 36・18・27。必須にしない = 色と警告だけ。保存はできる)。滑走路の進入側の端から外へ、グライドパス(3°。接地点は端から 300 m 内側)より、地形が 30 m 以上低いか
function groundAt(axial, angle) { if (Math.abs(angle) > HALF_AN || Math.abs(axial) > HALF_AX) return 0; return GH[cellAt(axial, angle)] / 10; }
function approaches() {
  const half = RWY_AX / 2, hc = RWY_CIRC / 2, out = [];
  const nameAx = A.reverse ? ["36", "18"] : ["18", "36"], nameCi = A.reverse ? ["09", "27"] : ["27", "09"];
  for (const sg of [-1, 1]) out.push({name: nameAx[sg > 0 ? 1 : 0], range: ILS_RANGE_AX, at: d => toWorld(-sg * (half + d), 0)});
  const tau = A.reverse ? 1 : -1;
  out.push({name: nameCi[tau > 0 ? 1 : 0], range: ILS_RANGE_CI, at: d => toWorld(CROSS_S, -tau * (hc + d))});
  return out.map(ap => { const pts = [], bad = []; let worst = null;
    for (let d = 100; d <= ap.range; d += 100) { const w = ap.at(d), gh = groundAt(w.axial, w.angle), hp = (d + ILS_TD) * Math.tan(rad(ILS_GLIDE));
      pts.push(toLL(w.axial, w.angle)); if (gh > 5 && gh > hp - APPROACH_CLEAR) { bad.push(d); if (!worst || gh - hp > worst.gh - worst.hp) worst = {d, gh, hp}; } }
    return {name: ap.name, pts, bad, worst}; });
}
const map = L.map("map", {crs: L.CRS.Simple, minZoom: -6, maxZoom: 4, zoomSnap: 0.25, attributionControl: false});
const b = [[HALF_AN * ARC, -HALF_AX], [-HALF_AN * ARC, HALF_AX]];
if (D.photo) L.imageOverlay(D.photo, b).addTo(map);
L.imageOverlay(D.blocked, b).addTo(map);
for (const m of D.mountains) { const x0 = m.side === "south" ? -HALF_AX : HALF_AX - m.d_max_m, x1 = m.side === "south" ? -HALF_AX + m.d_max_m : HALF_AX;
  L.rectangle([[HALF_AN * ARC, x0], [-HALF_AN * ARC, x1]], {color: "#f80", weight: 1, fillColor: "#f80", fillOpacity: 0.25}).addTo(map); }
L.rectangle([[HALF_AN * ARC, -HALF_AX + END_CLEAR], [-HALF_AN * ARC, HALF_AX - END_CLEAR]], {color: "#fff", weight: 1, dashArray: "4 6", fill: false}).addTo(map);
L.rectangle(b, {color: "#fff", weight: 1, fill: false}).addTo(map);
map.fitBounds(b);
const layer = L.layerGroup().addTo(map);
function rectPoly(s0, s1, t0, t1, n) {          // 局所座標の長方形の輪郭(弧に沿うよう、辺を分割)
  const pts = [], k = n || 24, e = (a, c, f) => { for (let i = 0; i < k; i++) { const u = i / k; pts.push(f(a + (c - a) * u)); } };
  e(s0, s1, s => [s, t0]); e(t0, t1, t => [s1, t]); e(s1, s0, s => [s, t1]); e(t1, t0, t => [s0, t]);
  return pts.map(p => { const w = toWorld(p[0], p[1]); return toLL(w.axial, w.angle); });
}
// 誘導路網(airport.gd の _taxi_system・_build_paths と同じ形。ページの絵だけ)。alongT = 円周方向(t の向きに延びる)
function lm(alongT, center, a0, a1, c0, c1) { return alongT ? [center + c0, center + c1, a0, a1] : [a0, a1, center + c0, center + c1]; }
function taxiSystem(alongT, center, halfLen, off, withCenter) {
  const tw = TW_W / 2, hw = RWY_W / 2, ext = halfLen + TAXI_END_EXT, conn = ext - tw, st = {color: "#888", fillColor: "#999"};
  const rc = (a0, a1, c0, c1) => { const r = lm(alongT, center, a0, a1, c0, c1); addRect(r[0], r[1], r[2], r[3], st); };
  rc(-ext, ext, off - tw, off + tw);
  for (const e of [-1, 1]) { rc(Math.min(e * halfLen, e * ext), Math.max(e * halfLen, e * ext), -hw, hw); rc(e * conn - tw, e * conn + tw, -hw, off + tw); }
  if (withCenter) rc(-tw, tw, hw, off - tw);
  for (const sg of [-1, 1]) { const a0 = -sg * EXIT_START, a3 = a0 + sg * EXIT_LENGTH, k = EXIT_LENGTH / 2, pts = [];
    for (let i = 0; i <= 16; i++) { const u = i / 16, b0 = (1 - u) ** 3, b1 = 3 * u * (1 - u) ** 2, b2 = 3 * u * u * (1 - u), b3 = u ** 3;
      const a = a0 * b0 + (a0 + sg * k) * b1 + (a3 - sg * k) * b2 + a3 * b3, c = off * (b2 + b3);
      const sT = alongT ? [center + c, a] : [a, center + c], w = toWorld(sT[0], sT[1]); pts.push(toLL(w.axial, w.angle)); }
    L.polyline(pts, {color: "#999", weight: 3, interactive: false}).addTo(layer); }
}
function addRect(s0, s1, t0, t1, style) { L.polygon(rectPoly(s0, s1, t0, t1), Object.assign({weight: 1, fillOpacity: 0.85, interactive: false}, style)).addTo(layer); }
let marker = null;
function draw() {
  layer.clearLayers();
  if (!placed) { renderForm(); renderVerdict(); return; }
  const half = RWY_AX / 2, hc = RWY_CIRC / 2, hw = RWY_W / 2, tw = TW_W / 2, why = check();
  for (const a of arms()) addRect(a.s0, a.s1, a.t0, a.t1, {color: why ? "#e22" : "#2c2", fillColor: "#2c2", fillOpacity: 0.15, weight: 3});         // 敷地(十字の 2 本の帯)
  addRect(-half, half, -hw, hw, {color: "#fff", fillColor: "#fff"});                           // 軸方向の滑走路
  addRect(CROSS_S - hw, CROSS_S + hw, -hc, hc, {color: "#fff", fillColor: "#fff"});            // 円周方向の滑走路(十字に交差)
  taxiSystem(false, 0, half, TW_OFF, true);                                                   // 軸方向の誘導路網(平行・端の連絡路・転回パッド・高速離脱誘導路)
  taxiSystem(true, CROSS_S, hc, CIRC_TW_OFF, false);                                           // 円周方向の誘導路網
  addRect(-500, 500, TW_OFF + tw, TW_OFF + tw + APRON_DEPTH, {color: "#aaa", fillColor: "#ccc"});
  const farT = TW_OFF + tw + APRON_DEPTH;
  for (const sc of [-300, -100, 100, 300]) addRect(sc - 40, sc + 40, farT, farT + 40, {color: "#222", fillColor: "#333"});
  addRect(TOWER_S - 5, TOWER_S + 5, TOWER_T - 5, TOWER_T + 5, {color: "#222", fillColor: "#333"});
  // 滑走路の番号は、HUD の方位に合わせる(+x 向き = 36 = HUD 000、−x 向き = 18、スピンワード向き = 09、アンチスピンワード向き = 27)。進入する側の端(しきい)に付く: 局所の負の向きへ進む機の番号を、正の端に付ける(reverse なら、世界の向きが入れ替わる)
  const nameOf = (nom, neg) => (A.reverse ? !neg : neg) ? nom[0] : nom[1];
  [[half, 0, "18", "36", true], [-half, 0, "18", "36", false], [CROSS_S, hc, "27", "09", true], [CROSS_S, -hc, "27", "09", false]].forEach(([s, tt, n0, n1, neg]) => {
    const w = toWorld(s, tt);
    L.marker(toLL(w.axial, w.angle), {icon: L.divIcon({className: "", html: '<div class="rw">' + nameOf([n0, n1], neg) + '</div>', iconSize: [24, 14], iconAnchor: [12, 7]}), interactive: false}).addTo(layer); });
  marker = L.marker(toLL(A.axial_m, A.angle_deg), {draggable: true, icon: L.divIcon({className: "", html: '<div style="width:16px;height:16px;border-radius:50%;background:#fc3;border:2px solid #000"></div>', iconSize: [16, 16], iconAnchor: [8, 8]})}).addTo(layer);
  marker.on("dragend", e => { const p = fromLL(e.target.getLatLng()); A.axial_m = Math.round(p.axial * 10) / 10; A.angle_deg = Math.round(p.angle * 10000) / 10000; draw(); });
  for (const ap of approaches()) { L.polyline(ap.pts, {color: ap.worst ? "#f60" : "#4f4", weight: 3, dashArray: ap.worst ? null : "6 6", interactive: false}).addTo(layer);
    if (ap.worst) { const w = ap.pts[Math.round(ap.worst.d / 100) - 1]; L.circleMarker(w, {radius: 6, color: "#f00", fillColor: "#f60", fillOpacity: 0.9, interactive: false}).addTo(layer); } }
  renderForm(); renderVerdict();
}
function renderVerdict() {
  const v = document.getElementById("verdict");
  if (!placed) { v.innerHTML = '<span class="ng">空港は置いていない</span>(地図をクリックで置く)'; return; }
  const why = check();
  v.innerHTML = why ? '<span class="ng">置けない: ' + why + '</span>' : '<span class="ok">置ける</span>';
  for (const ap of approaches()) v.innerHTML += '<div style="color:' + (ap.worst ? "#c50" : "#080") + '">進入 ' + ap.name + ': ' + (ap.worst ? '地形が進入路に近い(距離 ' + (ap.worst.d / 1000).toFixed(1) + ' km。地形 ' + Math.round(ap.worst.gh) + ' m、進入路 ' + Math.round(ap.worst.hp) + ' m。警告だけ。保存はできる)' : 'OK(ILS の範囲 = 軸方向 12 km・円周方向 6 km まで、進入路の下 30 m 以上。5 m 以下の平らな地面は除く)') + '</div>';
}
function field(label, key, step) {
  const lab = document.createElement("label"); lab.textContent = label + " ";
  const inp = document.createElement("input"); inp.type = "number"; inp.step = step; inp.value = A[key];
  inp.onchange = () => { const v = parseFloat(inp.value); if (isNaN(v)) return;
    A[key] = key === "axial_m" ? Math.min(Math.max(v, -HALF_AX), HALF_AX) : Math.min(Math.max(v, -HALF_AN), HALF_AN); draw(); };
  lab.appendChild(inp); return lab;
}
function renderForm() {
  const f = document.getElementById("form"); f.innerHTML = "";
  document.getElementById("rev").className = placed && A.reverse ? "on" : "";
  if (!placed) return;
  const t = document.createElement("div"); t.textContent = "滑走路 36/18(3000 m)と 27/09(2500 m)が十字に交差" + (A.reverse ? "・180° 回した" : ""); f.appendChild(t);
  f.appendChild(field("中心の軸方向 x(m)", "axial_m", 10)); f.appendChild(field("中心の角度(度。セクタ中心から)", "angle_deg", 0.01));
}
document.getElementById("rev").onclick = () => { if (placed) { A.reverse = !A.reverse; draw(); } };
document.getElementById("rm").onclick = () => { placed = false; draw(); };
map.on("click", e => { const p = fromLL(e.latlng); if (Math.abs(p.angle) > HALF_AN || Math.abs(p.axial) > HALF_AX) return;
  placed = true; A.axial_m = Math.round(p.axial * 10) / 10; A.angle_deg = Math.round(p.angle * 10000) / 10000; draw(); });
map.on("mousemove", e => { const p = fromLL(e.latlng), c = cellAt(p.axial, p.angle);
  document.getElementById("st").textContent = "カーソル: x " + Math.round(p.axial) + " m  角度 " + p.angle.toFixed(2) + "°  地面 " + (GH[c] / 10).toFixed(1) + " m(床から)" + (GW[c] ? "  湖・川" : ""); });
function payload() { return JSON.stringify(placed ? {version: 2, angle_deg: A.angle_deg, axial_m: A.axial_m, reverse: A.reverse} : {version: 2, none: true}, null, 1); }
function say(t) { document.getElementById("msg").textContent = t; }
function save() {
  if (placed) { const why = check(); if (why) { say("置けない場所は保存できない: " + why); return Promise.resolve(false); } }
  if (!window.SAVE_ENDPOINT) { const a = document.createElement("a"); a.href = URL.createObjectURL(new Blob([payload()], {type: "application/json"})); a.download = D.city + "_airport.json"; a.click(); return Promise.resolve(true); }
  return fetch(window.SAVE_ENDPOINT + "?name=" + encodeURIComponent(D.city + "_airport.json"), {method: "POST", headers: {"Content-Type": "application/json", "X-Save-Token": window.SAVE_TOKEN || ""}, body: payload()})
    .then(r => r.json().then(j => { if (!r.ok) throw new Error(j.error || r.status); say("保存した: " + j.path); return true; }))
    .catch(e => { say("保存に失敗: " + e.message); return false; });
}
document.getElementById("save").onclick = save;
if (window.SAVE_ENDPOINT) {
  const sq = document.getElementById("savequit"), qb = document.getElementById("quit"); sq.style.display = qb.style.display = "";
  const stop = reason => fetch("/quit", {method: "POST", headers: {"Content-Type": "application/json", "X-Save-Token": window.SAVE_TOKEN || ""}, body: JSON.stringify({reason})})
    .then(() => say(reason === "saved" ? "保存して終了した。このタブは閉じてよい" : "保存せずに中断した。このタブは閉じてよい"));
  sq.onclick = () => save().then(ok => { if (ok) stop("saved"); });
  qb.onclick = () => { if (confirm("保存せずに中断する?")) stop("abort"); };
}
draw();
</script></body></html>
"""


def self_test():
    """Self-test (JP: 自己検査)."""
    import tempfile
    n = [0, 0]

    def check(msg, ok):
        n[0] += 1
        n[1] += 0 if ok else 1
        print("  %s %s" % ("OK" if ok else "NG", msg))

    a = normalize({"angle_deg": 99, "axial_m": 1e9, "reverse": "yes"})
    check("範囲に収める(角度 30・軸方向 15000)・reverse は真偽値だけ", (a["angle_deg"], a["axial_m"], a["reverse"]) == (30.0, 15000.0, False))
    check("辞書でない・「置かない」(none)なら None", normalize({"none": True}) is None and normalize([1]) is None and normalize(None) is None)
    check("数でない値は既定(文字列の数も、ゲームと同じく既定)", normalize({"angle_deg": "abc", "axial_m": None})["angle_deg"] == 0.0 and normalize({"angle_deg": "5"})["angle_deg"] == 0.0)
    check("reverse = true を保つ・旧い kind は読み飛ばす", normalize({"kind": "axial", "reverse": True})["reverse"] is True and "kind" not in normalize({"kind": "axial"}))
    with tempfile.TemporaryDirectory() as d:
        meta = {"axial_cells": 30, "angle_cells": 10, "cell_m": 10.0, "sector_degrees": 60.0}
        with open(os.path.join(d, "meta.json"), "w", encoding="utf-8") as f:
            json.dump(meta, f)
        h = np.zeros(300, dtype="<f4")
        h[0] = 50.0
        h.tofile(os.path.join(d, "height.f32"))
        fl = np.zeros(300, dtype="u1")
        fl[5] = 4
        fl.tofile(os.path.join(d, "flags.u8"))
        html = build_html("tst", d, {"angle_deg": 1, "axial_m": 2, "reverse": True})
        check("HTML に、都市名・データが入る", "window.DATA" in html and "空港の編集: tst" in html and '"reverse": true' in html)
        check("写真が無くても作れる", '"photo": ""' in html)
        check("空港が無くても作れる", '"airport": null' in build_html("tst", d, None))
        png = blocked_overlay(h.reshape(30, 10), fl.reshape(30, 10))
        from PIL import Image
        im = Image.open(io.BytesIO(png))
        check("置けない所の PNG は、横 = 軸方向(15)・縦 = 角度(5)", im.size == (15, 5))
        px = im.load()
        check("高い所(先頭のセル)は赤", px[0, 0][0] == 220)
        check("奇数のセルの湖(flags[5] = 軸方向 0、角度 5)も、まとめた格子の青に出る", im.convert("RGBA").getpixel((0, 2))[2] == 230)
        g, w = grid_bytes(h.reshape(30, 10), fl.reshape(30, 10))
        check("判定用の格子: 高さは 0.1 m 単位(50 m → 500)・湖の印が残る", g[0, 0] == 500 and w[0, 2] == 1)
        check("端の山が無ければ空", mountain_zones(d) == [])
    # ゲーム(scripts/airport.gd)とページの JS で、同じ値を 2 か所に持つ定数が、食い違っていない
    import re
    gd_path = os.path.join(HERE, "..", "..", "scripts", "airport.gd")
    if not os.path.isfile(gd_path):                         # 編集用ツールの zip には、ゲームのスクリプトが無い。この照合は飛ばす
        print("  (scripts/airport.gd が無いので、ゲームとページの定数の照合は飛ばす)")
        print("airport_editor 自己検査: %s" % ("OK" if n[1] == 0 else "NG(%d)" % n[1]))
        return n[1]
    gd = open(gd_path, encoding="utf-8").read()
    js = PAGE
    pairs = {"RUNWAY_LENGTH_AXIAL": "RWY_AX", "RUNWAY_LENGTH_CIRC": "RWY_CIRC", "CROSS_S": "CROSS_S", "RUNWAY_WIDTH": "RWY_W", "END_MARGIN": "END_MARGIN",
             "ARM_AXIAL_T0": "ARM_AX_T0", "ARM_AXIAL_T1": "ARM_AX_T1", "ARM_CIRC_S_LO": "ARM_CIRC_S_LO", "ARM_CIRC_S_HI": "ARM_CIRC_S_HI", "TAXI_END_EXT": "TAXI_END_EXT", "EXIT_START": "EXIT_START", "EXIT_LENGTH": "EXIT_LENGTH", "CIRC_TAXIWAY_OFFSET": "CIRC_TW_OFF", "TAXIWAY_WIDTH": "TW_W", "TAXIWAY_OFFSET": "TW_OFF",
             "APRON_DEPTH": "APRON_DEPTH", "END_CLEARANCE": "END_CLEAR", "SECTOR_CLEARANCE_DEG": "SECTOR_CLEAR", "MAX_GROUND": "MAX_GROUND",
             "SAMPLE_STEP": "STEP", "CHECK_MARGIN": "CHECK_MARGIN", "TOWER_S": "TOWER_S", "TOWER_T": "TOWER_T",
             "ILS_TOUCHDOWN": "ILS_TD", "ILS_GLIDE_DEG": "ILS_GLIDE", "ILS_RANGE_AXIAL": "ILS_RANGE_AX", "ILS_RANGE_CIRC": "ILS_RANGE_CI"}
    bad = []
    for g, j in pairs.items():
        mg = re.search(r"^const %s := (-?[0-9.]+)" % g, gd, re.M)
        mj = re.search(r"\b%s = (-?[0-9.]+)" % j, js)
        if not mg or not mj or float(mg.group(1)) != float(mj.group(1)):
            bad.append("%s/%s: %s / %s" % (g, j, mg and mg.group(1), mj and mj.group(1)))
    check("ゲーム(airport.gd)とページ(JS)の定数が一致する(%d 個)%s" % (len(pairs), "" if not bad else "  食い違い: " + "; ".join(bad)), not bad)
    print("airport_editor 自己検査: %s" % ("OK" if n[1] == 0 else "NG(%d)" % n[1]))
    return n[1]


def main(argv):
    """Entry point (JP: 入口)."""
    if "--self-test" in argv:
        return self_test()
    args = [a for a in argv if not a.startswith("--")]
    opts = {}
    for k in ("--city", "--airport"):
        if k in argv:
            opts[k] = argv[argv.index(k) + 1]
            args = [a for a in args if a != opts[k]]
    if len(args) != 2 or "--city" not in opts:
        print(__doc__)
        return 2
    airport = None
    if opts.get("--airport") and os.path.exists(opts["--airport"]):
        with open(opts["--airport"], encoding="utf-8") as f:
            airport = json.load(f)
    html = build_html(opts["--city"], args[0], airport)
    with open(args[1], "w", encoding="utf-8") as f:
        f.write(html)
    print("編集ページを作った: %s" % args[1])
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
