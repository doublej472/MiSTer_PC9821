#!/usr/bin/env python3
"""Check a Quartus fit for the failure mode that is invisible until it is fatal: a memory array that
stops being inferred as block RAM becomes registers (`cg_ram`: 64 Kb became 65,536 registers).

Reads the reports a fit already produces; needs no build of its own:

    tools/profile/check_fit.py [--scratch DIR | --reports DIR]
    tools/profile/check_fit.py --selftest

A fit that did not finish is a FAIL: the fit report must carry "Fitter Status ; Successful" and
every REQUIRED_FIT_ROWS row, and the map report its RAM Summary table.

Exit status: 0 the fit closed and every expected array is in block RAM; 1 the fit failed or an
expected array was not inferred as block RAM; 2 no fit report was found.
"""
from __future__ import annotations

import argparse
import os
import pathlib
import re
import sys

EXPECTED_RAM = {
    "pc9821_text_mem:u_text_mem|pc9821_dpram:u_tram|altsyncram:ram": "the text VRAM planes",
    "pc9821_cg:u_cg|pc9821_dpram:u_ank|altsyncram:ram": "the character generator (the ANK table; the JIS font is SDRAM-backed)",
    "pc9821_cg:u_cg|pc9821_dpram:u_cg_ram|altsyncram:ram": "the CG store (cg_ram)",
    **{f"l1_cache:dcache_inst|altsyncram:data_way{way}_{bank}":
       f"the z486 data cache (data way {way} {bank})"
       for way in range(4) for bank in ("e", "o")},
    **{f"l1_cache:dcache_inst|altsyncram:tag_way{way}":
       f"the z486 data cache (tag way {way})"
       for way in range(4)},
    **{f"l1_icache:icache_inst|altsyncram:{kind}_way{way}":
       f"the z486 instruction cache ({kind} way {way})"
       for kind in ("data", "tag") for way in range(4)},
    "pc9821_ata:ata|altsyncram:sector_buf": "the ATA sector buffer",
    "pc9821_gvram_scan:u_gvram_scan|altsyncram:line_buf": "the scanout line buffer",
}


def repo_root() -> pathlib.Path:
    return pathlib.Path(__file__).resolve().parents[2]


def default_scratch(repo: pathlib.Path) -> pathlib.Path:
    if os.environ.get("QUARTUS_SCRATCH"):
        return pathlib.Path(os.environ["QUARTUS_SCRATCH"])
    return repo / ".build" / "quartus"


def refuse(msg: str) -> int:
    print(msg, file=sys.stderr)
    return 2


def parse_fit(text: str) -> dict:
    out = {}
    for label, pat in (
        ("ALMs", r"Logic utilization \(ALMs needed / total ALMs on device\)\s*;\s*([\d,]+)\s*/\s*([\d,]+)"),
        ("LABs", r"Total LABs:\s+partially or completely used\s*;\s*([\d,]+)\s*/\s*([\d,]+)"),
        ("RAM blocks", r"Total RAM Blocks\s*;\s*([\d,]+)\s*/\s*([\d,]+)"),
        ("registers", r"Total registers\s*;\s*([\d,]+)"),
        ("memory bits", r"Total block memory bits\s*;\s*([\d,]+)\s*/\s*([\d,]+)"),
    ):
        m = re.search(pat, text)
        if m:
            out[label] = [int(x.replace(",", "")) for x in m.groups()]
    return out


REQUIRED_FIT_ROWS = ("ALMs", "LABs", "RAM blocks", "registers", "memory bits")
FITTER_SUCCESS = re.compile(r"^; Fitter Status\s*;\s*Successful", re.MULTILINE)
RAM_SUMMARY_TITLE = "; Analysis & Synthesis RAM Summary"


def ram_summary_names(map_text: str) -> list[str] | None:
    lines = map_text.splitlines()
    for i, line in enumerate(lines):
        if line.startswith(RAM_SUMMARY_TITLE):
            break
    else:
        return None
    names: list[str] = []
    borders = 0
    header_seen = False
    for line in lines[i + 1:]:
        if line.startswith("+"):
            borders += 1
            if borders >= 3:
                break
            continue
        if not line.startswith(";"):
            break
        name = line[1:].split(";", 1)[0].strip()
        if not header_seen:
            header_seen = name == "Name"
            continue
        if name:
            names.append(name)
    return names


def ram_key_present(key: str, names: list[str]) -> bool:
    pattern = re.compile(r"(?:^|\|)" + re.escape(key) + r"(?:_rtl_\d+)?(?:__\d+)?\|")
    return any(pattern.search(name) for name in names)


