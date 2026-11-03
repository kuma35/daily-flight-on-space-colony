"""Wrap overlong lines of markdown prose to about 64 columns, and verify it.

JP: markdown の文章のうち、幅(英字 64 文字分程度。全角は 2 文字分)を超える行だけを、その行の中で折り返す。
ユーザーの文書規則(~/.claude/CLAUDE.md「ドキュメント(markdown など)の折り返し」、2026-11-03)に従う。

**行どうしをつなぎ直さない**: 幅以内の行には触れない(書き手の改行を残す)。幅を超える行だけを、折り返す。
(段落全体をつなぎ直す案は、`調査日: …` と `調査方法: …` のように、改行で区切られた別々の行を連結して、
意味が変わった(2026-11-03 の critic の指摘)ので採らない。)

折り返さないもの(そのまま残す): コードブロック、表、見出し、引用(`>`。直後の遅延継続行も)、HTML、水平線、
リンク参照の定義、強制改行(行末の空白 2 つ以上・バックスラッシュ)の行、`|` の無い表、setext 見出し。
インライン: コードスパン、リンク、画像、URL、HTML タグは途中で折り返さない。強調(`**` `_` `~~`)の記号の
直前・直後でも折り返さない(強調が壊れるため)。行頭が箇条書き・見出し・引用・表・HTML の始まりに見える
折り返しもしない。数と単位(`1 s`、`90 m`)、行頭・行末の禁則(`、。」` や小書きの仮名)も避ける。
折り返した最後の行が短すぎる(孤立する)ときは、前の行から単位を移してならす。

対象外: `CLAUDE.md` と `CLAUDE.local.md`(Claude 向けのファイル。折り返すと行数が増え、「1 ファイル 200 行未満」を
超えやすい。ユーザー指示 2026-11-03)。ファイル名が一致すれば、引数に渡しても飛ばす。CRLF のファイルも飛ばす。

使い方:
    python3 -I tools/docs/rewrap_md.py [--width N] [--write] [--verify] FILE...

    引数なし = 結果の検査だけ(ファイルは変えない)。--write で書き換える(--verify を含む)。
    --verify は、整形の前後の構文木(markdown-it)と HTML(pandoc。無ければ警告して省略)が、空白の違いを除いて
    同じであることを確かめる。折り返した各行が「元の行の文字そのまま(折り返し位置の空白 1 つを除く)」であることは、
    折り返しのたびに確かめ、通らない行はそのままにする。
    同じでなければ、そのファイルは書き換えず、終了コード 1。

注意: 裸の URL の直後に、空白なしで日本語が続くと、GFM(GitHub・pandoc)は日本語までリンクにする(元の文書の
表示の癖)。折り返しで、そのリンクの範囲が変わるので、警告する(`<URL>` にすれば直る。ツールは書き換えない)。

要るもの: markdown-it-py(検証だけ)。pandoc があれば、HTML の比較も行う。
"""
import os
import re
import subprocess
import sys
import unicodedata

WIDTH = 64
MIN_TAIL = 16                       # 折り返した最後の行が、これより短い(孤立)ときは、前の行からならす
SKIP_NAMES = {"claude.md", "claude.local.md"}
# 折り返しの禁則(行頭・行末に置かない文字)
NO_START = set("、。，．・：；？！）」』】〕〉》…ー〜~%)]},.;:!?"
               "ぁぃぅぇぉっゃゅょゎゕゖァィゥェォッャュョヮヵヶ")
NO_END = set("（「『【〔〈《([{")
DELIM = set("*_~")

