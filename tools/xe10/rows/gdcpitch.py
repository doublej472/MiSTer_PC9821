# The graphics GDC's draw pitch at 2.5 and 5 MHz, with DGD (.build review b13; the core: 40 words at 5 MHz whatever
# PITCH says, PITCH (halved by DGD) at 2.5 MHz, NP2kai io/gdc.c). PITCH 0x50; a 2-dot DIR 0 line from word 0x4020
# dAD 0; CSRR; plane B bytes 0x40-0x13F dumped. Clock: 0x6A 82/84 (2.5 MHz) or 83/85 (5 MHz), read back at 0x9A0
# index 9; put back to 2.5 MHz and PITCH 0x28 at the end.
from gdc_common import *

STEPS = ["title graphics GDC draw pitch: PITCH 0x50, a 2-dot vertical line, at 2.5 and 5 MHz with DGD 0 and 1"]
STEPS += plain() + idle() + textw() + cmd(0x46, 0x00) + cmd(0x28)
for name, clk, dgd in (("C25_D0", (0x82, 0x84), 0), ("C25_D1", (0x82, 0x84), 1), ("C5_D0", (0x83, 0x85), 0),
                       ("C5_D1", (0x83, 0x85), 1)):
    STEPS += [f"echo row {name}"] + [f"fill 0x{PLANES[0] + 0x40:X} 256 0x00"]
    STEPS += ["outb 0x6A 0x07"] + [f"outb 0x6A 0x{c:02X}" for c in clk] + ["outb 0x6A 0x06",
                                                                         "outb 0x9A0 0x09", "inb 0x9A0"]
    STEPS += idle() + cmd(0x47, 0x50) + csrw(PLANE_B + 0x20) + figs(0x08, 1, -1, -2, 0, 0, dgd) + cmd(0x6C)
    STEPS += idle() + csrr() + [f"dump 0x{PLANES[0] + 0x40:X} 256"]
STEPS += ["outb 0x6A 0x07", "outb 0x6A 0x82", "outb 0x6A 0x84", "outb 0x6A 0x06", "outb 0x9A0 0x09", "inb 0x9A0"]
STEPS += cmd(0x47, 0x28) + clear(0x40, 256)
