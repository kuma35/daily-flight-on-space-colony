"""Fetch the GSI elevation tiles (標高タイル) that a strip needs, with a local cache and a provenance record.

JP: 帯(計画の JSON)にかかる地理院の標高タイル(PNG。`dem5a_png` `dem5b_png` `dem5c_png` = z15、`dem_png` = DEM10B・z14)を、
**必要な範囲だけ**取得する。PLATEAU の地形が無い場所の「陸」を作る道具(`dem_to_region.py` が地域格子にまとめる)。
  - タイルごとに、層の優先順(既定 dem5a → dem5b → dem5c → dem10b)で試す。欠測の画素が(0.1% 未満に)無くなるまで、次の層も取る。
    404 は「その層が無い」という普通の答え(`probes` に残し、再実行しても取り直さない。`--refresh` で取り直す)。
  - 間隔を空け(既定 0.25 秒)、429/5xx は待って取り直す(`photo_fetch.Http`)。`--refresh` は、`If-None-Match`(ETag)の条件付き取得
    (304 なら本体を取らない)。
  - 出所(層・URL・SHA-256・ETag・Last-Modified・日時)は、`provenance.sqlite`(`provdb.py`)の `tiles`(役割 `dem:<層>`)に残す。
    タイルの画像は、リポジトリの外 `~/work/daily-flight-on-space-colony-data/gsi/dem/`。
  - 標高タイルは、元の標高点を線形に平滑化した値。**地表面**(建物・高架橋の高さは入らない)。0.01 m 単位。欠測は 2^23。

使い方:
    python3 -I tools/gsi/dem_fetch.py <計画の JSON> [--pad-m 700] [--layers dem5a,dem5b,dem5c,dem10b] [--sleep 0.25] [--dry-run] [--refresh]
    python3 -I tools/gsi/dem_fetch.py --self-test
"""
import hashlib
import io
import math
import os
import sys
import time

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(os.path.dirname(HERE), "plateau"))
import photo_fetch  # noqa: E402
import provdb  # noqa: E402

DEM_CACHE = os.path.expanduser("~/work/daily-flight-on-space-colony-data/gsi/dem")
BASE_ZOOM = 15                                  # 必要なタイルを数えるズーム(dem5a 系の最大)
# 層の名前 → (タイルの種類, ズーム, 説明)
LAYERS = {
    "dem5a": ("dem5a_png", 15, "DEM5A(航空レーザ測量。約 5 m)"),
    "dem5b": ("dem5b_png", 15, "DEM5B(写真測量・画素 20 cm。約 5 m)"),
    "dem5c": ("dem5c_png", 15, "DEM5C(写真測量・画素 40 cm。約 5 m)"),
    "dem10b": ("dem_png", 14, "DEM10B(1/2.5 万地形図の等高線。約 10 m)"),
}
DEFAULT_LAYERS = ("dem5a", "dem5b", "dem5c", "dem10b")
NODATA_RAW = 1 << 23
NODATA_OK = 0.001                               # 欠測の画素がこの割合未満なら、そのタイルは、その層で足りる
TILE_PX = 256


def decode_png(data):
    """Decode a GSI elevation tile (PNG bytes) to a float32 array in metres, NaN for no data.

    JP: 標高タイルの PNG を、標高(m)の 256x256 の配列にする。x = R·2^16 + G·2^8 + B。x = 2^23 は欠測(NaN)、x < 2^23 は x·0.01 m、
    それより大きければ (x − 2^24)·0.01 m。
    """
    with Image.open(io.BytesIO(data)) as im:
        rgb = np.asarray(im.convert("RGB")).astype(np.int64)
    x = rgb[:, :, 0] * 65536 + rgb[:, :, 1] * 256 + rgb[:, :, 2]
    h = np.where(x < NODATA_RAW, x, x - (1 << 24)).astype(np.float64) * 0.01
    h[x == NODATA_RAW] = np.nan
    return h.astype(np.float32)


def tile_lat_lon(z, tx, ty):
    """Return (lat, lon) arrays (256x256) of the pixel centres of a tile (JP: タイルの画素の中心の緯度・経度)."""
    n = 2.0 ** z
    u = (tx + (np.arange(TILE_PX) + 0.5) / TILE_PX) / n                       # 経度方向(列)
    v = (ty + (np.arange(TILE_PX) + 0.5) / TILE_PX) / n                       # 緯度方向(行)
    lon = u * 360.0 - 180.0
    lat = np.degrees(np.arctan(np.sinh(math.pi * (1.0 - 2.0 * v))))
    return lat[:, None] * np.ones((1, TILE_PX)), np.ones((TILE_PX, 1)) * lon[None, :]


