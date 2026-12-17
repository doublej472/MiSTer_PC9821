#!/usr/bin/env python3
"""wipe_decode.py - parse PROBE2 /WIPE captures into machine numbers, each with the
hypothesis the experiment tests and its verdict, and (with --core) beside the same
binary's run on the core.

Usage:
    python3 tools/hwprobe/probe2/wipe_decode.py WIPE.TXT [WIPE2.TXT ...] [--core CORE.TXT]
    python3 tools/hwprobe/probe2/wipe_decode.py --selftest

WHAT IT DECODES. `PROBE2 /WIPE` (tools/hwprobe/probe2/probe2.s, section /WIPE)
replicates the C-Lab logo's wipe step (CLABLOGO.EXE `CS:0x2C0`) in the game's own
640x400 16-colour mode and prints one `WIPE ...` row per measurement:

    PROBE2 BEGIN id=1A2B3C4D args= /WIPE
    WIPE ASFOUND 0068=18 006A=00 007C=FF 00A4=00 00A6=00 0002=7D
    WIPE W1 MIX=alu OPS=6 ITERS=1048576 ARTIC=...
    WIPE W1 MIX=rowbody ITERS=9900 ARTIC=...
    WIPE W1 MIX=rowbody-gfx ITERS=9900 ARTIC=...
    WIPE W6 CALL=41 ARTIC=...
    WIPE W5 FRAMES=64 LINES=27799 ARTIC=344234
    WIPE STEP ARM=W2 MODE=disp-on IDX=0 FILL=... ROWS=... FLIP=... TOTAL=... IRQ=0
    WIPE W3 GDC STOP AH=41h 00A0=xx
    WIPE W3 GDC START AH=40h 00A0=xx
    WIPE W4 IMR 0002=7D window=79 readback=79
    WIPE W4 IMR restored 0002=7D now=7D vector=FD80:0937 IRQS=3
    WIPE RESTORE 007C<-00 006A<-00 00A4=00 -> 00 00A6=00 -> 00 0002=7D -> 7D
    WIPE RESTVEC FD80:0937 -> FD80:0937

TIME BASE. 1 ARTIC tick = 3255.208333 ns (307 200 Hz); nothing is scaled by a
run-local constant.

THE CORE COLUMN is the same PROBE2.COM /WIPE run on the core (--core). The BEGIN
row's id= is the binary's checksum; captures whose ids differ are not the same
binary and the decoder says so. A capture without an id predates it.

OLDER CAPTURES. Rows the probe no longer prints are decoded as void, not as data:
a `WIPE W3 DISPLAY 0068=..` row wrote a byte with bits 7:4 set to the MODE FF1
command port, which ignores it (NP2kai io/gdc.c gdc_o68), so that W3 arm never
blanked anything; a STEP row without IRQ= cannot place the W4C deliveries inside
a step; and a RESTORE row that replays `007C=FF` left the GRCG on (0x7C reads FF
whatever it holds, docs/probes/RDBACK.TXT).

DEGENERACY IS REFUSED, NOT AVERAGED. A capture with no BEGIN/END:WIPE pair, no
STEP rows, a missing arm, a step whose phases do not add up to its own TOTAL, or a
RESTORE row whose read-back differs from the as-found byte is reported and the
derived numbers are withheld.

Nothing here talks to hardware; it is a pure text parser.
"""

from __future__ import annotations

import argparse
import re
import sys

NS_PER_TICK = 1e9 / 307_200
# The machine's frame: docs/probes/CRT31K.TXT `RUN frames=60 ticks=326700` (5445 ticks) and
# `vtotal=440` (440 lines).
MACHINE_FRAME_TICKS = 5_445.0
MACHINE_LINES = 440
LOGO_EDGES = 281.0
# W6 band: the mode set's own estimate, ~50-75 ms on the machine.
W6_BAND_MS = (50.0, 75.0)
# CALL=6a is one OUT: more than this many ticks (~100 us) is print time in the delta.
W6_OUT_MAX_TICKS = 30

ID_RE = re.compile(r"PROBE2 BEGIN(?: id=([0-9A-Fa-f]{8}))?")
STEP_RE = re.compile(
    r"WIPE STEP ARM=(\S+) MODE=(\S+) IDX=(\d+) FILL=(\d+) ROWS=(\d+) FLIP=(\d+) TOTAL=(\d+)"
    r"(?: IRQ=(\d+))?")
