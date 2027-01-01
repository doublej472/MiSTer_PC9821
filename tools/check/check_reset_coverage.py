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
    ("src/memory/sdram.v", "be_buf"):
        "request payload latched in IDLE before ACT/RMW_RD/WR reads it",
    ("src/memory/sdram.v", "gk_rtot"):
        "gather read count latched in ACT before GATH_WR reads it",
    ("src/memory/sdram.v", "gk_wtot"):
        "gather write count latched in ACT before GATH_WR reads it",
    ("src/memory/sdram.v", "rd_col_base"):
        "read column base latched on request accept/ACT before RD reads it",
    ("src/memory/sdram.v", "req_wr_buf"):
        "request write flag latched in IDLE before ACT reads it",
    ("src/pc9821/core/pc9821_rhythm_loader.sv", "waddr"):
        "holds the boot0.rom download pointer across reset (`if (reset && !write)`)",
    ("src/pc9821/core/pc9821_rhythm_loader.sv", "wdata"):
        "holds the boot0.rom download word across reset (`if (reset && !write)`)",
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

RESET = r"\b(?:(?:[a-z0-9_]*_)?(?:[as]?resetn?|[as]?rstn?|init_n)(?:_[a-z0-9_]*)?|por)\b"
LITERAL = r"(?:\d*'s?[bdh][0-9a-fA-F_]+|\d+|\{[^{}]*\{\s*\d*'s?[bdh][0-9a-fA-F_]+\s*\}\s*\}|[A-Z][A-Z0-9_]+)"


def blank(text: str) -> str:
    """Comments, strings, preprocessor directives and simulation-only code blanked, line numbers kept."""
    def spaces(m: re.Match) -> str:
        return re.sub(r"[^\n]", " ", m.group(0))
    text = re.sub(r"//\s*synthesis translate_off.*?//\s*synthesis translate_on", spaces, text, flags=re.S)
    text = re.sub(r'//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\\n])*"', spaces, text, flags=re.S)
    out, skip, depth = [], False, 0
    for ln in text.split("\n"):
        s = ln.strip()
        if not skip and re.match(r"`ifdef\s+(?:VERILATOR|SIMULATION)\b|`ifndef\s+SYNTHESIS\b", s):
            skip, depth = True, 1
            out.append(" " * len(ln))
            continue
        if skip:
            if re.match(r"`if(?:n?def)?\b", s):
                depth += 1
            elif re.match(r"`endif\b", s):
                depth -= 1
                if depth == 0:
                    skip = False
            elif depth == 1 and re.match(r"`else\b", s):
                skip = False
            out.append(" " * len(ln))
            continue
        if re.match(r"`(?:ifdef|ifndef|elsif|else|endif)\b", s):
            out.append(" " * len(ln))
        else:
            out.append(ln)
    return "\n".join(out)


def _strip_cond_parens(t: str) -> str:
    """Blank condition/header (...) of if/for/while/repeat/case (keeping newlines) so
    comparisons like `for (n = 0; n <= NE; n = n + 1)` are not misread as `<=` assigns."""
    chars = list(t)
    for m in re.finditer(r"\b(?:if|for|while|repeat|(?:(?:unique|priority)\s+)?case[xz]?)\s*\(", t):
        j, depth = m.end() - 1, 0
        while j < len(t):
            if t[j] == "(":
                depth += 1
            elif t[j] == ")":
                depth -= 1
                if depth == 0:
                    chars[j] = " "
                    break
            if chars[j] != "\n":
                chars[j] = " "
            j += 1
    return "".join(chars)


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
COMB_ASSIGN = re.compile(r"(?:(?<=[;)\s:])|^)([A-Za-z_]\w*)\s*(?:\[[^\];]*\]\s*)*=(?!=)\s*([^;]*);")


def _strip_outer_parens(s: str) -> str:
    s = s.strip()
    while s.startswith("(") and s.endswith(")"):
        d, ok = 0, True
        for k, c in enumerate(s):
            d += (c == "(") - (c == ")")
            if d == 0 and k < len(s) - 1:
                ok = False
                break
        if not ok:
            break
        s = s[1:-1].strip()
    return s


