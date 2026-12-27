# tb_pc9821_egc_regs section G, the CPU-fed form of todo/video/egc-shifter-np2kai.md: ope 0CF0,
# 0x4AC 0000, 0x4AE 002F twice, then 0x4AC 0030 (dstbit 3) with no store between; two rows of four word stores at
# 0x0F00 and 0x0F10; then 0x4AC 0000 alone and one word C3E1 at 0x0F1A. Destination prefilled 5A A5.
from egc_common import *

STEPS = ["title 0x4AC 0030 written after 0x4AE and before the first CPU word store; then 0x4AC 0000 alone after a run"]
STEPS += plain()
for p in range(4):
    STEPS += poke(0x0F00, [0x5A, 0xA5] * 16, p)
STEPS += egc_on()
STEPS += regs((0x4A0, 0xFFF0), (0x4A2, 0x00FF), (0x4A8, 0xFFFF), (0x4A4, 0x0CF0), (0x4AC, 0x0000), (0x4AE, 0x002F),
              (0x4AE, 0x002F), (0x4AC, 0x0030))
STEPS += ["pokew 0xA8F00 0x3412 0x7856 0xBC9A 0xF0DE", "pokew 0xA8F10 0x2211 0x4433 0x6655 0x8877"]
STEPS += regs((0x4AC, 0x0000)) + ["pokew 0xA8F1A 0xC3E1"]
STEPS += egc_off() + dump(0x0F00, 32) + clear(0x0F00, 32)
