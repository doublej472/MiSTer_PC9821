#!/usr/bin/env python3
"""Every `path:LINE` citation of a file in this repository must still point at its fact.

Finds `path:LINE`, `path:A-B`, `path:N,M` / `path:N/M` citations in the tracked files and resolves
`path` against them (exact path, else the one tracked path ending in `/path`). A path no tracked
file matches fails when it has the form of one of ours (own_path), else it is EXTERNAL and skipped. A `:N` later on the citation's line, or on one of the
CONT_LINES lines after it that cite no file themselves, cites the same file. Every cited line
must exist. A fragment quoted right after the citation (or, when none follows, the backticked one
right before it on the same line) must appear on the cited lines when it looks like code (one of
EXACT_CHARS), or within +-WINDOW lines when it is prose. Citations that quote no fragment, sys/ targets included,
are counted and may not pass UNQUOTED_CEILING. Citing files: tracked text files outside
src/z486, sys, src/opna and docs/probes.

Usage:
  tools/check/check_line_citations.py             check the tree; exit 1 on any failure
  tools/check/check_line_citations.py --list      every in-repo citation and its verdict
  tools/check/check_line_citations.py --selftest  plant bad lines, wrong fragments and stale `:N`
                                            continuations; each must fail
"""
from __future__ import annotations

import argparse
import pathlib
import re
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
WINDOW = 3
CONT_LINES = 2
SKIP_CITING_PREFIX = ("sys/", "src/z486/", "src/opna/", "docs/probes/")
SELF = "tools/check/check_line_citations.py"
UNQUOTED_CEILING = 25
UNQUOTED_EXEMPT = ("docs/probes/",)
SH_APOS = "'\"'\"'"   # a single quote inside a single-quoted shell string
CODE_CHARS = set("=;[]<>_`'{}|&!") | {"(", "->", "::"}
EXACT_CHARS = CODE_CHARS - {"="}   # a fragment with one of these is code and sits on its line

CITE = re.compile(
    r"(?<![\w/.-])((?:[A-Za-z0-9_.-]+/)*[A-Za-z0-9_-][A-Za-z0-9_.-]*\.[A-Za-z][A-Za-z0-9]*)"
    r":(\d+(?:-\d+)?(?:[,/]:?\d+(?:-\d+)?)*)(?![\w:]|\.\w)")
# a `:N` continuation: not part of a word, a bit select, a ratio or a Verilog literal
BARE = re.compile(r"(?<![\w:/.\-\[\]\)}'\"`])`?:(\d+(?:-\d+)?)`?(?![\w:']|\.\w)")
FRAG = re.compile(r"""\A`?(?:,\s*|\s+)(?:`([^`]{1,200})`|"([^"]{1,200})"|\(([^()]{1,200})\))""")
PATH = re.compile(r"(?<![\w/.-])((?:[A-Za-z0-9_.-]+/)*[A-Za-z0-9_-][A-Za-z0-9_.-]*"
                  r"\.[A-Za-z][A-Za-z0-9]*)(?![\w/]|:\d)")
# naming another project moves a later `:N` to that project's file, outside this tree
EXTERNAL = re.compile(r"\b(NP2kai|MAME|qemu|QEMU|ymfm|ReC98|Main_MiSTer|upstream)\b")
SOURCE_EXT = {"sv", "v", "vh", "svh", "c", "cpp", "cc", "h", "hpp", "s", "asm", "py", "sh",
              "md", "txt", "tcl", "sdc", "qsf", "json", "tsv", "cfg", "inc", "mk", "rs"}
OWN_DIR = ("src/", "tests/", "tools/", "docs/", "sys/", "todo/")
OWN_EXT = {"sv", "svh", "py", "sh", "s", "md", "txt", "tcl", "sdc", "qsf", "inc"}
MAME_DIR = ("src/mame/", "src/devices/")
OTHER_CORES = {"ao486.sv", "PC8801SR.sv", "KF8237_Priority_Encoder.sv"}
PRE = re.compile(r"`([^`]{1,200})`(?:\s*,)?\s*\(?\s*\Z")


def own_path(path: str, before: str) -> bool:
    """Whether an unresolved cited path has the form of one of this repository's files: under one of
    its directories, or a bare name with an extension the cited projects' sources do not use."""
    if EXTERNAL.search(before) or path in OTHER_CORES or path.startswith(MAME_DIR):
        return False
    return path.startswith(OWN_DIR) or ("/" not in path
                                        and path.rsplit(".", 1)[1].lower() in OWN_EXT)


def tracked(root: pathlib.Path) -> list[str]:
    out = subprocess.run(["git", "ls-files", "-z"], cwd=root, capture_output=True,
                         check=True).stdout.decode()
    return [p for p in out.split("\0") if p]


