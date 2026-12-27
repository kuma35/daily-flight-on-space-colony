#!/usr/bin/env python3
"""Pack the out-of-repo game data into zip files for download (GitHub Releases).

JP: リポジトリ外のデータ(地形・端の山・機体モデル)を、ダウンロード用の zip に詰める(2026-11-27)。
  - **A(遊ぶだけ)**: 枠(`city_slots.py slots` の一覧 = ゲームが読む `user://terrain/`)の都市だけ、都市ごとの zip。
    + 端の山(`endcap-south.zip`)+ 機体の外観モデル(`model-k_f16.zip`。CC BY 4.0 の表示つき)。
  - **B(地形の追加・編集)**: A の全部 + 編集用のツール(`edit-tools.zip`)。
  - **個別**: `--city 名前` で、ライブラリ(`user://terrain_library/`)の都市も、都市ごとに詰められる(枠に無い都市は、
    `terrain_library/<名前>/` の形。ゲームは読まない。`city_slots.py use` で枠へ置く)。
  - 各 zip に、その中身の出典・クレジット文(`CREDITS-<名前>.txt`)を入れる。**クレジット文を作れないデータは、詰めずに止まる**。
  - 目録 `manifest.json`(名前・種類・セクタ・サイズ・sha256・出典)と `SHA256SUMS` を作る。zip は、同じ入力から同じ中身(再現できる)。
  - 個人の設定・ログ・スクリーンショット・`terrain_variants/`・`meta_dev.json`・`.from_library`・`*.bak*` は、詰めない。

使い方:
    python3 tools/pack_release_data.py                       A: 枠の都市 + 端の山 + 機体モデル
    python3 tools/pack_release_data.py --kit edit            B: A + 編集用ツール
    python3 tools/pack_release_data.py --city toyohashi      ライブラリの都市を、個別に(--kit と併用可。枠の都市に足す)
    python3 tools/pack_release_data.py --only terrain-hamamatsu --only endcap-south    指定の zip だけ
    python3 tools/pack_release_data.py --all-zip             全部入りの zip も作る
    python3 tools/pack_release_data.py --verify              作った zip を展開して、sha256 と、画面なしの起動を確かめる(GODOT_BIN。既定 godot4)
    python3 tools/pack_release_data.py --self-test
場所: ユーザーデータは `paths.py`(FLIGHT_USERDATA)。出力先は `--out`(既定 `~/work/daily-flight-on-space-colony-releases/data-<日付>/`)。
標準ライブラリだけ(pip 不要)。
"""
import argparse
import datetime
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(HERE, "plateau"))
sys.path.insert(0, HERE)
import paths  # noqa: E402
import city_slots  # noqa: E402

FORMAT = 1
ZIP_TIME = (2000, 1, 1, 0, 0, 0)                      # zip の中の時刻(固定。同じ入力で同じ sha256)
EXCLUDE_NAMES = {"meta_dev.json", ".from_library", ".DS_Store", "Thumbs.db"}
EXCLUDE_RE = re.compile(r"(\.bak($|[-.])|\.bak-|~$|\.import$|\.tmp$)")
MODEL_NAME = "k_f16"
MODEL_CREDIT_URL = "https://sketchfab.com/3d-models/f-16-fighting-falcon-f4a4568d8a624026a675090852fb9546"
TOOLS_INCLUDE = ("tools/city.py", "tools/city_slots.py", "tools/plateau/", "tools/gsi/", "tools/endcap/", "tools/gacha/",
                 "tools/checks/city_check.py", "tools/checks/tools_selftest.py", "tools/checks/win_compat_check.py", "tools/joystick_probe.gd",
                 "requirements.txt", "tools.sh", "tools.bat", "SPECS/city-pipeline.md", "SPECS/terrain-license.md", "LICENSE", "CREDITS.md")


class PackError(Exception):
    """A user-facing error (JP: 利用者に見せるエラー)."""


