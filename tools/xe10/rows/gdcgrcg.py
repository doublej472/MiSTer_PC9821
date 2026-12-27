# GRCG modes on a graphics-GDC draw, and plane enables (.build review b11). Every plane's bytes 0x40-0x43 prefilled
# 5A A5 5A A5; 0x7C set, tiles 0x7E FF 00 AA 55 (B, R, G, I); then a 4-dot DIR 2 line at word 0x4020 dAD 4 in the
# row's GDC mode (WDAT width 08: 28 REPLACE, 29 COMPLEMENT, 2A CLEAR, 2B SET) with pattern FFFF; the GRCG off; dump.
# The CPU rows store bytes 00, 5A, FF at 0x40-0x42 through the A8000 window under 7C C5 and 85 instead.
from gdc_common import *

GDC_ROWS = (("N28", 0x00, 0x28), ("T28", 0x80, 0x28), ("M28", 0xC0, 0x28), ("T5_28", 0x85, 0x28),
            ("M5_28", 0xC5, 0x28), ("M29", 0xC0, 0x29), ("M2A", 0xC0, 0x2A), ("M2B", 0xC0, 0x2B),
            ("T2A", 0x80, 0x2A))
STEPS = ["title GRCG TDW and RMW, with plane enables, on a 4-dot GDC line and on CPU byte stores"]
STEPS += plain() + idle() + cmd(0x47, 0x28) + textw() + cmd(0x46, 0x00)


def grcg(mode):
    return [f"outb 0x7C 0x{mode:02X}"] + ([f"outb 0x7E 0x{t:02X}" for t in (0xFF, 0x00, 0xAA, 0x55)]
                                          if mode & 0x80 else [])


for name, mode, rop in GDC_ROWS:
    STEPS += [f"echo row {name}"] + ["outb 0x7C 0x00"]
    STEPS += [f"fill 0x{p + 0x40:X} 4 0x5A 0xA5" for p in PLANES]
    STEPS += cmd(rop) + idle() + grcg(mode)
    STEPS += csrw(PLANE_B + 0x20, 4) + line(2, 4) + cmd(0x6C) + idle() + ["outb 0x7C 0x00"] + csrr() + dump(0x40, 4)
for name, mode in (("CPU_M5", 0xC5), ("CPU_T5", 0x85)):
    STEPS += [f"echo row {name}"] + ["outb 0x7C 0x00"]
    STEPS += [f"fill 0x{p + 0x40:X} 4 0x5A 0xA5" for p in PLANES]
    STEPS += grcg(mode) + [f"poke 0x{PLANES[0] + 0x40:X} 0x00", f"poke 0x{PLANES[0] + 0x41:X} 0x5A",
                           f"poke 0x{PLANES[0] + 0x42:X} 0xFF", "outb 0x7C 0x00"] + dump(0x40, 4)
STEPS += cmd(0x28) + clear(0x40, 4)
