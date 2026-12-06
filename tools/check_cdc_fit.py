#!/usr/bin/env python3
"""check_cdc_fit.py - judge a fit's clock-domain crossings against the committed baseline.

    check_cdc_fit.py --fit PATH...       judge fitted designs (PATH: a sweep run dir, a seed dir,
                                         its output_files or output_files/census)
    check_cdc_fit.py --fit PATH --write  write tools/timing/cdc_baseline.json from that fit
    check_cdc_fit.py --selftest          the judge on planted inputs

tools/timing/cdc_audit.tcl (sourced by census.tcl, QUARTUS_POST_STA_TCL) writes, per fit:
  clock_transfers.txt  every clock pair with paths and whether the constraints time it or cut it
  metastability.txt    the synchroniser chains Quartus identified (SYNCHRONIZER_IDENTIFICATION)
  check_timing.txt     registers with no clock, several clocks, generated-clock problems
  cdc.txt + hdata_N.txt each cdc_vector_handshake_continuous instance's longest routed delay from
                       its held word to its destination register (report_path: the framework's
                       clock groups cut these paths, so no constraint bounds them)
A fit fails when a clock pair appears, disappears or changes between timed and cut; when a chain
whose synchronising register is in the core (emu:emu|) appears or disappears; when check_timing
finds more problems of a kind than the baseline; when a handshake instance appears or disappears;
or when a handshake's data delay reaches HDATA_LIMIT_NS. A deliberate change is re-baselined with
--write and committed with the change that caused it.
"""
from __future__ import annotations

import argparse
import json
import re
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BASELINE = ROOT / "tools" / "timing" / "cdc_baseline.json"
# The held word is stable from the source's load until the ack returns through two 2FF stages: at
# least two destination periods (CLK_AUDIO 24.576 MHz: 81 ns) before data_out loads it
# (src/common/cdc_vector_handshake_continuous.sv). A limit at an eighth of that.
HDATA_LIMIT_NS = 10.0


def census_dirs(path: Path) -> list[Path]:
    if (path / "cdc.txt").exists():
        return [path]
    found = sorted(p.parent for p in path.glob("**/census/cdc.txt"))
    return found


def clock_pairs(text: str) -> dict[str, str]:
    """'from -> to' -> 'timed' or 'cut' (report_clock_transfers -setup)."""
    pairs = {}
    for line in text.splitlines():
        f = [c.strip() for c in line.split(";")]
        if len(f) < 7 or f[1] in ("", "From Clock") or "Transfers" in line:
            continue
        pairs[f"{f[1]} -> {f[2]}"] = "cut" if f[3] == "false path" else "timed"
    return pairs


# Quartus physical synthesis names a register copy <register>~DUPLICATE: the copy is the same
# register, so a chain is judged by the original's name (as tools/check_sdc_exceptions.py DUP_RE).
DUP_RE = re.compile(r"~DUPLICATE(_\d+)?$")


def core_chains(text: str) -> list[str]:
    """'source => synchroniser' for every chain whose synchronising register is in the core."""
    chains = set()
    head = text.find("; Source Node")
    if head < 0:
        return []
    for line in text[head:].splitlines()[1:]:
        if line.startswith("+") and chains:
            break
        f = [c.strip() for c in line.split(";")]
        if len(f) >= 4 and f[2].startswith("emu:emu|"):
            chains.add(f"{DUP_RE.sub('', f[1])} => {DUP_RE.sub('', f[2])}")
    return sorted(chains)


def timing_checks(text: str) -> dict[str, int]:
    out = {}
    for m in re.finditer(r"^; (no_clock|multiple_clock|generated_clock)\s*;\s*(\d+)\s*;", text, re.M):
        out[m.group(1)] = int(m.group(2))
    return out


