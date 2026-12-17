#!/usr/bin/env python3
"""Price one memory SHAPE under the real Quartus synthesiser (quartus_map in this project's container).

Wraps the given module(s) in a throwaway Cyclone V project with the production synthesis settings and
prints the module's RAM Summary row (its absence means the array is implemented in logic) and the area
summary. Use it for inference and relative area, never for the whole design's ALUT total.

Usage:
  python3 tools/fit/res_exp_map.py --top kbd_lut_a .build/res-exp/kbd_lut_*.sv
  python3 tools/fit/res_exp_map.py --top pal_edge --ram pal --keep .build/res-exp/pal_*.sv
  python3 tools/fit/res_exp_map.py --selftest

Environment: CONTAINER_RUNTIME and QUARTUS_IMAGE, as tools/build.py reads them. A quartus_map that
exits nonzero, or a map.rpt whose Analysis & Synthesis Status is not Successful, exits 1.

"""

from __future__ import annotations

import argparse
import html
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import res_exp_ram  # noqa: E402

REPO_ROOT = Path(__file__).resolve().parents[2]
IMAGE = os.environ.get("QUARTUS_IMAGE", "docker.io/raetro/quartus:mister")
RUNTIME = os.environ.get("CONTAINER_RUNTIME", "podman")
DEVICE = "5CSEBA6U23I7"

QSF_HEAD = f"""set_global_assignment -name FAMILY "Cyclone V"
set_global_assignment -name DEVICE {DEVICE}
set_global_assignment -name TOP_LEVEL_ENTITY {{top}}
set_global_assignment -name PROJECT_OUTPUT_DIRECTORY output_files
set_global_assignment -name OPTIMIZATION_TECHNIQUE SPEED
set_global_assignment -name MUX_RESTRUCTURE ON
set_global_assignment -name REMOVE_REDUNDANT_LOGIC_CELLS ON
set_global_assignment -name ADV_NETLIST_OPT_SYNTH_WYSIWYG_REMAP ON
set_global_assignment -name PRE_MAPPING_RESYNTHESIS ON
set_global_assignment -name SYNTH_RESOURCE_AWARE_INFERENCE_FOR_BLOCK_RAM OFF
set_global_assignment -name IGNORE_VERILOG_INITIAL_CONSTRUCTS OFF
"""


def area_summary(map_rpt: Path) -> dict[str, str]:
    return res_exp_ram.parse(map_rpt)["totals"]


SYNTH_OK = re.compile(r"^; Analysis & Synthesis Status\s*; Successful", re.M)


def map_failure(returncode: int, rpt: Path) -> str | None:
    """Why this quartus_map run cannot be read (a failed analysis still writes a map.rpt, with
    no RAM table), or None."""
    if not rpt.exists():
        return f"quartus_map produced no map.rpt (exit {returncode})"
    if returncode != 0:
        return f"quartus_map exited {returncode}"
    if not SYNTH_OK.search(rpt.read_text(errors="replace")):
        return "the map.rpt's Analysis & Synthesis Status is not Successful"
    return None


def run_one(top: str, sources: list[Path], ram_pat: str, keep: bool) -> int:
    work = REPO_ROOT / ".build" / "res-exp-map" / top
    if work.exists() and not keep:
        shutil.rmtree(work)
    work.mkdir(parents=True, exist_ok=True)
    names = []
    for src in sources:
        if not src.exists():
            print(f"res_exp_map: {src} does not exist", file=sys.stderr)
            return 1
        shutil.copy(src, work / src.name)
        names.append(src.name)
    files = "".join(
        f'set_global_assignment -name SYSTEMVERILOG_FILE "{n}"\n' for n in names
    )
    (work / f"{top}.qsf").write_text(QSF_HEAD.format(top=top) + files)
    (work / f"{top}.qpf").write_text(f'PROJECT_REVISION = "{top}"\n')

    cmd = [
        RUNTIME, "run", "--rm", "--name", f"resexp-{top}",
        "-e", "HOME=/tmp", "-v", f"{work}:/work", "-w", "/work", IMAGE,
        "/opt/intelFPGA/quartus/bin/quartus_map", top,
    ]
    print(f"==> quartus_map {top}  ({', '.join(names)})")
    rpt = work / "output_files" / f"{top}.map.rpt"
    rpt.unlink(missing_ok=True)
    proc = subprocess.run(cmd, capture_output=True, text=True)
    log = work / "quartus_map.log"
    log.write_text(proc.stdout + proc.stderr)
    why = map_failure(proc.returncode, rpt)
    if why:
        print(f"res_exp_map: {why}")
        print("\n".join((proc.stdout + proc.stderr).splitlines()[-20:]))
        return 1

    parsed = res_exp_ram.parse(rpt)
    pat = re.compile(ram_pat)
    hits = [r for r in parsed["ram"] if pat.search(r[0])]
    print(f"  RAM Summary rows matching {ram_pat!r}: {len(hits)}")
    for r in hits:
        print(f"    {r[0]}")
        print(f"      {r[1]} | {r[2]} | A {r[3]}x{r[4]} | size {r[7]} | MIF {r[8]}")
    if not hits:
        print("    (none: the array is implemented in LOGIC)")
    print(f"  all RAM rows in the module: {len(parsed['ram'])}")
    for key, val in parsed["totals"].items():
        print(f"  {key:<45} {val}")
    for line in (proc.stdout + proc.stderr).splitlines():
        if "uninferred" in line:
            print("  " + html.unescape(line.strip()))
    print(f"  reports: {rpt}")
    return 0


def selftest() -> int:
    import tempfile
    fails = []
    with tempfile.TemporaryDirectory() as d:
        rpt = Path(d) / "t.map.rpt"
        if map_failure(0, rpt) is None:
            fails.append("a missing map.rpt was read")
        rpt.write_text("; Analysis & Synthesis Status     ; Failed - Mon Dec  7 00:00:00 2026 ;\n")
        if map_failure(0, rpt) is None:
            fails.append("a Failed map.rpt was read")
        rpt.write_text("; Analysis & Synthesis Status     ; Successful - Mon Dec  7 00:00:00 2026 ;\n")
        if map_failure(2, rpt) is None:
            fails.append("a nonzero quartus_map exit was read")
        if map_failure(0, rpt) is not None:
            fails.append("a Successful map.rpt was refused")
    for f in fails:
        print("SELFTEST FAIL:", f)
    print("res_exp_map selftest:", "PASS" if not fails else f"FAIL ({len(fails)})")
    return 1 if fails else 0


def main(argv: list[str] | None = None) -> int:
    if (argv if argv is not None else sys.argv[1:]) == ["--selftest"]:
        return selftest()
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("sources", nargs="+", type=Path)
    ap.add_argument("--top", required=True, help="the module with real input/output ports")
    ap.add_argument("--ram", default=".", help="regex over RAM Summary names (default: everything)")
    ap.add_argument("--keep", action="store_true", help="do not wipe an existing work dir")
    args = ap.parse_args(argv)
    return run_one(args.top, args.sources, args.ram, args.keep)


if __name__ == "__main__":
    raise SystemExit(main())
