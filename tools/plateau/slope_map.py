"""Make a local HTML map of the buildings on slopes of a land (position on aerial photo + the strip diagram + dev.cfg start).

JP: 陸(帯)の中の、**斜面の建物**(フットプリント内の高さの差 = 段差が大きい建物)を、地図(地理院の航空写真)と、陸(帯)の簡易の模式図
(横 = 軸方向 −15〜+15 km、縦 = 角度 −30〜+30°。片の境つき)に示す HTML を作る。各建物に、見に行くための `user://dev.cfg` の座標
(`angle_deg`・`axial_m`・`altitude_m`)を付ける。斜面の建物の扱い(SPECS/terrain-design.md の「斜面の建物の扱い 4 案と負荷」)の確認用。

**ローカルのファイルとして作る(公開しない)**: 出力は git の外。PLATEAU のフットプリントを含むので、問い合わせ B の回答前は、claude.ai の
Artifact などへ載せない(`lod2_map.py` と同じ)。

使い方:
    python3 -I tools/plateau/slope_map.py <建物 GML のフォルダ> <bldg_to_strip の出力> <出力の HTML> --land <都市の名前> --center-deg <セクタ × 60。0 / 120 / 240> [--min-spread 2]
        [--strip <帯のフォルダ> --region <地域格子のフォルダ>]
  --strip と --region を付けると、地図に**3 つの切り出し片の範囲を、枠(片 0・片 1・片 2)で書き込む**(2026-11-10。ユーザー要望)。
  片 = 幅 `piece_width_m`(新しい帯は 3.14 km、古い帯は 3 km)× 南北 10 km(帯の meta.json の `pieces`)。床は、中心線から弧 ±1571 m = 幅 3.14 km まで使う。
"""
import glob
import json
import math
import os
import re
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bldg_to_strip as B  # noqa: E402
from dem_to_grid import check_outside_git  # noqa: E402

NAME = re.compile(r"<gml:name>([^<]*)")