class Resolver:
    def __init__(self, root: pathlib.Path, files: list[str]):
        self.root = root
        self.files = set(files)
        self.by_base: dict[str, list[str]] = {}
        for f in files:
            self.by_base.setdefault(f.rsplit("/", 1)[-1], []).append(f)
        self.cache: dict[str, list[str] | None] = {}

    def resolve(self, path: str) -> list[str]:
        p = path.lstrip("./") if path.startswith("./") else path
        if p in self.files:
            return [p]
        base = p.rsplit("/", 1)[-1]
        return [f for f in self.by_base.get(base, []) if f == p or f.endswith("/" + p)]

    def lines(self, f: str) -> list[str] | None:
        if f not in self.cache:
            try:
                text = (self.root / f).read_bytes().decode("utf-8", errors="replace")
                self.cache[f] = [l.rstrip("\r") for l in text.split("\n")]
                if self.cache[f] and self.cache[f][-1] == "":
                    self.cache[f].pop()
            except OSError:
                self.cache[f] = None
        return self.cache[f]


def norm(s: str) -> str:
    return " ".join(s.split())


def parse_ranges(spec: str) -> list[tuple[int, int]]:
    out = []
    for part in re.split(r"[,/]:?", spec):
        a, _, b = part.partition("-")
        out.append((int(a), int(b) if b else int(a)))
    return out


def looks_like_code(s: str) -> bool:
    return any(c in s for c in CODE_CHARS)


def exact(s: str) -> bool:
    return any(c in s for c in EXACT_CHARS)


def unescape(frag: str) -> str:
    """The fragment as the cited file spells it: shell and Python string escapes undone."""
    return frag.replace(SH_APOS, "'").replace("\\'", "'").replace('\\"', '"')


def check_one(res: Resolver, target: str, ranges, frag: str | None) -> str | None:
    """None when the citation holds against `target`, else the reason it does not."""
    lines = res.lines(target)
    if lines is None:
        return "unreadable"
    n = len(lines)
    for a, b in ranges:
        if a < 1 or b < a:
            return f"bad range {a}-{b}"
        if b > n:
            return f"line {b} past the end ({n} lines)"
    if frag is None:
        return None
    pieces = [norm(x) for x in frag.split("...") if norm(x).strip(" .")]
    if not pieces:
        return None
    win = 0 if exact(frag) else WINDOW
    for a, b in ranges:
        lo, hi = max(1, a - win), min(n, b + win)
        text = norm(" ".join(lines[lo - 1:hi]))
        line_by_line = [norm(l) for l in lines[lo - 1:hi]]
        if all(p in text or any(p in l for l in line_by_line) for p in pieces):
            return None
    if win == 0:
        return f"code fragment {frag!r} not on the cited line(s)"
    return f"fragment {frag!r} not within {WINDOW} lines"


def fragment_after(tail: str) -> str | None:
    """The fragment quoted right after a citation, or None."""
    fm = FRAG.match(tail)
    if not fm:
        return None
    if fm.group(1) is not None:
        frag = fm.group(1)
    elif fm.group(2) is not None:
        frag = fm.group(2)
    else:
        inner = re.search(r"`([^`]+)`", fm.group(3))
        if inner:
            frag = inner.group(1)
        elif looks_like_code(fm.group(3)):
            frag = fm.group(3)
        else:
            return None
    if re.fullmatch(r":\d+(?:-\d+)?", frag) or CITE.search(frag) or BARE.match(frag):
        return None  # the next citation, not a quote
    return unescape(frag)


def fragment_before(line: str, lo: int, hi: int) -> str | None:
    """The backticked fragment in line[lo:hi] that ends right before the citation at hi
    (`x`, f.sv:N), or None; lo is the end of the previous citation and its own fragment."""
    pm = PRE.search(line, lo, hi)
    if not pm or line[:pm.start()].count("`") % 2 or CITE.search(pm.group(1)) \
            or BARE.fullmatch(pm.group(1)):
        return None
    return unescape(pm.group(1))