FENCE = re.compile(r"^\s*(`{3,}|~{3,})")
HEADING = re.compile(r"^\s{0,3}#{1,6}(\s|$)")
HR = re.compile(r"^\s{0,3}([-*_])(\s*\1){2,}\s*$")
SETEXT = re.compile(r"^\s{0,3}(=+|-+)\s*$")
LIST_ITEM = re.compile(r"^(\s*)([-+*]|\d{1,9}[.)])(\s+)(\S.*)?$")
LINKDEF = re.compile(r"^\s{0,3}\[[^\]]+\]:\s")
HTML_START = re.compile(r"^\s{0,3}<(/?[A-Za-z]|!--|\?|!)")
TABLE_DELIM = re.compile(r"^\s*\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)+\|?\s*$")
HARD_BREAK = re.compile(r"(\s{2,}|\\)$")
ATOMIC = re.compile(
    r"(`+)(?!`).+?(?<!`)\1(?!`)"                                   # コードスパン
    r"|!?\[[^\]]*\]\([^)\s]*(?:\s+\"[^\"]*\")?\)"                  # リンク・画像
    r"|<(?:https?://|mailto:)[^>\s]+>"                             # 自動リンク
    r"|</?[A-Za-z][^>]*>"                                          # HTML タグ
    r"|https?://[A-Za-z0-9\-._~:/?#\[\]@!$&'()*+,;=%]+"            # 裸の URL
    r"|\[[ xX]\](?=\s)"                                            # チェックボックス
)
BARE_URL_THEN_WIDE = re.compile(r"(?<![<(\[])https?://[A-Za-z0-9\-._~:/?#\[\]@!$&'()*+,;=%]+(?=[^\x00-\x7f])")
UNIT_LIKE = re.compile(r"^[A-Za-zµμΩ%°/²³]{1,6}[.,)]?$")


def cw(ch):
    """Return the display width (0, 1 or 2) of a character.

    JP: 表示幅。結合文字は 0、全角・広い文字は 2、それ以外(曖昧幅を含む)は 1。
    """
    if unicodedata.combining(ch):
        return 0
    return 2 if unicodedata.east_asian_width(ch) in ("W", "F") else 1


def width(s):
    """Return the display width of a string.

    JP: 文字列の表示幅。
    """
    return sum(cw(c) for c in s)


def is_wide(ch):
    """Return True for a full-width / wide (CJK) character.

    JP: 全角・広い文字か。
    """
    return unicodedata.east_asian_width(ch) in ("W", "F")


def tokenize(text):
    """Split text into [token, space_before] pairs.

    JP: 折り返しの単位に分ける。コードスパン・リンク・URL などは 1 つの単位。ASCII の連続は 1 つの単位、
    全角・広い文字は 1 文字ずつ。space_before は、直前に空白があったか(折り返す所では、空白を捨てる)。
    """
    tokens = []
    pos = 0
    space = False
    n = len(text)
    while pos < n:
        ch = text[pos]
        if ch == " ":
            space = True
            pos += 1
            continue
        m = ATOMIC.match(text, pos)
        if m:
            tokens.append([m.group(0), space])
            pos = m.end()
        elif is_wide(ch):
            tokens.append([ch, space])
            pos += 1
        else:
            j = pos
            while j < n and text[j] != " " and not is_wide(text[j]) and not (j > pos and ATOMIC.match(text, j)):
                j += 1
            tokens.append([text[pos:j], space])
            pos = j
        space = False
    return tokens


def may_break(prev, tok):
    """Return True if a line break may be put between prev and tok.

    JP: prev の後・tok の前で折り返してよいか。
    - 行頭が、箇条書き・見出し・引用・表・HTML・水平線・コードの始まりに見える折り返しをしない
    - 強調の記号、行頭・行末の禁則、チェックボックスの直後、数と単位の間では折り返さない
    - 元の空白が無い所は、全角どうしの間だけ(英字と全角の間に、空白を増やさない)
    """
    p, t = prev[0], tok[0]
    if t[0] in ">|<#" or re.fullmatch(r"[-+*_=]+", t) or re.fullmatch(r"\d+[.)]", t) or t.startswith(("```", "~~~")):
        return False
    if re.fullmatch(r"\[[ xX]\]", p):
        return False
    if t[0] in NO_START or p[-1] in NO_END:
        return False
    if p[-1].isdigit() and (UNIT_LIKE.match(t) or is_wide(t[0])):
        return False                       # 数と単位・助数詞の間(`1 s`、`1 回`)
    if not tok[1]:
        if p[-1] in DELIM or t[0] in DELIM:
            return False                   # 強調の記号に、空白なしで接している
        if not (is_wide(p[-1]) and is_wide(t[0])):
            return False                   # 空白の無い、英字と全角の間は、折り返さない
    return True


def _render(prefix, toks):
    """Return prefix followed by the tokens, with their original single spaces.

    JP: 字下げの後に、単位を(元の空白 1 つを保って)並べた行。
    """
    out = prefix
    for idx, (t, sp) in enumerate(toks):
        if idx > 0 and sp:
            out += " "
        out += t
    return out


def _line_width(prefix, toks):
    return width(_render(prefix, toks))


