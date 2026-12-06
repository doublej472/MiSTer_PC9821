#!/usr/bin/env python3
"""Check a Quartus fit for the failure mode that is invisible until it is fatal: a memory array that
stops being inferred as block RAM becomes registers (`cg_ram`: 64 Kb became 65,536 registers).

Reads the reports a fit already produces; needs no build of its own:

    tools/check_fit.py [--scratch DIR | --reports DIR] [--tree DIR]
    tools/check_fit.py --write-attribution DIR --tree TREE --rtl-hash H   (container_build.sh)
    tools/check_fit.py --rtl-hash-of TREE
    tools/check_fit.py --selftest

A fit must carry its provenance: tools/container_build.sh calls `--write-attribution` after the
fit, which writes `fit-source.sha256` (tree path, sha256 of every RTL source). The normal mode
re-hashes those files in the named tree and FAILs on a change; an absent attribution REFUSES
(exit 2). A fit that did not finish is a FAIL: the fit report must carry "Fitter Status ;
Successful" and every REQUIRED_FIT_ROWS row, and the map report its RAM Summary table.

Exit status: 0 the fit closed and every expected array is in block RAM; 1 the fit or its
attribution is wrong; 2 the fit could not be attributed to a tree, so there is no verdict.
"""
from __future__ import annotations

import argparse
import datetime
import hashlib
import os
import pathlib
import re
import sys

EXPECTED_RAM = {
    "pc9821_text_mem:u_text_mem|pc9821_dpram:u_tram|altsyncram:ram": "the text VRAM planes",
    "pc9821_cg:u_cg|pc9821_dpram:u_ank|altsyncram:ram": "the character generator (the ANK table; the JIS font is SDRAM-backed)",
    "pc9821_cg:u_cg|pc9821_dpram:u_cg_ram|altsyncram:ram": "the CG store (cg_ram)",
    **{f"l1_cache:dcache_inst|altsyncram:{kind}_way{way}": f"the z486 data cache ({kind} way {way})"
       for kind in ("data", "tag") for way in range(4)},
    **{f"l1_icache:icache_inst|altsyncram:{kind}_way{way}":
       f"the z486 instruction cache ({kind} way {way})"
       for kind in ("data", "tag") for way in range(4)},
    "pc9821_ata:ata|altsyncram:sector_buf": "the ATA sector buffer",
    "pc9821_gvram_scan:u_gvram_scan|altsyncram:line_buf": "the scanout line buffer",
}

RTL_DIRS = ("rtl", "src", "sys")
SOURCE_SUFFIXES = (".sv", ".v", ".vhd", ".svh", ".mif", ".hex")
BUILD_SUFFIXES = (".qip", ".qsf", ".sdc")
DESIGN_SUFFIXES = SOURCE_SUFFIXES + BUILD_SUFFIXES
EXCLUDE_PREFIXES = ("src/z486/tests/",)
EXCLUDE_NAMES = ("build_id.v", "pll.qip", "pll.v", "pll_0002.v")
EXTRA_FILES = ("tools/profile/pll_template.v", "tools/profile/z486_mister.sdc.in")

ATTRIBUTION_NAME = "fit-source.sha256"


def repo_root() -> pathlib.Path:
    return pathlib.Path(__file__).resolve().parents[1]


def default_scratch(repo: pathlib.Path) -> pathlib.Path:
    if os.environ.get("QUARTUS_SCRATCH"):
        return pathlib.Path(os.environ["QUARTUS_SCRATCH"])
    return repo / ".build" / "quartus"


def rtl_files(tree: pathlib.Path) -> list[pathlib.Path]:
    found: set[pathlib.Path] = set()
    for d in RTL_DIRS:
        base = tree / d
        if base.is_dir():
            found.update(p for p in base.rglob("*") if p.is_file())
    found.update(p for p in tree.glob("*") if p.is_file())
    out = [pathlib.Path(rel) for rel in EXTRA_FILES if (tree / rel).is_file()]
    for p in found:
        rel = p.relative_to(tree)
        if p.suffix not in DESIGN_SUFFIXES or p.name in EXCLUDE_NAMES:
            continue
        if str(rel).startswith(EXCLUDE_PREFIXES):
            continue
        out.append(rel)
    return sorted(out)


