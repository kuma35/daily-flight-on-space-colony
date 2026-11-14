"""Switch the terrain data variant of a land (e.g. plane vs cylinder) that the game reads.

JP: 場所(陸)の地形データの**版**(例: 倉敷の plane = 平面、cylinder = 円筒に沿わせる)を、ゲームが読む
`user://terrain/<地形名>/` へ切り替える。地形(起伏)の貼り付け方は場所ごとに決める(SPECS/terrain-design.md)ので、
比較して決めるときに使う。版は `user://terrain_variants/<地形名>_<版の名前>/` に置く(Godot は `user://terrain/` だけを読む)。

  注意(2026-11-14): `tools/city_slots.py` で置いた都市(`.from_library` がある枠)は、ライブラリへのリンク。`use` はリンクの先(ライブラリ)へは書かず、
  その枠を、版の実フォルダに置き換える(以後は、旧い実フォルダ扱い。ライブラリへ戻すなら `city_slots.py migrate --yes --replace-library`)。
  都市の切り替えは `city_slots.py`、同じ都市の版の切り替えは、このツール。
  使い方(Godot のユーザーデータ = ~/.local/share/godot/app_userdata/Daily Flight on Space Colony/。環境変数 FLIGHT_USERDATA で変えられる):
    python3 -I tools/terrain_variant.py list
    python3 -I tools/terrain_variant.py save <地形名> <版の名前>         今ゲームが読んでいる `terrain/<地形名>/` を版として保存
    python3 -I tools/terrain_variant.py add <地形名> <版の名前> <帯> <建物の表> <lod2> [<写真付きの帯>]
                                                                        作った帯(strip_pieces.py の出力)・建物の表(bldg_to_strip.py)・
                                                                        LOD2(lod2_to_strip.py の出力)から、版を作る(無ければ省く)
    python3 -I tools/terrain_variant.py set-lod2 <地形名> <版の名前> <lod2 のフォルダ>
                                                                        版の `lod2/` を、作り直した LOD2 に置き換える(その後 `use` で反映する)
    python3 -I tools/terrain_variant.py use <地形名> <版の名前> [--force]  版を `terrain/<地形名>/` へ切り替える(Godot は終了しておく)

`use` は、今の `terrain/<地形名>/` が、保存した版のどれとも一致しない(版として保存していない)ときは、中身が失われるので止まる
(先に `save` する。`--force` で、そのまま上書き)。一致は、地形のファイル(meta.json・height.f32・flags.u8・buildings.f32・
buildings.json・photo.webp)で見る(`lod2/` は、作り直しで変わるので、見ない)。入れ替えは、新しい版を `<地形名>.new` へ
コピーしてから、名前を替える(途中で失敗しても、元の `terrain/<地形名>/` が残る)。元の中身は、成功したあとに消す。

**屋内の建物(`user://home.cfg` の `building` = buildings.f32 の行番号)**は、版ごとに行番号が違う(建物の表が違うため)。
`use` は、元の通し番号(buildings.f32 の列 7。版によらない)で対応づけて、`home.cfg` の `building` を付け替える(`home.cfg.bak` に退避)。
対応する建物が、切り替え先の表に無いときは、警告して、付け替えない。
`user://` は、利用者のデータ(リポジトリの外)。PLATEAU 由来のデータなので、リポジトリへ入れない。
"""
import hashlib
import os
import re
import shutil
import subprocess
import sys

import numpy as np

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "plateau"))
import paths  # noqa: E402

UD = paths.user_dir()          # 環境変数 FLIGHT_USERDATA で差し替えられる(既定は Godot のユーザーデータ)
TERRAIN = os.path.join(UD, "terrain")
VARIANTS = os.path.join(UD, "terrain_variants")
HOME_CFG = os.path.join(UD, "home.cfg")
STRIDE = 9
FILES = ["meta.json", "height.f32", "flags.u8", "buildings.f32", "buildings.json", "photo.webp"]


def table(d):
    """Return the building table (rows x 9) of a terrain folder, or None."""
    p = os.path.join(d, "buildings.f32")
    return np.fromfile(p, dtype="<f4").reshape(-1, STRIDE) if os.path.exists(p) else None


def copy_set(src, dst):
    """Copy the terrain files (and lod2/) of src into an empty dst."""
    os.makedirs(dst, exist_ok=True)
    for f in FILES:
        if os.path.exists(os.path.join(src, f)):
            shutil.copy2(os.path.join(src, f), os.path.join(dst, f))
    if os.path.isdir(os.path.join(src, "lod2")):
        shutil.copytree(os.path.join(src, "lod2"), os.path.join(dst, "lod2"))