W1_RE = re.compile(r"WIPE W1 MIX=(\S+)(?: OPS=(\d+))? ITERS=(\d+) ARTIC=(\d+)")
W6_RE = re.compile(r"WIPE W6 CALL=(\S+) ARTIC=(\d+)")
W5_RE = re.compile(r"WIPE W5 FRAMES=(\d+) LINES=(\d+) ARTIC=(\d+)")
REST_RE = re.compile(r"WIPE RESTORE (.+)$")
RESTV_RE = re.compile(r"WIPE RESTVEC ([0-9A-Fa-f]{4}:[0-9A-Fa-f]{4}) -> "
                      r"([0-9A-Fa-f]{4}:[0-9A-Fa-f]{4})")
IRQIMR_RE = re.compile(r"WIPE W4 IMR 0002=([0-9A-Fa-f]{2}) window=([0-9A-Fa-f]{2}) "
                       r"readback=([0-9A-Fa-f]{2})")
IRQEND_RE = re.compile(r"WIPE W4 IMR restored 0002=([0-9A-Fa-f]{2}) now=([0-9A-Fa-f]{2}) "
                       r"vector=([0-9A-Fa-f]{4}:[0-9A-Fa-f]{4}) IRQS=(\d+)")
OLD_DISP_RE = re.compile(r"WIPE W3 DISPLAY 0068=([0-9A-Fa-f]{2}) -> blank "
                         r"([0-9A-Fa-f]{2}) readback=([0-9A-Fa-f]{2})")
GDC_RE = re.compile(r"WIPE W3 GDC (STOP|START) AH=4[01]h 00A0=([0-9A-Fa-f]{2})")
ASFOUND_RE = re.compile(r"WIPE ASFOUND (.+)$")
PORTVAL_RE = re.compile(r"([0-9A-Fa-f]{4})=([0-9A-Fa-f]{2})")
PORTBACK_RE = re.compile(r"([0-9A-Fa-f]{4})=([0-9A-Fa-f]{2}) -> ([0-9A-Fa-f]{2})")
PORTCMD_RE = re.compile(r"([0-9A-Fa-f]{4})<-([0-9A-Fa-f]{2})")

ARM_ORDER = ["W2", "W3", "W3B", "W4A", "W4B", "W4C"]
# Ports the probe restores as commands: their read is not their state.
CMD_PORTS = {"0068", "006A", "007C"}


def ns(ticks: float) -> float:
    return ticks * NS_PER_TICK


def ms(ticks: float) -> float:
    return ticks * NS_PER_TICK / 1e6


def w5_bounds(frames: int, count: int) -> tuple[float, float]:
    """W5 counts `frames` VSYNC edges from an arbitrary raster phase, so the window holds
    between frames-1 and frames whole frames: a per-frame quantity (ticks, or bit-6 edges)
    lies in [count/frames, count/(frames-1)]."""
    return count / frames, count / max(frames - 1, 1)


def verdict(ok: bool | None) -> str:
    if ok is None:
        return "INDETERMINATE"
    return "CONFIRMED" if ok else "REFUTED"


