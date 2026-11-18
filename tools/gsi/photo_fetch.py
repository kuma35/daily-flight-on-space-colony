"""Fetch the aerial-photo tiles (GSI tiles) that a strip needs, newest year first, and record where each came from.

JP: 帯(`strip_cut.py` の 1 本、または `strip_pieces.py` の片 3 つ)の床に貼る航空写真(地理院タイル)を、必要な範囲だけ、
**撮影年が新しい順**に取得する。取得したタイルごとの出所(種類・撮影年・URL・SHA-256・ETag・Last-Modified・日時)を、
`provenance.sqlite`(`provdb.py`。開発用)に残す。タイルの画像は、リポジトリの外(`~/work/daily-flight-on-space-colony-data/gsi/photo/`)。

  選び方(タイルの位置 z/x/y ごと):
    1. 年度別空中写真(`nendophoto<年>`。2007 年以降。PNG)を、新しい年から順に試す(その年の写真が無い所は 404)。最初に取れたものを採用する(`main`)。
       **年度別の PNG は、撮影範囲の外が透明**。ほとんど(50% 超)透明なタイルは採用せず、次の年へ(probes に 299 を記録)。
    2. どの年も無ければ、全国最新写真(`seamlessphoto`。JPEG。撮影年は不明の合成)を `main` にする。
    3. `main` に透明な部分が(0.5% 超)あれば、そこを埋める `seamlessphoto` を `fill` として取る(焼くときに、透明な画素だけ `fill` から引く)。
    4. どれも無ければ、そのタイルは無し(貼らない)。
  年の確認は、親のタイル(ズーム 14。約 2.4 km 四方)ごとに、新しい年から HEAD で調べ(その年の写真があれば、ズーム 14 のタイルがあるという前提。
  地理院タイル一覧で、年度別空中写真はズーム 14〜18)、写真がある親の子(ズーム 16)だけを取りに行く。無かった子は、次に新しい年を試す。
  確認・取得とも、間隔を空け(既定 0.25 秒)、429/5xx・接続の途中切れは待って取り直す。404 と 299 は `probes` に残し、**再実行しても取り直さない**
  (`--refresh` で、親の確認・タイルとも、取り直す)。

使い方:
    python3 -I tools/gsi/photo_fetch.py <帯のフォルダ> <地域格子のフォルダ> [--zoom 16] [--years <現在の年>-2007。例 2026-2007] [--sleep 0.25] [--dry-run] [--refresh]
  --dry-run: 取得せず、必要なタイルの数と、親の数だけを出す。
タイルが必要な範囲 = 帯の床のうち地形がある所(flags の被覆)が当たる地面(12 m の升で計算。焼くとき(6 m)に縁のタイルが足りなくならないよう、
  細かめにしてある)。**タイルの保存先は git の外**(`provdb.DEFAULT_CACHE`)。データベースは `tools/gsi/provenance.sqlite`(写真の画素は入らない)。
"""
import datetime
import hashlib
import http.client
import io
import math
import os
import sys
import time
import urllib.error
import urllib.request

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import provdb  # noqa: E402
import strip_geometry  # noqa: E402

USER_AGENT = "daily-flight-on-space-colony-dev-tool (personal, non-commercial; one-time fetch with local cache)"
PARENT_ZOOM = 14
COARSE_CELL = 12.0
RETRY_WAIT = (2.0, 8.0, 30.0)
MAIN_REJECT = 0.5            # この割合(0〜1)を超えて透明な年度別タイルは、採用しない
FILL_MIN = 0.005             # この割合を超えて透明な main には、fill(seamlessphoto)を取る
STATUS_MOSTLY_TRANSPARENT = 299
SKIP_STATUSES = (404, STATUS_MOSTLY_TRANSPARENT)


def tile_xy(lat, lon, z):
    """Return the fractional tile coordinates (x, y) of a point at zoom z (Web Mercator).

    JP: 緯度経度 → ズーム z のタイル座標(小数。整数部がタイルの番号、小数部がタイル内の位置)。
    """
    n = 2.0 ** z
    x = (lon + 180.0) / 360.0 * n
    y = (1.0 - np.arcsinh(np.tan(np.radians(lat))) / math.pi) / 2.0 * n
    return x, y


