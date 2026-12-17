#!/usr/bin/env python3
"""gfxbenc2_decode.py - parse a GFXBENC2 capture into per-case machine numbers.

Usage:
    python3 tools/hwprobe/gfxbenc2/gfxbenc2_decode.py GFX2.TXT [GFX2B.TXT ...]

GFXBENC2 (tools/hwprobe/gfxbenc2/gfxbenc2.s) is the real-machine per-subsystem graphics
benchmark. It prints one line per timed case:

    GFX2 <TAG> UNITS=<n> ARTIC=<ticks> CLK50=<total> PER=<per-unit>

where UNITS is the case's own count, ARTIC is the raw 24-bit counter delta at the
documented 307200 Hz, CLK50 = ARTIC * 50000000 / 307200 (cycles of a 50 MHz
clock), and PER = CLK50 * 1000 / UNITS (milli-cycles per unit).

TIME BASE. ARTIC ticks are converted BOTH ways with the device clocks and no
run-local scale (the /TIME ladder's lesson): absolute ns = ticks * 3255.208 (307200 Hz,
machine-confirmed by a raster check on the machine), and 50 MHz cycles, the clock
tb_pc9821_gfx_scene runs at (`CYCLE_NS = 20`), for diffing against that bench. The
core's own clk_sys is not 50 MHz (tools/hwprobe/hwtime.py CLK_SYS_HZ_BASE); compare
with a core build in ns. The printed CLK50/PER fields are
recomputed from ARTIC here and flagged if they disagree (integer rounding).

CONTROLS. CTRLPW / CTRLGC / CTRLCP are loop-shell control rows (the ioprobe
discipline: the same loop with each GVRAM access replaced by a register op).
The decoder nets each matched case and prints the per-op NS that the GVRAM pacing
benches' fail-first constants need (tb_pc9821_gvram_latency, tb_pc9821_egc_xe10_pace):

    GRCG_RMW net = (GRCG_RMW - CTRLGC) / 16    ns per 4-plane RMW word
    PW4RW    net = (PW4RW - CTRLPW) / 128     ns per access (32 per RMW word)
    PLANE_COPY net = (PLANE_COPY - CTRLCP) / 32   ns per access (16 pairs)

PW1-PW4 are gross-only: CTRLPW is PW4RW's pw_rw=1 shell, and PW1-PW4 run the
pw_rw=0 arm, so the Xe10's PW4 reads below CTRLPW (docs/probes/GFX2.TXT). The EGC
and text rows are gross-only too (their shells have no matched control).

EGC3100 - EGC3100SP is the page-switch PATH: two `out 0xA6` plus two calls of
egc_page_set and the stores that set its page byte, not the port's I/O class
(XE10T's W8_00A6 row is the port cost).

The table beside the CORE's own benchmark numbers (tools/bench.py gfx_scene at
the tip named in CORE_GFX_SCENE_SRC; the decoder prints that provenance and its
per-phase raw totals in its header block):

    gfx_scene A  1983 clk_sys/sprite   the plain plane-window draw (40 in 79340)
    gfx_scene B   336 clk_sys/sprite   the EGC 0x3100 blit (40 in 13451)
    gfx_scene D  2401 clk_sys/sprite   the full busy scene (40 in 96040)
    gfx_scene G   505 clk_sys/row      the playfield shake (EGC 0x28F0, sft=2;
                                       400 rows in 202366)

A hand-copied bench number rots: before the
per-operation GVRAM acceptance period this table read 1952 / 343 / 3319 / 513.
Re-run the bench named in CORE_GFX_SCENE_SRC and compare before trusting a copy.

Nothing here talks to hardware; it is a pure text parser.
"""

from __future__ import annotations

import argparse
import re
import sys

CLK_PER_TICK = 50_000_000 / 307_200
NS_PER_TICK = 1e9 / 307_200

CORE_GFX_SCENE_SRC = "tools/bench.py gfx_scene @ 5756409"
CORE = {
    "gfx_scene A": (40, 79_340, "clk_sys/sprite"),
    "gfx_scene B": (40, 13_451, "clk_sys/sprite"),
    "gfx_scene D": (40, 96_040, "clk_sys/sprite"),
    "gfx_scene G": (400, 202_366, "clk_sys/row"),
}


