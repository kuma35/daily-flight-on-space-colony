#!/usr/bin/env python3
"""Course editor: place air-race rings and gunnery balloons on one land strip.

JP: エアレースのリングと、射撃練習のバルーンを、都市(帯)ごとに置く編集ページを作る。
帯の航空写真(ライブラリの photo.webp)の上に、リング(くぐる向き = 方位とピッチつき)とバルーンを置く。
保存は、`city.py <都市> course` が配るサーバー(`map_server.py`)へ。保存先は `tools/plateau/plans/<都市>_course.json`。

使い方(普通は `python3 tools/city.py <都市> course`):
    python3 tools/plateau/course_editor.py <ライブラリのフォルダ> <出力 HTML> --city <名前> [--course <既存の JSON>]
    python3 -I tools/plateau/course_editor.py --self-test

ファイルの形(帯の座標。セクタに依存しない。ゲームは `TerrainField.load_course` が読む):
    {"version": 1, "city": "hamamatsu", "ring_radius_m": 10.0,
     "rings": [{"angle_deg": -3.2, "axial_m": -1200.0, "agl_m": 150.0, "heading_deg": 5.0, "pitch_deg": 0.0}, ...],
     "balloons": [{"angle_deg": 1.0, "axial_m": 2000.0, "agl_m": 120.0}, ...]}
  angle_deg = セクタの中心からの角度(-30〜30。スピンワードが正)、axial_m = コロニーの x(-15000〜15000)、
  agl_m = 地面からの高さ(m)、heading_deg = 0 が +x(軸方向)・90 がスピンワード、pitch_deg = 上向きが正。
  リングの並び順 = コースの順。中身は、ユーザーが決めた位置だけ(PLATEAU の値を含まない)。
HTML は、開いたブラウザが Leaflet(cdnjs)を読み込む。
"""
import base64
import io
import json
import os
import sys

import numpy as np

AXIAL_HALF = 15000.0
ANGLE_HALF = 30.0
ARC_PER_DEG = 3000.0 * np.pi / 180.0        # 内壁の弧の長さ(m / 度)
RING_RADIUS = 10.0
MIN_AGL = 15.0                            # 地面からの最低の高さ(m。ゲームの COURSE_MIN_AGL と同じ)


def _num(v, lo, hi, default):
    """Return float(v) clamped to [lo, hi], or default if it is not a number (JP: 数に直して範囲に収める)."""
    try:
        x = float(v)
    except (TypeError, ValueError):
        return default
    if x != x:                                # NaN
        return default
    return min(max(x, lo), hi)


def normalize(obj, city=""):
    """Return a clean course dict from any JSON value (JP: 読んだ JSON を、範囲に収めた形にする。壊れた要素は捨てる)."""
    out = {"version": 1, "city": city, "ring_radius_m": RING_RADIUS, "rings": [], "balloons": []}
    if not isinstance(obj, dict):
        return out
    out["ring_radius_m"] = _num(obj.get("ring_radius_m"), 3.0, 100.0, RING_RADIUS)
    for kind in ("rings", "balloons"):
        for e in obj.get(kind) or []:
            if not isinstance(e, dict):
                continue
            item = {"angle_deg": round(_num(e.get("angle_deg"), -ANGLE_HALF, ANGLE_HALF, 0.0), 4),
                    "axial_m": round(_num(e.get("axial_m"), -14500.0, 14500.0, 0.0), 1),
                    "agl_m": round(_num(e.get("agl_m"), MIN_AGL, 2000.0, 100.0), 1)}
            if kind == "rings":
                item["heading_deg"] = round(((_num(e.get("heading_deg"), -1e6, 1e6, 0.0) + 180.0) % 360.0) - 180.0, 1)
                item["pitch_deg"] = round(_num(e.get("pitch_deg"), -80.0, 80.0, 0.0), 1)
            out[kind].append(item)
    return out