def judge(text: str, map_text: str | None) -> tuple[list[str], list[str]]:
    report: list[str] = []
    bad: list[str] = []
    res = parse_fit(text)
    for label in REQUIRED_FIT_ROWS:
        v = res.get(label)
        if not v:
            report.append(f"  {label:<12} (row missing from the fit report)")
            bad.append(f"the fit report has no '{label}' summary row: the fit did not finish, "
                       f"or this is not a fit report")
            continue
        if len(v) == 2:
            pct = 100.0 * v[0] / v[1] if v[1] else 0.0
            flag = "  <-- FULL" if v[0] >= v[1] else ""
            report.append(f"  {label:<12} {v[0]:>8,} / {v[1]:<8,} ({pct:5.1f}%){flag}")
        else:
            report.append(f"  {label:<12} {v[0]:>8,}")

    if not FITTER_SUCCESS.search(text):
        bad.append("the fit report has no 'Fitter Status ; Successful' line: the fit did not "
                   "finish")
    if "Can't fit design in device" in text:
        bad.append("the fit did not close at all")
    v = res.get("ALMs")
    if v and len(v) == 2 and v[0] >= v[1]:
        bad.append("ALMs are at 100% of the device")
    v = res.get("LABs")
    if v and len(v) == 2 and v[0] >= v[1]:
        report.append("  LABs at 100%  informational: the normal result for this design "
                      "(LABs bind), not a failure")

    rb = res.get("RAM blocks")
    bits = res.get("memory bits")
    if rb and len(rb) == 2:
        inferred_bits = bits[0] if bits else 0
        if rb[0] == 0 and inferred_bits > 100_000:
            bad.append(f"the fit uses no RAM blocks at all while {inferred_bits:,} memory "
                       f"bits were inferred -- the arrays became registers")
        else:
            report.append(f"  RAM blocks    {rb[0]:,} in use for {inferred_bits:,} inferred bits")

    if map_text is None:
        report.append("  inferred RAM  (no map report)")
        bad.append("no map report beside the fit report, so the block-RAM inference "
                   "cannot be checked")
        return report, bad
    names = ram_summary_names(map_text)
    if names is None:
        report.append("  inferred RAM  (the map report has no RAM Summary table)")
        bad.append("the map report has no 'Analysis & Synthesis RAM Summary' table, so the "
                   "block-RAM inference cannot be checked")
        return report, bad
    missing = [f"{n} ({why})" for n, why in EXPECTED_RAM.items()
               if not ram_key_present(n, names)]
    not_inferred = [m for m in missing if m.split(":")[0] in map_text]
    absent = [m for m in missing if m not in not_inferred]
    if not missing:
        report.append("  inferred RAM  all expected arrays present")
    else:
        report.append(f"  inferred RAM  MISSING: {', '.join(missing)}")
    for m in not_inferred:
        bad.append(f"NOT INFERRED AS RAM: {m} -- the module is in this design but its array "
                   f"is not in the RAM summary, so it became registers")
    for m in absent:
        bad.append(f"ABSENT FROM THIS DESIGN: {m} -- the module holding it appears nowhere "
                   f"in this fit, so this report predates the feature; re-fit rather than "
                   f"looking for an inference bug")
    return report, bad


