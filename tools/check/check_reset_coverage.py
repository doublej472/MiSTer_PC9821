#!/usr/bin/env python3
"""check_reset_coverage.py -- a register that holds state starts from a known value.

A register that some clocked statement sets to a literal (`busy <= 1'b1;`) is a flag, a state or a
counter. It must be reset (assigned under an `if` on a reset, or through one: `r <= reset ? ...`) or
have an initial value (on an internal declaration or in an `initial` block), or be in ALLOWED with the
reason neither is needed. Registers loaded with data only are not judged. An initial value is enough
here: it says nothing about a later reset, which the module's own bench must cover.

Scope: src/ and z486_mister.sv without src/z486 and src/opna/jt*, which are vendored.

Usage: python3 tools/check/check_reset_coverage.py [--selftest]     (exit 0 = clean, 1 = a finding)
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

# (file, register): why it needs neither. An entry that matches nothing fails.
ALLOWED: dict[tuple[str, str], str] = {
    ("src/pc9821/audio/pc9821_audio_fir_engine.sv", "done"):
        "cleared on the next clock",
    ("src/pc9821/audio/pc9821_audio_fir_engine.sv", "busy"):
        "follows `st`, which starts at 0; a round always ends",
    ("src/pc9821/core/pc9821_cpu_bus_bridge.sv", "acc_pend"):
        "cleared at the next cpu_ce, which runs through reset",
    ("src/pc9821/core/pc9821_cpu_bus_bridge.sv", "snoop_pend"):
        "cleared at the next cpu_ce; a stale snoop only drops a cache line",
    ("src/pc9821/storage/pc9821_fdc.sv", "nd_idx"):
        "written on the way into X_NDW, its only reader",
    ("src/pc9821/storage/pc9821_fdd_media.sv", "is_d88"):
        "a mount writes it before `present` allows its use, and a reset keeps the mounted disk",
    ("src/pc9821/storage/pc9821_fdd_media.sv", "cls_2dd"):
        "a mount writes it before `present` allows its use, and a reset keeps the mounted disk",
    ("src/pc9821/storage/pc9821_fdd_media.sv", "cls_minor"):
        "a mount writes it before `present` allows its use, and a reset keeps the mounted disk",
    ("src/pc9821/storage/pc9821_fdd_media.sv", "cls_rpm1"):
        "a mount writes it before `present` allows its use, and a reset keeps the mounted disk",
    ("src/pc9821/storage/pc9821_fdd_media.sv", "fd_size"):
        "a mount writes it before `present` allows its use, and a reset keeps the mounted disk",
    ("src/pc9821/storage/pc9821_fdd_media.sv", "raw_hblk"):
        "a mount writes it before `present` allows its use, and a reset keeps the mounted disk",
    ("src/pc9821/storage/pc9821_fdd_media.sv", "raw_n"):
        "a mount writes it before `present` allows its use, and a reset keeps the mounted disk",
    ("src/pc9821/storage/pc9821_fdd_media.sv", "raw_sects"):
        "a mount writes it before `present` allows its use, and a reset keeps the mounted disk",
    ("src/pc9821/storage/pc9821_fdd_media.sv", "raw_tracks"):
        "a mount writes it before `present` allows its use, and a reset keeps the mounted disk",
}

RESET = r"(?:\b\w*(?:reset|rst|init_n)\w*|\bpor\b)"
LITERAL = r"(?:\d*'s?[bdh][0-9a-fA-F_]+|\d+|\{[^{}]*\{\s*\d*'s?[bdh][0-9a-fA-F_]+\s*\}\s*\}|[A-Z][A-Z0-9_]+)"


def blank(text: str) -> str:
    """Comments, strings and simulation-only code blanked, line numbers kept."""
    def spaces(m: re.Match) -> str:
        return re.sub(r"[^\n]", " ", m.group(0))
    text = re.sub(r"//\s*synthesis translate_off.*?//\s*synthesis translate_on", spaces, text, flags=re.S)
    return re.sub(r'//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\\n])*"', spaces, text, flags=re.S)


def statement(t: str, i: int) -> int:
    """The end of the statement that starts at i."""
    while i < len(t) and t[i].isspace():
        i += 1
    if re.match(r"begin\b", t[i:i + 6]):
        depth = 0
        for m in re.finditer(r"\b(begin|end)\b", t[i:]):
            depth += 1 if m[1] == "begin" else -1
            if depth == 0:
                return i + m.end()
        return len(t)
    if m := re.match(r"(?:unique\s+)?case[xz]?\b", t[i:]):
        m = re.search(r"\bendcase\b", t[i:])
        return i + m.end() if m else len(t)
    if m := re.match(r"(?:if|for|while|repeat)\s*\(", t[i:]):
        j, depth = i + m.end(), 1
        while depth and j < len(t):
            depth += (t[j] == "(") - (t[j] == ")")
            j += 1
        end = statement(t, j)
        if k := re.match(r"\s*else\b", t[end:]):
            end = statement(t, end + k.end())
        return end
    j = t.find(";", i)
    return len(t) if j < 0 else j + 1


ASSIGN = re.compile(r"(?:(?<=[;)\s:])|^)([A-Za-z_]\w*)\s*((?:\[[^\];]*\]\s*)*)<=(?!=)\s*([^;]*);")


def findings(path: str, raw: str) -> list[tuple[int, str]]:
    t = blank(raw)
    literal: dict[str, int] = {}
    known: set[str] = set()
    for m in re.finditer(r"\balways(?:_ff)?\s*@\s*\([^)]*edge[^)]*\)", t):
        body = t[m.end():statement(t, m.end())]
        base = m.end()
        # the second edge of `@(posedge clk or negedge go)` is a reset whatever its name
        edges = re.findall(r"edge\s+(\w+)", m[0])
        reset = "|".join([RESET] + [rf"\b{e}\b" for e in edges[1:]])
        for a in ASSIGN.finditer(body):
            name, rhs = a[1], a[3].strip()
            if re.search(RESET, rhs):
                known.add(name)
            if re.fullmatch(LITERAL, rhs):
                literal.setdefault(name, t[:base + a.start(1)].count("\n") + 1)
        for r in re.finditer(r"\bif\s*\(", body):
            j, depth = r.end(), 1
            while depth and j < len(body):
                depth += (body[j] == "(") - (body[j] == ")")
                j += 1
            if re.search(reset, body[r.end():j - 1]):
                known |= {a[1] for a in ASSIGN.finditer(body[j:statement(body, j)] + " ")}
    for m in re.finditer(r"\binitial\b", t):
        known |= set(re.findall(r"\b([A-Za-z_]\w*)\s*(?:\[[^\];]*\]\s*)*<?=(?!=)", t[m.end():statement(t, m.end())]))
    for m in re.finditer(r"\b(?:reg|logic|integer|int|bit)\b([^;]*);", t):
        known |= set(re.findall(r"([A-Za-z_]\w*)\s*(?:\[[^\]]*\]\s*)*=(?!=)", m[1]))
    return sorted((line, name) for name, line in literal.items() if name not in known)


def scan() -> tuple[list[str], int]:
    files = [p for p in sorted((ROOT / "src").rglob("*")) if p.suffix in (".v", ".sv")] + [ROOT / "z486_mister.sv"]
    bad, used, n = [], set(), 0
    for p in files:
        rel = str(p.relative_to(ROOT))
        if rel.startswith(("src/z486/", "src/opna/jt")):
            continue
        n += 1
        for line, name in findings(rel, p.read_text(errors="replace")):
            if (rel, name) in ALLOWED:
                used.add((rel, name))
            else:
                bad.append(f"{rel}:{line}: {name} holds state but has no reset and no initial value")
    bad += [f"ALLOWED names {f} {r}, which needs no exception" for f, r in ALLOWED if (f, r) not in used]
    return bad, n


def selftest() -> int:
    def mod(decl: str, body: str) -> str:
        return f"module m(input clk, input reset);\n{decl}\nalways @(posedge clk) begin\n{body}\nend\nendmodule\n"
    go = "if (go) busy <= 1'b1;"
    cases = [
        ("no reset, no initial value", mod("reg busy;", go), ["busy"]),
        ("reset under an if", mod("reg busy;", f"if (reset) busy <= 1'b0; else {go}"), []),
        ("active-low reset in a begin block", mod("reg busy;", f"if (!rst_n) begin busy <= 1'b0; end else {go}"), []),
        ("reset in the expression", mod("reg busy;", "busy <= reset ? 1'b0 : n; " + go), []),
        ("initial value on the declaration", mod("reg busy = 1'b0;", go), []),
        ("initial block", mod("reg busy; initial begin busy = 1'b0; end", go), []),
        ("the reset branch misses one of two", mod("reg busy, q;", f"if (reset) q <= 1'b0; else begin q <= 1'b1; {go} end"), ["busy"]),
        ("an asynchronous clear", mod("reg busy;", "end always @(posedge clk or negedge ok) begin if (!ok) busy <= 1'b0; else "
                                      "busy <= 1'b1;"), []),
        ("data only", mod("reg [7:0] d;", "d <= din;"), []),
        ("a state parameter", mod("reg [1:0] st;", "case (st) S_A: if (go) st <= S_B; endcase"), ["st"]),
        ("simulation only", mod("reg busy;", "// synthesis translate_off\n" + go + "\n// synthesis translate_on"), []),
        ("a comparison is no assignment", mod("reg a;", "if (a <= 1) x = 1;"), []),
    ]
    failed = 0
    for name, text, want in cases:
        got = [r for _, r in findings("m.sv", text)]
        if got != want:
            failed += 1
            print(f"FAIL {name}: got {got}, want {want}")
    print(f"check_reset_coverage --selftest: {'FAIL' if failed else 'PASS'} ({len(cases)} cases)")
    return 1 if failed else 0


def main() -> int:
    if "--selftest" in sys.argv[1:]:
        return selftest()
    bad, n = scan()
    for b in bad:
        print(b)
    print(f"check_reset_coverage: {'FAIL' if bad else 'PASS'} ({n} files, {len(ALLOWED)} exceptions, {len(bad)} findings)")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
