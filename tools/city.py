#!/usr/bin/env python3
"""Run the whole land-strip pipeline of one city from its config: one config file and one command, no AI needed.

JP: 都市 1 つぶんの、陸(帯)の作成の全工程を、設定ファイル 1 つとコマンド 1 つで回す(AI なしで動くことが目的。2026-11-14)。
都市の設定は `tools/plateau/cities/<都市>.json`(リポジトリで管理。ZIP の URL・出典・貼り付け方・足切りなどの、決定した値)。
**切り出し範囲(計画)と LOD2 の選定は、ユーザーが地図で決める**(`plan` と `lod2-map`)。それ以外は機械的に回る。

使い方:
    python3 tools/city.py <都市> <段階> [--force] [オプション]
    python3 tools/city.py init <都市> <検索語> [--pick N]   設定の雛形を作る(PLATEAU のデータセットを検索。セクタは、あとから assign で決める)
    python3 tools/city.py list                 作成済みの都市の一覧(進み・ライブラリ・割り当て)
    python3 tools/city.py slots                セクタ 0・2・4 の、いまの割り当て
    python3 tools/city.py assign 0=kurashiki 2=okutama 4=hamamatsu   作成済みの都市を、セクタへ割り当てる(軽い処理。ゲームを終了してから)。1 つだけ: assign <都市> <セクタ>
    python3 tools/city.py unassign <都市>      セクタから外す(ライブラリには残る)
    python3 tools/city.py <都市> status        段階ごとの状態(済・未・古い)と、次にやること
    python3 tools/city.py <都市> doctor        ZIP の目次を調べる(形式・量・LOD2 の有無・読み込めるか)と、見積もり
    python3 tools/city.py <都市> coverage      データの範囲を列挙(cut_coverage.py)
    python3 tools/city.py <都市> plan          計画の地図を作って配る(cut_planner.py + map_server.py。範囲はユーザーが決める。保存は plans/ へ直接)
    python3 tools/city.py <都市> terrain       地形を地域格子へ(dem_mosaic_multi.py。ダウンロード・解析。キャッシュあり)
    python3 tools/city.py <都市> strip         帯を切り出す(strip_segments.py)
    python3 tools/city.py <都市> bldg          建物の取得と箱化(bldg_fetch.py + bldg_to_strip.py)
    python3 tools/city.py <都市> photo         航空写真の取得と焼き込み(photo_fetch.py + photo_bake.py)
    python3 tools/city.py <都市> lod2-map      LOD2 の建物を選ぶ地図を作って配る(lod2_map.py + map_server.py。選定はユーザー)
    python3 tools/city.py <都市> lod2          選んだ LOD2 を変換(lod2_to_strip.py)
    python3 tools/city.py <都市> course        エアレースのリングと射撃のバルーンを、帯の上に置く(course_editor.py + map_server.py。置き場所はユーザーが決める)
    python3 tools/city.py <都市> airport       空港(滑走路・誘導路・エプロン・格納庫・管制塔。固定のレイアウト)を、帯の上に置く(airport_editor.py + map_server.py。置き場所はユーザーが決める)
    python3 tools/city.py <都市> gacha [--name N]   ワールドガチャの地形(複数)を、この陸へ貼る計画の地図を開く(gacha.py plan。新しい陸 <都市>_gacha_<N> を作る。N を省くと g1, g2, …。取り込みは gacha.py import)
    python3 tools/city.py gacha-import <名前> <map.geojson> <height.png>   ワールドガチャの書き出し(2 ファイル)を取り込む(gacha.py import)。gacha のページの「新しい書き出しを取り込む」からもできる
    python3 tools/city.py <都市> install       ゲームのライブラリへ入れる(`user://terrain_library/<都市>/`)
    python3 tools/city.py <都市> check         出来上がりの検査(ファイル・整合・出典)
    python3 tools/city.py <都市> purge [--yes] [--force]   建物の生の GML(bldg_raw_*・gml_cache。数 GB)を消す。--yes が無ければ一覧だけ(消さない)。帯・箱・LOD2・ライブラリ・出典(purged.json)は残す
    python3 tools/city.py <都市> restore       purge で消した生の GML を、同じ ZIP・計画から再取得する(箱化はしない。キャッシュも作らない)
    python3 tools/city.py <都市> all           計画があれば、terrain から check まで順に(対話の段階は含まない)
    python3 tools/city.py catalog build        全国の PLATEAU の索引を作る(ZIP の目次だけ。約 3 分。1 回だけ)。`catalog [検索語]` で一覧
    python3 tools/city.py <都市> lod2-scan     保存済みの計画の帯の LOD2 の建物(形状だけの LOD2 も)を、GML を読んで調べる。plan の地図に出る
    python3 tools/city.py <都市> suggest       計画の帯にデータがかかる都市を、索引から機械的に絞る(足す候補と、地形の被覆)
    python3 tools/city.py <都市> add <検索語|コード> [...] [--year Y]   隣の都市を、設定の datasets へ足す(複数をまとめて指定できる)
    python3 tools/city.py <都市> remove <コード|name|市の名前> [...]   設定の datasets から外す(帯にかからなくなった都市。複数可。取得済みのデータは消さない)
    (割り当ては `tools/city_slots.py`: use / slots / migrate)

置き場: データは `<データ置き場>/cities/<都市>/`(環境変数 FLIGHT_DATA。既定 ~/work/daily-flight-on-space-colony-data/plateau)。
各段階は、入力(設定・計画・上流の段階)のハッシュを記録し、変わっていなければ飛ばす(--force で再実行)。中断しても、続きから再開できる。
出力は git の外(各ツールが確認する)。
"""
import argparse
import datetime
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import time
import uuid

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)                 # `python3 -I tools/city.py` でも、同じフォルダの city_slots.py を読めるように
REPO = os.path.dirname(HERE)
PLATEAU = os.path.join(HERE, "plateau")
GSI = os.path.join(HERE, "gsi")
CITIES = os.path.join(PLATEAU, "cities")
PLANS = os.path.join(PLATEAU, "plans")
sys.path.insert(0, PLATEAU)
import paths  # noqa: E402
import catalog  # noqa: E402
import city_slots  # noqa: E402
import lod2_scan  # noqa: E402
from dem_mosaic_multi import READER_VERSION  # noqa: E402
from catalog import pick_zip  # noqa: E402,F401  (city_check.py が city.pick_zip を使う)

NAME_RE = re.compile(r"^(?=.{1,32}$)[a-z][a-z0-9]*(?:_[a-z0-9]+)*$")      # 識別子(半角の英小文字で始まり、英小文字・数字・_。`__` と末尾の `_` は不可: GML の接頭辞 `<名前>__` の区切りと紛れるため)
RESERVED_NAMES = {"init", "catalog", "list", "slots", "assign", "unassign", "help"}      # 都市の名前に使えない(`city.py <コマンド>` と紛れる)
BUILD_SECTOR = 0          # セクタ未割り当てで作るときの、仮のセクタ(データはセクタに依存しない。割り当ては city.py assign)
STAGES = ["coverage", "plan", "terrain", "strip", "bldg", "photo", "lod2", "install"]
WATER_VERSION = 1                                           # 水部モデル・水面の補正(wtr_to_grid.py・strip_segments.py --water・lake_level.py)の版。算法を変えたら上げる
GSI_READER_VERSION = 1                                      # 標高タイルの読み方・格子化(dem_fetch.py・dem_to_region.py)の版。算法を変えたら上げる
GSI_ZERO = "auto:5"                                         # 標高タイルの陸(建物なし)の高度 0 の既定。帯の標高の下位 5 % 点 ≒ 海抜 0 付近。auto:60 だと、低い丘(標高 69 m 以下など)が、床に切り抜かれて消える
GSI_LAYERS = ("dem5a", "dem5b", "dem5c", "dem10b")          # 標高タイルの層の優先順(tools/gsi/dem_fetch.py の LAYERS)
DEFAULT_PARAMS = {
    "mapping": "cylinder", "zero": "auto:60", "dem_cell": 10.0,
    "bldg": {"max_spread": 15.0, "min_side": 10.0, "min_height": 12.0, "allow_cut": True},
    "photo": {"cell": 2, "zoom": 16}, "lod2": {"max_texture": 1024},
    "water": False, "lake_level": None, "valley": False,
}
# 渓谷の型(params.valley = true。奥多摩と同じ処理。2026-11-22): 地形は平面に貼り(mapping = plane)、水部モデルの湖・川を使い(water)、
# 高度 0 = 帯の中の最も下流の川の水面(zero = auto)、湖の水面だけを円筒に沿わせる(lake_level.py)。建物は、斜面が急なので厳しめ。
# 型の既定値は、設定の params で個別に上書きできる(lake_level = false で、水面の補正だけを外す)。通常の都市は valley を書かない(= 従来どおり)。
VALLEY_PARAMS = {
    "mapping": "plane", "zero": "auto", "water": True,
    "bldg": {"max_spread": 2.0, "min_side": 6.0, "min_height": 6.0, "allow_cut": False},
}
LAKE_LEVEL_DEFAULTS = {"extend_max": 600.0, "min_cells": 5000, "edge_wall": 40.0, "edge_band": 18, "edge_margin": 30, "edge_taper": 60, "edge_seed": 1}


# --- 設定 ---------------------------------------------------------------

class CityError(Exception):
    """A user-facing error (JP: 利用者に見せるエラー。メッセージだけ出して終わる)."""


class CityAborted(CityError):
    """The user aborted on purpose (e.g. the 'abort without saving' button); not a failure (JP: 利用者が意図して中断した。失敗ではない。終了コード 2)."""


def config_path(name):
    """Return the config file path of a city (JP: 都市の設定ファイルのパス)."""
    return os.path.join(CITIES, name + ".json")


def load_config(name):
    """Load and validate the config of a city, filling the default parameters.

    JP: 都市の設定を読み、検査して、既定のパラメータを補う。
    """
    if (name or "") in RESERVED_NAMES:
        raise CityError("この名前は、コマンド名と紛れるので使えない: %s(予約: %s)" % (name, "・".join(sorted(RESERVED_NAMES))))
    if not NAME_RE.match(name or ""):
        raise CityError("都市の名前は、半角の英小文字で始まり、英小文字・数字・_ だけ(32 字まで): %r" % name)
    path = config_path(name)
    if not os.path.exists(path):
        raise CityError("設定が無い: %s\n  新しく作るには: python3 tools/city.py init %s <検索語>" % (path, name))
    with open(path, encoding="utf-8") as f:
        cfg = json.load(f)
    if cfg.get("name") != name:
        raise CityError("設定の name(%r)が、ファイル名(%s)と違う" % (cfg.get("name"), name))
    if cfg.get("sector") is not None and cfg.get("sector") not in (0, 2, 4):       # sector は任意(無ければ未割り当て。あとから city.py assign で決める)
        raise CityError("設定の sector は、陸のセクタ 0 / 2 / 4 のどれか(または、無し = 未割り当て): %r" % cfg.get("sector"))
    if cfg.get("terrain_source", "plateau") not in ("plateau", "gsi"):
        raise CityError("設定の terrain_source は plateau(既定)/ gsi(地理院の標高タイル。PLATEAU の無い場所): %r" % cfg.get("terrain_source"))
    cfg.setdefault("terrain_source", "plateau")
    ds = cfg.get("datasets")
    if cfg["terrain_source"] == "gsi" and ds is None:
        ds = cfg["datasets"] = []                                 # 標高タイルの都市は、PLATEAU の ZIP が無くてよい(PLATEAU の建物を足すと、帯の出典に PLATEAU は入らないので、install が meta.json に足す)
    if not isinstance(ds, list) or (not ds and cfg["terrain_source"] != "gsi"):
        raise CityError("設定の datasets(PLATEAU の ZIP の一覧)が無い")
    for d in ds:
        for k in ("name", "romaji", "display", "code", "fiscal_year", "zip_url"):
            if k not in d:
                raise CityError("datasets の要素に %s が無い: %s" % (k, d.get("name")))
        if not NAME_RE.match(str(d["name"])):
            raise CityError("datasets の name は、英小文字・数字・_ だけ(`__` と末尾の `_` は不可。GML の接頭辞 `<name>__` に使う): %r" % d["name"])
        d.setdefault("dem", "std")
        d.setdefault("bldg", True)
        d.setdefault("lod2", False)
        if d["dem"] not in ("std", "lod3", "any", "none"):
            raise CityError("datasets[%s].dem は std / lod3 / any / none" % d["name"])
    for key in ("name", "code"):
        vals = [d[key] for d in ds]
        if len(set(vals)) != len(vals):
            raise CityError("datasets の %s が重複している: %s(同じ市・同じ名前は、GML の置き場・ZIP の対応がつぶれる)" % (key, sorted({v for v in vals if vals.count(v) > 1})))
    params = json.loads(json.dumps(DEFAULT_PARAMS))
    for k, v in (cfg.get("params") or {}).items():
        if isinstance(v, dict) and isinstance(params.get(k), dict):
            params[k].update(v)
        else:
            params[k] = v
    user = cfg.get("params") or {}
    if params.get("lake_level") is True:                           # true = 既定の値
        params["lake_level"] = user["lake_level"] = {}
    if params.get("lake_level") not in (None, False) and not isinstance(params["lake_level"], dict):
        raise CityError("params.lake_level は、true / false / 値の辞書: %r" % (params["lake_level"],))
    if params.get("lake_level") is False:
        params["lake_level"] = None
    if params.get("valley"):
        for k, v in VALLEY_PARAMS.items():
            if isinstance(v, dict):
                params[k] = dict(v, **(user.get(k) or {}))
            elif k not in user:
                params[k] = v
        if params.get("lake_level") is not None or "lake_level" not in user:                   # false(上で None にした)= 水面の補正だけを外す
            params["lake_level"] = dict(LAKE_LEVEL_DEFAULTS, **(user.get("lake_level") or {}))
        else:
            params["lake_level"] = None
    elif isinstance(params.get("lake_level"), dict):               # valley なしで lake_level だけ指定してもよい(water = true が要る)
        params["lake_level"] = dict(LAKE_LEVEL_DEFAULTS, **params["lake_level"])
    if params.get("lake_level") and not (params.get("water") and params["mapping"] == "plane"):
        raise CityError("params.lake_level は、water = true かつ mapping = plane のときだけ使える(円筒の写像では、水面が元から床に沿う)")
    if (params.get("water") or params.get("valley")) and cfg["terrain_source"] == "gsi":
        raise CityError("params.water / valley は、PLATEAU の地形の都市だけ(標高タイルの都市には、水部モデルが無い)")
    if cfg["terrain_source"] == "gsi":
        g = {"layers": list(GSI_LAYERS), "pad_m": 700.0, "sleep": 0.25}
        g.update(params.get("gsi_dem") or {})
        params["gsi_dem"] = g
        if "zero" not in (cfg.get("params") or {}):
            params["zero"] = GSI_ZERO
    cfg["params"] = params
    cfg.setdefault("plan", name + "_cut_plan.json")
    return cfg


