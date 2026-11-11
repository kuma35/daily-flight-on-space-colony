"""Make a local HTML planner to place the land strip (position, angle, length, direction) on the aerial photo.

JP: 陸(帯。幅 3.14 km × 長さ 30 km)を、航空写真の地図の上で、**位置・向き(方位)・長さ・向き(どちらが軸の始め = 北側か)**を動かして決めるための、
ローカルの HTML を作る(地形の切り出し計画ツール。2026-11-11。ユーザーのメモ: 豊橋の切り直し・汎用ツール・複数エリアの連結)。
地図には、次を重ねて出す:
  - いまの切り出し(帯のフォルダの `pieces`。片の枠)
  - 目印(駅・町など。`--landmarks` の JSON)と、**目印ごとの帯の中の位置**(軸方向・横。帯の中に入るか)
  - PLATEAU のデータがある範囲: 建物(LOD0/1)の 3 次メッシュ、LOD2(テクスチャの `appearance` があるメッシュ)、地形(DEM)。複数の市(ZIP)を重ねる
  - LOD2 の建物の位置(`--lod2-dots` の GML のフォルダから)
  - **提案の帯**(ドラッグ・入力で動かす): 中心・方位・長さ。幅は 3.14 km(R·π/3)。「軸を反転」で始め ↔ 終わり。
    帯の中の建物メッシュ・LOD2・地形のメッシュの数(取得するデータの量の目安)。
計画は「計画を保存」で `<land>_cut_plan.json`(ダウンロード)になる。その後、計画から、データの取得・切り出しをする(別のツール)。

**ローカルのファイルとして作る(公開しない)**: 出力は git の外。PLATEAU 由来の位置(建物のフットプリントの中心)を含むので、問い合わせ B の回答前は、
claude.ai の Artifact などへ載せない。HTML は、開いたブラウザが、Leaflet(cdnjs)と地理院タイルを読み込む。

使い方:
    python3 -I tools/plateau/cut_planner.py <出力の HTML> --land toyohashi --sector 4 --coverage <coverage.json> [--strip <帯のフォルダ> --region <地域格子のフォルダ>]
        [--lod2-dots <建物 GML のフォルダ>] [--landmarks <JSON>] [--plan <計画 JSON>]
  coverage.json: {"<市の名前>": {"bldg": [3 次メッシュ(8 桁)], "lod2": [...], "dem": [2 次(6 桁)または 3 次(8・9 桁)メッシュ]}}(`cut_planner_coverage` で作る)
"""
import glob
import json
import math
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bldg_to_strip as B  # noqa: E402
from bldg_fetch import mesh3_bounds  # noqa: E402
from dem_to_grid import check_outside_git  # noqa: E402

R = 3000.0
WIDTH = math.pi * R / 3
DEFAULT_LANDMARKS = {
    "toyohashi": [
        {"name": "豊橋駅", "lat": 34.7629, "lon": 137.3829},
        {"name": "豊橋市瓦町", "lat": 34.760494, "lon": 137.409164},
        {"name": "豊橋市豊清町", "lat": 34.713001, "lon": 137.470367},
        {"name": "新所原駅(湖西市)", "lat": 34.72302, "lon": 137.48447},
    ]
}


def mesh_rect(code):
    """Return (lat0, lon0, lat1, lon1) of a mesh code: 2nd (6 digits), 3rd (8) or a half-mesh of the 3rd (9)."""
    if len(code) == 6:
        lat = int(code[0:2]) / 1.5 + int(code[4]) * 5 / 60
        lon = 100.0 + int(code[2:4]) + int(code[5]) * 7.5 / 60
        return lat, lon, lat + 5 / 60, lon + 7.5 / 60
    return mesh3_bounds(code[:8])