def tile_center(z, tx, ty):
    """Return (lat, lon) of the centre of a tile (JP: タイルの中心の緯度・経度)."""
    n = 2.0 ** z
    return (math.degrees(math.atan(math.sinh(math.pi * (1.0 - 2.0 * (ty + 0.5) / n)))), (tx + 0.5) / n * 360.0 - 180.0)


def required_tiles(plan, pad_m, zoom=BASE_ZOOM):
    """Return the sorted list of (x, y) tiles at `zoom` that touch the strip of the plan widened by pad_m.

    JP: 計画の帯(区間つきなら、どれかの区間)を pad_m だけ広げた範囲にかかるタイル(ズーム zoom)。タイルの中心が範囲(+ タイルの半分の対角)に入るもの。
    """
    from dem_mosaic_multi import in_strip      # noqa: E402 (plateau/ 側。ネットワークは使わない)
    segs = plan.get("segments") or [{"center": plan["center"], "bearing_deg": plan["bearing_deg"], "length_m": plan.get("length_m", 30000.0)}]
    lats = [g["center"]["lat"] for g in segs]
    lons = [g["center"]["lon"] for g in segs]
    reach = max(g.get("length_m", 30000.0) for g in segs) / 2 + pad_m + 3000.0         # 区間の端 + 余白(+ 幅)の概算
    dlat, dlon = reach / 111000.0, reach / (111320.0 * math.cos(math.radians(sum(lats) / len(lats))))
    x0, y0 = photo_fetch.tile_xy(max(lats) + dlat, min(lons) - dlon, zoom)
    x1, y1 = photo_fetch.tile_xy(min(lats) - dlat, max(lons) + dlon, zoom)
    half_tile = 0.5 * math.hypot(*[(40075016.0 * math.cos(math.radians(lats[0])) / 2.0 ** zoom)] * 2)
    out = []
    for ty in range(int(math.floor(y0)), int(math.floor(y1)) + 1):
        for tx in range(int(math.floor(x0)), int(math.floor(x1)) + 1):
            lat, lon = tile_center(zoom, tx, ty)
            if in_strip(plan, lat, lon, pad_m + half_tile):
                out.append((tx, ty))
    return out


def children_to_parent(tx, ty, z_from, z_to):
    """Return the tile at zoom z_to (<= z_from) that contains the tile (tx, ty) of zoom z_from (JP: 上位ズームの親タイル)."""
    s = z_from - z_to
    return tx >> s, ty >> s


class DemCache:
    """The tile cache and the provenance record (JP: タイルのキャッシュと、出所の記録)."""

    def __init__(self, db, http, root=DEM_CACHE, refresh=False):
        self.db, self.http, self.root, self.refresh = db, http, root, refresh
        self.stats = {"fetched": 0, "cached": 0, "missing": 0, "not_modified": 0, "bytes": 0}

    def source_id(self, layer):
        """Register the source of a layer and return its id (JP: 層の種類を登録して ID を返す)."""
        kind, zoom, note = LAYERS[layer]
        db = self.db
        db.execute("INSERT OR IGNORE INTO sources VALUES (?,?,?,?,?,?,?)",
                   (kind, "dem", None, "https://cyberjapandata.gsi.go.jp/xyz/%s/{z}/{x}/{y}.png" % kind, "png", provdb.CREDIT_GSI, "標高タイル " + note))
        return kind

    def path(self, layer, z, x, y):
        """Cache path of a tile (JP: タイルの置き場所)."""
        return os.path.join(self.root, LAYERS[layer][0], str(z), str(x), "%d.png" % y)

    def get(self, layer, x, y):
        """Return the elevation array (m, NaN = no data) of the tile (x, y) of the layer, or None if the layer has no such tile.

        JP: 層のタイル(その層のズームの x, y)を、標高(m)の配列で返す。その層に無ければ None。取得は、キャッシュに無いときだけ。
        """
        z = LAYERS[layer][1]
        sid = self.source_id(layer)
        p = self.path(layer, z, x, y)
        role = "dem:" + layer
        row = self.db.execute("SELECT status, etag FROM tiles WHERE z=? AND x=? AND y=? AND role=?", (z, x, y, role)).fetchone()
        probe = self.db.execute("SELECT status FROM probes WHERE z=? AND x=? AND y=? AND source_id=?", (z, x, y, sid)).fetchone()
        have = row is not None and row[0] == 200 and os.path.exists(p)
        if not self.refresh:
            if have:
                self.stats["cached"] += 1
                with open(p, "rb") as f:
                    return decode_png(f.read())
            if probe is not None and probe[0] == 404:
                self.stats["missing"] += 1
                return None
        url, _ = provdb.source_url(self.db, sid, z, x, y)
        headers = {"If-None-Match": row[1]} if (self.refresh and have and row[1]) else None
        status, body, hdr = self.http.request(url, "GET", headers)
        now = provdb.now()
        if status == 404:
            if have:                                            # 更新で無くなった: 古いタイルを使い続けない
                self.db.execute("DELETE FROM tiles WHERE z=? AND x=? AND y=? AND role=?", (z, x, y, role))
                os.remove(p)
            self.db.execute("INSERT OR REPLACE INTO probes VALUES (?,?,?,?,?,?)", (z, x, y, sid, 404, now))
            self.db.commit()
            self.stats["missing"] += 1
            return None
        if status == 304 and have:
            self.stats["not_modified"] += 1
            with open(p, "rb") as f:
                return decode_png(f.read())
        arr = decode_png(body)                                  # 画像でなければ、ここで例外
        os.makedirs(os.path.dirname(p), exist_ok=True)
        tmp = p + ".tmp"
        with open(tmp, "wb") as f:
            f.write(body)
        os.replace(tmp, p)
        self.db.execute("INSERT OR REPLACE INTO tiles VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                        (z, x, y, role, sid, None, url, 200, len(body), hashlib.sha256(body).hexdigest(),
                         hdr.get("ETag"), hdr.get("Last-Modified"), now, os.path.relpath(p, self.root)))
        self.db.commit()
        self.stats["fetched"] += 1
        self.stats["bytes"] += len(body)
        return arr