class City:
    """The paths and stage records of one city (JP: 都市の置き場と、段階の記録)."""

    def __init__(self, name):
        self.cfg = load_config(name)
        self.name = name
        self.work = os.path.join(paths.data_root(), "cities", name)
        self.coverage = os.path.join(self.work, "coverage.json")
        self.planner = os.path.join(self.work, "planner.html")
        self.region = os.path.join(self.work, "region")
        self.strip = os.path.join(self.work, "strip")
        self.strip_raw = os.path.join(self.work, "strip_raw")                  # 水面の補正(lake_level)の前の帯(補正をするときだけ)
        self.bldg_raw = os.path.join(self.work, "bldg_raw_" + self.raw_key())     # ZIP の URL・計画ごと(年度の更新・計画の変更で、古い GML を使い回さない)
        self.bldg_strip = os.path.join(self.work, "bldg_strip")
        self.gml_cache = os.path.join(self.work, "gml_cache")                  # 建物の GML の共有キャッシュ(LOD2 を調べる処理と bldg 段階が共有)
        self.scan_cache = os.path.join(self.work, "lod2scan")                  # LOD2 を調べた結果の、ファイルごとのキャッシュ
        self.lod2_scan_json = os.path.join(self.work, "lod2_scan.json")        # 帯の LOD2 を調べた結果(plan の地図が読む)
        self.lod2_map = os.path.join(self.work, "lod2_map.html")
        self.lod2 = os.path.join(self.work, "lod2")
        self.plan = os.path.join(PLANS, self.cfg["plan"])
        self.picks = os.path.join(PLANS, name + "_lod2_picks.json")
        self.course = os.path.join(PLANS, name + "_course.json")                   # エアレースのリング・射撃のバルーン(ユーザーが決める。git に入れる)
        self.course_html = os.path.join(self.work, "course.html")
        self.airport = os.path.join(PLANS, name + "_airport.json")                 # 空港の置き場所(ユーザーが決める。git に入れる)
        self.airport_html = os.path.join(self.work, "airport.html")
        self.adjust = os.path.join(PLANS, name + "_lod2_adjust.json")
        self.library = os.path.join(paths.user_dir(), "terrain_library", name)
        self.purged_path = os.path.join(self.work, "purged.json")              # purge(生の GML の削除)の記録。出典(ZIP の URL)と、取り直しの手がかり

    @property
    def gsi(self):
        """True if the terrain comes from the GSI elevation tiles (JP: 地形が、地理院の標高タイル(PLATEAU の無い場所)か)."""
        return self.cfg.get("terrain_source") == "gsi"

    @property
    def purged(self):
        """True if the raw building GMLs were deleted by `purge` (JP: 生の GML を purge で消してあるか)."""
        return os.path.exists(self.purged_path)

    def clear_purged(self):
        """Forget the purge record once the raw GMLs are back (JP: 生の GML が戻ったので、purge の記録を消す)."""
        try:
            os.remove(self.purged_path)
        except OSError:
            pass

    @property
    def has_bldg(self):
        """True if some dataset provides buildings (JP: 建物を取るデータセットがあるか。無ければ、建物なしの陸)."""
        return any(d["bldg"] for d in self.cfg["datasets"])

    def raw_key(self):
        """Return a short key of the building GML source: the ZIP URLs and the plan (JP: 建物の生の GML の置き場の鍵。ZIP の URL と計画)."""
        urls = sorted(d["zip_url"] for d in self.cfg["datasets"] if d["bldg"])
        return hashlib.sha256((json.dumps(urls) + file_hash(os.path.join(PLANS, self.cfg["plan"]))).encode("utf-8")).hexdigest()[:10]

    def stamp_path(self, stage):
        """Return the record file of a stage (JP: 段階の記録ファイル)."""
        return os.path.join(self.work, ".stages", stage + ".json")

    def stamp(self, stage):
        """Return the record of a stage, or None (JP: 段階の記録。無ければ None)."""
        try:
            with open(self.stamp_path(stage), encoding="utf-8") as f:
                return json.load(f)
        except (OSError, ValueError):
            return None

    def write_stamp(self, stage, digest, seconds):
        """Record that a stage finished with the given input hash (JP: 段階の完了を、入力のハッシュつきで記録する)."""
        os.makedirs(os.path.dirname(self.stamp_path(stage)), exist_ok=True)
        with open(self.stamp_path(stage), "w", encoding="utf-8") as f:
            # run = 実行ごとの識別子。下流の入力に入れる(入力が同じでも、上流を実行し直して出力が変われば、下流が古くなる)
            json.dump({"hash": digest, "run": uuid.uuid4().hex[:12], "seconds": round(seconds, 1), "finished": time.strftime("%Y-%m-%dT%H:%M:%S%z")}, f, ensure_ascii=False)

    def inputs(self, stage):
        """Return the inputs (a JSON-able dict) that decide whether a stage is up to date (JP: 段階の入力。変わったら「古い」)."""
        c = self.cfg
        p = c["params"]
        ds_dem = [{k: d[k] for k in ("name", "zip_url", "dem")} for d in c["datasets"]]
        ds_bldg = [{k: d[k] for k in ("name", "zip_url", "bldg")} for d in c["datasets"]]
        ds_lod2 = [d["zip_url"] for d in c["datasets"] if d["bldg"]]
        plan = file_hash(self.plan)
        up = lambda s: (self.stamp(s) or {}).get("run", "")    # noqa: E731
        table = {
            "coverage": {"datasets": [d["zip_url"] for d in c["datasets"]]},
            "plan": {"coverage": up("coverage")},
            "terrain": ({"plan": plan, "source": "gsi", "cell": p["dem_cell"], "gsi_dem": {k: v for k, v in p["gsi_dem"].items() if k != "sleep"}, "reader": GSI_READER_VERSION} if self.gsi
                        else dict({"plan": plan, "datasets": ds_dem, "cell": p["dem_cell"], "reader": READER_VERSION}, **({"water": WATER_VERSION} if p.get("water") else {}))),
            "strip": dict({"terrain": up("terrain"), "plan": plan, "mapping": p["mapping"], "zero": p["zero"], "sector": c.get("sector")},
                          **({"water": WATER_VERSION, "lake_level": p["lake_level"]} if p.get("water") else {})),
            "bldg": {"strip": up("strip"), "plan": plan, "datasets": ds_bldg, "bldg": p["bldg"], "picks": file_hash(self.picks)},
            "photo": {"strip": up("strip"), "photo": p["photo"]},
            "lod2": {"bldg": up("bldg"), "picks": file_hash(self.picks), "adjust": file_hash(self.adjust), "lod2": p["lod2"], "zips": ds_lod2},
            "install": {"strip": up("strip"), "bldg": up("bldg"), "photo": up("photo"), "lod2": up("lod2"), "sector": c.get("sector")},
        }
        return table[stage]

    def digest(self, stage):
        """Return the input hash of a stage (JP: 段階の入力のハッシュ)."""
        return hashlib.sha256(json.dumps(self.inputs(stage), sort_keys=True, ensure_ascii=False).encode("utf-8")).hexdigest()[:16]

    def outputs(self, stage):
        """Return the files that a finished stage must have (JP: 済の段階が持っているはずの出力。無ければ「未」)."""
        table = {
            "coverage": [self.coverage], "terrain": [os.path.join(self.region, "meta.json")], "strip": [os.path.join(self.strip, "meta.json")],
            "bldg": ([] if self.purged else [self.bldg_raw]) + [os.path.join(self.bldg_strip, "buildings.f32")] if self.has_bldg else [], "photo": [os.path.join(self.strip, "photo.webp")],
            "lod2": [os.path.join(self.lod2, "lod2.json")], "install": [os.path.join(self.library, "meta.json")],
        }
        return table.get(stage, [])

    def state(self, stage):
        """Return 'done' / 'stale' / 'todo' (JP: 済 / 古い(入力が変わった)/ 未。記録があっても、出力のファイルが無ければ「未」)."""
        st = self.stamp(stage)
        if st is None or any(not os.path.exists(p) for p in self.outputs(stage)):
            return "todo"
        return "done" if st["hash"] == self.digest(stage) else "stale"


def file_hash(path):
    """Return a short hash of a file, or '' when absent (JP: ファイルの短いハッシュ。無ければ空)."""
    try:
        with open(path, "rb") as f:
            return hashlib.sha256(f.read()).hexdigest()[:16]
    except OSError:
        return ""


# --- 実行の道具 ---------------------------------------------------------------

def run(cmd, cwd=None):
    """Run a tool with the same Python, showing the command; stop on failure (JP: ツールを実行する。失敗したら止める)."""
    full = [sys.executable, "-I"] + [str(c) for c in cmd]
    shown = " ".join(shlex_quote(c) for c in [os.path.relpath(full[2], REPO) if os.path.isabs(full[2]) else full[2]] + full[3:])
    print("\n$ python3 -I " + shown, flush=True)
    t0 = time.time()
    r = subprocess.run(full, cwd=cwd or REPO)
    if r.returncode != 0:
        raise CityError("失敗(終了コード %d): %s" % (r.returncode, os.path.basename(str(cmd[0]))))
    print("(%.0f 秒)" % (time.time() - t0), flush=True)


def shlex_quote(s):
    """Quote a shell word only when needed (JP: 必要なときだけ引用符をつける)."""
    import shlex
    return shlex.quote(str(s))


def need(path, what, how):
    """Require an upstream file; raise a helpful error (JP: 上流のファイルが無ければ、次にやることを示して止める)."""
    if not os.path.exists(path):
        raise CityError("%s が無い: %s\n  先に: %s" % (what, path, how))


def need_raw(c):
    """Require the raw building GMLs; say `restore` if they were purged (JP: 生の GML を要求する。purge で消してあれば、restore を案内する)."""
    if c.purged:                                    # restore が途中で止まると、一部だけ残る。purged.json がある間は、常に restore を促す
        raise CityError("建物の GML が無い(purge で消してある。再取得が途中なら、続きも)\n  先に: python3 tools/city.py %s restore" % c.name)
    need(c.bldg_raw, "建物の GML(計画・ZIP の変更で置き場の鍵が変わる)", "python3 tools/city.py %s bldg" % c.name)


def tool(rel):
    """Return the path of a tool under tools/ (JP: tools/ の下のツールの絶対パス)."""
    return os.path.join(HERE, rel)


def clear_output(c, path):
    """Remove an output folder of this city before a re-run (only inside the work folder) (JP: 再実行の前に、この都市の出力を消す。作業フォルダの中だけ)."""
    real = os.path.realpath(path)
    if not real.startswith(os.path.realpath(c.work) + os.sep):
        raise CityError("作業フォルダの外は消さない: %s" % path)
    if os.path.isdir(real):
        shutil.rmtree(real)


def stage_wrapper(c, stage, fn, force):
    """Run a stage unless it is up to date, and record it (JP: 入力が変わっていなければ飛ばす。実行したら記録する)."""
    if not force and c.state(stage) == "done":
        print("[%s] 最新(入力が変わっていない)。飛ばす(--force で再実行)" % stage)
        return
    print("[%s] 実行" % stage, flush=True)
    t0 = time.time()
    try:                                       # 実行の前に記録を消す(出力を消したあとで失敗しても、古い記録が「済」のまま残らない)
        os.remove(c.stamp_path(stage))
    except OSError:
        pass
    fn()
    c.write_stamp(stage, c.digest(stage), time.time() - t0)
    print("[%s] 完了(%.0f 秒)" % (stage, time.time() - t0), flush=True)


# --- 段階 ---------------------------------------------------------------

def zip_args(c, key="dem"):
    """Return the `<名前>=<URL>` arguments of the datasets that provide `key` (JP: その種類のデータがある ZIP の `<名前>=<URL>`)."""
    out = []
    for d in c.cfg["datasets"]:
        if (key == "dem" and d["dem"] != "none") or (key == "bldg" and d["bldg"]) or key == "all":
            out.append("%s=%s" % (d["name"], d["zip_url"]))
    return out


def do_coverage(c, args):
    """List the data coverage of the ZIPs (JP: ZIP の目次から、データの範囲を列挙する)."""
    def go():
        os.makedirs(c.work, exist_ok=True)
        if not c.cfg["datasets"]:                                   # 標高タイルの都市: PLATEAU の範囲は無い(計画の地図は、写真の上に帯を置くだけ)
            save_config(c.coverage, {})
            print("PLATEAU のデータセットが無いので、空の範囲を書いた: %s" % c.coverage)
            return
        run([tool("plateau/cut_coverage.py"), c.coverage] + zip_args(c, "all"))
    stage_wrapper(c, "coverage", go, args.force)


def run_lod2_scan(c, plan, progress=None):
    """Scan the building GMLs of the plan's strip for LOD2 buildings and save the result (JP: 帯の建物の GML から LOD2 を調べ、結果を保存する)."""
    ds = [d for d in c.cfg["datasets"] if d["bldg"]]
    r = lod2_scan.scan(plan, ds, c.gml_cache, c.scan_cache, progress=progress)
    os.makedirs(c.work, exist_ok=True)
    tmp = c.lod2_scan_json + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(r, f, ensure_ascii=False)
    os.replace(tmp, c.lod2_scan_json)
    return r