def hdata(census: Path) -> dict[str, float | None]:
    out: dict[str, float | None] = {}
    for line in (census / "cdc.txt").read_text().splitlines():
        f = line.split()
        if f and f[0] == "HDATA" and len(f) == 4:
            m = re.search(r"Longest delay is ([0-9.]+)", (census / f[3]).read_text(errors="replace")
                          if (census / f[3]).exists() else "")
            out[f[1]] = float(m.group(1)) if m else None
    return out


def collect(census: Path) -> dict:
    read = lambda n: (census / n).read_text(errors="replace") if (census / n).exists() else ""
    return {
        "pairs": clock_pairs(read("clock_transfers.txt")),
        "chains": core_chains(read("metastability.txt")),
        "checks": timing_checks(read("check_timing.txt")),
        "hdata": hdata(census),
        "errors": [l for l in read("cdc.txt").splitlines() if l.startswith("ERROR")],
    }


def judge(got: dict, base: dict, where: str) -> list[str]:
    p = []
    p += [f"{where}: the audit failed: {e}" for e in got["errors"]]
    if not got["pairs"]:
        p.append(f"{where}: no clock transfers (report_clock_transfers did not run)")
    for k in sorted(set(got["pairs"]) | set(base["pairs"])):
        a, b = base["pairs"].get(k), got["pairs"].get(k)
        if a != b:
            p.append(f"{where}: clock pair {k}: baseline {a or 'absent'}, fit {b or 'absent'}")
    for c in sorted(set(got["chains"]) - set(base["chains"])):
        p.append(f"{where}: a new synchroniser chain into the core: {c} (a new crossing: review it)")
    # A synchroniser fed by a combinational cone is reported with one of the cone's registers as its
    # source, which one varies by placement; the baseline lists each, and a chain is gone only when
    # no baseline source reaches its synchroniser.
    got_sync = {c.split(" => ", 1)[1] for c in got["chains"]}
    for c in sorted(set(base["chains"]) - set(got["chains"])):
        if c.split(" => ", 1)[1] not in got_sync:
            p.append(f"{where}: a baseline synchroniser chain is gone: {c}")
    for k, n in got["checks"].items():
        if n > base["checks"].get(k, 0):
            p.append(f"{where}: check_timing {k}: {n} issues, baseline {base['checks'].get(k, 0)}")
    for k in sorted(set(got["hdata"]) ^ set(base["hdata"])):
        p.append(f"{where}: handshake instance {k} {'appeared' if k in got['hdata'] else 'is gone'}")
    for k, d in got["hdata"].items():
        if d is None:
            p.append(f"{where}: handshake {k}: no delay in its report_path output")
        elif d >= HDATA_LIMIT_NS:
            p.append(f"{where}: handshake {k}: held-word delay {d:.3f} ns >= {HDATA_LIMIT_NS} ns")
    return p