def collect(plan, layers, cache, pad_m, log=print):
    """Fetch the tiles layer by layer and return {layer: {(x, y): array}} (JP: 層の優先順に取得し、層ごとのタイルを返す).

    必要なタイル(ズーム 15)ごとに、欠測が足りるまで次の層も取る。ズーム 14 の層(dem10b)は、親のタイルで調べる。
    """
    need = required_tiles(plan, pad_m)
    got = {l: {} for l in layers}
    unresolved = set(need)
    for layer in layers:
        if not unresolved:
            break
        z = LAYERS[layer][1]
        todo = sorted({children_to_parent(x, y, BASE_ZOOM, z) for x, y in unresolved})
        log("  層 %s(z%d): タイル %d 枚を調べる" % (layer, z, len(todo)))
        ok = set()
        for i, (x, y) in enumerate(todo):
            arr = cache.get(layer, x, y)
            if arr is None:
                continue
            got[layer][(x, y)] = arr
            if float(np.isnan(arr).mean()) < NODATA_OK:
                ok.add((x, y))
            if (i + 1) % 50 == 0:
                log("    %d/%d" % (i + 1, len(todo)))
        unresolved = {t for t in unresolved if children_to_parent(t[0], t[1], BASE_ZOOM, z) not in ok}
    return need, got, unresolved


def main():
    """Command-line entry (JP: コマンドライン)."""
    import json
    args = sys.argv[1:]
    if "--self-test" in args:
        self_test()
        return
    opts = {"--pad-m": "700", "--layers": ",".join(DEFAULT_LAYERS), "--sleep": "0.25"}
    flags = {"--dry-run": False, "--refresh": False}
    pos = []
    i = 0
    while i < len(args):
        a = args[i]
        if a in flags:
            flags[a] = True
        elif a in opts and i + 1 < len(args):
            opts[a] = args[i + 1]
            i += 1
        elif a.startswith("--"):
            sys.exit("不明なオプション: " + a)
        else:
            pos.append(a)
        i += 1
    if len(pos) != 1:
        sys.exit(__doc__)
    layers = [s for s in opts["--layers"].split(",") if s]
    for l in layers:
        if l not in LAYERS:
            sys.exit("不明な層: %s(%s)" % (l, ", ".join(LAYERS)))
    with open(os.path.expanduser(pos[0]), encoding="utf-8") as f:
        plan = json.load(f)
    pad = float(opts["--pad-m"])
    need = required_tiles(plan, pad)
    print("必要なタイル(z%d): %d 枚(帯 + 余白 %.0f m)。1 枚 約 100 KB → 最大 約 %.0f MB" % (BASE_ZOOM, len(need), pad, len(need) * 0.1))
    if flags["--dry-run"]:
        return
    db = provdb.connect()
    cache = DemCache(db, photo_fetch.Http(float(opts["--sleep"])), refresh=flags["--refresh"])
    t0 = time.time()
    _, got, unresolved = collect(plan, layers, cache, pad)
    print("取得 %d・キャッシュ %d・無し %d・変更なし %d、%d バイト。%.0f 秒" % (
        cache.stats["fetched"], cache.stats["cached"], cache.stats["missing"], cache.stats["not_modified"], cache.stats["bytes"], time.time() - t0))
    for l in layers:
        print("  %s: %d 枚" % (l, len(got[l])))
    if unresolved:
        print("注意: どの層でも欠測が残るタイル(z%d): %d 枚(海・範囲の外。床になる)" % (BASE_ZOOM, len(unresolved)))


