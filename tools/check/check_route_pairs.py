#!/usr/bin/env python3
"""Every PAIR of memory routes that could act on one request must be named.

pc9821_memory_subsystem.sv arbitrates its routes onto one shared backend; the checks that catch two
routes acting on one request are hand-written lists of pairs, and a pair missing from a disjunction
is invisible. This derives the C(n,2) pair set per vocabulary and fails on any pair not named:

  RESPONDERS       win/open/gvram/peg/map, signals <route>_cpu_ready / _cpu_resp_valid: 10 pairs
  ADDRESS ROUTES   tram/cg_win/open/gvram/peg_reg overlap pairs plus map against each: 15 pairs

A pair (A,B) is named by a term holding both as conjuncts: `A && B`, or `A && (B || C)`, which
names (A,B) and (A,C) but not (B,C).

Run: python3 tools/check/check_route_pairs.py [--selftest]
"""
import itertools
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
SRC = ROOT / "src/pc9821/core/pc9821_memory_subsystem.sv"

RESP_ROUTES = ["win", "open", "gvram", "peg", "map"]
RESP_SUFFIXES = ["_cpu_ready", "_cpu_resp_valid"]
NOT_RESP_ROUTES = {"grcg", "egc"}

SELECT_SIGNALS = {
    "tram":    "tram_select",
    "cg_win":  "cg_win_select",
    "open":    "open_select",
    "gvram":   "gvram_select",
    "peg_reg": "peg_reg_select",
    "map":     "map_valid",
}


def split_top(text: str, sep: str) -> list:
    """Split on sep at parenthesis depth 0 only."""
    parts, depth, cur = [], 0, []
    i = 0
    while i < len(text):
        if text.startswith(sep, i) and depth == 0:
            parts.append("".join(cur))
            cur = []
            i += len(sep)
            continue
        c = text[i]
        if c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
        cur.append(c)
        i += 1
    parts.append("".join(cur))
    return parts


def assertion_region(text: str) -> str:
    """The trailing `ifdef VERILATOR block, comments stripped, where every route check lives."""
    at = text.rfind("`ifdef VERILATOR")
    region = text[at:] if at >= 0 else text
    region = re.sub(r"/\*.*?\*/", " ", region, flags=re.S)
    return re.sub(r"//[^\n]*", "", region)


def statement_after(text: str, at: int) -> str:
    """The statement an `if (...)` governs: a whole begin/end block, or up to its `;`."""
    m = re.match(r"\s*begin\b", text[at:])
    if not m:
        semi = text.find(";", at)
        return text[at:semi if semi >= 0 else len(text)]
    depth = 0
    for w in re.finditer(r"\b(begin|end)\b", text[at:]):
        depth += 1 if w.group(1) == "begin" else -1
        if depth == 0:
            return text[at:at + w.end()]
    return text[at:]


def all_conditions(text: str, fatal_only: bool = True) -> list:
    """Every paren-balanced `if (...)` condition in text; with fatal_only, only those whose statement is `$fatal`."""
    out = []
    for m in re.finditer(r"\bif \(", text):
        open_paren = m.end() - 1
        depth = 0
        for i in range(open_paren, len(text)):
            c = text[i]
            if c == "(":
                depth += 1
            elif c == ")":
                depth -= 1
                if depth == 0:
                    if not fatal_only or "$fatal" in statement_after(text, i + 1):
                        out.append(text[open_paren + 1:i])
                    break
    return out


def enclosing_condition(text: str, token: str) -> str | None:
    """The last `if (...)` condition that mentions token."""
    found = [c for c in all_conditions(text) if token in c]
    return found[-1] if found else None


def strip_outer(text: str) -> str:
    t = text.strip()
    while t.startswith("(") and t.endswith(")") and \
            split_top(t[1:-1], "||") == [t[1:-1]]:
        t = t[1:-1].strip()
    return t


def routes_in(term: str, signals: dict) -> set:
    """Route names whose signal appears in this term."""
    return {r for r, s in signals.items()
            if re.search(r"\b" + re.escape(s) + r"\b", term)}


def covered_pairs(cond: str, signals: dict) -> set:
    """Pairs of routes this condition can see, for one signal vocabulary."""
    pairs = set()
    for term in split_top(cond, "||"):
        t = strip_outer(term)
        if not t:
            continue
        groups = [routes_in(g, signals) for g in re.findall(r"\(([^()]*)\)", t)
                  if "||" in g]
        top_text = t
        for g in re.findall(r"\(([^()]*)\)", t):
            if "||" in g:
                top_text = top_text.replace("(" + g + ")", " ")
        top = routes_in(top_text, signals)
        if len(top) >= 2:
            for a, b in itertools.combinations(sorted(top), 2):
                pairs.add((a, b))
        for g in groups:
            for a in top:
                for b in g:
                    if a != b:
                        pairs.add(tuple(sorted((a, b))))
    return pairs


