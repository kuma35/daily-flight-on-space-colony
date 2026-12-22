"""Local planning page for pasting World Gacha terrain (serves on 127.0.0.1 only).

JP: ワールドガチャの地形を、陸のどこへ・どの向きで・どの範囲を貼るかを決める、ローカルの地図のページ(2026-12-20)。
陸(軸方向 30 km × 円周方向 3.14 km)の高さの絵の上に、複数のガチャの高さの絵(切り抜いた範囲)を重ねて、ドラッグで動かす(2026-12-20 に複数・右側の設定ペイン・丸数字・向きのつまみにした)。
各ガチャ地形は、中心に丸数字(ドラッグで移動)、南の端に向きのつまみ(ドラッグで方位を変える)。
「保存」で `tools/gacha/plans/<元>_gacha_<名前>.json` を書き、「保存して貼る」で、その計画のとおりにライブラリへ作る(`gacha.py make` と同じ)。
このパソコンの中(127.0.0.1)だけで配る。POST は、Host・Origin・Content-Type・起動ごとの合言葉(`X-Save-Token`)を検査する(`tools/plateau/map_server.py` と同じ方針)。
標準ライブラリだけ(地図のタイル・外部のスクリプトは使わない)。`gacha.py plan` から呼ばれる。
"""
import http.server
import io
import json
import os
import re
import secrets
import threading
import urllib.parse
import webbrowser

MAX_BYTES = 1024 * 1024
MAX_UPLOAD = 256 * 1024 * 1024               # 取り込みのアップロードの上限(GeoJSON は 10 km 四方で数十 MB)


