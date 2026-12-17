#!/usr/bin/env python3
"""Prove a bench CAN FAIL: plant a mutation in a copy of one of its sources, require a FAIL.

Plants the breakage in a COPY of one source, runs the bench through tools/bench.py's
run_one_bench and reports KILLED / SURVIVED / BUILD-ERROR / STALE (`from` not exactly
once in the file) per mutant, after a CONTROL run of the unmutated bench that must PASS.

  tools/testing/mutate_bench.py BENCH --file SRC --from OLD --to NEW [--why TEXT]
  tools/testing/mutate_bench.py --plan FILE [--only BENCH ...]   several mutants at once, from an
                                                         untracked JSON list (.build/)
  tools/testing/mutate_bench.py --selftest                 the substitution rules (no Verilator)

SRC is a repo-relative path the bench builds. Exit 0 iff every control passed and every
mutant was KILLED; 2 when a selection runs nothing. Builds live under .build/mutate/<bench>/
and are removed afterwards unless --keep. Mutants are run while a bench is written or
strengthened and are not kept in the tree.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import bench  # noqa: E402
from proc import REPO_ROOT, die, have  # noqa: E402

MUT_ROOT = REPO_ROOT / ".build/mutate"


def apply_mutation(text: str, old: str, new: str) -> tuple[str | None, str]:
    """The mutated text, or None and why not. `old` must occur exactly once."""
    if old == new:
        return None, "`from` and `to` are identical: that is not a mutation"
    count = text.count(old)
    if count != 1:
        return None, f"`from` occurs {count} times (must be exactly once)"
    return text.replace(old, new, 1), ""


# Words a mutant may introduce that need not already be in the file it mutates.
HDL_WORDS = frozenset("""
    always always_comb always_ff always_latch and assign automatic begin bit byte case casex
    casez default else end endcase endfunction endgenerate for function generate genvar if
    initial inout input int integer localparam logic module negedge not or output parameter
    posedge reg signed unsigned wire xor xnor
""".split())
LITERAL = re.compile(r"\d*'[sS]?[bBoOdDhH][0-9a-fA-FxXzZ_?]+|\b\d[\d_]*(?:\.\d+)?\b")
STRING = re.compile(r'"(?:[^"\\]|\\.)*"')
COMMENT = re.compile(r"//[^\n]*|/\*.*?\*/", re.S)
IDENT = re.compile(r"(?<![\w$`'.])[A-Za-z_][A-Za-z0-9_]*")   # a.b.c: only its root a


def unknown_names(text: str, new: str) -> list[str]:
    """Identifiers `new` uses that `text` never mentions (a mutant naming a deleted signal
    cannot elaborate: it would report BUILD-ERROR, never KILLED)."""
    body = LITERAL.sub(" ", COMMENT.sub(" ", STRING.sub(" ", new)))
    known = set(IDENT.findall(text))
    return sorted({w for w in IDENT.findall(body) if w not in HDL_WORDS and w not in known})


def buildable(name: str, rel: str, files: list[str]) -> bool:
    """Is `rel` something this bench's build actually reads?"""
    if rel in files or rel == f"tests/pc9821/tb_pc9821_{name}.sv":
        return True
    return rel.endswith((".svh", ".vh")) and (REPO_ROOT / rel).parent in (
        bench.TB_DIR, bench.Z486, bench.X87)


def run(name: str, manifest: dict, run_dir: Path, substitute: dict | None) -> tuple[bool, str, str]:
    """(passed, why-not, log text)."""
    log_root = run_dir / "logs"
    _n, ok, _sec, detail = bench.run_one_bench(
        name, manifest,
        verilator_jobs=bench.env_int("VERILATOR_JOBS", 4),
        vflags=os.environ.get("VFLAGS", "-O2"),
        build_timeout=bench.env_int("BUILD_TIMEOUT_INT", 900),
        run_timeout=bench.env_int("BENCH_TIMEOUT_INT", 600),
        verbose=False, substitute=substitute, run_dir=run_dir, log_root=log_root)
    log = log_root / f"bench-{name}.log"
    return ok, detail, log.read_text() if log.exists() else ""


