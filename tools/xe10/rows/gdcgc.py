# todo/video/gdc-figd-gc-endless.md, kit 16's rows as Linux rows (all but ST and RN, which time the GDC, and A_DM0,
# whose K parameters the item does not give): GCHRD with P1 10 (GC, DIR 0), DC 3, D 7, D2 7 and the D1, DM of each
# row, from EAD 9000 (plane R word 1000, dAD 0) with TEXTW FF, in SET. A row that runs on is dumped after the idle
# poll gives up (2000 reads); its CSRR then times out and the recovery (RESET, SYNC, START, a clear) ends it, as
# kit 15's RESET ended the endless figures on the Xe10 (docs/dev/xe10-linux.md, Recovery). Each row dumps plane R
# words 0800-17FF (0xB1000, 8 KiB). P_38 sends RESET and SYNC with no PITCH, then a FIGD line of 8 dots along DIR 0
# (P1 08, DC 7, D -7, D2 -14, D1 0): its CSRR gives the pitch SYNC leaves (8 x 38 or 8 x 40 words on).
from gdcconf import (IDLE, SET, SYNC24, SYNC31, clock25, cmd, csrr, csrw, figs, gclear, gdc_reset, mode, recovery,
                     restore_state, save_state, textw)
from egc_common import plain

EAD = 0x9000
ROWS = (("C_FF", 0x68, 7, -1, -1), ("C_FD0", 0x68, 7, -1, 0), ("C_0F", 0x68, 7, 0, -1), ("C_FE", 0x68, 7, -2, -1),
        ("C_01", 0x68, 7, 1, -1), ("C_D0", 0x68, 0, -1, -1), ("F_FF", 0x6C, 7, -1, -1))

STEPS = ["title graphics GDC GC figures with raw D1 and DM (kit 16's GCHRD rows) and the pitch after a bare SYNC"]
STEPS += recovery() + save_state() + plain() + clock25()
STEPS += ["poll " + IDLE] + gdc_reset() + ["poll " + IDLE] + gclear("poll")


def tail():
    return ["poll " + IDLE, "inb 0xA0", "dump 0xB1000 8192", f"wait {IDLE}"] + csrr() + gclear("wait")


for name, c, d, d1, dm in ROWS:
    STEPS += [f"case {name}"] + mode(SET) + textw([0xFF] * 8) + csrw(EAD)
    STEPS += figs(0x10, 3, d, 7, d1, dm) + cmd(c) + tail()
STEPS += ["case P_38", "outb 0xA2 0x00"]
for a, b in zip(SYNC24, SYNC31):
    STEPS += [f"ifbit 0x9A8 0x01 0x00 outb 0xA0 0x{a:02X}", f"ifbit 0x9A8 0x01 0x01 outb 0xA0 0x{b:02X}"]
STEPS += cmd(0x0D) + ["poll " + IDLE] + mode(SET) + textw([0xFF] * 8) + csrw(EAD)
STEPS += figs(0x08, 7, -7, -14, 0, 0) + cmd(0x6C) + tail() + cmd(0x47, 0x28)
STEPS += ["endcase"] + gdc_reset() + restore_state()
