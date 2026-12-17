#!/usr/bin/env python3
"""Read a Quartus map.rpt's synthesis-side RAM facts (also the parser tools/fit/res_exp_map.py uses).

  --ram RE       every RAM Summary row whose hierarchy name matches RE
  --totals       the A&S Resource Usage Summary lines
  --settings RE  A&S Settings rows
  two reports    a delta of every one of the above

Usage:
  python3 tools/fit/res_exp_ram.py NEW.map.rpt --compare BASE.map.rpt --ram 'pc9821_kbd|pc9821_crtc'
  python3 tools/fit/res_exp_ram.py NEW.map.rpt --settings 'Resource Aware'   # the report's row names

Exit status is nonzero when a requested regex matches nothing.

"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

TOTALS = (
    "Estimate of Logic utilization (ALMs needed)",
    "Combinational ALUT usage for logic",
    "Dedicated logic registers",
    "Total MLAB memory bits",
    "Total block memory bits",
    "Total DSP Blocks",
)

def _cells(line: str) -> list[str] | None:
    stripped = line.strip()
    if not stripped.startswith(";"):
        return None
    body = stripped[1:]
    if body.endswith(";"):
        body = body[:-1]
    cells = [c.strip() for c in body.split(";")]
    return cells


def _table(lines: list[str], start: int) -> list[list[str]]:
    rows: list[list[str]] = []
    for line in lines[start + 1:]:
        if line.startswith("+"):
            continue
        cells = _cells(line)
        if cells is None or len(cells) < 2:
            if rows:
                break
            continue
        rows.append(cells)
    return rows


def _section(lines: list[str], title: str) -> list[list[str]]:
    for i, line in enumerate(lines):
        if line.lstrip("; ").startswith(title):
            return _table(lines, i)
    return []


def parse(path: Path) -> dict:
    text = path.read_text(errors="replace").splitlines()
    totals: dict[str, str] = {}
    for line in text:
        cells = _cells(line)
        if cells and cells[0] in TOTALS and len(cells) >= 2:
            totals[cells[0]] = cells[1]
    ram: list[list[str]] = []
    for i, line in enumerate(text):
        cells = _cells(line)
        if not cells:
            continue
        if cells[0] == "Name" and "Type" in cells and "Size" in cells:
            ram = [rc for rc in _table(text, i) if len(rc) >= 5]
            break
    settings: dict[str, str] = {}
    for row in _section(text, "Analysis & Synthesis Settings"):
        if len(row) >= 2 and row[0] != "Option":
            settings[row[0]] = row[1]
    return {"totals": totals, "ram": ram, "settings": settings}


def fmt(n: str) -> str:
    try:
        return f"{int(n.replace(',', '')):,}"
    except ValueError:
        return n


def show_ram(rows: list[list[str]], pattern: re.Pattern) -> int:
    hits = [r for r in rows if pattern.search(r[0])]
    for r in hits:
        name, typ, mode = r[0], r[1], r[2]
        depth_a, width_a, depth_b, width_b = r[3], r[4], r[5], r[6]
        size, mif = r[7], r[8]
        print(f"  {name}")
        print(f"      {typ} | {mode} | A {depth_a}x{width_a} | B {depth_b}x{width_b}"
              f" | size {size} | MIF {mif}")
    if not hits:
        print(f"  (no RAM row matches {pattern.pattern!r}: the array is implemented in LOGIC)")
    return len(hits)


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("report", type=Path)
    ap.add_argument("--compare", type=Path, help="baseline report; print deltas against it")
    ap.add_argument("--ram", help="regex over RAM Summary hierarchy names")
    ap.add_argument("--settings", help="regex over the A&S Settings option names")
    ap.add_argument("--totals", action="store_true", help="print the A&S Resource Usage Summary")
    args = ap.parse_args(argv)

    new = parse(args.report)
    if not new["totals"] and not new["ram"]:
        print(f"res_exp_ram: {args.report} has no Analysis & Synthesis tables", file=sys.stderr)
        return 1
    base = parse(args.compare) if args.compare else None
    rc = 0

    if args.ram:
        pat = re.compile(args.ram)
        print(f"RAM Summary rows matching {args.ram!r}  [{args.report.name}]")
        if show_ram(new["ram"], pat) == 0:
            if base:
                print(f"  baseline had {sum(1 for r in base['ram'] if pat.search(r[0]))} such row(s)")
            rc = 2
        if base:
            print(f"  -- total RAM rows in {args.report.name}: {len(new['ram'])}"
                  f" (baseline {args.compare.name}: {len(base['ram'])})")

    if args.settings:
        pat = re.compile(args.settings)
        print(f"A&S Settings matching {args.settings!r}")
        hits = 0
        for opt, val in new["settings"].items():
            if pat.search(opt):
                hits += 1
                old = base["settings"].get(opt) if base else None
                mark = "" if old is None or old == val else f"   (baseline: {old})"
                print(f"  {opt} = {val}{mark}")
        if not hits:
            print("  (none)")
            rc = 2

    if args.totals:
        print(f"A&S Resource Usage Summary  [{args.report.name}]")
        for key in TOTALS:
            val = new["totals"].get(key, "-")
            line = f"  {key:<45} {fmt(val):>12}"
            if base:
                old = base["totals"].get(key, "-")
                try:
                    delta = int(val.replace(",", "")) - int(old.replace(",", ""))
                    line += f"   (baseline {fmt(old):>12}, delta {delta:+,})"
                except ValueError:
                    line += f"   (baseline {old})"
            print(line)

    if args.compare:
        added = [r[0] for r in new["ram"] if r[0] not in {b[0] for b in base["ram"]}]
        gone = [r[0] for r in base["ram"] if r[0] not in {n[0] for n in new["ram"]}]
        if added:
            print("RAM rows ADDED by the change:")
            for name in added:
                print(f"  + {name}")
        if gone:
            print("RAM rows REMOVED by the change:")
            for name in gone:
                print(f"  - {name}")
    return rc


if __name__ == "__main__":
    raise SystemExit(main())