def selftest() -> int:
    fit_good = "\n".join((
        "; Fitter Status                   ; Successful - Sat Jan 01 00:00:00 2000       ;",
        "; Logic utilization (ALMs needed / total ALMs on device)      ; 30,000 / 41,910 ; 72 % ;",
        "; Total LABs:  partially or completely used                   ; 3,500 / 4,191  ; 84 % ;",
        "; Total RAM Blocks                ; 500 / 553 ( 90 % )                          ;",
        "; Total registers                 ; 38362                                       ;",
        "; Total block memory bits         ; 3,521,913 / 5,662,720 ( 62 % )              ;",
    )) + "\n"
    toc = "\n".join(f"  {i}. State Machine - |sys_top|emu:emu|pc9821_system:core|"
                     f"{key.rsplit('|altsyncram:', 1)[0]}|state"
                     for i, key in enumerate(EXPECTED_RAM)) + "\n"
    border = "+" + "-" * 40 + "+"
    rows = [f"; emu:emu|pc9821_system:core|{key}_rtl_0|altsyncram_x:auto_generated|ALTSYNCRAM ; M10K ;"
            for key in EXPECTED_RAM]
    rows += ["; emu:emu|pc9821_system:core|pc9821_cg:u_cg|altsyncram:cg_blkm_rtl_0|"
             "altsyncram_x:auto_generated|ALTSYNCRAM ; M10K ;",
             "; emu:emu|pc9821_system:core|pc9821_cg:u_cg|pc9821_dpram:u_jis_cache|"
             "altsyncram:ram_rtl_0|altsyncram_x:auto_generated|ALTSYNCRAM ; M10K ;"]

    def map_report(table_rows: list[str], toc_text: str = toc) -> str:
        return (f"  8. Analysis & Synthesis RAM Summary\n{toc_text}\n{border}\n"
                f"{RAM_SUMMARY_TITLE} ;\n{border}\n; Name ; Type ;\n{border}\n"
                + "\n".join(table_rows) + f"\n{border}\n")

    cg_row = next(r for r in rows if "u_cg_ram|" in r)
    cases: list[tuple[str, str, str | None, str | None]] = [
        ("a complete fit passes", fit_good, map_report(rows), None),
        ("LABs at 100% (this design's normal fit) passes",
         fit_good.replace("3,500 / 4,191", "4,191 / 4,191"), map_report(rows), None),
        ("ALMs at 100% fails", fit_good.replace("30,000 / 41,910", "41,910 / 41,910"),
         map_report(rows), "ALMs are at 100%"),
        ("u_cg_ram missing while the module's other arrays remain", fit_good,
         map_report([r for r in rows if r != cg_row]), "u_cg_ram"),
        ("u_cg_ram named only in the table of contents", fit_good,
         map_report([r for r in rows if r != cg_row],
                    toc + "201. Source assignments for " + cg_row[2:].split(" ;")[0] + "\n"),
         "u_cg_ram"),
        ("one dcache way missing", fit_good,
         map_report([r for r in rows if "dcache_inst|altsyncram:data_way2_e" not in r]),
         "data way 2 e"),
        ("an ATA row under another array name", fit_good,
         map_report([r.replace("sector_buf_rtl_0", "sector_bufx_rtl_0") for r in rows]),
         "ATA sector buffer"),
        ("no Fitter Status line", fit_good.replace("Fitter Status", "Fitter Stage"),
         map_report(rows), "Fitter Status"),
        ("the fit did not close", fit_good + "Error: Can't fit design in device\n",
         map_report(rows), "did not close"),
        ("no map report", fit_good, None, "no map report"),
        ("a map report with no RAM Summary table", fit_good, toc, "RAM Summary"),
    ]
    for label in REQUIRED_FIT_ROWS:
        needle = {"ALMs": "Logic utilization", "LABs": "Total LABs", "RAM blocks": "Total RAM",
                  "registers": "Total registers", "memory bits": "Total block memory"}[label]
        cases.append((f"the '{label}' row deleted",
                      "\n".join(l for l in fit_good.splitlines() if needle not in l) + "\n",
                      map_report(rows), f"'{label}'"))
    failures = 0
    for name, fit_text, map_text, expect in cases:
        _, bad = judge(fit_text, map_text)
        ok = (not bad) if expect is None else any(expect in b for b in bad)
        print(f"  {'ok  ' if ok else 'FAIL'} {name}" + ("" if ok else f": {bad}"))
        failures += not ok
    if failures:
        print(f"check_fit selftest: FAIL ({failures} of {len(cases)} cases)")
        return 1
    print(f"check_fit selftest: PASS ({len(cases)} cases)")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--scratch", default=None, help="a build's scratch directory "
                    "(default: this checkout's own, derived as build.py does)")
    ap.add_argument("--reports", default=None, help="directory holding the Quartus reports")
    ap.add_argument("--selftest", action="store_true",
                    help="run the verdict's plants (synthetic reports) and exit")
    args = ap.parse_args()

    if args.selftest:
        return selftest()

    here = repo_root()
    if args.reports:
        root = pathlib.Path(args.reports)
    else:
        scratch = pathlib.Path(args.scratch) if args.scratch else default_scratch(here)
        root = scratch / "output_files"

    fit = root / "z486_mister.fit.rpt"
    mp = root / "z486_mister.map.rpt"
    if not fit.exists():
        return refuse(f"no fit report at {fit}\n"
                      f"  (build first with tools/build.py, or pass --reports DIR)")

    print(f"reports: {root}")
    text = fit.read_text(errors="ignore")
    map_text = mp.read_text(errors="ignore") if mp.exists() else None
    report, bad = judge(text, map_text)
    for line in report:
        print(line)

    print()
    if bad:
        for b in bad:
            print(f"FIT CHECK: FAIL -- {b}")
        return 1
    print("FIT CHECK: PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
