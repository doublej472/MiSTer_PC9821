#!/usr/bin/env python3
"""opnax_decode.py - decode OPNAX captures (tools/hwprobe/opnax/opnax.s): /G (OPNAXG.TXT) the 0x29
gate of the ADPCM flags, /J (OPNAXJ.TXT) 0x0E against 0x0F.

    opnax_decode.py CAPTURE [CAPTURE...]   any mix of /G and /J captures
    opnax_decode.py --selftest

/G PREDICTIONS (see gate_pred and timer_base for the core's own columns, from the k0-run1 core run;
IRQ12 deliveries while 40 bytes are written in ADPCM-B memory-write mode, 0x110 =
00, the handler resetting the flags so each new flag is a new request; EOS sets after byte 32 on
the Xe10, docs/probes/XE10T-XE10-OPNA2.TXT ADB_W i=32 `st=0C`):
  GATE     the core, qemu fmopn.c YM2608IRQMaskWrite, ymfm set_irq_mask(m_irq_enable & ...):
           0x29 = 00: none; 04 (EOS): about 1; 08 (BRDY): at least one per byte; 10 (ZERO): none;
           1C/1F: BRDY's count plus EOS's. A BRDY that comes back as soon as the handler resets it
           (an idle memory port) storms to the handler's cap; the gate is judged on 00/04/10.
  NO-GATE  0x29 does not gate the ADPCM flags: every 0x29 value gives the 1C (else 1F) row's count
  NP2kai   never raises an ADPCM interrupt: no deliveries for any value
  1F also enables the timer IRQs, and the run leaves the FM timers as the boot left them (the Xe10
  boots with both flags set, STATE st188=03), so a 1F row whose handler or end status saw a timer
  flag (isr_st / st_end bits 1:0) is TIMER-MIXED, not an ADPCM count. The v2 binary adds 1C (the
  ADPCM enables alone) and per row s188= (0x188 at the row's start), pre_irr= (the slave IRR before
  IR12 is unmasked: bit 4 set is a request latched during the setup, delivered at the first sti and
  counted in irqs) and brdy_first0= (bytes whose first 0x18C read straight after the write had BRDY
  clear; brdy_to counts only polls that never saw BRDY, and in a row where nothing resets the flag
  a stale BRDY passes every poll).
/J PREDICTIONS (0x0E with a pad button held; FF with none):
  NP2kai fmboard_getjoy and the core: the pad while 0x0F bit 6 is clear (80 and 00), FF for C0, 40
  MAME's -86: the pad only while (0x0F & C0) == 80, so FF for 00 as well
"""
from __future__ import annotations

import re
import sys

GROW = re.compile(r"^GATE r29=(\w\w) irqs=(\w+) isr_st=(\w\w) st0=(\w\w) st_end=(\w\w) irr_end=(\w\w) irr_rst=(\w\w) brdy_to=(\w\w)"
                  r"(?: s188=(\w\w) pre_irr=(\w\w) brdy_first0=(\w\w))?")
ROWS_V1 = ("00", "04", "08", "10", "1F")
ROWS_V2 = ("00", "04", "08", "10", "1C", "1F")
JROW = re.compile(r"^JOY hold=(\w\w) r0f<-(\w\w) r0e=(\w\w) (\w\w)")


def parse(text):
    cap = {"gate": [], "joy": [], "lines": [ln.strip() for ln in text.splitlines()]}
    for line in cap["lines"]:
        m = GROW.match(line)
        if m:
            g = m.groups()
            cap["gate"].append({"v": g[0], "n": int(g[1], 16), "isr_st": g[2], "st_end": g[4],
                                "irr_end": g[5], "irr_rst": g[6], "bto": int(g[7], 16),
                                "s188": g[8], "pre_irr": g[9],
                                "bf0": int(g[10], 16) if g[10] else None})
        m = JROW.match(line)
        if m:
            cap["joy"].append(m.groups())
    cap["done"] = "OPNAX DONE" in cap["lines"]
    cap["v2"] = any(ln.startswith("OPNAX v2") for ln in cap["lines"])
    return cap


def timer_mixed(r) -> bool:
    """a row whose 0x29 enables a timer IRQ and whose handler or end status saw a timer flag"""
    return bool(int(r["v"], 16) & 0x03) and bool((int(r["isr_st"], 16) | int(r["st_end"], 16)) & 0x03)


def completeness(cap) -> list:
    """the GATE rows and RESTORE line the binary prints, when a /G run is in the capture"""
    if not cap["gate"]:
        return []
    want = ROWS_V2 if cap["v2"] else ROWS_V1
    got = [r["v"] for r in cap["gate"]]
    out = ["MISSING GATE row r29=%s" % v for v in want if v not in got]
    if not any(ln.startswith("RESTORE") for ln in cap["lines"]):
        out.append("MISSING RESTORE line")
    return out


CAP = 200