def _split_top_op(expr: str, ops: tuple[str, ...]) -> list[str]:
    parts, depth, cur, i = [], 0, [], 0
    while i < len(expr):
        ch = expr[i]
        if ch in "([{":
            depth += 1; cur.append(ch); i += 1
        elif ch in ")]}":
            depth -= 1; cur.append(ch); i += 1
        elif depth == 0:
            matched = None
            for op in ops:
                if expr.startswith(op, i):
                    if op == "&" and expr.startswith("&&", i):
                        continue
                    if op == "|" and expr.startswith("||", i):
                        continue
                    matched = op
                    break
            if matched:
                parts.append("".join(cur)); cur = []; i += len(matched)
            else:
                cur.append(ch); i += 1
        else:
            cur.append(ch); i += 1
    parts.append("".join(cur))
    return parts


def _split_ternary(expr: str) -> tuple[str, str, str] | None:
    expr = _strip_outer_parens(expr)
    depth, qpos, tdepth = 0, -1, 0
    for i, ch in enumerate(expr):
        if ch in "([{":
            depth += 1
        elif ch in ")]}":
            depth -= 1
        elif depth == 0:
            if ch == "?":
                if qpos < 0:
                    qpos = i
                else:
                    tdepth += 1
            elif ch == ":" and qpos >= 0:
                if tdepth == 0:
                    return expr[:qpos].strip(), expr[qpos + 1:i].strip(), expr[i + 1:].strip()
                tdepth -= 1
    return None


def _parse_reset_atom(s: str, reset_re: str) -> tuple[bool, str] | None:
    """If s is a pure reset test (e.g. `!reset`, `rst_n`, `rst_q[0] == 1'b1`), return (negated, name)."""
    s = _strip_outer_parens(s)
    m = re.fullmatch(
        rf"([!~])?\s*({reset_re})(?:\s*\[[^\]]+\])?(?:\s*([=!]==?)\s*(1'b[01]|[01]))?", s
    )
    if not m:
        return None
    neg = bool(m.group(1))
    name = m.group(2)
    cmp_op, cmp_val = m.group(3), m.group(4)
    if cmp_op is not None:
        val_zero = cmp_val.endswith("0")
        eq = cmp_op.startswith("=")
        if (eq and val_zero) or (not eq and not val_zero):
            neg = not neg
    return neg, name


def _is_active_low_name(name: str) -> bool:
    return bool(re.search(r"(?:reset|rst|init)_?n(?:_|$)", name))


def _rhs_uncond_reset(rhs: str, reset_re: str, target_name: str) -> bool:
    """True only when rhs unconditionally forces target_name to a known value on reset."""
    rhs = _strip_outer_parens(rhs)
    tern = _split_ternary(rhs)
    if tern is not None:
        cond, t_arm, f_arm = tern
        if _uncond_reset(cond, reset_re):
            return True
        t_ok = (bool(re.fullmatch(LITERAL, _strip_outer_parens(t_arm)))
                or _rhs_uncond_reset(t_arm, reset_re, target_name))
        if t_ok and _rhs_uncond_reset(f_arm, reset_re, target_name):
            return True
    and_parts = _split_top_op(rhs, ("&&", "&"))
    if len(and_parts) > 1:
        for p in and_parts:
            atom = _parse_reset_atom(p, reset_re)
            if atom is not None and atom[0] != _is_active_low_name(atom[1]):
                return True
    or_parts = _split_top_op(rhs, ("||", "|"))
    if len(or_parts) > 1:
        for p in or_parts:
            atom = _parse_reset_atom(p, reset_re)
            if atom is not None and atom[0] == _is_active_low_name(atom[1]):
                return True
    atom = _parse_reset_atom(rhs, reset_re)
    if atom is not None and atom[1] != target_name:
        return True
    if re.fullmatch(rf"\{{\s*[^}}]+\{{\s*(?:{reset_re})\s*\}}\s*\}}", rhs):
        return True
    return False


