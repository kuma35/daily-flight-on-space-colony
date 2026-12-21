"""Serve a planning map on localhost and save the user's decisions straight into plans/ (no ~/Downloads).

JP: 地図(`cut_planner.py`・`lod2_map.py` が作った HTML)を、このパソコンの中(127.0.0.1)だけで配り、ブラウザの「保存」を、
`tools/plateau/plans/` へ**直接**書く(`~/Downloads` を経由しない。ファイルの移動の手作業と、古いファイルの取り違えをなくす。2026-11-14)。
標準ライブラリだけ。書けるのは、許された名前(`<都市>_cut_plan.json`・`<都市>_lod2_picks.json`)の JSON だけ(経路の抜け道なし・5 MB まで)。
HTML は、配るときに、保存先(`window.SAVE_ENDPOINT`)と、起動ごとの合言葉(`window.SAVE_TOKEN`)を差し込む(ファイルとして直接開いたときは、これまでどおり、ダウンロードになる)。
**ほかのウェブページからの書き込みを防ぐ**(2026-11-14 の critic の指摘): POST は、(1) Host が `127.0.0.1:<ポート>`(DNS rebinding 対策)、(2) Origin があれば同じ origin、
(3) Content-Type が application/json、(4) ヘッダー `X-Save-Token` が起動ごとの乱数と一致、のすべてを満たすときだけ受ける。独自ヘッダーのため、別の origin からは、事前確認(preflight)で止まる(OPTIONS には応じない)。
止めるのは、ページの「保存して終了」「保存せずに中断」ボタン(POST /quit。保存と同じ検査)か Ctrl-C。

使い方: `city.py <都市> plan --serve` / `lod2-map --serve` から呼ばれる。単独では:
    python3 -I tools/plateau/map_server.py <HTML> <都市> [--port 8765] [--no-browser]
"""
import http.server
import json
import os
import re
import secrets
import sys
import threading
import time
import webbrowser

HERE = os.path.dirname(os.path.abspath(__file__))
PLANS = os.path.join(HERE, "plans")
MAX_BYTES = 5 * 1024 * 1024


def allowed_names(city):
    """Return the file names that may be saved for a city (JP: 保存してよいファイル名)."""
    return {"%s_cut_plan.json" % city, "%s_lod2_picks.json" % city, "%s_course.json" % city, "%s_airport.json" % city}