def wrap_text(text, first_prefix, hang_prefix, limit):
    """Wrap one line of text; return the wrapped lines.

    JP: 貪欲に詰めて、折り返せる位置まで戻る。折り返せる位置が無ければ、その行は溢れてよい(長い URL など)。
    最後の行が短すぎるときは、前の行から単位を移してならす。
    """
    toks = tokenize(text)
    if not toks:
        return [first_prefix.rstrip()]
    groups = []                            # [(prefix, tokens)]
    start = 0
    prefix = first_prefix
    n = len(toks)
    while start < n:
        w = width(prefix) + width(toks[start][0])
        j = start + 1
        while j < n:
            add = (1 if toks[j][1] else 0) + width(toks[j][0])
            if w + add > limit:
                break
            w += add
            j += 1
        if j >= n:
            groups.append((prefix, toks[start:n]))
            break
        cut = next((c for c in range(j, start, -1) if may_break(toks[c - 1], toks[c])), None)
        if cut is None:                    # 手前に折り返せる位置が無い: 先で最初に折り返せる位置まで溢れさせる
            cut = next((c for c in range(j + 1, n) if may_break(toks[c - 1], toks[c])), n)
        groups.append((prefix, toks[start:cut]))
        start = cut
        prefix = hang_prefix
    # 最後の行が短すぎる(孤立する)ときは、前の行の終わりの単位(折り返せる位置から後ろ)を、最後の行へ移す
    while len(groups) >= 2:
        last_prefix, last = groups[-1]
        prev_prefix, prev = groups[-2]
        if _line_width(last_prefix, last) >= MIN_TAIL:
            break
        for c in range(len(prev) - 1, 0, -1):                  # 移す単位が少ない順に、折り返せる位置を探す
            if not may_break(prev[c - 1], prev[c]):
                continue
            moved = prev[c:] + last
            if _line_width(last_prefix, moved) > limit or _line_width(prev_prefix, prev[:c]) < MIN_TAIL:
                break                                          # これ以上移すと、最後の行が溢れる/前の行が短くなる
            groups[-2] = (prev_prefix, prev[:c])
            groups[-1] = (last_prefix, moved)
            break
        else:
            break
        if groups[-1][1] is last:
            break                                              # 移せなかった
    return [_render(p, t) for p, t in groups]


def check_split(orig, pieces):
    """Return True if pieces are orig split at (optional) single spaces only.

    JP: 折り返した行が、元の行の文字そのまま(折り返し位置の空白 1 つを除く)かを確かめる。字の欠落・追加・
    空白の増減(折り返し位置以外)を検出する。
    """
    rest = orig.strip()
    for idx, piece in enumerate(pieces):
        s = piece.strip()
        if idx > 0 and rest.startswith(" "):
            rest = rest[1:]
        if not rest.startswith(s):
            return False
        rest = rest[len(s):]
    return rest == ""