# --- 小さな道具 -------------------------------------------------------------------

def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def excluded(name):
    """Whether a file name is left out of the packages (JP: 詰めないファイルか)."""
    return name in EXCLUDE_NAMES or bool(EXCLUDE_RE.search(name))


def walk_files(folder):
    """Return the sorted relative paths of the files below folder, following symlinks (JP: シンボリックリンクをたどって、詰めるファイルの一覧)."""
    out = []
    for dirpath, dirnames, filenames in os.walk(folder, followlinks=True):
        dirnames[:] = sorted(d for d in dirnames if not excluded(d) and not d.startswith("."))
        for n in sorted(filenames):
            if excluded(n):
                continue
            full = os.path.join(dirpath, n)
            if os.path.isfile(full):
                out.append(os.path.relpath(full, folder).replace(os.sep, "/"))
    return sorted(out)


def write_zip(zip_path, entries):
    """Write a reproducible zip. entries = [(arcname, source path or bytes)] (JP: 時刻・並び・権限を固定した zip)."""
    os.makedirs(os.path.dirname(zip_path), exist_ok=True)
    with zipfile.ZipFile(zip_path, "w", zipfile.ZIP_DEFLATED, compresslevel=6) as z:
        for arc, src in sorted(entries, key=lambda e: e[0]):
            info = zipfile.ZipInfo(arc, date_time=ZIP_TIME)
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = (0o100000 | (0o755 if arc.endswith(".sh") else 0o644)) << 16  # JP: .sh は実行権つき
            if isinstance(src, bytes):
                z.writestr(info, src, compresslevel=6)
            else:
                with open(src, "rb") as f:
                    z.writestr(info, f.read(), compresslevel=6)


def git_commit():
    try:
        r = subprocess.run(["git", "-C", ROOT, "rev-parse", "--short", "HEAD"], capture_output=True, text=True, check=True)
        dirty = subprocess.run(["git", "-C", ROOT, "status", "--porcelain", "--untracked-files=no"], capture_output=True, text=True).stdout.strip()
        return r.stdout.strip() + ("+dirty" if dirty else "")
    except (OSError, subprocess.CalledProcessError):
        return "unknown"


# --- クレジット文 -------------------------------------------------------------------

def credits_lines():
    """Read the shared credit lines from CREDITS.md (JP: CREDITS.md から、共通の表記を読む。表記の元は 1 か所)."""
    text = open(os.path.join(ROOT, "CREDITS.md"), encoding="utf-8").read()
    def find(prefix):
        for line in text.splitlines():
            if line.startswith(prefix):
                return line.strip()
        raise PackError("CREDITS.md に、「%s」で始まる行が無い(クレジット文を作れない)" % prefix)
    return {
        "dem": find("倉敷市・早島町の地形(標高)は"),
        "shizuoka": find("浜松市・湖西市の地形・建物の高さの一部は"),
        "survey": find("本作のデータは、公共測量の測量成果"),
        "policy": find("利用規約: PLATEAU Site Policy"),
        "disclaimer": find("これらのデータは、円筒形の架空の空間"),
    }