def make_handler(html_text, city, plans_dir, token=None, scan=None):
    """Build the request handler class (JP: 要求の処理の class を作る。token = 起動ごとの合言葉。scan = 帯の LOD2 を調べる関数)。

    scan(plan, progress) -> result dict(`lod2_scan.scan` を、都市の設定でくるんだもの。None ならボタンを出さない)。
    """
    ok_names = allowed_names(city)
    token = token or secrets.token_hex(16)
    scan_state = {"running": False, "done": 0, "total": 0, "msg": "", "result": None, "error": None}
    scan_lock = threading.Lock()
    state = {"reason": None, "saved": []}                 # 止まった理由(abort = 保存せずに中断 / saved = 保存して終了 / None = Ctrl-C)と、この間に保存したファイル
    extra = ' window.SCAN_ENDPOINT = "/lod2scan";' if scan else ""
    page = html_text.replace("</head>", '<script>window.SAVE_ENDPOINT = "/save"; window.SAVE_TOKEN = "%s";%s</script></head>' % (token, extra), 1)

    def run_scan(plan):
        """Run the scan in a thread and keep its progress (JP: 調べる処理を別のスレッドで走らせ、進みを記録する)."""
        def progress(done, total, msg):
            with scan_lock:
                scan_state.update(done=done, total=total, msg=msg)
        try:
            result = scan(plan, progress)
            with scan_lock:
                scan_state.update(running=False, result=result, error=None, msg="完了")
        except BaseException as e:                              # noqa: BLE001  失敗は、画面に出す(サーバーは止めない)
            with scan_lock:
                scan_state.update(running=False, result=None, error="%s: %s" % (type(e).__name__, e))

    class Handler(http.server.BaseHTTPRequestHandler):
        """Serve the page and accept saves (JP: ページを配り、保存を受ける)."""

        def log_message(self, fmt, *args):
            """Keep the console quiet (JP: アクセスのログは出さない)."""

        def _send(self, code, body, ctype="application/json; charset=utf-8"):
            data = body if isinstance(body, bytes) else body.encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def _origin_ok(self):
            """Host must be 127.0.0.1:<port>; Origin, if sent, must be the same origin (JP: Host と Origin の検査。DNS rebinding・別のページからの要求を断る)."""
            port = self.server.server_address[1]
            if self.headers.get("Host") != "127.0.0.1:%d" % port:
                return False
            origin = self.headers.get("Origin")
            return origin is None or origin == "http://127.0.0.1:%d" % port

        def do_GET(self):
            """Serve the page (JP: 地図のページ)."""
            if not self._origin_ok():
                return self._send(403, json.dumps({"error": "forbidden"}))
            if self.path.split("?")[0] in ("/", "/index.html"):
                self._send(200, page, "text/html; charset=utf-8")
            else:
                self._send(404, json.dumps({"error": "not found"}))

        def _authorized(self):
            """Host / Origin / Content-Type / token, in this order (JP: 書き込みと終了の共通の検査)."""
            if not self._origin_ok():
                self._send(403, json.dumps({"error": "forbidden(Host / Origin)"}))
                return False
            if not (self.headers.get("Content-Type") or "").startswith("application/json"):
                self._send(415, json.dumps({"error": "Content-Type は application/json"}))
                return False
            if not secrets.compare_digest(self.headers.get("X-Save-Token") or "", token):
                self._send(403, json.dumps({"error": "合言葉が違う(ページを開き直す)"}, ensure_ascii=False))
                return False
            return True

        def do_POST(self):
            """Save a JSON file into plans/, or stop the server (JP: JSON を plans/ へ保存する。/quit でサーバーを止める)."""
            if self.path in ("/lod2scan/start", "/lod2scan/status"):
                if not scan:
                    return self._send(404, json.dumps({"error": "not found"}))
                if not self._authorized():
                    return None
                n = int(self.headers.get("Content-Length") or 0)
                if n > MAX_BYTES:
                    return self._send(400, json.dumps({"error": "大きすぎる"}, ensure_ascii=False))
                try:
                    body = json.loads(self.rfile.read(n).decode("utf-8") or "{}")
                except ValueError:
                    body = {}
                if self.path == "/lod2scan/status":
                    with scan_lock:
                        return self._send(200, json.dumps(scan_state, ensure_ascii=False))
                segs = body.get("segments") if isinstance(body, dict) else None
                if not (isinstance(segs, list) and segs and all(isinstance(g, dict) and isinstance(g.get("center"), dict) and "bearing_deg" in g for g in segs)):
                    return self._send(400, json.dumps({"error": "計画の segments(中心・方位・長さ)が要る"}, ensure_ascii=False))
                with scan_lock:
                    if scan_state["running"]:
                        return self._send(409, json.dumps({"error": "調べている最中(終わるまで待つ)"}, ensure_ascii=False))
                    scan_state.update(running=True, done=0, total=0, msg="始める", result=None, error=None)
                threading.Thread(target=run_scan, args=({"segments": segs},), daemon=True).start()
                return self._send(200, json.dumps({"started": True}))
            if self.path == "/quit":
                if not self._authorized():
                    return None
                try:
                    body = json.loads(self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode("utf-8") or "{}")
                except ValueError:
                    body = {}
                state["reason"] = "saved" if body.get("reason") == "saved" else "abort"
                self._send(200, json.dumps({"ok": True}))
                threading.Thread(target=self.server.shutdown, daemon=True).start()
                return None
            if not self._origin_ok():
                return self._send(403, json.dumps({"error": "forbidden(Host / Origin)"}))
            if not (self.headers.get("Content-Type") or "").startswith("application/json"):
                return self._send(415, json.dumps({"error": "Content-Type は application/json"}))
            if not secrets.compare_digest(self.headers.get("X-Save-Token") or "", token):
                return self._send(403, json.dumps({"error": "合言葉が違う(ページを開き直す)"}, ensure_ascii=False))
            m = re.match(r"^/save\?name=([A-Za-z0-9_.%\-]+)$", self.path)
            if not m:
                return self._send(404, json.dumps({"error": "not found"}))
            from urllib.parse import unquote
            name = unquote(m.group(1))
            if name not in ok_names:
                return self._send(400, json.dumps({"error": "この名前は保存できない: %s(許す名前: %s)" % (name, sorted(ok_names))}, ensure_ascii=False))
            n = int(self.headers.get("Content-Length") or 0)
            if n <= 0 or n > MAX_BYTES:
                return self._send(400, json.dumps({"error": "大きさが不正(最大 %d バイト)" % MAX_BYTES}, ensure_ascii=False))
            raw = self.rfile.read(n)
            try:
                obj = json.loads(raw.decode("utf-8"))
            except ValueError as e:
                return self._send(400, json.dumps({"error": "JSON として読めない: %s" % e}, ensure_ascii=False))
            os.makedirs(plans_dir, exist_ok=True)
            path = os.path.join(plans_dir, name)
            tmp = path + ".tmp"
            with open(tmp, "w", encoding="utf-8") as f:
                json.dump(obj, f, ensure_ascii=False, indent=1)
                f.write("\n")
            os.replace(tmp, path)
            state["saved"].append(path)
            print("保存した: %s" % path, flush=True)
            return self._send(200, json.dumps({"path": path}, ensure_ascii=False))

    Handler.state = state
    return Handler