def _png(raw):
    """Make an RGB PNG (bytes) from a 256x256 array of raw 24-bit values (JP: 24 ビットの値の配列から PNG)."""
    rgb = np.stack([(raw >> 16) & 255, (raw >> 8) & 255, raw & 255], axis=-1).astype(np.uint8)
    b = io.BytesIO()
    Image.fromarray(rgb, "RGB").save(b, "PNG")
    return b.getvalue()


def self_test():
    """Check decoding, tile coordinates and the required tiles on synthetic data (no network).

    JP: 合成データで、PNG の復号(正・負・欠測)・タイルの座標・必要なタイルの範囲・層の優先を確かめる(ネットワークなし)。
    """
    import tempfile
    # 復号: 12.34 m、−5.00 m、欠測
    raw = np.full((256, 256), 1234, dtype=np.int64)
    raw[0, 0] = (1 << 24) - 500
    raw[0, 1] = NODATA_RAW
    h = decode_png(_png(raw))
    assert abs(h[5, 5] - 12.34) < 1e-4, h[5, 5]
    assert abs(h[0, 0] + 5.0) < 1e-4, h[0, 0]
    assert np.isnan(h[0, 1]) and np.isnan(h).sum() == 1
    # タイル座標: 往復(画素の中心 → タイル座標 → 同じタイル)
    lat, lon = tile_lat_lon(15, 29037, 12892)
    x, y = photo_fetch.tile_xy(lat[128, 128], lon[128, 128], 15)
    assert int(x) == 29037 and int(y) == 12892 and abs((x % 1) - 0.5) < 0.01, (x, y)
    assert lat[0, 0] > lat[255, 0] and lon[0, 0] < lon[0, 255]              # 行 0 = 北、列 0 = 西
    assert children_to_parent(29037, 12892, 15, 14) == (14518, 6446)
    # 必要なタイル: 東西に 4 km の帯(中心のタイルを含み、遠いタイルは含まない)
    plan = {"center": {"lat": 35.0, "lon": 133.5}, "bearing_deg": 90.0, "length_m": 4000.0}
    t = required_tiles(plan, 700.0)
    cx, cy = photo_fetch.tile_xy(35.0, 133.5, 15)
    assert (int(cx), int(cy)) in t
    assert all(abs(a - cx) < 2000 / 3.9 / 256 + 4 and abs(b - cy) < 8 for a, b in t), "範囲が広すぎる"
    assert not any(abs(a - cx) > 40 for a, b in t)
    assert len(t) > 20
    # 層の優先: 偽の取得(dem5a が欠測だらけ → dem5b も取る。dem5a の無い所 → dem5b が埋める)
    class Fake(DemCache):
        def __init__(self):
            self.n = []

        def get(self, layer, x, y):
            self.n.append((layer, x, y))
            if layer == "dem5a":
                return None if x % 2 else np.full((256, 256), 10.0, np.float32)
            return np.full((256, 256), 20.0, np.float32)
    f = Fake()
    need, got, unres = collect(plan, ("dem5a", "dem5b"), f, 700.0, log=lambda *_: None)
    assert not unres and {k[0] for k in f.n} == {"dem5a", "dem5b"}
    assert all(x % 2 for x, _ in got["dem5b"]) and not any(x % 2 for x, _ in got["dem5a"])
    # 実キャッシュ(一時フォルダ・偽の HTTP): 取得 → 2 回目はキャッシュ、404 は取り直さない
    class FakeHttp:
        def __init__(self):
            self.calls = 0

        def request(self, url, method="GET", headers=None):
            self.calls += 1
            if "/dem5a_png/" in url:
                return 404, b"", {}
            return 200, _png(raw), {"ETag": '"abc"', "Last-Modified": "x"}
    with tempfile.TemporaryDirectory() as d:
        db = provdb.connect(os.path.join(d, "p.sqlite"))
        http = FakeHttp()
        c = DemCache(db, http, root=os.path.join(d, "dem"))
        assert c.get("dem5a", 1, 2) is None and c.get("dem5a", 1, 2) is None and http.calls == 1
        a = c.get("dem5b", 3, 4)
        b = c.get("dem5b", 3, 4)
        assert http.calls == 2 and np.allclose(np.nan_to_num(a), np.nan_to_num(b)) and c.stats["cached"] == 1
        row = db.execute("SELECT role, bytes, etag FROM tiles WHERE z=15 AND x=3 AND y=4").fetchone()
        assert row[0] == "dem:dem5b" and row[2] == '"abc"', row
        db.close()
    print("dem_fetch self-test: OK")


if __name__ == "__main__":
    main()