def rewrap(src, limit=WIDTH):
    """Return (rewrapped markdown text, number of lines kept as they were because of a failed check).

    JP: 幅を超える行だけを、その行の中で折り返す(行どうしはつなぎ直さない)。他はそのまま。
    折り返した結果が check_split に通らない行は、そのままにして、件数を返す。
    """
    lines = src.split("\n")
    out = []
    fallbacks = 0
    i = 0
    n = len(lines)
    in_fence = None

    def starts_block(ln):
        return (not ln.strip() or FENCE.match(ln) or HEADING.match(ln) or HR.match(ln) or LIST_ITEM.match(ln)
                or ln.lstrip().startswith(("|", ">")) or LINKDEF.match(ln) or HTML_START.match(ln))

    def split_line(ln, first_prefix, text):
        """Wrap one prose line (text after first_prefix); keep it if the result fails the check."""
        nonlocal fallbacks
        if width(ln) <= limit or HARD_BREAK.search(ln):
            return [ln]
        hang = re.match(r"^\s*", ln).group(0) if first_prefix is None else " " * width(first_prefix)
        prefix = first_prefix if first_prefix is not None else hang
        pieces = wrap_text(text, prefix, hang, limit)
        if len(pieces) < 2:
            return [ln]
        bodies = [p[len(prefix) if k == 0 else len(hang):] for k, p in enumerate(pieces)]
        if not check_split(text, bodies):
            fallbacks += 1
            return [ln]
        return pieces

    while i < n:
        ln = lines[i]
        if in_fence:
            out.append(ln)
            m = FENCE.match(ln)
            if m and m.group(1)[0] == in_fence[0] and len(m.group(1)) >= len(in_fence) and ln.strip() == m.group(1):
                in_fence = None
            i += 1
            continue
        m = FENCE.match(ln)
        if m:
            in_fence = m.group(1)
            out.append(ln)
            i += 1
            continue
        if not ln.strip() or HEADING.match(ln) or HR.match(ln) or LINKDEF.match(ln):
            out.append(ln)
            i += 1
            continue
        if ln.lstrip().startswith("|"):
            while i < n and lines[i].lstrip().startswith("|"):
                out.append(lines[i])
                i += 1
            continue
        if ln.lstrip().startswith(">"):
            while i < n and lines[i].lstrip().startswith(">"):
                out.append(lines[i])
                i += 1
            while i < n and not starts_block(lines[i]) and not SETEXT.match(lines[i]):
                out.append(lines[i])                       # 引用の遅延継続行(`>` の無い続き)もそのまま
                i += 1
            continue
        if HTML_START.match(ln):
            while i < n and lines[i].strip():
                out.append(lines[i])
                i += 1
            continue
        # 段落または箇条書きの項目: 続く行(新しいブロックでない行)までを 1 かたまりとして見る
        j = i + 1
        while j < n and not starts_block(lines[j]) and not SETEXT.match(lines[j]):
            j += 1
        block = lines[i:j]
        verbatim = (j < n and SETEXT.match(lines[j]) is not None) or any(TABLE_DELIM.match(b) for b in block)
        li = LIST_ITEM.match(ln)
        if verbatim or (not li and len(re.match(r"^\s*", ln).group(0).replace("\t", "    ")) >= 4):
            out.extend(block)                              # setext 見出し・`|` の無い表・字下げコード
            i = j
            continue
        for k, b in enumerate(block):
            if k == 0 and li:
                first_prefix = li.group(1) + li.group(2) + li.group(3)
                out.extend(split_line(b, first_prefix, li.group(4) or ""))
            else:
                out.extend(split_line(b, None, b.strip()))
        i = j
    return "\n".join(out), fallbacks


# --- 検証 ---------------------------------------------------------------------

def _norm_tokens(text):
    """Return a whitespace-insensitive token structure of markdown (markdown-it).

    JP: 構文木を、空白の違いを無視して比べられる形にする。コード(ブロック・スパン)は空白も含めて厳密に。
    """
    from markdown_it import MarkdownIt
    md = MarkdownIt("commonmark").enable(["table", "strikethrough"])
    out = []
    for t in md.parse(text):
        if t.type == "inline":
            parts = []
            for c in t.children or []:
                if c.type == "softbreak":
                    continue
                if c.type == "text":
                    v = re.sub(r"\s+", "", c.content)
                    if parts and parts[-1][0] == "text":
                        parts[-1] = ("text", parts[-1][1] + v)
                    elif v:
                        parts.append(("text", v))
                else:
                    parts.append((c.type, c.tag, c.markup, c.content if c.type == "code_inline" else re.sub(r"\s+", "", c.content),
                                  tuple(sorted(c.attrs.items())) if c.attrs else ()))
            out.append(("inline", tuple(parts)))
        else:
            content = t.content if t.type in ("fence", "code_block") else re.sub(r"\s+", "", t.content)
            out.append((t.type, t.tag, t.level, t.markup, t.info, content))
    return out


def _pandoc_html(text):
    """Return the whitespace-stripped pandoc HTML of text, or None if pandoc is unavailable.

    JP: pandoc の HTML(空白を除く)。pandoc が無ければ None。
    裸の URL の直後に日本語が続くと、pandoc は日本語までリンクにする(元の文書の表示の癖)。折り返しの位置が変わると
    リンクの範囲だけが変わるので、href は ASCII の部分までに丸め、リンクのタグは外して比べる
    (その範囲の変化は、別に警告する。明示的なリンク [..](..) は、構文木の比較で見る)。
    """
    try:
        r = subprocess.run(["pandoc", "-f", "gfm", "-t", "html"], input=text, capture_output=True, text=True, timeout=60)
    except (OSError, subprocess.TimeoutExpired):
        return None
    if r.returncode != 0:
        return None
    html = r.stdout
    html = re.sub(r'href="([^"]*)"', lambda m: 'href="%s"' % re.split(r"[^\x00-\x7f]", m.group(1))[0], html)
    html = re.sub(r"</?a\b[^>]*>", "", html)
    return re.sub(r"\s+", "", html)