def do_lod2_scan(c, args):
    """Find the LOD2 buildings along the saved plan (shapes too) (JP: 保存済みの計画の帯の LOD2 の建物を調べる。形状だけの LOD2 も)."""
    plan = load_plan(c)
    print("帯にかかる建物の GML を取得して、LOD2 を調べる(初回は数分。取得した GML は、あとの bldg 段階でも使う)")
    r = run_lod2_scan(c, plan, lambda d, t, m: print("  " + m, flush=True))
    print("\n" + lod2_scan.summary(r))
    for n, s in r["datasets"].items():
        print("  %-10s GML %d ファイル・建物 %d 棟・LOD2 %d 棟" % (n, s["files"], s["n_bldg"], s["n_lod2"]))
    print("結果: %s\n  地図で見る: python3 tools/city.py %s plan(LOD2 の建物の位置が、紫の点で出る)" % (c.lod2_scan_json, c.name))


def serve_map(c, html, args, with_scan=False):
    """Serve a map and save into plans/ until Ctrl-C (JP: 地図を配り、保存を plans/ へ直接書く。with_scan = LOD2 を調べるボタンを出す)."""
    import map_server
    name = c.name
    scan = (lambda plan, progress: run_lod2_scan(c, plan, progress)) if with_scan else None
    # ポートは、都市ごとに決まった番号(ブラウザの下書き localStorage は、origin = ポートごとに残るので、毎回変わると復元されない)。使用中なら、空いている所
    port = getattr(args, "port", 0) or 20000 + int(hashlib.sha256(name.encode("utf-8")).hexdigest()[:6], 16) % 20000
    try:
        result = map_server.serve(html, name, port=port, open_browser=not getattr(args, "no_browser", False), scan=scan)
    except OSError:
        result = map_server.serve(html, name, port=0, open_browser=not getattr(args, "no_browser", False), scan=scan)
    if result["reason"] == "abort":                                 # 「保存せずに中断」: 次の段階へ進めない(`plan && terrain` のような連続実行が止まる)
        raise CityAborted("中断した(決めずに止めた)")
    return result


def do_plan(c, args):
    """Make the planning map (the user decides the strip) (JP: 計画の地図を作る。切り出し範囲はユーザーが決める)."""
    need(c.coverage, "データの範囲", "python3 tools/city.py %s coverage" % c.name)
    cmd = [tool("plateau/cut_planner.py"), c.planner, "--land", c.name, "--coverage", c.coverage]
    if c.cfg.get("sector") is not None:
        cmd += ["--sector", str(c.cfg["sector"])]
    if os.path.exists(c.plan):
        cmd += ["--plan", c.plan]
    if os.path.exists(c.lod2_scan_json):
        cmd += ["--lod2-scan", c.lod2_scan_json]
    if c.cfg.get("landmarks"):
        lm = os.path.join(c.work, "landmarks.json")
        with open(lm, "w", encoding="utf-8") as f:
            json.dump(c.cfg["landmarks"], f, ensure_ascii=False)
        cmd += ["--landmarks", lm]
    run(cmd)
    if getattr(args, "no_serve", False):
        print("\n地図: %s(ファイルとして開くと、保存はダウンロードになる。保存したファイルは %s へ置く)" % (c.planner, c.plan))
        return
    print("\nブラウザで、帯の位置・方位・長さを決める。「保存して終了」で、%s へ保存して止まる(続き: python3 tools/city.py %s terrain)。" % (c.plan, c.name))
    print("決めずに止めるときは「保存せずに中断」(終了コード 2。保存したものは無い)。")
    serve_map(c, c.planner, args, with_scan=True)
    if os.path.exists(c.plan):
        print("計画: %s\n  次: python3 tools/city.py %s doctor(取得量の見積もり)→ terrain" % (c.plan, c.name))


def do_terrain(c, args):
    """Mosaic the terrain files that the plan's strip touches into a regional grid (JP: 計画の帯にかかる地形を、地域格子へまとめる)."""
    need(c.plan, "切り出し計画", "python3 tools/city.py %s plan(地図で決めて保存し、%s へ置く)" % (c.name, c.plan))

    def go():
        clear_output(c, c.region)
        os.makedirs(c.work, exist_ok=True)
        if c.gsi:
            g = c.cfg["params"]["gsi_dem"]
            run([tool("gsi/dem_to_region.py"), c.plan, c.region, "--cell", str(c.cfg["params"]["dem_cell"]), "--layers", ",".join(g["layers"]),
                 "--pad-m", str(g["pad_m"]), "--sleep", str(g["sleep"]), "--force"])
            return
        cmd = [tool("plateau/dem_mosaic_multi.py"), c.plan, c.region] + zip_args(c, "dem") + ["--cell", str(c.cfg["params"]["dem_cell"]), "--force"]
        for d in c.cfg["datasets"]:
            if d["dem"] != "none":
                cmd += ["--kind", "%s=%s" % (d["name"], d["dem"])]
        run(cmd)
        if c.cfg["params"].get("water"):                          # 渓谷の型: 水部モデル(湖・川)を、同じ格子へ足す(dem_mosaic の再実行は水部を消すので、必ずこの順)
            with open(os.path.join(c.region, "meta.json"), encoding="utf-8") as f:
                known = {v.get("url") for v in (json.load(f).get("sources") or {}).values()}
            urls = [d["zip_url"] for d in c.cfg["datasets"] if d["dem"] != "none" and d["zip_url"] in known]
            lost = [d["name"] for d in c.cfg["datasets"] if d["dem"] != "none" and d["zip_url"] not in known]
            if lost:
                print("注意: 地形の格子に出所が無いデータセットの水部は、取らない: %s" % lost)
            if not urls:
                raise CityError("水部モデルを取るデータセットが無い(地形を取る ZIP が無い)")
            run([tool("plateau/wtr_to_grid.py")] + urls + [c.region, "--force"])
    stage_wrapper(c, "terrain", go, args.force)


def do_strip(c, args):
    """Cut the strip out of the regional grid (JP: 地域格子から、帯を切り出す)."""
    need(os.path.join(c.region, "meta.json"), "地域格子", "python3 tools/city.py %s terrain" % c.name)
    p = c.cfg["params"]

    def go():
        ll = p.get("lake_level")
        clear_output(c, c.strip)
        clear_output(c, c.strip_raw)
        cmd = [tool("plateau/strip_segments.py"), c.region, c.strip_raw if ll else c.strip, "--plan", c.plan, "--mapping", p["mapping"], "--zero", str(p["zero"]),
               "--sector", str(c.cfg["sector"] if c.cfg.get("sector") is not None else BUILD_SECTOR), "--force"]
        if p.get("water"):
            cmd.append("--water")
        run(cmd)
        if ll:                                                    # 地形は平面のまま、湖の水面だけを円筒に沿わせる(奥多摩と同じ)
            run([tool("plateau/lake_level.py"), c.strip_raw, c.strip, "--extend-max", str(ll["extend_max"]), "--min-cells", str(ll["min_cells"]),
                 "--edge-wall", str(ll["edge_wall"]), "--edge-band", str(ll["edge_band"]), "--edge-margin", str(ll["edge_margin"]),
                 "--edge-taper", str(ll["edge_taper"]), "--edge-seed", str(ll["edge_seed"]), "--allow-none", "--force"])
    stage_wrapper(c, "strip", go, args.force)
    warn_cut(c)


CUT_WARN = 0.3          # 地形のうち、高度 0 以下で切り抜かれる割合がこれを超えたら警告する


def warn_cut(c):
    """Warn when much of the terrain is cut off below the zero elevation (JP: 地形の多くが、高度 0 以下で床に切り抜かれていたら警告する)."""
    z = str(c.cfg["params"].get("zero"))
    try:
        if z.startswith("auto") and (not c.cfg["params"].get("water") or ":" in z) and (float(z.split(":")[1]) if ":" in z else 60.0) >= 30.0:
            return None                                          # auto:P(P が大きい)は、P % 近くを切り抜くのが仕様(PLATEAU の平野の都市)。警告しない
    except ValueError:
        pass
    try:
        with open(os.path.join(c.strip, "meta.json"), encoding="utf-8") as f:
            m = json.load(f)
        frac = (m.get("stats") or {}).get("cut_fraction_of_covered")
        zero_m = float(m.get("zero_elevation_m") or 0.0)
    except (OSError, ValueError, TypeError, AttributeError):
        return None
    if not isinstance(frac, (int, float)) or frac <= CUT_WARN:
        return None
    msg = ("地形の %.0f %% が、高度 0(標高 %.1f m)以下で床に切り抜かれている(低い丘・平地が出ない)。"
           "設定の params.zero を下げる(例: \"zero\": \"%s\" か、標高 m の数。変えると strip 以降が「古い」になる)"
           % (100 * frac, zero_m, "標高 m の数(川の水面基準の auto は、下げられない)" if c.cfg["params"].get("water") and z == "auto" else "auto:5"))
    print("  注意: " + msg)
    return msg


def do_bldg(c, args):
    """Fetch the building GMLs and turn them into boxes on the strip (JP: 建物の GML を取り、帯の上の箱にする)."""
    need(os.path.join(c.strip, "meta.json"), "帯", "python3 tools/city.py %s strip" % c.name)
    b = c.cfg["params"]["bldg"]

    def go():
        if not c.has_bldg:                                          # 建物なしの陸(標高タイルの都市など)
            clear_output(c, c.bldg_strip)
            clear_output(c, c.bldg_raw)
            print("建物を取るデータセットが無い。建物なしの陸にする")
            return
        os.makedirs(c.bldg_raw, exist_ok=True)
        for d in c.cfg["datasets"]:
            if d["bldg"]:
                run([tool("plateau/bldg_fetch.py"), "--plan", c.plan, d["zip_url"], c.bldg_raw, "--prefix", d["name"], "--cache", c.gml_cache])
        c.clear_purged()                                            # 生の GML が戻った
        clear_output(c, c.bldg_strip)
        cmd = [tool("plateau/bldg_to_strip.py"), c.region, c.strip, c.bldg_raw, c.bldg_strip, "--max-spread", str(b["max_spread"]),
               "--min-side", str(b["min_side"]), "--min-height", str(b["min_height"]), "--force"]
        if b.get("allow_cut"):
            cmd.append("--allow-cut")
        if os.path.exists(c.picks):
            cmd += ["--force-include", c.picks]
        run(cmd)
        for n in os.listdir(c.work):               # 古い鍵の生の GML(年度の更新・計画の変更の前のもの)を消す
            if n.startswith("bldg_raw") and os.path.join(c.work, n) != c.bldg_raw:
                clear_output(c, os.path.join(c.work, n))
    stage_wrapper(c, "bldg", go, args.force)


def do_photo(c, args):
    """Fetch the GSI aerial tiles and bake them into the strip (JP: 航空写真のタイルを取り、帯へ焼き込む)."""
    need(os.path.join(c.strip, "meta.json"), "帯", "python3 tools/city.py %s strip" % c.name)
    ph = c.cfg["params"]["photo"]

    def go():
        run([tool("gsi/photo_fetch.py"), c.strip, c.region, "--zoom", str(ph["zoom"])])
        run([tool("gsi/photo_bake.py"), c.strip, c.region, "--name", c.name, "--cell", str(ph["cell"]), "--zoom", str(ph["zoom"])])
    stage_wrapper(c, "photo", go, args.force)


def do_lod2_map(c, args):
    """Make the map to pick the LOD2 buildings (the user picks) (JP: LOD2 の建物を選ぶ地図を作る。選定はユーザー)."""
    need(os.path.join(c.bldg_strip, "meta.json"), "建物の表", "python3 tools/city.py %s bldg" % c.name)
    need_raw(c)
    run([tool("plateau/lod2_map.py"), c.bldg_raw, c.bldg_strip, c.lod2_map, "--land", c.name])
    if getattr(args, "no_serve", False):
        print("\n地図: %s(ファイルとして開くと、保存はダウンロードになる。保存したファイルは %s へ置く)" % (c.lod2_map, c.picks))
        return
    print("\nブラウザで、LOD2 の建物を選ぶ。「保存して終了」で、%s へ保存して止まる(続き: python3 tools/city.py %s bldg(足切りの例外を反映)→ lod2)。" % (c.picks, c.name))
    print("決めずに止めるときは「保存せずに中断」(終了コード 2)。")
    serve_map(c, c.lod2_map, args)


def publish_course(c):
    """Copy the saved course into the library and the slot (JP: 保存したコースを、ライブラリ(と枠)へ入れる。軽い処理)."""
    if not os.path.exists(c.course):
        return
    dst = os.path.join(c.library, "course.json")
    if os.path.exists(dst) and open(dst, "rb").read() == open(c.course, "rb").read():
        return                                 # 変わっていない
    if not os.path.isfile(os.path.join(c.library, "meta.json")):
        print("  ライブラリが無いので、コースはまだゲームへ入らない(install の時に入る)")
        return
    if os.path.exists(dst):                    # ゲーム内のコース作成モードが書いたものを、黙って消さない(違えば、退避してから上書きする)
        bak = dst + ".bak-" + time.strftime("%Y%m%d%H%M%S")
        shutil.copy2(dst, bak)
        print("  ライブラリの元の course.json を退避: %s" % bak)
    shutil.copy2(c.course, os.path.join(c.library, "course.json"))
    print("  ライブラリへ入れた: %s" % os.path.join(c.library, "course.json"))
    try:
        refresh_slot(c)
    except CityError as e:
        print("  注意: %s" % e)


def pull_course(c, force=False):
    """Copy the library's course.json (written by the in-game course-making mode) to plans/<city>_course.json (JP: ゲーム内のコース作成モードが書いたライブラリの course.json を、plans/<都市>_course.json(git)へ書き戻す).

    plans 側のほうが新しいときは、上書きしない(force で上書き)。書き戻したら True。
    """
    src = os.path.join(c.library, "course.json")
    if not os.path.isfile(src):
        print("  ライブラリに course.json が無い(ゲーム内で「コースを作る」か、編集ページで置く)")
        return False
    if os.path.exists(c.course):
        if open(src, "rb").read() == open(c.course, "rb").read():
            print("  plans/%s_course.json は、ライブラリと同じ" % c.name)
            return False
        if os.path.getmtime(c.course) > os.path.getmtime(src) and not force:
            print("  注意: %s のほうが新しいので、上書きしない(ライブラリへ入れるなら、course で編集ページを開いて保存。ライブラリで上書きするなら --force)" % c.course)
            return False
    os.makedirs(os.path.dirname(c.course), exist_ok=True)
    shutil.copy2(src, c.course)
    print("  書き戻した: %s → %s" % (src, c.course))
    return True


