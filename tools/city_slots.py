#!/usr/bin/env python3
"""Choose which city is on which land sector: the library (stored cities) and the slots (cities in use).

JP: どの都市を、どの陸のセクタ(0・2・4)に置くかを選ぶ(2026-11-14)。
  - ライブラリ `user://terrain_library/<都市>/`: しまってある都市(`city.py <都市> install` が入れる。**元のデータ。消さない**)。
  - 枠 `user://terrain/<都市>/`: **ゲームが読む場所**(使用中。`meta.json` の `sector` で、セクタが決まる)。ゲーム・検査は、これまでどおり、ここだけを読む。
  `use` は、ライブラリの都市を、枠へ「置く」: ファイルは、ライブラリへのシンボリックリンク(既定。ディスクを増やさない)か、コピー(`--copy`)。
  `meta.json` だけは、置くセクタを書いた**実ファイル**にする(地形の高さ・建物・写真は、セクタの中心からの角度で持つので、同じデータを別のセクタへ置ける)。
  同じセクタに別の都市が置かれていれば、その都市は枠から外す(ライブラリにあれば、消えない)。

使い方(ゲームを終了してから実行する):
    python3 tools/city_slots.py slots                        枠(セクタごと)と、ライブラリの一覧
    python3 tools/city_slots.py use <都市> [--sector N] [--copy]   ライブラリの都市を、枠へ置く(N を省くと、データが作られたときのセクタ)
    python3 tools/city_slots.py unuse <都市>                 枠から外す(ライブラリは残る)
    python3 tools/city_slots.py migrate [--yes] [--replace-library]   今の `user://terrain/` の実フォルダ(旧い形)を、ライブラリへ移す(--yes で実行。無ければ、見せるだけ。
        ライブラリに中身の違う同名があるとき、今の実フォルダを正とするなら --replace-library)
    (どのコマンドも、Godot が動いていると止まる。無視するなら --force)
    python3 tools/city_slots.py --self-test

場所: ユーザーデータは `paths.py`(環境変数 FLIGHT_USERDATA)。移行前の実フォルダは、`<データ置き場>/backup/` へ退避する。
"""
import datetime
import json
import os
import re
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "plateau"))
import paths  # noqa: E402

NAME_RE = re.compile(r"^(?=.{1,32}$)[a-z][a-z0-9]*(?:[_-][a-z0-9]+)*$")   # 都市の名前(フォルダ名に使うので、パスの文字・`__`・末尾の `_` は許さない。`-` は lite の zip の `airport-only`)
MARKER = ".from_library"
LAND_SECTORS = (0, 2, 4)


class SlotError(Exception):
    """A user-facing error (JP: 利用者に見せるエラー)."""


def check_name(name):
    """Refuse a city name that is not a plain folder name (JP: パスの文字を含む名前は断る)."""
    if not NAME_RE.match(name or ""):
        raise SlotError("都市の名前は、半角の英小文字で始まり、英小文字・数字・_・- だけ: %r" % name)


def godot_running():
    """Whether a Godot process is running (the game reads user://terrain) (JP: Godot が動いているか。ゲームが枠を読んでいる間は変えない)."""
    # プロセス名で探す(-i = 大文字小文字を区別しない。`godot4` も `Godot_v4.7.1-stable_linux.x86_64` も)。コマンド行(-f)では探さない
    # (パスに godot を含む別のプロセス、例 `.local/share/godot`、を、起動中と誤判定しないため)
    if sys.platform == "win32":                           # Windows には pgrep が無い。tasklist のイメージ名(CSV の 1 列目)で探す
        r = subprocess.run(["tasklist", "/FO", "CSV", "/NH"], capture_output=True, text=True, errors="replace")
        return any(line.lower().lstrip('"').startswith("godot") for line in r.stdout.splitlines())
    r = subprocess.run(["pgrep", "-i", "godot"], capture_output=True, text=True)  # win-ok: Linux / macOS だけ(上で Windows は分けた)
    mine = str(os.getpid())
    return any(line.strip() and line.strip() != mine for line in r.stdout.splitlines())


def require_stopped(force=False):
    """Stop when Godot is running (JP: Godot が動いていたら止める。--force で無視)."""
    if not force and godot_running():
        raise SlotError("Godot が動いている。終了してから実行する(無視するなら --force)")