def selftest() -> int:
    ct = ("; From Clock ; To Clock ; RR Paths ; FR Paths ; RF Paths ; FF Paths ;\n"
          "; clkA ; clkB ; 12 ; 0 ; 0 ; 0 ;\n; clkB ; clkC ; false path ; 0 ; 0 ; 0 ;\n")
    ms = ("; Source Node ; Synchronization Node ; Worst ; Typical ; Included ;\n"
          "+---+\n; x ; emu:emu|a|sync_regs[0] ; - ; - ; No ;\n; y ; ascal|z ; - ; - ; No ;\n+---+\n")
    ck = "; no_clock        ; 5 ;\n; multiple_clock  ; 1 ;\n"
    fails = []
    with tempfile.TemporaryDirectory() as t:
        d = Path(t)
        (d / "clock_transfers.txt").write_text(ct)
        (d / "metastability.txt").write_text(ms)
        (d / "check_timing.txt").write_text(ck)
        (d / "hdata_1.txt").write_text("Report Path: Found 1 paths. Longest delay is 2.270\n")
        (d / "cdc.txt").write_text("HDATA emu|inst_a 40 hdata_1.txt\nHDATAN 1\n")
        base = collect(d)
        if base["pairs"] != {"clkA -> clkB": "timed", "clkB -> clkC": "cut"}:
            fails.append(f"pairs parsed {base['pairs']}")
        if base["chains"] != ["x => emu:emu|a|sync_regs[0]"]:
            fails.append(f"chains parsed {base['chains']}")
        if judge(base, base, "self"):
            fails.append("a fit against its own baseline is not clean")
        (d / "metastability.txt").write_text(ms.replace("; x ;", "; x~DUPLICATE ;"))
        if judge(collect(d), base, "self"):
            fails.append("a ~DUPLICATE copy of a baseline chain's source is judged a new chain")
        (d / "metastability.txt").write_text(ms)
        alt = dict(base, chains=base["chains"] + ["w => emu:emu|a|sync_regs[0]"])
        if judge(base, alt, "self"):
            fails.append("one of a synchroniser's baseline sources reported is judged a chain gone")
        planted = [
            ("a cut pair becomes timed", "clock_transfers.txt", ct.replace("false path", "7")),
            ("a new core chain", "metastability.txt", ms.replace("+---+\n", "; q ; emu:emu|b ; - ; - ; No ;\n+---+\n", 2).replace("; q ; emu:emu|b ; - ; - ; No ;\n+---+\n; x", "+---+\n; x", 1)),
            ("a chain gone", "metastability.txt", ms.replace("; x ; emu:emu|a|sync_regs[0] ; - ; - ; No ;\n", "")),
            ("more no_clock registers", "check_timing.txt", ck.replace("5", "6")),
            ("a slow held word", "hdata_1.txt", "Longest delay is 12.5\n"),
            ("a handshake gone", "cdc.txt", "HDATAN 0\n"),
        ]
        for what, name, text in planted:
            orig = (d / name).read_text()
            (d / name).write_text(text)
            if not judge(collect(d), base, "self"):
                fails.append(f"not caught: {what}")
            (d / name).write_text(orig)
    for f in fails:
        print(f"  - {f}")
    print(f"check_cdc_fit selftest: {'FAIL' if fails else 'PASS'} ({len(planted) + 5} checks)")
    return 1 if fails else 0


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--fit", nargs="+", type=Path)
    ap.add_argument("--write", action="store_true")
    ap.add_argument("--selftest", action="store_true")
    a = ap.parse_args(argv)
    if a.selftest:
        return selftest()
    if not a.fit:
        ap.error("--fit PATH or --selftest")
    dirs = [c for p in a.fit for c in census_dirs(p)]
    if not dirs:
        print("check_cdc_fit: no output_files/census/cdc.txt under the given paths (a fit without "
              "QUARTUS_POST_STA_TCL=tools/timing/census.tcl?)")
        return 2
    if a.write:
        if len(dirs) != 1:
            ap.error("--write takes exactly one fit")
        got = collect(dirs[0])
        BASELINE.write_text(json.dumps({k: got[k] for k in ("pairs", "chains", "checks", "hdata")},
                                       indent=1, sort_keys=True) + "\n")
        print(f"wrote {BASELINE.relative_to(ROOT)}: {len(got['pairs'])} clock pairs, "
              f"{len(got['chains'])} core synchroniser chains, {len(got['hdata'])} handshakes")
        return 0
    base = json.loads(BASELINE.read_text())
    problems = []
    for c in dirs:
        got = collect(c)
        problems += judge(got, base, str(c))
        worst = max((d for d in got["hdata"].values() if d is not None), default=0.0)
        print(f"{c}: {len(got['pairs'])} clock pairs, {len(got['chains'])} core chains, "
              f"handshake held-word delay <= {worst:.3f} ns")
    for p in problems:
        print(f"FAIL {p}")
    print(f"CDC FIT CHECK: {'FAIL' if problems else 'PASS'} ({len(dirs)} fit(s))")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
