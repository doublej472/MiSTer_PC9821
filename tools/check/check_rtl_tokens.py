#!/usr/bin/env python3
"""check_rtl_tokens.py -- a comment or whitespace edit of the RTL changed no token.

Compares each RTL file in the working tree (or at --to REV) with the same file at a git revision. Both
sides lose their comments and whitespace; what remains must be equal, token for token. Comments a tool
obeys stay in the comparison, with their whitespace collapsed: translate_off/on, parallel_case and the
like, `synopsys` and `altera` directives, and verilator pragmas. `(* ... *)` attributes are ordinary
tokens. The end of line that closes a compiler directive (`ifdef, `define) is a token too.

Scope: z486_mister.sv and src/ without the vendored src/z486 and src/opna. A file added, removed or
renamed since the revision fails.

Usage: python3 tools/check/check_rtl_tokens.py [REV] [--to REV] [--selftest]     (REV defaults to HEAD)
       (exit 0 = identical, 1 = a token differs)
"""
from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
VENDORED = ("src/z486/", "src/opna/jt12/", "src/opna/jt49/", "src/opna/rhythm_rom/", "src/opna/jtopna.v")
SUFFIXES = (".v", ".sv", ".vh", ".svh")

PRAGMA = re.compile(
    r"(?:synthesis|pragma|quartus)\s+(?:translate_(?:on|off)|synthesis_(?:on|off)|parallel_case|full_case|"
    r"keep|preserve|noprune|syn_\w+|attribute|read_comments_as_HDL|message_(?:on|off))\b"
    r"|synopsys\b|altera(?:_attribute|\s+(?:translate|message|attribute))|verilator\s+\w+",
    re.I)

LEX = re.compile(
    r"""(?P<line>//[^\n]*)
      | (?P<block>/\*.*?\*/)
      | (?P<str>"(?:\\.|[^"\\])*")
      | (?P<cont>\\[ \t]*\r?\n)
      | (?P<nl>\n)
      | (?P<ws>[ \t\r\f]+)
      | (?P<esc>\\[^\s]+)
      | (?P<word>[A-Za-z0-9_$`']+)
      | (?P<op><<<=|>>>=|<<<|>>>|===|!==|==\?|!=\?|<->|\|->|\|=>|<<=|>>=|&&&|<=|>=|==|!=|&&|\|\||<<|>>|\*\*|->
            |\+\+|--|\+=|-=|\*=|/=|%=|&=|\|=|\^=|~&|~\||~\^|\^~|::|\+:|-:|\#\#|\(\*|\*\)|.)
    """, re.X | re.S)

LINE_DIRECTIVES = {"`define", "`ifdef", "`ifndef", "`elsif", "`else", "`endif", "`undef", "`include",
                   "`timescale", "`default_nettype", "`line", "`pragma"}


def tokens(text: str) -> list[tuple[str, int]]:
    """(token, line number) without plain comments and whitespace."""
    out: list[tuple[str, int]] = []
    line, directive = 1, False
    for m in LEX.finditer(text):
        kind, tok = m.lastgroup, m.group(0)
        if kind in ("line", "block"):
            body = tok[2:] if kind == "line" else tok[2:-2]
            if PRAGMA.match(body.strip()):
                out.append(("/*" + " ".join(body.split()) + "*/", line))
        elif kind == "nl":
            if directive:
                out.append(("<end of directive>", line))
                directive = False
        elif kind not in ("ws", "cont"):
            out.append((tok, line))
            if kind == "word" and tok in LINE_DIRECTIVES:
                directive = True
        line += tok.count("\n")
    return out


def difference(old: str, new: str) -> str | None:
    """None when equal, else where the first difference is."""
    a, b = tokens(old), tokens(new)
    for (ta, la), (tb, lb) in zip(a, b):
        if ta != tb:
            return f"line {lb}: `{tb}` was `{ta}` (line {la} before)"
    if len(a) != len(b):
        longer, word = (a, "removed") if len(a) > len(b) else (b, "added")
        tok, ln = longer[min(len(a), len(b))]
        return f"line {ln}: `{tok}` and what follows {word}"
    return None


