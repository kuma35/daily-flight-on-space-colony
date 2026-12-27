#!/usr/bin/env python3
"""Import an optional aircraft model (zip from Sketchfab) into user://models/<name>/.

JP: 追加の機体の外観モデルを、AI を介さず機械的に取り込む(2026-11-30)。
  - 元の zip は、user が公式の入手先からダウンロードして `user://model_sources/<id>/` に置く(リポジトリに入れない)。
  - 取り込み手順は `data/aircraft/models/<id>.json`(題名・作者・ライセンス・zip の sha256・対応表)。
  - やること: zip の sha256 を照合 → 安全なメンバーだけを展開(絶対パス・`..`・想定外の拡張子は捨てる)→
    `data/aircraft/rigs/<rig>` を rig.json に写す → ライセンス表示を credit.txt に書く。
  - 版の違う zip(sha256 が違う)は、止まる(--force で続ける。部品名が違うと対応表が合わない)。

使い方:
    python3 tools/models/import_model.py f4ej                 取り込む
    python3 tools/models/import_model.py f4ej --zip 元.zip    zip を指定する
    python3 tools/models/import_model.py --list               取り込める機体と、状態
    python3 tools/models/import_model.py --self-test
標準ライブラリだけ。user:// は、Godot のユーザーデータのフォルダ(`tools/plateau/paths.py` と同じ決め方)。
"""
import argparse
import hashlib
import json
import os
import re
import shutil
import sys
import tempfile
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(ROOT, "tools", "plateau"))
import paths  # noqa: E402

ALLOWED_EXT = {".gltf", ".glb", ".bin", ".jpg", ".jpeg", ".png", ".webp", ".txt", ".ktx2"}
MANIFEST_DIR = os.path.join(ROOT, "data", "aircraft", "models")
RIG_DIR = os.path.join(ROOT, "data", "aircraft")
VEHICLE_DIR = os.path.join(ROOT, "data", "vehicles")          # ビークルの外観(配布の zip には、pack_release_data.py が入れる)


def sha256_file(path):
    """Return the sha256 hex digest of a file (JP: ファイルの sha256)."""
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def safe_members(zf):
    """Yield (member, relative_path) of the members that are safe to extract (JP: 安全なメンバーだけ)."""
    for m in zf.infolist():
        if m.is_dir():
            continue
        rel = m.filename.replace("\\", "/")
        parts = rel.split("/")
        if rel.startswith("/") or ".." in parts or any(p.startswith(".") or ":" in p for p in parts):
            print("  捨てる(不正なパス): %s" % m.filename)
            continue
        if os.path.splitext(rel)[1].lower() not in ALLOWED_EXT:
            print("  捨てる(想定外の拡張子): %s" % m.filename)
            continue
        yield m, rel


def credit_text(man):
    """Return the credit text (JP: 作者の表示。CC BY の条件)."""
    return ('This work is based on "%s" (%s) by %s licensed under %s.\n'
            % (man["title"], man["source_url"], man["author"], man["license"]))


def import_model(model_id, zip_path=None, out_root=None, force=False, manifest_dir=MANIFEST_DIR, rig_dir=RIG_DIR,
                 sources_root=None):
    """Import one model; return the destination folder (JP: 取り込む。失敗は SystemExit)."""
    man_path = os.path.join(manifest_dir, model_id + ".json")
    vehicle_man = os.path.join(VEHICLE_DIR, "models", model_id + ".json")
    if manifest_dir == MANIFEST_DIR and not os.path.isfile(man_path) and os.path.isfile(vehicle_man):
        man_path, rig_dir = vehicle_man, VEHICLE_DIR
    if not os.path.isfile(man_path):
        raise SystemExit("取り込み手順が無い: %s" % man_path)
    with open(man_path, encoding="utf-8") as fh:
        man = json.load(fh)
    user = paths.user_dir()
    if zip_path is None:
        src_dir = os.path.join(sources_root or os.path.join(user, "model_sources"), model_id)
        zips = sorted(f for f in os.listdir(src_dir) if f.lower().endswith(".zip")) if os.path.isdir(src_dir) else []
        if not zips:
            raise SystemExit("元の zip が無い。%s からダウンロードして、%s に置く(または --zip)。" % (man["source_url"], src_dir))
        zip_path = os.path.join(src_dir, zips[0])
    got = sha256_file(zip_path)
    if got != man["zip_sha256"]:
        msg = "zip の sha256 が違う(版が違う可能性。対応表の部品名が合わないかもしれない)\n  期待 %s\n  実際 %s" % (man["zip_sha256"], got)
        if not force:
            raise SystemExit(msg + "\n  続けるには --force")
        print("警告: " + msg)
    if not re.fullmatch(r"[A-Za-z0-9_]+", str(man.get("dest", ""))):
        raise SystemExit("dest は、英数字と _ だけ(置き場所の外を消さないため): %r" % man.get("dest"))
    dest = os.path.join(out_root or os.path.join(user, "models"), man["dest"])
    tmp = tempfile.mkdtemp(prefix=".import_", dir=os.path.dirname(dest) if os.path.isdir(os.path.dirname(dest)) else None)
    try:
        n = 0
        with zipfile.ZipFile(zip_path) as zf:
            for m, rel in safe_members(zf):
                target = os.path.join(tmp, rel)
                os.makedirs(os.path.dirname(target), exist_ok=True)
                with zf.open(m) as src, open(target, "wb") as dst:
                    shutil.copyfileobj(src, dst)
                n += 1
        if not any(f in os.listdir(tmp) for f in ("scene.gltf", "scene.glb", "model.glb", "model.gltf")):
            raise SystemExit("zip の中に scene.gltf(または model.glb)が無い")
        shutil.copyfile(os.path.join(rig_dir, man["rig"]), os.path.join(tmp, "rig.json"))
        with open(os.path.join(tmp, "credit.txt"), "w", encoding="utf-8") as fh:
            fh.write(credit_text(man))
        if os.path.isdir(dest):
            shutil.rmtree(dest)
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        shutil.move(tmp, dest)
        tmp = None
    finally:
        if tmp and os.path.isdir(tmp):
            shutil.rmtree(tmp)
    print("取り込んだ: %s(%d ファイル)" % (dest, n))
    return dest