PAGE = """<!doctype html>
<html lang="ja"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>切り出し計画(__LAND__)</title>
<link rel="stylesheet" href="https://cdnjs.cloudflare.com/ajax/libs/leaflet/1.9.4/leaflet.css">
<style>
 :root{color-scheme:light dark}
 body{margin:0;font:14px/1.5 system-ui,sans-serif;display:flex;height:100vh}
 #map{flex:1}
 #side{width:420px;overflow:auto;padding:8px 12px;border-left:1px solid #8884;box-sizing:border-box}
 h1{font-size:16px;margin:0 0 4px}
 label{display:block;margin:2px 0}
 input[type=number]{width:110px}
 button{margin:4px 4px 4px 0;padding:3px 9px}
 table{border-collapse:collapse;width:100%;font-size:13px}
 td,th{border-bottom:1px solid #8883;padding:2px 4px;text-align:left}
 .ok{color:#080}.ng{color:#c00;font-weight:bold}
 .note{font-size:12px;opacity:.75}
 .lab{background:#fffd;border:1px solid #333;border-radius:3px;padding:0 3px;font:bold 12px sans-serif;color:#000;white-space:nowrap}
 fieldset{margin:6px 0;padding:4px 8px;border:1px solid #8884}
 legend{font-size:12px}
</style></head><body>
<div id="map"></div>
<div id="side">
 <h1>切り出し計画(__LAND__ / セクタ __SECTOR__)</h1>
 <div class="note">提案の帯(橙の太線): 幅 3.14 km。<b>赤い矢印 = 軸の向き(始め → 終わり)</b>。始め(x = −15 km)がコロニーの北側。ドラッグで中心を動かす。</div>
 <fieldset><legend>提案の帯</legend>
  <label>中心の緯度 <input id="lat" type="number" step="0.0001"> 経度 <input id="lon" type="number" step="0.0001"></label>
  <label>方位(軸の向き。北 0°・東 90°) <input id="brg" type="number" step="1"> ° <button id="flip">軸を反転(+180°)</button></label>
  <label>長さ <input id="len" type="number" step="1" min="1" max="30"> km(コロニーは 30 km)</label>
  <button id="reset">提案に戻す</button><button id="save">計画を保存(JSON)</button><button id="load">読み込み</button>
  <input id="file" type="file" accept=".json,application/json" hidden>
 </fieldset>
 <div id="stats"></div>
 <fieldset><legend>目印の、帯の中の位置(軸方向は始めから。横は右 = スピンワード側が +)</legend><table id="lm"></table></fieldset>
 <fieldset><legend>表示</legend>
  <label><input type="checkbox" id="vCur" checked> いまの切り出し(片の枠)</label>
  <label><input type="checkbox" id="vB" checked> 建物(LOD1)のメッシュ</label>
  <label><input type="checkbox" id="vL2" checked> LOD2 のメッシュ / 建物</label>
  <label><input type="checkbox" id="vD"> 地形(DEM)のメッシュ</label>
 </fieldset>
 <div class="note">地図: 地理院タイル。データの範囲: 3D都市モデル(PLATEAU。国土交通省)の配布 ZIP の目次から。</div>
</div>
<script src="https://cdnjs.cloudflare.com/ajax/libs/leaflet/1.9.4/leaflet.js"></script>
<script>
const D = __DATA__;
const MLAT = 111000.0, MLON = 111320.0 * Math.cos(D.start.lat * Math.PI / 180);
const W = D.width, HALF_W = W / 2;
const KEY = "cut_plan_v1_" + D.land;
const rad = d => d * Math.PI / 180;
const map = L.map("map", {maxZoom: 19}).fitBounds(D.bounds);
L.tileLayer("https://cyberjapandata.gsi.go.jp/xyz/seamlessphoto/{z}/{x}/{y}.jpg", {attribution: '<a href="https://maps.gsi.go.jp/development/ichiran.html">地理院タイル</a>', maxZoom: 19, maxNativeZoom: 18}).addTo(map);
const COL = {toyohashi: "#08f", kosai: "#0a6", toyokawa: "#c60"};
// ---- データの範囲 ----
const layers = {vB: L.layerGroup().addTo(map), vL2: L.layerGroup().addTo(map), vD: L.layerGroup(), vCur: L.layerGroup().addTo(map)};
const meshes = [];
for (const city in D.coverage) {
  const c = D.coverage[city], col = COL[city] || "#888";
  (c.bldg_rects || []).forEach(r => { L.rectangle([[r[0], r[1]], [r[2], r[3]]], {color: col, weight: 1, fillOpacity: .06}).addTo(layers.vB); meshes.push({kind: "bldg", city, c: [(r[0] + r[2]) / 2, (r[1] + r[3]) / 2]}); });
  (c.lod2_rects || []).forEach(r => { L.rectangle([[r[0], r[1]], [r[2], r[3]]], {color: "#d00", weight: 1, fillOpacity: .18}).addTo(layers.vL2); meshes.push({kind: "lod2", city, c: [(r[0] + r[2]) / 2, (r[1] + r[3]) / 2]}); });
  (c.dem_rects || []).forEach(r => { L.rectangle([[r[0], r[1]], [r[2], r[3]]], {color: col, weight: 1, fill: false, dashArray: "2 4"}).addTo(layers.vD); meshes.push({kind: "dem", city, c: [(r[0] + r[2]) / 2, (r[1] + r[3]) / 2]}); });
}
(D.lod2_dots || []).forEach(p => L.circleMarker(p, {radius: 2, color: "#f0f", weight: 1, fillOpacity: .8}).addTo(layers.vL2));
(D.current || []).forEach((b, i) => { L.rectangle(b, {color: "#fff", weight: 2, fill: false, dashArray: "8 5"}).addTo(layers.vCur).bindTooltip("いまの切り出し 片 " + i); });
// ---- 目印 ----
D.landmarks.forEach(m => { m.mk = L.marker([m.lat, m.lon], {icon: L.divIcon({className: "", html: '<span class="lab">★ ' + m.name + "</span>", iconSize: [0, 0]})}).addTo(map); });
// ---- 提案の帯 ----
let plan = Object.assign({}, D.start);
try { const s = JSON.parse(localStorage.getItem(KEY) || "null"); if (s && s.base === D.base) plan = s.plan; } catch (e) {}
const strip = L.polygon([[0, 0]], {color: "#f80", weight: 4, fillOpacity: .12}).addTo(map);
const axis = L.polyline([[0, 0]], {color: "#e00", weight: 4}).addTo(map);
const head = L.marker([0, 0], {icon: L.divIcon({className: "", html: '<span class="lab" style="background:#fc8">始め(x=−15 km。北側)</span>', iconSize: [0, 0]})}).addTo(map);
const tail = L.marker([0, 0], {icon: L.divIcon({className: "", html: '<span class="lab" style="background:#fc8">終わり(x=+15 km)</span>', iconSize: [0, 0]})}).addTo(map);
const ticks = L.layerGroup().addTo(map);
const centre = L.marker([plan.lat, plan.lon], {draggable: true, title: "ドラッグで中心を動かす"}).addTo(map);
const ll = (p, a, l) => { // 中心から、軸方向 a(m)・右へ l(m)の点の [lat, lon]
  const b = rad(plan.bearing), ux = Math.sin(b), uy = Math.cos(b), rx = Math.cos(b), ry = -Math.sin(b);
  return [plan.lat + (a * uy + l * ry) / MLAT, plan.lon + (a * ux + l * rx) / MLON];
};
function toStrip(lat, lon) { // 点の、軸方向(中心から)・横(右が +)(m)
  const dx = (lon - plan.lon) * MLON, dy = (lat - plan.lat) * MLAT, b = rad(plan.bearing);
  return [dx * Math.sin(b) + dy * Math.cos(b), dx * Math.cos(b) - dy * Math.sin(b)];
}
function refresh() {
  const L2 = plan.length / 2;
  strip.setLatLngs([ll(0, -L2, -HALF_W), ll(0, -L2, HALF_W), ll(0, L2, HALF_W), ll(0, L2, -HALF_W)]);
  axis.setLatLngs([ll(0, -L2, 0), ll(0, L2, 0)]);
  head.setLatLng(ll(0, -L2, 0)); tail.setLatLng(ll(0, L2, 0)); centre.setLatLng([plan.lat, plan.lon]);
  ticks.clearLayers();
  for (let k = -15000; k <= 15000; k += 5000) if (Math.abs(k) <= L2) L.polyline([ll(0, k, -HALF_W), ll(0, k, HALF_W)], {color: "#f80", weight: 2, dashArray: "4 4"}).addTo(ticks).bindTooltip("軸方向 " + k / 1000 + " km");
  document.getElementById("lat").value = plan.lat.toFixed(5); document.getElementById("lon").value = plan.lon.toFixed(5);
  document.getElementById("brg").value = Math.round(plan.bearing * 10) / 10; document.getElementById("len").value = (plan.length / 1000).toFixed(1);
  // 目印
  const t = document.getElementById("lm"); t.innerHTML = "<tr><th>目印</th><th>軸方向</th><th>横</th><th></th></tr>";
  D.landmarks.forEach(m => { const [a, l] = toStrip(m.lat, m.lon); const x = a + L2 - 15000 + 15000 - L2; const ax = a + 0; const inside = Math.abs(l) <= HALF_W && Math.abs(a) <= L2;
    t.innerHTML += "<tr><td>" + esc(m.name) + "</td><td>" + ((a + L2) / 1000 - 15).toFixed(2) + " km</td><td>" + (l / 1000).toFixed(2) + " km</td><td class='" + (inside ? "ok" : "ng") + "'>" + (inside ? "中" : "外") + "</td></tr>"; });
  // 帯の中のメッシュ
  const cnt = {}; meshes.forEach(m => { const [a, l] = toStrip(m.c[0], m.c[1]); if (Math.abs(a) <= L2 + 700 && Math.abs(l) <= HALF_W + 700) { const k = m.kind + ":" + m.city; cnt[k] = (cnt[k] || 0) + 1; } });
  const names = {bldg: "建物(LOD1)メッシュ", lod2: "LOD2 メッシュ", dem: "地形(DEM)メッシュ"};
  document.getElementById("stats").innerHTML = "<div class='note'>帯(+ 余白 0.7 km)にかかるデータのメッシュ数(取得する量の目安):</div>" + Object.keys(cnt).sort().map(k => names[k.split(":")[0]] + "(" + k.split(":")[1] + "): " + cnt[k]).join("<br>");
  try { localStorage.setItem(KEY, JSON.stringify({base: D.base, plan})); } catch (e) {}
}
const esc = t => String(t).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
centre.on("drag", e => { const p = e.target.getLatLng(); plan.lat = p.lat; plan.lon = p.lng; refresh(); });
["lat", "lon", "brg", "len"].forEach(id => document.getElementById(id).addEventListener("change", () => {
  plan.lat = +document.getElementById("lat").value; plan.lon = +document.getElementById("lon").value;
  plan.bearing = ((+document.getElementById("brg").value) % 360 + 360) % 360; plan.length = Math.max(1000, Math.min(30000, +document.getElementById("len").value * 1000)); refresh(); }));
document.getElementById("flip").onclick = () => { plan.bearing = (plan.bearing + 180) % 360; refresh(); };
document.getElementById("reset").onclick = () => { plan = Object.assign({}, D.start); refresh(); };
document.getElementById("save").onclick = () => {
  const out = {land: D.land, sector: D.sector, center: {lat: plan.lat, lon: plan.lon}, bearing_deg: plan.bearing, length_m: plan.length, width_m: W,
    note: "bearing_deg = 軸の向き(始め → 終わり。北 0°・東 90°)。始め = x −15 km(コロニーの北側)。右(+)= スピンワード側", landmarks: D.landmarks.map(m => { const [a, l] = toStrip(m.lat, m.lon); return {name: m.name, axial_m: a + plan.length / 2, lateral_m: l}; })};
  const a = document.createElement("a"); a.href = URL.createObjectURL(new Blob([JSON.stringify(out, null, 1)], {type: "application/json"})); a.download = D.land + "_cut_plan.json"; a.click();
};
document.getElementById("load").onclick = () => document.getElementById("file").click();
document.getElementById("file").onchange = e => { const f = e.target.files[0]; if (!f) return; f.text().then(t => { const o = JSON.parse(t); plan = {lat: o.center.lat, lon: o.center.lon, bearing: o.bearing_deg, length: o.length_m}; refresh(); }).catch(() => alert("読めない")); e.target.value = ""; };
["vCur", "vB", "vL2", "vD"].forEach(id => document.getElementById(id).onchange = e => e.target.checked ? layers[id].addTo(map) : map.removeLayer(layers[id]));
refresh();
</script></body></html>
"""