def git(*args: str) -> str:
    return subprocess.run(["git", "-C", str(ROOT), *args], check=True, capture_output=True, text=True).stdout


def in_scope(path: str) -> bool:
    return (path == "z486_mister.sv" or path.startswith("src/")) and path.endswith(SUFFIXES) \
        and not path.startswith(VENDORED)


def files_at(rev: str | None) -> set[str]:
    if rev is None:
        listed = git("ls-files", "-co", "--exclude-standard", "--", "z486_mister.sv", "src")
        return {p for p in listed.splitlines() if in_scope(p) and (ROOT / p).is_file()}
    return {p for p in git("ls-tree", "-r", "--name-only", rev, "--", "z486_mister.sv", "src").splitlines()
            if in_scope(p)}


def text_at(rev: str | None, path: str) -> str:
    return (ROOT / path).read_text() if rev is None else git("show", f"{rev}:{path}")


def selftest() -> int:
    base = ("module m; // a comment\n  reg [3:0] a; /* one */\n  // synthesis translate_off\n"
            "  initial $display(\"x // y\");\n  // synthesis translate_on\n"
            "  (* keep *) wire b = a <= 4'd2;\n`ifdef SIM\n  wire c;\n`endif\nendmodule\n")
    same = {
        "comment removed": base.replace(" // a comment", ""),
        "comment text changed": base.replace("one", "Quartus 17.0 infers two"),
        "whitespace": base.replace("  ", "\t").replace("\n", "\n\n"),
        "pragma spacing": base.replace("// synthesis translate_off", "//synthesis  translate_off"),
    }
    differ = {
        "value": base.replace("4'd2", "4'd3"),
        "operator split": base.replace("<=", "< ="),
        "identifier joined": base.replace("wire b", "wireb"),
        "string spacing": base.replace("x // y", "x  // y"),
        "pragma removed": base.replace("  // synthesis translate_on\n", ""),
        "pragma moved": base.replace("  // synthesis translate_on\n", "").replace(
            "wire b", "wire /* synthesis translate_on */ b"),
        "attribute removed": base.replace("(* keep *) ", ""),
        "code commented out": base.replace("  wire c;", "  // wire c;"),
        "directive line joined": base.replace("`ifdef SIM\n", "`ifdef SIM "),
        "tail removed": base.replace("endmodule\n", ""),
        "verilator pragma added": base.replace("/* one */", "/* verilator lint_off WIDTH */"),
    }
    bad = [n for n, t in same.items() if difference(base, t) is not None]
    bad += [n for n, t in differ.items() if difference(base, t) is None]
    for name in bad:
        print(f"  selftest case failed: {name}")
    print(f"check_rtl_tokens --selftest: {'FAIL' if bad else 'PASS'} ({len(same) + len(differ)} cases)")
    return 1 if bad else 0


def main() -> int:
    ap = argparse.ArgumentParser(description="RTL token equality against a git revision")
    ap.add_argument("rev", nargs="?", default="HEAD")
    ap.add_argument("--to", metavar="REV", help="compare this revision instead of the working tree")
    ap.add_argument("--selftest", action="store_true")
    args = ap.parse_args()
    if args.selftest:
        return selftest()
    before, after = files_at(args.rev), files_at(args.to)
    bad = [f"{p}: only in {args.rev}" for p in sorted(before - after)]
    bad += [f"{p}: not in {args.rev}" for p in sorted(after - before)]
    for p in sorted(before & after):
        d = difference(text_at(args.rev, p), text_at(args.to, p))
        if d:
            bad.append(f"{p}: {d}")
    for b in bad:
        print("  " + b)
    print(f"check_rtl_tokens: {'FAIL' if bad else 'PASS'} ({len(before & after)} files against {args.rev}, "
          f"{len(bad)} with a difference)")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