def verify(before, after):
    """Return (problems, warnings): problems are empty if the two texts mean the same.

    JP: 整形の前後が、構文木と HTML で同じか。違いの内容(problems)と、警告(warnings)を返す。
    """
    problems = []
    warnings = []
    a, b = _norm_tokens(before), _norm_tokens(after)
    if a != b:
        if len(a) != len(b):
            problems.append("構文木のトークン数が違う: %d → %d" % (len(a), len(b)))
        for k, (x, y) in enumerate(zip(a, b)):
            if x != y:
                problems.append("構文木の %d 番目が違う: %r → %r" % (k, str(x)[:200], str(y)[:200]))
                break
    ha, hb = _pandoc_html(before), _pandoc_html(after)
    if ha is None or hb is None:
        warnings.append("pandoc が使えないので、HTML の比較を省略した")
    elif ha != hb:
        k = next((i for i, (p, q) in enumerate(zip(ha, hb)) if p != q), min(len(ha), len(hb)))
        problems.append("pandoc の HTML が違う(位置 %d): %r → %r" % (k, ha[max(0, k - 40):k + 60], hb[max(0, k - 40):k + 60]))
    for no, ln in enumerate(before.split("\n"), 1):
        if BARE_URL_THEN_WIDE.search(ln):
            warnings.append("整形前 %d 行目: 裸の URL の直後に日本語が続く(GFM は日本語までリンクにする。<URL> にすると直る)" % no)
    return problems, warnings


def long_lines(text, limit):
    """Return (line number, width, line) for lines wider than limit.

    JP: 幅が limit を超える行(表・コードなど、折り返さなかった行を見るため)。
    """
    return [(i + 1, width(ln), ln) for i, ln in enumerate(text.split("\n")) if width(ln) > limit]


def parse_args(argv):
    """Parse the command line; return (limit, write, verify_flag, files).

    JP: 引数の解析。未知の旗・値の無い --width・数値でない幅は、エラーで止める。
    """
    limit = WIDTH
    write = False
    do_verify = False
    files = []
    k = 0
    while k < len(argv):
        a = argv[k]
        if a == "--write":
            write = True
        elif a == "--verify":
            do_verify = True
        elif a == "--width" or a.startswith("--width="):
            val = a.split("=", 1)[1] if "=" in a else (argv[k + 1] if k + 1 < len(argv) else "")
            if "=" not in a:
                k += 1
            if not val.isdigit() or int(val) < 20:
                sys.exit("--width の値が数値でない(20 以上): %r" % val)
            limit = int(val)
        elif a.startswith("--"):
            sys.exit("未知のオプション: %s\n%s" % (a, __doc__))
        else:
            files.append(a)
        k += 1
    return limit, write, do_verify or write, files


def main():
    """Command line entry point (see the module docstring for usage)."""
    limit, write, do_verify, files = parse_args(sys.argv[1:])
    if not files:
        sys.exit(__doc__)
    bad = 0
    for path in files:
        if os.path.basename(path).lower() in SKIP_NAMES:
            print("%s: 対象外(Claude 向けのファイル)。飛ばす" % path)
            continue
        with open(path, encoding="utf-8", newline="") as f:
            before = f.read()
        if "\r" in before:
            print("%s: CRLF の行がある。飛ばす" % path)
            continue
        after, fallbacks = rewrap(before, limit)
        again, _ = rewrap(after, limit)
        problems, warnings = verify(before, after) if do_verify else ([], [])
        if again != after:
            problems.append("冪等でない(2 回かけると、さらに変わる)")
        longs = long_lines(after, limit)
        print("%s: 行数 %d → %d、%d 列超の行 %d(整形前 %d)%s%s" % (
            path, before.count("\n") + 1, after.count("\n") + 1, limit, len(longs), len(long_lines(before, limit)),
            "  [問題 %d]" % len(problems) if problems else "", "  [検査に通らず、そのままにした行 %d]" % fallbacks if fallbacks else ""))
        for p in problems:
            print("   問題:", p)
        for w in warnings:
            print("   警告:", w)
        if problems:
            bad += 1
            continue
        if write and after != before:
            with open(path, "w", encoding="utf-8", newline="") as f:
                f.write(after)
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