def serve(html_path, city, port=0, open_browser=True, plans_dir=PLANS, scan=None):
    """Serve the page until a button or Ctrl-C; return {"reason": "saved" / "abort" / None (Ctrl-C), "saved": [files]} (JP: ボタンか Ctrl-C まで配る。止まった理由と、保存したファイルを返す)."""
    with open(html_path, encoding="utf-8") as f:
        text = f.read()
    handler = make_handler(text, city, plans_dir, scan=scan)
    server = http.server.ThreadingHTTPServer(("127.0.0.1", port), handler)
    url = "http://127.0.0.1:%d/" % server.server_address[1]
    print("地図を配っている: %s\n  保存先: %s\n  止めるのは、ページの「保存せずに中断」「保存して終了」ボタン、または Ctrl-C" % (url, plans_dir), flush=True)
    if open_browser:
        threading.Timer(0.5, lambda: webbrowser.open(url)).start()
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\n止めた(Ctrl-C)", flush=True)
    finally:
        server.server_close()
    st = handler.state
    saved = "、".join(os.path.basename(p) for p in dict.fromkeys(st["saved"]))
    if st["reason"] == "abort":
        print("中断した: 保存せずに止めた。" + ("(ただし、この間に保存したもの: %s)" % saved if saved else "保存したものは無い。"), flush=True)
    elif st["reason"] == "saved":
        print("終了した: 保存して止めた(%s)。" % saved, flush=True)
    return {"reason": st["reason"], "saved": list(st["saved"])}


def post_to(base, path, body, token="tok123", want_body=False):
    """POST a JSON body to a path with the valid headers; return the status (or the body) (JP: テスト用。JSON を POST して、状態(または本文)を返す)."""
    import urllib.error
    import urllib.request
    req = urllib.request.Request(base + path, data=json.dumps(body).encode(), method="POST", headers={"Content-Type": "application/json", "X-Save-Token": token})
    try:
        r = urllib.request.urlopen(req)
        return r.read().decode() if want_body else r.status
    except urllib.error.HTTPError as e:
        return e.code


def post_quit(base, headers, reason=None):
    """POST /quit with the valid headers plus overrides; return the status (JP: テスト用。/quit を呼ぶ)."""
    import urllib.error
    import urllib.request
    h = {"Content-Type": "application/json", "X-Save-Token": "tok123"}
    h.update(headers)
    try:
        body = json.dumps({"reason": reason}).encode() if reason else b"{}"
        return urllib.request.urlopen(urllib.request.Request(base + "/quit", data=body, method="POST", headers=h)).status
    except urllib.error.HTTPError as e:
        return e.code


def _server_stopped(base):
    """Whether the server no longer answers (JP: サーバーが応答しなくなったか。止まるまで少し待つ)."""
    import urllib.request
    for _ in range(20):
        try:
            urllib.request.urlopen(base + "/", timeout=1)
        except OSError:
            return True
        time.sleep(0.1)
    return False