def _uncond_assigned_in(stmt_text: str, blocking: bool = False) -> set[str]:
    """Registers unconditionally assigned in stmt_text (non-blocking by default, blocking if set).
    Recurses into begin..end and for(...) loops; intersects if/else only when else is present;
    does not credit nested if-without-else or case branches."""
    t = stmt_text
    i, end_limit = 0, len(t)
    while i < end_limit and t[i].isspace():
        i += 1
    if i >= end_limit:
        return set()
    if re.match(r"begin\b", t[i:i + 6]):
        i += 5
        m_lbl = re.match(r"\s*:\s*\w+", t[i:])
        if m_lbl:
            i += m_lbl.end()
        m_end = re.search(r"\bend\b\s*$", t)
        if m_end:
            end_limit = m_end.start()
        out: set[str] = set()
        while i < end_limit:
            while i < end_limit and t[i].isspace():
                i += 1
            if i >= end_limit:
                break
            nxt = statement(t, i)
            if nxt <= i:
                break
            out |= _uncond_assigned_in(t[i:nxt], blocking=blocking)
            i = nxt
        return out
    if m := re.match(r"for\s*\(", t[i:]):
        j, depth = i + m.end(), 1
        while depth and j < end_limit:
            depth += (t[j] == "(") - (t[j] == ")")
            j += 1
        return _uncond_assigned_in(t[j:statement(t, j)], blocking=blocking)
    if m := re.match(r"if\s*\(", t[i:]):
        j, depth = i + m.end(), 1
        while depth and j < end_limit:
            depth += (t[j] == "(") - (t[j] == ")")
            j += 1
        then_end = statement(t, j)
        k = re.match(r"\s*else\b", t[then_end:end_limit])
        if not k:
            return set()
        else_start = then_end + k.end()
        else_end = statement(t, else_start)
        return (_uncond_assigned_in(t[j:then_end], blocking=blocking)
                & _uncond_assigned_in(t[else_start:else_end], blocking=blocking))
    if re.match(r"(?:(?:unique|priority)\s+)?case[xz]?\b", t[i:]):
        return set()
    if re.match(r"(?:while|repeat)\s*\(", t[i:]):
        return set()
    pat = COMB_ASSIGN if blocking else ASSIGN
    a = pat.match(t[i:])
    if a:
        return {a[1]}
    if blocking and t[i:i + 1] == "{":
        mc = re.match(r"\{([^}]*)\}\s*=(?!=)", t[i:])
        if mc:
            return set(re.findall(r"\b([A-Za-z_]\w*)\b", mc.group(1)))
    return set()


def _top_level_uncond_assigns(stmt_text: str) -> list[tuple[str, str]]:
    """Top-level unconditional non-blocking assignments (name, rhs) in an always body."""
    t = stmt_text
    i, end_limit = 0, len(t)
    while i < end_limit and t[i].isspace():
        i += 1
    if i >= end_limit:
        return []
    if re.match(r"begin\b", t[i:i + 6]):
        i += 5
        m_lbl = re.match(r"\s*:\s*\w+", t[i:])
        if m_lbl:
            i += m_lbl.end()
        m_end = re.search(r"\bend\b\s*$", t)
        if m_end:
            end_limit = m_end.start()
        out: list[tuple[str, str]] = []
        while i < end_limit:
            while i < end_limit and t[i].isspace():
                i += 1
            if i >= end_limit:
                break
            nxt = statement(t, i)
            if nxt <= i:
                break
            out.extend(_top_level_uncond_assigns(t[i:nxt]))
            i = nxt
        return out
    if re.match(r"(?:if|for|while|repeat|(?:(?:unique|priority)\s+)?case[xz]?)\b", t[i:]):
        return []
    a = ASSIGN.match(t[i:])
    if a:
        return [(a[1], a[3].strip())]
    return []


def _has_literal_rhs(expr: str) -> bool:
    expr = _strip_outer_parens(expr)
    if re.fullmatch(LITERAL, expr):
        return True
    tern = _split_ternary(expr)
    if tern is not None:
        return _has_literal_rhs(tern[1]) or _has_literal_rhs(tern[2])
    return False


def _uncond_reset(cond: str, reset_re: str) -> bool:
    """True only when at least one top-level ||/| disjunct of cond is a pure reset test."""
    parts, depth, cur = [], 0, []
    i = 0
    while i < len(cond):
        ch = cond[i]
        if ch == "(":
            depth += 1; cur.append(ch); i += 1
        elif ch == ")":
            depth -= 1; cur.append(ch); i += 1
        elif depth == 0 and (cond[i:i + 2] == "||" or (ch == "|" and cond[i:i + 2] != "||")):
            parts.append("".join(cur)); cur = []
            i += 2 if cond[i:i + 2] == "||" else 1
        else:
            cur.append(ch); i += 1
    parts.append("".join(cur))
    for p in parts:
        p = p.strip()
        while p.startswith("(") and p.endswith(")"):
            # strip outer redundant parens only if balanced
            d, ok = 0, True
            for k, c in enumerate(p):
                d += (c == "(") - (c == ")")
                if d == 0 and k < len(p) - 1:
                    ok = False
                    break
            if not ok:
                break
            p = p[1:-1].strip()
        if re.fullmatch(
            rf"[!~]?\s*(?:{reset_re})(?:\s*\[[^\]]+\])?(?:\s*[=!]==?\s*(?:1'b[01]|[01]))?", p
        ):
            return True
    return False