class Capture:
    def __init__(self, path: str):
        self.path = path
        self.begin = self.end = False
        self.image_id: str | None = None
        self.steps: dict[str, list[tuple]] = {}
        self.w1: dict[str, tuple] = {}
        self.w6: list[tuple] = []
        self.w5: tuple | None = None
        self.asfound: dict[str, str] = {}
        self.restore: dict[str, tuple] = {}
        self.restore_cmd: dict[str, str] = {}
        self.restvec: tuple | None = None
        self.irq_imr: tuple | None = None
        self.irq_end: tuple | None = None
        self.old_disp: list[tuple] = []
        self.gdc: dict[str, str] = {}

    def parse_lines(self, lines) -> None:
        for raw in lines:
            line = raw.rstrip("\r\n")
            m = ID_RE.match(line)
            if m:
                self.image_id = m.group(1)
                continue
            if "BEGIN:WIPE" in line:
                self.begin = True
            if "END:WIPE" in line:
                self.end = True
            m = STEP_RE.match(line)
            if m:
                irq = int(m.group(8)) if m.group(8) is not None else None
                self.steps.setdefault(m.group(1), []).append(
                    (m.group(2), int(m.group(3)), int(m.group(4)),
                     int(m.group(5)), int(m.group(6)), int(m.group(7)), irq))
                continue
            m = W1_RE.match(line)
            if m:
                self.w1[m.group(1)] = (int(m.group(3)), int(m.group(4)))
                continue
            m = W6_RE.match(line)
            if m:
                self.w6.append((m.group(1), int(m.group(2))))
                continue
            m = W5_RE.match(line)
            if m:
                self.w5 = (int(m.group(1)), int(m.group(2)), int(m.group(3)))
                continue
            m = ASFOUND_RE.match(line)
            if m:
                self.asfound = {p: v for p, v in PORTVAL_RE.findall(m.group(1))}
                continue
            m = REST_RE.match(line)
            if m:
                for p, was, now in PORTBACK_RE.findall(m.group(1)):
                    self.restore[p] = (was, now)
                for p, v in PORTCMD_RE.findall(m.group(1)):
                    self.restore_cmd[p] = v
                continue
            m = RESTV_RE.match(line)
            if m:
                self.restvec = (m.group(1), m.group(2))
                continue
            m = IRQIMR_RE.match(line)
            if m:
                self.irq_imr = m.groups()
                continue
            m = IRQEND_RE.match(line)
            if m:
                self.irq_end = m.groups()
                continue
            m = OLD_DISP_RE.match(line)
            if m:
                self.old_disp.append(m.groups())
                continue
            m = GDC_RE.match(line)
            if m:
                self.gdc[m.group(1)] = m.group(2)
                continue

    def parse(self) -> None:
        with open(self.path, "r", errors="replace") as fh:
            self.parse_lines(fh)