NAME_RE = re.compile(r"^[A-Za-z0-9_]+$")
FINGERPRINT_FILES = ["meta.json", "height.f32", "flags.u8", "buildings.f32", "buildings.json", "photo.webp"]


def check_names(*names):
    """Exit unless every name is a plain identifier (JP: 地形名・版の名前は、英数字と _ だけ)."""
    for n in names:
        if not NAME_RE.match(n):
            sys.exit("名前は、英数字と _ だけ: %r" % n)


def godot_running():
    """Return True if a Godot game/editor process is running (JP: Godot が動いているか)."""
    # JP: コマンドラインの先頭が Godot の実行ファイルのときだけ(シェルの引数に文字列が含まれるだけでは、一致させない)
    r = subprocess.run(["pgrep", "-f", r"^([^ ]*/)?(Godot_v4[^ ]*|godot4)( |$)"], capture_output=True, text=True)
    return bool(r.stdout.split())


def fingerprint(d):
    """Return a hash of the terrain files of a folder (lod2/ is not included)."""
    h = hashlib.sha1()
    for f in FINGERPRINT_FILES:
        p = os.path.join(d, f)
        if os.path.exists(p):
            h.update(f.encode())
            with open(p, "rb") as fh:
                for chunk in iter(lambda: fh.read(1 << 20), b""):
                    h.update(chunk)
    return h.hexdigest()


def read_home():
    """Return (terrain, building) of home.cfg [home], or None."""
    if not os.path.exists(HOME_CFG):
        return None
    section, terrain, building = "", "", -1
    for line in open(HOME_CFG, encoding="utf-8").read().splitlines():
        t = line.strip()
        if t.startswith("[") and t.endswith("]"):
            section = t[1:-1]
        elif section == "home" and "=" in t:
            k, v = [x.strip() for x in t.split("=", 1)]
            if k == "terrain":
                terrain = v.strip('"')
            elif k == "building":
                building = int(v)
    return (terrain, building) if terrain else None


def write_home_building(row):
    """Rewrite building= of the [home] section only (atomic; the first backup is kept).

    JP: `home.cfg` の [home] の building だけを書き換える(一時ファイルに書いて置き換える)。元の内容は、`home.cfg.bak`
    (すでにあれば `.bak.1`、`.bak.2` …)に退避する(最初の状態を上書きしない)。
    """
    bak, n = HOME_CFG + ".bak", 0
    while os.path.exists(bak):
        n += 1
        bak = "%s.bak.%d" % (HOME_CFG, n)
    shutil.copy2(HOME_CFG, bak)
    out, section = [], ""
    for line in open(HOME_CFG, encoding="utf-8").read().splitlines():
        t = line.strip()
        if t.startswith("[") and t.endswith("]"):
            section = t[1:-1]
        if section == "home" and t.startswith("building") and "=" in t and t.split("=", 1)[0].strip() == "building":
            line = "building=%d" % row
        out.append(line)
    tmp = HOME_CFG + ".tmp"
    open(tmp, "w", encoding="utf-8").write("\n".join(out) + "\n")
    os.replace(tmp, HOME_CFG)
    return bak