def _top_level_ifs(body: str) -> list[tuple[str, str]]:
    """Return (cond, then_body) only for top-level if statements in an always body."""
    i = 0
    while i < len(body) and body[i].isspace():
        i += 1
    if re.match(r"begin\b", body[i:i + 6]):
        i += 5
        m_lbl = re.match(r"\s*:\s*\w+", body[i:])
        if m_lbl:
            i += m_lbl.end()
        m_end = re.search(r"\bend\b\s*$", body)
        end_limit = m_end.start() if m_end else len(body)
    else:
        end_limit = len(body)
    ifs: list[tuple[str, str]] = []
    while i < end_limit:
        while i < end_limit and body[i].isspace():
            i += 1
        if i >= end_limit:
            break
        if m := re.match(r"if\s*\(", body[i:]):
            j, depth = i + m.end(), 1
            while depth and j < end_limit:
                depth += (body[j] == "(") - (body[j] == ")")
                j += 1
            then_end = statement(body, j)
            ifs.append((body[i + m.end():j - 1], body[j:then_end]))
            i = statement(body, i)
        else:
            nxt = statement(body, i)
            if nxt <= i:
                break
            i = nxt
    return ifs


def _module_findings(mt: str, base_lines: int) -> list[tuple[int, str]]:
    literal: dict[str, int] = {}
    known: set[str] = set()
    # Two-process FSM tracking: map each combinational var assigned a literal to the identifiers
    # read in its combinational block, and track combinational vars unconditionally reset under if(reset).
    comb_literal_reads: dict[str, set[str]] = {}
    comb_reset: set[str] = set()
    for m in re.finditer(r"\balways(?:_comb\b|\s*@\s*\(\s*\*\s*\)|\s*@\s*\*)", mt):
        raw_cbody = mt[m.end():statement(mt, m.end())]
        cbody = _strip_cond_parens(raw_cbody)
        block_reads = set(re.findall(r"\b[A-Za-z_]\w*\b", raw_cbody))
        for a in COMB_ASSIGN.finditer(cbody):
            cname, crhs = a[1], a[2].strip()
            if _has_literal_rhs(crhs):
                comb_literal_reads.setdefault(cname, set()).update(block_reads)
        for cond, then_body in _top_level_ifs(raw_cbody):
            if _uncond_reset(cond, RESET):
                comb_reset |= _uncond_assigned_in(then_body, blocking=True)
    for m in re.finditer(r"\balways(?:_ff)?\s*@\s*\([^)]*edge[^)]*\)", mt):
        body = mt[m.end():statement(mt, m.end())]
        base = m.end()
        # the second edge of `@(posedge clk or negedge go)` is a reset whatever its name
        edges = re.findall(r"edge\s+(\w+)", m[0])
        reset = "|".join([RESET] + [rf"\b{e}\b" for e in edges[1:]])
        uncond_pairs = _top_level_uncond_assigns(body)
        uncond_set = set(uncond_pairs)
        for name, rhs in uncond_pairs:
            if _rhs_uncond_reset(rhs, reset, name) or rhs in comb_reset:
                known.add(name)
        scan_body = _strip_cond_parens(body)
        for a in ASSIGN.finditer(scan_body):
            name, rhs = a[1], a[3].strip()
            is_two_proc = (
                rhs in comb_literal_reads
                and rhs != name
                and (name in comb_literal_reads[rhs] or (name, rhs) not in uncond_set)
            )
            if re.fullmatch(LITERAL, rhs) or is_two_proc:
                literal.setdefault(name, base_lines + mt[:base + a.start(1)].count("\n") + 1)
        for cond, then_body in _top_level_ifs(body):
            if _uncond_reset(cond, reset):
                known |= _uncond_assigned_in(then_body)
    for m in re.finditer(r"\binitial\b", mt):
        known |= set(re.findall(r"\b([A-Za-z_]\w*)\s*(?:\[[^\];]*\]\s*)*<?=(?!=)", mt[m.end():statement(mt, m.end())]))
    for m in re.finditer(r"\b(?:reg|logic|integer|int|bit)\b([^;]*);", mt):
        known |= set(re.findall(r"([A-Za-z_]\w*)\s*(?:\[[^\]]*\]\s*)*=(?!=)", m[1]))
    return [(line, name) for name, line in literal.items() if name not in known]