def timer_base(rows) -> int:
    """deliveries owed to the OPNA timer flags, not to ADPCM: the 00 row's count when its handler
    saw a timer flag (isr_st bit 0 or 1). The machine gates timer A by 0x29 bit 0
    (docs/probes/XAUTO2-XE10-OPNIRQ1.TXT, verdict tagate GATE), so its 00 row reads none. A build
    that does not gate it (the core's k0-run1) takes one delivery whatever 0x29 holds: the
    firmware leaves the timer flags set (k0-run1 STATE `st188=03`), so a request is already
    latched when a row unmasks IR12 (k0-run1: 00 and 10 read 1 with isr_st 09, timer A plus
    BRDY). The line is down again by the row's end (irr_end 00), so no second edge
    follows from it; ZERO (0x29 = 10) is never raised by a memory write."""
    for r in rows:
        if r["v"] == "00" and int(r["isr_st"], 16) & 0x03:
            return r["n"]
    return 0


def gate_model(rows):
    by = {r["v"]: r["n"] for r in rows}
    if not by:
        return None
    base = timer_base(rows)
    x = {v: max(0, n - base) for v, n in by.items()}
    if all(n == 0 for n in by.values()):
        return "NONE (NP2kai: no ADPCM interrupt at all; or IR12 not wired to the extension)"
    mixed = [r["v"] for r in rows if timer_mixed(r)]
    note = "; 1F TIMER-MIXED (its count holds timer entries)" if "1F" in mixed else ""
    storm = [v for v, n in by.items() if n >= CAP]
    if storm:
        note += "; BRDY-STORM at the %d cap for 0x29 = %s (BRDY back after every handler reset)" % (
            CAP, "/".join(sorted(storm)))
    if x.get("00", 0) == 0 and x.get("10", 0) == 0 and x.get("04", 0) <= 2 and x.get("08", 0) >= 8:
        return "GATE (00/10 none, 04 %d, 08 %d; timer baseline %d subtracted)%s" % (
            x.get("04", 0), x.get("08", 0), base, note)
    full = by.get("1C", by.get("1F", 0))
    if full and all(abs(n - full) <= max(3, full // 5) for v, n in by.items() if v not in mixed):
        return "NO-GATE (0x29 does not gate the ADPCM flags)" + note
    return "OTHER" + note


def gate_pred(v, base):
    """(core-old, core-fix) deliveries for one 0x29 value, the timer baseline included.
    core-old (the core before the ADPCM-B memory-write fix): EOS never sets in the 40-byte write
    (status read 08 for all 40 bytes), BRDY re-sets whenever idle -> the cap.
    core-fix (the core with the ADPCM-B memory-write and BRDY fixes): EOS after the 32nd byte,
    BRDY once per byte (about 40)."""
    old = {"00": str(base), "04": "%d-%d" % (base, base + 1), "08": "%d(cap)" % CAP,
           "10": str(base), "1C": "%d(cap)" % CAP, "1F": "%d(cap)" % CAP}.get(v, "?")
    fix = {"00": str(base), "04": "%d" % (base + 1), "08": "~%d" % (base + 40),
           "10": str(base), "1C": "~%d" % (base + 41), "1F": "~%d" % (base + 41)}.get(v, "?")
    return old, fix


def joy_pred(sel, held):
    pad = "pad" if held else "FF"
    return ("FF" if sel & 0x40 else pad), (pad if sel == 0x80 else "FF")


def report(cap):
    out = []
    if cap["gate"]:
        base = timer_base(cap["gate"])
        out.append("GATE r29 irqs | core-old core-fix | isr_st st_end irr_end irr_rst brdy_to"
                   " | s188 pre_irr brdy_first0")
        for r in cap["gate"]:
            po, pf = gate_pred(r["v"], base)
            v2 = ("%s   %s      %d%s" % (r["s188"], r["pre_irr"], r["bf0"],
                                       "  (+1 latched before sti)" if int(r["pre_irr"], 16) & 0x10 else "")
                  if r["bf0"] is not None else "-")
            out.append("  %s   %4d%s | %-8s %-8s | %s     %s     %s      %s      %d | %s%s" % (
                r["v"], r["n"], " STORM" if r["n"] >= CAP else "      ", po, pf, r["isr_st"], r["st_end"],
                r["irr_end"], r["irr_rst"], r["bto"], v2, "  TIMER-MIXED" if timer_mixed(r) else ""))
        out.append("  timer baseline %d (the 00 row's delivery with a timer flag in isr_st: a timer request "
                   "already latched, ungated by 0x29 in this core)" % base)
        out.append("  verdict: %s" % gate_model(cap["gate"]))
        out += ["  " + x for x in completeness(cap)]
    if cap["joy"]:
        out.append("JOY hold r0f r0e x2 | NP2kai/core  MAME -> agrees with")
        for hold, sel, a, b in cap["joy"]:
            held = hold != "00"
            np2, mame = joy_pred(int(sel, 16), held)
            got = "FF" if a == "FF" else "pad"
            agree = [n for n, p in (("NP2kai/core", np2), ("MAME", mame)) if p == got]
            out.append("  %s   %s  %s %s | %-11s  %-4s -> %s%s" % (
                hold, sel, a, b, np2, mame, ", ".join(agree) or "NONE", "" if a == b else " (UNSTABLE)"))
        if all(r[2] == "FF" for r in cap["joy"] if r[0] != "00"):
            out.append("  note: every held row reads FF: no pad answered (or the button was not held)")
    if any(ln.startswith("JOY SKIP") for ln in cap["lines"]):
        out.append("JOY skipped at a prompt")
    out += [ln for ln in cap["lines"] if ln.startswith("RESTORE")]
    if not cap["done"]:
        out.append("NOT DONE")
    return out


def selftest():
    def gate(counts):
        return "\r\n".join(["GATE r29=%s irqs=%04X isr_st=0C st0=00 st_end=08 irr_end=00 irr_rst=00 brdy_to=00" % (v, n)
                            for v, n in counts] + ["OPNAX DONE"])
    bad = 0
    if not gate_model(parse(gate([("00", 0), ("04", 1), ("08", 40), ("10", 0), ("1F", 41)]))["gate"]).startswith("GATE"):
        bad += 1
    if not gate_model(parse(gate([("00", 41), ("04", 41), ("08", 41), ("10", 41), ("1F", 41)]))["gate"]).startswith("NO-GATE"):
        bad += 1
    if not gate_model(parse(gate([(v, 0) for v in ("00", "04", "08", "10", "1F")]))["gate"]).startswith("NONE"):
        bad += 1
    storm = gate([("00", 1), ("04", 2), ("08", 200), ("10", 1), ("1F", 200)]).replace("isr_st=0C", "isr_st=09")
    if not gate_model(parse(storm)["gate"]).startswith("GATE") or "BRDY-STORM" not in gate_model(parse(storm)["gate"]):
        print("selftest: storm", gate_model(parse(storm)["gate"]))
        bad += 1
    # the Xe10's own rows (docs/probes/XAUTO2-XE10-OPNAXG.TXT): 08 at the cap, 1F short of it with
    # timer A seen, 00/10 none: GATE, 1F timer-mixed, and nothing blamed on a core build
    xe10 = "\r\n".join([
        "GATE r29=00 irqs=0000 isr_st=00 st0=08 st_end=0D irr_end=00 irr_rst=00 brdy_to=00",
        "GATE r29=04 irqs=0001 isr_st=8C st0=08 st_end=09 irr_end=00 irr_rst=00 brdy_to=00",
        "GATE r29=08 irqs=00C8 isr_st=89 st0=08 st_end=0F irr_end=10 irr_rst=10 brdy_to=00",
        "GATE r29=10 irqs=0000 isr_st=00 st0=08 st_end=0D irr_end=00 irr_rst=00 brdy_to=00",
        "GATE r29=1F irqs=0099 isr_st=09 st0=08 st_end=0D irr_end=00 irr_rst=10 brdy_to=00",
        "RESTORE r29=29 a460=40 imrs=75 imrm=7D", "OPNAX DONE"])
    vx = gate_model(parse(xe10)["gate"])
    if not vx.startswith("GATE") or "TIMER-MIXED" not in vx or "core-old" in vx:
        print("selftest: xe10", vx)
        bad += 1
    if completeness(parse(xe10)):
        print("selftest: a complete v1 capture flagged", completeness(parse(xe10)))
        bad += 1
    short = "OPNAX v2\r\n" + xe10.replace("RESTORE r29=29 a460=40 imrs=75 imrm=7D\r\n", "")
    if completeness(parse(short)) != ["MISSING GATE row r29=1C", "MISSING RESTORE line"]:
        print("selftest: completeness", completeness(parse(short)))
        bad += 1
    v2row = parse("GATE r29=1C irqs=0029 isr_st=0C st0=08 st_end=08 irr_end=00 irr_rst=00 brdy_to=00"
                  " s188=03 pre_irr=10 brdy_first0=05")["gate"]
    if not v2row or v2row[0]["bf0"] != 5 or v2row[0]["pre_irr"] != "10" or timer_mixed(v2row[0]):
        print("selftest: v2 row", v2row)
        bad += 1
    j = "\r\n".join("JOY hold=%02X r0f<-%s r0e=%s %s" % (h, s, v, v) for h in (0, 1)
                    for s, v in (("80", "EF" if h else "FF"), ("C0", "FF"), ("00", "EF" if h else "FF"), ("40", "FF")))
    rep = report(parse(j + "\r\nOPNAX DONE"))
    rows = [ln for ln in rep if " -> " in ln and not ln.startswith("JOY")]
    if not all("NP2kai/core" in ln for ln in rows):
        bad += 1
    print("selftest: %s" % ("PASS" if not bad else "FAIL"))
    return 1 if bad else 0


def main(argv):
    if len(argv) == 2 and argv[1] == "--selftest":
        return selftest()
    if len(argv) < 2:
        print(__doc__)
        return 2
    for p in argv[1:]:
        print("==== " + p)
        print("\n".join(report(parse(open(p, "rb").read().decode("ascii", "replace")))))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