def first_failure_line(log: str) -> str:
    for line in log.splitlines():
        low = line.lower()
        if (line.lstrip().startswith(("FAIL", "MISMATCH")) or "%Fatal" in line
                or ": FAIL" in line or "timed out" in low):
            return line.strip()[:160]
    return ""


def mutate_bench(name: str, mutants: list[dict], manifest: dict, keep: bool) -> list[tuple]:
    """Run the control, then each mutant. Returns (label, verdict, detail) rows."""
    rows = []
    entry = manifest.get(name)
    if entry is None:
        return [(f"{name}", "ERROR", "no such bench")]
    files = entry[2]
    base = MUT_ROOT / name
    obj_dir = base / "build"          # one object dir: the mutants rebuild incrementally
    try:
        ok, detail, _log = run(name, manifest, obj_dir, None)
        rows.append((f"{name} control", "PASS" if ok else "CONTROL-FAILS", detail))
        if not ok:
            return rows
        for i, m in enumerate(mutants):
            label = f"{name} #{i} {m['file']}: {m.get('why', '')}".rstrip(": ")
            rel = m["file"]
            if not buildable(name, rel, files):
                rows.append((label, "ERROR", f"{rel} is not built by this bench"))
                continue
            src = REPO_ROOT / rel
            text = src.read_text()
            mutated, why = apply_mutation(text, m["from"], m["to"])
            if mutated is None:
                rows.append((label, "STALE", why))
                continue
            gone = unknown_names(text, m["to"]) if src.suffix in (".sv", ".v", ".svh", ".vh") else []
            if gone:
                rows.append((label, "ERROR", f"`to` names {', '.join(gone)}, which {rel} "
                             "does not declare or use"))
                continue
            copy = base / f"m{i}" / rel
            copy.parent.mkdir(parents=True, exist_ok=True)
            copy.write_text(mutated)
            ok, detail, log = run(name, manifest, obj_dir, {rel: copy})
            if ok:
                rows.append((label, "SURVIVED", "the bench still PASSES with this defect"))
            elif detail.startswith("verilator build"):
                rows.append((label, "BUILD-ERROR", detail))
            else:
                rows.append((label, "KILLED", first_failure_line(log) or detail))
    finally:
        if not keep:
            shutil.rmtree(base, ignore_errors=True)
    return rows


def select_mutants(plan: list[dict], only: list[str]) -> dict[str, list[dict]]:
    """The plan's mutants by bench, narrowed to `only` when it is given.

    Dies (exit 2) when nothing is selected or an `only` name matches no entry: a run of
    zero mutants would print "0 killed, 0 not" and exit 0, which reads as proof.
    """
    by_bench: dict[str, list[dict]] = {}
    for m in plan:
        if only and m["bench"] not in only:
            continue
        by_bench.setdefault(m["bench"], []).append(m)
    unmatched = [name for name in only if name not in by_bench]
    if unmatched:
        die(f"--only {' '.join(unmatched)}: no plan entry for that bench", code=2)
    if not by_bench:
        die("the plan selects no mutants", code=2)
    return by_bench