def do_course(c, args):
    """Edit the air-race rings and the gunnery balloons on the strip (JP: エアレースのリングと射撃のバルーンを、帯の上に置く。置き場所はユーザーが決める)."""
    if getattr(args, "pull", False):
        pull_course(c, args.force)
        return
    need(os.path.join(c.library, "meta.json"), "ライブラリ(帯の写真・高さ)", "python3 tools/city.py %s install" % c.name)
    os.makedirs(c.work, exist_ok=True)
    pull_course(c)                             # ゲーム内で置いたコース(ライブラリのほうが新しい)を、編集ページの元にする(さもないと、保存・中断のあと、古い plans がライブラリを上書きする)
    cmd = [tool("plateau/course_editor.py"), c.library, c.course_html, "--city", c.name]
    if os.path.exists(c.course):
        cmd += ["--course", c.course]
    run(cmd)
    if getattr(args, "no_serve", False):
        print("\n編集ページ: %s(ファイルとして開くと、保存はダウンロードになる。保存したファイルは %s へ置く)" % (c.course_html, c.course))
        return
    print("\nブラウザで、リングとバルーンを置く。「保存して終了」で、%s へ保存して止まり、ライブラリへ入れる(ゲームの次の起動から効く)。" % c.course)
    print("決めずに止めるときは「保存せずに中断」(終了コード 2)。")
    try:
        serve_map(c, c.course_html, args)
    finally:                                   # 「保存」のあとに「保存せずに中断」を押しても、保存済みのコースは、ライブラリへ入れる
        publish_course(c)


def publish_airport(c):
    """Copy the saved airport into the library and the slot (JP: 保存した空港を、ライブラリ(と枠)へ入れる。「置かない」(none)なら、ライブラリの airport.json を消す)."""
    if not os.path.exists(c.airport):
        return
    if not os.path.isfile(os.path.join(c.library, "meta.json")):
        print("  ライブラリが無いので、空港はまだゲームへ入らない(install の時に入る)")
        return
    dst = os.path.join(c.library, "airport.json")
    try:
        with open(c.airport, encoding="utf-8") as f:
            want = json.load(f)
    except (OSError, ValueError) as e:
        print("  注意: %s が読めないので、ライブラリへ入れない(%s)" % (c.airport, e))
        return
    if isinstance(want, dict) and want.get("none") is True:
        if os.path.exists(dst):
            os.remove(dst)
            print("  ライブラリの airport.json を消した(空港を置かない)")
    else:
        shutil.copy2(c.airport, dst)
        print("  ライブラリへ入れた: %s" % dst)
    # ライブラリが前回と同じでも、枠は置き直す(前回、ゲームの起動中で置き直せなかったときに、リンクが入らないまま残らないように)
    try:
        refresh_slot(c)
    except CityError as e:
        print("  注意: %s" % e)


def do_airport(c, args):
    """Place the fixed airport layout on the strip (JP: 空港(固定のレイアウト)を、帯の上に置く。置き場所はユーザーが決める。SPECS/airport.md)."""
    need(os.path.join(c.library, "meta.json"), "ライブラリ(帯の写真・高さ)", "python3 tools/city.py %s install" % c.name)
    os.makedirs(c.work, exist_ok=True)
    cmd = [tool("plateau/airport_editor.py"), c.library, c.airport_html, "--city", c.name]
    if os.path.exists(c.airport):
        cmd += ["--airport", c.airport]
    run(cmd)
    if getattr(args, "no_serve", False):
        print("\n編集ページ: %s(ファイルとして開くと、保存はダウンロードになる。保存したファイルは %s へ置く)" % (c.airport_html, c.airport))
        return
    print("\nブラウザで、空港を置く。「保存して終了」で、%s へ保存して止まり、ライブラリへ入れる(ゲームの次の起動から効く)。" % c.airport)
    print("決めずに止めるときは「保存せずに中断」(終了コード 2)。置けない場所は保存できない。")
    try:
        serve_map(c, c.airport_html, args)
    finally:
        publish_airport(c)


def do_gacha(c, args):
    """Open the World Gacha planning page for this land (JP: この陸へ、ワールドガチャの地形(複数)を貼る計画のページを開く。派生の陸は <都市>_gacha_<名前>。SPECS/worldgacha.md)."""
    need(os.path.join(c.library, "meta.json"), "ライブラリ(帯の写真・高さ)", "python3 tools/city.py %s install" % c.name)
    if "_gacha_" in c.name:
        raise CityError("派生の陸(%s)には貼れない。元の陸に貼る(派生の重ねがけをしない)" % c.name)
    cmd = [tool("gacha/gacha.py"), "plan", "--base", c.name]
    if getattr(args, "gacha_name", None):
        cmd += ["--name", args.gacha_name]
    if getattr(args, "port", 0):
        cmd += ["--port", str(args.port)]
    if getattr(args, "no_browser", False):
        cmd += ["--no-browser"]
    src = os.path.join(paths.user_dir(), "gacha_sources")
    have = sorted(n for n in (os.listdir(src) if os.path.isdir(src) else []) if os.path.exists(os.path.join(src, n, "source.json")))
    print("取り込み済みの書き出し: %s" % ("・".join(have) or "なし"))
    print("新しい書き出しは、ページの「新しい書き出しを取り込む」か、python3 tools/city.py gacha-import <名前> <map.geojson> <height.png> で取り込む(手順: SPECS/worldgacha.md の先頭)")
    print("ブラウザで、ガチャ地形を足して置く。「保存して貼る」で、新しい陸を作る(ライブラリ。元の陸は変えない)。終わるには、ページの「終了」か Ctrl-C。")
    print("使うには(ゲームを終了してから): python3 tools/city.py assign <新しい陸> <セクタ>")
    run(cmd)


def do_lod2(c, args):
    """Convert the picked LOD2 buildings (JP: 選んだ LOD2 の建物を変換する)."""
    if not os.path.exists(c.picks) or not c.has_bldg:
        print("[lod2] 選定(%s)が無い(または建物なしの陸)ので、LOD2 は作らない(LOD2 を使うなら: python3 tools/city.py %s lod2-map)" % (c.picks, c.name))
        clear_output(c, c.lod2)                    # 以前の選定の LOD2 が残っていると、建物の表の行がずれたとき、install が古い LOD2 を入れる
        try:
            os.remove(c.stamp_path("lod2"))
        except OSError:
            pass
        return
    need(os.path.join(c.bldg_strip, "meta.json"), "建物の表", "python3 tools/city.py %s bldg" % c.name)
    if args.force or c.state("lod2") != "done":                 # 最新で飛ばすだけなら、生の GML は要らない(purge 後も all が通る)
        need_raw(c)
    zips = ["%s=%s" % (d["name"], d["zip_url"]) for d in c.cfg["datasets"] if d["bldg"]]      # 建物の市ごとの ZIP(画像は、その建物の市の ZIP から読む)

    def go():
        clear_output(c, c.lod2)
        cmd = [tool("plateau/lod2_to_strip.py"), c.region, c.strip, c.bldg_raw, c.bldg_strip, c.lod2, "--picks", c.picks,
               "--max-texture", str(c.cfg["params"]["lod2"]["max_texture"]), "--skip-missing", "--force"]
        for z in zips:
            cmd += ["--zip", z]
        if os.path.exists(c.adjust):
            cmd += ["--adjust", c.adjust]
        run(cmd)
    stage_wrapper(c, "lod2", go, args.force)


def refresh_slot(c):
    """If the city is in the slots, put it again from the new library (JP: 枠にこの都市があれば、新しいライブラリから置き直す。meta.json の食い違いを防ぐ)."""
    import city_slots
    slot = os.path.join(paths.user_dir(), "terrain", c.name)
    marker = os.path.join(slot, city_slots.MARKER)
    if os.path.exists(marker):
        with open(marker, encoding="utf-8") as f:
            sector = json.load(f).get("sector")
        try:
            city_slots.cmd_use(c.name, sector)
        except city_slots.SlotError as e:
            raise CityError("ライブラリは更新したが、枠を置き直せなかった: %s" % e)
    elif os.path.isdir(slot):
        print("  注意: 枠に、旧い実フォルダ %s がある(ライブラリとは別。city_slots.py migrate --yes)" % slot)


def do_install(c, args):
    """Copy the result into the game library user://terrain_library/<city>/ (JP: 出来上がりを、ゲームのライブラリへ入れる)."""
    need(os.path.join(c.strip, "meta.json"), "帯", "python3 tools/city.py %s strip" % c.name)
    if c.has_bldg:
        need(os.path.join(c.bldg_strip, "buildings.f32"), "建物の表", "python3 tools/city.py %s bldg" % c.name)

    def go():
        old_course = None
        if os.path.isdir(c.library):
            backup = c.library.rstrip("/") + ".bak-" + time.strftime("%Y%m%d%H%M%S")
            shutil.move(c.library, backup)
            print("  元のライブラリを退避: %s" % backup)
            if os.path.isfile(os.path.join(backup, "course.json")):
                old_course = os.path.join(backup, "course.json")
        os.makedirs(c.library)
        for f in ("meta.json", "meta_dev.json", "height.f32", "flags.u8", "photo.webp"):
            src = os.path.join(c.strip, f)
            if os.path.exists(src):
                shutil.copy2(src, os.path.join(c.library, f))
        if c.gsi and c.has_bldg:                                   # 標高タイルの都市に PLATEAU の建物だけを足したとき: 帯の出典には PLATEAU が無いので、設定の datasets から足す(check の出典の検査のため)
            mp = os.path.join(c.library, "meta.json")
            with open(mp, encoding="utf-8") as f:
                m = json.load(f)
            plateau = m.setdefault("sources", {}).setdefault("plateau", [])
            have = {e.get("city") for e in plateau}
            for d in c.cfg["datasets"]:
                if d["bldg"] and d["display"] not in have:
                    plateau.append({"city": d["display"], "code": d["code"], "fiscal_year": d["fiscal_year"],
                                    "dataset_url": "https://www.geospatial.jp/ckan/dataset/plateau-%s-%s-%s" % (d["code"], d["romaji"], d["fiscal_year"]),
                                    "retrieved": datetime.datetime.now().astimezone().isoformat(timespec="seconds")})
            with open(mp, "w", encoding="utf-8") as f:
                json.dump(m, f, ensure_ascii=False, indent=1)
                f.write("\n")
        if c.cfg.get("sector") is None:                            # セクタ未割り当て: 印を付ける(割り当ては city.py assign / city_slots.py use --sector N)
            mp = os.path.join(c.library, "meta.json")
            with open(mp, encoding="utf-8") as f:
                m = json.load(f)
            m["sector"], m["sector_unassigned"] = BUILD_SECTOR, True
            with open(mp, "w", encoding="utf-8") as f:
                json.dump(m, f, ensure_ascii=False, indent=1)
                f.write("\n")
        for f in ("buildings.f32", "buildings.json"):
            if c.has_bldg:
                shutil.copy2(os.path.join(c.bldg_strip, f), os.path.join(c.library, f))
        if c.has_bldg and os.path.isdir(c.lod2):
            shutil.copytree(c.lod2, os.path.join(c.library, "lod2"))
        if old_course is not None and (not os.path.exists(c.course) or os.path.getmtime(old_course) > os.path.getmtime(c.course)):
            shutil.copy2(old_course, os.path.join(c.library, "course.json"))          # ゲーム内で作ったコース(plans より新しい。`course --pull` の前)を引き継ぐ
            print("  元のライブラリのコース(plans より新しい)を引き継いだ。git へ入れるなら: python3 tools/city.py %s course --pull" % c.name)
        elif os.path.exists(c.course):
            shutil.copy2(c.course, os.path.join(c.library, "course.json"))
        if os.path.exists(c.airport):                              # 空港の置き場所(plans が正。「置かない」(none)ならライブラリに入れない)
            try:
                with open(c.airport, encoding="utf-8") as af:
                    ap = json.load(af)
            except (OSError, ValueError) as e:
                print("  注意: %s が読めないので、空港は入れない(%s)" % (c.airport, e))
                ap = {"none": True}
            if not (isinstance(ap, dict) and ap.get("none") is True):
                shutil.copy2(c.airport, os.path.join(c.library, "airport.json"))
        print("  ライブラリへ入れた: %s" % c.library)
    stage_wrapper(c, "install", go, args.force)
    refresh_slot(c)
    print("  ゲームで使うには、セクタ(0 / 2 / 4)に割り当てる(ゲームを終了してから): python3 tools/city.py assign %s <セクタ>\n"
          "  いまの割り当て: python3 tools/city.py slots" % c.name)


# --- 検査・状態・調査 ---------------------------------------------------------------