def serve(ctx, port=8765, open_browser=True):
    """Serve the page until the user quits (JP: ユーザーが終了するまで配る).

    ctx = {"plan"(v2), "plan_path", "land" (meta の寸法), "base_png" (bytes), "gacha_png"(名前) -> bytes, "sources" (取り込み済みの一覧), "bldg_city", "sink_max",
    "upload_dir"(受け取りの一時フォルダ), "import"(名前, geojson のファイル名, png のファイル名) -> text,
    "check_plan"(plan) -> 検査済みの計画, "save"(plan) -> path, "make"(plan) -> text}。
    """
    token = secrets.token_hex(16)
    state = {"reason": None}
    page = PAGE.replace("__TOKEN__", token)

    class Handler(http.server.BaseHTTPRequestHandler):
        """Serve the page, the pictures and the saves (JP: ページ・絵・保存)."""

        def log_message(self, fmt, *args):
            """Keep the console quiet (JP: アクセスのログは出さない)."""

        def _send(self, code, body, ctype="application/json; charset=utf-8"):
            data = body if isinstance(body, bytes) else body.encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(data)

        def _origin_ok(self):
            p = self.server.server_address[1]
            if self.headers.get("Host") != "127.0.0.1:%d" % p:
                return False
            o = self.headers.get("Origin")
            return o is None or o == "http://127.0.0.1:%d" % p

        def do_GET(self):
            """Page, state and pictures (JP: ページ・状態・絵)."""
            if not self._origin_ok():
                return self._send(403, json.dumps({"error": "forbidden"}))
            path = self.path.split("?")[0]
            if path in ("/", "/index.html"):
                return self._send(200, page, "text/html; charset=utf-8")
            if path == "/api/state":
                return self._send(200, json.dumps({"plan": ctx["plan"], "land": ctx["land"], "sources": ctx["sources"], "plan_path": ctx["plan_path"],
                                                   "bldg_city": ctx["bldg_city"], "sink_max": ctx["sink_max"], "has_photo": bool(ctx.get("photo_jpg"))}, ensure_ascii=False))
            if path == "/base.png":
                return self._send(200, ctx["base_png"], "image/png")
            if path == "/photo.jpg" and ctx.get("photo_jpg"):
                return self._send(200, ctx["photo_jpg"], "image/jpeg")
            if path.startswith("/gacha/") and path.endswith(".png"):
                name = urllib.parse.unquote(path[len("/gacha/"):-len(".png")])
                if name in {x["name"] for x in ctx["sources"]}:
                    return self._send(200, ctx["gacha_png"](name), "image/png")
            return self._send(404, json.dumps({"error": "not found"}))

        def _authorized(self, ctype="application/json"):
            if not self._origin_ok():
                self._send(403, json.dumps({"error": "forbidden(Host / Origin)"}))
                return False
            if not (self.headers.get("Content-Type") or "").startswith(ctype):
                self._send(415, json.dumps({"error": "Content-Type は %s" % ctype}))
                return False
            if not secrets.compare_digest(self.headers.get("X-Save-Token") or "", token):
                self._send(403, json.dumps({"error": "合言葉が違う(ページを開き直す)"}, ensure_ascii=False))
                return False
            return True

        def _upload(self):
            """Receive one file of an export into the upload folder (JP: 取り込むファイル 1 つを、受け取り用の一時フォルダへ書く。?kind=geojson|png&fname=元のファイル名)."""
            if not self._authorized("application/octet-stream"):
                return None
            q = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
            kind = (q.get("kind") or [""])[0]
            fname = re.sub(r"[^A-Za-z0-9._\-]", "_", os.path.basename((q.get("fname") or [""])[0]))[:120] or kind
            ext = {"geojson": (".geojson", ".json"), "png": (".png",)}.get(kind)
            if not ext or not fname.lower().endswith(ext):
                return self._send(400, json.dumps({"error": "kind は geojson(.geojson/.json)か png(.png)で、ファイル名の拡張子が合うこと"}, ensure_ascii=False))
            n = int(self.headers.get("Content-Length") or 0)
            if n <= 0 or n > MAX_UPLOAD:
                return self._send(400, json.dumps({"error": "大きさが 0、または上限(%d MB)を超える" % (MAX_UPLOAD >> 20)}, ensure_ascii=False))
            dest = os.path.join(ctx["upload_dir"], fname)
            left = n
            with open(dest, "wb") as f:
                while left > 0:
                    chunk = self.rfile.read(min(1 << 20, left))
                    if not chunk:
                        break
                    f.write(chunk)
                    left -= len(chunk)
            if left:
                os.remove(dest)
                return self._send(400, json.dumps({"error": "途中で切れた"}, ensure_ascii=False))
            return self._send(200, json.dumps({"ok": True, "file": fname, "bytes": n}, ensure_ascii=False))

        def do_POST(self):
            """Save / make / quit (JP: 保存・保存して貼る・終了)."""
            route = self.path.split("?")[0]
            if route == "/api/upload":
                return self._upload()
            if route not in ("/api/save", "/api/make", "/api/quit", "/api/import"):
                return self._send(404, json.dumps({"error": "not found"}))
            if not self._authorized():
                return None
            n = int(self.headers.get("Content-Length") or 0)
            if n > MAX_BYTES:
                return self._send(400, json.dumps({"error": "大きすぎる"}, ensure_ascii=False))
            try:
                body = json.loads(self.rfile.read(n).decode("utf-8") or "{}")
            except ValueError:
                return self._send(400, json.dumps({"error": "JSON が読めない"}, ensure_ascii=False))
            if self.path == "/api/quit":
                self._send(200, json.dumps({"ok": True}))
                state["reason"] = "quit"
                threading.Thread(target=self.server.shutdown, daemon=True).start()
                return None
            if route == "/api/import":
                try:
                    text = ctx["import"](str(body.get("name") or ""), str(body.get("geojson") or ""), str(body.get("png") or ""))
                    return self._send(200, json.dumps({"ok": True, "text": text, "sources": ctx["sources"]}, ensure_ascii=False))
                except Exception as e:                   # noqa: BLE001
                    return self._send(200, json.dumps({"ok": False, "text": "%s: %s" % (type(e).__name__, e)}, ensure_ascii=False))
            try:
                plan = ctx["check_plan"](body.get("plan"))
                saved = ctx["save"](plan)
                text = "保存した: %s" % saved
                if self.path == "/api/make":
                    text += "\n" + ctx["make"](plan)
                return self._send(200, json.dumps({"ok": True, "text": text}, ensure_ascii=False))
            except Exception as e:                       # noqa: BLE001  失敗は画面に出す(サーバーは止めない)
                return self._send(200, json.dumps({"ok": False, "text": "%s: %s" % (type(e).__name__, e)}, ensure_ascii=False))

    try:
        server = http.server.HTTPServer(("127.0.0.1", port), Handler)
    except OSError:                                          # ポートが使用中なら、空いている所
        server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
    url = "http://127.0.0.1:%d/" % server.server_address[1]
    print("計画のページ: %s(終わるには、ページの「終了」か Ctrl-C)" % url)
    if open_browser:
        webbrowser.open(url)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("中断した")
    finally:
        server.server_close()


def png_bytes(img):
    """Return PNG bytes of a PIL image (JP: PIL の画像の PNG)."""
    buf = io.BytesIO()
    img.save(buf, "PNG")
    return buf.getvalue()


