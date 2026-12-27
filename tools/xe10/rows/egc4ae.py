# tb_pc9821_egc_regs section I (commit b091a3333): ope 0CF0, 0x4AC 0000, 0x4AE 002F, 0x4AC 0030 (dstbit 3), then
# the length's high byte changed by one word OUT 0x4AE of 013F (row W), or by byte OUT 0x4AE 3F then byte OUT 0x4AF 01
# (row B), then eight word stores from 0x0F00. Destination 0x0F00-0x0F13 prefilled 5A A5 on every plane.
from egc_common import *

DATA = (0x3412, 0x7856, 0xBC9A, 0xF0DE, 0x2211, 0x4433, 0x6655, 0x8877)
STEPS = ["title word OUT 0x4AE 013F (W) and byte OUT 0x4AE, 0x4AF (B) after leng 002F, then eight CPU word stores"]
for name, arm in (("W", ["outw 0x4AE 0x013F"]), ("B", ["outb 0x4AE 0x3F", "outb 0x4AF 0x01"])):
    STEPS += [f"echo row {name}"] + plain()
    for p in range(4):
        STEPS += poke(0x0F00, [0x5A, 0xA5] * 10, p)
    STEPS += egc_on()
    STEPS += regs((0x4A0, 0xFFF0), (0x4A2, 0x00FF), (0x4A8, 0xFFFF), (0x4A4, 0x0CF0), (0x4AC, 0x0000), (0x4AE, 0x002F),
                  (0x4AC, 0x0030))
    STEPS += arm + ["pokew 0xA8F00 " + " ".join(f"0x{w:04X}" for w in DATA)]
    STEPS += egc_off() + dump(0x0F00, 20)
STEPS += clear(0x0F00, 20)