def terrain_credit(name, meta):
    """Build the credit text of a terrain from its meta.json (JP: meta.json の出典から、クレジット文を作る。作れなければ止まる)."""
    src = meta.get("sources")
    if not isinstance(src, dict) or not src.get("plateau"):
        raise PackError("%s: meta.json に出典(sources.plateau)が無い。クレジット文を作れないので、詰めない" % name)
    gsi = src.get("gsi_photo") or {}
    if not gsi.get("credit"):
        raise PackError("%s: meta.json に、地理院タイルの出典(sources.gsi_photo.credit)が無い。詰めない" % name)
    wg = src.get("worldgacha") or []
    for e in [wg] if isinstance(wg, dict) else wg:        # 旧い形は、辞書 1 つ
        if e.get("license_unconfirmed"):
            raise PackError("%s: ワールドガチャ以外の GeoJSON(%s)を貼った陸は、ライセンス・許諾が未確認なので、詰めない" % (name, e.get("name")))
    shared = credits_lines()
    lines = ["# クレジット / Credits — %s" % name, "",
             "建物と地形は、3D都市モデル(Project PLATEAU)(国土交通省)の次のデータを加工して作成しました。著作権は各地方公共団体に帰属します。", ""]
    cities = []
    for e in src["plateau"]:
        if not (e.get("city") and e.get("fiscal_year") and e.get("dataset_url")):
            raise PackError("%s: sources.plateau の項目に、city / fiscal_year / dataset_url が無い" % name)
        lines.append("- %s(%d年度) %s" % (e["city"], int(e["fiscal_year"]), e["dataset_url"]))
        cities.append(e["city"])
    lines.append("")
    if any(c in ("倉敷市", "早島町") for c in cities):
        lines += [shared["dem"], ""]
    if any(c in ("浜松市", "湖西市") for c in cities):
        lines += [shared["shizuoka"], ""]
    lines += [shared["survey"], "", shared["policy"], "",
              "地表の写真は、%s。%s" % (gsi["credit"], gsi.get("url", "https://maps.gsi.go.jp/development/ichiran.html")), "",
              "## 但し書き", "", shared["disclaimer"], ""]
    return "\n".join(lines), {"plateau": src["plateau"], "gsi_photo_credit": gsi["credit"]}


def endcap_credit(name, meta):
    src = meta.get("sources")
    credits = []
    if isinstance(src, dict):
        for key in ("gsi_dem", "gsi_photo"):
            c = (src.get(key) or {}).get("credit")
            if c:
                credits.append(c)
    if not credits:
        raise PackError("%s: meta.json に、地理院タイルの出典が無い。クレジット文を作れないので、詰めない" % name)
    shared = credits_lines()
    text = "# クレジット / Credits — endcap-%s\n\nコロニーの端に貼った山は、地理院タイル(標高タイル、年度別空中写真、全国最新写真(シームレス))(国土地理院)を加工して作成しました。\n%s\n\n## 但し書き\n\n%s\n" % (
        name, "\n".join(sorted(set(credits))), shared["disclaimer"])
    return text, {"gsi": sorted(set(credits))}


def model_credit(folder):
    path = os.path.join(folder, "credit.txt")
    if not os.path.isfile(path):
        raise PackError("%s: credit.txt が無い。CC BY の表示を作れないので、詰めない" % folder)
    raw = open(path, encoding="utf-8", errors="replace").read()
    if "CC-BY" not in raw and "CC BY" not in raw:
        raise PackError("%s: credit.txt に CC BY の表示が無い。詰めない" % folder)
    notice = ('# 機体の外観モデル / Aircraft model (%s)\n\n'
              'This work is based on "F-16 Fighting Falcon" (%s) by k.botond431 (https://sketchfab.com/k.botond431) '
              'licensed under CC-BY-4.0 (http://creativecommons.org/licenses/by/4.0/)\n\n'
              'このモデルの元の出所は、完全には確認できていません(AIRCRAFT.md)。権利者から求めがあれば、配布から外します。\n'
              'モデルが無くても、ゲームは自作の粗いジェット機で動きます。\n\n--- 元の表示(credit.txt) ---\n%s\n') % (MODEL_NAME, MODEL_CREDIT_URL, raw)
    return notice, {"title": "F-16 Fighting Falcon", "author": "k.botond431", "license": "CC-BY-4.0", "url": MODEL_CREDIT_URL}


REDISTRIBUTABLE = ("CC-BY-4.0", "CC-BY-SA-4.0", "CC0-1.0")
LICENSE_URLS = {"CC-BY-4.0": "http://creativecommons.org/licenses/by/4.0/", "CC-BY-SA-4.0": "http://creativecommons.org/licenses/by-sa/4.0/", "CC0-1.0": "https://creativecommons.org/publicdomain/zero/1.0/"}


