"""Static check: find Linux-only code in the edit tools that is shipped to Windows.

JP: 編集用ツール(`edit-tools.zip` に入るもの)に、Windows で動かない書き方(Linux 専用)が無いかを、
ソースの構文木(AST)から探す。ネットワーク・データ不要。Linux でも Windows でも回せる。
意図した Linux 専用の行は、その行(複数行の式なら、どの行でも)に `# win-ok: 理由` と書くと許可される。

    python3 -I tools/checks/win_compat_check.py            # 見つかったら終了コード 1
    python3 -I tools/checks/win_compat_check.py --out DIR  # 結果を DIR/win-compat.txt にも書く

探すもの:
  1. `get_context("fork")` の固定(Windows に fork は無い)
  2. 外部コマンドの呼び出し(`pgrep` など Linux 専用のもの。`git`・`sys.executable` は可)
  3. `os.symlink` / `os.geteuid` / `os.fork` など Windows に無い・権限が要る関数、`fcntl` など Linux 専用の module
  4. `~/.local/share`・`/tmp/`・`/home/` の直書き
  5. encoding を省いた、テキストモードの `open()` / `read_text()` / `write_text()`
     (Python 3.15 は UTF-8 が既定だが、`tools.bat` は 3.12 を案内する。3.12 では cp932 になる)
"""
import ast
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))

# 見る範囲(`tools/pack_release_data.py` の TOOLS_INCLUDE のうち、Python のもの + 検査)
SCAN = ["tools/city.py", "tools/city_slots.py", "tools/plateau", "tools/gsi", "tools/endcap", "tools/gacha", "tools/checks/city_check.py",
        "tools/checks/tools_selftest.py", "tools/checks/win_compat_check.py"]

BAD_MODULES = {"fcntl", "pwd", "grp", "termios", "resource", "syslog", "readline"}
BAD_OS_ATTRS = {"symlink", "geteuid", "getuid", "getgid", "getegid", "fork", "forkpty", "killpg", "chown", "mkfifo", "setsid", "nice", "getpgid", "setuid"}
BAD_COMMANDS = {"pgrep", "pkill", "ps", "kill", "killall", "ls", "cp", "mv", "rm", "grep", "sh", "bash", "unzip", "zip", "curl", "wget", "which", "nice",
                "xdg-open", "open", "sed", "awk", "cat", "find", "tar", "chmod", "ln", "mkdir", "du", "df"}
SUBPROC = {"run", "call", "check_call", "check_output", "Popen", "getoutput", "getstatusoutput"}
BAD_STR_PREFIX = ("~/.local", "/tmp/", "/home/", "/usr/", "/var/", "/proc/", "/dev/")


def targets():
    """Return the .py files to scan (JP: 見る .py の一覧)."""
    out = []
    for rel in SCAN:
        p = os.path.join(ROOT, rel)
        if os.path.isfile(p):
            out.append(p)
        elif os.path.isdir(p):
            for d, dirs, files in os.walk(p):
                dirs[:] = [x for x in dirs if x != "__pycache__"]
                out += [os.path.join(d, f) for f in sorted(files) if f.endswith(".py")]
    return sorted(out)


def _name(node):
    """Dotted name of a Name/Attribute chain, or '' (JP: a.b.c の形の名前)."""
    parts = []
    while isinstance(node, ast.Attribute):
        parts.append(node.attr)
        node = node.value
    if isinstance(node, ast.Name):
        parts.append(node.id)
    return ".".join(reversed(parts))


def _is_text_mode(call, mode_index):
    """Whether an open()-like call is in text mode (JP: テキストモードか。モード不明は True)."""
    mode = None
    if len(call.args) > mode_index and isinstance(call.args[mode_index], ast.Constant):
        mode = call.args[mode_index].value
    for kw in call.keywords:
        if kw.arg == "mode" and isinstance(kw.value, ast.Constant):
            mode = kw.value.value
    if mode is None:
        return True
    return isinstance(mode, str) and "b" not in mode


def _has_kw(call, name):
    return any(kw.arg == name for kw in call.keywords) or any(kw.arg is None for kw in call.keywords)   # **kw があれば、あるとみなす


