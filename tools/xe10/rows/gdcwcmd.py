# Does RDAT change the drawing mode a later FIGD uses (.build review c3; todo/video/upd7220-dropped-commands.md)?
# The core takes the mode from any command 0x20-0x3F or 0xA0-0xBF; MAME sets it on WDAT only (upd7220.cpp:1427-1428).
# Plane B bytes 0x40-0x4F and 0x60-0x6F prefilled 5A A5. The mode is selected with a WDAT of width 08, which takes no
# data. Each row then draws a 16-dot DIR 2 line over word 0x4020 (bytes 0x40-0x41) with pattern FFFF.
#   SET, CLR: the mode alone (0x2B SET, 0x2A CLEAR).
#   R0C: 0x2B, CSRW word 0x4030, FIGS DIR 2 DC 0, RDAT 0xA2 (word, CLEAR bits), then the line.
#   R1C: as R0C with FIGS DC 1 (one word read), the data drained from 0xA2.
#   R1S: 0x2A, then RDAT 0xA3 (SET bits) with DC 1, then the line.
from gdc_common import *

STEPS = ["title RDAT between a WDAT mode select and FIGD: which mode the line draws in (plane B, 16 dots)"]
STEPS += plain() + idle() + cmd(0x47, 0x28) + textw() + cmd(0x46, 0x00)
for name, mode, rdat, dc in (("SET", 0x2B, None, 0), ("CLR", 0x2A, None, 0), ("R0C", 0x2B, 0xA2, 0),
                             ("R1C", 0x2B, 0xA2, 1), ("R1S", 0x2A, 0xA3, 1)):
    STEPS += [f"echo row {name}"]
    STEPS += [f"fill 0x{PLANES[0] + 0x40:X} 16 0x5A 0xA5", f"fill 0x{PLANES[0] + 0x60:X} 16 0x5A 0xA5"]
    STEPS += cmd(mode) + idle()
    if rdat is not None:
        STEPS += csrw(PLANE_B + 0x30) + figs(0x02, dc) + cmd(rdat) + idle()
        STEPS += ["inb 0xA0"]
        for _ in range(2 * dc + 1):
            STEPS += ["poll 0xA0 0x01 0x01 50", "inb 0xA2"]
        STEPS += ["inb 0xA0"]
    STEPS += csrw(PLANE_B + 0x20) + line(2, 16) + cmd(0x6C) + idle() + csrr()
    STEPS += [f"dump 0x{PLANES[0] + 0x40:X} 16", f"dump 0x{PLANES[0] + 0x60:X} 16"]
STEPS += cmd(0x28) + clear(0x40, 0x30)
