#!/usr/bin/env python3
"""Silence Godot's "different UV maps for ... and base color textures" glTF warnings.

JP: glTF の材質で、法線・金属/粗さ・遮蔽・発光のテクスチャの texCoord がベースカラーと違うと、
Godot は「ベースカラーの UV だけ使い、法線の UV は無視する」と警告する
(読み込みのたびに出る。2026-12-10)。Godot は元から法線の UV を無視して
いるので、法線の texCoord をベースカラーに合わせても、見た目は変わらない。
そうして、警告の原因を取り除く。

使い方(標準ライブラリだけ。venv は不要):
  python3 tools/models/fix_gltf_uv.py            # 一覧(書き換えない)
  python3 tools/models/fix_gltf_uv.py --apply    # 書き換える
  python3 tools/models/fix_gltf_uv.py --apply spad13 k_f16   # 名前を指定

対象: user://models/<名前>/scene.gltf(と .glb)。書き換える前に、
同じ場所へ `<元の名前>.orig` を控える(すでにあれば、上書きしない)。
元に戻すときは、.orig を元の名前に戻す。
"""
import glob
import json
import os
import shutil
import struct
import sys

MODELS = os.path.expanduser("~/.local/share/godot/app_userdata/Daily Flight on Space Colony/models")


def load(path):
    """Return (json dict, glb tail bytes or None)."""
    if path.endswith(".glb"):
        b = open(path, "rb").read()
        n = struct.unpack("<I", b[12:16])[0]
        return json.loads(b[20:20 + n]), (b[:12], b[20 + n:])
    return json.load(open(path, encoding="utf-8")), None


def save(path, j, glb):
    if glb is None:
        with open(path, "w", encoding="utf-8") as f:
            json.dump(j, f, ensure_ascii=False, indent=2)
        return
    head, tail = glb
    data = json.dumps(j, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    data += b" " * (-len(data) % 4)                      # JSON チャンクは 4 バイト境界
    body = struct.pack("<II", len(data), 0x4E4F534A) + data + tail
    total = 12 + len(body)
    with open(path, "wb") as f:
        f.write(head[:8] + struct.pack("<I", total) + body)


def fix(j):
    """Set the texCoord of the other textures to baseColorTexture's. Return the fixed texture count."""
    n = 0
    for m in j.get("materials", []):
        pbr = m.get("pbrMetallicRoughness", {})
        base = pbr.get("baseColorTexture")
        if base is None:
            continue
        want = base.get("texCoord", 0)
        for t in (m.get("normalTexture"), pbr.get("metallicRoughnessTexture"), m.get("occlusionTexture"), m.get("emissiveTexture")):
            if t is not None and t.get("texCoord", 0) != want:
                if want == 0:
                    t.pop("texCoord", None)
                else:
                    t["texCoord"] = want
                n += 1
    return n


def main():
    args = sys.argv[1:]
    apply = "--apply" in args
    names = [a for a in args if not a.startswith("--")]
    files = sorted(glob.glob(os.path.join(MODELS, "*", "*.gltf")) + glob.glob(os.path.join(MODELS, "*", "*.glb")))
    for path in files:
        name = os.path.basename(os.path.dirname(path))
        if names and name not in names:
            continue
        j, glb = load(path)
        n = fix(j)
        print("%-10s %-14s 不一致のテクスチャ %d" % (name, os.path.basename(path), n))
        if n and apply:
            if not os.path.exists(path + ".orig"):
                shutil.copy2(path, path + ".orig")
            save(path, j, glb)
            print("  → 書き換えた(控え: %s.orig)" % os.path.basename(path))
    if not apply:
        print("(書き換えていない。--apply で書き換える)")


if __name__ == "__main__":
    main()