PAGE = r"""<!doctype html>
<html lang="ja"><head><meta charset="utf-8"><title>ワールドガチャの貼り付け計画</title>
<style>
body{margin:0;font:13px/1.5 sans-serif;background:#1b1d22;color:#ddd;display:flex;height:100vh}
#main{flex:1;position:relative;min-width:0}
#side{width:340px;overflow-y:auto;padding:10px;box-sizing:border-box;background:#23262d;border-left:1px solid #444}
canvas{width:100%;height:100%;display:block;cursor:crosshair}
h3{margin:12px 0 4px;font-size:13px;color:#9cf;border-bottom:1px solid #444}
label{display:flex;justify-content:space-between;align-items:center;margin:2px 0}
input[type=number]{width:90px;background:#111;color:#eee;border:1px solid #555}
select{background:#111;color:#eee;border:1px solid #555;max-width:200px}
button{margin:3px 3px 3px 0;padding:4px 8px;background:#345;color:#eee;border:1px solid #567;cursor:pointer}
button.small{padding:1px 6px;margin:0 0 0 2px}
#msg{white-space:pre-wrap;font-size:12px;color:#ffd;margin-top:6px}
.warn{color:#f88;white-space:pre-wrap}.note{color:#999;font-size:12px}
#pos{position:absolute;left:6px;bottom:4px;background:#000a;padding:2px 6px;font-size:12px}
.row{display:flex;align-items:center;padding:3px 4px;margin:2px 0;border:1px solid #444;cursor:pointer}
.row.sel{border-color:#fff;background:#334}
.dot{display:inline-block;width:20px;height:20px;border-radius:50%;text-align:center;line-height:20px;color:#000;font-weight:bold;margin-right:6px}
.row .nm{flex:1}
</style></head><body>
<div id="main"><canvas id="cv"></canvas><div id="pos"></div></div>
<div id="side">
<b>ワールドガチャの貼り付け計画</b>
<div class="note" id="names"></div>
<h3>ガチャ地形(番号順。先の番号が優先)</h3>
<div id="list"></div>
<div><select id="add_src"></select><button id="add">足す</button></div>
<div class="note" id="src_note"></div>
<details id="imp"><summary>新しい書き出しを取り込む</summary>
<div class="note">ワールドガチャのサイトで書き出した 2 ファイル(同じ生成のもの): ① 地図のデータ(.geojson)② 高さ(16-bit PNG。ファイル名に h30.9-155.9m のような標高の範囲が入っているもの)</div>
<label>名前<input type="text" id="imp_name" placeholder="例 danchi2" style="width:140px;background:#111;color:#eee;border:1px solid #555"></label>
<label>① geojson<input type="file" id="imp_gj" accept=".geojson,.json" style="max-width:200px"></label>
<label>② 高さ PNG<input type="file" id="imp_png" accept=".png" style="max-width:200px"></label>
<button id="imp_go">取り込む</button><div id="imp_msg" class="note" style="white-space:pre-wrap"></div>
</details>
<div id="sel_box">
<h3 id="sel_title">選んだ地形</h3>
<label>書き出し<select id="gacha"></select></label>
<label>軸方向 a (m)<input type="number" id="a_m" step="50"></label>
<label>円周方向 s (m)<input type="number" id="s_m" step="50"></label>
<label>軸方向が向く方位 (°)<input type="number" id="bearing_deg" step="5"></label>
<div class="note">方位: 北 0°・東 90°。南の端の丸いつまみをドラッグしても変えられる。90° = 地図が普通の向き(東が軸方向)</div>
<label>切り抜き x 最小<input type="number" id="x0" step="50"></label>
<label>切り抜き x 最大<input type="number" id="x1" step="50"></label>
<label>切り抜き y 最小<input type="number" id="y0" step="50"></label>
<label>切り抜き y 最大<input type="number" id="y1" step="50"></label>
<label>基準の標高<span><input type="checkbox" id="base_auto"> 自動(最低)<input type="number" id="base_m" step="1"></span></label>
<label>縁を 0 へ下げる幅 (m)<input type="number" id="feather_m" step="50"></label>
<label>貼る所<select id="paste"><option value="free">地形が無い所だけ</option><option value="free_or_zero">+ 高さ 0 の所</option></select></label>
<label>池<input type="checkbox" id="ponds"></label>
<label>川<input type="checkbox" id="rivers"></label>
</div>
<h3>全体</h3>
<label>航空写真を地図に出す<input type="checkbox" id="show_photo" checked></label>
<label>地面に道路・植生を描く<input type="checkbox" id="ground_paint"></label>
<label>建物の足切り<select id="bmode"><option value="city">city.py と同様</option><option value="all">全部出す</option><option value="custom">個別に指定</option></select></label>
<div id="custom_box">
<label>最小の辺 (m)<input type="number" id="min_side" step="1"></label>
<label>最小の高さ (m)<input type="number" id="min_height" step="1"></label>
<label>斜面の許容 (m)<input type="number" id="max_spread" step="0.5"></label>
</div>
<div class="note" id="bvals"></div>
<label>棟数の上限(貼り付けごと)<input type="number" id="max_count" step="100"></label>
<div id="warn" class="warn"></div>
<div style="margin-top:8px">
<button id="fit_rect">選んだ地形へ</button><button id="fit_all">全体</button><br>
<button id="save">保存</button><button id="make">保存して貼る</button><button id="quit">終了</button></div>
<div id="msg"></div>
<h3>凡例・操作</h3>
<div class="note">暗い灰 = 地形が無い(貼れる)/ 青灰 = 高さ 0 の地形(「+ 高さ 0」で貼れる)/ 緑〜茶 = 既存の地形 / 青 = 湖・川。明るい絵 = ガチャの高さ(白 = 高い)。<br>
枠の色の丸数字 = 中心(ドラッグで移動)。枠の南の端の小さな丸 = 向きのつまみ(ドラッグで回す。Shift = 5° 刻み)。枠の中をクリック = 選ぶ。外をドラッグ = 地図を動かす。ホイール = 拡大・縮小。</div>
</div>
<script>
const TOKEN="__TOKEN__", RAD=3000, HALF_S=RAD*Math.PI/6, COLORS=["#f44","#4af","#fc3","#5d5","#c6f","#f93","#3dc","#e8e"];
let S=null, plan=null, sel=0, baseImg=new Image(), photoImg=new Image(), gImgs={}, view={k:0.05, ox:0, oy:0}, dragging=null;
const cv=document.getElementById("cv"), ctx=cv.getContext("2d");
const $=id=>document.getElementById(id);
const esc=t=>String(t).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
function resize(){cv.width=cv.clientWidth;cv.height=cv.clientHeight;draw();}
window.addEventListener("resize",resize);
const toScreen=(a,s)=>[view.ox+view.k*a, view.oy+view.k*s];
const toWorld=(x,y)=>[(x-view.ox)/view.k, (y-view.oy)/view.k];
const P=()=>plan.pastes[sel]||null;
const srcOf=n=>S.sources.find(s=>s.name===n);
function frameOf(ps){const b=ps.place.bearing_deg*Math.PI/180, sb=Math.sin(b), cb=Math.cos(b);
  const cx=(ps.crop.x[0]+ps.crop.x[1])/2, cy=(ps.crop.y[0]+ps.crop.y[1])/2, pl=ps.place;
  return {sb,cb,cx,cy,toLand(x,y){const dx=x-cx,dy=y-cy;return [pl.a_m+sb*dx+cb*dy, pl.s_m+cb*dx-sb*dy];},
          toGacha(a,s){const da=a-pl.a_m,ds=s-pl.s_m;return [cx+sb*da+cb*ds, cy+cb*da-sb*ds];}};}
function gimg(name){ if(!gImgs[name]){const im=new Image(); im.onload=draw; im.src="/gacha/"+encodeURIComponent(name)+".png"; gImgs[name]=im;} return gImgs[name]; }
function rectCorners(ps){const F=frameOf(ps),cr=ps.crop;return [[cr.x[0],cr.y[0]],[cr.x[1],cr.y[0]],[cr.x[1],cr.y[1]],[cr.x[0],cr.y[1]]].map(p=>{const w=F.toLand(p[0],p[1]);return toScreen(w[0],w[1]);});}
// 向きのつまみ: 切り抜きの南の辺の中点から、中心と反対側へ 18 px
function handlePos(ps){const F=frameOf(ps),c=toScreen(ps.place.a_m,ps.place.s_m),e=F.toLand(F.cx,ps.crop.y[0]),es=toScreen(e[0],e[1]);
  let dx=es[0]-c[0],dy=es[1]-c[1];const L=Math.hypot(dx,dy)||1;dx/=L;dy/=L;return {x:es[0]+dx*18,y:es[1]+dy*18,ex:es[0],ey:es[1],cx:c[0],cy:c[1]};}
function draw(){
  if(!plan||!baseImg.complete) return;
  ctx.setTransform(1,0,0,1,0,0); ctx.fillStyle="#111"; ctx.fillRect(0,0,cv.width,cv.height);
  const L=S.land, a0=L.axial_range_m[0], a1=L.axial_range_m[1];
  const [x0,y0]=toScreen(a0,-HALF_S), [x1,y1]=toScreen(a1,HALF_S);
  const usePhoto=S.has_photo&&$("show_photo").checked&&photoImg.complete; ctx.imageSmoothingEnabled=usePhoto; ctx.drawImage(usePhoto?photoImg:baseImg,x0,y0,x1-x0,y1-y0);
  ctx.strokeStyle="#fff4"; ctx.lineWidth=1; ctx.strokeRect(x0,y0,x1-x0,y1-y0);
  const step=view.k>0.3?100:(view.k>0.06?500:2000); ctx.fillStyle="#fff8"; ctx.font="11px sans-serif"; ctx.strokeStyle="#fff2";
  for(let a=Math.ceil(a0/step)*step;a<=a1;a+=step){const [sx]=toScreen(a,0); if(sx<-20||sx>cv.width+20) continue; ctx.beginPath();ctx.moveTo(sx,y0);ctx.lineTo(sx,y1);ctx.stroke(); ctx.fillText((a/1000).toFixed(step<1000?1:0)+" km",sx+2,y0-3);}
  // ガチャの絵: 後ろの番号から描き、先の番号を上にする
  for(let i=plan.pastes.length-1;i>=0;i--){const ps=plan.pastes[i], src=srcOf(ps.gacha), im=gimg(ps.gacha); if(!src||!im.complete) continue;
    const F=frameOf(ps), corners=rectCorners(ps), n=src.png_size[0], step_g=src.size_m/(n-1), half=src.size_m/2;
    ctx.save();ctx.beginPath();corners.forEach((p,j)=>j?ctx.lineTo(p[0],p[1]):ctx.moveTo(p[0],p[1]));ctx.closePath();ctx.clip();
    const k=view.k, sb=F.sb, cb=F.cb;
    ctx.setTransform(k*sb*step_g, k*cb*step_g, -k*cb*step_g, k*sb*step_g,
      view.ox+k*(ps.place.a_m+sb*(-half-F.cx)+cb*(half-F.cy)), view.oy+k*(ps.place.s_m+cb*(-half-F.cx)-sb*(half-F.cy)));
    ctx.globalAlpha=0.8; ctx.drawImage(im,-0.5,-0.5); ctx.restore();}
  ctx.setTransform(1,0,0,1,0,0);
  plan.pastes.forEach((ps,i)=>{const col=COLORS[i%COLORS.length], cs=rectCorners(ps), h=handlePos(ps);
    ctx.strokeStyle=col; ctx.lineWidth=i===sel?3:1.5; ctx.beginPath(); cs.forEach((p,j)=>j?ctx.lineTo(p[0],p[1]):ctx.moveTo(p[0],p[1])); ctx.closePath(); ctx.stroke();
    // 向きのつまみ(南の端)
    ctx.lineWidth=1.5; ctx.beginPath(); ctx.moveTo(h.ex,h.ey); ctx.lineTo(h.x,h.y); ctx.stroke();
    ctx.fillStyle="#222"; ctx.beginPath(); ctx.arc(h.x,h.y,7,0,7); ctx.fill(); ctx.stroke(); ctx.fillStyle=col; ctx.font="bold 10px sans-serif"; ctx.fillText("南",h.x-5,h.y+3.5);
    // 北の印(中心から北へ)
    const F=frameOf(ps), nn=F.toLand(F.cx,F.cy+Math.min(200,(ps.crop.y[1]-ps.crop.y[0])/3)), n1=toScreen(nn[0],nn[1]); ctx.beginPath();ctx.moveTo(h.cx,h.cy);ctx.lineTo(n1[0],n1[1]);ctx.stroke(); ctx.font="11px sans-serif"; ctx.fillText("北",n1[0]+4,n1[1]);
    // 中心の丸数字
    ctx.fillStyle=col; ctx.beginPath(); ctx.arc(h.cx,h.cy,12,0,7); ctx.fill(); ctx.strokeStyle="#000"; ctx.lineWidth=1.5; ctx.stroke();
    ctx.fillStyle="#000"; ctx.font="bold 13px sans-serif"; ctx.textAlign="center"; ctx.textBaseline="middle"; ctx.fillText(String(i+1),h.cx,h.cy+0.5); ctx.textAlign="left"; ctx.textBaseline="alphabetic";});
  warn();
}
function warn(){
  const w=[];
  plan.pastes.forEach((ps,i)=>{const F=frameOf(ps), cr=ps.crop; let amin=1e9,amax=-1e9,smin=1e9,smax=-1e9; const t="("+(i+1)+") ";
    for(const x of cr.x)for(const y of cr.y){const q=F.toLand(x,y);amin=Math.min(amin,q[0]);amax=Math.max(amax,q[0]);smin=Math.min(smin,q[1]);smax=Math.max(smax,q[1]);}
    if(smin<-HALF_S||smax>HALF_S) w.push(t+"円周方向が陸の幅(±"+HALF_S.toFixed(0)+" m)を超える(超えた分は貼れない)");
    if(amin<S.land.axial_range_m[0]||amax>S.land.axial_range_m[1]) w.push(t+"軸方向が陸の端(±15 km)を超える");
    const s=srcOf(ps.gacha), g=s?s.size_m/2:0; if(s&&(cr.x[0]<-g||cr.x[1]>g||cr.y[0]<-g||cr.y[1]>g)) w.push(t+"切り抜きが書き出しの範囲(±"+g+" m)を超える");});
  if(plan.buildings.mode==="city") w.push("注意: city.py と同様の足切りでは、ガチャの戸建て(約 60 m²・低い)の大半が落ちる(下の値)。全部出すにすると、棟数の上限までの建物が出る");
  $("warn").textContent=w.join("\n");
}
function setBvals(){const m=plan.buildings.mode, c=S.bldg_city;
  $("custom_box").style.display=m==="custom"?"block":"none";
  $("bvals").textContent=m==="city"?("元の陸 "+plan.base+" の設定: 最小の辺 "+c.min_side+" m・最小の高さ "+c.min_height+" m・斜面の許容 "+c.max_spread+" m"):(m==="all"?("足切りなし(最小の辺 0・最小の高さ 0・斜面の許容 "+S.sink_max+" m = ゲームが沈められる上限)"):"");}
function renderList(){const L=$("list"); L.innerHTML="";
  plan.pastes.forEach((ps,i)=>{const d=document.createElement("div"); d.className="row"+(i===sel?" sel":""); const col=COLORS[i%COLORS.length];
    d.innerHTML='<span class="dot" style="background:'+col+'">'+(i+1)+'</span><span class="nm">'+esc(ps.gacha)+' ('+ps.place.a_m+', '+ps.place.s_m+')</span>';
    d.onclick=()=>{sel=i;toUI();draw();};
    for(const [t,fn] of [["↑",()=>mv(i,-1)],["↓",()=>mv(i,1)],["×",()=>del(i)]]){const b=document.createElement("button"); b.className="small"; b.textContent=t; b.onclick=e=>{e.stopPropagation();fn();}; d.appendChild(b);}
    L.appendChild(d);});
  if(!plan.pastes.length) L.innerHTML='<div class="note">まだ無い。下で書き出しを選んで「足す」</div>';}
function mv(i,d){const j=i+d; if(j<0||j>=plan.pastes.length) return; [plan.pastes[i],plan.pastes[j]]=[plan.pastes[j],plan.pastes[i]]; if(sel===i) sel=j; else if(sel===j) sel=i; toUI(); draw();}
function del(i){plan.pastes.splice(i,1); sel=Math.max(0,Math.min(sel,plan.pastes.length-1)); toUI(); draw();}
function addPaste(){const name=$("add_src").value; if(!name) return; const src=srcOf(name), half=Math.min(1000,src.size_m/2), c=toWorld(cv.width/2,cv.height/2);
  plan.pastes.push({gacha:name, place:{a_m:Math.round(c[0]),s_m:Math.round(Math.max(-HALF_S,Math.min(HALF_S,c[1]))),bearing_deg:90}, crop:{x:[-half,half],y:[-half,half]}, base_m:"auto", feather_m:300, paste:"free_or_zero", ponds:true, rivers:false});
  sel=plan.pastes.length-1; toUI(); draw();}
$("add").onclick=addPaste;
let loading=false;
function toUI(){ loading=true; renderList(); const ps=P(); $("sel_box").style.display=ps?"block":"none";
  if(ps){ $("sel_title").textContent="選んだ地形 ("+(sel+1)+")";
    $("gacha").innerHTML=S.sources.map(s=>'<option value="'+esc(s.name)+'">'+esc(s.name)+'</option>').join(""); $("gacha").value=ps.gacha;
    $("a_m").value=ps.place.a_m; $("s_m").value=ps.place.s_m; $("bearing_deg").value=ps.place.bearing_deg;
    $("x0").value=ps.crop.x[0];$("x1").value=ps.crop.x[1];$("y0").value=ps.crop.y[0];$("y1").value=ps.crop.y[1];
    $("base_auto").checked=ps.base_m==="auto"; $("base_m").value=ps.base_m==="auto"?"":ps.base_m; $("base_m").disabled=ps.base_m==="auto";
    $("feather_m").value=ps.feather_m; $("paste").value=ps.paste; $("ponds").checked=!!ps.ponds; $("rivers").checked=!!ps.rivers;
    const s=srcOf(ps.gacha); $("src_note").textContent=s?(s.name+": 地域 "+s.region+"・シード "+s.seed+"・"+s.size_m+" m 四方・標高 "+s.elev_min_m+"〜"+s.elev_max_m+" m"):"";}
  $("ground_paint").checked=plan.ground_paint!==false; $("bmode").value=plan.buildings.mode; $("max_count").value=plan.buildings.max_count;
  for(const k of ["min_side","min_height","max_spread"]) if(plan.buildings[k]!==undefined) $(k).value=plan.buildings[k];
  setBvals(); loading=false;}
function fromUI(){ if(loading) return; const num=id=>parseFloat($(id).value), ps=P();
  if(ps){ ps.gacha=$("gacha").value; ps.place.a_m=num("a_m")||0; ps.place.s_m=num("s_m")||0; ps.place.bearing_deg=num("bearing_deg")||0;
    ps.crop.x=[num("x0"),num("x1")]; ps.crop.y=[num("y0"),num("y1")];
    ps.base_m=$("base_auto").checked?"auto":(num("base_m")||0); $("base_m").disabled=$("base_auto").checked;
    ps.feather_m=Math.max(0,num("feather_m")||0); ps.paste=$("paste").value; ps.ponds=$("ponds").checked; ps.rivers=$("rivers").checked;}
  plan.ground_paint=$("ground_paint").checked; const b=plan.buildings; b.mode=$("bmode").value; b.max_count=num("max_count")||0;
  if(b.mode==="custom") for(const k of ["min_side","min_height","max_spread"]){ if($(k).value==="") $(k).value=S.bldg_city[k]; b[k]=num(k); } else for(const k of ["min_side","min_height","max_spread"]) delete b[k];
  renderList(); setBvals(); draw();}
document.querySelectorAll("#side input,#side select").forEach(e=>{ if(e.id!=="add_src"&&e.id!=="show_photo"&&!e.id.startsWith("imp_")) e.addEventListener("input",fromUI); });
function fitRect(){const ps=P(); if(!ps) return fitAll(); const cs=rectCorners(ps).map(p=>toWorld(p[0],p[1])); const as=cs.map(p=>p[0]), ss=cs.map(p=>p[1]);
  const amin=Math.min(...as),amax=Math.max(...as),smin=Math.min(...ss),smax=Math.max(...ss);
  view.k=Math.min(cv.width/(amax-amin+400),cv.height/(smax-smin+400)); view.ox=cv.width/2-view.k*(amin+amax)/2; view.oy=cv.height/2-view.k*(smin+smax)/2; draw();}
function fitAll(){const L=S.land; view.k=cv.width/(L.axial_range_m[1]-L.axial_range_m[0]+400); view.ox=cv.width/2; view.oy=cv.height/2; draw();}
$("fit_rect").onclick=fitRect; $("fit_all").onclick=fitAll;
function inRect(ps,a,s){const g=frameOf(ps).toGacha(a,s);return g[0]>=ps.crop.x[0]&&g[0]<=ps.crop.x[1]&&g[1]>=ps.crop.y[0]&&g[1]<=ps.crop.y[1];}
function hitTest(x,y){ // つまみ → 中心の丸 → 枠の中(選択中を先、次に番号順)
  const order=[sel,...plan.pastes.map((_,i)=>i).filter(i=>i!==sel)];
  for(const i of order){const h=handlePos(plan.pastes[i]); if(Math.hypot(x-h.x,y-h.y)<=10) return {t:"handle",i};}
  for(const i of order){const h=handlePos(plan.pastes[i]); if(Math.hypot(x-h.cx,y-h.cy)<=14) return {t:"rect",i};}
  const w=toWorld(x,y); for(const i of order){ if(inRect(plan.pastes[i],w[0],w[1])) return {t:"rect",i}; }
  return null;}
cv.addEventListener("mousedown",e=>{const r=cv.getBoundingClientRect(),x=e.clientX-r.left,y=e.clientY-r.top,w=toWorld(x,y),hit=hitTest(x,y);
  if(hit){ if(hit.i!==sel){sel=hit.i; toUI(); draw();} const ps=P();
    dragging=hit.t==="handle"?{t:"handle"}:{t:"rect",dx:ps.place.a_m-w[0],dy:ps.place.s_m-w[1]};}
  else dragging={t:"pan",x,y,ox:view.ox,oy:view.oy};});
window.addEventListener("mouseup",()=>{dragging=null;});
window.addEventListener("mousemove",e=>{const r=cv.getBoundingClientRect(),x=e.clientX-r.left,y=e.clientY-r.top,w=toWorld(x,y);
  if(S&&P()){const g=frameOf(P()).toGacha(w[0],w[1]);$("pos").textContent="a "+w[0].toFixed(0)+" m・s "+w[1].toFixed(0)+" m|選んだ地形の x "+g[0].toFixed(0)+"・y "+g[1].toFixed(0);}
  if(!dragging) return; const ps=P();
  if(dragging.t==="rect"){ps.place.a_m=Math.round(w[0]+dragging.dx);ps.place.s_m=Math.round(w[1]+dragging.dy);toUI();draw();}
  else if(dragging.t==="handle"){ // 中心 → カーソルの向きを、ガチャの南(0,-1)の写り先 (−cos b, sin b) とみなす: b = atan2(ds, −da)
    const da=w[0]-ps.place.a_m, ds=w[1]-ps.place.s_m; if(Math.hypot(da,ds)<1e-6) return;
    let b=Math.atan2(ds,-da)*180/Math.PI; b=e.shiftKey?Math.round(b/5)*5:Math.round(b); b=((b%360)+360)%360; ps.place.bearing_deg=b; toUI(); draw();}
  else{view.ox=dragging.ox+(x-dragging.x);view.oy=dragging.oy+(y-dragging.y);draw();}});
cv.addEventListener("wheel",e=>{e.preventDefault();const r=cv.getBoundingClientRect(),x=e.clientX-r.left,y=e.clientY-r.top,w=toWorld(x,y),f=e.deltaY<0?1.25:0.8;
  view.k=Math.min(5,Math.max(0.01,view.k*f)); view.ox=x-view.k*w[0]; view.oy=y-view.k*w[1]; draw();},{passive:false});
async function upload(kind,file){const r=await fetch("/api/upload?kind="+kind+"&fname="+encodeURIComponent(file.name),{method:"POST",headers:{"Content-Type":"application/octet-stream","X-Save-Token":TOKEN},body:file});return r.json();}
function refreshSources(list){S.sources=list; const cur=$("add_src").value;
  $("add_src").innerHTML=S.sources.map(s=>'<option value="'+esc(s.name)+'">'+esc(s.name)+' ('+esc(s.region)+' '+esc(s.size_m)+' m)</option>').join(""); if(cur) $("add_src").value=cur;
  const ps=P(); toUI();}
$("imp_go").onclick=async()=>{const m=$("imp_msg"); m.className="note"; const name=$("imp_name").value.trim(), gj=$("imp_gj").files[0], png=$("imp_png").files[0];
  if(!name||!gj||!png){m.textContent="名前と 2 つのファイルを選ぶ"; return;}
  m.textContent="送っている…"; try{
    const a=await upload("geojson",gj); if(a.error){m.textContent="失敗: "+a.error;return;}
    const b=await upload("png",png); if(b.error){m.textContent="失敗: "+b.error;return;}
    m.textContent="取り込んでいる…"; const j=await post("/api/import",{name,geojson:a.file,png:b.file}); m.textContent=j.text; m.className=j.text.includes("警告:")?"warn":"note";
    if(j.ok){refreshSources(j.sources); $("add_src").value=name;}
  }catch(e){m.textContent="失敗: "+e;}};
async function post(path,body){const r=await fetch(path,{method:"POST",headers:{"Content-Type":"application/json","X-Save-Token":TOKEN},body:JSON.stringify(body)});return r.json();}
async function act(path,label){$("msg").textContent=label+"…"; try{const j=await post(path,{plan});$("msg").textContent=j.text;}catch(e){$("msg").textContent="失敗: "+e;}}
$("save").onclick=()=>act("/api/save","保存"); $("make").onclick=()=>act("/api/make","保存して貼る(数秒〜数十秒)");
$("quit").onclick=async()=>{try{await post("/api/quit",{});}catch(e){} $("msg").textContent="終了した(このタブは閉じてよい)";};
(async()=>{S=await (await fetch("/api/state")).json(); plan=S.plan;
  $("names").textContent="元の陸 "+plan.base+" → 新しい陸 "+plan.as;
  $("add_src").innerHTML=S.sources.map(s=>'<option value="'+esc(s.name)+'">'+esc(s.name)+' ('+esc(s.region)+' '+esc(s.size_m)+' m)</option>').join("");
  if(!S.sources.length){$("src_note").textContent="取り込んだ書き出しが無い。下の「新しい書き出しを取り込む」で、取り込む"; $("imp").open=true;}
  await new Promise(res=>{baseImg.onload=res;baseImg.src="/base.png";});
  if(S.has_photo) await new Promise(res=>{photoImg.onload=res;photoImg.onerror=res;photoImg.src="/photo.jpg";}); else $("show_photo").parentElement.style.display="none";
  $("show_photo").addEventListener("input",draw);
  toUI(); resize(); fitRect();})();
</script></body></html>
"""
