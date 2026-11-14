"""Make a local HTML map to pick LOD2 buildings (without a name) to detail in the game.

JP: 足切りを通った建物(`bldg_to_strip.py` の出力)のうち、LOD2 がある建物を、地図(地理院の航空写真)の上に
フットプリントで描く HTML を作る。建物をクリックして選び(名前のない建物は、一覧の欄に、自分で付ける名前も入力できる)、
`picks.json`(`[{"id": gml:id, "name": 名前}, ...]`)を保存する。
その `picks.json` を、`lod2_to_strip.py --picks` に渡す。名前つきは水色で示す(名前は GML のまま。選んだものだけ取り込む)。

**ローカルのファイルとして作る(公開しない)**: 出力は git の外。PLATEAU のフットプリントを含むので、問い合わせ B の回答前は、
claude.ai の Artifact などへ載せない。HTML は、開いたブラウザが、Leaflet(cdnjs)と地理院タイルを読み込む
(利用者が地図を見るのと同じ使い方。フットプリントのデータは HTML の中に埋め込む)。

決定の置き場所と、開き直して変更する流れ(地形 = 陸ごと):
    決定のファイル = `tools/plateau/plans/<land>_lod2_picks.json`(例: `kurashiki_lod2_picks.json`。リポジトリで管理。
    2026-11-12 に `<出力の HTML と同じフォルダ>` から移した。そこにあるファイルは、plans/ に無いときだけ読む)。
    地図の「picks.json を保存」でダウンロードしたファイルを、この名前で plans/ へ置く。
    HTML を作り直すと、このファイルを自動で読んで、決定済みの建物を選択した状態で開く(`--picked` で別のファイルも指定できる)。
    すでに開いている HTML には、「読み込み」ボタンで picks.json を読み込める。
    ファイルを置き直した(中身が変わった)ときは、ブラウザに残っていた編集の途中より、ファイルを優先する。

**候補は、足切りを通った建物(`bldg_to_strip.py` の出力の表にある建物)だけ**。表にない建物(足切りで外れた建物)は、地図に出ない。
足切りの例外にしたい建物は、先に `bldg_to_strip.py --force-include` で表に入れる(今は、picks.json へ gml:id を手で足す)。

地図の番号(No.): 既存の番号は変えない。作り直しで候補が増えたら、新しい候補にだけ続きの番号を振る
(`tools/plateau/plans/<land>_lod2_numbers.json`。gml:id → 番号。リポジトリで管理)。決定の picks.json は、gml:id で建物を指すので、
作り直した地図・新しい帯でも、そのまま対応づく(候補にない建物は警告する)。

使い方:
    python3 -I tools/plateau/lod2_map.py <建物 GML のフォルダ> <bldg_to_strip の出力> <出力の HTML> [--land <都市の名前>] [--picked picks.json]
"""
import glob
import hashlib
import json
import os
import re
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bldg_to_strip as B  # noqa: E402
from dem_to_grid import check_outside_git  # noqa: E402

# ユーザーの決定(picks)と地図の番号(numbers)の置き場所(リポジトリの中。README 参照)
PLANS_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "plans")

BUILDING_ID = re.compile(r'<bldg:Building [^>]*gml:id="([^"]*)"')
NAME = re.compile(r"<gml:name>([^<]*)")