def read_strip(lib):
    """Read meta / heights / photo of a library folder (JP: ライブラリの帯の meta・高さ・写真を読む)."""
    with open(os.path.join(lib, "meta.json"), encoding="utf-8") as f:
        meta = json.load(f)
    nx, na = int(meta["axial_cells"]), int(meta["angle_cells"])
    h = np.fromfile(os.path.join(lib, "height.f32"), dtype="<f4")
    if h.size != nx * na:
        raise SystemExit("height.f32 の大きさが meta.json と合わない: %s" % lib)
    return meta, h.reshape(nx, na)


def photo_jpeg(lib, width=6000):
    """Return the strip photo as a JPEG (bytes), or None (JP: 帯の写真を、縮小した JPEG にする。無ければ None)."""
    p = os.path.join(lib, "photo.webp")
    if not os.path.exists(p):
        return None
    from PIL import Image
    im = Image.open(p).convert("RGBA")
    bg = Image.new("RGBA", im.size, (40, 40, 40, 255))
    bg.alpha_composite(im)
    im = bg.convert("RGB")
    if im.width > width:
        im = im.resize((width, max(1, round(im.height * width / im.width))), Image.LANCZOS)
    buf = io.BytesIO()
    im.save(buf, "JPEG", quality=80)
    return buf.getvalue()


def height_grid(h, stride=5):
    """Downsample heights to int16 metres (JP: 高さを、間引いて int16 m の列にする。stride セルごと)."""
    g = np.rint(h[::stride, ::stride]).astype("<i2")
    return g


def build_html(city, lib, course):
    """Return the editor page (JP: 編集ページの HTML)."""
    meta, h = read_strip(lib)
    g = height_grid(h)
    jpg = photo_jpeg(lib)
    data = {
        "city": city,
        "course": normalize(course, city),
        "grid": {"nx": int(g.shape[0]), "na": int(g.shape[1]), "stride": 5, "cell_m": float(meta.get("cell_m", 10.0)),
                 "angle_cells": int(meta["angle_cells"]), "b64": base64.b64encode(g.tobytes()).decode("ascii")},
        "photo": ("data:image/jpeg;base64," + base64.b64encode(jpg).decode("ascii")) if jpg else "",
        "sector_degrees": float(meta.get("sector_degrees", 60.0)),
    }
    return PAGE.replace("/*DATA*/", "window.DATA = " + json.dumps(data, ensure_ascii=False) + ";", 1).replace("__CITY__", city)