def scan(root: pathlib.Path, files: list[str] | None = None):
    files = files if files is not None else tracked(root)
    res = Resolver(root, files)
    results = []  # (citing, lineno, cite_text, target_or_None, verdict_or_None, quoted)
    for f in files:
        if f.startswith(SKIP_CITING_PREFIX) or f == SELF:
            continue
        try:
            raw = (root / f).read_bytes()
        except OSError:
            continue
        if b"\0" in raw[:4096]:
            continue
        text = raw.decode("utf-8", errors="replace")
        carry: list[str] = []   # the file the last citing line named, for a following `:N`
        carry_name = ""
        carry_left = 0
        for ln, line in enumerate(text.split("\n"), 1):

            def record(cite: str, targets: list[str], ranges, frag: str | None):
                why = [check_one(res, t, ranges, frag) for t in targets]
                verdict = None if any(w is None for w in why) else why[0]
                results.append((f, ln, cite + (f" {frag!r}" if frag else ""), targets[0],
                                verdict, frag is not None))

            def bare_run(seg: str, targets: list[str], name: str):
                for bm in BARE.finditer(seg):
                    record(f"{name}:{bm.group(1)}", targets, parse_ranges(bm.group(1)),
                           fragment_after(seg[bm.end():]))

            cites = [(m, res.resolve(m.group(1))) for m in CITE.finditer(line)]
            # a path named with no line moves the file a later `:N` cites
            spans = [(m.start(), m.end()) for m, _t in cites]
            mentions = []
            for pm in PATH.finditer(line):
                if any(a <= pm.start() < b for a, b in spans):
                    continue
                t = res.resolve(pm.group(1))
                if t or pm.group(1).rsplit(".", 1)[1].lower() in SOURCE_EXT:
                    mentions.append((pm, t))
            for em in EXTERNAL.finditer(line):
                if not any(a <= em.start() < b for a, b in spans):
                    mentions.append((em, []))
            anchors = sorted([(m.start(), m.end(), m, t, True) for m, t in cites]
                             + [(pm.start(), pm.end(), pm, t, False) for pm, t in mentions],
                             key=lambda x: x[0])
            cur, cur_name = (carry, carry_name) if carry_left > 0 else ([], "")
            first = anchors[0][0] if anchors else len(line)
            if cur:
                bare_run(line[:first], cur, cur_name)
            prev_end = 0
            for i, (st, en, m, targets, is_cite) in enumerate(anchors):
                tail = line[en:anchors[i + 1][0] if i + 1 < len(anchors) else len(line)]
                lo, prev_end = prev_end, en
                fm = FRAG.match(tail)
                if fm:
                    prev_end += fm.end()
                cur, cur_name = targets, m.group(1)
                if not targets:
                    if is_cite and own_path(m.group(1), line[:st]):
                        results.append((f, ln, m.group(0), "(none)", "no tracked file matches", True))
                    continue
                if is_cite:
                    frag = fragment_after(tail)
                    if frag is None:
                        frag = fragment_before(line, lo, st)
                    record(m.group(0), targets, parse_ranges(m.group(2)), frag)
                bare_run(tail, targets, m.group(1))
            if anchors:
                carry, carry_name, carry_left = cur, cur_name, (CONT_LINES if cur else 0)
            elif not line.strip(" \t#/*;-|"):
                carry, carry_left = [], 0
            else:
                carry_left -= 1
    return results


def unquoted_of(results) -> list:
    """The passing citations of editable files (not docs/probes) that quote no fragment: their
    line exists, but nothing says it still carries the fact."""
    return [r for r in results
            if not r[4] and not r[5] and not r[3].startswith(UNQUOTED_EXEMPT)]


def run(root: pathlib.Path, list_all: bool) -> int:
    results = scan(root)
    bad = [r for r in results if r[4]]
    for f, ln, cite, tgt, why, _q in (results if list_all else bad):
        print(f"{'FAIL' if why else 'ok  '} {f}:{ln}: {cite} -> {tgt}"
              + (f": {why}" if why else ""))
    nq = len(unquoted_of(results))
    over = nq > UNQUOTED_CEILING
    print(f"check_line_citations: {len(results)} in-repo citations, {len(bad)} failing; "
          f"{nq} quote no fragment (ceiling {UNQUOTED_CEILING}; --unquoted lists them)")
    if over:
        print(f"FAIL: {nq} unquoted citations exceed the ceiling {UNQUOTED_CEILING}: quote a "
              f"fragment of the cited line on each new one (--unquoted lists them)")
    elif nq < UNQUOTED_CEILING:
        print(f"note: the ceiling can be lowered to {nq} (UNQUOTED_CEILING)")
    return 1 if bad or over else 0


def unquoted(root: pathlib.Path) -> int:
    res = Resolver(root, tracked(root))
    n = 0
    for f, ln, cite, tgt, why, _q in unquoted_of(scan(root)):
        spec = cite.rsplit(":", 1)[1]
        ranges = parse_ranges(spec)
        lines = res.lines(tgt) or []
        a, b = ranges[0]
        n += 1
        print(f"{f}:{ln}: {cite}")
        for i in range(a, min(b, a + 2) + 1):
            if i <= len(lines):
                print(f"    {tgt}:{i}: {lines[i - 1].strip()[:110]}")
    print(f"{n} unquoted citations of editable files")
    return 0