def core_per_unit(name: str) -> float:
    """The bench's own clk_sys per unit: its integer division of the phase total."""
    units, total, _ = CORE[name]
    return total // units


META = {
    "PW1": ("1-plane window write", "sprite", 16, None, None),
    "PW2": ("2-plane window write", "sprite", 32, None, None),
    "PW3": ("3-plane window write", "sprite", 48, None, None),
    "PW4": ("4-plane window write", "sprite", 64, None, None),
    "PW4RW": ("4-plane read-modify-write", "sprite", 128, "gfx_scene A", "CTRLPW"),
    "CTRLPW": ("PW4RW loop shell, accesses replaced (control)", "sprite", 128,
               None, None),
    "EGC3100": ("EGC 0x3100 put, page1->page0", "sprite", 16, "gfx_scene B", None),
    "EGC3100SP": ("EGC 0x3100 put, same page", "sprite", 16, None, None),
    "EGC28F0": ("EGC 0x28F0 shifted copy sft=2", "sprite", 16, None, None),
    "EGC1400": ("EGC 0x1400 solid colour fill", "sprite", 16, None, None),
    "EGC0CF0": ("EGC 0x0CF0 ROP F0 write feed", "sprite", 16, None, None),
    "GRCG_TDW": ("GRCG TDW tile clear", "sprite", 16, None, "CTRLGC"),
    "GRCG_RMW": ("GRCG RMW erase", "sprite", 16, None, "CTRLGC"),
    "CTRLGC": ("GRCG fill loop shell, store replaced (control)", "sprite", 16,
               None, None),
    "PLANE_COPY": ("plain plane-0 -> plane-1 copy", "sprite", 32, None, "CTRLCP"),
    "CTRLCP": ("PLANE_COPY loop shell, accesses replaced (control)", "sprite", 32,
               None, None),
    "TRAM_FILL": ("text-plane TRAM fill", "line", 160, None, None),
    "CG_FONT": ("CG font read via 0xA9", "glyph", 0, None, None),
    "TXT_LINE": ("whole text subsystem per line", "line", 0, None, None),
}

LINE_RE = re.compile(
    r"^GFX2\s+(\S+)\s+UNITS=(\d+)\s+ARTIC=(\d+)\s+CLK50=(\d+)\s+PER=(\d+)\s*$"
)


def parse(path: str) -> tuple[list, bool]:
    cases = []
    begin = end = False
    with open(path, "r", errors="replace") as fh:
        for raw in fh:
            line = raw.rstrip("\r\n")
            if "BEGIN:GFXBENC2" in line:
                begin = True
            if "END:GFXBENC2" in line:
                end = True
            m = LINE_RE.match(line)
            if m:
                cases.append((m.group(1), int(m.group(2)), int(m.group(3)),
                              int(m.group(4)), int(m.group(5))))
    return cases, (begin and end)


def ns_per_unit(units: int, artic: int) -> float:
    return artic * NS_PER_TICK / units if units else float("nan")