PAGE = r"""<!doctype html>
<html lang="ja"><head><meta charset="utf-8"><title>コースの編集: __CITY__</title>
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
#list div{padding:3px 6px;border:1px solid #ccc;margin:2px 0;cursor:pointer;background:#fff}
#list div.sel{background:#fe9;border-color:#c90}
#form label{display:block;margin:3px 0}
#form input{width:90px}
.warn{color:#b00;font-weight:bold}
.mk{border-radius:50%;color:#fff;font-weight:bold;text-align:center;font-size:12px;border:2px solid #fff;box-sizing:border-box}
.ring{background:#09c}.ring.next{background:#e90}.ring.sel{background:#f33}
.bal{background:#c3c;border-radius:4px}.bal.sel{background:#f33}
#st{padding:2px 8px;background:#eee;font-size:12px}
</style></head><body>
<div id="bar">
 <b>コース: __CITY__</b>
 <button id="m_sel" class="on">選択・移動</button><button id="m_ring">リングを置く</button><button id="m_bal">バルーンを置く</button>
 <button id="aim">リングの向きを、次のリングへそろえる</button>
 <button id="save">保存</button>
 <button id="savequit" style="display:none">保存して終了</button><button id="quit" style="display:none">保存せずに中断</button>
 <span id="msg"></span>
</div>
<div id="main"><div id="map"></div>
<div id="side"><div id="warn" class="warn"></div>
 <div id="form"></div><hr><b>リング(コースの順)</b><div id="list"></div><hr><b>バルーン</b><div id="blist"></div>
 <hr><small>操作: 「リングを置く」→地図をクリック。マーカーはドラッグで動かす。選んだリングは、矢印の先の○をドラッグして、くぐる向きを変える。
 高さは地面からの高さ(ft)。出発は、最初のリングの 600 m 手前(リングが +x 向きなら +x へ向かう。−x 向きなら反対)。
 地図の横 = 軸方向(右が +x)、縦 = 角度(下がスピンワード側)。</small></div></div>
<div id="st">カーソル: -</div>
<script src="https://cdnjs.cloudflare.com/ajax/libs/leaflet/1.9.4/leaflet.js"></script>
<script>
/*DATA*/
const ARC = 3000 * Math.PI / 180, FT = 0.3048, HALF_AX = 15000, HALF_AN = 30;
const D = window.DATA, C = D.course;
const rings = C.rings.map(r => Object.assign({}, r)), bals = C.balloons.map(b => Object.assign({}, b));
let sel = null, mode = "sel";                        // sel = {k: "r"|"b", i}
// 地面の高さ(m)。間引いた格子の最も近い値
const gb = atob(D.grid.b64), gdv = new DataView(new ArrayBuffer(gb.length));
for (let i = 0; i < gb.length; i++) gdv.setUint8(i, gb.charCodeAt(i));
function ground(axial, angle) {
  const i = Math.round(((axial + HALF_AX) / D.grid.cell_m - 0.5) / D.grid.stride);
  const j = Math.round(((angle + HALF_AN) / (2 * HALF_AN / D.grid.angle_cells) - 0.5) / D.grid.stride);
  const ii = Math.min(Math.max(i, 0), D.grid.nx - 1), jj = Math.min(Math.max(j, 0), D.grid.na - 1);
  return gdv.getInt16((ii * D.grid.na + jj) * 2, true);
}
const toLL = (axial, angle) => [-angle * ARC, axial];
const fromLL = ll => ({axial: ll.lng, angle: -ll.lat / ARC});
const clampAx = x => Math.min(Math.max(x, -14500), 14500), clampAn = a => Math.min(Math.max(a, -HALF_AN), HALF_AN);
const map = L.map("map", {crs: L.CRS.Simple, minZoom: -6, maxZoom: 3, zoomSnap: 0.25, attributionControl: false});
const b = [[HALF_AN * ARC, -HALF_AX], [-HALF_AN * ARC, HALF_AX]];
if (D.photo) L.imageOverlay(D.photo, b).addTo(map);
L.rectangle(b, {color: "#fff", weight: 1, fill: false}).addTo(map);
map.fitBounds(b);
const layer = L.layerGroup().addTo(map);
function headingOf(r) { return r.heading_deg * Math.PI / 180; }
function arrowEnd(r, len) { const h = headingOf(r); return [-(r.angle_deg * ARC) - Math.sin(h) * len, r.axial_m + Math.cos(h) * len]; }
function icon(cls, text) { return L.divIcon({className: "", html: '<div class="mk ' + cls + '" style="width:26px;height:26px;line-height:22px">' + text + '</div>', iconSize: [26, 26], iconAnchor: [13, 13]}); }
function nextIdx() { return rings.length ? 0 : -1; }
// 縮尺にかかわらず、向きの線は画面上で約 80 px(地図の縮尺が小さくても短くならず、大きくしても長くなりすぎない。最短 20 m)。実際のリングの大きさ・間隔とは関係なく、見やすさだけ
function lineLen() { return Math.max(20, 80 / Math.pow(2, map.getZoom())); }
// マーカー(リング・バルーン)が、縮尺が小さいと重なる。画面上で 28 px 以上離れるよう、アイコンだけを動かす(本当の位置は、細い線と小さな点で示す。ドラッグして放した所が、新しい位置)
function declutter(items) {
  const R = 28, pts = items.map(it => { const p = map.latLngToLayerPoint(it.ll); return {x: p.x, y: p.y}; });
  for (let iter = 0; iter < 40; iter++) {
    let moved = false;
    for (let a = 0; a < pts.length; a++) for (let c = a + 1; c < pts.length; c++) {
      let dx = pts[c].x - pts[a].x, dy = pts[c].y - pts[a].y, d = Math.hypot(dx, dy);
      if (d >= R) continue;
      if (d < 0.01) { const ang = a * 2.399963 + c; dx = Math.cos(ang); dy = Math.sin(ang); d = 1; }
      const push = (R - d) / 2, ux = dx / d, uy = dy / d;
      pts[a].x -= ux * push; pts[a].y -= uy * push; pts[c].x += ux * push; pts[c].y += uy * push; moved = true;
    }
    if (!moved) break;
  }
  return pts.map((p, i) => ({shown: map.layerPointToLatLng(L.point(p.x, p.y)), moved: Math.hypot(p.x - map.latLngToLayerPoint(items[i].ll).x, p.y - map.latLngToLayerPoint(items[i].ll).y) > 3}));
}
function draw() {
  layer.clearLayers();
  const items = rings.map((r, i) => ({k: "r", i, ll: toLL(r.axial_m, r.angle_deg)})).concat(bals.map((q, i) => ({k: "b", i, ll: toLL(q.axial_m, q.angle_deg)})));
  const dc = declutter(items), shownOf = {};
  items.forEach((it, n) => { shownOf[it.k + it.i] = dc[n]; if (dc[n].moved) {
    L.polyline([it.ll, dc[n].shown], {color: "#fff", weight: 1, opacity: 0.8}).addTo(layer);
    L.circleMarker(it.ll, {radius: 3, color: "#fff", weight: 1, fillColor: it.k === "r" ? "#09c" : "#c3c", fillOpacity: 1, interactive: false}).addTo(layer); } });
  if (rings.length > 1) L.polyline(rings.map(r => toLL(r.axial_m, r.angle_deg)), {color: "#fc3", weight: 2, dashArray: "6 6"}).addTo(layer);
  if (rings.length) {                                  // 出発
    const r = rings[0], s = Math.cos(headingOf(r)) >= 0 ? 1 : -1;
    L.circleMarker(toLL(r.axial_m - s * 600, r.angle_deg), {radius: 6, color: "#0f0", fillOpacity: 0.8}).bindTooltip("出発").addTo(layer);
  }
  rings.forEach((r, i) => {
    const issel = sel && sel.k === "r" && sel.i === i;
    const ae = arrowEnd(r, lineLen());
    L.polyline([toLL(r.axial_m, r.angle_deg), ae], {color: "#fff", weight: 7, opacity: 0.9}).addTo(layer);                         // 白い縁取り(写真の上でも見える)
    L.polyline([toLL(r.axial_m, r.angle_deg), ae], {color: issel ? "#f33" : "#0cf", weight: 4}).addTo(layer);
    const m = L.marker(shownOf["r" + i].shown, {icon: icon("ring" + (i === 0 ? " next" : "") + (issel ? " sel" : ""), i + 1), draggable: true}).addTo(layer);
    m.on("click", () => select("r", i));
    m.on("dragstart", e => { m._from = e.target.getLatLng(); });
    m.on("dragend", e => { const d = e.target.getLatLng(), s = m._from || d, t = toLL(r.axial_m, r.angle_deg);        // アイコンが動かした分だけ、本当の位置を動かす(ずらして表示したアイコンを少し動かしても、飛ばない)
      const p = fromLL(L.latLng(t[0] + (d.lat - s.lat), t[1] + (d.lng - s.lng))); r.axial_m = clampAx(p.axial); r.angle_deg = clampAn(p.angle); select("r", i); });
    if (issel) {
      const hm = L.marker(ae, {icon: icon("ring sel", "↗"), draggable: true}).addTo(layer);
      hm.on("drag", e => { const q = fromLL(e.target.getLatLng()); const dx = q.axial - r.axial_m, dy = (q.angle - r.angle_deg) * ARC;
        r.heading_deg = Math.round(Math.atan2(dy, dx) * 1800 / Math.PI) / 10; renderForm(); renderLists(); });
      hm.on("dragend", () => draw());
    }
  });
  bals.forEach((q, i) => {
    const issel = sel && sel.k === "b" && sel.i === i;
    const m = L.marker(shownOf["b" + i].shown, {icon: icon("bal" + (issel ? " sel" : ""), "B"), draggable: true}).addTo(layer);
    m.on("click", () => select("b", i));
    m.on("dragstart", e => { m._from = e.target.getLatLng(); });
    m.on("dragend", e => { const d = e.target.getLatLng(), s = m._from || d, t = toLL(q.axial_m, q.angle_deg);
      const p = fromLL(L.latLng(t[0] + (d.lat - s.lat), t[1] + (d.lng - s.lng))); q.axial_m = clampAx(p.axial); q.angle_deg = clampAn(p.angle); select("b", i); });
  });
  renderLists(); renderForm(); renderWarn();
}
function ftOf(m) { return Math.round(m / FT); }
function renderLists() {
  const l = document.getElementById("list"); l.innerHTML = "";
  rings.forEach((r, i) => { const d = document.createElement("div"); d.className = sel && sel.k === "r" && sel.i === i ? "sel" : "";
    d.textContent = (i + 1) + ". 高さ " + ftOf(r.agl_m) + " ft  方位 " + r.heading_deg + "°  ピッチ " + r.pitch_deg + "°  x " + Math.round(r.axial_m);
    d.onclick = () => select("r", i); l.appendChild(d); });
  const bl = document.getElementById("blist"); bl.innerHTML = "";
  bals.forEach((q, i) => { const d = document.createElement("div"); d.className = sel && sel.k === "b" && sel.i === i ? "sel" : "";
    d.textContent = "B" + (i + 1) + ". 高さ " + ftOf(q.agl_m) + " ft  x " + Math.round(q.axial_m); d.onclick = () => select("b", i); bl.appendChild(d); });
}
function renderWarn() {
  let w = "";
  if (rings.length) { const r = rings[0]; if (Math.abs(Math.cos(headingOf(r)) * Math.cos(r.pitch_deg * Math.PI / 180)) < 0.3) w = "最初のリングが、軸方向(±x)を向いていない。出発の向きは ±x だけなので、リングの手前から入れない。"; }
  document.getElementById("warn").textContent = w;
}
function field(label, key, o, step) {
  const lab = document.createElement("label"); lab.textContent = label + " ";
  const inp = document.createElement("input"); inp.type = "number"; inp.step = step || "any";
  inp.value = key === "agl_ft" ? ftOf(o.agl_m) : o[key];
  inp.onchange = () => { let v = parseFloat(inp.value); if (isNaN(v)) return;
    if (key === "agl_ft") o.agl_m = Math.min(Math.max(v * FT, 15), 2000);
    else if (key === "axial_m") o.axial_m = clampAx(v);
    else if (key === "angle_deg") o.angle_deg = clampAn(v);
    else if (key === "pitch_deg") o.pitch_deg = Math.min(Math.max(v, -80), 80);
    else if (key === "heading_deg") o.heading_deg = ((v + 180) % 360 + 360) % 360 - 180;
    draw(); };
  lab.appendChild(inp); return lab;
}
function renderForm() {
  const f = document.getElementById("form"); f.innerHTML = "";
  if (!sel) { f.textContent = "(マーカーを選ぶと、ここで数値を直せる)"; return; }
  const o = sel.k === "r" ? rings[sel.i] : bals[sel.i];
  if (!o) { sel = null; return; }
  const t = document.createElement("b"); t.textContent = sel.k === "r" ? "リング " + (sel.i + 1) : "バルーン B" + (sel.i + 1); f.appendChild(t);
  f.appendChild(field("地面からの高さ(ft)", "agl_ft", o, 10));
  const g = document.createElement("div"); g.textContent = "地面の標高(ゲームの床から): " + ftOf(ground(o.axial_m, o.angle_deg)) + " ft"; f.appendChild(g);
  f.appendChild(field("軸方向 x(m)", "axial_m", o, 10)); f.appendChild(field("角度(度。セクタ中心から)", "angle_deg", o, 0.01));
  if (sel.k === "r") { f.appendChild(field("方位(度。0=+x、90=スピンワード)", "heading_deg", o, 1)); f.appendChild(field("ピッチ(度。上が正)", "pitch_deg", o, 1)); }
  const row = document.createElement("div");
  const btn = (txt, fn) => { const x = document.createElement("button"); x.textContent = txt; x.onclick = fn; row.appendChild(x); };
  const arr = sel.k === "r" ? rings : bals;
  btn("削除", () => { arr.splice(sel.i, 1); sel = null; draw(); });
  if (sel.k === "r") { btn("前へ", () => { if (sel.i > 0) { [arr[sel.i - 1], arr[sel.i]] = [arr[sel.i], arr[sel.i - 1]]; sel.i--; draw(); } });
    btn("後へ", () => { if (sel.i < arr.length - 1) { [arr[sel.i + 1], arr[sel.i]] = [arr[sel.i], arr[sel.i + 1]]; sel.i++; draw(); } }); }
  f.appendChild(row);
}
function select(k, i) { sel = {k, i}; draw(); }
map.on("zoomend", () => draw());                       // 縮尺が変わったら、向きの線の長さ・マーカーの間隔を、画面上の大きさに合わせて引き直す
function setMode(m) { mode = m; for (const id of ["sel", "ring", "bal"]) document.getElementById("m_" + id).className = id === m ? "on" : ""; map.getContainer().style.cursor = m === "sel" ? "" : "crosshair"; }
document.getElementById("m_sel").onclick = () => setMode("sel"); document.getElementById("m_ring").onclick = () => setMode("ring"); document.getElementById("m_bal").onclick = () => setMode("bal");
map.on("click", e => {
  if (mode === "sel") return;
  const p = fromLL(e.latlng); if (Math.abs(p.angle) > HALF_AN || Math.abs(p.axial) > 14500) return;
  const g0 = ground(p.axial, p.angle);
  if (mode === "ring") {
    const prev = rings.length ? rings[rings.length - 1] : null;
    let h = 0; if (prev) h = Math.round(Math.atan2((p.angle - prev.angle_deg) * ARC, p.axial - prev.axial_m) * 1800 / Math.PI) / 10;
    rings.push({angle_deg: +p.angle.toFixed(4), axial_m: +p.axial.toFixed(1), agl_m: prev ? prev.agl_m : 150, heading_deg: h, pitch_deg: 0});
    select("r", rings.length - 1);
  } else {
    bals.push({angle_deg: +p.angle.toFixed(4), axial_m: +p.axial.toFixed(1), agl_m: 120}); select("b", bals.length - 1);
  }
});
map.on("mousemove", e => { const p = fromLL(e.latlng); document.getElementById("st").textContent = "カーソル: x " + Math.round(p.axial) + " m  角度 " + p.angle.toFixed(2) + "°  地面 " + ftOf(ground(p.axial, p.angle)) + " ft(床から)"; });
document.getElementById("aim").onclick = () => {                       // 各リングを、次のリングへ向ける(最後は、一つ前と同じ向き)
  for (let i = 0; i < rings.length - 1; i++) { const a = rings[i], n = rings[i + 1];
    a.heading_deg = Math.round(Math.atan2((n.angle_deg - a.angle_deg) * ARC, n.axial_m - a.axial_m) * 1800 / Math.PI) / 10; }
  if (rings.length > 1) rings[rings.length - 1].heading_deg = rings[rings.length - 2].heading_deg;
  draw();
};
function payload() { return JSON.stringify({version: 1, city: D.city, ring_radius_m: C.ring_radius_m, rings, balloons: bals}, null, 1); }
function say(t) { document.getElementById("msg").textContent = t; }
function save() {
  if (!window.SAVE_ENDPOINT) { const a = document.createElement("a"); a.href = URL.createObjectURL(new Blob([payload()], {type: "application/json"})); a.download = D.city + "_course.json"; a.click(); return Promise.resolve(true); }
  return fetch(window.SAVE_ENDPOINT + "?name=" + encodeURIComponent(D.city + "_course.json"), {method: "POST", headers: {"Content-Type": "application/json", "X-Save-Token": window.SAVE_TOKEN || ""}, body: payload()})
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

    c = normalize({"ring_radius_m": 500, "rings": [{"angle_deg": 99, "axial_m": 1e9, "agl_m": -5, "heading_deg": 270, "pitch_deg": 99}, "x", {"angle_deg": "abc"}],
                   "balloons": [{"angle_deg": 1, "axial_m": 2, "agl_m": 3, "heading_deg": 7}]}, "t")
    r0 = c["rings"][0]
    check("範囲に収める(角度 30・軸方向 14500・高さ 15・ピッチ 80・半径 100)", (r0["angle_deg"], r0["axial_m"], r0["agl_m"], r0["pitch_deg"], c["ring_radius_m"]) == (30.0, 14500.0, 15.0, 80.0, 100.0))
    check("方位は -180〜180 に直す(270 → -90)", r0["heading_deg"] == -90.0)
    check("数でない要素は捨て、壊れた値は既定", len(c["rings"]) == 2 and c["rings"][1]["angle_deg"] == 0.0)
    check("バルーンに方位・ピッチは付けない", "heading_deg" not in c["balloons"][0])
    check("壊れた JSON(辞書でない)は空のコース", normalize([1, 2])["rings"] == [] and normalize(None)["balloons"] == [])
    with tempfile.TemporaryDirectory() as d:
        meta = {"axial_cells": 30, "angle_cells": 10, "cell_m": 10.0, "sector_degrees": 60.0}
        with open(os.path.join(d, "meta.json"), "w", encoding="utf-8") as f:
            json.dump(meta, f)
        np.arange(300, dtype="<f4").tofile(os.path.join(d, "height.f32"))
        html = build_html("tst", d, {"rings": [{"angle_deg": 1, "axial_m": 2, "agl_m": 3, "heading_deg": 4, "pitch_deg": 5}]})
        check("HTML に、都市名・データが入る", "window.DATA" in html and "コースの編集: tst" in html and '"heading_deg": 4.0' in html)
        check("写真が無くても作れる", '"photo": ""' in html)
        meta2, h = read_strip(d)
        check("高さを読める", h.shape == (30, 10) and h[1, 0] == 10.0)
        with open(os.path.join(d, "height.f32"), "wb") as f:
            f.write(b"123")
        try:
            read_strip(d)
            check("大きさが合わない height.f32 は止める", False)
        except SystemExit:
            check("大きさが合わない height.f32 は止める", True)
    print("course_editor 自己検査: %s" % ("OK" if n[1] == 0 else "NG(%d)" % n[1]))
    return n[1]


def main(argv):
    """Entry point (JP: 入口)."""
    if "--self-test" in argv:
        return self_test()
    args = [a for a in argv if not a.startswith("--")]
    opts = {}
    for k in ("--city", "--course"):
        if k in argv:
            opts[k] = argv[argv.index(k) + 1]
            args = [a for a in args if a != opts[k]]
    if len(args) != 2 or "--city" not in opts:
        print(__doc__)
        return 2
    course = None
    if opts.get("--course") and os.path.exists(opts["--course"]):
        with open(opts["--course"], encoding="utf-8") as f:
            course = json.load(f)
    html = build_html(opts["--city"], args[0], course)
    with open(args[1], "w", encoding="utf-8") as f:
        f.write(html)
    print("編集ページを作った: %s" % args[1])
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
