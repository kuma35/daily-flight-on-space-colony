"""Make a local HTML planner to place the land strip (position, angle, length, direction) on the aerial photo.

JP: 陸(帯。幅 3.14 km × 長さ 30 km)を、航空写真の地図の上で、**位置・向き(方位)・長さ・向き(どちらが軸の始め = 北側か)**を動かして決めるための、
ローカルの HTML を作る(地形の切り出し計画ツール。2026-11-11。ユーザーのメモ: 豊橋の切り直し・汎用ツール・複数エリアの連結)。
地図には、次を重ねて出す:
  - いまの切り出し(帯のフォルダの `pieces`。片の枠)
  - 目印(駅・町など。画面で足す・消す。`--landmarks <JSON>` で初期値にもできる。都市の設定 `landmarks` から city.py が渡す。計画の JSON に保存される)と、**目印ごとの帯の中の位置**(軸方向・横。帯の中に入るか)
  - PLATEAU のデータがある範囲: 建物(LOD0/1)の 3 次メッシュ、LOD2(テクスチャの `appearance` があるメッシュ)、地形(DEM)。複数の市(ZIP)を重ねる
  - LOD2 の建物の位置(`--lod2-dots` の GML のフォルダから)
  - **提案の帯**(中心のドラッグ・**終わりの赤い丸のドラッグで方位**・入力で動かす): **最大 3 区間**(各区間は別の場所・任意の方位・長さ。軸方向へ順に並べる。合計 30 km 以内)。
    幅は 3.14 km(R·π/3)。「軸を反転」で始め ↔ 終わり。「区間を足す」「この区間を消す」。保存すると `segments` つきの JSON(`strip_segments.py` が読む)。
    帯の中の建物メッシュ・LOD2・地形のメッシュの数(取得するデータの量の目安)。
計画は「計画を保存」で `<land>_cut_plan.json`(ダウンロード)になる。`tools/plateau/plans/` へ置く(リポジトリで管理)。その後、計画から、データの取得・切り出しをする(別のツール)。

**ローカルのファイルとして作る(公開しない)**: 出力は git の外。PLATEAU 由来の位置(建物のフットプリントの中心)を含むので、問い合わせ B の回答前は、
claude.ai の Artifact などへ載せない。HTML は、開いたブラウザが、Leaflet(cdnjs)と地理院タイルを読み込む。

使い方:
    python3 -I tools/plateau/cut_planner.py <出力の HTML> --land <都市の名前> [--sector <0|2|4>] --coverage <coverage.json> [--strip <帯のフォルダ> --region <地域格子のフォルダ>]
        [--lod2-dots <建物 GML のフォルダ>] [--landmarks <JSON>] [--plan <計画 JSON>] [--lod2-scan <lod2_scan.py の結果 JSON>]
  coverage.json: {"<市の名前>": {"bldg": [3 次メッシュ(8 桁)], "lod2": [...], "dem": [2 次(6 桁)または 3 次(8・9 桁)メッシュ]}}(`cut_planner_coverage` で作る)
"""
import glob
import hashlib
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
 .seg{margin:6px 0;padding:4px 8px;border-radius:6px;border:3px solid #8884;cursor:pointer}
 .seg.act{background:#8881;box-shadow:0 0 0 2px #fff8 inset}
 .seg input[type=number]{width:96px}
 .seg .row{margin:2px 0}
 input[type=number]{width:110px}
 button{margin:4px 4px 4px 0;padding:3px 9px}
 table{border-collapse:collapse;width:100%;font-size:13px}
 td,th{border-bottom:1px solid #8883;padding:2px 4px;text-align:left}
 .ok{color:#080}.ng{color:#c00;font-weight:bold}
 .note{font-size:12px;opacity:.75}
 code{background:#8882;padding:0 4px;border-radius:3px;user-select:all;font-size:12px}      /* クリックで全体が選択される(コピーしやすい) */
 details{margin:6px 0}
 .lab{background:#fffd;border:1px solid #333;border-radius:3px;padding:0 3px;font:bold 12px sans-serif;color:#000;white-space:nowrap}
 fieldset{margin:6px 0;padding:4px 8px;border:1px solid #8884}
 legend{font-size:12px}
</style></head><body>
<div id="map"></div>
<div id="side">
 <h1>切り出し計画(__LAND__ / セクタ __SECTOR__)</h1>
 <div class="note">提案の帯: 幅 3.14 km。<b>赤い線 = 軸の向き(始め → 終わり)。終わりの赤い丸をドラッグすると方位を変えられる</b>。始め(x = −15 km)がコロニーの北側。
  <b>区間は最大 3 つ</b>(別の場所・任意の方位。北から区間 1・2・3 の順に、隙間なくつなぐ。合計 30 km 以内で、未満なら南北の中央に寄せる。南北を反転してつなぐ区間は、方位を +180°)。ドラッグで、区間の中心を動かす。</div>
 <fieldset><legend>区間</legend>
  <div id="segs"></div>
  <div id="total"></div>
  <button id="addseg">区間を足す</button>
  <button id="reset">提案に戻す</button><button id="save">計画を保存(JSON)</button><button id="load">読み込み</button><button id="savequit" style="display:none" title="今の内容を保存してから、サーバーを止めて終了する(city.py plan / lod2-map で配っているときだけ)">保存して終了</button><button id="quit" style="display:none" title="保存せずに、サーバーを止めて中断する(決めずに止めたいとき)">保存せずに中断</button>
  <input id="file" type="file" accept=".json,application/json" hidden>
 </fieldset>
 <div id="stats"></div>
 <fieldset><legend>LOD2(形状だけの LOD2 も。GML を読んで調べる)</legend>
  <button id="scan" style="display:none" title="いまの帯にかかる建物の GML を取得して(初回は数分)、LOD2 の建物の位置を地図に出す。帯を動かしたら、もう一度">この帯の LOD2 を調べる</button>
  <div id="scanmsg" class="note">ボタンは、<code>city.py __LAND__ plan</code> で配っているときだけ出る。単独では <code>python3 tools/city.py __LAND__ lod2-scan</code>(保存済みの計画)→ この地図を開き直す。</div>
 </fieldset>
 <fieldset><legend>目印の、帯の中の位置(軸方向は始めから。横は右 = スピンワード側が +)</legend><table id="lm"></table>
  <button id="addlm">目印を足す(地図をクリック)</button><span id="lmhint" class="note"></span></fieldset>
 <fieldset><legend>表示</legend>
  <label><input type="checkbox" id="vCur" checked> いまの切り出し(片の枠)</label>
  <label><input type="checkbox" id="vB" checked> 建物(LOD1)のメッシュ</label>
  <label><input type="checkbox" id="vL2" checked> LOD2 のメッシュ / 建物</label>
  <label><input type="checkbox" id="vD"> 地形(DEM)のメッシュ</label>
 </fieldset>
 <details><summary><b>隣の市のデータを足すには</b>(帯が市境をまたぐとき)</summary>
  <div class="note">
   1. 帯を置いて、「保存して終了」(サーバーが止まる)。<br>
   2. 端末で、帯にデータがかかる都市と、地形の被覆の表を出す:<br>
   <code>python3 tools/city.py __LAND__ suggest</code><br>
   3. 足したい市を、コード(5 桁)か名前で足す(例: 倉敷市 = 33202):<br>
   <code>python3 tools/city.py __LAND__ add 33202</code><br>
   4. 範囲を取り直して、もう一度、この地図を開く(足した市の範囲が出る):<br>
   <code>python3 tools/city.py __LAND__ coverage</code> → <code>python3 tools/city.py __LAND__ plan</code><br>
   (索引は、初回だけ <code>python3 tools/city.py catalog build</code>。約 3 分。PLATEAU が無い市は、候補に出ない。)
  </div>
 </details>
 <div class="note">地図: 地理院タイル。データの範囲: 3D都市モデル(PLATEAU。国土交通省)の配布 ZIP の目次から。</div>
</div>
<script src="https://cdnjs.cloudflare.com/ajax/libs/leaflet/1.9.4/leaflet.js"></script>
<script>
const D = __DATA__;
const MLAT = 111000.0, MLON = 111320.0 * Math.cos(D.start.lat * Math.PI / 180);
const W = D.width, HALF_W = W / 2;
const KEY = "cut_plan_v2_" + D.land;
const rad = d => d * Math.PI / 180;
const map = L.map("map", {maxZoom: 19}).fitBounds(D.bounds);
L.tileLayer("https://cyberjapandata.gsi.go.jp/xyz/seamlessphoto/{z}/{x}/{y}.jpg", {attribution: '<a href="https://maps.gsi.go.jp/development/ichiran.html">地理院タイル</a>', maxZoom: 19, maxNativeZoom: 18}).addTo(map);
const PALETTE = ["#08f", "#0a6", "#c60", "#a0c", "#c08", "#088", "#880", "#06c"];      // 市(ZIP)ごとの色。順に割り当てる
const COL = {}; Object.keys(D.coverage).forEach((k, i) => { COL[k] = PALETTE[i % PALETTE.length]; });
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
(D.current_polys || []).forEach((q, i) => { L.polygon(q, {color: "#fff", weight: 2, fill: false, dashArray: "8 5"}).addTo(layers.vCur).bindTooltip("いまの切り出し 区間 " + (i + 1)); });
(D.current || []).forEach((b, i) => { L.rectangle(b, {color: "#fff", weight: 2, fill: false, dashArray: "8 5"}).addTo(layers.vCur).bindTooltip("いまの切り出し 片 " + i); });
// ---- 目印(画面で足す・消す。このブラウザに覚える。計画の JSON にも入る) ----
const LMKEY = "cut_lm_v1_" + D.land;
let LM = D.landmarks.map(m => ({name: m.name, lat: m.lat, lon: m.lon}));
try { const s = JSON.parse(localStorage.getItem(LMKEY) || "null"); if (Array.isArray(s)) LM = s; } catch (e) {}
const lmLayer = L.layerGroup().addTo(map);
function drawLandmarks() {
  lmLayer.clearLayers();
  LM.forEach(m => L.marker([m.lat, m.lon], {icon: L.divIcon({className: "", html: '<span class="lab">★ ' + esc(m.name) + "</span>", iconSize: [0, 0]})}).addTo(lmLayer));
  try { localStorage.setItem(LMKEY, JSON.stringify(LM)); } catch (e) {}
}
let addingLm = false;
document.getElementById("addlm").onclick = () => { addingLm = !addingLm; document.getElementById("lmhint").textContent = addingLm ? "  地図をクリックすると、その位置に目印を置く" : ""; map.getContainer().style.cursor = addingLm ? "crosshair" : ""; };
map.on("click", e => {
  if (!addingLm) return;
  const name = prompt("目印の名前", ""); addingLm = false; document.getElementById("lmhint").textContent = ""; map.getContainer().style.cursor = "";
  if (name) { LM.push({name, lat: e.latlng.lat, lon: e.latlng.lng}); drawLandmarks(); refresh(); }
});
// ---- 提案の帯(区間は最大 3 つ。軸方向へ順に並べる) ----
const MAXSEG = 3, SEGC = ["#f80", "#0bf", "#c0f"];
const newSeg = () => Object.assign({}, D.start);
let plan = {segs: D.initial_segs ? D.initial_segs.map(g => ({lat: g.lat, lon: g.lon, bearing: g.bearing, length: g.length})) : [newSeg()], active: 0};
try { const s = JSON.parse(localStorage.getItem(KEY) || "null"); if (s && s.base === D.base && s.plan && Array.isArray(s.plan.segs) && s.plan.segs.length) plan = s.plan; } catch (e) {}
const segLayer = L.layerGroup().addTo(map);
const markers = [0, 1, 2].map(i => {
  const m = L.marker([plan.segs[0].lat, plan.segs[0].lon], {draggable: true, title: "ドラッグで区間 " + (i + 1) + " の中心を動かす", zIndexOffset: 500,
    icon: L.divIcon({className: "", html: '<div style="width:28px;height:28px;margin:-14px 0 0 -14px;border-radius:50%;background:' + SEGC[i] + ';border:3px solid #fff;box-shadow:0 0 4px #000;color:#000;font:bold 15px/22px sans-serif;text-align:center;cursor:grab">' + (i + 1) + "</div>", iconSize: [0, 0]})});
  m.on("dragstart", () => { plan.active = i; refresh(); });
  m.on("drag", e => { const p = e.target.getLatLng(); plan.segs[i].lat = p.lat; plan.segs[i].lon = p.lng; plan.active = i; refresh(); });
  return m;
});
// 方位の操作: 各区間の終わりの赤い丸をドラッグすると、中心からその丸への向きが方位になる(長さは変えない。0.5° 刻み)
let dragRot = -1;
const handles = [0, 1, 2].map(i => {
  const m = L.marker([plan.segs[0].lat, plan.segs[0].lon], {draggable: true, zIndexOffset: 1000, title: "ドラッグで区間 " + (i + 1) + " の方位を変える",
    icon: L.divIcon({className: "", html: '<div style="width:18px;height:18px;margin:-9px 0 0 -9px;border-radius:50%;background:#e00;border:2px solid #fff;box-shadow:0 0 3px #000;cursor:grab"></div>', iconSize: [0, 0]})});
  m.on("dragstart", () => { dragRot = i; plan.active = i; });
  m.on("drag", e => {
    const s = plan.segs[i], p = e.target.getLatLng();
    const dx = (p.lng - s.lon) * MLON, dy = (p.lat - s.lat) * MLAT;
    if (Math.hypot(dx, dy) < 50) return;
    s.bearing = (Math.round(Math.atan2(dx, dy) * 180 / Math.PI * 2) / 2 + 360) % 360; refresh();
  });
  m.on("dragend", () => { dragRot = -1; refresh(); });
  return m;
});
const ll = (s, a, l) => { // 区間 s の中心から、軸方向 a(m)・右へ l(m)の点の [lat, lon]
  const b = rad(s.bearing), ux = Math.sin(b), uy = Math.cos(b), rx = Math.cos(b), ry = -Math.sin(b);
  return [s.lat + (a * uy + l * ry) / MLAT, s.lon + (a * ux + l * rx) / MLON];
};
function toStrip(s, lat, lon) { // 点の、区間 s の中心からの軸方向・横(右が +)(m)
  const dx = (lon - s.lon) * MLON, dy = (lat - s.lat) * MLAT, b = rad(s.bearing);
  return [dx * Math.sin(b) + dy * Math.cos(b), dx * Math.cos(b) - dy * Math.sin(b)];
}
// 区間の軸方向の始め(m。帯の x = −15 km から測る)。北から区間 1・2・3 の順に隙間なくつなぎ、合計が 30 km 未満なら南北の中央に寄せる
const starts = () => { let a = (30000 - plan.segs.reduce((t, s) => t + s.length, 0)) / 2; return plan.segs.map(s => { const r = a; a += s.length; return r; }); };
// 区間どうしが重ならないようにする: 重なったら、番号の大きい方を、2 つの中心を結ぶ線の反対側(番号の小さい方から離れる向き)へ、重ならなくなるまで動かす
let shiftNote = "";
function rectsOverlap(a, b) { // a, b = 区間。幅方向 HALF_W、軸方向 length/2 の長方形が重なるか(分離軸の判定。1 m までの接触は重ならないとみなす)
  const dx = (b.lon - a.lon) * MLON, dy = (b.lat - a.lat) * MLAT;
  const ax = [rad(a.bearing), rad(b.bearing)].flatMap(t => [[Math.sin(t), Math.cos(t)], [Math.cos(t), -Math.sin(t)]]);
  const rad1 = (s, v) => (s.length / 2) * Math.abs(Math.sin(rad(s.bearing)) * v[0] + Math.cos(rad(s.bearing)) * v[1]) + HALF_W * Math.abs(Math.cos(rad(s.bearing)) * v[0] - Math.sin(rad(s.bearing)) * v[1]);
  return ax.every(v => Math.abs(dx * v[0] + dy * v[1]) < rad1(a, v) + rad1(b, v) - 1);
}
function fixOverlaps() {
  shiftNote = "";
  for (let j = 1; j < plan.segs.length; j++) for (let pass = 0; pass < 4; pass++) {
    let moved = false;
    for (let i = 0; i < j; i++) {
      const a = plan.segs[i], b = plan.segs[j];
      if (!rectsOverlap(a, b)) continue;
      let dx = (b.lon - a.lon) * MLON, dy = (b.lat - a.lat) * MLAT, d = Math.hypot(dx, dy);
      if (d < 1) { dx = Math.sin(rad(a.bearing)); dy = Math.cos(rad(a.bearing)); d = 1; }   // 中心が一致していたら、番号の小さい方の軸の向き
      const ux = dx / d, uy = dy / d, orig = {lat: b.lat, lon: b.lon};
      const at = t => Object.assign({}, b, {lat: orig.lat + t * uy / MLAT, lon: orig.lon + t * ux / MLON});
      let lo = 0, hi = 20;
      while (rectsOverlap(a, at(hi)) && hi < 100000) { lo = hi; hi *= 2; }
      for (let k = 0; k < 14; k++) { const mid = (lo + hi) / 2; if (rectsOverlap(a, at(mid))) lo = mid; else hi = mid; }
      b.lat = at(hi + 1).lat; b.lon = at(hi + 1).lon; moved = true;
      shiftNote += "区間 " + (j + 1) + " を、区間 " + (i + 1) + " と重ならないよう " + Math.round(hi + 1) + " m ずらした。 ";
    }
    if (!moved) break;
  }
}
function refresh() {
  fixOverlaps();
  const st = starts(), tot = plan.segs.reduce((t, s) => t + s.length, 0);
  segLayer.clearLayers();
  plan.segs.forEach((s, i) => {
    const L2 = s.length / 2, col = SEGC[i], act = i === plan.active;
    L.polygon([ll(s, -L2, -HALF_W), ll(s, -L2, HALF_W), ll(s, L2, HALF_W), ll(s, L2, -HALF_W)], {color: col, weight: act ? 5 : 3, fillOpacity: act ? .16 : .06}).addTo(segLayer).on("click", () => { plan.active = i; refresh(); })
      .bindTooltip("区間 " + (i + 1) + "(軸方向 " + (st[i] / 1000 - 15).toFixed(1) + "〜" + ((st[i] + s.length) / 1000 - 15).toFixed(1) + " km)");
    L.polyline([ll(s, -L2, 0), ll(s, L2, 0)], {color: "#e00", weight: 4}).addTo(segLayer);
    L.marker(ll(s, -L2, 0), {icon: L.divIcon({className: "", html: '<span class="lab" style="background:' + col + '55">区間 ' + (i + 1) + " 始め(コロニーの x=" + (st[i] / 1000 - 15).toFixed(1) + " km)</span>", iconSize: [0, 0]})}).addTo(segLayer);
    L.marker(ll(s, L2, 0), {icon: L.divIcon({className: "", html: '<span class="lab" style="background:' + col + '55">区間 ' + (i + 1) + " 終わり(コロニーの x=" + ((st[i] + s.length) / 1000 - 15).toFixed(1) + " km。長さ " + (s.length / 1000).toFixed(1) + " km)</span>", iconSize: [0, 0]})}).addTo(segLayer);
    for (let k = -15000; k <= 15000; k += 5000) if (Math.abs(k) < L2) L.polyline([ll(s, k, -HALF_W), ll(s, k, HALF_W)], {color: col, weight: 2, dashArray: "4 4"}).addTo(segLayer);
  });
  markers.forEach((m, i) => { if (i < plan.segs.length) { if (!map.hasLayer(m)) m.addTo(map); m.setLatLng([plan.segs[i].lat, plan.segs[i].lon]); } else if (map.hasLayer(m)) map.removeLayer(m); });
  handles.forEach((h, i) => { if (i < plan.segs.length) { if (!map.hasLayer(h)) h.addTo(map); if (dragRot !== i) h.setLatLng(ll(plan.segs[i], plan.segs[i].length / 2, 0)); } else if (map.hasLayer(h)) map.removeLayer(h); });
  updateCards(st);
  document.getElementById("total").innerHTML = (shiftNote ? "<div class='ng'>" + shiftNote + "</div>" : "") + "合計 " + (tot / 1000).toFixed(1) + " km / 30 km" + (tot > 30000 ? " <span class='ng'>(30 km を超える。保存できない)</span>" : (tot < 29999.5 ? "(南北の中央に寄せる。両端 " + ((30000 - tot) / 2000).toFixed(1) + " km は今の床のまま)" : ""));
  document.getElementById("addseg").disabled = plan.segs.length >= MAXSEG || tot > 30000 - 100;     // 残りが 100 m 未満の区間は作れない(strip_segments.py が拒否する)
  // 目印: どの区間の、どの位置か
  const t = document.getElementById("lm"); t.innerHTML = "<tr><th>目印</th><th>区間</th><th>軸方向(帯の始めから)</th><th>横</th><th></th></tr>";
  LM.forEach((m, mi) => {
    let hit = null;
    plan.segs.forEach((s, i) => { if (hit) return; const [a, l] = toStrip(s, m.lat, m.lon); if (Math.abs(l) <= HALF_W && Math.abs(a) <= s.length / 2) hit = [i, (st[i] + a + s.length / 2) / 1000 - 15, l]; });
    t.innerHTML += "<tr><td>" + esc(m.name) + "</td>" + (hit ? "<td class='ok'>" + (hit[0] + 1) + "</td><td>" + hit[1].toFixed(2) + " km</td><td>" + (hit[2] / 1000).toFixed(2) + " km</td>" : "<td class='ng'>外</td><td></td><td></td>") + "<td><button data-lm='" + mi + "'>消す</button></td></tr>"; });
  t.querySelectorAll("button[data-lm]").forEach(b => b.onclick = () => { LM.splice(+b.dataset.lm, 1); drawLandmarks(); refresh(); });
  // 帯の中のメッシュ(どれかの区間に入ればよい)
  const cnt = {}; meshes.forEach(m => { if (plan.segs.some(s => { const [a, l] = toStrip(s, m.c[0], m.c[1]); return Math.abs(a) <= s.length / 2 + 700 && Math.abs(l) <= HALF_W + 700; })) { const k = m.kind + ":" + m.city; cnt[k] = (cnt[k] || 0) + 1; } });
  const names = {bldg: "建物(LOD1)メッシュ", lod2: "LOD2 メッシュ", dem: "地形(DEM)メッシュ"};
  document.getElementById("stats").innerHTML = "<div class='note'>区間(+ 余白 0.7 km)にかかるデータのメッシュ数(取得する量の目安):</div>" + Object.keys(cnt).sort().map(k => names[k.split(":")[0]] + "(" + k.split(":")[1] + "): " + cnt[k]).join("<br>");
  try { localStorage.setItem(KEY, JSON.stringify({base: D.base, plan})); } catch (e) {}
}
const esc = t => String(t).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
// ---- 区間ごとの入力欄(3 つとも常に見える。選択中の区間は、太い枠・番号つきの丸・「選択中」で示す) ----
const segsEl = document.getElementById("segs");
let cardCount = -1;
function buildCards() {
  segsEl.innerHTML = plan.segs.map((s, i) => '<div class="seg" data-i="' + i + '" style="border-color:' + SEGC[i] + '">'
    + '<div class="row"><b style="color:' + SEGC[i] + ';font-size:16px">● 区間 ' + (i + 1) + '</b> <span class="sel"></span> <span class="info note"></span>'
    + '</div>'
    + '<div class="row">中心の緯度 <input type="number" step="0.0001" data-f="lat"> 経度 <input type="number" step="0.0001" data-f="lon"></div>'
    + '<div class="row">方位(北 0°・東 90°) <input type="number" step="1" data-f="brg"> ° <button data-a="flip">軸を反転(+180°)</button></div>'
    + '<div class="row">長さ <input type="number" step="0.1" min="0.1" max="30" data-f="len"> km</div>'
    + '<div class="row" style="text-align:right"><button data-a="del"' + (plan.segs.length <= 1 ? " disabled" : "") + '>この区間を消す</button></div></div>').join("");
  cardCount = plan.segs.length;
}
function updateCards(st) {
  if (cardCount !== plan.segs.length) buildCards();
  segsEl.querySelectorAll(".seg").forEach(card => {
    const i = +card.dataset.i, s = plan.segs[i];
    card.classList.toggle("act", i === plan.active);
    card.querySelector(".sel").textContent = i === plan.active ? "◀ 選択中(地図の太い枠)" : "";
    card.querySelector(".info").textContent = "コロニーの x = " + (st[i] / 1000 - 15).toFixed(1) + " → " + ((st[i] + s.length) / 1000 - 15).toFixed(1) + " km";
    const val = {lat: s.lat.toFixed(5), lon: s.lon.toFixed(5), brg: String(Math.round(s.bearing * 10) / 10), len: (s.length / 1000).toFixed(1)};
    card.querySelectorAll("input").forEach(inp => { if (document.activeElement !== inp) inp.value = val[inp.dataset.f]; });
  });
}
segsEl.addEventListener("click", e => {
  const card = e.target.closest(".seg"); if (!card) return;
  const i = +card.dataset.i, a = e.target.dataset.a;
  if (a === "flip") plan.segs[i].bearing = (plan.segs[i].bearing + 180) % 360;
  else if (a === "del") {
    if (plan.segs.length > 1 && confirm("区間 " + (i + 1) + " を消しますか？(消した区間は、元に戻せません)")) { plan.segs.splice(i, 1); plan.active = Math.min(i, plan.segs.length - 1); refresh(); }
    return;
  }
  plan.active = i; refresh();
});
segsEl.addEventListener("change", e => {
  const card = e.target.closest(".seg"), f = e.target.dataset.f; if (!card || !f) return;
  const i = +card.dataset.i, s = plan.segs[i], v = +e.target.value;
  if (f === "lat") s.lat = v; else if (f === "lon") s.lon = v;
  else if (f === "brg") s.bearing = (v % 360 + 360) % 360;
  else s.length = Math.max(100, Math.min(30000, Math.round(v * 10000) / 10));
  plan.active = i; refresh();
});
document.getElementById("reset").onclick = () => { plan = {segs: [newSeg()], active: 0}; refresh(); };
document.getElementById("addseg").onclick = () => { // 新しい区間: 残りの長さ。中心は、いまの区間の終わりの先(重ならない場所から始める)
  const tot = plan.segs.reduce((t, s) => t + s.length, 0), last = plan.segs[plan.segs.length - 1];
  const [la, lo] = ll(last, last.length / 2 + 3000, 0);
  plan.segs.push({lat: la, lon: lo, bearing: last.bearing, length: Math.min(10000, 30000 - tot)}); plan.active = plan.segs.length - 1; refresh(); };
function saveJson(name, obj) {     // 配信中(map_server.py)なら plans/ へ直接保存。ファイルとして開いたときは、ダウンロード
  const text = JSON.stringify(obj, null, 1);
  if (window.SAVE_ENDPOINT) {
    window._lastSave = fetch(window.SAVE_ENDPOINT + "?name=" + encodeURIComponent(name), {method: "POST", headers: {"Content-Type": "application/json", "X-Save-Token": window.SAVE_TOKEN || ""}, body: text})
      .then(r => r.json().then(j => ({ok: r.ok, j}))).then(({ok, j}) => { alert(ok ? "保存した: " + j.path : "保存できなかった: " + j.error); return ok; })
      .catch(e => { alert("保存できなかった: " + e); return false; });
    return;
  }
  const a = document.createElement("a"); a.href = URL.createObjectURL(new Blob([text], {type: "application/json"})); a.download = name; a.click();
}
// 配信中だけ「保存して終了」「保存せずに中断」ボタンを出す: どちらもサーバー(city.py plan / lod2-map)を止める
(function () {
  const qb = document.getElementById("quit"), sq = document.getElementById("savequit");
  if (!qb || !sq || !window.SAVE_ENDPOINT) return;
  qb.style.display = sq.style.display = "";
  const stop = (reason, msg) => fetch("/quit", {method: "POST", headers: {"Content-Type": "application/json", "X-Save-Token": window.SAVE_TOKEN || ""}, body: JSON.stringify({reason})})
    .then(r => { if (!r.ok) throw new Error("応答 " + r.status); document.body.innerHTML = "<p style='padding:2em;font:16px sans-serif'>" + msg + "</p>"; })
    .catch(e => alert("止められなかった: " + e));
  qb.onclick = () => {
    if (!confirm("保存せずに、サーバーを止めて中断する(決めずに止める)。保存していない変更は、消える。中断するか")) return;
    stop("abort", "保存せずに中断した。サーバーを止めた。このタブを閉じてよい。");
  };
  sq.onclick = () => {
    window._lastSave = null;
    document.getElementById("save").click();                    // 通常の保存(入力の検査つき)。検査に通らなければ、保存の呼び出しが起きない
    if (!window._lastSave) return;
    window._lastSave.then(ok => { if (ok) stop("saved", "保存して終了した。サーバーを止めた。このタブを閉じてよい。"); });
  };
})();
// ---- LOD2 の建物の位置(形状だけの LOD2 も。GML を読んで調べた結果。`city.py lod2-scan` の結果、または、このボタン)----
const scanLayer = L.layerGroup().addTo(layers.vL2);
function planSegs() { return plan.segs.map(s => ({center: {lat: s.lat, lon: s.lon}, bearing_deg: s.bearing, length_m: s.length})); }
function drawScan(r) {
  scanLayer.clearLayers();
  (r.lod2 || []).forEach(p => L.circleMarker([p[0], p[1]], {radius: 3, color: p[2] ? "#f0f" : "#888", weight: 1, fillOpacity: .8}).addTo(scanLayer));
  const same = JSON.stringify(r.segments) === JSON.stringify(planSegs());
  document.getElementById("scanmsg").textContent = "LOD2 の建物 " + r.n_lod2 + " 棟(帯の中 " + r.n_lod2_in_strip + " 棟。灰色 = 帯の外)/ 調べた建物 " + r.n_bldg + " 棟・GML " + r.files + " ファイル(" + (r.created || "").slice(0, 16) + ")" + (same ? "" : "。※ 前の帯の結果。帯を動かしたので、調べ直す");
}
if (D.lod2_scan) drawScan(D.lod2_scan);
(function () {
  const sb = document.getElementById("scan");
  if (!sb || !window.SCAN_ENDPOINT) return;
  sb.style.display = "";
  const msg = t => { document.getElementById("scanmsg").textContent = t; };
  const post = (path, body) => fetch(window.SCAN_ENDPOINT + path, {method: "POST", headers: {"Content-Type": "application/json", "X-Save-Token": window.SAVE_TOKEN || ""}, body: JSON.stringify(body)})
    .then(r => r.json().then(j => ({ok: r.ok, status: r.status, j})));
  sb.onclick = () => {
    sb.disabled = true;
    post("/start", {segments: planSegs()}).then(({ok, status, j}) => {
      if (!ok && status !== 409) { msg("調べられない: " + (j.error || status)); sb.disabled = false; return; }
      const poll = () => post("/status", {}).then(({j}) => {
        if (j.running) { msg("調べている… " + (j.msg || "")); setTimeout(poll, 1500); return; }
        sb.disabled = false;
        if (j.error) msg("失敗: " + j.error); else if (j.result) drawScan(j.result);
      }).catch(e => { msg("通信エラー: " + e); sb.disabled = false; });
      poll();
    }).catch(e => { msg("通信エラー: " + e); sb.disabled = false; });
  };
})();
document.getElementById("save").onclick = () => {
  const tot = plan.segs.reduce((t, s) => t + s.length, 0);
  if (tot > 30000) { alert("区間の長さの合計が 30 km を超えている"); return; }
  const st = starts(), s0 = plan.segs[0];
  const out = {land: D.land, sector: D.sector, width_m: W,
    segments: plan.segs.map(s => ({center: {lat: s.lat, lon: s.lon}, bearing_deg: s.bearing, length_m: s.length})),
    // 区間 1 つの旧い読み手のための項目(最初の区間)
    center: {lat: s0.lat, lon: s0.lon}, bearing_deg: s0.bearing, length_m: s0.length,
    note: "segments = 区間(軸方向 x −15 km から順に並べる)。bearing_deg = 軸の向き(始め → 終わり。北 0°・東 90°)。始め = x −15 km(コロニーの北側)。右(+)= スピンワード側。center / bearing_deg / length_m は最初の区間(旧い形)",
    landmarks: LM.map(m => { const base = {name: m.name, lat: m.lat, lon: m.lon}; for (let i = 0; i < plan.segs.length; i++) { const s = plan.segs[i], [a, l] = toStrip(s, m.lat, m.lon); if (Math.abs(l) <= HALF_W && Math.abs(a) <= s.length / 2) return Object.assign(base, {segment: i + 1, axial_m: st[i] + a + s.length / 2, lateral_m: l}); } return Object.assign(base, {segment: null}); })};
  saveJson(D.land + "_cut_plan.json", out);
};
document.getElementById("load").onclick = () => document.getElementById("file").click();
document.getElementById("file").onchange = e => { const f = e.target.files[0]; if (!f) return; f.text().then(t => { const o = JSON.parse(t);
  const src = Array.isArray(o.segments) && o.segments.length ? o.segments : [{center: o.center, bearing_deg: o.bearing_deg, length_m: o.length_m}];
  if (src.length > MAXSEG) throw new Error("区間は最大 " + MAXSEG);
  let rest = 30000; plan = {segs: src.map(g => { const len = g.length_m != null ? +g.length_m : rest; rest -= len; return {lat: +g.center.lat, lon: +g.center.lon, bearing: +g.bearing_deg, length: len}; }), active: 0};
  if (Array.isArray(o.landmarks) && o.landmarks.length && o.landmarks.every(m => m.lat != null && m.lon != null)) { LM = o.landmarks.map(m => ({name: m.name, lat: +m.lat, lon: +m.lon})); drawLandmarks(); }
  refresh(); }).catch(() => alert("読めない")); e.target.value = ""; };
["vCur", "vB", "vL2", "vD"].forEach(id => document.getElementById(id).onchange = e => e.target.checked ? layers[id].addTo(map) : map.removeLayer(layers[id]));
drawLandmarks();
refresh();
</script></body></html>
"""


def main():
    """Command line entry point."""
    argv = sys.argv[1:]
    opts = {"--land": "", "--sector": "", "--coverage": "", "--strip": "", "--region": "", "--lod2-dots": "", "--landmarks": "", "--plan": "", "--lod2-scan": ""}
    pos = []
    i = 0
    while i < len(argv):
        if argv[i] in opts:
            opts[argv[i]] = argv[i + 1]
            i += 2
        else:
            pos.append(argv[i])
            i += 1
    if len(pos) != 1 or not opts["--coverage"] or not opts["--land"]:
        sys.exit("--land(都市の名前)・--coverage は必須(--sector は任意)\n" + __doc__)
    if opts["--sector"] and opts["--sector"] not in ("0", "2", "4"):       # セクタは、あとから割り当てる(city.py assign)ので、省略できる
        sys.exit("--sector は 0 / 2 / 4(陸のセクタ)。省略可")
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
    # 目印は、指定したときだけ(既定は無し。画面で足せる)。--landmarks = JSON ファイル
    lm_arg = opts["--landmarks"]
    if not lm_arg:
        landmarks = []
    else:
        landmarks = json.load(open(os.path.expanduser(lm_arg), encoding="utf-8"))
    # 提案の帯の初期値: 目印がすべて幅に収まる最小の広がりになる方位を探し、最初の目印を軸の始めから 6 km の所に置く
    mlat, mlon = 111000.0, 111320.0 * math.cos(math.radians(landmarks[0]["lat"] if landmarks else 35.0))
    cc = [[(r[0] + r[2]) / 2, (r[1] + r[3]) / 2] for c in coverage.values() for r in c["bldg_rects"] + c["dem_rects"]]
    ctr = (float(np.mean([c[0] for c in cc])), float(np.mean([c[1] for c in cc]))) if cc else (35.0, 137.0)    # 目印が無いときの初期位置: データの範囲の真ん中
    start = {"lat": ctr[0], "lon": ctr[1], "bearing": 180.0, "length": 30000.0}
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
    cur_polys = []
    if opts["--strip"] and opts["--region"]:
        sm = json.load(open(os.path.join(os.path.expanduser(opts["--strip"]), "meta.json"), encoding="utf-8"))
        gm = json.load(open(os.path.join(os.path.expanduser(opts["--region"]), "meta.json"), encoding="utf-8"))
        for g in sm.get("segments", []):                        # 区間つきの帯: 回転した長方形(4 隅)
            lx, ly = g["center_grid_m"]
            bb = math.radians(g["bearing_deg"])
            hl, hw = g["length_m"] / 2, WIDTH / 2
            cur_polys.append([[gm["origin_lat_deg"] + (ly + sa * hl * math.cos(bb) - sw * hw * math.sin(bb)) / gm["m_per_deg_lat"],
                               gm["origin_lon_deg"] + (lx + sa * hl * math.sin(bb) + sw * hw * math.cos(bb)) / gm["m_per_deg_lon"]]
                              for sa, sw in ((-1, -1), (-1, 1), (1, 1), (1, -1))])
        if not sm.get("segments") and not sm.get("pieces") and sm.get("strip_center_grid_m") and "bearing_deg" in sm:
            # 単一の帯(奥多摩の旧い形。向き・中心・長さが meta 直下にある)も、回転した長方形で出す
            lx, ly = sm["strip_center_grid_m"]
            bb = math.radians(sm["bearing_deg"])
            hl, hw = sm["length_m"] / 2, WIDTH / 2
            cur_polys.append([[gm["origin_lat_deg"] + (ly + sa * hl * math.cos(bb) - sw * hw * math.sin(bb)) / gm["m_per_deg_lat"],
                               gm["origin_lon_deg"] + (lx + sa * hl * math.sin(bb) + sw * hw * math.cos(bb)) / gm["m_per_deg_lon"]]
                              for sa, sw in ((-1, -1), (-1, 1), (1, 1), (1, -1))])
            if not landmarks and not opts["--plan"]:   # 目印も計画も無いときは、いまの帯を提案の初期値にする
                start = {"lat": gm["origin_lat_deg"] + ly / gm["m_per_deg_lat"], "lon": gm["origin_lon_deg"] + lx / gm["m_per_deg_lon"],
                         "bearing": float(sm["bearing_deg"]), "length": 30000.0}
        for pc in sm.get("pieces", []):
            x1, y1 = pc["piece_east"], pc["y_top"]
            x0, y0 = x1 - sm["piece_width_m"], y1 - sm["piece_length_m"]
            current.append([[gm["origin_lat_deg"] + y0 / gm["m_per_deg_lat"], gm["origin_lon_deg"] + x0 / gm["m_per_deg_lon"]],
                            [gm["origin_lat_deg"] + y1 / gm["m_per_deg_lat"], gm["origin_lon_deg"] + x1 / gm["m_per_deg_lon"]]])
    lod2_scan = None
    if opts["--lod2-scan"] and os.path.exists(os.path.expanduser(opts["--lod2-scan"])):        # `city.py lod2-scan` の結果(LOD2 の建物の位置)。あれば、地図に出す
        with open(os.path.expanduser(opts["--lod2-scan"]), encoding="utf-8") as f:
            lod2_scan = json.load(f)
    initial_segs, base = None, "v1"
    if opts["--plan"]:                    # 計画 JSON を初期の枠にする(ブラウザに残った前回の編集より優先するため、base を変える)
        raw = open(os.path.expanduser(opts["--plan"]), "rb").read()
        pj = json.loads(raw.decode("utf-8"))
        src = pj.get("segments") or [{"center": pj["center"], "bearing_deg": pj["bearing_deg"], "length_m": pj["length_m"]}]
        initial_segs = [{"lat": g["center"]["lat"], "lon": g["center"]["lon"], "bearing": g["bearing_deg"], "length": g.get("length_m", 30000.0)} for g in src]
        base = "plan-" + hashlib.md5(raw).hexdigest()[:8]
        start = dict(initial_segs[0])
    dots = []
    if opts["--lod2-dots"]:
        for path in sorted(glob.glob(os.path.join(os.path.expanduser(opts["--lod2-dots"]), "*_bldg_*.gml"))):
            text = open(path, encoding="utf-8").read()
            for m, (fp, h, base) in zip(B.BUILDING.finditer(text), B.parse_buildings(text)):
                if "lod2Solid" in m.group(0) and fp is not None:
                    c = fp.mean(axis=0)
                    dots.append([round(float(c[0]), 6), round(float(c[1]), 6)])
    lats = [m["lat"] for m in landmarks] + [c[0] for c in cc] + [p[0] for r in current for p in r] + [p[0] for q in cur_polys for p in q]
    lons = [m["lon"] for m in landmarks] + [c[1] for c in cc] + [p[1] for r in current for p in r] + [p[1] for q in cur_polys for p in q]
    pad = 0.03
    data = {"land": land, "sector": int(opts["--sector"]) if opts["--sector"] else None, "width": WIDTH, "start": start, "coverage": coverage, "landmarks": landmarks, "current": current, "current_polys": cur_polys,
            "lod2_dots": dots, "base": base, "initial_segs": initial_segs, "lod2_scan": lod2_scan, "bounds": [[min(lats) - pad, min(lons) - pad], [max(lats) + pad, max(lons) + pad]] if lats else [[34, 137], [35, 138]]}
    page = PAGE.replace("__DATA__", json.dumps(data, ensure_ascii=False).replace("</", "<\\/")).replace("__LAND__", land).replace("__SECTOR__", opts["--sector"] or "未割り当て")
    with open(out, "w", encoding="utf-8") as f:
        f.write(page)
    print("計画ツール: 目印 %d、いまの切り出し %d 片、LOD2 の点 %d、提案の帯: 方位 %.0f°、中心 %.4f, %.4f → %s" % (len(landmarks), len(current), len(dots), start["bearing"], start["lat"], start["lon"], out))


if __name__ == "__main__":
    main()
