#!/usr/bin/env python3
"""ide640_decode.py - decode an IDE640 capture (tools/hwprobe/ide640/ide640.s): 0x0640/0x0641 per
bank and device, beside the core's answer and the earlier machine captures.

    ide640_decode.py CAPTURE [MACHINE]   one capture, or two: the core first, then the machine,
                                         whose r640/r641 per (bank, dh) row print beside the core's
    ide640_decode.py --selftest

IDE6402 (--defsym V2=1) adds the IDE2 rows (0x0640 after S1 0x0646 <- 5A, S2 0x0644 <- 3C,
S3 0x064C <- A0 and `out 0x5F`, S4 a 0x064E read, S5 a 0x0642 read) and the IDETF rows (the task file
with each device selected); the class per bank is WRITE-LATCH (0x0640 shows the last byte written),
READ-LATCH (the last byte read), LAST-REGISTER (what the last task-file register accessed, read or
written, reads now, from the bank's dh=A0 IDETF row), FIXED (one value whatever the step) or OTHER
(todo/probe-corrections/xauto-split-steps.md (c)).

THE PREDICTIONS for 0x0641 (the data port's odd byte):
  core-old     00 on every row
  core-fix     FF with BSY and DRQ clear, both banks, and with device 1 (absent) selected; 00 elsewhere
  the machine  FF FF on every row, both banks and both devices
               (docs/probes/XAUTO2-XE10-IDE640.TXT:2-7)
"""
from __future__ import annotations

import re
import sys

ROW = re.compile(r"^IDE bank=(\w\w) dh=(\S+) r640=(\w\w) r641=(\w\w) (\w\w) r64E=(\w\w) r64C=(\w\w)")


def parse(text):
    rows, rest, done = [], None, False
    for raw in text.splitlines():
        line = raw.strip()
        m = ROW.match(line)
        if m:
            rows.append(m.groups())
        elif line.startswith("RESTORE"):
            rest = line
        elif line == "IDE640 DONE":
            done = True
    return rows, rest, done


ROW2 = re.compile(r"^IDE2 bank=(\w\w) step=S(\w\w) st=(\w\w) r640=(\w\w) r641=(\w\w)")
ROWTF = re.compile(r"^IDETF bank=(\w\w) dh=(\w\w) tf=((?:\w\w ?){7}) a74C=(\w\w) a74E=(\w\w)")


def parse_v2(text):
    """-> {bank: {step: (st, r640, r641)}}, [(bank, dh, [642..64E], 74C, 74E)]"""
    steps, tf = {}, []
    for raw in text.splitlines():
        line = raw.strip()
        m = ROW2.match(line)
        if m:
            steps.setdefault(m.group(1), {})[int(m.group(2), 16)] = m.group(3, 4, 5)
            continue
        m = ROWTF.match(line)
        if m:
            tf.append((m.group(1), m.group(2), m.group(3).split(), m.group(4), m.group(5)))
    return steps, tf


def v2_class(st, regs=None):
    """st: {step: (status, r640, r641)}, regs: the bank's dh=A0 IDETF 642..64E -> the 0x0640 rule"""
    if sorted(st) != [1, 2, 3, 4, 5]:
        return "INCOMPLETE"
    r = {k: v[1] for k, v in st.items()}
    if len(set(r.values())) == 1:
        return "FIXED"
    if regs and [r[1], r[2], r[3], r[5]] == [regs[2], regs[1], regs[5], regs[0]] and r[4] in (st[4][0], st[5][0]):
        return "LAST-REGISTER"
    if r[1] == "5A" and r[2] == "3C" and r[3] == "A0":
        return "WRITE-LATCH"
    if r[4] == st[5][0] or (r[4] == st[4][0]):
        return "READ-LATCH"
    return "OTHER"


def report_v2(v2):
    steps, tf = v2
    out = []
    a0 = {bank: regs for bank, dh, regs, _, _ in tf if dh == "A0"}
    for bank in sorted(steps):
        st = steps[bank]
        out.append("bank %s: 0x0640 after S1..S5 %s (0x0641 %s): %s" % (
            bank, " ".join(st[k][1] for k in sorted(st)), " ".join(st[k][2] for k in sorted(st)),
            v2_class(st, a0.get(bank))))
    for bank, dh, regs, a, b in tf:
        out.append("bank %s dh=%s task file 642..64E %s, 74C %s, 74E %s" % (bank, dh, " ".join(regs), a, b))
    return out


def core_641(bank, dh, st, fix):
    if not fix:
        return "00"
    dev1 = dh != "--" and bool(int(dh, 16) & 0x10)
    return "FF" if dev1 or not (int(st, 16) & 0x88) else "00"