def selftest() -> int:
    with tempfile.TemporaryDirectory() as d:
        root = pathlib.Path(d)
        (root / "src").mkdir()
        (root / "src" / "a.sv").write_text(
            "module a;\n  reg foo_r;\n  always @(posedge clk) foo_r <= 1'b0;\nendmodule\n"
            "// the reset branch sets the flag low\n")
        good = [
            "// `src/a.sv:3`, `foo_r <= 1'b0`",
            "// a.sv:2 (reg foo_r)",
            "// a.sv:1-4 \"module a\"",
            "// io/pit.c:378 is NP2kai, external",
            "// `a.sv:2`, `:3`",
            "// src/a.sv:3 (the reset branch)",
            "echo 'the reset a.sv:3 `foo_r <= 1'\"'\"'b0` in a shell string'",
            "        'a.sv:3 `foo_r <= 1\\'b0` in a Python string',",
            "// loaded in `always @(posedge clk) foo_r <= 1'b0;` (a.sv:3, the reset)",
            "// a.sv:2 holds it, :3 `foo_r <= 1'b0` loads it",
            "// prose quoted near its line: a.sv:3 \"sets the flag low\"",
            "// a.sv:1 opens it\n//   and :2 `reg foo_r;` declares it",
            "// a 4:3 ratio, x[7:0], x[:3], 1'b0 ? a :1'b1 and {a}:3 are not citations",
            "// a.sv:2 `reg foo_r;`, a.sv:4",
            "// a.sv:2, then other.c (:900) and ext/b.txt :40 are not a.sv",
            "// a.sv:2; NP2kai fdc_reset :1159 is not a.sv",
            "// MAME src/mame/nec/pc9801.cpp:13, upstream src/gone.sv:4 and ao486.sv:7 are external",
        ]
        good_cites = 18
        good_unquoted = 8
        planted = {
            "bad line": "// src/a.sv:0",
            "missing file": "// src/gone.sv:2 `reg foo_r;`",
            "missing bare file": "// gone.sv:2 `reg foo_r;`",
            "sentence end": "// the reset is at src/a.sv:9.",
            "out of range": "// `src/a.sv:9`",
            "inverted range": "// src/a.sv:4-2",
            "wrong fragment": "// `src/a.sv:2`, `foo_r <= 1'b1`",
            "bare past end": "// `a.sv:2`, `:7`",
            "wrong shell fragment": "echo 'a.sv:3 `foo_r <= 1'\"'\"'b1`'",
            # a code fragment one line off: the +-WINDOW tolerance is for prose only
            "code fragment off by one": "// src/a.sv:2 `foo_r <= 1'b0`",
            # the fragment before the citation names a line the citation does not point at
            "wrong fragment before": "// (`reg foo_r;`, a.sv:3)",
            "wrong fragment before, paren": "// `reg foo_r;` (a.sv:4, the reset)",
            "wrong fragment before, second": "// a.sv:3 `foo_r <= 1'b0`, `reg foo_r;` (a.sv:3)",
            # a plain `:N` continuation on the same line, past the end or quoting the wrong line
            "plain continuation past end": "// a.sv:2 and its load (:9)",
            "plain continuation wrong fragment": "// a.sv:2 and :2, `foo_r <= 1'b0`",
            # a `:N` continuation on the next line keeps the file
            "next-line continuation": "// a.sv:1 opens it\n//   and :3 `reg foo_r;` declares it",
            "next-line continuation past end": "// a.sv:1 opens it, its fields\n//   (:12)",
        }
        cases = {"good": good, **{k: [v] for k, v in planted.items()}}
        failures = []
        for name, body in cases.items():
            (root / "t.txt").write_text("\n".join(body) + "\n")
            res = scan(root, ["src/a.sv", "t.txt"])
            nbad = sum(1 for r in res if r[4])
            ncite = sum(1 for r in res if r[0] == "t.txt")
            if name == "good":
                if nbad or ncite != good_cites:   # the external one skipped, the `:N` ones added
                    failures.append(f"good: {nbad} failing, {ncite} found "
                                    f"(want 0, {good_cites}): {res}")
                nq = len(unquoted_of(res))
                if nq != good_unquoted:
                    failures.append(f"good: {nq} counted as unquoted, want {good_unquoted}: "
                                    f"{[r[2] for r in unquoted_of(res)]}")
            elif nbad == 0:
                failures.append(f"{name}: not caught ({res})")
        for f in failures:
            print("SELFTEST FAIL:", f)
        if failures:
            return 1
    print(f"check_line_citations selftest: PASS ({len(planted)} planted defects caught)")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--list", action="store_true")
    ap.add_argument("--selftest", action="store_true")
    ap.add_argument("--unquoted", action="store_true",
                    help="list citations of editable files (not docs/probes) that quote no "
                         "fragment, with the cited text, for review by eye")
    a = ap.parse_args()
    if a.selftest:
        return selftest()
    if a.unquoted:
        return unquoted(ROOT)
    return run(ROOT, a.list)


if __name__ == "__main__":
    sys.exit(main())