def transparent_fraction(data):
    """Return the fraction of transparent pixels of an image given as bytes (0 for images without alpha); raise ValueError if it is not an image.

    JP: 画像(バイト列)の、透明な画素の割合(α のない画像は 0)。画像でなければ ValueError。
    """
    try:
        with Image.open(io.BytesIO(data)) as im:
            im.load()
            if im.mode in ("RGBA", "LA") or "transparency" in im.info:
                a = np.asarray(im.convert("RGBA"))[:, :, 3]
                return float((a < 128).mean())
            return 0.0
    except Exception as e:  # noqa: BLE001 (PIL の失敗は種類が多い)
        raise ValueError("画像として読めない: %s" % e)


def required_tiles(strip_dir, region_dir, zoom, cell=COARSE_CELL):
    """Return the set of (x, y) tiles that the covered floor of the strip looks at.

    JP: 帯の床のうち地形がある所が当たる地面を覆う、ズーム zoom のタイルの集合。
    """
    g = strip_geometry.texel_geometry(strip_dir, region_dir, cell)
    cov = (g["flags"] & strip_geometry.FLAG_COVERED) > 0
    x, y = tile_xy(g["lat"][cov], g["lon"][cov], zoom)
    return set(zip(np.floor(x).astype(int).tolist(), np.floor(y).astype(int).tolist()))


class Http:
    """A polite HTTP client: spaced requests, retries on 429/5xx and broken connections, a custom user agent.

    JP: 間隔を空け、429/5xx・接続の途中切れは待って取り直す HTTP 取得。404 は、その年の写真が無いという普通の答え。
    """

    def __init__(self, sleep):
        self.sleep = sleep
        self._last = 0.0
        self.requests = 0

    def _wait(self):
        d = self.sleep - (time.time() - self._last)
        if d > 0:
            time.sleep(d)
        self._last = time.time()

    def request(self, url, method="GET", headers=None):
        """Return (status, body bytes or b'', headers dict).

        JP: headers は追加のヘッダ(条件付き取得の If-None-Match など)。304(変更なし)は、404 と同じく、そのまま返す。
        """
        for attempt in range(len(RETRY_WAIT) + 1):
            self._wait()
            self.requests += 1
            req = urllib.request.Request(url, method=method, headers=dict({"User-Agent": USER_AGENT}, **(headers or {})))
            try:
                with urllib.request.urlopen(req, timeout=60) as r:
                    return r.status, (r.read() if method == "GET" else b""), dict(r.headers)
            except urllib.error.HTTPError as e:
                if e.code == 404:
                    return 404, b"", {}
                if e.code == 304:
                    return 304, b"", dict(e.headers) if e.headers else {}
                if e.code in (429, 500, 502, 503, 504) and attempt < len(RETRY_WAIT):
                    wait = RETRY_WAIT[attempt]
                    ra = e.headers.get("Retry-After") if e.headers else None
                    if ra and ra.isdigit():
                        wait = max(wait, min(float(ra), 120.0))
                    time.sleep(wait)
                    continue
                raise SystemExit("HTTP %d: %s" % (e.code, url))
            except (urllib.error.URLError, TimeoutError, http.client.HTTPException, ConnectionError) as e:
                if attempt < len(RETRY_WAIT):
                    time.sleep(RETRY_WAIT[attempt])
                    continue
                raise SystemExit("接続できない: %s (%s)" % (url, e))
        raise SystemExit("取得できない: " + url)


class ParentYears:
    """The years that have a photo around a parent tile, probed lazily from the newest.

    JP: 親のタイル(ズーム 14)で、その年の写真がある年のリスト。新しい年から順に、必要になったときだけ HEAD で調べる(記録済みは読み返す。
    refresh のときは、記録を使わず調べ直す)。
    """

    def __init__(self, db, http, years, px, py, refresh):
        self.db, self.http, self.px, self.py, self.refresh = db, http, px, py, refresh
        self.todo = list(years)            # 新しい順。まだ調べていない年
        self.found = []                    # 写真がある年(新しい順)

    def _probe_next(self):
        year = self.todo.pop(0)
        sid = provdb.ensure_year_source(self.db, year)
        row = None if self.refresh else self.db.execute(
            "SELECT status FROM probes WHERE z=? AND x=? AND y=? AND source_id=?", (PARENT_ZOOM, self.px, self.py, sid)).fetchone()
        if row is not None:
            status = row[0]
        else:
            url, _ = provdb.source_url(self.db, sid, PARENT_ZOOM, self.px, self.py)
            status, _, _ = self.http.request(url, "HEAD")
            self.db.execute("INSERT OR REPLACE INTO probes VALUES (?,?,?,?,?,?)", (PARENT_ZOOM, self.px, self.py, sid, status, provdb.now()))
            self.db.commit()
        if status == 200:
            self.found.append(year)

    def candidates(self):
        """Yield the years that have a photo, newest first, probing more years only when asked.

        JP: 写真がある年を、新しい順に 1 つずつ返す。次の年は、次を要求されたときに初めて調べる。
        """
        i = 0
        while True:
            while i >= len(self.found) and self.todo:
                self._probe_next()
            if i >= len(self.found):
                return
            yield self.found[i]
            i += 1