def rtl_hash(tree: pathlib.Path) -> str:
    h = hashlib.sha256()
    for rel in rtl_files(tree):
        h.update(str(rel).encode())
        h.update(b"\0")
        h.update(sha256_of(tree / rel).encode())
        h.update(b"\n")
    return h.hexdigest()[:16]


def sha256_of(path: pathlib.Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def active_config_record(tree: pathlib.Path) -> str | None:
    qsf = tree / "z486_mister.qsf"
    if not qsf.is_file():
        return None
    match = re.search(r"^# Active config: (\{.*\})$", qsf.read_text(), re.MULTILINE)
    return match.group(1) if match else None


def active_profile_and_clock(tree: pathlib.Path) -> tuple[str | None, int | None]:
    profile: str | None = None
    clock: int | None = None
    qsf = tree / "z486_mister.qsf"
    if qsf.is_file():
        match = re.search(r"# Active profile: (\w+)", qsf.read_text())
        if match:
            profile = match.group(1)
    top = tree / "z486_mister.sv"
    if top.is_file():
        match = re.search(r"^localparam[ \t]+CLOCK_RATE_HZ[ \t]*=[ \t]*([0-9_]+);",
                          top.read_text(), re.MULTILINE)
        if match:
            clock = int(match.group(1).replace("_", ""))
    return profile, clock


def write_attribution(out_dir: pathlib.Path, tree: pathlib.Path, rtl_hash: str) -> int:
    files = rtl_files(tree)
    if not files:
        sys.exit(f"refusing to write an attribution with no RTL found under {tree}")
    profile, clock = active_profile_and_clock(tree)
    out_dir.mkdir(parents=True, exist_ok=True)
    lines = [
        "# Which tree the fit reported in this directory was built from.",
        "# Written by tools/check_fit.py --write-attribution, called by tools/container_build.sh.",
        "# Read by tools/check_fit.py, which refuses to print a verdict without it.",
        "# Format: these fields, then one '<sha256>  <path relative to tree>' per file.",
        f"tree: {tree}",
        f"rtl-hash: {rtl_hash}",
        f"profile: {profile if profile is not None else '(no marker)'}",
        f"clock: {clock if clock is not None else '(no localparam)'}",
        f"config: {active_config_record(tree) or '(no record)'}",
        f"files: {len(files)}",
        f"built: {datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')}",
    ]
    for rel in files:
        lines.append(f"{sha256_of(tree / rel)}  {rel}")
    path = out_dir / ATTRIBUTION_NAME
    path.write_text("\n".join(lines) + "\n")
    print(f"wrote {path}: {len(files)} RTL files, tree {tree}")
    return 0


def read_attribution(path: pathlib.Path) -> dict:
    fields: dict[str, str] = {}
    files: dict[str, str] = {}
    for line in path.read_text().splitlines():
        if line.startswith("#") or not line.strip():
            continue
        if line.startswith(("tree:", "rtl-hash:", "profile:", "clock:", "config:", "files:",
                            "built:")):
            k, _, v = line.partition(":")
            fields[k] = v.strip()
            continue
        digest, _, rel = line.partition("  ")
        if len(digest) == 64 and rel:
            files[rel] = digest
    fields["files_map"] = files
    return fields


def verify_attribution(att: dict, tree: pathlib.Path) -> list[str]:
    problems: list[str] = []
    expected = att["files_map"]
    actual = {str(r): None for r in rtl_files(tree)}
    for rel in sorted(set(actual) - set(expected)):
        problems.append(f"{rel} is in the tree but was not part of the fit")
    for rel in sorted(set(expected) - set(actual)):
        problems.append(f"{rel} was part of the fit but is gone from the tree")
    for rel in sorted(set(expected) & set(actual)):
        now = sha256_of(tree / rel)
        if now != expected[rel]:
            problems.append(f"{rel} has changed since the fit")
    return problems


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
         map_report([r for r in rows if "dcache_inst|altsyncram:data_way2" not in r]),
         "data way 2"),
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
                    "(default: this checkout's own, derived as container_build.sh does)")
    ap.add_argument("--reports", default=None, help="directory holding the Quartus reports")
    ap.add_argument("--tree", default=None, help="the tree the reports are meant to describe "
                    "(default: the tree named by the fit's own attribution)")
    ap.add_argument("--write-attribution", default=None, metavar="OUTPUT_FILES_DIR",
                    help="record what the fit in this directory was built from, and exit. "
                         "Called by tools/container_build.sh after a fit.")
    ap.add_argument("--rtl-hash", default="(not given)",
                    help="the summary hash container_build.sh printed, recorded for humans")
    ap.add_argument("--rtl-hash-of", default=None, metavar="TREE",
                    help="print the summary hash of every file that tree's fit is built "
                         "from, and exit. tools/container_build.sh calls this, so the hash "
                         "it records and the file list this check verifies come from one "
                         "rule instead of two that can drift apart.")
    ap.add_argument("--selftest", action="store_true",
                    help="run the verdict's plants (synthetic reports) and exit")
    args = ap.parse_args()

    if args.selftest:
        return selftest()

    here = repo_root()

    if args.rtl_hash_of:
        tree = pathlib.Path(args.rtl_hash_of).resolve()
        if not rtl_files(tree):
            sys.exit(f"no design sources found under {tree}")
        print(rtl_hash(tree))
        return 0

    if args.write_attribution:
        tree = pathlib.Path(args.tree).resolve() if args.tree else here
        return write_attribution(pathlib.Path(args.write_attribution), tree, args.rtl_hash)

    if args.reports:
        root = pathlib.Path(args.reports)
    else:
        scratch = pathlib.Path(args.scratch) if args.scratch else default_scratch(here)
        root = scratch / "output_files"

    fit = root / "z486_mister.fit.rpt"
    mp = root / "z486_mister.map.rpt"
    if not fit.exists():
        return refuse(f"no fit report at {fit}\n"
                      f"  (build first with tools/container_build.sh, or pass --reports DIR;\n"
                      f"   a lane has its own scratch, so {root} is empty until it has built)")

    att_path = root / ATTRIBUTION_NAME
    if not att_path.exists():
        return refuse(f"REFUSING TO GUESS: no {ATTRIBUTION_NAME} in {root}\n"
                      f"  A fit report does not name its source tree, so without this file this\n"
                      f"  check cannot tell whose fit it is reading - and it used to print PASS\n"
                      f"  for whichever tree happened to be there. Re-fit with\n"
                      f"  tools/container_build.sh, or pass --reports for a fit that has one.\n"
                      f"  (Lane checkouts have their own scratch at .build/quartus inside\n"
                      f"   the checkout, so a lane that has not built reads NO fit rather\n"
                      f"   than the central tree's. This used to look in /tmp, where a\n"
                      f"   lane's stale scratch could still be found and reported on.)")
    att = read_attribution(att_path)
    att_tree = pathlib.Path(att["tree"]).resolve() if att.get("tree") else None
    if att_tree is None or not att_tree.is_dir():
        return refuse(f"REFUSING TO GUESS: {att_path} names tree {att.get('tree')!r}, "
                      f"which does not exist, so this fit cannot be attributed to anything")

    print(f"reports: {root}")
    print(f"fit source: {att_tree}  (rtl-hash {att.get('rtl-hash', '?')}, "
          f"built {att.get('built', '?')}, {att.get('files', '?')} files)")
    print(f"  profile {att.get('profile', '(none recorded - this fit predates the field)')}, "
          f"clock {att.get('clock', '?')} Hz")
    if att.get("config"):
        print(f"  config {att['config']}")
    if att_tree != here:
        print(f"  NOTE: that is NOT the checkout this check is running in ({here}).")
        print(f"        Verifying against the tree the fit names; pass --tree to override.")

    tree = pathlib.Path(args.tree).resolve() if args.tree else att_tree
    problems = verify_attribution(att, tree)
    if problems:
        print(f"  attribution  {len(problems)} problem(s) against {tree}")
    else:
        print(f"  attribution  verified: every RTL file matches {tree} as the fit found it")

    text = fit.read_text(errors="ignore")
    map_text = mp.read_text(errors="ignore") if mp.exists() else None
    report, bad = judge(text, map_text)
    for line in report:
        print(line)

    print()
    if problems:
        print(f"FIT CHECK: FAIL -- this fit is NOT of {tree}:")
        for p in problems[:20]:
            print(f"  {p}")
        if len(problems) > 20:
            print(f"  ... and {len(problems) - 20} more")
        return 1
    if bad:
        for b in bad:
            print(f"FIT CHECK: FAIL -- {b}")
        return 1
    print("FIT CHECK: PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