PAGE = """<!doctype html>
<html lang="ja"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>LOD2 の建物を選ぶ</title>
<link rel="stylesheet" href="https://cdnjs.cloudflare.com/ajax/libs/leaflet/1.9.4/leaflet.css">
<style>
 :root{color-scheme:light dark}
 body{margin:0;font:14px/1.5 system-ui,sans-serif;display:flex;height:100vh}
 #map{flex:1}
 #side{width:340px;overflow:auto;padding:10px 12px;border-left:1px solid #8884;box-sizing:border-box}
 h1{font-size:16px;margin:0 0 6px}
 .note{font-size:12px;opacity:.75}
 .row{display:flex;gap:6px;align-items:center;padding:3px 0;cursor:pointer}
 .row:hover{background:#8882}
 .num{display:inline-block;min-width:1.8em;font-weight:bold}
 button{margin:4px 4px 4px 0;padding:4px 10px}
 textarea{width:100%;height:90px;font:11px monospace;box-sizing:border-box}
 .lab{background:#fffd;border:1px solid #333;border-radius:3px;padding:0 3px;font:bold 12px sans-serif;color:#000}
 .lab.sel{background:#f90}
 .lab.done{background:#8cf}
 .lab.donesel{background:#39f;color:#fff}
 input.nm{flex:1;min-width:0;padding:1px 4px}
 .sub{font-size:12px;opacity:.7;white-space:nowrap}
</style></head><body>
<div id="map"></div>
<div id="side">
 <h1>LOD2 の建物を選ぶ(__LAND__)</h1>
 <div class="note">橙 = 名前のない LOD2 の建物、水色 = 名前つき。どちらも、クリック(または一覧のチェック)で選択する。
 名前のない建物は、一覧の欄に名前を入力できる(入力すると選択になる。**名前は入れなくてもよい**)。名前つきの名前は変えない。「全選択」「全解除」ボタンもある。
 灰色 = LOD2 のない建物(参考)。選んだら「保存」。</div>
 <div id="count"></div>
 <button id="save">picks.json を保存</button><button id="load">読み込み</button><button id="copy">コピー</button><button id="all">全選択</button><button id="clear">全解除</button><button id="savequit" style="display:none" title="今の内容を保存してから、サーバーを止めて終了する(city.py plan / lod2-map で配っているときだけ)">保存して終了</button><button id="quit" style="display:none" title="保存せずに、サーバーを止めて中断する(決めずに止めたいとき)">保存せずに中断</button>
 <input id="file" type="file" accept=".json,application/json" hidden>
 <textarea id="out" readonly></textarea>
 <div id="list"></div>
 <div class="note">地図: 地理院タイル(全国最新写真)。フットプリント: 3D都市モデル(PLATEAU。国土交通省)。</div>
</div>
<script src="https://cdnjs.cloudflare.com/ajax/libs/leaflet/1.9.4/leaflet.js"></script>
<script>
const DATA = __DATA__;
const KEY = "lod2_map_picks_v3_" + DATA.land;     // 陸ごと。v2 までの編集内容は引き継がない
let picked = new Set(DATA.initial.map(x => x.id));
let names = {};                       // gml:id → ユーザーが付けた名前(名前なしの建物だけ)
DATA.initial.forEach(x => { if (x.name) names[x.id] = x.name; });
try {
  // 決定のファイル(base)が変わっていなければ、ブラウザに残っている編集の途中を続ける。変わっていたら、ファイルを優先する
  const s = JSON.parse(localStorage.getItem(KEY) || "null");
  if (s && Array.isArray(s.ids) && s.base === DATA.base) { picked = new Set(s.ids); names = s.names || {}; }
  else if (!s && DATA.base === "") {                // 決定のファイルが無いとき、v2(2026-11-09 の編集途中)があれば引き継ぐ
    const o = JSON.parse(localStorage.getItem("lod2_map_picks_v2") || "null");
    if (o && Array.isArray(o.ids)) { picked = new Set(o.ids); names = o.names || {}; }
  }
} catch (e) {}
const esc = t => String(t).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
const nameOf = b => b.kind === "named" ? b.name : (names[b.id] || "");
const result = () => [...picked].map(id => ({id: id, name: names[id] || ""}));
const map = L.map("map", {maxZoom: 19}).fitBounds(DATA.bounds);
L.tileLayer("https://cyberjapandata.gsi.go.jp/xyz/seamlessphoto/{z}/{x}/{y}.jpg",
  {attribution: '<a href="https://maps.gsi.go.jp/development/ichiran.html">地理院タイル</a>', maxZoom: 19, maxNativeZoom: 18}).addTo(map);
const polys = {}, labels = {};
function style(b) {
  if (b.kind === "other") return {color: "#888", weight: 1, fillOpacity: .25};
  if (b.kind === "named") return picked.has(b.id) ? {color: "#06c", weight: 3, fillColor: "#39f", fillOpacity: .7}
                                                  : {color: "#06c", weight: 2, fillColor: "#8cf", fillOpacity: .3};
  return picked.has(b.id) ? {color: "#c60", weight: 3, fillColor: "#f90", fillOpacity: .7}
                          : {color: "#e60", weight: 2, fillColor: "#fc8", fillOpacity: .35};
}
DATA.buildings.forEach(b => {
  const p = L.polygon(b.ring, style(b)).addTo(map);
  polys[b.id] = p;
  if (b.kind === "other") return;
  p.bindTooltip(() => esc(nameOf(b) || "(名前なし)") + " / 高さ " + b.h.toFixed(1) + " m / " + b.area.toFixed(0) + " m²");
  const c = p.getBounds().getCenter();
  const cls = b.kind === "named" ? "lab done" : "lab";
  labels[b.id] = L.marker(c, {interactive: false, icon: L.divIcon({className: "", html: '<span class="' + cls + '">' + b.n + "</span>", iconSize: [0, 0]})}).addTo(map);
  p.on("click", () => { toggle(b.id); if (b.kind === "nameless" && picked.has(b.id)) { const el = document.querySelector('input.nm[data-id="' + b.id + '"]'); if (el) { el.scrollIntoView({block: "center"}); el.focus(); } } });
});
function setLabel(b) {
  const el = labels[b.id] && labels[b.id].getElement(); if (!el) return;
  el.firstChild.className = "lab" + (b.kind === "named" ? (picked.has(b.id) ? " donesel" : " done") : picked.has(b.id) ? " sel" : "");
}
function toggle(id) { picked.has(id) ? picked.delete(id) : picked.add(id); refresh(); }
function refresh() {
  DATA.buildings.forEach(b => { polys[b.id].setStyle(style(b)); if (b.kind !== "other") setLabel(b); });
  const res = result();
  document.getElementById("count").textContent = "選択: " + res.length + " 棟(名前を付けたもの " + res.filter(x => x.name).length + ")";
  document.getElementById("out").value = JSON.stringify(res, null, 1);
  try { localStorage.setItem(KEY, JSON.stringify({base: DATA.base, ids: [...picked], names: names})); } catch (e) {}
  document.querySelectorAll(".row input[type=checkbox]").forEach(i => i.checked = picked.has(i.dataset.id));
}
const list = document.getElementById("list");
DATA.buildings.filter(b => b.kind !== "other").sort((x, y) => x.n - y.n).forEach(b => {
  const d = document.createElement("div"); d.className = "row";
  const label = b.kind === "named" ? "<span>" + esc(b.name) + "</span>"
    : '<input class="nm" type="text" placeholder="名前を入力" data-id="' + b.id + '" value="' + esc(names[b.id] || "") + '">';
  d.innerHTML = '<input type="checkbox" data-id="' + b.id + '"><span class="num">' + b.n + "</span>" +
    label + '<span class="sub">' + b.h.toFixed(0) + " m · " + b.area.toFixed(0) + " m²</span>";
  d.querySelector("input[type=checkbox]").addEventListener("change", () => toggle(b.id));
  const nm = d.querySelector("input.nm");
  if (nm) nm.addEventListener("input", () => {            // 名前を入力したら、選択にする(空に戻しても、選択はそのまま)
    const v = nm.value.trim();
    if (v) { names[b.id] = v; picked.add(b.id); } else { delete names[b.id]; }
    refresh();
  });
  d.addEventListener("click", e => { if (e.target.tagName !== "INPUT") { map.fitBounds(polys[b.id].getBounds(), {maxZoom: 18}); polys[b.id].openTooltip(); } });
  list.appendChild(d);
});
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
document.getElementById("save").onclick = () => saveJson(DATA.land + "_lod2_picks.json", result());
document.getElementById("copy").onclick = () => navigator.clipboard && navigator.clipboard.writeText(document.getElementById("out").value);
document.getElementById("load").onclick = () => document.getElementById("file").click();
document.getElementById("file").onchange = e => {          // 保存した picks.json を読み込んで、選択を置き換える(後から変更できる)
  const f = e.target.files[0]; if (!f) return;
  f.text().then(t => {
    const arr = JSON.parse(t);
    picked = new Set(); names = {};
    arr.forEach(x => { const o = typeof x === "string" ? {id: x, name: ""} : x; if (polys[o.id]) { picked.add(o.id); if (o.name) names[o.id] = o.name; } });
    document.querySelectorAll("input.nm").forEach(i => i.value = names[i.dataset.id] || "");
    refresh();
  }).catch(() => alert("picks.json を読めない"));
  e.target.value = "";
};
document.getElementById("all").onclick = () => {           // 候補(名前つき・名前なし)を全部選ぶ。名前は、空のままでよい(名前なしは、名前を付けなくても詳細化できる)
  DATA.buildings.forEach(b => { if (b.kind !== "other") picked.add(b.id); });
  refresh();
};
document.getElementById("clear").onclick = () => { picked.clear(); names = {}; document.querySelectorAll("input.nm").forEach(i => i.value = ""); refresh(); };
refresh();
</script></body></html>
"""


