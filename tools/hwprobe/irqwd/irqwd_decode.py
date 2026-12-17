#!/usr/bin/env python3
"""irqwd_decode.py - turn an IRQWD capture into one verdict per IRQ line.

IRQWD (tools/hwprobe/irqwd/irqwd.s) measures, on the real Xe10, whether a masked
IRQ request that a guest acks is WITHDRAWN by the machine or HELD in the 8259's
edge latch. NP2kai withdraws it for the keyboard, IDE, calendar, OPNA and MPU
(pic_resetirq) and clears the timer (picmask).

    python3 tools/hwprobe/irqwd/irqwd_decode.py IRQWD.TXT
    python3 tools/hwprobe/irqwd/irqwd_decode.py --selftest

Rows read (the probe's own strings; the IRQ0IN, IRQ9DET and IRQ12DET rows are
absent from captures of the binary before them):

    master IMR IRR ISR = mm rr ii
    slave  IMR IRR ISR = mm rr ii
    PITOUT ch0_status lo hi falls rises = ss n n n n
    IRQ0 masked poll ch0_status lo hi falls rises = ss n n n n
    IRQ0IN loop_status reprog out_falls out_rises = ss rr n n
    PITCH0 IRR before ch0-write after = bb aa
    IRQ1  keyboard 0x41 ack trig=TT latch_irr=HH postack_irr=HH
    IRQ9  IDE 0x64E ack trig=TT latch_irr=HH postack_irr=HH
    IRQ9DET ack_status bank_before after_drain_bank_irr = ss bb ii
    IRQ12 OPNA reg 0x27 ack trig=TT latch_irr=HH postack_irr=HH
    IRQ12DET prearm_irr at_reset_irr = pp ii
    IRQ15 calendar 0x128 ack trig=TT latch_irr=HH postack_irr=HH

Verdicts:
    IRQ0   falls>0            -> CLEARS the masked timer request (STEELGUN works)
           falls=0 + OUT toggling in the IRQ0 loop (IRQ0IN) -> HOLDS
           falls=0 + static OUT -> NO-PIT (void)
           no IRQ0IN row      -> the control is PITOUT, sampled in the AS-FOUND
                                 mode before the loop's reprogramming; a HOLDS or
                                 NO-PIT from it is marked as such
    PITCH0 before bit0 set and after bit0 clear -> CLEARS (the ch0 write withdraws)
    LINE   trig=0             -> NO-TRIGGER (device absent / banking wrong)
           postack_irr bit SET -> HOLDS (keep the latch)
           postack_irr bit CLEAR -> WITHDRAWS (adopt NP2kai pic_resetirq)
    IRQ12  VOID when its IRQ12DET prearm_irr has bit 4 set, or (no IRQ12DET row)
           when the as-found slave IRR already had bit 4 set: the latch can be that
           stale request, and that binary read the post-ack IRR before the
           YM2608 drops IRQ (12.21 us after the 0x27 write, XE10T-XE10-OPNA2.TXT)

The lo/hi poll counts of captures from the binary with 16-bit counters wrap: a
row whose lo+hi is not the loop's poll total is flagged.

A torn capture (no END:IRQWD, or a section missing its row) is refused: exit 1.
"""

import re
import sys

IRQ0_POLLS = 0x20 * 0xFFFF
PITOUT_POLLS = 4 * 0xFFFF

LINES = [
    ("IRQ1", "master", 0x02),
    ("IRQ9", "slave", 0x02),
    ("IRQ12", "slave", 0x10),
    ("IRQ15", "slave", 0x80),
]


def get(pattern, text):
    m = re.search(pattern, text)
    return m.group(1) if m else None


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else "-"
    if path == "--selftest":
        return selftest()
    text = sys.stdin.read() if path == "-" else open(path, "r", errors="replace").read()
    return decode(text)