def selftest() -> int:
    cases = [
        ("a = b;", "a = b;", "a = c;", "a = c;"),
        ("x x", "x", "y", None),           # twice: refused
        ("abc", "zzz", "y", None),          # absent: refused
        ("abc", "abc", "abc", None),        # identity: refused
    ]
    bad = []
    for text, old, new, want in cases:
        got, _why = apply_mutation(text, old, new)
        if got != want:
            bad.append(f"apply_mutation({text!r}, {old!r}, {new!r}) = {got!r}, want {want!r}")
    names = [
        ("reg a_r; assign y = a_r;", "assign y = 1'b0 | a_r;", []),
        ("reg a_r; assign y = a_r;", "assign y = c_dout_r;", ["c_dout_r"]),   # a deleted signal
        ("reg a_r;", 'begin $display("c_dout_r %d", 8\'hFF); a_r <= 32\'d0; end', []),
        ("reg a_r; sub u_top ();", "a_r <= u_top.u_sub.x_r; // x_r is the dynamic one", []),
        ("reg a_r;", "a_r <= u_gone.x_r;", ["u_gone"]),
    ]
    for text, new, want in names:
        got = unknown_names(text, new)
        if got != want:
            bad.append(f"unknown_names({text!r}, {new!r}) = {got!r}, want {want!r}")
    if not buildable("pit_ref", "tests/pc9821/egc_xe10_vectors.svh", []):
        bad.append("an .svh in the bench include path must count as built")
    if buildable("pit_ref", "src/pc9821/video/pc9821_crtc.sv", ["src/a.sv"]):
        bad.append("a source the bench does not list must be refused")
    plan = [{"bench": "a"}, {"bench": "a"}, {"bench": "b"}]
    selections = [
        (plan, [], {"a": 2, "b": 1}),
        (plan, ["b"], {"b": 1}),
        (plan, ["b", "typo"], None),      # an unmatched --only name: refused
        (plan, ["typo"], None),           # nothing selected: refused
        ([], [], None),                   # an empty plan: refused
    ]
    for entries, only, want in selections:
        try:
            got = {k: len(v) for k, v in select_mutants(entries, only).items()}
        except SystemExit as e:
            got = None if e.code == 2 else f"exit {e.code}"
        if got != want:
            bad.append(f"select_mutants(plan of {len(entries)}, only={only}) = {got!r}, "
                       f"want {want!r}")
    if bad:
        print("MUTATE_BENCH SELFTEST: FAIL")
        for b in bad:
            print(f"  - {b}")
        return 1
    print(f"MUTATE_BENCH SELFTEST: PASS ({len(cases) + len(names) + 2 + len(selections)} cases)")
    return 0


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("bench", nargs="?")
    ap.add_argument("--file")
    ap.add_argument("--from", dest="old")
    ap.add_argument("--to", dest="new")
    ap.add_argument("--why", default="")
    ap.add_argument("--plan", help="a JSON list of mutations")
    ap.add_argument("--only", action="append", default=[],
                    help="with --plan: run only these benches (repeatable)")
    ap.add_argument("--keep", action="store_true", help="keep .build/mutate/<bench>/")
    ap.add_argument("--selftest", action="store_true")
    opts = ap.parse_args(argv)

    if opts.selftest:
        return selftest()
    manifest = bench.load_manifest()
    by_bench: dict[str, list[dict]] = {}
    if opts.plan:
        by_bench = select_mutants(json.loads(Path(opts.plan).read_text()), opts.only)
    elif opts.bench and opts.file and opts.old is not None and opts.new is not None:
        by_bench[opts.bench] = [dict(bench=opts.bench, file=opts.file, why=opts.why,
                                     **{"from": opts.old, "to": opts.new})]
    else:
        die("give BENCH --file --from --to, or --plan FILE", code=2)
    if not have("verilator"):
        die("verilator is not installed", code=1)

    all_rows = []
    for name, mutants in by_bench.items():
        rows = mutate_bench(name, mutants, manifest, opts.keep)
        for label, verdict, detail in rows:
            print(f"{verdict:<13}{label}")
            if detail and verdict != "PASS":
                print(f"{'':<13}  {detail}")
            sys.stdout.flush()
        all_rows += rows
    bad = [r for r in all_rows if r[1] not in ("PASS", "KILLED")]
    killed = sum(1 for r in all_rows if r[1] == "KILLED")
    print(f"==> {killed} mutant(s) killed, {len(bad)} not (survived/stale/build-error/control)")
    return 1 if bad else 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