def use(land, name, force=False):
    """Switch terrain/<land>/ to the variant (JP: 版へ切り替える)."""
    check_names(land, name)
    src = os.path.join(VARIANTS, "%s_%s" % (land, name))
    if not os.path.isdir(src):
        sys.exit("版が無い: %s" % src)
    if godot_running():
        sys.exit("Godot が動いている。終了してから実行する")
    dst = os.path.join(TERRAIN, land)
    old = table(dst)
    new = table(src)
    # 今の中身が、保存した版のどれとも違うなら、上書きすると失われる
    if os.path.isdir(dst) and not force:
        fp = fingerprint(dst)
        saved = [d for d in (os.listdir(VARIANTS) if os.path.isdir(VARIANTS) else []) if d.startswith(land + "_")
                 and os.path.isdir(os.path.join(VARIANTS, d)) and fingerprint(os.path.join(VARIANTS, d)) == fp]
        if not saved:
            sys.exit("今の terrain/%s/ は、保存した版のどれとも一致しない(上書きすると、中身が失われる)。先に `save %s <版の名前>` する"
                     "(そのまま上書きするなら --force)" % (land, land))
    # 屋内の建物の付け替え(元の通し番号で対応づける)
    home = read_home()
    new_row = None
    if home and home[0] == land and old is not None and new is not None and 0 <= home[1] < len(old):
        sidx = old[home[1], 7]
        hits = np.nonzero(new[:, 7] == sidx)[0]
        if len(hits):
            new_row = int(hits[0])
            print("屋内の建物: 行 %d(通し番号 %d)→ 切り替え先の行 %d(段差 %.1f m。部屋が収まる目安は 1.5 m 以下)" % (home[1], sidx, new_row, new[new_row, 8]))
        elif not force:
            sys.exit("屋内の建物(行 %d、通し番号 %d)が、切り替え先の表にない。切り替えると、home.cfg が別の建物を指す。"
                     "止める(そのまま切り替えるなら --force。その後 pick_home.py で選び直す)" % (home[1], sidx))
        else:
            print("警告: 屋内の建物が、切り替え先の表にない(--force)。home.cfg は付け替えない。pick_home.py で選び直す")
    # 新しい版を、横へコピーしてから、名前を替える(途中で失敗しても、元が残る)
    tmp_new, tmp_old = dst + ".new", dst + ".old"
    for t in (tmp_new, tmp_old):
        if os.path.exists(t):
            sys.exit("前回の作業の残りがある。確かめてから、手で消す: %s" % t)
    copy_set(src, tmp_new)
    if os.path.isdir(dst):
        os.rename(dst, tmp_old)
    os.rename(tmp_new, dst)
    shutil.rmtree(tmp_old, ignore_errors=True)
    print("切り替えた: terrain/%s ← %s_%s" % (land, land, name))
    if new_row is not None and new_row != home[1]:
        bak = write_home_building(new_row)
        print("home.cfg の building を %d → %d に付け替えた(元は %s)" % (home[1], new_row, os.path.basename(bak)))


def main():
    """Command line entry point."""
    a = sys.argv[1:]
    if not a:
        sys.exit(__doc__)
    if a[0] == "list":
        for d in sorted(os.listdir(VARIANTS)) if os.path.isdir(VARIANTS) else []:
            t = table(os.path.join(VARIANTS, d))
            print(d, "建物 %d 棟" % (0 if t is None else len(t)), "lod2 あり" if os.path.isdir(os.path.join(VARIANTS, d, "lod2")) else "")
    elif a[0] == "save" and len(a) == 3:
        check_names(a[1], a[2])
        dst = os.path.join(VARIANTS, "%s_%s" % (a[1], a[2]))
        if os.path.exists(dst):
            sys.exit("版が、すでにある: %s" % dst)
        copy_set(os.path.join(TERRAIN, a[1]), dst)
        print("保存した:", dst)
    elif a[0] == "add" and len(a) in (6, 7):
        land, name, strip, bs, lod2 = a[1:6]
        check_names(land, name)
        dst = os.path.join(VARIANTS, "%s_%s" % (land, name))
        if os.path.exists(dst):
            sys.exit("版が、すでにある: %s" % dst)
        os.makedirs(dst)
        for f in ("meta.json", "height.f32", "flags.u8", "photo.webp"):
            shutil.copy2(os.path.join(os.path.expanduser(a[6] if len(a) == 7 and f == "photo.webp" else strip), f), os.path.join(dst, f))
        for f in ("buildings.f32", "buildings.json"):
            shutil.copy2(os.path.join(os.path.expanduser(bs), f), os.path.join(dst, f))
        if os.path.isdir(os.path.expanduser(lod2)):
            shutil.copytree(os.path.expanduser(lod2), os.path.join(dst, "lod2"))
        print("版を作った:", dst)
    elif a[0] == "set-lod2" and len(a) == 4:
        check_names(a[1], a[2])
        d = os.path.join(VARIANTS, "%s_%s" % (a[1], a[2]))
        if not os.path.isdir(d):
            sys.exit("版が無い: %s" % d)
        if not os.path.exists(os.path.join(os.path.expanduser(a[3]), "lod2.json")):
            sys.exit("lod2.json が無い: %s" % a[3])
        shutil.rmtree(os.path.join(d, "lod2"), ignore_errors=True)
        shutil.copytree(os.path.expanduser(a[3]), os.path.join(d, "lod2"))
        print("版の lod2/ を置き換えた:", d, "(反映するには `use %s %s`)" % (a[1], a[2]))
    elif a[0] == "use" and len(a) in (3, 4) and (len(a) == 3 or a[3] == "--force"):
        use(a[1], a[2], force=len(a) == 4)
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