PAGE = """<!doctype html>
<html lang="ja"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>斜面の建物(__LAND__)</title>
<link rel="stylesheet" href="https://cdnjs.cloudflare.com/ajax/libs/leaflet/1.9.4/leaflet.css">
<style>
 :root{color-scheme:light dark}
 body{margin:0;font:14px/1.5 system-ui,sans-serif;display:flex;flex-direction:column;height:100vh}
 #top{padding:6px 12px;border-bottom:1px solid #8884}
 #strip{width:100%;height:92px;display:block}
 #main{flex:1;display:flex;min-height:0}
 #map{flex:1}
 #side{width:430px;overflow:auto;padding:8px 10px;border-left:1px solid #8884;box-sizing:border-box}
 .row{padding:4px 2px;border-bottom:1px solid #8883;cursor:pointer}
 .row:hover,.row.on{background:#8883}
 .num{display:inline-block;min-width:2em;font-weight:bold}
 code{font-size:11px;user-select:all}
 .lab{background:#fffd;border:1px solid #333;border-radius:3px;padding:0 3px;font:bold 12px sans-serif;color:#000}
 .note{font-size:12px;opacity:.75}
</style></head><body>
<div id="top"><b>斜面の建物(__LAND__)</b> <span class="note">段差(フットプリント内の高さの差)__MIN__ m 超。橙 = 段差 大。番号は、一覧と地図・模式図で共通。
行をクリックで、その建物へ。<code>dev.cfg</code> の座標は、`[f16_start]` に書く(高度は、その建物の上空)。</span>
<svg id="strip" viewBox="0 0 1000 92" preserveAspectRatio="none"></svg></div>
<div id="main"><div id="map"></div><div id="side"><div id="list"></div></div></div>
<script src="https://cdnjs.cloudflare.com/ajax/libs/leaflet/1.9.4/leaflet.js"></script>
<script>
const DATA = __DATA__;
const map = L.map("map", {maxZoom: 19}).fitBounds(DATA.bounds);
L.tileLayer("https://cyberjapandata.gsi.go.jp/xyz/seamlessphoto/{z}/{x}/{y}.jpg", {attribution: '<a href="https://maps.gsi.go.jp/development/ichiran.html">地理院タイル</a>', maxZoom: 19, maxNativeZoom: 18}).addTo(map);
const esc = t => String(t).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
const col = s => s > 10 ? "#d00" : s > 5 ? "#e60" : "#fa0";
const polys = {};
// 切り出し片の範囲(枠)。片 0 = 軸方向の始め(北側)
(DATA.pieces || []).forEach((p, i) => {
  const r = L.rectangle(p.bounds, {color: ["#08f", "#0c6", "#c0c"][i % 3], weight: 3, fill: false, dashArray: "8 6"}).addTo(map);
  r.bindTooltip("片 " + i + "(幅 " + (DATA.piece_width / 1000).toFixed(2) + " km × 南北 10 km。軸方向 " + (i * 10 - 15) + "〜" + (i * 10 - 5) + " km)", {sticky: true});
  L.marker([p.bounds[1][0], (p.bounds[0][1] + p.bounds[1][1]) / 2], {interactive: false, icon: L.divIcon({className: "", html: '<span class="lab" style="border-color:' + ["#08f", "#0c6", "#c0c"][i % 3] + '">片 ' + i + "</span>", iconSize: [0, 0]})}).addTo(map);
});
DATA.items.forEach(b => {
  const p = L.polygon(b.ring, {color: col(b.spread), weight: 2, fillOpacity: .45}).addTo(map);
  p.bindTooltip(() => b.n + " " + esc(b.name || "(名前なし)") + " 段差 " + b.spread.toFixed(1) + " m");
  p.on("click", () => select(b.n));
  polys[b.n] = p;
  L.marker(p.getBounds().getCenter(), {interactive: false, icon: L.divIcon({className: "", html: '<span class="lab">' + b.n + "</span>", iconSize: [0, 0]})}).addTo(map);
});
// 陸(帯)の模式図: 横 = 軸方向 -15..+15 km、縦 = 角度 -30..+30°
const svg = document.getElementById("strip"), NS = "http://www.w3.org/2000/svg";
const X = a => (a + 15000) / 30000 * 1000, Y = t => (t + 30) / 60 * 92;
function add(tag, attrs, text) { const e = document.createElementNS(NS, tag); for (const k in attrs) e.setAttribute(k, attrs[k]); if (text) e.textContent = text; svg.appendChild(e); return e; }
add("rect", {x: 0, y: 0, width: 1000, height: 92, fill: "none", stroke: "#888"});
[-5000, 5000].forEach(a => add("line", {x1: X(a), x2: X(a), y1: 0, y2: 92, stroke: "#888", "stroke-dasharray": "4 3"}));
["片 0", "片 1", "片 2"].forEach((t, i) => add("text", {x: 8 + i * 333, y: 12, fill: "#888", "font-size": 11}, t));
add("text", {x: 996, y: 88, fill: "#888", "font-size": 10, "text-anchor": "end"}, "軸方向 −15 km → +15 km / 縦: 角度 −30° → +30°");
const dots = {};
DATA.items.forEach(b => { const c = add("circle", {cx: X(b.a), cy: Y(b.theta), r: 5, fill: col(b.spread), stroke: "#000", "stroke-width": .5}); c.style.cursor = "pointer"; c.addEventListener("click", () => select(b.n)); dots[b.n] = c; });
const list = document.getElementById("list");
DATA.items.forEach(b => {
  const d = document.createElement("div"); d.className = "row"; d.id = "r" + b.n;
  d.innerHTML = '<span class="num">' + b.n + "</span><b>段差 " + b.spread.toFixed(1) + " m</b> · " + esc(b.name || "(名前なし)") + " · 高さ " + b.h.toFixed(0) + " m · " + b.w.toFixed(0) + "×" + b.d.toFixed(0) + " m" +
    "<br><span class='note'>軸方向 " + (b.a / 1000).toFixed(2) + " km、角度 " + b.theta.toFixed(1) + "°、床の高さ " + b.floor.toFixed(0) + " m</span><br>" +
    "<code>angle_deg=" + (DATA.center + b.theta).toFixed(2) + " axial_m=" + Math.round(b.a - 300) + " altitude_m=" + Math.round(b.floor + b.h + 120) + "</code>";
  d.addEventListener("click", () => select(b.n)); list.appendChild(d);
});
function select(n) {
  document.querySelectorAll(".row.on").forEach(e => e.classList.remove("on")); document.getElementById("r" + n).classList.add("on"); document.getElementById("r" + n).scrollIntoView({block: "nearest"});
  map.fitBounds(polys[n].getBounds(), {maxZoom: 18}); polys[n].openTooltip();
  Object.values(dots).forEach(c => c.setAttribute("r", 5)); dots[n].setAttribute("r", 9);
}
</script></body></html>
"""