def decode(text):
    if "BEGIN:IRQWD" not in text and "IRQWD - PC-9821" not in text:
        print("IRQWD DECODE: REFUSED - this is not an IRQWD capture", file=sys.stderr)
        return 1
    torn = "END:IRQWD" not in text
    if torn:
        print("IRQWD DECODE: WARNING - no END:IRQWD (torn capture); rows shown are still valid")

    print("IRQWD DECODE")
    m_state = get(r"master IMR IRR ISR = ([0-9A-Fa-f]{2} [0-9A-Fa-f]{2} [0-9A-Fa-f]{2})", text)
    s_state = get(r"slave\s+IMR IRR ISR = ([0-9A-Fa-f]{2} [0-9A-Fa-f]{2} [0-9A-Fa-f]{2})", text)
    if m_state:
        print(f"  as found: master IMR/IRR/ISR = {m_state}")
    if s_state:
        print(f"  as found: slave  IMR/IRR/ISR = {s_state}")

    missing = []

    pitout = None
    mp = re.search(r"PITOUT ch0_status lo hi falls rises = ([0-9A-Fa-f]{2}) (\d+) (\d+) (\d+) (\d+)", text)
    if mp:
        st, lo, hi, of, orr = mp.groups()
        pitout = int(of) + int(orr)
        mode = (int(st, 16) >> 1) & 7
        v = "TOGGLES" if pitout > 0 else "STATIC"
        wrap = ("" if int(lo) + int(hi) == PITOUT_POLLS
                else f"  (lo+hi = {int(lo) + int(hi)}, not {PITOUT_POLLS}: 16-bit counters wrapped)")
        print(f"  {v:12} PITOUT ch0_status={st} mode={mode} (as found) falls={of} rises={orr}"
              + wrap)
    else:
        missing.append("PITOUT")

    m0 = re.search(r"IRQ0 masked poll ch0_status lo hi falls rises = ([0-9A-Fa-f]{2}) (\d+) (\d+) (\d+) (\d+)", text)
    if m0:
        st, lo, hi, falls, rises = m0.groups()
        lo, hi, falls, rises = int(lo), int(hi), int(falls), int(rises)
        mode = (int(st, 16) >> 1) & 7
        mi = re.search(r"IRQ0IN loop_status reprog out_falls out_rises = "
                       r"([0-9A-Fa-f]{2}) ([0-9A-Fa-f]{2}) (\d+) (\d+)", text)
        if mi:
            loop_st, reprog = mi.group(1), int(mi.group(2), 16)
            ctl = int(mi.group(3)) + int(mi.group(4))
            ctl_src = "IRQ0IN"
            loop_mode = (int(loop_st, 16) >> 1) & 7
        else:
            ctl, ctl_src, loop_st, loop_mode, reprog = pitout, "PITOUT", None, None, None
        if falls > 0:
            v = "CLEARS"
        elif ctl is None:
            v = "UNKNOWN"
        elif ctl:
            v = "HOLDS"
        else:
            v = "NO-PIT"
        note = ""
        if v == "UNKNOWN":
            note = "  (no OUT control row: the control is missing - row void)"
        elif v == "NO-PIT":
            note = f"  (the {ctl_src} OUT was static - row void)"
        if v in ("HOLDS", "NO-PIT") and ctl_src == "PITOUT":
            note += "  (control sampled in the as-found mode, before the loop's mode 3)"
        if lo + hi != IRQ0_POLLS:
            note += f"  (lo+hi = {lo + hi}, not {IRQ0_POLLS}: 16-bit counters wrapped)"
        eff = (f" loop_status={loop_st} loop_mode={loop_mode} reprog={reprog:02X}"
               if loop_st is not None else "")
        print(f"  {v:12} IRQ0   ch0_status={st} mode={mode} (as found){eff} falls={falls} "
              f"rises={rises} lo={lo} hi={hi}" + note)
    else:
        missing.append("IRQ0")

    m1 = re.search(r"PITCH0 IRR before ch0-write after = ([0-9A-Fa-f]{2}) ([0-9A-Fa-f]{2})", text)
    if m1:
        pre, post = (int(x, 16) for x in m1.groups())
        if not (pre & 1):
            v = "NO-LATCH (bit0 was clear before the write)"
        elif post & 1:
            v = "HOLDS"
        else:
            v = "CLEARS (the ch0 control write withdraws IRQ0)"
        print(f"  {v:12} PITCH0 before={pre:02X} after={post:02X}")
    else:
        missing.append("PITCH0")

    for label, ctl, bit in LINES:
        m = re.search(
            label + r"\s+\S.*?trig=([0-9A-Fa-f]{2}) latch_irr=([0-9A-Fa-f]{2}) "
            r"postack_irr=([0-9A-Fa-f]{2})", text)
        if not m:
            missing.append(label)
            continue
        trig, latch_irr, post = (int(x, 16) for x in m.groups())
        note = ""
        if trig == 0:
            v = "NO-TRIGGER"
        elif post & bit:
            v = "HOLDS"
        else:
            v = "WITHDRAWS"
        if label == "IRQ9":
            d = re.search(r"IRQ9DET ack_status bank_before after_drain_bank_irr = "
                          r"([0-9A-Fa-f]{2}) ([0-9A-Fa-f]{2}) ([0-9A-Fa-f]{2})", text)
            if d:
                note = (f"  (ack status={d.group(1)}, bank as found={d.group(2)}, IRR after"
                        f" the drain and bank restore={d.group(3)})")
            elif trig:
                note = ("  (no IRQ9DET row: the IRR was read after the data drain and the"
                        " bank restore, not right after the status read)")
        if label == "IRQ12" and trig:
            d = re.search(r"IRQ12DET prearm_irr at_reset_irr = "
                          r"([0-9A-Fa-f]{2}) ([0-9A-Fa-f]{2})", text)
            if d:
                if int(d.group(1), 16) & bit:
                    v = "VOID"
                    note = f"  (prearm_irr={d.group(1)}: a request was pending before arming)"
                else:
                    note = f"  (prearm_irr={d.group(1)}, IRR at the reset write={d.group(2)})"
            elif s_state and int(s_state.split()[1], 16) & bit:
                v = "VOID"
                note = ("  (no IRQ12DET row and the as-found slave IRR had bit 4 set: the"
                        " latch can be that stale request, and the IRR was read before"
                        " the YM2608 drops IRQ)")
        print(f"  {v:12} {label:5} trig={trig:02X} latch_irr={latch_irr:02X} "
              f"postack_irr={post:02X} ({ctl} bit {bit:02X})" + note)

    if missing:
        print(f"  MISSING rows: {' '.join(missing)}")
        print("IRQWD DECODE: INCOMPLETE - a probe that hung leaves its section without a row")
        return 1
    if torn:
        print("IRQWD DECODE: INCOMPLETE - no END:IRQWD (torn capture); the verdicts above are not a run")
        return 1
    print("IRQWD DECODE: OK - one verdict per line")
    return 0