def net_ns(by: dict, tag: str, divisor: int) -> tuple[float, str]:
    """(net ns per op, note) = (tag - its control) per unit / ops per unit."""
    shape, unit, accesses, core, ctrl = META.get(tag, ("?", "?", 0, None, None))
    if not ctrl or ctrl not in by or tag not in by:
        return float("nan"), f"needs {ctrl} (no matched control row in this capture)"
    t_units, t_artic = by[tag][1], by[tag][2]
    c_units, c_artic = by[ctrl][1], by[ctrl][2]
    gross = ns_per_unit(t_units, t_artic)
    shell = ns_per_unit(c_units, c_artic)
    return (gross - shell) / divisor, f"{tag} {gross:.0f} - {ctrl} {shell:.0f}"


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("captures", nargs="+")
    args = ap.parse_args()

    rc = 0
    for path in args.captures:
        cases, complete = parse(path)
        print(f"=== {path} ===")
        if not cases:
            print("  no GFX2 case lines found")
            rc = 1
            continue
        if not complete:
            print("  WARNING: no BEGIN/END:GFXBENC2 pair - a section may have hung "
                  "(the earlier cases are still valid)")
        print("  anchor: ARTIC 307200 Hz -> 3255.208 ns/tick; 162.7604 clk50/tick")
        print(f"  core column: {CORE_GFX_SCENE_SRC} ->")
        for key, (units, total, unit) in CORE.items():
            print(f"    {key.split()[-1]} {total // units} {unit} "
                  f"({units} units in {total} clk_sys)")
        print("    re-check it against the tree: python3 tools/bench.py gfx_scene")
        print()
        print(f"  {'TAG':<11} {'CLK/unit':>10} {'ns/unit':>9} {'accs':>5} "
              f"{'ns/acc':>8} {'unit':<7} {'shape':<32} {'core':<26} {'machine/core':>12}")
        for tag, units, artic, clk50, per in cases:
            shape, unit, accesses, core, ctrl = META.get(
                tag, ("?", "?", 0, None, None))
            clk_unit = per / 1000.0
            ns_unit = ns_per_unit(units, artic)
            ns_acc = ns_unit / accesses if accesses else float("nan")
            expect_clk = artic * 50_000_000 // 307_200
            flag = "" if abs(expect_clk - clk50) <= 1 else f" (CLK50 != ARTIC-derived {expect_clk})"
            corecol = ""
            ratio = ""
            if core and core in CORE:
                cval, cunit = core_per_unit(core), CORE[core][2]
                corecol = f"{core}={cval:.0f} {cunit}"
                ratio = f"{clk_unit / cval:.3f}"
            accs_s = f"{accesses}" if accesses else "-"
            ns_acc_s = f"{ns_acc:.1f}" if accesses else "-"
            print(f"  {tag:<11} {clk_unit:>10.3f} {ns_unit:>9.0f} {accs_s:>5} "
                  f"{ns_acc_s:>8} {unit:<7} {shape:<32} {corecol:<26} {ratio:>12}{flag}")
            if tag not in META:
                print(f"     (unknown TAG {tag}: not in this decoder's table)")
                rc = 1
        by = {c[0]: c for c in cases}

        print()
        print("  NET OF CONTROL (per-op constants net of the matched loop-shell controls):")
        rmw, rmw_how = net_ns(by, "GRCG_RMW", 16)
        print(f"    GRCG RMW word (4-plane read-merge-write store) = "
              f"{rmw:.1f} ns   [{rmw_how} / 16 stores]")
        pw, pw_how = net_ns(by, "PW4RW", 128)
        print(f"    PW4RW per access (read or write of one plane word) = "
              f"{pw:.1f} ns; per 4-plane RMW word = {pw * 32:.1f} ns   [{pw_how} / 128 accs]")
        pc, pc_how = net_ns(by, "PLANE_COPY", 32)
        print(f"    PLANE_COPY per access = {pc:.1f} ns; per word moved = "
              f"{pc * 2:.1f} ns   [{pc_how} / 32 accs]")
        print("    PW1-PW4 are gross-only (CTRLPW is PW4RW's pw_rw=1 shell, not theirs);"
              "\n    the EGC and text rows are gross-only (no matched control).")

        if "EGC3100" in by and "EGC3100SP" in by:
            a = by["EGC3100"][4] / 1000.0
            b = by["EGC3100SP"][4] / 1000.0
            print()
            print(f"  page-switch path (2 x out 0xA6 + 2 egc_page_set call shells) = "
                  f"EGC3100 - EGC3100SP = {a - b:+.3f} clk50/sprite"
                  f"\n    (not the port's I/O class: XE10T W8_00A6 is the port cost)")
        if "PW4RW" in by and "PW4" in by:
            rw = by["PW4RW"][4] / 1000.0
            w = by["PW4"][4] / 1000.0
            print(f"  the read half of PW4RW = {rw - w:+.3f} clk_sys/sprite "
                  f"(PW4RW {rw:.3f} - PW4 {w:.3f})")
        if all(k in by for k in ("GRCG_RMW", "PW4RW", "EGC3100")):
            erase = by["GRCG_RMW"][4] / 1000.0
            draw = by["PW4RW"][4] / 1000.0
            restore = by["EGC3100"][4] / 1000.0
            scene = erase + draw + restore
            d_core = core_per_unit("gfx_scene D")
            print(f"  scene reconstruction = GRCG_RMW + PW4RW + EGC3100 = "
                  f"{scene:.3f} clk_sys/sprite; core gfx_scene D = {d_core:.0f} -> "
                  f"machine/core = {scene / d_core:.3f}")
        print()
    return rc


if __name__ == "__main__":
    sys.exit(main())