def arm_stats(steps: list[tuple]) -> dict:
    """Per-arm aggregation: whole-step and per-phase first-step / steady-state."""
    idx = [s[1] for s in steps]
    total = [s[5] for s in steps]
    steady = total[1:] if len(total) > 1 else total
    rest = steps[1:] if len(steps) > 1 else steps
    out = {
        "n": len(steps),
        "mode": steps[0][0],
        "first": total[0],
        "steady": sum(steady) / len(steady),
        "fill": sum(s[2] for s in rest) / len(rest),
        "rows": sum(s[3] for s in rest) / len(rest),
        "flip": sum(s[4] for s in rest) / len(rest),
        "idx_ok": idx == list(range(len(steps))),
        "total": total,
        "max": max(total),
        "min": min(total),
        "median": sorted(total)[len(total) // 2],
        "irq": [s[6] for s in steps],
    }
    out["phase_sum_ok"] = all(s[2] + s[3] + s[4] == s[5] for s in steps)
    return out


def w3_judge(cap: Capture) -> tuple[str | None, str]:
    """(None, why) when the W3 arm is void; ("ok", note) when the GDC rows are present."""
    if cap.old_disp:
        bad = [r for r in cap.old_disp if int(r[1], 16) & 0xF0 or r[1] == r[0]]
        why = ("the blank wrote " + ", ".join(f"0068<-{r[1]}" for r in cap.old_disp) +
               ": 0x68 is the MODE FF1 command port and ignores a byte with bits 7:4 set "
               "(NP2kai io/gdc.c gdc_o68), and its read is not DISP")
        return (None, why if bad else why + " - this binary's W3 is not the GDC stop")
    if "STOP" not in cap.gdc or "START" not in cap.gdc:
        return (None, "no WIPE W3 GDC STOP/START rows")
    return ("ok", f"0xA0 after STOP {cap.gdc['STOP']}, after START {cap.gdc['START']}")


def w4_judge(arms: dict) -> tuple[bool | None, str]:
    """Per-step deliveries in W4C. The bound is the slowest delivery step over the median of
    the steps without one; IF=0's spread is the noise floor."""
    c = arms["W4C"]
    if any(i is None for i in c["irq"]):
        return (None, "the STEP rows carry no IRQ= count (an older binary): the IRQS total "
                      "includes print-time deliveries and the consume edge, so no delivery "
                      "is known to fall inside a step")
    hit = [t for t, i in zip(c["total"], c["irq"]) if i]
    quiet = sorted(t for t, i in zip(c["total"], c["irq"]) if not i)
    if not hit:
        return (None, "no delivery fell inside a step's brackets")
    if not quiet:
        return (None, "every step held a delivery: no undisturbed step to compare against")
    spike = max(hit) - quiet[len(quiet) // 2]
    jitter = arms["W4A"]["max"] - arms["W4A"]["min"]
    ok = spike > jitter and spike >= 2
    return (ok, f"{sum(i for i in c['irq'] if i)} deliveries in {len(hit)} step(s); the "
                f"slowest such step is {ns(spike)/1000:+.1f} us over the quiet median "
                f"(the bound on one delivery's cost), against an IF=0 spread of "
                f"{ns(jitter)/1000:.1f} us")


def w6_judge(w6: list[tuple]) -> tuple[bool | None, float, list[str]]:
    notes = []
    fwd = [(c, t) for c, t in w6 if not c.endswith("R")]
    total = sum(t for _, t in fwd)
    for c, t in fwd:
        if c == "6a" and t > W6_OUT_MAX_TICKS:
            notes.append(f"CALL=6a is {t} ticks for one OUT: the delta holds the previous "
                         f"row's DOS output (a binary that took the base before printing); "
                         f"the per-call values are contaminated")
    total_ms = ns(total) / 1e6
    ok = None if notes else (W6_BAND_MS[0] <= total_ms <= W6_BAND_MS[1])
    return ok, total_ms, notes


def restore_check(cap: Capture) -> tuple[int, list[str]]:
    rc, out = 0, []
    for p in sorted(cap.restore):
        was, now = cap.restore[p]
        if p in CMD_PORTS:
            note = ""
            if p == "007C" and was == "FF":
                note = "   ** 007C<-FF replayed the FF read: the GRCG was left ON (RMW, all planes masked)"
                rc = 1
            elif p == "0068":
                note = "   (written back as read; the read is not MODE FF1 state)"
            out.append(f"{p}={was} -> {now} (command port: a read-back proves nothing){note}")
            continue
        flag = "" if was == now else "   ** NOT RESTORED"
        out.append(f"{p}={was} -> {now}{flag}")
        if was != now:
            rc = 1
    for p in sorted(cap.restore_cmd):
        out.append(f"{p}<-{cap.restore_cmd[p]} (command)")
    if "007C" in cap.restore_cmd and cap.restore_cmd["007C"] != "00":
        out.append("   ** 007C was not written 00: the GRCG is not known to be off")
        rc = 1
    return rc, out


def decode(cap: Capture, core: Capture | None = None) -> int:
    print(f"=== {cap.path} ===")
    rc = 0
    if not (cap.begin and cap.end):
        print("  ** REJECTED: no BEGIN:WIPE/END:WIPE pair - the /WIPE section hung, "
              "crashed or was never run (its last BEGIN: marker names the section that died).")
        return 1
    if not cap.steps:
        print("  ** REJECTED: no WIPE STEP rows - nothing was measured.")
        return 1
    print(f"  binary id: {cap.image_id or 'none (a binary that predates the id)'}")
    core_arms = None
    if core is not None:
        same = cap.image_id is not None and cap.image_id == core.image_id
        print(f"  core capture: {core.path} id={core.image_id or 'none'} -> "
              f"{'same binary' if same else '** NOT the same binary: the core column is not comparable'}")
        if core.steps:
            core_arms = {k: arm_stats(v) for k, v in core.steps.items()}
    else:
        print("  core column: none (give --core with the same binary's core capture)")
    if cap.asfound:
        print("  as-found: " + " ".join(f"{p}={v}" for p, v in sorted(cap.asfound.items())))
    else:
        print("  ** no ASFOUND row: the first-touch bytes are not in this capture")
        rc = 1

    print()
    print("  W1  the CPU rate: a 6-op ALU loop and the row body (W1b repeats it in "
          "graphics mode; the loop runs from L1 and main RAM, so W1b is a repeat, not a "
          "contention measurement)")
    if not cap.w1:
        print("      ** no W1 rows")
        rc = 1
    for mix in ("alu", "rowbody", "rowbody-gfx"):
        if mix not in cap.w1:
            print(f"      ** MIX={mix} missing")
            rc = 1
            continue
        iters, artic = cap.w1[mix]
        per = ns(artic) / iters
        unit = f"{per/6:.1f} ns/instr" if mix == "alu" else f"{per:.0f} ns/row"
        line = f"      {mix:<14}{iters:>9}{artic:>8}  {unit}"
        if core is not None and mix in core.w1:
            ci, ca = core.w1[mix]
            line += f"   core {ns(ca)/ci:.1f} ns/iter, machine/core {per/(ns(ca)/ci):.3f}"
        print(line)

    print()
    print("  W2/W3/W4  the replica's per-step work, and how the display and interrupt "
          "state change it")
    arms = {}
    for arm, steps in cap.steps.items():
        arms[arm] = arm_stats(steps)
        if not arms[arm]["idx_ok"]:
            print(f"      ** ARM={arm}: IDX is not 0..n-1 - a step row was lost")
            rc = 1
        if not arms[arm]["phase_sum_ok"]:
            print(f"      ** ARM={arm}: FILL+ROWS+FLIP != TOTAL on some step "
                  f"(a torn row) - this arm's numbers are withheld")
            rc = 1
    print(f"      {'ARM':<6}{'MODE':<15}{'n':>3}{'first ms':>10}{'steady ms':>11}"
          f"{'FILL us':>9}{'ROWS us':>9}{'FLIP us':>8}{'m/core':>8}")
    for arm in ARM_ORDER:
        if arm not in arms:
            print(f"      ** ARM={arm} missing from the capture")
            rc = 1
            continue
        a = arms[arm]
        if not a["phase_sum_ok"]:
            continue
        rel = ""
        if core_arms and arm in core_arms and core_arms[arm]["phase_sum_ok"]:
            rel = f"{a['steady']/core_arms[arm]['steady']:>8.3f}"
        print(f"      {arm:<6}{a['mode']:<15}{a['n']:>3}{ms(a['first']):>10.3f}"
              f"{ms(a['steady']):>11.3f}{ns(a['fill'])/1000:>9.1f}"
              f"{ns(a['rows'])/1000:>9.1f}{ns(a['flip'])/1000:>8.1f}{rel}")
    if all(k in arms and arms[k]["phase_sum_ok"] for k in ("W2", "W3", "W3B")):
        state, why = w3_judge(cap)
        on = (arms["W2"]["steady"] + arms["W3B"]["steady"]) / 2.0
        off = arms["W3"]["steady"]
        drift = arms["W3B"]["steady"] - arms["W2"]["steady"]
        if state is None:
            print(f"      W3 VOID: {why}. The W3 arm ran with the display on; no "
                  f"display-contention verdict from this capture.")
        else:
            diff = on - off
            ok = diff > abs(drift) and diff > 0.02 * on
            print(f"      W3 display contention: running {ms(on):.3f} ms vs GDC stopped "
                  f"{ms(off):.3f} ms -> {ns(diff)/1000:+.1f} us/step ({diff/on*100:+.1f}%), "
                  f"drift control {ns(drift)/1000:+.1f} us; {why}")
            print(f"      VERDICT {verdict(ok)}: "
                  f"{'the display fetch costs per-step time' if ok else 'no display-fetch cost distinguishable from drift'}")
    if all(k in arms and arms[k]["phase_sum_ok"] for k in ("W4A", "W4B", "W4C")):
        a, b, c = (arms[k]["steady"] for k in ("W4A", "W4B", "W4C"))
        irqs = int(cap.irq_end[3]) if cap.irq_end else 0
        print(f"      W4 interrupts: IF=0 {ms(a):.3f} ms, IF=1 as-found IMR {ms(b):.3f} ms, "
              f"IRQ2 unmasked {ms(c):.3f} ms (IRQS={irqs} over the whole arm, printing and "
              f"the consume edge included)")
        ok, why = w4_judge(arms)
        print(f"      VERDICT {verdict(ok)}: {why}")
        if cap.irq_imr:
            print(f"         IMR window: as-found {cap.irq_imr[0]} -> window "
                  f"{cap.irq_imr[1]}, read-back {cap.irq_imr[2]}"
                  f"{'' if cap.irq_imr[1] == cap.irq_imr[2] else '  ** MISMATCH: the mask write did not take'}")

    print()
    print("  W5  a y=525 raster would make the logo's 281 edges 5.94 s instead of 4.98 s")
    if cap.w5 is None:
        print("      ** no W5 row")
        rc = 1
    else:
        frames, lines, artic = cap.w5
        if frames <= 1 or artic <= 0:
            print("      ** degenerate W5 row (fewer than two frames or zero ticks)")
            rc = 1
        else:
            plo, phi = w5_bounds(frames, artic)
            llo, lhi = w5_bounds(frames, lines)
            print(f"      {frames} VSYNC edges, {lines} 0xA0 bit-6 edges, {artic} ARTIC ticks")
            print(f"      frame period in [{plo:.1f}, {phi:.1f}] ticks, lines/frame in "
                  f"[{llo:.1f}, {lhi:.1f}] (the window holds {frames-1} to {frames} frames); "
                  f"the machine's frame is {MACHINE_FRAME_TICKS:.0f} ticks / {MACHINE_LINES} "
                  f"lines (docs/probes/CRT31K.TXT)")
            if lhi < 1.5:
                print("      VERDICT INDETERMINATE: the bit-6 edges counted one per frame, "
                      "so this capture gives no line count")
            elif llo - 25 <= 525 <= lhi + 25 and not (llo - 25 <= 440 <= lhi + 25):
                print(f"      HYP y=525 CONFIRMED: the logo's 281 edges take "
                      f"{plo*NS_PER_TICK*LOGO_EDGES/1e9:.2f}-{phi*NS_PER_TICK*LOGO_EDGES/1e9:.2f} s")
            elif llo - 25 <= 440 <= lhi + 25:
                print("      HYP y=525 REFUTED: the line bound holds 440, not 525")
            else:
                print("      VERDICT INDETERMINATE: the line bound holds neither 440 nor 525")

    print()
    print(f"  W6  the mode set's ARTIC timeline (band {W6_BAND_MS[0]:.0f}-{W6_BAND_MS[1]:.0f} ms)")
    if not cap.w6:
        print("      ** no W6 rows")
        rc = 1
    else:
        for call, ticks in cap.w6:
            print(f"      CALL={call:<4} {ticks:>7} ticks {ns(ticks)/1e6:>9.3f} ms")
        ok, total_ms, notes = w6_judge(cap.w6)
        for n in notes:
            print(f"      ** {n}")
        print(f"      VERDICT {verdict(ok)}: the four forward calls total {total_ms:.3f} ms")

    print()
    print("  RESTORE")
    r, lines_out = restore_check(cap)
    rc |= r
    for ln in lines_out:
        print("      " + ln)
    if cap.restvec:
        a, b = cap.restvec
        print(f"      INT 0Ah {a} -> {b}{'' if a == b else '   ** VECTOR NOT RESTORED'}")
        if a != b:
            rc = 1
    if not cap.restore and not cap.restore_cmd:
        print("      ** no RESTORE row in the capture - the restore cannot be checked")
        rc = 1
    if cap.irq_end:
        was, now = cap.irq_end[0], cap.irq_end[1]
        print(f"      master IMR (W4C) 0002={was} -> {now}"
              f"{'' if was == now else '   ** NOT RESTORED'}")
        if was != now:
            rc = 1
    print()
    return rc


def spread(caps: list[Capture]) -> None:
    """W1's rate across captures: the same binary should repeat it."""
    if len(caps) < 2:
        return
    print("=== W1 across captures (a CPU constant must repeat) ===")
    for mix in ("alu", "rowbody", "rowbody-gfx"):
        vals = [(c.path, c.image_id, c.w1[mix][1]) for c in caps if mix in c.w1]
        if len(vals) < 2:
            continue
        ticks = [v[2] for v in vals]
        lo, hi = min(ticks), max(ticks)
        ids = {v[1] for v in vals}
        print(f"  {mix:<12} ARTIC {lo}..{hi} ({(hi-lo)/lo*100:.1f}% spread)"
              f"{'' if len(ids) == 1 and None not in ids else '  ids: ' + ', '.join(str(i) for i in sorted(ids, key=str))}")
    print()


def selftest() -> int:
    bad = []
    # W5's fencepost: 64 edges over 344,234 ticks and 27,799 bit-6 edges; the machine's
    # 5445 ticks / 440 lines lie inside the [N, N-1] frame bounds.
    plo, phi = w5_bounds(64, 344_234)
    llo, lhi = w5_bounds(64, 27_799)
    if not plo <= MACHINE_FRAME_TICKS <= phi:
        bad.append(f"frame {MACHINE_FRAME_TICKS} outside {plo:.1f}-{phi:.1f}")
    if not llo <= MACHINE_LINES <= lhi:
        bad.append(f"440 lines outside {llo:.1f}-{lhi:.1f}")
    if w5_bounds(1, 100) != (100.0, 100.0):
        bad.append("one edge must not divide by zero")
    # Old-binary rows are void, new rows parse.
    old = Capture("old")
    old.parse_lines([
        "PROBE2 BEGIN\n",
        "WIPE STEP ARM=W4C MODE=irq2-unmasked IDX=0 FILL=1 ROWS=2 FLIP=3 TOTAL=6\n",
        "WIPE W3 DISPLAY 0068=18 -> blank 18 readback=18\n",
        "WIPE RESTORE 0068=18 -> 18 006A=00 -> 00 007C=FF -> FF 0002=7D -> 7D\n",
        "WIPE W6 CALL=41 ARTIC=5250\n", "WIPE W6 CALL=6a ARTIC=1127\n",
    ])
    if old.image_id is not None or old.steps["W4C"][0][6] is not None:
        bad.append("old rows parsed an id or an IRQ count")
    if w3_judge(old)[0] is not None:
        bad.append("an old W3 DISPLAY row was not void")
    if restore_check(old)[0] != 1:
        bad.append("a 007C=FF replay was not flagged")
    if w6_judge(old.w6)[0] is not None:
        bad.append("a 1127-tick CALL=6a was not flagged")
    new = Capture("new")
    new.parse_lines([
        "PROBE2 BEGIN id=1A2B3C4D args= /WIPE\n",
        "WIPE W3 GDC STOP AH=41h 00A0=24\n", "WIPE W3 GDC START AH=40h 00A0=04\n",
        "WIPE RESTORE 007C<-00 006A<-00 00A4=00 -> 00 0002=7D -> 7D\n",
        "WIPE W6 CALL=6a ARTIC=3\n",
    ])
    if new.image_id != "1A2B3C4D":
        bad.append("the BEGIN id did not parse")
    if w3_judge(new)[0] != "ok":
        bad.append("the GDC STOP/START rows were not accepted")
    if restore_check(new)[0] != 0 or new.restore_cmd.get("007C") != "00":
        bad.append("the command restore did not parse or was flagged")
    if w6_judge(new.w6)[2]:
        bad.append("a 3-tick CALL=6a was flagged")
    # W4: the bound comes from steps with a delivery against the quiet median.
    steps = [("m", i, 0, 0, t, t, q) for i, (t, q) in enumerate(
        [(100, 0), (100, 0), (130, 1), (101, 0), (100, 0)])]
    quiet = [("m", i, 0, 0, t, t, 0) for i, t in enumerate([100, 101, 100, 100, 101])]
    ok, _ = w4_judge({"W4C": arm_stats(steps), "W4A": arm_stats(quiet)})
    if ok is not True:
        bad.append("a 30-tick delivery step was not judged a cost")
    nodata = [s[:6] + (None,) for s in steps]
    if w4_judge({"W4C": arm_stats(nodata), "W4A": arm_stats(quiet)})[0] is not None:
        bad.append("steps without IRQ= were judged")
    for b in bad:
        print("SELFTEST FAIL:", b)
    print("wipe_decode selftest:", "FAIL" if bad else "PASS")
    return 1 if bad else 0


def main() -> int:
    if sys.argv[1:] == ["--selftest"]:
        return selftest()
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("captures", nargs="+")
    ap.add_argument("--core", help="the same binary's /WIPE capture on the core")
    args = ap.parse_args()
    rc = 0
    core = None
    if args.core:
        core = Capture(args.core)
        try:
            core.parse()
        except OSError as exc:
            print(f"** cannot read the core capture: {exc}")
            return 1
    caps = []
    for path in args.captures:
        cap = Capture(path)
        try:
            cap.parse()
        except OSError as exc:
            print(f"=== {path} ===\n  ** cannot read: {exc}")
            rc = 1
            continue
        caps.append(cap)
        rc |= decode(cap, core)
    spread(caps)
    return rc


if __name__ == "__main__":
    sys.exit(main())