def do_check(c, args):
    """Check the result: files, consistency of the strip and the buildings, credits (JP: 出来上がりの検査)."""
    problems, ok = [], []

    def expect(cond, msg):
        (ok if cond else problems).append(msg)

    lib = c.library
    expect(os.path.isdir(lib), "ライブラリがある(%s)" % lib)
    meta, bj = {}, {}
    if os.path.isdir(lib):
        for f in ("meta.json", "height.f32", "flags.u8") + (("buildings.f32", "buildings.json") if c.has_bldg else ()):
            expect(os.path.exists(os.path.join(lib, f)), "ファイル %s" % f)
        try:
            meta = json.load(open(os.path.join(lib, "meta.json"), encoding="utf-8"))
            if c.has_bldg:
                bj = json.load(open(os.path.join(lib, "buildings.json"), encoding="utf-8"))
        except (OSError, ValueError) as e:
            problems.append("meta.json / buildings.json を読めない: %s" % e)
    if meta:
        na, nt = meta.get("axial_cells", 0), meta.get("angle_cells", 0)
        hp, fp = os.path.join(lib, "height.f32"), os.path.join(lib, "flags.u8")
        expect(os.path.exists(hp) and os.path.getsize(hp) == na * nt * 4, "height.f32 の大きさ = %d x %d x 4" % (na, nt))
        expect(os.path.exists(fp) and os.path.getsize(fp) == na * nt, "flags.u8 の大きさ = %d x %d" % (na, nt))
        if c.cfg.get("sector") is not None:                    # 設定に sector があるときだけ(未割り当てなら、ライブラリの meta は sector_unassigned)
            expect(meta.get("sector") == c.cfg["sector"], "meta の sector(%s)= 設定の sector(%s)" % (meta.get("sector"), c.cfg["sector"]))
        else:
            expect(bool(meta.get("sector_unassigned")), "セクタ未割り当て(meta に sector_unassigned)。割り当ては city.py assign")
        bp = os.path.join(lib, "buildings.f32")
        if os.path.exists(bp):
            expect(os.path.getsize(bp) % 36 == 0 and os.path.getsize(bp) // 36 == bj.get("count"), "buildings.f32 の棟数 = buildings.json の count(%s)" % bj.get("count"))
        for key in ("bearing_deg", "k_m", "zero_elevation_m") if bj else ():
            if key in bj or key in meta:
                expect(key in bj and key in meta and abs(float(bj[key]) - float(meta[key])) < 1e-3, "建物と帯で %s が同じ" % key)
        if bj and "segments" not in meta:                  # 区間つきの帯の整合は、Godot の検査(terrain_buildings_check)が見る
            expect(bj.get("strip_center_grid_m") == meta.get("strip_center_grid_m"), "建物と帯で strip_center_grid_m が同じ")
        warn_cut(c)                                        # 警告だけ(奥多摩の plane は、切り抜きが多いのが仕様)
        src = (meta.get("sources") or {}).get("plateau") or []
        used = [d for d in c.cfg["datasets"] if (d["dem"] != "none" and not c.gsi) or d["bldg"]]
        if used:
            expect(len(src) >= 1, "meta.json の sources.plateau に出典がある(%d 件。設定の datasets は %d 件)" % (len(src), len(used)))
        if c.gsi:
            expect(bool((meta.get("sources") or {}).get("gsi_dem")), "標高タイルの都市: meta.json の sources.gsi_dem に出典がある")
        cities = {e.get("city") for e in src}
        for d in used:
            expect(d["display"] in cities, "出典に %s(%s 年度)がある" % (d["display"], d["fiscal_year"]))
        expect(bool((meta.get("sources") or {}).get("gsi_photo")) or not os.path.exists(os.path.join(lib, "photo.webp")), "写真があるなら、出典(sources.gsi_photo)がある")
    # 枠(ゲームが読む方)がライブラリと食い違っていないか(リンク切れ・meta.json の古さ)
    slot = os.path.join(paths.user_dir(), "terrain", c.name)
    if os.path.isdir(slot) and os.path.isdir(lib):
        broken = [f for f in os.listdir(lib) if f != "meta.json" and not os.path.exists(os.path.join(slot, f))]
        expect(not broken, "枠のファイルがすべて読める(読めない: %s)" % broken)
        try:
            sm = json.load(open(os.path.join(slot, "meta.json"), encoding="utf-8"))
            lm = json.load(open(os.path.join(lib, "meta.json"), encoding="utf-8"))
            for k_ in ("sector", "sector_unassigned"):
                sm.pop(k_, None)
                lm.pop(k_, None)
            expect(sm == lm, "枠の meta.json が、ライブラリと同じ(sector だけ違ってよい。違えば city_slots.py use で置き直す)")
        except (OSError, ValueError):
            expect(False, "枠の meta.json を読める")
    credits = os.path.join(REPO, "CREDITS.md")
    text = open(credits, encoding="utf-8").read() if os.path.exists(credits) else ""
    if c.gsi:
        expect("標高タイル" in text, "CREDITS.md に標高タイル(国土地理院)の出典がある")
    for d in c.cfg["datasets"]:
        url = "https://www.geospatial.jp/ckan/dataset/plateau-%s-%s-%s" % (d["code"], d["romaji"], d["fiscal_year"])
        expect(url in text, "CREDITS.md に %s(%s 年度)の行がある" % (d["display"], d["fiscal_year"]))
    for m in ok:
        print("  OK " + m)
    for m in problems:
        print("  NG " + m)
    print("検査: %s(OK %d、NG %d)" % ("OK" if not problems else "NG", len(ok), len(problems)))
    if problems:
        raise CityError("検査に失敗した")


def do_status(c, args):
    """Show the state of every stage and what to do next (JP: 段階ごとの状態と、次にやること)."""
    print("都市 %s(%s)  設定のセクタ %s  置き場 %s" % (c.name, c.cfg["display"], c.cfg["sector"] if c.cfg.get("sector") is not None else "未割り当て(city.py assign で割り当てる)", c.work))
    if c.cfg.get("legacy_pipeline"):
        print("  注意: 旧い経路で作った都市(%s)。city.py では再生成できない(記録用の設定)" % c.cfg.get("note", ""))
    print("  計画: %s %s" % (c.plan, "(ある)" if os.path.exists(c.plan) else "(まだ無い。plan で決める)"))
    print("  LOD2 の選定: %s %s" % (c.picks, "(ある)" if os.path.exists(c.picks) else "(無い。使わないなら不要)"))
    nxt = None
    names = {"done": "済", "stale": "古い(入力が変わった)", "todo": "未"}
    for s in STAGES:
        if s == "plan":
            st = "済(計画のファイルがある)" if os.path.exists(c.plan) else "未"
            if not os.path.exists(c.plan) and nxt is None:
                nxt = "plan(地図で範囲を決める)"
        else:
            raw = c.state(s)
            st = names[raw]
            if raw != "done" and nxt is None and not (s == "lod2" and not os.path.exists(c.picks)):
                nxt = s
        stamp = c.stamp(s)
        print("  %-9s %s%s" % (s, st, "(%s 秒)" % stamp["seconds"] if stamp else ""))
    print("次にやること: %s" % (nxt or "(すべて最新。check で検査)"))
    print_raw_state(c)


def dir_size(path):
    """Return the total bytes of the files under a folder (JP: フォルダの下のファイルの合計バイト数)."""
    total = 0
    for root, _dirs, files in os.walk(path):
        for f in files:
            try:
                total += os.lstat(os.path.join(root, f)).st_size
            except OSError:
                pass
    return total


def purge_targets(c):
    """Return the raw-data folders that `purge` removes: bldg_raw_* (every key) and gml_cache (JP: purge が消す生データのフォルダ)."""
    if not os.path.isdir(c.work):
        return []
    return [os.path.join(c.work, n) for n in sorted(os.listdir(c.work))
            if os.path.isdir(os.path.join(c.work, n)) and not os.path.islink(os.path.join(c.work, n)) and (n.startswith("bldg_raw") or n == "gml_cache")]


def print_raw_state(c):
    """Show whether the raw building GMLs exist, and how to drop / bring them back (JP: 生の GML の有無と、消し方・戻し方)."""
    if c.purged:
        try:
            with open(c.purged_path, encoding="utf-8") as f:
                info = json.load(f)
        except (OSError, ValueError):
            info = {}
        gb = sum(r.get("bytes", 0) for r in info.get("removed", [])) / 1e9
        print("生の GML: 削除済み(%s。約 %.1f GB)。再取得: python3 tools/city.py %s restore" % (info.get("purged_at", "?"), gb, c.name))
        return
    t = purge_targets(c)
    if t:
        print("生の GML: %.1f GB(消す: python3 tools/city.py %s purge --yes)" % (sum(dir_size(p) for p in t) / 1e9, c.name))


# purge で残す物の説明(JP: 一覧に添える。無い名前は、説明なし)
PURGE_KEEP_NOTE = {
    "strip": "(地形の帯)", "region": "(地域格子)", "bldg_strip": "(建物の箱。生の GML から作った結果)",
    "lod2": "(LOD2 の結果)", "lod2scan": "(LOD2 の調査キャッシュ)", "lod2_scan.json": "(LOD2 の調査結果)",
    "coverage.json": "(範囲の調査)", "planner.html": "(計画の地図)", "airport.html": "(空港の地図)",
    "lod2_map.html": "(LOD2 の地図)", ".stages": "(段階の済・未の記録)", "landmarks.json": "(目印)",
}


def do_purge(c, args):
    """Delete the raw building GMLs (bldg_raw_*, gml_cache) and keep a record to bring them back (JP: 建物の生の GML を消す。取り直せるよう、記録を残す)."""
    targets = purge_targets(c)
    if not targets:
        print("消す生の GML が無い(bldg_raw_*・gml_cache)%s" % ("。すでに削除済み: python3 tools/city.py %s restore で戻せる" % c.name if c.purged else ""))
        return
    problems = []
    if c.has_bldg and c.state("bldg") != "done":
        problems.append("bldg 段階が「済」でない(消すと、箱を作り直せない。先に bldg)")
    if c.has_bldg and os.path.exists(c.picks) and c.state("lod2") != "done":
        problems.append("lod2 段階が「済」でない(消すと、LOD2 を作り直せない。先に lod2)")
    sizes = [(p, dir_size(p)) for p in targets]
    print("%s の「消すもの」(建物の生の GML。bldg の元データ。python3 tools/city.py %s restore で再取得できる):" % (c.name, c.name))
    for p, n in sizes:
        print("  %7.2f GB  %s" % (n / 1e9, p))
    print("  %7.2f GB  合計" % (sum(n for _, n in sizes) / 1e9))
    gone = set(targets)
    keep = []
    for n in sorted(os.listdir(c.work)):
        if os.path.join(c.work, n) not in gone:
            keep.append(n + PURGE_KEEP_NOTE.get(n, ""))
    print("「残すもの」(作業フォルダ %s の、ほかの全部): %s" % (c.work, ", ".join(keep)))
    if problems and not args.force:
        raise CityError("消さない:\n  " + "\n  ".join(problems) + "\n  (それでも消すなら --force)")
    if not args.yes:
        print("\nまだ消していません。本当に消すには --yes を付ける(再取得: python3 tools/city.py %s restore)" % c.name)
        return
    info = {
        "purged_at": time.strftime("%Y-%m-%dT%H:%M:%S%z"),
        "removed": [{"name": os.path.basename(p), "bytes": n} for p, n in sizes],
        "raw_key": c.raw_key(), "plan": c.cfg["plan"],
        "sources": [{k: d.get(k) for k in ("name", "display", "fiscal_year", "zip_url")} for d in c.cfg["datasets"] if d["bldg"]],      # 出典(取り直しに使う ZIP)
    }
    save_config(c.purged_path, info)                # 先に記録する(途中で止まっても、bldg が「未」になって、all が数 GB を取り直さないように)
    for p, _ in sizes:
        clear_output(c, p)
    print("\n消した。記録: %s\n再取得: python3 tools/city.py %s restore" % (c.purged_path, c.name))


def do_restore(c, args):
    """Fetch the raw building GMLs again from the same ZIPs and plan, after `purge` (JP: purge で消した生の GML を、同じ ZIP・計画から取り直す).

    箱化(bldg_to_strip)はしない(箱は残してある)。キャッシュ(gml_cache)も作らない。
    """
    if not c.has_bldg:
        raise CityError("この都市は建物を取らない(戻す生の GML が無い)")
    if not c.purged:
        if os.path.isdir(c.bldg_raw):
            print("生の GML は、ある(削除されていない): %s" % c.bldg_raw)
            return
        raise CityError("purge で消した記録が無い(まだ取っていない)。取るのは: python3 tools/city.py %s bldg" % c.name)
    need(c.plan, "切り出し計画", "python3 tools/city.py %s plan" % c.name)
    if c.purged:
        try:
            with open(c.purged_path, encoding="utf-8") as f:
                old = json.load(f).get("raw_key")
        except (OSError, ValueError):
            old = None
        if old and old != c.raw_key():
            print("注意: 設定・計画が、削除したときと違う(置き場の鍵 %s → %s)。新しい計画で取り直す。bldg 段階は「古い」になるので、あとで bldg" % (old, c.raw_key()))
    os.makedirs(c.bldg_raw, exist_ok=True)
    for d in c.cfg["datasets"]:
        if d["bldg"]:
            run([tool("plateau/bldg_fetch.py"), "--plan", c.plan, d["zip_url"], c.bldg_raw, "--prefix", d["name"]])
    c.clear_purged()
    print("\n戻した: %s" % c.bldg_raw)


def do_doctor(c, args):
    """Inspect the ZIPs (table of contents + a few samples) and report formats, sizes, LOD2 (JP: ZIP を調べ、形式・量・LOD2 の有無を報告する)."""
    import re
    from remote_zip import open_zip
    problems = 0
    if c.gsi:
        return doctor_gsi(c)
    for d in c.cfg["datasets"]:
        print("\n== %s(%s %s 年度)" % (d["name"], d["display"], d["fiscal_year"]))
        zf = open_zip(d["zip_url"])
        infos = zf.infolist()
        dem = [i for i in infos if "/dem/" in i.filename and i.filename.endswith(".gml")]
        std, lod3 = [i for i in dem if "lod3" not in i.filename], [i for i in dem if "lod3" in i.filename]

        def digits(i):
            m = re.search(r"/(\d+)_dem_", i.filename)
            return len(m.group(1)) if m else 0
        kinds = {}
        for i in std:
            kinds[digits(i)] = kinds.get(digits(i), 0) + 1
        print("  地形: std %d ファイル(メッシュ桁数 %s。解凍後 %.1f GB)/ lod3 %d ファイル(解凍後 %.1f GB)" % (
            len(std), kinds or "-", sum(i.file_size for i in std) / 1e9, len(lod3), sum(i.file_size for i in lod3) / 1e9))
        want = d["dem"]
        sel = {"std": std, "lod3": lod3, "any": dem, "none": []}[want]
        if want != "none" and not sel:
            print("  NG 設定の dem = %s のファイルが無い" % want)
            problems += 1
        if want == "lod3" or want == "any":
            print("  注意: lod3 は巨大(1 ファイル 数百 MB〜)。本当に要るか確認する")
        bad = [k for k in kinds if k not in (6, 8, 9)]
        if bad:
            print("  NG 未対応のメッシュ桁数 %s(dem_mosaic_multi.py の file_bounds を直す必要がある)" % bad)
            problems += 1
        bl = [i for i in infos if re.search(r"udx/bldg/\d{8}_bldg_\d+_op\.gml$", i.filename)]
        app = {re.search(r"(\d{8})_bldg", i.filename).group(1) for i in infos if re.search(r"udx/bldg/\d{8}_bldg_\d+_appearance/", i.filename)}
        print("  建物: %d ファイル(解凍後 %.1f GB)。LOD2 のテクスチャ(appearance)があるメッシュ: %d" % (len(bl), sum(i.file_size for i in bl) / 1e9, len(app)))
        if bl:
            n_s = max(1, min(len(bl), getattr(args, "samples", 2)))
            ordered = sorted(bl, key=lambda i: i.filename)
            pick = [ordered[int(k * len(ordered) / n_s)] for k in range(n_s)]              # 名前順に等間隔
            tags = {"lod0RoofEdge": 0, "lod0FootPrint": 0, "lod1Solid": 0, "lod2Solid": 0, "measuredHeight": 0}
            elevated = 0
            for i in pick:
                text = zf.read(i.filename).decode("utf-8", "replace")
                for t in tags:
                    tags[t] += text.count("<bldg:" + t) + text.count("<" + t) if t.startswith("lod") else text.count(t)
                elevated += _elevated_height(text)
            if elevated:
                print("  注意: 標本 %d ファイルのうち %d ファイルは、measuredHeight が標高込み(屋根の標高)。bldg_to_strip.py が、lod1Solid の高さで代える(早島町 2024 年度と同じ)" % (len(pick), elevated))
            print("  建物 GML の標本 %d ファイル: %s" % (len(pick), tags))
            if tags["lod0RoofEdge"] == 0 and tags["lod0FootPrint"] == 0:
                print("  NG lod0RoofEdge も lod0FootPrint も無い(bldg_to_strip.py は足跡を読めない。全棟が bad になる)")
                problems += 1
            elif tags["lod0RoofEdge"] == 0:
                print("  注意: lod0RoofEdge が無く、lod0FootPrint(地面の足跡)で代える(bldg_to_strip.py が対応済み。屋根の縁と少し違う)")
            if tags["lod2Solid"] == 0:
                print("  注意: 標本に lod2Solid が無い(LOD2 の形状が無い、または標本の外にある。--samples N で標本を増やす)")
    if os.path.exists(c.plan):
        print("\n== 計画の帯にかかる地形ファイルの見積もり(dem_mosaic_multi.py --dry-run)")
        cmd = [tool("plateau/dem_mosaic_multi.py"), c.plan, os.path.join(c.work, "_dry_run")] + zip_args(c, "dem") + ["--dry-run"]
        for d in c.cfg["datasets"]:
            if d["dem"] != "none":
                cmd += ["--kind", "%s=%s" % (d["name"], d["dem"])]
        run(cmd)
    else:
        print("\n(計画がまだ無いので、取得量の見積もりは、計画を作ってから doctor をもう一度)")
    if problems:
        raise CityError("doctor: 問題 %d 件" % problems)
    print("\ndoctor: 問題なし")


def doctor_gsi(c):
    """Estimate the elevation tiles of a GSI-terrain city, and probe which layers exist at the centre (JP: 標高タイルの都市: 必要なタイルの見積もりと、帯の中心に、どの層があるか)."""
    sys.path.insert(0, os.path.join(HERE, "gsi"))
    import dem_fetch
    g = c.cfg["params"]["gsi_dem"]
    print("\n地形: 地理院の標高タイル(層の優先順 %s)。PLATEAU の ZIP は使わない" % " → ".join(g["layers"]))
    if not os.path.exists(c.plan):
        print("(計画がまだ無いので、見積もりは、計画を作ってから doctor をもう一度。plan で、地図に帯を置く)")
        return
    with open(c.plan, encoding="utf-8") as f:
        plan = json.load(f)
    need_tiles = dem_fetch.required_tiles(plan, float(g["pad_m"]))
    print("必要なタイル(z%d): %d 枚(帯 + 余白 %.0f m)。1 枚 約 100 KB → 最大 約 %.0f MB(取得済みは取り直さない)" % (dem_fetch.BASE_ZOOM, len(need_tiles), g["pad_m"], len(need_tiles) * 0.1))
    if need_tiles:
        sys.path.insert(0, os.path.join(HERE, "gsi"))
        import photo_fetch
        import provdb
        db = provdb.connect()
        cache = dem_fetch.DemCache(db, photo_fetch.Http(float(g["sleep"])))
        cx, cy = need_tiles[len(need_tiles) // 2]
        print("中心に近い 1 枚(z%d の %d/%d)で、層ごとの有無を調べる:" % (dem_fetch.BASE_ZOOM, cx, cy))
        for layer in g["layers"]:
            z = dem_fetch.LAYERS[layer][1]
            px, py = dem_fetch.children_to_parent(cx, cy, dem_fetch.BASE_ZOOM, z)
            arr = cache.get(layer, px, py)
            print("  %-7s %s" % (layer, "無し(404)" if arr is None else "あり(欠測 %.1f %%)" % (100.0 * float(np_isnan_mean(arr)))))
    reg = os.path.join(c.region, "height.npy")
    if os.path.exists(reg):                                              # 地形を作ったあと: 帯の標高の分布と、高度 0 の見積もり
        import numpy as np
        h = np.load(reg)[np.load(os.path.join(c.region, "mask.npy"))]
        if h.size:
            pc = {q: float(np.percentile(h, q)) for q in (5, 20, 50, 60, 90)}
            print("地域格子の標高の分布(測った升。帯の余白を含む目安。m): " + "、".join("%d %% = %.1f" % (q, v) for q, v in pc.items()))
            z = str(c.cfg["params"]["zero"])
            try:
                p_ = (float(z.split(":")[1]) if ":" in z else 60.0) if z.startswith("auto") else None
                at = "%.1f m(帯の標高の %g %% 点の目安)" % (float(np.percentile(h, p_)), p_) if p_ is not None else "%s m" % z
            except (ValueError, IndexError):
                at = z
            print("設定の zero = %s。高度 0 以下は、床に切り抜かれる(おおよそ標高 %s 以下。実際の値は strip の出力 `高度 0 = 標高 …`)。低い丘を出すなら、zero を下げる" % (z, at))
    print("\ndoctor: 問題なし")


def np_isnan_mean(arr):
    """Return the fraction of NaN (JP: 欠測(NaN)の割合)."""
    import numpy as np
    return float(np.isnan(arr).mean())


def _elevated_height(text):
    """Return 1 if the GML's measuredHeight includes the ground elevation, else 0 (JP: bldg_to_strip.py と同じ判定。標高込みなら 1)."""
    sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "plateau"))
    try:
        import bldg_to_strip
        bldg_to_strip.parse_buildings(text)
        return 1 if bldg_to_strip.parse_buildings.last_elevated else 0
    except ImportError:
        return 0