def dirs():
    """Return (slots dir, library dir, backup dir) (JP: 枠・ライブラリ・退避の置き場)."""
    ud = paths.user_dir()
    return os.path.join(ud, "terrain"), os.path.join(ud, "terrain_library"), os.path.join(paths.data_root(), "backup")


def read_meta(folder):
    """Read meta.json of a terrain folder, or None (JP: 地形フォルダの meta.json。無ければ None)."""
    try:
        with open(os.path.join(folder, "meta.json"), encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def tree_size(folder):
    """Total size of the files under a folder, following symlinks (JP: フォルダの下のファイルの合計の大きさ。リンクをたどる)."""
    total = 0
    for root, _, files in os.walk(folder, followlinks=True):
        for f in files:
            try:
                total += os.path.getsize(os.path.join(root, f))
            except OSError:
                pass
    return total


def same_tree(a, b):
    """Whether two folders have the same files with the same sizes (JP: 2 つのフォルダが、同じファイル・同じ大きさか)."""
    def listing(base):
        out = {}
        for root, _, files in os.walk(base, followlinks=True):
            for f in files:
                p = os.path.join(root, f)
                out[os.path.relpath(p, base)] = os.path.getsize(p)
        return out
    return listing(a) == listing(b)


def slots():
    """Return {sector: (name, folder, marker or None)} of the cities in use (JP: 枠にある都市)."""
    slot_dir, _, _ = dirs()
    out = {}
    if os.path.isdir(slot_dir):
        for n in sorted(os.listdir(slot_dir)):
            d = os.path.join(slot_dir, n)
            m = read_meta(d)
            if m is None or n.startswith("."):
                continue
            marker = None
            try:
                with open(os.path.join(d, MARKER), encoding="utf-8") as f:
                    marker = json.load(f)
            except (OSError, ValueError):
                pass
            out.setdefault(int(m.get("sector", -1)), []).append((n, d, marker))
    return out


def library():
    """Return {name: (folder, meta)} of the stored cities (JP: ライブラリの都市)."""
    _, lib, _ = dirs()
    out = {}
    if os.path.isdir(lib):
        for n in sorted(os.listdir(lib)):
            m = read_meta(os.path.join(lib, n))
            if m is not None and ".bak-" not in n:
                out[n] = (os.path.join(lib, n), m)
    return out


def cmd_slots():
    """Print the slots and the library (JP: 枠とライブラリの一覧を出す)."""
    slot_dir, lib_dir, _ = dirs()
    print("枠(ゲームが読む)   %s\nライブラリ(元)     %s\n" % (slot_dir, lib_dir))
    cur = slots()
    for sec in LAND_SECTORS:
        items = cur.get(sec, [])
        if not items:
            print("  セクタ %d  (空)" % sec)
        for n, d, marker in items:
            kind = "ライブラリから(%s)" % marker.get("mode", "?") if marker else "旧い実フォルダ(ライブラリに未移行。migrate)"
            print("  セクタ %d  %-12s %s  %.0f MB%s" % (sec, n, kind, tree_size(d) / 1e6, "   ← 重複(同じセクタに複数)" if len(items) > 1 else ""))
    other = {s: v for s, v in cur.items() if s not in LAND_SECTORS}
    for s, v in other.items():
        print("  セクタ %s(陸ではない) %s" % (s, [x[0] for x in v]))
    print("\nライブラリ:")
    lib = library()
    if not lib:
        print("  (空。city.py <都市> install で入れる。または migrate)")
    for n, (d, m) in lib.items():
        used = [s for s, v in cur.items() for x in v if x[0] == n]
        print("  %-12s 作られたセクタ %s  %.0f MB  %s" % (n, "未割り当て" if m.get("sector_unassigned") else m.get("sector"), tree_size(d) / 1e6, "使用中(セクタ %s)" % used[0] if used else ""))


def remove_slot(name):
    """Remove a city folder made by `use` from the slots (never a real legacy folder) (JP: `use` で作った枠のフォルダを外す。旧い実フォルダは消さない)."""
    slot_dir, _, _ = dirs()
    d = os.path.join(slot_dir, name)
    if not os.path.isdir(d):
        return
    if not os.path.exists(os.path.join(d, MARKER)):
        raise SlotError("%s は、ライブラリから置いたものではない旧い実フォルダ。先に migrate(退避してから、ライブラリへ移す)" % d)
    shutil.rmtree(d)                                   # 中身は、ライブラリへのリンクと、meta.json だけ(リンクの先は消えない)


def meta_unassigned(folder):
    """Whether the library city was built without a sector (JP: ライブラリの都市が、セクタ未割り当てで作られたか)."""
    m = read_meta(folder)
    return bool(m and m.get("sector_unassigned"))


def prepare_use(name, sector=None):
    """Validate a `use` without changing anything; return (src, meta, built, sec, cur) (JP: `use` の検査だけ。何も変えない。`city.py assign` が、実行の前に、全部を検査するのに使う)."""
    check_name(name)
    slot_dir, lib_dir, _ = dirs()
    src = os.path.join(lib_dir, name)
    meta = read_meta(src)
    if meta is None:
        raise SlotError("ライブラリに %s が無い: %s\n  先に: python3 tools/city.py %s install(または migrate)" % (name, src, name))
    built = meta.get("sector")
    if sector is None and meta.get("sector_unassigned"):
        raise SlotError("%s は、セクタ未割り当ての都市(作成時にセクタを決めていない)。セクタを指定する: python3 tools/city_slots.py use %s --sector N(0 / 2 / 4)\n"
                        "  または: python3 tools/city.py assign %s <セクタ>" % (name, name, name))
    sec = int(meta.get("sector", -1)) if sector is None else int(sector)
    if sec not in LAND_SECTORS:
        raise SlotError("セクタ %s は陸ではない(0 / 2 / 4)" % sec)
    cur = slots()
    legacy = os.path.join(slot_dir, name)
    if os.path.isdir(legacy) and not os.path.exists(os.path.join(legacy, MARKER)):
        raise SlotError("枠に、旧い実フォルダ %s がある。先に: python3 tools/city_slots.py migrate --yes" % legacy)
    for n, d, marker in cur.get(sec, []):
        if n != name and marker is None:
            raise SlotError("セクタ %d に、旧い実フォルダ %s がある。先に: python3 tools/city_slots.py migrate --yes" % (sec, n))
    return src, meta, built, sec, cur


def cmd_use(name, sector=None, copy=False, force=False):
    """Put a library city into the slots (JP: ライブラリの都市を、枠へ置く。一時フォルダで作ってから置き換える = 途中で失敗しても、枠は元のまま)."""
    check_name(name)
    require_stopped(force)
    slot_dir, lib_dir, _ = dirs()
    src, meta, built, sec, cur = prepare_use(name, sector)
    os.makedirs(slot_dir, exist_ok=True)
    tmp = os.path.join(slot_dir, ".tmp_" + name)
    if os.path.exists(tmp):
        shutil.rmtree(tmp)
    os.makedirs(tmp)
    try:                                                    # まず、一時フォルダへ作る(失敗したら、一時フォルダを消して終わり。枠は変えていない)
        for f in sorted(os.listdir(src)):
            if f in ("meta.json", MARKER):
                continue
            s_, d_ = os.path.join(src, f), os.path.join(tmp, f)
            if copy:
                shutil.copytree(s_, d_) if os.path.isdir(s_) else shutil.copy2(s_, d_)
            else:
                try:
                    # 相対リンク(遊ぶ用のフォルダごと移しても、切れない)。tmp と置き先は同じ深さ
                    try:
                        target = os.path.relpath(os.path.realpath(s_), os.path.realpath(tmp))
                    except ValueError:                      # Windows で実体が別ドライブ(ジャンクションなど)だと、相対にできない
                        target = os.path.abspath(s_)
                    os.symlink(target, d_)  # win-ok: 失敗したらコピーへ
                except (OSError, NotImplementedError):      # Windows は、管理者か開発者モードでないと作れない。コピーに切り替える
                    if not copy:
                        print("  シンボリックリンクを作れないので、コピーに切り替える。注意: ゲームで編集したコース(course.json)は、枠のコピーにだけ書かれ、"
                              "ライブラリへ戻らない(次の use で消える)。Windows は、設定の開発者モードを入れるとリンクできる")
                    copy = True
                    shutil.copytree(s_, d_) if os.path.isdir(s_) else shutil.copy2(s_, d_)
        meta["sector"] = sec
        meta.pop("sector_unassigned", None)                  # 割り当てたので、未割り当ての印は外す(枠の meta.json だけ。ライブラリの元は、そのまま)
        with open(os.path.join(tmp, "meta.json"), "w", encoding="utf-8") as f:
            json.dump(meta, f, ensure_ascii=False, indent=1)
            f.write("\n")
        with open(os.path.join(tmp, MARKER), "w", encoding="utf-8") as f:
            json.dump({"city": name, "library": os.path.abspath(src), "mode": "copy" if copy else "symlink", "sector": sec, "built_sector": built,
                       "date": datetime.datetime.now().astimezone().isoformat(timespec="seconds")}, f, ensure_ascii=False)
    except BaseException:
        shutil.rmtree(tmp, ignore_errors=True)
        raise
    for n, d, marker in cur.get(sec, []):                   # 作れてから、同じセクタの別の都市を外し、自分の古い枠を置き換える
        if n != name:
            print("  セクタ %d の %s を、枠から外す(ライブラリには残る)" % (sec, n))
            remove_slot(n)
    remove_slot(name)
    dst = os.path.join(slot_dir, name)
    os.rename(tmp, dst)
    note = "" if (sec == built and not meta_unassigned(src)) else ("(セクタ未割り当てだった都市。meta.json の sector を書いた)" if meta_unassigned(src) else
                                                                  "(データが作られたセクタ %s とは別。meta.json の sector だけ書き換えた)" % built)
    print("セクタ %d に %s を置いた(%s)%s: %s" % (sec, name, "コピー" if copy else "リンク", note, dst))


def cmd_unuse(name, force=False):
    """Take a city out of the slots (JP: 枠から外す)."""
    check_name(name)
    require_stopped(force)
    if not os.path.isdir(os.path.join(dirs()[0], name)):
        print("枠に無い: %s(何も変えていない)" % name)
        return
    remove_slot(name)
    print("枠から外した: %s(ライブラリには残っている)" % name)


def cmd_migrate(apply, replace_library=False, force=False):
    """Move the legacy real folders of user://terrain/ into the library, then put them back as library links.

    JP: 旧い実フォルダを、ライブラリへ移す。ライブラリに中身の違う同名の都市があるときは、`replace_library` で、ライブラリの方を退避して、
    今の実フォルダ(例: terrain_variant.py で切り替えたもの)に置き換える。
    """
    require_stopped(force)
    slot_dir, lib_dir, backup_dir = dirs()
    legacy = []
    if os.path.isdir(slot_dir):
        for n in sorted(os.listdir(slot_dir)):
            d = os.path.join(slot_dir, n)
            if read_meta(d) is not None and not os.path.exists(os.path.join(d, MARKER)):
                legacy.append(n)
    if not legacy:
        print("旧い実フォルダは無い(移行するものなし)")
        return
    for n in legacy:                                         # 事前検査: 途中の `use` で断られると、枠から退避したままになるので、先に断る
        check_name(n)
    stamp = datetime.datetime.now().strftime("%Y%m%d")
    secs = {}
    for n in legacy:                                         # 事前検査: 同じセクタに旧い実フォルダが 2 つあると、途中で止まるので、先に断る
        secs.setdefault(read_meta(os.path.join(slot_dir, n)).get("sector"), []).append(n)
    dup = {k: v for k, v in secs.items() if len(v) > 1}
    if dup:
        raise SlotError("旧い実フォルダが、同じセクタに複数ある: %s(片方を手で退避してから)" % dup)
    for n in legacy:
        d = os.path.join(slot_dir, n)
        m = read_meta(d)
        dest = os.path.join(lib_dir, n)
        print("  %s(セクタ %s、%.0f MB)→ ライブラリ %s、元は退避 %s" % (n, m.get("sector"), tree_size(d) / 1e6, dest, os.path.join(backup_dir, "terrain_legacy_%s_%s" % (n, stamp))))
        if os.path.exists(dest) and not same_tree(d, dest) and not replace_library:
            raise SlotError("ライブラリに、中身の違う %s がすでにある: %s\n  今の実フォルダを正とするなら --replace-library(ライブラリの方を退避する)" % (n, dest))
    if not apply:
        print("\n(見ただけ。実行するには --yes。ゲームを終了してから)")
        return
    os.makedirs(lib_dir, exist_ok=True)
    os.makedirs(backup_dir, exist_ok=True)
    for n in legacy:
        d = os.path.join(slot_dir, n)
        dest = os.path.join(lib_dir, n)
        if os.path.exists(dest) and not same_tree(d, dest):
            old = os.path.join(backup_dir, "terrain_library_%s_%s_%s" % (n, stamp, datetime.datetime.now().strftime("%H%M%S")))
            shutil.move(dest, old)
            print("  ライブラリの元の %s を退避: %s" % (n, old))
        if not os.path.exists(dest):
            shutil.copytree(d, dest)
            if not same_tree(d, dest):
                shutil.rmtree(dest)
                raise SlotError("コピーが元と一致しない: %s(中止。元は触っていない)" % n)
        bk = os.path.join(backup_dir, "terrain_legacy_%s_%s" % (n, stamp))
        if os.path.exists(bk):
            bk += "_" + datetime.datetime.now().strftime("%H%M%S")
        shutil.move(d, bk)
        cmd_use(n)
    print("\n移行した。元の実フォルダは %s にある(問題なければ、あとで消してよい)" % backup_dir)


def self_test():
    """Self test on a temporary user data folder (JP: 一時フォルダで、置く・外す・移行を自己検査する)."""
    import contextlib
    import io
    import tempfile
    tmp = tempfile.mkdtemp()
    os.environ["FLIGHT_USERDATA"] = os.path.join(tmp, "ud")
    os.environ["FLIGHT_DATA"] = os.path.join(tmp, "data")
    fails = 0

    def check(msg, ok):
        nonlocal fails
        print(("  OK " if ok else "  NG ") + msg)
        fails += 0 if ok else 1

    def can_link():
        """Whether symlinks can be made here (JP: リンクを作れるか。Windows は管理者か開発者モードが要る)."""
        a, b = os.path.join(tmp, "_lnk_a"), os.path.join(tmp, "_lnk_b")
        open(a, "w", encoding="utf-8").close()
        try:
            os.symlink(a, b)  # win-ok: 失敗したら False
            return True
        except (OSError, NotImplementedError):
            return False

    def link_ok(path):
        """The path is a link (or a copy, where links cannot be made) (JP: リンク。リンクを作れない環境ではコピーでもよい)."""
        return os.path.islink(path) or not CAN_LINK

    CAN_LINK = can_link()
    slot_dir, lib_dir, _ = dirs()

    def make(base, name, sector, body=b"x" * 10):
        d = os.path.join(base, name)
        os.makedirs(os.path.join(d, "lod2"))
        with open(os.path.join(d, "meta.json"), "w", encoding="utf-8") as f:
            json.dump({"sector": sector, "axial_cells": 1, "angle_cells": 1}, f)
        with open(os.path.join(d, "height.f32"), "wb") as f:
            f.write(body)
        with open(os.path.join(d, "lod2", "lod2.json"), "w", encoding="utf-8") as f:
            f.write("{}")
    make(slot_dir, "a", 4)                                  # 旧い実フォルダ(セクタ 4)
    make(slot_dir, "b", 0)
    make(lib_dir, "c", 4, b"y" * 20)                        # ライブラリだけの都市(セクタ 4)
    try:
        cmd_use("c", force=True)
        check("旧い実フォルダがあるセクタへは、migrate の前に置けない", False)
    except SlotError:
        check("旧い実フォルダがあるセクタへは、migrate の前に置けない", True)
    cmd_migrate(False)
    check("--yes なしでは、何も変えない", not os.path.exists(os.path.join(lib_dir, "a")) and not os.path.islink(os.path.join(slot_dir, "a", "height.f32")))
    cmd_migrate(True, force=True)
    check("migrate: ライブラリへ入った", read_meta(os.path.join(lib_dir, "a")) is not None and read_meta(os.path.join(lib_dir, "b")) is not None)
    check("migrate: 枠はリンクの形になった(リンクを作れない環境ではコピー)", link_ok(os.path.join(slot_dir, "a", "height.f32")) and os.path.exists(os.path.join(slot_dir, "a", MARKER)))
    check("migrate: 枠から読める(リンクの先)", open(os.path.join(slot_dir, "a", "height.f32"), "rb").read() == b"x" * 10)
    check("migrate: 元の実フォルダを退避した", len(os.listdir(os.path.join(paths.data_root(), "backup"))) == 2)
    lnk = os.path.join(slot_dir, "a", "height.f32")
    check("migrate: リンクは相対(フォルダごと移せる)", not os.path.islink(lnk) or not os.path.isabs(os.readlink(lnk)))
    check("名前: lite の zip の airport-only を受け付ける", NAME_RE.match("airport-only") and not NAME_RE.match("a-") and not NAME_RE.match("a/b"))
    cmd_use("c", force=True)
    check("use: 同じセクタの a が、枠から外れた", not os.path.exists(os.path.join(slot_dir, "a")) and os.path.exists(os.path.join(slot_dir, "c")))
    check("use: ライブラリの a は残る", read_meta(os.path.join(lib_dir, "a")) is not None and os.path.exists(os.path.join(lib_dir, "a", "height.f32")))
    cmd_use("a", sector=2, force=True)
    check("use --sector: meta.json の sector だけ書き換わる", read_meta(os.path.join(slot_dir, "a"))["sector"] == 2 and read_meta(os.path.join(lib_dir, "a"))["sector"] == 4)
    check("use --sector: meta.json は実ファイル・ほかはリンク", not os.path.islink(os.path.join(slot_dir, "a", "meta.json")) and link_ok(os.path.join(slot_dir, "a", "height.f32")))
    cmd_use("a", copy=True, force=True)
    check("use --copy: 実ファイルになる", not os.path.islink(os.path.join(slot_dir, "a", "height.f32")) and read_meta(os.path.join(slot_dir, "a"))["sector"] == 4)
    _sym = os.symlink                                        # リンクを作れない環境(Windows の開発者モードなし)を、ここで再現する  # win-ok: 試験用に差し替える
    def _no_symlink(*a, **k):
        raise OSError("symlink を作れない(試験)")
    os.symlink = _no_symlink  # win-ok: 試験用に差し替える
    try:
        with contextlib.redirect_stdout(io.StringIO()) as _buf:
            cmd_use("a", force=True)
    finally:
        os.symlink = _sym  # win-ok: 元に戻す
    check("use: リンクを作れないときは、コピーに切り替わる(実ファイル・内容が同じ・警告が出る)",
          not os.path.islink(os.path.join(slot_dir, "a", "height.f32")) and open(os.path.join(slot_dir, "a", "height.f32"), "rb").read() == b"x" * 10
          and "コピーに切り替える" in _buf.getvalue() and json.load(open(os.path.join(slot_dir, "a", MARKER), encoding="utf-8"))["mode"] == "copy")
    check("use(同じ都市の置き直し)で、同じセクタの c は外れる", not os.path.exists(os.path.join(slot_dir, "c")))
    cmd_unuse("a", force=True)
    check("unuse: 枠から外れ、ライブラリは残る", not os.path.exists(os.path.join(slot_dir, "a")) and read_meta(os.path.join(lib_dir, "a")) is not None)
    try:
        cmd_use("nonexist", force=True)
        check("ライブラリに無い都市は、置けない", False)
    except SlotError:
        check("ライブラリに無い都市は、置けない", True)
    for bad in ("../x", "A", "a/b", ""):
        try:
            cmd_use(bad, force=True)
            check("不正な名前は断る: %r" % bad, False)
        except SlotError:
            check("不正な名前は断る: %r" % bad, True)
    # 途中で失敗しても、枠は元のまま(リンクを作れない状況: ライブラリの都市に、壊れた特殊なファイルは作れないので、置き場を読み取り専用にして試す)
    make(lib_dir, "d", 4, b"z" * 5)
    cmd_use("a", copy=True, force=True)
    can_lock = sys.platform != "win32" and os.geteuid() != 0     # win-ok: Windows は chmod で書込みを止められない。root は書けてしまうので、どちらも飛ばす
    if can_lock:
        os.chmod(slot_dir, 0o555)
    try:
        if not can_lock:                                          # 書込みを止められない環境(Windows・root)では、use d が成功して枠の a を外すので、実行しない
            print("  (書込みを止められない環境なので、この検査は飛ばす)")
            check("枠が書けないときは、エラーになる(この環境では飛ばした)", True)
        else:
            cmd_use("d", force=True)
            check("枠が書けないときは、エラーになる", False)
    except (SlotError, OSError, PermissionError):
        check("枠が書けないときは、エラーになる", True)
    finally:
        if can_lock:
            os.chmod(slot_dir, 0o755)
    check("失敗しても、枠の a は元のまま", read_meta(os.path.join(slot_dir, "a")) is not None and not [n for n in os.listdir(slot_dir) if n.startswith(".tmp_")] or not can_lock)
    # --replace-library: 今の実フォルダを正とする
    shutil.rmtree(os.path.join(slot_dir, "a"))
    make(slot_dir, "a", 4, b"NEW")                           # 実フォルダ(terrain_variant.py で切り替えた後のような状態)
    try:
        cmd_migrate(True, force=True)
        check("中身の違う同名がライブラリにあれば、migrate は止まる", False)
    except SlotError:
        check("中身の違う同名がライブラリにあれば、migrate は止まる", True)
    cmd_migrate(True, replace_library=True, force=True)
    check("--replace-library: ライブラリが今の実フォルダの内容になる", open(os.path.join(lib_dir, "a", "height.f32"), "rb").read() == b"NEW")
    # セクタ未割り当てで作られた都市(city.py init で --sector を省いた都市)
    d_un = os.path.join(lib_dir, "u")
    os.makedirs(d_un)
    with open(os.path.join(d_un, "meta.json"), "w", encoding="utf-8") as f:
        json.dump({"sector": 0, "sector_unassigned": True, "axial_cells": 1, "angle_cells": 1}, f)
    open(os.path.join(d_un, "height.f32"), "wb").write(b"u" * 4)
    try:
        cmd_use("u", force=True)
        check("セクタ未割り当ての都市は、セクタを指定しないと置けない", False)
    except SlotError as e:
        check("セクタ未割り当ての都市は、セクタを指定しないと置けない(案内つき)", "未割り当て" in str(e) and "--sector" in str(e))
    cmd_use("u", sector=2, force=True)
    sm = read_meta(os.path.join(slot_dir, "u"))
    check("セクタを指定して置くと、枠の meta.json は sector = 2・未割り当ての印なし", sm["sector"] == 2 and "sector_unassigned" not in sm)
    check("ライブラリの元は、そのまま(未割り当て)", meta_unassigned(d_un))
    cmd_slots()
    shutil.rmtree(tmp)
    print("city_slots 自己検査: %s" % ("OK" if not fails else "NG %d 件" % fails))
    return fails


def main():
    """Command line entry point (JP: コマンドラインの入口)."""
    paths.console_safe()
    argv = sys.argv[1:]
    if not argv or argv[0] in ("-h", "--help"):
        print(__doc__)
        return 0
    try:
        cmd = argv[0]
        if cmd == "--self-test":
            return 1 if self_test() else 0
        if cmd == "slots":
            cmd_slots()
        elif cmd == "use":
            if len(argv) < 2:
                raise SlotError("使い方: use <都市> [--sector N] [--copy]")
            sector = None
            if "--sector" in argv:
                i = argv.index("--sector")
                if i + 1 >= len(argv) or not argv[i + 1].isdigit():
                    raise SlotError("--sector には、0 / 2 / 4 の数を付ける")
                sector = int(argv[i + 1])
            cmd_use(argv[1], sector, "--copy" in argv, "--force" in argv)
        elif cmd == "unuse":
            if len(argv) < 2:
                raise SlotError("使い方: unuse <都市>")
            cmd_unuse(argv[1], "--force" in argv)
        elif cmd == "migrate":
            cmd_migrate("--yes" in argv, "--replace-library" in argv, "--force" in argv)
        else:
            raise SlotError("未知のコマンド: %s\n%s" % (cmd, __doc__))
        return 0
    except SlotError as e:
        print("エラー: %s" % e, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
