# todo/probe-corrections/xauto-split-steps.md (b) "Kit 16": which 0x4AA writes land in the pattern register. Kit 14's
# row engine (tools/hwprobe/xe10t/sec_k14d.inc): planes p bytes 0x0F00-0x0F0F = p*0x40 + i, FG 9 and BG 6 (KFB), the
# pattern loaded from 0x0F08 (ope 1200 word store), then the row's writes; after each write the pattern is stored
# (ope 1000, fgbg 00FF) at its own word from 0x1000, and the planes are dumped with the EGC off at the end.
# Rows: AF (the pattern as found), CNT (twenty counted writes 1111-FFFF then 0001-0005, each 4A4 <- 1200 and
# 4AA <- v under 4A2 = 00FF), OPE0 (CNT with the fifth write under ope 0000), BYTEL (the writes as byte OUT 0x4AA),
# BYTEH (a byte OUT 0x4AB of 00 before each), W4A4 (an extra 4A4 <- 1000 before each), and CNT again after the
# reset-value write (CNT2).
from egc_common import *

KFB = ((0x4A2, 0x40FF), (0x4A6, 0x0009), (0x4A2, 0x20FF), (0x4AA, 0x0006), (0x4A2, 0x00FF))
PD = ((0x4A0, 0xFFF0), (0x4A2, 0x00FF), (0x4A8, 0xFFFF), (0x4A4, 0x1000), (0x4AC, 0x0000), (0x4AE, 0x000F))
PLW = ((0x4A0, 0xFFF0), (0x4A2, 0x00FF), (0x4A8, 0xFFFF), (0x4A4, 0x1200), (0x4AC, 0x0000), (0x4AE, 0x000F))
VALS = [k * 0x1111 for k in range(1, 16)] + [1, 2, 3, 4, 5]


def fill():
    out = plain()
    for p in range(4):
        out += poke(0x0F00, [p * 0x40 + i for i in range(16)], p)
        out += [f"fill 0x{PLANES[p] + 0x1000:X} 48 0x00"]
    return out


def gdump(k):
    return regs(*PD) + [f"pokew 0x{0xA9000 + 2 * k:X} 0x0FF0"]


def row(name, kind):
    out = [f"echo row {name}"] + fill() + egc_on() + gdump(0)
    if kind == "AF":
        return out + egc_off() + dump(0x0F00, 16) + dump(0x1000, 2)
    out += regs(*KFB) + regs(*PLW) + ["pokew 0xA8F08 0x0FF0"] + gdump(1)
    for k, v in enumerate(VALS, 2):
        if kind == "BYTEH":
            out.append("outb 0x4AB 0x00")
        if kind == "W4A4":
            out += regs((0x4A4, 0x1000))
        ope = 0x0000 if (kind == "OPE0" and k == 6) else 0x1200
        out += regs((0x4A4, ope))
        if kind == "BYTEL":
            out.append(f"outb 0x4AA 0x{v & 0xFF:02X}")
        else:
            out += regs((0x4AA, v))
        out += gdump(k)
    return out + egc_off() + dump(0x0F00, 16) + dump(0x1000, 44)


STEPS = ["title EGC pattern register against twenty 0x4AA writes under selector 00, with ope 0000, byte and 4A4 variants"]
for name, kind in (("AF", "AF"), ("CNT", "CNT"), ("OPE0", "OPE0"), ("BYTEL", "BYTEL"), ("BYTEH", "BYTEH"),
                   ("W4A4", "W4A4"), ("CNT2", "CNT")):
    STEPS += row(name, kind)
for p in range(4):
    STEPS += [f"fill 0x{PLANES[p] + 0x0F00:X} 16 0x00", f"fill 0x{PLANES[p] + 0x1000:X} 48 0x00"]