def do_all(c, args):
    """Run every non-interactive stage in order (JP: 対話の無い段階を、順に回す)."""
    if not os.path.exists(c.plan):
        raise CityError("切り出し計画が無い: %s\n  python3 tools/city.py %s coverage → plan で、地図で範囲を決めて保存し、そこへ置く" % (c.plan, c.name))
    do_coverage(c, args)
    for fn in (do_terrain, do_strip, do_bldg, do_photo, do_lod2, do_install):
        fn(c, args)
    do_check(c, args)


def do_catalog(argv):
    """Build or list the nationwide PLATEAU index (JP: 全国の PLATEAU の索引を作る・一覧する)."""
    ap = argparse.ArgumentParser(prog="city.py catalog", description="全国の PLATEAU の索引")
    ap.add_argument("what", nargs="?", default="", help="build(索引を作る・更新)/ 検索語(一覧)/ 省略(全件)")
    ap.add_argument("--all-years", action="store_true", help="build: 年度違いも全部(既定は、市ごとの最新の年度)")
    ap.add_argument("--refresh", action="store_true", help="build: 取得済みも取り直す")
    ap.add_argument("--procs", type=int, default=3)
    ap.add_argument("--stats", action="store_true")
    a = ap.parse_args(argv)
    if a.what == "build":
        try:
            catalog.build(a.all_years, a.refresh, a.procs)
        except ConnectionError as e:
            raise CityError(str(e))
        return
    idx = catalog.load_index()
    ds = idx.get("datasets", {})
    if not ds:
        raise CityError("索引が無い: python3 tools/city.py catalog build(約 3 分。ZIP の目次だけを読む)")
    if a.stats:
        ok = [e for e in ds.values() if e.get("ok")]
        print("索引 %d 件(取得済み %d)、市区町村コード %d、作成 %s" % (len(ds), len(ok), len({e["code"] for e in ds.values()}), idx.get("built")))
        print("地形(std)あり %d / LOD3 のみ %d / 地形なし %d、LOD2 のテクスチャあり %d" % (
            sum(1 for e in ok if e["dem_std"]), sum(1 for e in ok if not e["dem_std"] and e["dem_lod3"]["files"]),
            sum(1 for e in ok if not e["dem_std"] and not e["dem_lod3"]["files"]), sum(1 for e in ok if e["lod2"])))
        return
    n = 0
    for e in sorted(ds.values(), key=lambda e: e["key"]):
        if a.what in e["display"] or a.what in e["romaji"] or a.what in e["code"]:
            n += 1
            print("%s %-10s %d 年度 v%d  地形 %4d  建物 %4d  LOD2 %3d%s%s" % (
                e["code"], e["display"], e["year"], e["version"], len(e.get("dem_std", [])), len(e.get("bldg", [])), len(e.get("lod2", [])),
                "  LOD3 のみ" if e.get("ok") and not e["dem_std"] and e["dem_lod3"]["files"] else "", "" if e.get("ok") else "(未取得)"))
    print("(%d 件)" % n)


def load_plan(c):
    """Load the plan JSON of a city (JP: 計画の JSON を読む。無ければ、plan を案内して止める)."""
    need(c.plan, "切り出し計画", "python3 tools/city.py %s plan(地図で範囲を決めて保存)" % c.name)
    with open(c.plan, encoding="utf-8") as f:
        return json.load(f)


def do_suggest(c, args):
    """List the cities whose data touch the planned strip, from the nationwide index (JP: 計画の帯にデータがかかる都市を、索引から機械的に絞る)."""
    plan = load_plan(c)
    idx = catalog.load_index()
    if not idx.get("datasets"):
        raise CityError("索引が無い: 先に python3 tools/city.py catalog build(約 3 分。ZIP の目次だけを読む。1 回だけ)")
    have = {d["code"] for d in c.cfg["datasets"]}
    rows, cur = catalog.match(plan, idx, have)
    print("計画の帯: 区間 %d、今の設定の都市の地形メッシュがかかる帯の割合: %.0f %%(メッシュの名前の位置による目安。海・市域の外の空白は分からない)" % (len(catalog.plan_segments(plan)), cur * 100))
    print("(市境のメッシュは、隣の市のデータにも入っているので、「新規下限」は、今の設定の市のメッシュの外にある分だけ = 下限)")
    print("索引の作成日: %s(%d 件)\n" % (idx.get("built"), len(idx["datasets"])))
    print("%-4s %-6s %-10s %-9s %6s %6s %5s %9s %7s %8s  %s" % ("状態", "コード", "都市", "年度(版)", "地形", "建物", "LOD2", "取得(圧縮)", "帯の%", "新規下限%", "注意"))
    for r in rows:
        print("%-4s %-6s %-10s %4d(v%d) %6d %6d %5d %7.2fGB %7.0f %8.0f  %s" % (
            "設定" if r["have"] else "候補", r["code"], r["display"], r["year"], r["version"], r["dem_files"], r["bldg_meshes"], r["lod2_meshes"],
            r["dem_csize_gb"], r["covers"] * 100, r["gain"] * 100, "、".join(r["notes"])))
    used = {r["code"] for r in rows}
    unused = [d for d in c.cfg["datasets"] if d["code"] not in used]
    if unused:
        print("\n設定にあるが、帯にかからない都市(外してよい): %s\n  python3 tools/city.py %s remove %s" % (
            "、".join("%s(%s)" % (d["display"], d["code"]) for d in unused), c.name, " ".join(d["code"] for d in unused)))
    cands = [r for r in rows if not r["have"] and r["dem_files"] > 0 and r["covers"] >= 0.01]
    if not rows:
        print("帯にデータがかかる都市が、索引に無い(索引は、市ごとの最新年度だけ。年度違いは catalog build --all-years)")
    if cands:
        print("\n足す候補(その市の地形メッシュが、帯にかかる割合の大きい順):")
        for r in cands:
            print("  python3 tools/city.py %s add %s%s      # %s +%.0f %%" % (c.name, r["code"], "" if r["year"] == max(e["year"] for e in idx["datasets"].values() if e["code"] == r["code"]) else " --year %d" % r["year"], r["display"], r["covers"] * 100))
        if len(cands) > 1:
            print("\nまとめて足す(上の候補すべて):\n  python3 tools/city.py %s add %s" % (c.name, " ".join(r["code"] for r in cands)))
    elif rows:
        print("\n足す候補は無い(帯にかかる地形のメッシュが、ほかの市に無い)")
    if getattr(args, "add", False):
        if not cands:
            return
        if not args.yes:
            raise CityError("--add は、上の候補をすべて足す。確認のうえ --yes を付ける")
        done_codes = set()
        for r in cands:                                        # 同じ市区町村コードは、1 つだけ(索引に複数の年度があっても、先頭 = 帯にかかる割合が同じなら最新の年度)
            if r["code"] in done_codes:
                continue
            done_codes.add(r["code"])
            add_dataset(c, idx, r["code"], r["year"], None, True)