def save_tile(db, cache, z, x, y, role, sid, year, url, ext, body, headers, status):
    """Write the tile file and its provenance row (JP: タイルのファイルと出所の行を書く)."""
    rel = os.path.join(sid, str(z), str(x), "%d.%s" % (y, ext))
    path = os.path.join(cache, rel)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(body)
    db.execute("INSERT OR REPLACE INTO tiles VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
               (z, x, y, role, sid, year, url, status, len(body), hashlib.sha256(body).hexdigest(), headers.get("ETag"), headers.get("Last-Modified"),
                provdb.now(), rel))
    db.commit()


def _probe_status(db, z, x, y, sid):
    row = db.execute("SELECT status FROM probes WHERE z=? AND x=? AND y=? AND source_id=?", (z, x, y, sid)).fetchone()
    return row[0] if row else None


def _record(db, z, x, y, sid, status):
    db.execute("INSERT OR REPLACE INTO probes VALUES (?,?,?,?,?,?)", (z, x, y, sid, status, provdb.now()))
    db.commit()                                              # 次の HTTP の間、書き込みのロックを持たない


def _fetch_checked(db, http, z, x, y, sid, refresh):
    """GET a tile; return (url, ext, body, headers) or None (404, not an image, or a source that is recorded as missing).

    JP: タイル 1 枚を取る。無い(404)・画像でない・記録済みの「無い」なら None。
    """
    if not refresh and _probe_status(db, z, x, y, sid) in SKIP_STATUSES:
        return None
    url, ext = provdb.source_url(db, sid, z, x, y)
    status, body, headers = http.request(url)
    if status != 200:
        _record(db, z, x, y, sid, status)
        return None
    try:
        transparent_fraction(body)
    except ValueError:
        _record(db, z, x, y, sid, 415)                       # 画像でなかった(本体が壊れている)。次回は取り直す扱いにしないよう、記録だけ残す
        return None
    return url, ext, body, headers


def fetch_tile(db, http, cache, parents, z, x, y, years, refresh):
    """Fetch one tile (main, and fill if main has transparent parts). Return the main source id, or None.

    JP: タイル 1 枚: `main`(その位置の写真がある最も新しい年。ほとんど透明な年は飛ばす。無ければ seamlessphoto)と、
    `main` に透明な部分があるときの `fill`(seamlessphoto)。採用した main の種類を返す(無ければ None)。
    """
    row = db.execute("SELECT source_id, local_path FROM tiles WHERE z=? AND x=? AND y=? AND role='main' AND status=200", (z, x, y)).fetchone()
    main_sid = None
    main_tf = 0.0
    if row is not None and not refresh and os.path.exists(os.path.join(cache, row[1])):
        with open(os.path.join(cache, row[1]), "rb") as f:
            main_tf = transparent_fraction(f.read())
        if main_tf > MAIN_REJECT:                            # 取得済みでも、ほとんど透明なら不採用にして選び直す(次回以降は飛ばす)
            _record(db, z, x, y, row[0], STATUS_MOSTLY_TRANSPARENT)
            db.execute("DELETE FROM tiles WHERE z=? AND x=? AND y=? AND role='main'", (z, x, y))
            db.commit()
        else:
            main_sid = row[0]
    if main_sid is None:
        shift = z - PARENT_ZOOM
        pkey = (x >> shift, y >> shift)
        if pkey not in parents:
            parents[pkey] = ParentYears(db, http, years, pkey[0], pkey[1], refresh)
        for year in parents[pkey].candidates():
            sid = provdb.ensure_year_source(db, year)
            got = _fetch_checked(db, http, z, x, y, sid, refresh)
            if got is None:
                continue
            url, ext, body, headers = got
            tf = transparent_fraction(body)
            if tf > MAIN_REJECT:
                _record(db, z, x, y, sid, STATUS_MOSTLY_TRANSPARENT)
                continue
            _record(db, z, x, y, sid, 200)
            save_tile(db, cache, z, x, y, "main", sid, year, url, ext, body, headers, 200)
            main_sid, main_tf = sid, tf
            break
    if main_sid is None:
        got = _fetch_checked(db, http, z, x, y, "seamlessphoto", refresh)
        if got is None:
            return None
        url, ext, body, headers = got
        _record(db, z, x, y, "seamlessphoto", 200)
        save_tile(db, cache, z, x, y, "main", "seamlessphoto", None, url, ext, body, headers, 200)
        return "seamlessphoto"
    if main_sid != "seamlessphoto" and main_tf > FILL_MIN:
        have = db.execute("SELECT local_path FROM tiles WHERE z=? AND x=? AND y=? AND role='fill' AND status=200", (z, x, y)).fetchone()
        if have is None or refresh or not os.path.exists(os.path.join(cache, have[0])):
            got = _fetch_checked(db, http, z, x, y, "seamlessphoto", refresh)
            if got is not None:
                url, ext, body, headers = got
                _record(db, z, x, y, "seamlessphoto", 200)
                save_tile(db, cache, z, x, y, "fill", "seamlessphoto", None, url, ext, body, headers, 200)
    return main_sid