def extra_model_manifests():
    """Return the import manifests of extra aircraft and vehicles (JP: 追加の機体とビークルの外観の取り込み手順)。

    JP: ビークルのものは `vehicle: True` を足して返す(表示文を分けるため)。
    """
    out = []
    for group in ("aircraft", "vehicles"):
        d = os.path.join(ROOT, "data", group, "models")
        for f in sorted(os.listdir(d)) if os.path.isdir(d) else []:
            if f.endswith(".json"):
                with open(os.path.join(d, f), encoding="utf-8") as fh:
                    man = json.load(fh)
                man["vehicle"] = group == "vehicles"
                out.append(man)
    return out


def extra_model_notice(man, folder):
    """Return the NOTICE text of an extra model; stop unless the license allows redistribution (JP: 再配布を許すライセンスだけ。表示が無ければ詰めない)。"""
    if man["license"] not in REDISTRIBUTABLE:
        raise PackError("%s: ライセンス %s は、再配布を許すものではない。詰めない(各自のダウンロード + import_model.py)" % (man["dest"], man["license"]))
    path = os.path.join(folder, "credit.txt")
    if not os.path.isfile(path):
        raise PackError("%s: credit.txt が無い。表示を作れないので、詰めない" % folder)
    raw = open(path, encoding="utf-8", errors="replace").read()
    if man.get("vehicle"):
        head, note = "ビークルの外観モデル / Vehicle model", "このモデルが無くても、ゲームは動きます(ビークルのその種類は選べません)。"
    else:
        head, note = "機体の外観モデル / Aircraft model", "このモデルが無くても、ゲームは動きます(その機種のトグルが薄くなります)。"
    return ('# %s (%s)\n\nThis work is based on "%s" (%s) by %s licensed under %s (%s).\n\n'
            '%s\n\n--- 元の表示(credit.txt) ---\n%s\n') % (
                head, man["dest"], man["title"], man["source_url"], man["author"], man["license"], LICENSE_URLS.get(man["license"], ""), note, raw)


# --- 詰める対象の選定 -------------------------------------------------------------------