def report(cap, machine=None):
    rows, rest, done = cap
    mach = {(m[0], m[1]): "%s/%s" % (m[2], m[3]) for m in machine[0]} if machine else {}
    out = ["bank dh  r640 (machine 640/641) r641 x2 r64E r64C | core-old core-fix -> agrees with"]
    for bank, dh, r640, a, b, st, dhr in rows:
        o, f = core_641(bank, dh, st, False), core_641(bank, dh, st, True)
        agree = [n for n, p in (("core-old", o), ("core-fix", f)) if a == b == p]
        if bank in ("00", "01") and dh in ("--", "A0") and a == "FF":
            agree.append("machine-asf")
        v = ", ".join(agree) if agree else ("UNSTABLE" if a != b else "NEITHER")
        out.append("%-4s %-3s %-4s (%-5s)           %s %s   %s   %s  | %-8s %-8s -> %s" % (
            bank, dh, r640, mach.get((bank, dh), "-"), a, b, st, dhr, o, f, v))
    out.append(rest or "RESTORE missing")
    if not done:
        out.append("NOT DONE")
    return out


def selftest():
    def cap(fix):
        return "\r\n".join(["IDE640 v1"] + ["IDE bank=%s dh=%s r640=00 r641=%s %s r64E=%s r64C=A0" % (
            b, d, core_641(b, d, st, fix), core_641(b, d, st, fix), st)
            for b in ("00", "01") for d, st in (("--", "50"), ("A0", "50"), ("B0", "00"))] +
            ["RESTORE 0432 was=00 now=00", "IDE640 DONE"])
    a = report(parse(cap(False)))
    b = report(parse(cap(True)))
    ok = (sum("core-old" in x.split(" -> ")[-1] for x in a[1:7]) == 6 and
          sum("core-fix" in x.split(" -> ")[-1] for x in b[1:7]) == 6 and
          sum("core-old" in x.split(" -> ")[-1] for x in b[1:7]) == 0)
    m = report(parse(cap(False)), parse("IDE bank=01 dh=A0 r640=A0 r641=FF FF r64E=50 r64C=A0\r\n"))
    ok = ok and "(A0/FF)" in m[5] and "(-    )" in m[1]
    v2 = ("IDE2 bank=01 step=S01 st=50 r640=5A r641=FF\r\nIDE2 bank=01 step=S02 st=50 r640=3C r641=FF\r\n"
          "IDE2 bank=01 step=S03 st=50 r640=A0 r641=FF\r\nIDE2 bank=01 step=S04 st=50 r640=A0 r641=FF\r\n"
          "IDE2 bank=01 step=S05 st=50 r640=A0 r641=FF\r\n"
          "IDE2 bank=00 step=S01 st=00 r640=06 r641=FF\r\nIDE2 bank=00 step=S02 st=00 r640=06 r641=FF\r\n"
          "IDE2 bank=00 step=S03 st=00 r640=06 r641=FF\r\nIDE2 bank=00 step=S04 st=00 r640=06 r641=FF\r\n"
          "IDE2 bank=00 step=S05 st=00 r640=06 r641=FF\r\n"
          "IDETF bank=01 dh=B0 tf=0E 0E 0E 0E 0E B0 00 a74C=0E a74E=0E\r\n")
    r2 = report_v2(parse_v2(v2))
    ok = ok and "WRITE-LATCH" in r2[1] and "FIXED" in r2[0] and "dh=B0 task file 642..64E 0E" in r2[2]
    v3 = "".join("IDE2 bank=01 step=S0%d st=50 r640=%s r641=FF\r\n" % (i + 1, v)
                 for i, v in enumerate(("5A", "03", "A0", "50", "00")))
    r3 = report_v2(parse_v2(v3 + "IDETF bank=01 dh=A0 tf=00 03 5A 02 00 A0 50 a74C=50 a74E=02\r\n"))
    ok = ok and "LAST-REGISTER" in r3[0]
    print("selftest: %s" % ("PASS" if ok else "FAIL"))
    return 0 if ok else 1


def main(argv):
    if len(argv) == 2 and argv[1] == "--selftest":
        return selftest()
    if len(argv) not in (2, 3):
        print(__doc__)
        return 2
    caps = [parse(open(p, "rb").read().decode("ascii", "replace")) for p in argv[1:]]
    print("==== " + argv[1] + ("" if len(caps) == 1 else "   (beside " + argv[2] + ")"))
    print("\n".join(report(caps[0], caps[1] if len(caps) == 2 else None)))
    v2 = parse_v2(open(argv[1], "rb").read().decode("ascii", "replace"))
    if v2[0] or v2[1]:
        print("\n".join(report_v2(v2)))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