def findings(path: str, raw: str) -> list[tuple[int, str]]:
    t = blank(raw)
    spans = [(m.start(), m.end()) for m in re.finditer(r"\bmodule\s+[A-Za-z_]\w*\b.*?\bendmodule\b", t, re.S)]
    if not spans:
        spans = [(0, len(t))]
    out: list[tuple[int, str]] = []
    for ms, me in spans:
        out.extend(_module_findings(t[ms:me], t[:ms].count("\n")))
    return sorted(out)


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
        ("conditional reset conjunct is not unconditional reset", mod("reg busy;", f"if (reset && !busy) busy <= 1'b0; else {go}"), ["busy"]),
        ("bitwise-and reset is not unconditional reset", mod("reg busy;", f"if (reset & en) busy <= 1'b0; else {go}"), ["busy"]),
        ("non-reset substring like first/burst is not a reset", mod("reg busy;", f"if (first) busy <= 1'b0; else {go}"), ["busy"]),
        ("nested if (reset) inside conditional block is not unconditional", mod("reg busy;", f"if (en) begin if (reset) busy <= 1'b0; else {go} end"), ["busy"]),
        ("indexed reset vector is recognized", mod("reg busy;", f"if (rst_q[0]) busy <= 1'b0; else {go}"), []),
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
        ("cross-module init does not excuse second module",
         mod("reg busy = 1'b0;", go) + "\n" + mod("reg busy;", go).replace("module m(", "module m2("),
         ["busy"]),
        ("nested if inside reset body is not unconditional reset",
         mod("reg busy;", f"if (reset) begin if (en) busy <= 1'b0; end else {go}"), ["busy"]),
        ("nested case inside reset body is not unconditional reset",
         mod("reg busy;", f"if (reset) begin case (sel) 1'b0: busy <= 1'b0; endcase end else {go}"), ["busy"]),
        ("nested if/else assigning in both arms inside reset body is unconditional",
         mod("reg busy;", f"if (reset) begin if (cfg) busy <= 1'b0; else busy <= 1'b1; end else {go}"), []),
        ("gated RHS ternary reset inside if is not unconditional",
         mod("reg busy;", f"if (en) busy <= reset ? 1'b0 : 1'b1; {go}"), ["busy"]),
        ("nested gated ternary RHS reset is not unconditional",
         mod("reg busy;", f"busy <= en ? (reset ? 1'b0 : d) : busy; {go}"), ["busy"]),
        ("wrong-polarity AND with active-high reset is not a clear",
         mod("reg busy;", f"busy <= a & reset; {go}"), ["busy"]),
        ("self-referential rst_ counter is not a reset",
         mod("reg [4:0] rst_cnt;", "rst_cnt <= rst_cnt - 5'd1; if (go) rst_cnt <= 5'd10;"), ["rst_cnt"]),
        ("top-level ungated !reset && expr clears register",
         mod("reg busy;", f"busy <= !reset && n; {go}"), []),
        ("two-process FSM without reset is flagged",
         "module fsm(input clk, input go);\nreg [1:0] st, st_next;\n"
         "always @(*) begin st_next = st; if (go) st_next = S_RUN; end\n"
         "always @(posedge clk) st <= st_next;\nendmodule\n", ["st"]),
        ("two-process FSM with reset is clean",
         "module fsm(input clk, input reset, input go);\nreg [1:0] st, st_next;\n"
         "always @(*) begin st_next = st; if (go) st_next = S_RUN; end\n"
         "always @(posedge clk) if (reset) st <= S_IDLE; else st <= st_next;\nendmodule\n", []),
        ("two-process FSM reset inside always @* is clean",
         "module fsm(input clk, input reset, input go);\nreg [1:0] st, st_next;\n"
         "always @(*) begin st_next = st; if (go) st_next = S_RUN; if (reset) st_next = S_IDLE; end\n"
         "always @(posedge clk) st <= st_next;\nendmodule\n", []),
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