def main():
    """Command line entry point."""
    argv = sys.argv[1:]
    picked_path, land = None, None
    for opt in ("--picked", "--land"):
        if opt in argv:
            i = argv.index(opt)
            if i + 1 >= len(argv):
                sys.exit("%s の値が無い" % opt)
            if opt == "--picked":
                picked_path = os.path.expanduser(argv[i + 1])
            else:
                land = argv[i + 1]
            del argv[i:i + 2]
    if len(argv) != 3:
        sys.exit(__doc__)
    gml_dir, bs_dir, out = [os.path.expanduser(a).rstrip("/") for a in argv]
    check_outside_git(os.path.dirname(os.path.abspath(out)))
    if land is None:                                   # --land が無ければ、出力名 `<land>_lod2_map.html` から取る(2026-11-12。
        m_land = re.match(r"([a-z0-9]+)_lod2", os.path.basename(out))   # 既定を kurashiki にしていると、豊橋の地図で倉敷の
        if not m_land:                                 # picks を読み、plans/kurashiki_lod2_numbers.json を汚す)
            sys.exit("--land <陸の名前> を指定してください(出力の HTML の名前が <陸>_lod2_… でないので、推定できない)")
        land = m_land.group(1)
        print("--land を出力名から推定: %s" % land)
    # 決定済みの picks: --picked、無ければ plans/<land>_lod2_picks.json、それも無ければ <出力の HTML と同じフォルダ>(旧い置き場所)
    if picked_path is None:
        cands = [os.path.join(PLANS_DIR, "%s_lod2_picks.json" % land),
                 os.path.join(os.path.dirname(os.path.abspath(out)), "%s_lod2_picks.json" % land)]
        found = [c for c in cands if os.path.exists(c)]
        if len(found) == 2 and open(found[0], "rb").read() != open(found[1], "rb").read():
            print("警告: picks が plans/ と旧い置き場所の両方にあり、中身が違う。plans/ を使う(新しい方を plans/ へ置き直してください): %s" % found[1])
        picked_path = found[0] if found else None
    picked, base = [], ""
    if picked_path:
        raw = open(picked_path, encoding="utf-8").read()
        picked = [x if isinstance(x, dict) else {"id": x, "name": ""} for x in json.loads(raw)]
        base = hashlib.sha1(raw.encode("utf-8")).hexdigest()[:12]
        print("決定済みの picks を読む: %s(%d 棟)" % (picked_path, len(picked)))
    table = np.load(os.path.join(bs_dir, "buildings.npy"))
    kept = {int(r[7]) for r in table}
    files = sorted(glob.glob(os.path.join(gml_dir, "*_bldg_*.gml")))
    items = []
    idx = 0
    for path in files:
        text = open(path, encoding="utf-8").read()
        for m in B.BUILDING.finditer(text):
            b = m.group(0)
            i, idx = idx, idx + 1
            if i not in kept:
                continue
            fp = B.parse_buildings(b)[0]
            if fp[0] is None:
                continue
            ring = fp[0]
            gid = BUILDING_ID.search(b)
            nm = NAME.search(b)
            nm = nm.group(1).strip() if nm else ""
            lod2 = "lod2Solid" in b
            xs, ys = ring[:, 1], ring[:, 0]
            area = 0.5 * abs(float(np.dot(xs, np.roll(ys, -1)) - np.dot(np.roll(xs, -1), ys))) * 111000.0 * 91000.0
            items.append({"id": gid.group(1) if gid else "", "name": nm, "h": float(fp[1]) if np.isfinite(fp[1]) else 0.0,
                          "area": area, "ring": [[round(float(a), 7), round(float(c), 7)] for a, c in ring],
                          "kind": ("named" if nm else "nameless") if lod2 else "other"})
    cand = sorted([x for x in items if x["kind"] != "other"], key=lambda x: (x["kind"] != "named", x["name"], -x["area"]))
    # 番号(地図の No.)は、**既存の番号を変えない**(再検討・作り直しで、候補が増減しても、同じ建物は同じ番号)。
    # 新しい候補には、続きの番号を振る。番号は `plans/<land>_lod2_numbers.json`(gml:id → 番号。リポジトリの中)に残す。
    # 無ければ旧い置き場所(<出力の HTML と同じフォルダ>)を読み、それも無ければ、すでにある出力の HTML(前の版)の番号を引き継ぐ
    # (2026-11-10。ユーザー要望)。書くのは、いつも plans/。
    os.makedirs(PLANS_DIR, exist_ok=True)
    numbers_path = os.path.join(PLANS_DIR, "%s_lod2_numbers.json" % land)
    old_numbers_path = os.path.join(os.path.dirname(os.path.abspath(out)), "%s_lod2_numbers.json" % land)
    numbers = {}
    if os.path.exists(numbers_path):
        numbers = json.load(open(numbers_path, encoding="utf-8"))
    elif os.path.exists(old_numbers_path):
        numbers = json.load(open(old_numbers_path, encoding="utf-8"))
        print("旧い置き場所の番号を読む: %s(以後は %s に書く)" % (old_numbers_path, numbers_path))
    elif os.path.exists(out):
        try:
            prev = json.loads(re.search(r"const DATA = (.*?);\nconst KEY", open(out, encoding="utf-8").read(), re.S).group(1))
            numbers = {b["id"]: b["n"] for b in prev["buildings"] if b.get("n")}
            print("前の版の HTML の番号を引き継ぐ(%d 棟)" % len(numbers))
        except (AttributeError, ValueError, KeyError):
            numbers = {}
    nxt = max(numbers.values(), default=0) + 1
    added = []
    for x in cand:
        if x["id"] in numbers:
            x["n"] = numbers[x["id"]]
        else:
            x["n"] = numbers[x["id"]] = nxt
            added.append((nxt, x["name"] or "(名前なし)"))
            nxt += 1
    with open(numbers_path, "w", encoding="utf-8") as f:
        json.dump(numbers, f, ensure_ascii=False, indent=0)
    if added:
        print("新しい候補 %d 棟に、続きの番号を振った(No.%d〜%d)" % (len(added), added[0][0], added[-1][0]))
    ids_now = {x["id"] for x in cand}
    gone = [i for i in numbers if i not in ids_now]
    if gone:
        print("番号があるが、今の候補にない建物: %d 棟(番号は残す)" % len(gone))
    lost = [p for p in picked if p["id"] not in ids_now]
    if lost:
        print("警告: 決定済みの picks のうち、今の候補にない建物: %d 棟(picks のファイルは書き換えない): %s" % (len(lost), [p["id"][:13] + " " + p.get("name", "") for p in lost]))
    for x in items:
        x.setdefault("n", 0)
    lats = [p[0] for x in cand for p in x["ring"]]
    lons = [p[1] for x in cand for p in x["ring"]]
    data = {"buildings": items, "initial": picked, "land": land, "base": base,
            "bounds": [[min(lats), min(lons)], [max(lats), max(lons)]]}
    # JP: <script> の中の JSON が、名前の "</script>" で壊れないように、"</" をエスケープする
    page = PAGE.replace("__DATA__", json.dumps(data, ensure_ascii=False).replace("</", "<\\/")).replace("__LAND__", land)
    os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)
    with open(out, "w", encoding="utf-8") as f:
        f.write(page)
    print("建物 %d(LOD2 名前つき %d、名前なし %d、参考 %d)→ %s" % (
        len(items), sum(x["kind"] == "named" for x in items), sum(x["kind"] == "nameless" for x in items),
        sum(x["kind"] == "other" for x in items), out))


if __name__ == "__main__":
    main()