def main():
    """Command line entry point."""
    argv = sys.argv[1:]
    opts = {"--land": "toyohashi", "--sector": "4", "--coverage": "", "--strip": "", "--region": "", "--lod2-dots": "", "--landmarks": "", "--plan": ""}
    pos = []
    i = 0
    while i < len(argv):
        if argv[i] in opts:
            opts[argv[i]] = argv[i + 1]
            i += 2
        else:
            pos.append(argv[i])
            i += 1
    if len(pos) != 1 or not opts["--coverage"]:
        sys.exit(__doc__)
    out = os.path.expanduser(pos[0])
    check_outside_git(os.path.dirname(os.path.abspath(out)))
    land = opts["--land"]
    cov_in = json.load(open(os.path.expanduser(opts["--coverage"]), encoding="utf-8"))
    coverage = {}
    for city, c in cov_in.items():
        coverage[city] = {
            "bldg_rects": [list(mesh_rect(m)) for m in c.get("bldg", [])],
            "lod2_rects": [list(mesh_rect(m)) for m in c.get("lod2", [])],
            "dem_rects": [list(mesh_rect(m)) for m in sorted({x[:8] if len(x) > 6 else x for x in c.get("dem", [])})],
        }
    landmarks = json.load(open(os.path.expanduser(opts["--landmarks"]), encoding="utf-8")) if opts["--landmarks"] else DEFAULT_LANDMARKS.get(land, [])
    # 提案の帯の初期値: 目印がすべて幅に収まる最小の広がりになる方位を探し、最初の目印を軸の始めから 6 km の所に置く
    mlat, mlon = 111000.0, 111320.0 * math.cos(math.radians(landmarks[0]["lat"] if landmarks else 35.0))
    start = {"lat": 35.0, "lon": 137.0, "bearing": 180.0, "length": 30000.0}
    if landmarks:
        p0 = landmarks[0]
        xy = np.array([[(m["lon"] - p0["lon"]) * mlon, (m["lat"] - p0["lat"]) * mlat] for m in landmarks])
        best = None
        for b in np.arange(0, 180, 1.0):
            u = np.array([math.sin(math.radians(b)), math.cos(math.radians(b))])
            n = np.array([-u[1], u[0]])
            lat = xy @ n
            span = lat.max() - lat.min()
            if best is None or span < best[0]:
                best = (span, b, float((lat.max() + lat.min()) / 2))
        span, b, mid = best
        # 最初の目印が、軸の始め側(−)になる向きにする(最初の目印の軸方向が、ほかより小さい)
        u = np.array([math.sin(math.radians(b)), math.cos(math.radians(b))])
        if (xy @ u).mean() < 0:
            b = (b + 180) % 360
            u = -u
            mid = -mid
        n = np.array([-u[1], u[0]])
        centre = u * 6000.0 + n * mid                                  # 最初の目印は、軸の始めから 9 km(中心から −6 km)
        start = {"lat": p0["lat"] + centre[1] / mlat, "lon": p0["lon"] + centre[0] / mlon, "bearing": float(b), "length": 30000.0}
    current = []
    if opts["--strip"] and opts["--region"]:
        sm = json.load(open(os.path.join(os.path.expanduser(opts["--strip"]), "meta.json"), encoding="utf-8"))
        gm = json.load(open(os.path.join(os.path.expanduser(opts["--region"]), "meta.json"), encoding="utf-8"))
        for pc in sm.get("pieces", []):
            x1, y1 = pc["piece_east"], pc["y_top"]
            x0, y0 = x1 - sm["piece_width_m"], y1 - sm["piece_length_m"]
            current.append([[gm["origin_lat_deg"] + y0 / gm["m_per_deg_lat"], gm["origin_lon_deg"] + x0 / gm["m_per_deg_lon"]],
                            [gm["origin_lat_deg"] + y1 / gm["m_per_deg_lat"], gm["origin_lon_deg"] + x1 / gm["m_per_deg_lon"]]])
    dots = []
    if opts["--lod2-dots"]:
        for path in sorted(glob.glob(os.path.join(os.path.expanduser(opts["--lod2-dots"]), "*_bldg_*.gml"))):
            text = open(path, encoding="utf-8").read()
            for m, (fp, h, base) in zip(B.BUILDING.finditer(text), B.parse_buildings(text)):
                if "lod2Solid" in m.group(0) and fp is not None:
                    c = fp.mean(axis=0)
                    dots.append([round(float(c[0]), 6), round(float(c[1]), 6)])
    lats = [m["lat"] for m in landmarks] + [p[0] for r in current for p in r]
    lons = [m["lon"] for m in landmarks] + [p[1] for r in current for p in r]
    pad = 0.03
    data = {"land": land, "sector": int(opts["--sector"]), "width": WIDTH, "start": start, "coverage": coverage, "landmarks": landmarks, "current": current,
            "lod2_dots": dots, "base": "v1", "bounds": [[min(lats) - pad, min(lons) - pad], [max(lats) + pad, max(lons) + pad]] if lats else [[34, 137], [35, 138]]}
    page = PAGE.replace("__DATA__", json.dumps(data, ensure_ascii=False).replace("</", "<\\/")).replace("__LAND__", land).replace("__SECTOR__", opts["--sector"])
    with open(out, "w", encoding="utf-8") as f:
        f.write(page)
    print("計画ツール: 目印 %d、いまの切り出し %d 片、LOD2 の点 %d、提案の帯: 方位 %.0f°、中心 %.4f, %.4f → %s" % (len(landmarks), len(current), len(dots), start["bearing"], start["lat"], start["lon"], out))


if __name__ == "__main__":
    main()