def selftest():
    """Plants: the committed shape decodes OK; a torn copy (END:IRQWD cut) and a copy without
    the PITOUT row are refused, the latter's IRQ0 verdict UNKNOWN (not NO-PIT)."""
    import contextlib
    import io
    good = "\n".join([
        "IRQWD - PC-9821 masked-IRQ withdraw probe", "BEGIN:IRQWD",
        "  PITOUT ch0_status lo hi falls rises = 36 10 262130 3 3",
        "  IRQ0 masked poll ch0_status lo hi falls rises = 36 0 2097120 0 0",
        "  PITCH0 IRR before ch0-write after = 01 00",
        "  IRQ1  keyboard 0x41 ack trig=01 latch_irr=02 postack_irr=02 delivered=0",
        "  IRQ9  IDE 0x64E ack trig=01 latch_irr=02 postack_irr=00 delivered=0",
        "  IRQ12 OPNA reg 0x27 ack trig=01 latch_irr=10 postack_irr=10 delivered=0",
        "  IRQ15 calendar 0x128 ack trig=01 latch_irr=80 postack_irr=80 delivered=0",
        "END:IRQWD", ""])

    def run(t):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            rc = decode(t)
        return rc, out.getvalue()
    rc, o = run(good)
    assert rc == 0 and "OK - one verdict" in o and "HOLDS        IRQ0" in o, o
    rc, o = run(good.replace("END:IRQWD", ""))
    assert rc == 1 and "INCOMPLETE - no END:IRQWD" in o, o
    rc, o = run("\n".join(l for l in good.split("\n") if "PITOUT" not in l))
    assert rc == 1 and "UNKNOWN      IRQ0" in o and "NO-PIT" not in o, o
    # the in-loop control decides over PITOUT, and a stale IRQ12 request voids the row
    new = good.replace(
        "  PITCH0", "  IRQ0IN loop_status reprog out_falls out_rises = 36 01 0 0\n  PITCH0").replace(
        "  IRQ15", "  IRQ12DET prearm_irr at_reset_irr = 10 10\n  IRQ15")
    rc, o = run(new)
    assert rc == 0 and "NO-PIT       IRQ0" in o and "VOID         IRQ12" in o, o
    rc, o = run(good.replace("IRQ12DET", "x").replace(
        "BEGIN:IRQWD", "BEGIN:IRQWD\n  slave  IMR IRR ISR = 75 10 00"))
    assert "VOID         IRQ12" in o and "wrapped" not in o.split("IRQ0 ")[0], o
    rc, o = run(good.replace("36 0 2097120 0 0", "36 29031 36473 0 0"))
    assert "16-bit counters wrapped" in o, o
    print("irqwd_decode selftest: PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