def main():
    """Command line entry point."""
    argv = sys.argv[1:]
    opts = {"--land": "", "--center-deg": "", "--min-spread": "2", "--strip": "", "--region": ""}
    pos = []
    i = 0
    while i < len(argv):
        if argv[i] in opts:
            opts[argv[i]] = argv[i + 1]
            i += 2
        else:
            pos.append(argv[i])
            i += 1
    if len(pos) != 3:
        sys.exit(__doc__)
    gml_dir, bs_dir, out = [os.path.expanduser(p).rstrip("/") for p in pos]
    if not opts["--land"] or not opts["--center-deg"]:
        sys.exit("--land(都市の名前)と --center-deg(セクタ × 60。0 / 120 / 240)は必須\n" + __doc__)
    land, center, min_spread = opts["--land"], float(opts["--center-deg"]), float(opts["--min-spread"])
    check_outside_git(os.path.dirname(os.path.abspath(out)))
    table = np.load(os.path.join(bs_dir, "buildings.npy"))
    sel = {int(r[7]): r for r in table if r[8] > min_spread}
    items = []
    idx = 0
    for path in sorted(glob.glob(os.path.join(gml_dir, "*_bldg_*.gml"))):
        text = open(path, encoding="utf-8").read()
        for m, (fp, h, base) in zip(B.BUILDING.finditer(text), B.parse_buildings(text)):
            i, idx = idx, idx + 1
            if i not in sel or fp is None:
                continue
            r = sel[i]
            nm = NAME.search(m.group(0))
            items.append({"name": nm.group(1).strip() if nm else "", "spread": float(r[8]), "h": float(r[5]), "w": float(r[3]), "d": float(r[4]),
                          "a": float(r[0]), "theta": float(r[1]), "floor": float(r[2]),
                          "ring": [[round(float(a), 7), round(float(c), 7)] for a, c in fp]})
    items.sort(key=lambda x: -x["spread"])
    for n, x in enumerate(items, 1):
        x["n"] = n
    lats = [p[0] for x in items for p in x["ring"]]
    lons = [p[1] for x in items for p in x["ring"]]
    pieces = []
    if opts["--strip"] and opts["--region"]:
        sm = json.load(open(os.path.join(os.path.expanduser(opts["--strip"]), "meta.json"), encoding="utf-8"))
        gm = json.load(open(os.path.join(os.path.expanduser(opts["--region"]), "meta.json"), encoding="utf-8"))
        for g in sm.get("segments", []):                       # 区間つきの帯: 回転した長方形の外接枠で示す(回転は図示しない)
            lx, ly = g["center_grid_m"]
            b = math.radians(g["bearing_deg"])
            hl, hw = g["length_m"] / 2, math.pi * 3000.0 / 3 / 2
            cs = [(lx + sa * hl * math.sin(b) + sw_ * hw * math.cos(b), ly + sa * hl * math.cos(b) - sw_ * hw * math.sin(b)) for sa in (-1, 1) for sw_ in (-1, 1)]
            x0, x1 = min(c[0] for c in cs), max(c[0] for c in cs)
            y0, y1 = min(c[1] for c in cs), max(c[1] for c in cs)
            sw = [gm["origin_lat_deg"] + y0 / gm["m_per_deg_lat"], gm["origin_lon_deg"] + x0 / gm["m_per_deg_lon"]]
            ne = [gm["origin_lat_deg"] + y1 / gm["m_per_deg_lat"], gm["origin_lon_deg"] + x1 / gm["m_per_deg_lon"]]
            pieces.append({"bounds": [sw, ne]})
            lats += [sw[0], ne[0]]
            lons += [sw[1], ne[1]]
        for pc in sm.get("pieces", []):
            x1, y1 = pc["piece_east"], pc["y_top"]
            x0, y0 = x1 - sm["piece_width_m"], y1 - sm["piece_length_m"]
            sw = [gm["origin_lat_deg"] + y0 / gm["m_per_deg_lat"], gm["origin_lon_deg"] + x0 / gm["m_per_deg_lon"]]
            ne = [gm["origin_lat_deg"] + y1 / gm["m_per_deg_lat"], gm["origin_lon_deg"] + x1 / gm["m_per_deg_lon"]]
            pieces.append({"bounds": [sw, ne]})
            lats += [sw[0], ne[0]]
            lons += [sw[1], ne[1]]
    data = {"items": items, "center": center, "pieces": pieces, "piece_width": (sm.get("piece_width_m", 3141.6) if opts["--strip"] and opts["--region"] else 3000.0), "bounds": [[min(lats), min(lons)], [max(lats), max(lons)]]}
    page = (PAGE.replace("__DATA__", json.dumps(data, ensure_ascii=False).replace("</", "<\\/"))
            .replace("__LAND__", land).replace("__MIN__", "%g" % min_spread))
    with open(out, "w", encoding="utf-8") as f:
        f.write(page)
    print("斜面の建物(段差 > %g m)%d 棟 → %s" % (min_spread, len(items), out))


if __name__ == "__main__":
    main()