def add_dataset(c, idx, code_or_kw, year=None, dem=None, bldg=True, pick=None, next_hint=True):
    """Append a dataset of the index to the city config (JP: 索引の項目を、都市の設定の datasets へ足す)."""
    found = catalog.entry_for(idx, code_or_kw, year)
    codes = sorted({e["code"] for e in found})
    if not found:
        raise CityError("索引に見つからない: %s(`python3 tools/city.py catalog %s` で探す。PLATEAU が無い市かもしれない)" % (code_or_kw, code_or_kw))
    if len(codes) > 1 and pick is None:
        print("複数の候補がある(コードで指定する、または --pick N):")
        for i, e in enumerate(found, 1):
            print("  %d. %s %s %d 年度" % (i, e["code"], e["display"], e["year"]))
        raise CityError("候補を 1 つに絞る")
    if pick is not None and not (1 <= pick <= len(found)):
        raise CityError("--pick は 1〜%d" % len(found))
    e = found[pick - 1] if pick else found[0]
    with open(config_path(c.name), encoding="utf-8") as f:           # 毎回、設定のファイルを読み直す(`suggest --add` のループで足した分も数える)
        raw = json.load(f)
    if any(d["code"] == e["code"] for d in raw["datasets"]):
        raise CityError("すでに設定にある: %s %s(年度を変えるなら、設定の fiscal_year・zip_url を手で直す)" % (e["code"], e["display"]))
    name = re.sub(r"-(shi|machi|cho|mura|ku|gun)$", "", e["romaji"]).replace("-", "_")
    name = re.sub(r"_+", "_", name).strip("_") or "city"
    taken = {d["name"] for d in raw["datasets"]}
    base, k = name, 2
    while name in taken:
        name, k = "%s_%d" % (base, k), k + 1
    ds = {"name": name, "romaji": e["romaji"], "display": e["display"], "code": e["code"], "fiscal_year": e["year"], "zip_url": e["zip_url"],
          "dem": dem or ("std" if e.get("dem_std") else "none"), "bldg": bool(bldg), "lod2": False}
    raw["datasets"].append(ds)
    save_config(config_path(c.name), raw)
    ensure_credit(e["display"], e["code"], e["romaji"], e["year"])
    print("足した: %s %s(%d 年度 v%d)→ %s の datasets(dem = %s)" % (e["code"], e["display"], e["year"], e["version"], config_path(c.name), ds["dem"]))
    print("  ライセンス: %s で利用条件を確かめ、INQUIRY-LICENSE.md の表に行を足す(CREDITS.md の行は、自動で足した。利用条件の確認は、手作業)" % e.get("page", "データセットのページ"))
    if next_hint:
        print("  次: python3 tools/city.py %s coverage(範囲を取り直す)→ terrain 以降" % c.name)


def do_remove(c, args):
    """Remove datasets (neighbouring cities) from the config (JP: 設定の datasets から、都市を外す。コード・datasets の name・市の名前で指定。複数可)."""
    if not args.rest:
        raise CityError("使い方: python3 tools/city.py %s remove <コード|name|市の名前> [...]\n  設定の datasets から外す(取得済みのデータは消さない)" % c.name)
    with open(config_path(c.name), encoding="utf-8") as f:
        raw = json.load(f)
    drop, unknown = [], []
    for term in args.rest:
        hit = [d for d in raw["datasets"] if term in (d["code"], d["name"], d["romaji"], d["display"])]
        if not hit:
            unknown.append(term)
        for d in hit:
            if d not in drop:
                drop.append(d)
    if unknown:
        raise CityError("設定に無い都市: %s(設定の都市: %s)" % ("、".join(unknown), "、".join("%s(%s)" % (d["display"], d["code"]) for d in raw["datasets"])))
    if len(drop) >= len(raw["datasets"]):
        raise CityError("すべての都市は外せない(datasets が空になる)。設定の都市: %s" % "、".join("%s(%s)" % (d["display"], d["code"]) for d in raw["datasets"]))
    raw["datasets"] = [d for d in raw["datasets"] if d not in drop]
    save_config(config_path(c.name), raw)
    for d in drop:
        print("外した: %s %s(%d 年度)" % (d["code"], d["display"], d["fiscal_year"]))
    print("残り: %s\n  次: python3 tools/city.py %s coverage(範囲を取り直す)→ terrain 以降(取得済みのキャッシュは、そのまま使える)" % ("、".join("%s(%s)" % (d["display"], d["code"]) for d in raw["datasets"]), c.name))
    print("  出典: CREDITS.md の行は、他の都市で使っていれば、残す。使わなくなった市は、公開前に消す(check は、設定の都市の行だけ確かめる)")


def do_add(c, args):
    """Add a neighbouring city to the config (JP: 隣の都市を、設定へ足す)."""
    if not args.rest:
        raise CityError("使い方: python3 tools/city.py %s add <検索語|コード> [<検索語|コード> ...] [--year Y] [--dem std|lod3|none] [--no-bldg] [--pick N]\n  複数をまとめて指定できる(例: add 22221 23201)。--year・--pick は、1 つのときだけ" % c.name)
    if len(args.rest) > 1 and (args.year or args.pick):
        raise CityError("--year・--pick は、足す都市が 1 つのときだけ(複数のときは、1 つずつ足す)")
    idx = catalog.load_index()
    if not idx.get("datasets"):
        raise CityError("索引が無い: 先に python3 tools/city.py catalog build")
    added, failed = 0, []
    for term in args.rest:                                   # 1 つが失敗しても、残りは足す(最後にまとめて報告)
        try:
            add_dataset(c, idx, term, args.year, args.dem, not args.no_bldg, args.pick, next_hint=False)
            added += 1
        except CityError as e:
            if len(args.rest) == 1:                          # 1 つだけのときは、元のエラーをそのまま(理由・次の手がかりが分かる)
                raise
            failed.append(term)
            print("  スキップ: %s: %s" % (term, str(e).splitlines()[0]))
    if added:
        print("足した都市: %d 件。次: python3 tools/city.py %s coverage(範囲を取り直す)→ terrain 以降" % (added, c.name))
    if failed:
        raise CityError("足せなかった: %s" % "、".join(failed))


def do_init(argv):
    """Create a config skeleton for a new city from a PLATEAU dataset search (JP: PLATEAU を検索して、都市の設定の雛形を作る)."""
    import re
    ap = argparse.ArgumentParser(prog="city.py init", description="都市の設定の雛形を作る")
    ap.add_argument("name", help="都市の名前(半角英数。例: hamamatsu)")
    ap.add_argument("keyword", nargs="?", default="", help="データセットの検索語(例: 浜松)。--gsi のときは、地名(例: 笠岡)")
    ap.add_argument("--gsi", action="store_true", help="PLATEAU が無い場所: 地理院の標高タイルと航空写真で作る(建物なし)。地名は、地理院の地名検索で探す")
    ap.add_argument("--at", help="--gsi: 緯度,経度(例: 34.5,133.5)。地名検索をしない(外へ問い合わせない)")
    ap.add_argument("--pick", type=int, help="候補の番号(1 起点)。無ければ、一覧を出すだけ")
    ap.add_argument("--sector", type=int, default=None, choices=(0, 2, 4), help="(省略可。通常は指定しない)陸のセクタ。あとから city.py assign で割り当てる")
    a = ap.parse_args(argv)
    if a.name in RESERVED_NAMES:
        raise CityError("この識別子は、コマンド名と紛れるので使えない: %s(予約: %s)" % (a.name, "・".join(sorted(RESERVED_NAMES))))
    if not NAME_RE.match(a.name):                           # 識別子は、ネットワークを使う前に検査する
        raise CityError("識別子(1 つ目)は、半角の英小文字で始まり、英小文字・数字・_ だけ(32 字まで)。例: okayama、hamamatsu、toyohashi2: %r" % a.name)
    if os.path.exists(config_path(a.name)):
        raise CityError("その識別子の設定がすでにある: %s(別の識別子にする。例: %s2)" % (config_path(a.name), a.name))
    left = [p for p in (os.path.join(PLANS, a.name + "_cut_plan.json"), os.path.join(PLANS, a.name + "_lod2_picks.json"),
                        os.path.join(PLANS, a.name + "_lod2_numbers.json"), os.path.join(PLANS, a.name + "_lod2_adjust.json"),
                        os.path.join(paths.data_root(), "cities", a.name)) if os.path.exists(p)]
    if left:                                                  # 設定を消して作り直すとき、前の計画・選定・作業フォルダを、黙って引き継がない
        raise CityError("同じ識別子の、前の計画・選定・作業フォルダが残っている:\n  %s\n  別の識別子にするか、消す(または、残したいなら、設定ファイルだけを作り直さず、そのまま使う)" % "\n  ".join(left))
    if a.gsi:
        return init_gsi(a)
    if not a.keyword:
        raise CityError("検索語が要る(例: python3 tools/city.py init %s 浜松)。PLATEAU の無い場所は --gsi" % a.name)
    sys.path.insert(0, PLATEAU)
    import find_dataset
    res = find_dataset.search(a.keyword, 10)
    cands = []
    for p in res["results"]:
        m = re.match(r"plateau-(\d{5})-([a-z\-]+)-(\d{4})$", p["name"])
        zips = [(x.get("name") or "", x["url"]) for x in p["resources"] if x["url"].endswith(".zip") and "CityGML" in (x.get("name") or "")]
        if m and zips:
            cands.append((p, m, zips))
    for i, (p, m, zips) in enumerate(cands, 1):
        print("%d. %s  (%s)\n     %s" % (i, p["title"], p["name"], "\n     ".join("%s: %s" % z for z in zips)))
    if a.pick is None:
        print("\n候補を選んで、--pick N を付けて、もう一度実行する")
        return
    if not cands:
        raise CityError("候補が無い(PLATEAU が無い市かもしれない): %s" % a.keyword)
    if not (1 <= a.pick <= len(cands)):
        raise CityError("--pick は 1〜%d" % len(cands))
    p, m, zips = cands[a.pick - 1]
    url = pick_zip(zips)
    disp = catalog.display_name(p["title"])
    cfg = {"name": a.name, "display": disp or a.name,
           "note": "city.py init で作った雛形(%s)。display・params を確かめる" % p["name"],
           "datasets": [{"name": a.name, "romaji": m.group(2), "display": disp, "code": m.group(1),
                         "fiscal_year": int(m.group(3)), "zip_url": url, "dem": "std", "bldg": True, "lod2": False}],
           "plan": a.name + "_cut_plan.json", "params": json.loads(json.dumps(DEFAULT_PARAMS))}
    if a.sector is not None:                                   # 指定したときだけ書く(既定は、セクタ未割り当て)
        cfg["sector"] = a.sector
    path = config_path(a.name)
    if os.path.exists(path):
        raise CityError("設定がすでにある: %s" % path)
    save_config(path, cfg)
    d0 = cfg["datasets"][0]
    ensure_credit(d0["display"], d0["code"], d0["romaji"], d0["fiscal_year"])
    print("作った: %s\n次: python3 tools/city.py %s doctor" % (path, a.name))
    print("  ライセンス: %s のデータセットページで、利用条件を確かめ、INQUIRY-LICENSE.md の表に行を足す(CREDITS.md の行は、自動で足した)" % p["name"])


def gsi_geocode(keyword):
    """Search a place name with the GSI address search; return [(title, lat, lon), ...] (JP: 地理院の地名検索(住所検索)で、地名から候補を探す。送るのは地名だけ)."""
    import urllib.parse
    import urllib.request
    url = "https://msearch.gsi.go.jp/address-search/AddressSearch?q=" + urllib.parse.quote(keyword)
    req = urllib.request.Request(url, headers={"User-Agent": "daily-flight-on-space-colony-dev-tool (one-time place-name search)"})
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            data = json.loads(r.read().decode("utf-8"))
    except (OSError, ValueError) as e:
        raise CityError("地名検索に失敗した(%s)。緯度経度が分かるなら --at <緯度>,<経度>" % e)
    out = []
    for f in data if isinstance(data, list) else []:
        try:
            lon, lat = f["geometry"]["coordinates"][:2]
            out.append((str(f["properties"].get("title") or keyword), float(lat), float(lon)))
        except (KeyError, TypeError, ValueError):
            continue
    return out


def init_gsi(a):
    """init --gsi: a config for a place without PLATEAU (elevation tiles + aerial photos, no buildings) (JP: PLATEAU の無い場所の設定の雛形)."""
    if a.at:
        try:
            lat, lon = [float(v) for v in a.at.split(",")]
        except ValueError:
            raise CityError("--at は <緯度>,<経度>(例: --at 34.5,133.5)")
        if not (20.0 <= lat <= 46.0 and 122.0 <= lon <= 154.0):
            raise CityError("--at の緯度経度が、日本の範囲の外(標高タイルは日本だけ): %s" % a.at)
        title = a.keyword or a.name
    else:
        if not a.keyword:
            raise CityError("地名が要る(例: python3 tools/city.py init %s 笠岡 --gsi)。緯度経度で指すなら --at <緯度>,<経度>" % a.name)
        cands = gsi_geocode(a.keyword)
        if not cands:
            raise CityError("地名が見つからない: %s(別の書き方か、--at <緯度>,<経度>)" % a.keyword)
        for i, (t, la, lo) in enumerate(cands[:10], 1):
            print("%d. %s  (北緯 %.4f 東経 %.4f)" % (i, t, la, lo))
        if a.pick is None:
            print("\n候補を選んで、--pick N を付けて、もう一度実行する")
            return
        if not (1 <= a.pick <= min(len(cands), 10)):
            raise CityError("--pick は 1〜%d" % min(len(cands), 10))
        title, lat, lon = cands[a.pick - 1]
    disp = a.keyword or title
    cfg = {"name": a.name, "display": disp, "terrain_source": "gsi",
           "note": "city.py init --gsi で作った雛形(PLATEAU が無い場所。地形 = 地理院の標高タイル、建物なし)。display・params を確かめる",
           "datasets": [], "location": {"query": a.keyword, "title": title, "lat": round(lat, 5), "lon": round(lon, 5)},
           "landmarks": [{"name": disp, "lat": round(lat, 5), "lon": round(lon, 5)}],
           "plan": a.name + "_cut_plan.json", "params": {k: v for k, v in json.loads(json.dumps(DEFAULT_PARAMS)).items() if k != "zero"}}      # zero は書かない(標高タイルの陸の既定 GSI_ZERO)
    if a.sector is not None:
        cfg["sector"] = a.sector
    path = config_path(a.name)
    save_config(path, cfg)
    ensure_gsi_dem_credit()
    print("作った: %s\n次: python3 tools/city.py %s coverage → plan(地図で帯を置く。地図は、検索した場所の付近で開く)→ doctor → all" % (path, a.name))
    print("  建物は無い(標高タイルの陸)。標高の元データ(DEM5A など)は、場所で違う。doctor で、中心の層を調べる")


def ensure_gsi_dem_credit():
    """Add the elevation-tile credit to CREDITS.md once (JP: CREDITS.md に、標高タイルの出典が無ければ足す)."""
    path = os.path.join(REPO, "CREDITS.md")
    text = open(path, encoding="utf-8").read() if os.path.exists(path) else ""
    if "標高タイル" in text:
        return
    block = ("\n## 標高タイルの地形\n\n一部の地形(PLATEAU の無い場所)は、地理院タイル(標高タイル)(国土地理院)を加工して作成しました。\n"
             "https://maps.gsi.go.jp/development/ichiran.html\n")
    marker = "\n## 建物と地形"
    i = text.find(marker)
    text = text[:i] + block + text[i:] if i >= 0 else text.rstrip("\n") + "\n" + block
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)
    print("  CREDITS.md に標高タイルの出典を足した")


