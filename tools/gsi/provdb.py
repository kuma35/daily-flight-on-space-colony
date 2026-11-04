"""Provenance database of the aerial-photo tiles used for the terrain textures (development only).

JP: 地形のテクスチャに貼った航空写真(地理院タイル)の「どのタイルを・いつ・どこから取って・どのテクスチャに貼ったか」を残す SQLite。
**開発用**。リポジトリには入れる(`tools/gsi/provenance.sqlite`)が、ゲームの成果物(`tools/snapshot.sh` の対象は `project.godot` `scenes/`
`scripts/` `data/` だけ)には含まれない。ライセンス上、出典の表記に必要な情報だけ、公開物のクレジットへ書き出す(必要なとき)。
**写真の画素そのものは入れない**(タイルの画像は、リポジトリの外 `~/work/daily-flight-on-space-colony-data/gsi/photo/`)。

テーブル:
  sources     写真のタイルの種類(`nendophoto2024` = 年度別空中写真 2024 年、`seamlessphoto` = 全国最新写真(シームレス))。URL の型・出典の文言
  tiles       使うタイル(z/x/y と役割 `role`)。どの sources のものか、撮影年(年度別のとき)、取得の URL・状態・大きさ・SHA-256・ETag・
              Last-Modified・取得日時・ファイルの置き場所(`local_path`。キャッシュの下の相対パス)。役割: `main` = 採用した写真(1 位置に 1 行)、
              `fill` = `main` に透明な部分があるとき、そこを埋める全国最新写真(`seamlessphoto`)
  probes      年度の有無の確認の記録。どの年の、どのタイルを、いつ確かめ、状態は何だったか(404 = その年の写真が無い、299 = 写真はあるが
              ほとんど透明で不採用)。取得し直さないために、読み返す
  bakes       テクスチャを焼いた(貼った)記録。名前(kurashiki など)・セクタ・升の大きさ・画像の大きさ・日時・ツール・パラメータ(JSON)。
              同じ名前を焼き直すと、前の記録は消えて、新しい 1 行になる
  bake_tiles  その焼きで、どのタイル(と役割)が何画素に使われたか(= どれを貼り付けたか)
  notes       このスキーマの説明(キーと文)
ビュー:
  v_bake_sources   焼きごと・種類ごと(年度)の、使ったタイル数と画素数。クレジットや「撮影年は新しいか」の確認用
"""
import datetime
import os
import sqlite3

DEFAULT_DB = os.path.join(os.path.dirname(os.path.abspath(__file__)), "provenance.sqlite")
DEFAULT_CACHE = os.path.expanduser("~/work/daily-flight-on-space-colony-data/gsi/photo")
CREDIT_GSI = "国土地理院ウェブサイト 地理院タイル(https://maps.gsi.go.jp/development/ichiran.html)"

SCHEMA = """
CREATE TABLE IF NOT EXISTS sources (
  source_id TEXT PRIMARY KEY,
  kind TEXT NOT NULL,
  year INTEGER,
  url_template TEXT NOT NULL,
  ext TEXT NOT NULL,
  credit TEXT NOT NULL,
  note TEXT
);
CREATE TABLE IF NOT EXISTS tiles (
  z INTEGER NOT NULL, x INTEGER NOT NULL, y INTEGER NOT NULL,
  role TEXT NOT NULL DEFAULT 'main',
  source_id TEXT NOT NULL REFERENCES sources(source_id),
  year INTEGER,
  url TEXT NOT NULL,
  status INTEGER NOT NULL,
  bytes INTEGER,
  sha256 TEXT,
  etag TEXT,
  last_modified TEXT,
  fetched_at TEXT NOT NULL,
  local_path TEXT,
  PRIMARY KEY (z, x, y, role)
);
CREATE TABLE IF NOT EXISTS probes (
  z INTEGER NOT NULL, x INTEGER NOT NULL, y INTEGER NOT NULL,
  source_id TEXT NOT NULL,
  status INTEGER NOT NULL,
  probed_at TEXT NOT NULL,
  PRIMARY KEY (z, x, y, source_id)
);
CREATE TABLE IF NOT EXISTS bakes (
  bake_id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL,
  sector INTEGER,
  cell_m REAL NOT NULL,
  zoom INTEGER NOT NULL,
  width INTEGER NOT NULL, height INTEGER NOT NULL,
  textured_fraction REAL,
  created_at TEXT NOT NULL,
  tool TEXT,
  params TEXT
);
CREATE TABLE IF NOT EXISTS bake_tiles (
  bake_id INTEGER NOT NULL REFERENCES bakes(bake_id),
  z INTEGER NOT NULL, x INTEGER NOT NULL, y INTEGER NOT NULL,
  role TEXT NOT NULL DEFAULT 'main',
  texels INTEGER NOT NULL,
  PRIMARY KEY (bake_id, z, x, y, role)
);
CREATE TABLE IF NOT EXISTS notes (key TEXT PRIMARY KEY, text TEXT NOT NULL);
DROP VIEW IF EXISTS v_bake_sources;
CREATE VIEW v_bake_sources AS
  SELECT b.bake_id, b.name, bt.role, t.source_id, t.year, COUNT(*) AS tiles, SUM(bt.texels) AS texels
  FROM bakes b JOIN bake_tiles bt USING (bake_id)
  JOIN tiles t ON t.z = bt.z AND t.x = bt.x AND t.y = bt.y AND t.role = bt.role
  GROUP BY b.bake_id, bt.role, t.source_id, t.year;
"""