def all_pairs(routes) -> list:
    return list(itertools.combinations(routes, 2))


def missing_from(have: set, routes) -> list:
    return [f"{a} && {b}" for a, b in all_pairs(routes)
            if (a, b) not in have and (b, a) not in have]


def main() -> int:
    if "--selftest" in sys.argv[1:]:
        return selftest()
    return check(SRC.read_text())


def check(text: str) -> int:
    region = assertion_region(text)
    problems = []

    for suffix in RESP_SUFFIXES:
        seen = {m for m in re.findall(r"\b([a-z_]+)" + re.escape(suffix) + r"\b", text)
                if m not in NOT_RESP_ROUTES}
        if seen != set(RESP_ROUTES):
            problems.append(
                f"responder{suffix}: the file has signals for {sorted(seen)}, but this "
                f"check knows {RESP_ROUTES} -- a route was added or renamed")

    for suffix in RESP_SUFFIXES:
        sig = {r: r + suffix for r in RESP_ROUTES}
        cond = enclosing_condition(region, sig["gvram"])
        if cond is None:
            problems.append(f"responder{suffix}: no check condition found using {sig['gvram']}")
            continue
        have = {(a, b) for (a, b) in covered_pairs(cond, sig) if a != b}
        missing = missing_from(have, RESP_ROUTES)
        label = suffix.lstrip("_")
        if missing:
            problems.append(
                f"responder {label}: {len(missing)} of {len(all_pairs(RESP_ROUTES))} pairs "
                f"cannot be seen by this check: " + ", ".join(missing))
        else:
            print(f"  responder {label:14s} names all {len(all_pairs(RESP_ROUTES))} route pairs")

    absent = [s for s in SELECT_SIGNALS.values() if not re.search(r"\b" + s + r"\b", text)]
    if absent:
        problems.append(f"address routes: select signal(s) {absent} not present at all")
    unknown = {m for m in re.findall(r"\b([a-z_]+_select)\b", text)
               if m not in SELECT_SIGNALS.values()}
    if unknown:
        problems.append(
            f"address routes: {sorted(unknown)} look like route selects this check does not "
            f"know -- a route was added or renamed")

    sel_have = set()
    for cond in all_conditions(region):
        if routes_in(cond, SELECT_SIGNALS):
            sel_have |= covered_pairs(cond, SELECT_SIGNALS)
    sel_have = {(a, b) for (a, b) in sel_have if a != b}
    sel_missing = missing_from(sel_have, list(SELECT_SIGNALS))
    if sel_missing:
        problems.append(
            f"address routes: {len(sel_missing)} of {len(all_pairs(SELECT_SIGNALS))} select "
            f"pairs cannot be seen by the checks: " + ", ".join(sel_missing))
    else:
        print(f"  address routes         names all {len(all_pairs(SELECT_SIGNALS))} route pairs")

    if problems:
        print("ROUTE-PAIR COVERAGE: FAIL", file=sys.stderr)
        for p in problems:
            print(f"  FAIL {p}", file=sys.stderr)
        return 1
    print(f"ROUTE-PAIR COVERAGE: PASS ({len(RESP_ROUTES)} responders "
          f"({len(all_pairs(RESP_ROUTES))} pairs, {len(RESP_SUFFIXES)} checks), "
          f"{len(SELECT_SIGNALS)} address routes ({len(all_pairs(SELECT_SIGNALS))} pairs))")
    return 0


def selftest() -> int:
    """Plant each defect the check exists for in a copy of the real source; each must fail."""
    import contextlib
    import io
    text = SRC.read_text()

    def verdict(t: str) -> int:
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            return check(t)

    assert verdict(text) == 0, "the unmodified source must pass"
    at = text.rfind("`ifdef VERILATOR")
    assert verdict(text[:at] + "  wire xyz_cpu_ready, xyz_cpu_resp_valid;\n" + text[at:]) == 1, \
        "a new route with a new name must fail"
    drop = "(peg_reg_select && gvram_select))"
    assert drop in text, "selftest anchor moved: re-point it"
    cut = text.replace(drop, "1'b0)", 1)
    assert verdict(cut) == 1, "a dropped select pair must fail"
    tail = cut.rindex("endmodule")
    masked = cut[:tail] + ("  always @(posedge clk) if (peg_reg_select && gvram_select) "
                           "dbg_n <= dbg_n + 1;\n") + cut[tail:]
    assert verdict(masked) == 1, "a non-check `if` must not cover a dropped pair"
    print("check_route_pairs selftest: PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