def check_file(path):
    """Return [(line, rule, message)] for a file (JP: 1 ファイルの指摘)."""
    with open(path, encoding="utf-8") as f:
        src = f.read()
    lines = src.splitlines()
    tree = ast.parse(src, path)
    docstrings = set()
    for n in ast.walk(tree):
        if isinstance(n, (ast.Module, ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)) and n.body and isinstance(n.body[0], ast.Expr) \
                and isinstance(n.body[0].value, ast.Constant) and isinstance(n.body[0].value.value, str):
            docstrings.add(id(n.body[0].value))
    found = []

    def add(node, rule, msg):
        a, b = node.lineno, getattr(node, "end_lineno", node.lineno)
        if any("# win-ok" in lines[i - 1] for i in {a, b}):         # 式の最初の行か最後の行に書く(途中の行では許可しない)
            return
        found.append((a, rule, msg))

    for n in ast.walk(tree):
        if isinstance(n, ast.Import):
            for al in n.names:
                if al.name.split(".")[0] in BAD_MODULES:
                    add(n, "module", "Windows に無い module: " + al.name)
        elif isinstance(n, ast.ImportFrom):
            if (n.module or "").split(".")[0] in BAD_MODULES:
                add(n, "module", "Windows に無い module: " + n.module)
        elif isinstance(n, ast.Attribute):
            if isinstance(n.value, ast.Name) and n.value.id == "os" and n.attr in BAD_OS_ATTRS:
                add(n, "os-func", "os.%s は Windows に無い(または権限が要る)" % n.attr)
            elif _name(n) == "signal.SIGKILL" or _name(n) == "signal.SIGHUP":
                add(n, "os-func", _name(n) + " は Windows に無い")
        elif isinstance(n, ast.Call):
            fn = _name(n.func)
            if fn.endswith("get_context") and n.args and isinstance(n.args[0], ast.Constant) and n.args[0].value in ("fork", "forkserver"):
                add(n, "fork", 'get_context("%s") 固定は Windows で落ちる(spawn にフォールバックする)' % n.args[0].value)
            if fn == "os.system" or fn.startswith("os.popen"):
                add(n, "command", fn + " は shell 依存")
            if fn.startswith("subprocess.") and fn.split(".")[-1] in SUBPROC and n.args:
                a0 = n.args[0]
                if isinstance(a0, (ast.List, ast.Tuple)) and a0.elts and isinstance(a0.elts[0], ast.Constant) and isinstance(a0.elts[0].value, str):
                    if a0.elts[0].value in BAD_COMMANDS:
                        add(n, "command", "外部コマンド %s は Windows に無い" % a0.elts[0].value)
                elif isinstance(a0, ast.Constant) and isinstance(a0.value, str):
                    add(n, "command", "shell 文字列のコマンド: " + a0.value[:30])
            if fn == "open" and _is_text_mode(n, 1) and not _has_kw(n, "encoding"):
                add(n, "encoding", "open() に encoding が無い(3.12 の Windows では cp932 になる)")
            if isinstance(n.func, ast.Attribute) and n.func.attr in ("read_text", "write_text") and not _has_kw(n, "encoding"):
                add(n, "encoding", n.func.attr + "() に encoding が無い")
            if fn.endswith(".open") and fn != "zf.open" and not fn.endswith(("zip.open", "z.open", "zf.open", "urllib.request.urlopen")) \
                    and fn.split(".")[0] not in ("zf", "z", "zip", "zin", "zout", "zipf") and _is_text_mode(n, 0) and not _has_kw(n, "encoding") \
                    and fn.startswith(("Path", "p.", "path.")):
                add(n, "encoding", fn + "() に encoding が無い")
            for a in list(n.args) + [kw.value for kw in n.keywords]:
                if isinstance(a, ast.Constant) and isinstance(a.value, str) and a.value.startswith(BAD_STR_PREFIX) and id(a) not in docstrings:
                    add(n, "path", "Linux のパスの直書き: " + a.value[:50])
    return sorted(set(found))


def main(argv):
    out_dir = None
    if "--out" in argv:
        out_dir = argv[argv.index("--out") + 1]
    report, total = [], 0
    files = targets()
    for p in files:
        for line, rule, msg in check_file(p):
            report.append("%s:%d [%s] %s" % (os.path.relpath(p, ROOT).replace(os.sep, "/"), line, rule, msg))
            total += 1
    head = "win_compat_check: %d ファイルを調べた。指摘 %d 件" % (len(files), total)
    text = "\n".join([head] + report) + "\n"
    sys.stdout.write(text)
    if out_dir:
        os.makedirs(out_dir, exist_ok=True)
        with open(os.path.join(out_dir, "win-compat.txt"), "w", encoding="utf-8") as f:
            f.write(text)
    return 1 if total else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