def self_test():
    """Self test: serve, save, reject bad names and foreign requests (JP: 配る・保存する・不正な名前と、ほかのページからの要求を断る)."""
    import tempfile
    import urllib.error
    import urllib.request
    tmp = tempfile.mkdtemp()
    fails = 0

    def check(msg, ok):
        nonlocal fails
        print(("  OK " if ok else "  NG ") + msg)
        fails += 0 if ok else 1
    token = "tok123"
    handler = make_handler("<html><head></head><body>x</body></html>", "abc", tmp, token)
    handler_state = handler.state
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
    port = server.server_address[1]
    threading.Thread(target=server.serve_forever, daemon=True).start()
    base = "http://127.0.0.1:%d" % port
    page = urllib.request.urlopen(base + "/").read().decode()
    check("ページに保存先と合言葉が差し込まれる", "window.SAVE_ENDPOINT" in page and token in page)

    def post(name, body, headers=None, host=None):
        h = {"Content-Type": "application/json", "X-Save-Token": token}
        h.update(headers or {})
        req = urllib.request.Request(base + "/save?name=" + name, data=body, method="POST", headers=h)
        if host:
            req.remove_header("Host")
            req.add_unredirected_header("Host", host)
        try:
            return urllib.request.urlopen(req).status
        except urllib.error.HTTPError as e:
            return e.code
    check("許された名前は保存できる", post("abc_cut_plan.json", b'{"a": 1}') == 200 and json.load(open(os.path.join(tmp, "abc_cut_plan.json"), encoding="utf-8"))["a"] == 1)
    check("picks も保存できる", post("abc_lod2_picks.json", b"[]") == 200)
    check("ほかの都市の名前は断る", post("xyz_cut_plan.json", b"{}") == 400)
    check("経路の抜け道は断る", post("..%2Fevil.json", b"{}") in (400, 404) and not os.path.exists(os.path.join(os.path.dirname(tmp), "evil.json")))
    check("JSON でないものは断る", post("abc_cut_plan.json", b"not json") == 400)
    check("合言葉が違うと断る", post("abc_cut_plan.json", b"{}", {"X-Save-Token": "wrong"}) == 403)
    check("合言葉が無いと断る", post("abc_cut_plan.json", b"{}", {"X-Save-Token": ""}) == 403)
    check("Content-Type が text/plain だと断る(別のページのフォーム送信)", post("abc_cut_plan.json", b"{}", {"Content-Type": "text/plain"}) == 415)
    check("別の Origin からだと断る", post("abc_cut_plan.json", b"{}", {"Origin": "https://evil.example"}) == 403)
    check("Host が違うと断る(DNS rebinding)", post("abc_cut_plan.json", b"{}", host="attacker.example") == 403)
    try:
        r = urllib.request.Request(base + "/", headers={"Host": "attacker.example"})
        code = urllib.request.urlopen(r).status
    except urllib.error.HTTPError as e:
        code = e.code
    check("Host が違うと、ページも配らない(合言葉を読ませない)", code == 403)
    check("一時ファイルを残さない", not [f for f in os.listdir(tmp) if f.endswith(".tmp")])
    # --- LOD2 を調べる窓口(偽の scan)---
    import queue
    gate = queue.Queue()

    def fake_scan(plan, progress):
        progress(1, 2, "1/2 a")
        gate.get(timeout=5)
        progress(2, 2, "2/2 b")
        return {"n_lod2": 3, "segments": plan["segments"]}
    h2 = make_handler("<html><head></head><body>x</body></html>", "abc", tmp, token, scan=fake_scan)
    s2 = http.server.ThreadingHTTPServer(("127.0.0.1", 0), h2)
    threading.Thread(target=s2.serve_forever, daemon=True).start()
    b2 = "http://127.0.0.1:%d" % s2.server_address[1]
    check("scan があると、ページに SCAN_ENDPOINT が入る", "SCAN_ENDPOINT" in urllib.request.urlopen(b2 + "/").read().decode())
    check("scan が無いサーバーでは、SCAN_ENDPOINT が入らず、窓口は 404", "SCAN_ENDPOINT" not in page and post_to(base, "/lod2scan/start", {"segments": []}) == 404)
    seg = {"segments": [{"center": {"lat": 35.0, "lon": 139.0}, "bearing_deg": 90.0, "length_m": 1000.0}]}
    check("調べる: 合言葉が無いと断る", post_to(b2, "/lod2scan/start", seg, token="wrong") == 403)
    check("調べる: 計画の形が不正なら断る", post_to(b2, "/lod2scan/start", {"segments": []}) == 400)
    check("調べる: 開始できる", post_to(b2, "/lod2scan/start", seg) == 200)
    check("調べている最中の 2 回目の開始は 409", post_to(b2, "/lod2scan/start", seg) == 409)
    st = None
    for _ in range(30):
        st = json.loads(post_to(b2, "/lod2scan/status", {}, want_body=True))
        if st["done"] >= 1:
            break
        time.sleep(0.1)
    check("進みが取れる(1/2)", st["running"] and st["done"] == 1 and st["total"] == 2)
    gate.put(1)
    for _ in range(50):
        st = json.loads(post_to(b2, "/lod2scan/status", {}, want_body=True))
        if not st["running"]:
            break
        time.sleep(0.1)
    check("終わると、結果が取れる", not st["running"] and st["result"] and st["result"]["n_lod2"] == 3 and st["error"] is None)
    s2.shutdown()
    check("/quit は、合言葉が無いと断る(サーバーは止まらない)", post_quit(base, {"X-Save-Token": "wrong"}) == 403 and urllib.request.urlopen(base + "/").status == 200)
    check("/quit は、別の Origin からだと断る", post_quit(base, {"Origin": "https://evil.example"}) == 403)
    check("/quit は、正しい要求で 200 を返し、サーバーが止まる", post_quit(base, {}) == 200 and _server_stopped(base))
    check("止まった理由が記録される(reason を送らなければ abort)・この間に保存したファイルが分かる", handler_state["reason"] == "abort" and len(handler_state["saved"]) >= 2)
    server.shutdown()
    print("map_server 自己検査: %s" % ("OK" if not fails else "NG %d 件" % fails))
    return fails


if __name__ == "__main__":
    a = sys.argv[1:]
    if a == ["--self-test"]:
        sys.exit(1 if self_test() else 0)
    if len(a) < 2:
        sys.exit(__doc__)
    port = int(a[a.index("--port") + 1]) if "--port" in a else 0
    serve(a[0], a[1], port, "--no-browser" not in a)