COMMANDS = {
    "status": do_status, "doctor": do_doctor, "coverage": do_coverage, "plan": do_plan, "terrain": do_terrain, "strip": do_strip,
    "bldg": do_bldg, "photo": do_photo, "lod2-map": do_lod2_map, "lod2": do_lod2, "install": do_install, "check": do_check, "all": do_all,
    "course": do_course, "airport": do_airport, "gacha": do_gacha, "suggest": do_suggest, "add": do_add, "remove": do_remove, "lod2-scan": do_lod2_scan,
    "purge": do_purge, "restore": do_restore,
}


def ensure_credit(display, code, romaji, year):
    """Append the PLATEAU credit line to CREDITS.md if missing (JP: CREDITS.md に出典の行が無ければ、PLATEAU の一覧の末尾へ足す)."""
    path = os.path.join(REPO, "CREDITS.md")
    url = "https://www.geospatial.jp/ckan/dataset/plateau-%s-%s-%s" % (code, romaji, year)
    lines = open(path, encoding="utf-8").read().split("\n") if os.path.exists(path) else []
    if any(url in ln for ln in lines):
        return
    last = max([i for i, ln in enumerate(lines) if ln.startswith("- ") and "geospatial.jp/ckan/dataset/plateau-" in ln] or [-1])
    if last < 0:
        print("  CREDITS.md に PLATEAU の一覧が見つからない。手で足す: - %s(%s年度) %s" % (display, year, url))
        return
    lines.insert(last + 1, "- %s(%s年度) %s" % (display, year, url))
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines))
    print("  CREDITS.md に行を足した: %s(%s 年度)(利用条件は、データセットのページで確かめる)" % (display, year))


def save_config(path, raw):
    """Write a config atomically so that an interruption never leaves an empty file (JP: 設定を、一時ファイル経由で書く。途中で止まっても、空のファイルを残さない)."""
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(raw, f, ensure_ascii=False, indent=1)
        f.write("\n")
    os.replace(tmp, path)


def city_display(name):
    """Return the display name of a city from its config, or '' (JP: 設定から、都市の日本語名。無ければ空)."""
    try:
        with open(config_path(name), encoding="utf-8") as f:
            return json.load(f).get("display", "")
    except (OSError, ValueError):
        return ""


def print_assignments():
    """Print the current assignment of the sectors 0 / 2 / 4 (JP: セクタ 0・2・4 の、いまの割り当てを表示する)."""
    cur = city_slots.slots()
    print("セクタの割り当て(ゲームが読む枠 = user://terrain/):")
    for sec in city_slots.LAND_SECTORS:
        items = cur.get(sec, [])
        if not items:
            print("  セクタ %d  (空)" % sec)
        for n, d, marker in items:
            kind = {"symlink": "リンク", "copy": "コピー"}.get(marker.get("mode"), "?") if marker else "旧い実フォルダ(ライブラリに未移行。city_slots.py migrate)"
            print("  セクタ %d  %-12s %-10s %s  %.0f MB%s" % (sec, n, city_display(n), kind, city_slots.tree_size(d) / 1e6, "   ← 重複" if len(items) > 1 else ""))


def do_slots():
    """Show the current assignment (JP: いまのセクタの割り当てを表示する)."""
    print_assignments()


def do_list():
    """List the cities that were created (configs), with progress, library and assignment (JP: 作成済みの都市の一覧。読み取りだけ)."""
    names = sorted(os.path.splitext(f)[0] for f in os.listdir(CITIES) if f.endswith(".json")) if os.path.isdir(CITIES) else []
    if not names:
        print("都市の設定が無い(python3 tools/city.py init <識別子> <検索語> で作る)")
        return
    lib = city_slots.library()
    cur = city_slots.slots()
    where = {n: sec for sec, items in cur.items() for n, _, _ in items}
    mark = {"done": "○", "stale": "△", "todo": "-"}
    print("作成済みの都市(設定 %d 件。進み: ○済 △古い -未)\n" % len(names))
    for n in names:
        try:
            c = City(n)
        except CityError as e:
            print("%-12s (設定エラー: %s)\n" % (n, str(e).splitlines()[0]))
            continue
        used = " + ".join(d["display"] for d in c.cfg["datasets"])
        if c.cfg.get("legacy_pipeline"):
            prog = "(旧い経路で作成。city.py では再生成できない。記録用)"
        else:
            prog = " ".join("%s%s" % (s, mark[c.state(s)]) for s in ("terrain", "strip", "bldg", "photo", "lod2", "install"))
            if c.purged:
                prog += "  [生の GML は削除済み。再取得: restore]"
        entry = lib.get(n)
        lib_s = ("有 %.0f MB%s" % (city_slots.tree_size(entry[0]) / 1e6, "(セクタ未割り当てで作成)" if entry[1].get("sector_unassigned") else "")) if entry else "無(install で入れる)"
        asg = "セクタ %s" % where[n] if n in where else "未割り当て"
        print("%-12s %s%s\n  進み: %s\n  ライブラリ: %s / 割り当て: %s" % (n, c.cfg["display"], "" if used == c.cfg["display"] else "(使う市: %s)" % used, prog, lib_s, asg))
        print()
    print_assignments()
    print("\n割り当て: python3 tools/city.py assign 0=<都市> 2=<都市> 4=<都市>(軽い処理。ゲームを終了してから)")


def parse_assign_items(items):
    """Parse ['0=kurashiki', '4=hamamatsu'] or ['hamamatsu', '4'] into [(sector, city)] (JP: assign の引数を、[(セクタ, 都市)] にする)."""
    pairs = []
    if len(items) == 2 and "=" not in items[0] and "=" not in items[1]:
        items = ["%s=%s" % (items[1], items[0])]
    for it in items:
        sec, _, name = it.partition("=")
        if not name or not sec.isdigit():
            raise CityError("assign の指定は <セクタ>=<都市>(例: 0=kurashiki 2=okutama 4=hamamatsu)、または <都市> <セクタ>: %r" % it)
        pairs.append((int(sec), name))
    return pairs


def do_assign(argv):
    """Assign created cities to the sectors 0 / 2 / 4 (light: links and meta.json only) (JP: 作成済みの都市を、セクタへ割り当てる。先に全部を検査してから実行する)."""
    copy = "--copy" in argv
    force = "--force" in argv
    items = [a for a in argv if not a.startswith("--")]
    if not items:
        raise CityError("使い方: python3 tools/city.py assign 0=kurashiki 2=okutama 4=hamamatsu(まとめて)/ assign <都市> <セクタ>(1 つ)\n"
                        "  一覧: python3 tools/city.py list / いまの割り当て: python3 tools/city.py slots")
    pairs = parse_assign_items(items)
    secs = [s for s, _ in pairs]
    names = [n for _, n in pairs]
    bad = [s for s in secs if s not in city_slots.LAND_SECTORS]
    if bad:
        raise CityError("セクタは 0 / 2 / 4: %s" % bad)
    if len(set(secs)) != len(secs) or len(set(names)) != len(names):
        raise CityError("同じセクタ、または同じ都市が、複数ある: %s" % " ".join("%d=%s" % p for p in pairs))
    try:
        city_slots.require_stopped(force)
        for sec, name in pairs:                                  # 先に、全部を検査する(1 つでも駄目なら、何も変えない)
            city_slots.prepare_use(name, sec)
        done = []
        try:
            for sec, name in pairs:
                city_slots.cmd_use(name, sec, copy, force)
                done.append("%d=%s" % (sec, name))
        except OSError as e:                                    # 検査のあとの、実行中の失敗(ディスク・権限など)。ここまでに適用した分を知らせる
            raise CityError("割り当ての途中で失敗した: %s\n  ここまでに適用した分: %s\n  いまの状態: python3 tools/city.py slots" % (e, " ".join(done) or "なし"))
    except city_slots.SlotError as e:
        raise CityError(str(e))
    print()
    print_assignments()
    notes = []
    if 0 in secs:
        notes.append("セクタ 0 は、部屋・家のある陸。屋内の建物(home.cfg の building)は、その都市の表の行を指す必要がある(pick_home.py で選び直す)")
    if 2 in secs:
        notes.append("セクタ 2 は、仮のエアレースのコース(120°・奥多摩の地形を前提)がある。別の都市を置くと、地形にめり込むことがある")
    for n in notes:
        print("注意: " + n)


def do_unassign(argv):
    """Take a city (or the city of a sector) out of the slots (JP: 都市(またはセクタの都市)を、枠から外す。ライブラリには残る)."""
    force = "--force" in argv
    items = [a for a in argv if not a.startswith("--")]
    if not items:
        raise CityError("使い方: python3 tools/city.py unassign <都市|セクタ>(ライブラリには残る)")
    cur = city_slots.slots()
    try:
        for it in items:
            if it.isdigit():
                found = [n for n, _, _ in cur.get(int(it), [])]
                if not found:
                    raise CityError("セクタ %s は空" % it)
                for n in found:
                    city_slots.cmd_unuse(n, force)
            else:
                city_slots.cmd_unuse(it, force)
    except city_slots.SlotError as e:
        raise CityError(str(e))
    print()
    print_assignments()


QUICKSTART = """city.py の簡単な使い方(詳しくは --help と SPECS/city-pipeline.md)。例: 岡山市

  順番: init(設定を作る)→ plan(地図で範囲を決める)→ 以降は機械的。迷ったら: python3 tools/city.py <識別子> status

  python3 tools/city.py catalog build                 初回だけ: 全国の PLATEAU の索引(約 3 分)
  python3 tools/city.py init okayama 岡山              設定を作る: init <識別子> <検索語>。候補の番号が出る
  python3 tools/city.py init okayama 岡山 --pick 1     番号を選ぶ(tools/plateau/cities/okayama.json ができる)
  python3 tools/city.py okayama doctor                事前検査(形式・量)
  python3 tools/city.py okayama coverage              データの範囲
  python3 tools/city.py okayama plan                  地図で帯を決める(「保存して終了」/「保存せずに中断」)
  python3 tools/city.py okayama suggest               帯にかかる都市(隣の市)を探す → add 33202 で足す
  python3 tools/city.py okayama all                   terrain → strip → bldg → photo → install → check
  python3 tools/city.py list / slots                  作成済みの都市の一覧 / セクタの割り当て
  python3 tools/city.py assign 4=okayama              セクタ 4 へ割り当てる(軽い。ゲームを終了してから)。まとめて: assign 0=<都市> 2=<都市> 4=<都市>

  識別子 = 内部で使う名前(半角の英小文字で始まり、英小文字・数字・_ だけ)。検索語 = 日本語の市名(PLATEAU が無い市は 0 件)。
"""


def main(argv=None):
    """Command line entry point (JP: コマンドラインの入口)."""
    paths.console_safe()
    argv = list(sys.argv[1:] if argv is None else argv)
    if not argv:
        print(QUICKSTART)
        return 0
    if argv[0] in ("-h", "--help"):
        print(__doc__)
        return 0
    try:
        if argv[0] == "init":
            do_init(argv[1:])
            return 0
        if argv[0] == "catalog":
            do_catalog(argv[1:])
            return 0
        if argv[0] == "list":
            do_list()
            return 0
        if argv[0] == "slots":
            do_slots()
            return 0
        if argv[0] == "gacha-import":
            if len(argv) != 4:
                raise CityError("使い方: python3 tools/city.py gacha-import <名前> <map.geojson> <height.png>(ワールドガチャで書き出した、同じ生成の 2 ファイル)")
            run([tool("gacha/gacha.py"), "import"] + [os.path.abspath(os.path.expanduser(a)) if i else a for i, a in enumerate(argv[1:])])
            return 0
        if argv[0] == "assign":
            do_assign(argv[1:])
            return 0
        if argv[0] == "unassign":
            do_unassign(argv[1:])
            return 0
        ap = argparse.ArgumentParser(prog="city.py", add_help=False)
        ap.add_argument("name")
        ap.add_argument("command", choices=sorted(COMMANDS))
        ap.add_argument("rest", nargs="*", help="add: 検索語またはコード")
        ap.add_argument("--year", type=int, help="add: 年度")
        ap.add_argument("--dem", choices=("std", "lod3", "any", "none"), help="add: 地形の種類")
        ap.add_argument("--no-bldg", action="store_true", help="add: 建物を取らない")
        ap.add_argument("--pick", type=int, help="add: 候補の番号")
        ap.add_argument("--add", action="store_true", help="suggest: 候補をすべて足す(--yes が要る)")
        ap.add_argument("--yes", action="store_true", help="suggest --add の確認")
        ap.add_argument("--force", action="store_true", help="入力が変わっていなくても再実行する")
        ap.add_argument("--name", dest="gacha_name", help="gacha: 新しい陸の名前の後ろ(<都市>_gacha_<名前>)。省くと g1, g2, …(未使用の番号)。既存の計画の名前なら、それを開く")
        ap.add_argument("--pull", action="store_true", help="course: ライブラリの course.json(ゲーム内のコース作成モードが書く)を、plans/<都市>_course.json へ書き戻す")
        ap.add_argument("--no-serve", action="store_true", help="plan / lod2-map: 地図を配らず、HTML を作るだけ")
        ap.add_argument("--no-browser", action="store_true", help="plan / lod2-map: ブラウザを自動で開かない")
        ap.add_argument("--port", type=int, default=0, help="plan / lod2-map: 配るポート(既定: 空いている所)")
        ap.add_argument("--samples", type=int, default=2, help="doctor: 建物 GML の標本の数(名前順に等間隔。既定 2)")
        args = ap.parse_args(argv)
        COMMANDS[args.command](City(args.name), args)
        return 0
    except CityAborted as e:
        print("中断: %s" % e, file=sys.stderr)
        return 2
    except CityError as e:
        print("エラー: %s" % e, file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        print("\n中断した(各段階は、続きから再開できる)", file=sys.stderr)
        return 130


if __name__ == "__main__":
    sys.exit(main())