def list_models():
    """Print the importable models and their state (JP: 取り込める機体の一覧と、状態)."""
    user = paths.user_dir()
    dirs = [MANIFEST_DIR, os.path.join(VEHICLE_DIR, "models")]
    for path in [os.path.join(d, f) for d in dirs for f in sorted(os.listdir(d)) if f.endswith(".json")]:
        man = json.load(open(path, encoding="utf-8"))
        src = os.path.join(user, "model_sources", man["id"])
        has_zip = os.path.isdir(src) and any(x.lower().endswith(".zip") for x in os.listdir(src))
        done = os.path.isdir(os.path.join(user, "models", man["dest"]))
        print("%-8s 取り込み済み=%s  元の zip=%s  %s(%s)" % (man["id"], "はい" if done else "いいえ", "あり" if has_zip else "なし", man["title"], man["license"]))


def self_test():
    """Run a synthetic round trip (JP: 合成の zip で、取り込み・不正なパスの除外・sha256 の不一致を確かめる)."""
    with tempfile.TemporaryDirectory() as td:
        zp = os.path.join(td, "m.zip")
        with zipfile.ZipFile(zp, "w") as zf:
            zf.writestr("scene.gltf", "{}")
            zf.writestr("scene.bin", "x")
            zf.writestr("textures/a.jpeg", "x")
            zf.writestr("../evil.gltf", "x")
            zf.writestr("run.sh", "x")
        mdir = os.path.join(td, "manifests")
        os.makedirs(mdir)
        os.makedirs(os.path.join(td, "rigs"))
        with open(os.path.join(td, "rigs", "r.json"), "w") as fh:
            fh.write('{"yaw_deg": 0}')
        man = {"id": "t", "dest": "t", "title": "T", "author": "A", "source_url": "u", "license": "CC-BY-4.0",
               "zip_sha256": sha256_file(zp), "rig": "rigs/r.json"}
        json.dump(man, open(os.path.join(mdir, "t.json"), "w"))
        out = os.path.join(td, "models")
        dest = import_model("t", zp, out, manifest_dir=mdir, rig_dir=td)
        names = sorted(os.path.relpath(os.path.join(r, f), dest) for r, _, fs in os.walk(dest) for f in fs)
        assert names == ["credit.txt", "rig.json", "scene.bin", "scene.gltf", "textures/a.jpeg"], names
        assert not os.path.exists(os.path.join(td, "evil.gltf")) and not os.path.exists(os.path.join(out, "evil.gltf"))
        man["zip_sha256"] = "0" * 64
        json.dump(man, open(os.path.join(mdir, "t.json"), "w"))
        try:
            import_model("t", zp, out, manifest_dir=mdir, rig_dir=td)
        except SystemExit as e:
            assert "sha256" in str(e)
        else:
            raise AssertionError("sha256 の不一致で止まらなかった")
        import_model("t", zp, out, force=True, manifest_dir=mdir, rig_dir=td)
    print("自己検査: OK")


def main():
    """CLI entry (JP: 引数の処理)."""
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("id", nargs="?")
    ap.add_argument("--zip")
    ap.add_argument("--force", action="store_true")
    ap.add_argument("--list", action="store_true")
    ap.add_argument("--self-test", action="store_true")
    a = ap.parse_args()
    if a.self_test:
        self_test()
    elif a.list:
        list_models()
    elif a.id:
        import_model(a.id, a.zip, force=a.force)
    else:
        ap.print_help()


if __name__ == "__main__":
    main()