def main():
    """Command line entry point (see the module docstring for usage)."""
    argv = sys.argv[1:]
    opts = {"--zoom": "16", "--years": "%d-2007" % datetime.date.today().year, "--sleep": "0.25", "--db": provdb.DEFAULT_DB, "--cache": provdb.DEFAULT_CACHE}
    flags = {"--dry-run": False, "--refresh": False}
    pos = []
    i = 0
    while i < len(argv):
        if argv[i] in flags:
            flags[argv[i]] = True
            i += 1
        elif argv[i] in opts:
            if i + 1 >= len(argv):
                sys.exit("%s の値が無い" % argv[i])
            opts[argv[i]] = argv[i + 1]
            i += 2
        elif argv[i].startswith("--"):
            sys.exit("未知のオプション: %s\n%s" % (argv[i], __doc__))
        else:
            pos.append(argv[i])
            i += 1
    if len(pos) < 2:
        sys.exit(__doc__)
    strip_dir, region_dir = os.path.expanduser(pos[0]), os.path.expanduser(pos[1])
    try:
        zoom, sleep = int(opts["--zoom"]), float(opts["--sleep"])
        y_hi, y_lo = [int(v) for v in opts["--years"].split("-")]
    except ValueError:
        sys.exit("--zoom / --sleep / --years(例 2025-2007)の値が正しくない")
    if zoom < PARENT_ZOOM or zoom > 18:
        sys.exit("--zoom は 14〜18")
    years = list(range(y_hi, y_lo - 1, -1))
    cache = os.path.expanduser(opts["--cache"])
    tiles = sorted(required_tiles(strip_dir, region_dir, zoom))
    parents_n = len({(x >> (zoom - PARENT_ZOOM), y >> (zoom - PARENT_ZOOM)) for x, y in tiles})
    print("必要なタイル(ズーム %d): %d 枚、親(ズーム %d): %d 個、年: %d〜%d" % (zoom, len(tiles), PARENT_ZOOM, parents_n, y_hi, y_lo), flush=True)
    if flags["--dry-run"]:
        return
    db = provdb.connect(opts["--db"])
    http = Http(sleep)
    parents = {}
    got = {}
    for k, (x, y) in enumerate(tiles, 1):
        sid = fetch_tile(db, http, cache, parents, zoom, x, y, years, flags["--refresh"])
        got[sid] = got.get(sid, 0) + 1
        if k % 50 == 0 or k == len(tiles):
            print("  [%d/%d] リクエスト %d 回。種類別: %s" % (k, len(tiles), http.requests, dict(sorted(got.items(), key=lambda kv: str(kv[0])))), flush=True)
    db.commit()
    print("完了。種類別(None = 写真なし):", dict(sorted(got.items(), key=lambda kv: str(kv[0]))))


if __name__ == "__main__":
    main()
