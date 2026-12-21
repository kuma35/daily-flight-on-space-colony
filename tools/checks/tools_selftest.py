"""Run all self-tests of the edit tools and write the result to files (for Windows / Linux).

JP: 編集用ツールの自己検査(`--self-test`)と `city_check.py`、静的検査 `win_compat_check.py` を、順に 1 本ずつ実行し、
結果をファイルに書く(WinPC で回して、結果のファイルを Linux の claude へ渡す用。画面を使わない)。ネットワーク不要。

    python3 -I tools/checks/tools_selftest.py --out RESULT_DIR
    python3 -I tools/checks/tools_selftest.py --out RESULT_DIR --only city_slots   # 名前に含む文字で絞る

書くもの(RESULT_DIR 内):
  selftest-<日時>.txt   環境・一覧・失敗した検査の出力の全文(成功も、末尾の出力を付ける)
  selftest-<日時>.json  合否(機械で読む用)
`--out` を省くと、画面に出すだけ。終了コードは、失敗があれば 1。
Linux で Windows と同じ条件にするには、`FLIGHT_MP_START=spawn` を付ける(並列処理を spawn にする)。
重い処理なので、1 本ずつ(並列にしない)。Linux では `nice -n 19` を付けて回す。
"""
import datetime
import json
import locale
import os
import platform
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
SCAN_DIRS = ["tools/plateau", "tools/gsi", "tools/endcap", "tools/gacha"]
SCAN_FILES = ["tools/city_slots.py", "tools/city.py"]
TIMEOUT_S = 600
TAIL = 4000                                   # 成功した検査の出力は、末尾だけ残す(文字数)


def discover():
    """Return [(name, argv)] of the tests (JP: 実行する検査の一覧)."""
    tests = []
    py = [sys.executable, "-I", "-X", "utf8"]            # -I は環境変数(PYTHONUTF8)を無視するので、-X utf8 で渡す(3.12 の Windows は、既定が cp932)
    tests.append(("win_compat_check", py + [os.path.join(HERE, "win_compat_check.py")]))
    cc = os.path.join(HERE, "city_check.py")
    if os.path.isfile(cc):
        tests.append(("city_check", py + [cc]))
    files = [os.path.join(ROOT, f) for f in SCAN_FILES]
    for d in SCAN_DIRS:
        p = os.path.join(ROOT, d)
        if os.path.isdir(p):
            files += [os.path.join(p, f) for f in sorted(os.listdir(p)) if f.endswith(".py")]
    for f in files:
        if not os.path.isfile(f):
            continue
        with open(f, encoding="utf-8") as fh:
            if '"--self-test"' not in fh.read():
                continue
        if os.path.basename(f) == "city.py":                    # city.py は --self-test を持たない(city_check.py が代わり)
            continue
        rel = os.path.relpath(f, ROOT).replace(os.sep, "/")
        tests.append((rel[len("tools/"):-3], py + [f, "--self-test"]))
    return tests


def run_one(name, argv):
    """Run one test and return a result dict (JP: 1 本実行して、結果を返す)."""
    t0 = time.time()
    env = dict(os.environ)
    try:
        r = subprocess.run(argv, cwd=ROOT, capture_output=True, timeout=TIMEOUT_S, env=env)
        out = (r.stdout + b"\n" + r.stderr).decode("utf-8", errors="replace").strip()
        code = r.returncode
    except subprocess.TimeoutExpired as e:
        out = "タイムアウト(%d 秒)\n%s" % (TIMEOUT_S, ((e.stdout or b"") + (e.stderr or b"")).decode("utf-8", errors="replace"))
        code = -1
    return {"name": name, "ok": code == 0, "code": code, "sec": round(time.time() - t0, 1), "output": out}


def environment():
    """Describe the environment (JP: 環境の記録)."""
    return {"python": sys.version.split()[0], "platform": platform.platform(), "utf8_mode": sys.flags.utf8_mode,
            "locale_encoding": locale.getpreferredencoding(False), "mp_start": os.environ.get("FLIGHT_MP_START", "(既定)"),
            "cwd": ROOT, "time": datetime.datetime.now().astimezone().isoformat(timespec="seconds")}


def main(argv):
    for st in (sys.stdout, sys.stderr):                       # 端末の文字コードが cp1252 などでも、日本語の表示で落ちない
        if hasattr(st, "reconfigure"):
            st.reconfigure(encoding="utf-8", errors="replace")
    out_dir = argv[argv.index("--out") + 1] if "--out" in argv else None
    only = argv[argv.index("--only") + 1] if "--only" in argv else None
    tests = [t for t in discover() if not only or only in t[0]]
    env = environment()
    print("tools_selftest: %d 本。" % len(tests), " ".join("%s=%s" % kv for kv in env.items() if kv[0] != "cwd"), flush=True)
    results = []
    for name, cmd in tests:
        r = run_one(name, cmd)
        results.append(r)
        print("  %s %-34s %6.1f 秒%s" % ("OK" if r["ok"] else "NG", name, r["sec"], "" if r["ok"] else "  (終了コード %s)" % r["code"]), flush=True)
    ng = [r for r in results if not r["ok"]]
    summary = "合計 %d 本、OK %d、NG %d" % (len(results), len(results) - len(ng), len(ng))
    print(summary)
    if out_dir:
        os.makedirs(out_dir, exist_ok=True)
        stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
        lines = ["環境: " + json.dumps(env, ensure_ascii=False), summary, ""]
        lines += ["%s %s (%.1f 秒)" % ("OK" if r["ok"] else "NG", r["name"], r["sec"]) for r in results]
        for r in results:
            lines += ["", "=" * 70, "%s: %s(終了コード %s)" % (r["name"], "OK" if r["ok"] else "NG", r["code"]), "-" * 70,
                      r["output"] if not r["ok"] else r["output"][-TAIL:]]
        with open(os.path.join(out_dir, "selftest-%s.txt" % stamp), "w", encoding="utf-8") as f:
            f.write("\n".join(lines) + "\n")
        with open(os.path.join(out_dir, "selftest-%s.json" % stamp), "w", encoding="utf-8") as f:
            json.dump({"env": env, "summary": summary, "results": [{k: r[k] for k in ("name", "ok", "code", "sec")} for r in results]}, f, ensure_ascii=False, indent=1)
        print("結果を書いた: " + out_dir)
    return 1 if ng else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