NOTES = {
    "purpose": "開発用。地形のテクスチャに貼った航空写真(地理院タイル)の出所の記録。写真の画素は入れない。成果物(snapshot)には含まれない。",
    "choice": "各タイル位置(z/x/y)に、年度別空中写真(nendophotoYYYY)の中で最も新しい年を採用する。無ければ全国最新写真(seamlessphoto。撮影年は不明の合成)。それも無ければ行が無い(貼らない)。",
    "year_null": "tiles.year が NULL = 撮影年が分からない(seamlessphoto)。",
    "status": "tiles.status = 200 のものだけが実在。probes.status: 404 = その年の写真が無い、299 = 写真はあるがほとんど透明で不採用。",
    "fill": "年度別の写真(PNG)は、撮影範囲の外が透明。透明な部分は、tiles.role = 'fill'(seamlessphoto)で埋める。ほとんど(50% 超)透明なタイルは採用しない(次の年へ)。",
    "credit": "出典は『国土地理院ウェブサイト 地理院タイル』+ 一覧ページへのリンク + 加工した旨。seamlessphoto は GRUS 画像を含む地域で『GRUS画像(© Axelspace)』の併記が要る。",
    "files": "タイルの画像は ~/work/daily-flight-on-space-colony-data/gsi/photo/<local_path>(リポジトリの外)。",
}

TILE_SOURCES = {
    "seamlessphoto": ("seamlessphoto", None, "https://cyberjapandata.gsi.go.jp/xyz/seamlessphoto/{z}/{x}/{y}.jpg", "jpg",
                      "全国最新写真(シームレス)。撮影年は不明(複数の写真の合成)"),
}


def year_source_id(year):
    """Return the source id of a yearly aerial photo (JP: 年度別空中写真の種類の ID)."""
    return "nendophoto%d" % year


def now():
    """Current time as an ISO string (JP: 現在の日時)."""
    return datetime.datetime.now().astimezone().isoformat(timespec="seconds")


def _migrate(db):
    """Add the `role` column to old databases (JP: 古いデータベースに role の列を足す)."""
    cols = [r[1] for r in db.execute("PRAGMA table_info(tiles)")]
    if cols and "role" not in cols:
        db.executescript("""
            ALTER TABLE tiles RENAME TO tiles_old;
            ALTER TABLE bake_tiles RENAME TO bake_tiles_old;
        """)
        db.executescript(SCHEMA)
        db.execute("INSERT INTO tiles SELECT z, x, y, 'main', source_id, year, url, status, bytes, sha256, etag, last_modified, fetched_at, local_path FROM tiles_old")
        db.execute("INSERT INTO bake_tiles SELECT bake_id, z, x, y, 'main', texels FROM bake_tiles_old")
        db.executescript("DROP TABLE tiles_old; DROP TABLE bake_tiles_old;")


def connect(path=DEFAULT_DB):
    """Open (and create if missing) the provenance database (JP: データベースを開く。無ければ作る)."""
    db = sqlite3.connect(path, timeout=60)
    cols = [r[1] for r in db.execute("PRAGMA table_info(tiles)")]
    if cols and "role" not in cols:
        _migrate(db)
    db.executescript(SCHEMA)
    for k, t in NOTES.items():
        db.execute("INSERT OR REPLACE INTO notes(key, text) VALUES (?, ?)", (k, t))
    for sid, (kind, year, url, ext, note) in TILE_SOURCES.items():
        db.execute("INSERT OR IGNORE INTO sources VALUES (?,?,?,?,?,?,?)", (sid, kind, year, url, ext, CREDIT_GSI, note))
    db.commit()
    return db


def ensure_year_source(db, year):
    """Register the yearly source if missing (JP: 年度別の種類を登録する)."""
    sid = year_source_id(year)
    db.execute("INSERT OR IGNORE INTO sources VALUES (?,?,?,?,?,?,?)",
               (sid, "nendophoto", year, "https://cyberjapandata.gsi.go.jp/xyz/%s/{z}/{x}/{y}.png" % sid, "png", CREDIT_GSI,
                "年度別空中写真(%d 年)" % year))
    return sid


def source_url(db, source_id, z, x, y):
    """Return (url, ext) of a tile (JP: タイルの URL と拡張子)."""
    row = db.execute("SELECT url_template, ext FROM sources WHERE source_id = ?", (source_id,)).fetchone()
    return row[0].format(z=z, x=x, y=y), row[1]
