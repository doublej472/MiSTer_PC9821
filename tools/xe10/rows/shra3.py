# The VRAM-to-VRAM copy of
# Brah - Choushinden's draw-back: five packed 6-byte source rows at 0x0E00 (row r byte k on plane p = p*0x40 + r*8
# + k), three destination rows of 12 bytes at 0x1000 + 0x50*r and 0x1100-0x1107 prefilled A5 5A; ope 29F0; the
# row's shift writes; SI 0x0E00, DI 0x1002, three rows of four MOVSW then DI += 0x48, SI -= 2. E8 then stores
# AAAA at 0x1100, 0x1102, 0x1104 under 4A2 40FF, 4A4 2CAC, 4A6 000F after 4AC 0000 with no 4AE.
from egc_common import *

ROWS = (("C8", ((0x4AC, 0x0080), (0x4AE, 0x002F))),
        ("A8", ((0x4AC, 0x0000), (0x4AE, 0x002F), (0x4AC, 0x0080))),
        ("A5", ((0x4AC, 0x0000), (0x4AE, 0x002F), (0x4AC, 0x0050))),
        ("AS8", ((0x4AC, 0x0000), (0x4AE, 0x002F), (0x4AC, 0x0008))),
        ("E8", ((0x4AC, 0x0080), (0x4AE, 0x002F))))
STEPS = ["title kit 16 /SHRA3 rows C8 A8 A5 AS8 E8: ope 29F0 MOVSW copy with the shift written before or after 0x4AE"]
for name, sft in ROWS:
    STEPS += [f"echo row {name}"] + plain()
    for p in range(4):
        STEPS += poke(0x0E00, [p * 0x40 + (i // 6) * 8 + i % 6 for i in range(30)], p)
        for r in range(3):
            STEPS += poke(0x1000 + 0x50 * r, [0xA5, 0x5A] * 6, p)
        STEPS += poke(0x1100, [0xA5, 0x5A] * 4, p)
    STEPS += egc_on()
    STEPS += regs((0x4A0, 0xFFF0), (0x4A2, 0x00FF), (0x4A8, 0xFFFF), (0x4A4, 0x29F0), *sft)
    si, di = 0xA8E00, 0xA9002
    for r in range(3):
        for k in range(4):
            STEPS.append(f"movsw 0x{si:X} 0x{di:X}")
            si += 2
            di += 2
        di += 0x48
        si -= 2
    if name == "E8":
        STEPS += regs((0x4A2, 0x40FF), (0x4A4, 0x2CAC), (0x4A6, 0x000F), (0x4AC, 0x0000))
        STEPS += ["pokew 0xA9100 0xAAAA 0xAAAA 0xAAAA"]
    STEPS += egc_off()
    for r in range(3):
        STEPS += dump(0x1000 + 0x50 * r, 12)
    if name == "E8":
        STEPS += dump(0x1100, 8)
STEPS += clear(0x0E00, 0x30)
for r in range(3):
    STEPS += clear(0x1000 + 0x50 * r, 12)
STEPS += clear(0x1100, 8)
