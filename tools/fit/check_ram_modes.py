#!/usr/bin/env python3
"""check_ram_modes.py -- every declared memory infers as the block type, port mode and COUNT it was written for.

Quartus can satisfy a memory in a shape its author did not intend and say nothing: a true dual-port lane
with a read-enable hold became two simple dual-port copies (6 M10K where 3 were meant), and a memory that
stops inferring becomes registers. This reads a map report's RAM Summary and, for each EXPECTED entry,
counts the rows whose hierarchy name matches its pattern: the count, the type (M10K block / MLAB) and the
mode (Simple Dual Port / True Dual Port / Single Port / ROM) must all be what the entry declares.

  python3 tools/fit/check_ram_modes.py                 the compile's map report (.build/quartus, or
                                                   $QUARTUS_SCRATCH)/output_files/z486_mister.map.rpt
  python3 tools/fit/check_ram_modes.py --report FILE   any map.rpt (a fit's output_files/ holds one)
  python3 tools/fit/check_ram_modes.py --list          also print every matching row
  python3 tools/fit/check_ram_modes.py --selftest      plant each defect into a synthetic RAM Summary; each must FAIL

Exit 0 = every entry holds, 1 = a finding, 2 = no map report (SKIP, never a pass).
The entries describe the base build; a profile that drops a block (CDROM_EN 0, say) reports it missing.
"""
import argparse
import os
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import res_exp_ram  # noqa: E402

REPO = Path(__file__).resolve().parents[2]

# (name regex over the RAM Summary hierarchy, type, mode, count, what it is)
EXPECTED = [
    (r"pc9821_gfx_palette:u_palette\|altsyncram:g_lane\[\d\]\.u_lane\|", "M10K block", "True Dual Port", 3,
     "the 256-colour palette lanes: port A the CPU write and read-back, port B the dot"),
    (r"pc9821_gfx_palette:u_palette\|altdpram:lane_[grb]_rtl_0\|", "MLAB", "Simple Dual Port", 3,
     "the 16-colour display palette lanes (asynchronous read)"),
    (r"pc9821_gfx_palette:u_palette\|altsyncram:", "M10K block", "True Dual Port", 3,
     "every block RAM in the palette: no second copy of a lane"),
    (r"pc9821_crtc:u_crtc\|altsyncram:pal_rtl_\d\|", "M10K block", "Simple Dual Port", 1,
     "the 16-colour palette read-back, one byte-enabled block"),
]


# A report's RAM rows as res_exp_ram.parse returns them, one set that satisfies EXPECTED: --selftest plants
# its defects into these, so the self-test needs no compile.
_P = "emu:emu|pc9821_system:core|pc9821_video_mixer:video_mixer|pc9821_gfx_palette:u_palette|"
SYNTH = ([[_P + "altsyncram:g_lane[%d].u_lane|altsyncram_x:auto_generated|ALTSYNCRAM" % i,
           "M10K block", "True Dual Port", "256", "8"] for i in range(3)] +
         [[_P + "altdpram:lane_%s_rtl_0|dpram_x:auto_generated|ALTDPRAM_INSTANCE" % c,
           "MLAB", "Simple Dual Port", "16", "4"] for c in "grb"] +
         [["emu:emu|pc9821_system:core|pc9821_crtc:u_crtc|altsyncram:pal_rtl_0|altsyncram_x:auto_generated|ALTSYNCRAM",
           "M10K block", "Simple Dual Port", "16", "24"]])


def default_report():
    scratch = Path(os.environ.get("QUARTUS_SCRATCH") or (REPO / ".build" / "quartus"))
    return scratch / "output_files" / "z486_mister.map.rpt"


def check(rows, listing=False):
    probs = []
    for pat, typ, mode, count, what in EXPECTED:
        rx = re.compile(pat)
        hits = [r for r in rows if rx.search(r[0])]
        if listing:
            print("%s  (%s)" % (pat, what))
            for r in hits:
                print("    %s | %s | %s | %sx%s" % (r[0], r[1], r[2], r[3], r[4]))
        if len(hits) != count:
            probs.append("%s: %d RAM rows, want %d (%s)" % (pat, len(hits), count, what))
        for r in hits:
            if r[1] != typ or r[2] != mode:
                probs.append("%s: %s is %s / %s, want %s / %s (%s)" % (pat, r[0], r[1], r[2], typ, mode, what))
    return probs


def selftest(rows):
    bad = 0
    if check(rows):
        print("selftest: the unplanted report must pass first")
        return 1
    plants = []
    for pat, typ, mode, count, what in EXPECTED:
        rx = re.compile(pat)
        hit = next(r for r in rows if rx.search(r[0]))
        plants.append(("a second copy of " + hit[0], rows + [list(hit)]))
        plants.append(("%s missing" % hit[0], [r for r in rows if r is not hit]))
        other_mode = "Simple Dual Port" if mode != "Simple Dual Port" else "True Dual Port"
        plants.append(("%s as %s" % (hit[0], other_mode),
                       [(r[:2] + [other_mode] + r[3:]) if r is hit else r for r in rows]))
        other_type = "MLAB" if typ != "MLAB" else "M10K block"
        plants.append(("%s in %s" % (hit[0], other_type),
                       [(r[:1] + [other_type] + r[2:]) if r is hit else r for r in rows]))
    for name, planted in plants:
        caught = bool(check(planted))
        print("  plant %s: %s" % ("caught" if caught else "NOT caught", name))
        bad += not caught
    return 1 if bad else 0


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--report", type=Path)
    ap.add_argument("--list", action="store_true")
    ap.add_argument("--selftest", action="store_true")
    args = ap.parse_args()
    if args.selftest:
        return selftest(SYNTH)
    rpt = args.report or default_report()
    if not rpt.is_file():
        print("SKIP: no map report at %s (compile first, or give --report)" % rpt)
        return 2
    rows = res_exp_ram.parse(rpt)["ram"]
    if not rows:
        print("check_ram_modes: %s has no RAM Summary" % rpt)
        return 1
    probs = check(rows, args.list)
    for p in probs:
        print("FAIL " + p)
    print("RAM MODES: %s (%d entries, %s)" % ("FAIL" if probs else "PASS", len(EXPECTED), rpt))
    return 1 if probs else 0


if __name__ == "__main__":
    sys.exit(main())