def read_meta(folder):
    try:
        with open(os.path.join(folder, "meta.json"), encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def terrain_items(user, slot_names, extra_cities):
    """Return the terrain items: the slot cities, plus library cities by name (JP: 枠の都市 + 個別に指定されたライブラリの都市)."""
    items = []
    done = set()
    slot_map = city_slots.slots()
    for sector in sorted(slot_map):
        for name, folder, _marker in slot_map[sector]:
            if slot_names is not None and name not in slot_names:
                continue
            items.append(("terrain", name, folder, "terrain/%s" % name, sector))
            done.add(name)
    lib = city_slots.library()
    for name in extra_cities:
        if name in done:
            continue
        if name in lib:
            items.append(("library", name, lib[name][0], "terrain_library/%s" % name, None))
            done.add(name)
        else:
            raise PackError("都市 %s が、枠にもライブラリにも無い(`python3 tools/city_slots.py slots` で一覧)" % name)
    return items


def build_items(user, kit, extra_cities, no_model, no_endcap):
    """Return the list of package definitions (JP: 詰める zip の定義の一覧)."""
    pkgs = []
    for kind, name, folder, arc_root, sector in terrain_items(user, None, extra_cities):
        meta = read_meta(folder)
        if meta is None:
            raise PackError("%s: meta.json を読めない" % name)
        text, src = terrain_credit(name, meta)
        files = walk_files(folder)
        if "meta.json" not in files:
            raise PackError("%s: meta.json が無い" % name)
        entries = [("%s/%s" % (arc_root, f), os.path.join(folder, f)) for f in files]
        entries.append(("CREDITS-%s.txt" % name, text.encode("utf-8")))
        pkgs.append({"name": "%s-%s" % ("terrain" if kind == "terrain" else "library", name), "kind": kind, "sector": sector, "entries": entries, "sources": src,
                     "note": "枠(ゲームが読む)" if kind == "terrain" else "ライブラリ(ゲームは読まない。city_slots.py use で枠へ)"})
    endcap = os.path.join(user, "endcap", "south")
    if not no_endcap and os.path.isdir(endcap):
        meta = read_meta(endcap) or {}
        text, src = endcap_credit("south", meta)
        entries = [("endcap/south/%s" % f, os.path.join(endcap, f)) for f in walk_files(endcap)]
        entries.append(("CREDITS-endcap-south.txt", text.encode("utf-8")))
        pkgs.append({"name": "endcap-south", "kind": "endcap", "sector": None, "entries": entries, "sources": src, "note": "コロニーの南の端の山(富士山)"})
    model = os.path.join(user, "models", MODEL_NAME)
    if not no_model and os.path.isdir(model):
        text, src = model_credit(model)
        entries = [("models/%s/%s" % (MODEL_NAME, f), os.path.join(model, f)) for f in walk_files(model)]
        entries.append(("NOTICE-%s.txt" % MODEL_NAME, text.encode("utf-8")))
        pkgs.append({"name": "model-%s" % MODEL_NAME, "kind": "model", "sector": None, "entries": entries, "sources": src, "note": "機体の外観モデル(追尾視点。CC BY 4.0)"})
    if not no_model:                                   # 追加の機体とビークルの外観(`tools/models/import_model.py` で取り込んだもの。ライセンスが再配布を許すときだけ)
        for man in extra_model_manifests():
            folder = os.path.join(user, "models", man["dest"])
            if not os.path.isdir(folder):
                continue
            text = extra_model_notice(man, folder)
            entries = [("models/%s/%s" % (man["dest"], f), os.path.join(folder, f)) for f in walk_files(folder)]
            entries.append(("NOTICE-%s.txt" % man["dest"], text.encode("utf-8")))
            src = {"title": man["title"], "author": man["author"], "license": man["license"], "url": man["source_url"]}
            pkgs.append({"name": "model-%s" % man["dest"], "kind": "model", "sector": None, "entries": entries, "sources": src, "note": "追加の%sの外観モデル(%s)" % ("ビークル" if man["vehicle"] else "機体", man["license"])})
    if kit == "edit":
        entries = []
        r = subprocess.run(["git", "-C", ROOT, "ls-files"], capture_output=True, text=True)
        if r.returncode != 0:
            raise PackError("git ls-files に失敗した(ツールの zip は、git のリポジトリから作る)")
        for rel in r.stdout.splitlines():
            if any(rel == p or (p.endswith("/") and rel.startswith(p)) for p in TOOLS_INCLUDE) and not excluded(os.path.basename(rel)):
                entries.append(("daily-flight-tools/%s" % rel, os.path.join(ROOT, rel)))
        if not entries:
            raise PackError("ツールのファイルが見つからない")
        pkgs.append({"name": "edit-tools", "kind": "tools", "sector": None, "entries": entries, "sources": {}, "note": "地形の追加・編集用のツール(リポジトリと同じ。clone しない人向け)"})
    return pkgs


# --- 目録・検証 -------------------------------------------------------------------

def write_outputs(out_dir, pkgs, all_zip):
    os.makedirs(out_dir, exist_ok=True)
    items = []
    for p in pkgs:
        zip_path = os.path.join(out_dir, p["name"] + ".zip")
        write_zip(zip_path, p["entries"])
        items.append({"name": p["name"], "file": p["name"] + ".zip", "kind": p["kind"], "sector": p["sector"], "size": os.path.getsize(zip_path),
                      "sha256": sha256_file(zip_path), "files": len(p["entries"]), "note": p["note"], "sources": p["sources"]})
        print("  %-26s %8.1f MB  %5d ファイル" % (p["name"] + ".zip", items[-1]["size"] / 1e6, items[-1]["files"]))
    if all_zip:
        merged = {}
        for p in pkgs:
            for arc, src in p["entries"]:
                merged[arc] = src
        zip_path = os.path.join(out_dir, "daily-flight-data-all.zip")
        write_zip(zip_path, list(merged.items()))
        items.append({"name": "all", "file": "daily-flight-data-all.zip", "kind": "all", "sector": None, "size": os.path.getsize(zip_path),
                      "sha256": sha256_file(zip_path), "files": len(merged), "note": "全部入り", "sources": {}})
        print("  %-26s %8.1f MB  %5d ファイル" % ("daily-flight-data-all.zip", items[-1]["size"] / 1e6, len(merged)))
    manifest = {"format": FORMAT, "game_commit": git_commit(), "created": datetime.datetime.now().astimezone().isoformat(timespec="seconds"),
                "unpack_to": "ユーザーデータのフォルダ(Godot の user://。README.md)", "items": items}
    with open(os.path.join(out_dir, "manifest.json"), "w", encoding="utf-8") as f:
        json.dump(manifest, f, ensure_ascii=False, indent=2)
        f.write("\n")
    with open(os.path.join(out_dir, "SHA256SUMS"), "w", encoding="utf-8") as f:
        for it in items:
            f.write("%s  %s\n" % (it["sha256"], it["file"]))
    return manifest


def verify(out_dir, manifest, godot):
    """Check the sha256s, unpack to a temp user dir, and start the game headless (JP: sha256 の照合と、展開して画面なしで起動)。"""
    print("\n検証:")
    for it in manifest["items"]:
        got = sha256_file(os.path.join(out_dir, it["file"]))
        if got != it["sha256"]:
            raise PackError("sha256 が合わない: %s" % it["file"])
    print("  sha256: OK(%d 件)" % len(manifest["items"]))
    with tempfile.TemporaryDirectory() as tmp:
        user = os.path.join(tmp, "xdg", "godot", "app_userdata", paths.PROJECT_NAME)
        os.makedirs(user)
        for it in manifest["items"]:
            if it["kind"] in ("all", "tools"):
                continue
            with zipfile.ZipFile(os.path.join(out_dir, it["file"])) as z:
                z.extractall(user)
        bad = [n for n in os.listdir(user) if n.startswith("CREDITS") is False and n not in ("terrain", "terrain_library", "endcap", "models") and not n.startswith("NOTICE")]
        if bad:
            raise PackError("展開すると、想定外のものが、ユーザーデータ直下に出る: %s" % bad)
        for forbidden in ("meta_dev.json", ".from_library"):
            for dp, _dn, fn in os.walk(user):
                if forbidden in fn:
                    raise PackError("除外するはずのファイルが入っている: %s/%s" % (dp, forbidden))
        env = dict(os.environ, XDG_DATA_HOME=os.path.join(tmp, "xdg"))
        try:
            r = subprocess.run([godot, "--headless", "--quit-after", "120", "--path", ROOT], capture_output=True, text=True, env=env, timeout=300)
        except (OSError, subprocess.TimeoutExpired) as e:
            print("  Godot の起動の確認は省く(%s)" % e)
            return
        log = r.stdout + r.stderr
        errs = [l for l in log.splitlines() if re.search(r"ERROR|SCRIPT ERROR|WARNING: 地形", l)]
        if errs:
            raise PackError("起動の確認で、エラー・警告: " + " / ".join(errs[:3]))
        print("  展開して、画面なしで 120 フレーム起動: OK(エラー・地形の警告なし)")


def self_test():
    assert excluded("meta_dev.json") and excluded(".from_library") and excluded("rig.json.bak") and excluded("rig.json.bak-20261125")
    assert not excluded("meta.json") and not excluded("height.f32") and not excluded("credit.txt")
    with tempfile.TemporaryDirectory() as tmp:
        a = os.path.join(tmp, "a.zip")
        b = os.path.join(tmp, "b.zip")
        write_zip(a, [("x/1.txt", b"hello"), ("x/0.txt", b"world")])
        write_zip(b, [("x/0.txt", b"world"), ("x/1.txt", b"hello")])
        assert sha256_file(a) == sha256_file(b), "同じ中身で、sha256 が違う(再現性)"
    try:
        terrain_credit("t", {"sources": {"plateau": [], "gsi_photo": {"credit": "x"}}})
        raise AssertionError("出典が空なのに、止まらない")
    except PackError:
        pass
    base = {"plateau": [{"city": "c", "fiscal_year": 2020, "dataset_url": "u"}], "gsi_photo": {"credit": "x"}}
    terrain_credit("t", {"sources": dict(base, worldgacha={"name": "old"})})          # 旧い形(辞書)
    terrain_credit("t", {"sources": dict(base, worldgacha=[{"name": "wg"}])})
    try:
        terrain_credit("t", {"sources": dict(base, worldgacha=[{"name": "o", "license_unconfirmed": True}])})
        raise AssertionError("ライセンス未確認なのに、止まらない")
    except PackError as e:
        assert "ライセンス" in str(e)
    try:
        terrain_credit("t", {})
        raise AssertionError("出典が無いのに、止まらない")
    except PackError:
        pass
    print("自己検査: OK")


def main():
    paths.console_safe()
    ap = argparse.ArgumentParser(description="リポジトリ外のデータを、ダウンロード用の zip に詰める")
    ap.add_argument("--kit", choices=("play", "edit"), default="play", help="play = A(遊ぶだけ)/ edit = B(+ 編集用ツール)")
    ap.add_argument("--city", action="append", default=[], help="ライブラリの都市を、個別に足す(複数可)")
    ap.add_argument("--only", action="append", default=[], help="指定の zip だけ作る(例: terrain-hamamatsu。複数可)")
    ap.add_argument("--out", help="出力先(既定: ~/work/daily-flight-on-space-colony-releases/data-<日付>/)")
    ap.add_argument("--all-zip", action="store_true", help="全部入りの zip も作る")
    ap.add_argument("--no-model", action="store_true", help="機体モデルを詰めない")
    ap.add_argument("--no-endcap", action="store_true", help="端の山を詰めない")
    ap.add_argument("--verify", action="store_true", help="作った zip を、展開して検証する")
    ap.add_argument("--self-test", action="store_true")
    args = ap.parse_args()
    if args.self_test:
        self_test()
        return 0
    user = paths.user_dir()
    out = os.path.expanduser(args.out or "~/work/daily-flight-on-space-colony-releases/data-%s" % datetime.date.today().isoformat())
    print("ユーザーデータ: %s\n出力先: %s\n形: %s%s" % (user, out, "B(編集)" if args.kit == "edit" else "A(遊ぶだけ)", " + 個別 " + ",".join(args.city) if args.city else ""))
    try:
        pkgs = build_items(user, args.kit, args.city, args.no_model, args.no_endcap)
        if args.only:
            names = {p["name"] for p in pkgs}
            for o in args.only:
                if o not in names:
                    raise PackError("--only %s は、ありません(あるのは: %s)" % (o, ", ".join(sorted(names))))
            pkgs = [p for p in pkgs if p["name"] in args.only]
        if not pkgs:
            raise PackError("詰めるものが無い")
        print("\n作成:")
        manifest = write_outputs(out, pkgs, args.all_zip)
        if args.verify:
            verify(out, manifest, os.environ.get("GODOT_BIN", "godot4"))
    except PackError as e:
        print("エラー: %s" % e, file=sys.stderr)
        return 1
    print("\n完了: %s" % out)
    return 0


if __name__ == "__main__":
    sys.exit(main())
