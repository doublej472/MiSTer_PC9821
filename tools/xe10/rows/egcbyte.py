# todo/video/egc-shifter-np2kai.md "Kit 16": where a byte run starts and ends. ope 0CF0 (CPU source, ROP F0), 4AC =
# 0070 (dstbit 7, srcbit 0), destination 0x0E80-0x0E97 prefilled A5 5A on every plane; sixteen byte stores from
# 0x0E80 (E) or 0x0E81 (O) with 4AE = 0007, 000F, 0017 and 001F; the W rows store the word C396 at 0x0E80 first and
# the bytes from 0x0E82 (E) or 0x0E83 (O). Kit 15's ten bytes (docs/probes/KIT15-XE10-EBYTE.TXT) then six more.
from egc_common import *

DATA = (0x96, 0xC3, 0x5A, 0x3C, 0xE1, 0x87, 0x1E, 0x78, 0x69, 0xA5, 0x0F, 0xF0, 0x33, 0xCC, 0x55, 0xAA)
STEPS = ["title EGC byte runs at sft 0070, 4AE 0007/000F/0017/001F, 16 byte stores from even/odd, with and without a word first"]
for word in (False, True):
    for odd in (0, 1):
        for leng in (0x0007, 0x000F, 0x0017, 0x001F):
            name = f"{'W' if word else 'B'}{'O' if odd else 'E'}_L{leng:02X}"
            STEPS += [f"echo row {name}"] + plain()
            for p in range(4):
                STEPS += poke(0x0E80, [0xA5, 0x5A] * 12, p)
            STEPS += egc_on()
            STEPS += regs((0x4A0, 0xFFF0), (0x4A2, 0x00FF), (0x4A8, 0xFFFF), (0x4A4, 0x0CF0), (0x4AC, 0x0070),
                          (0x4AE, leng))
            a = 0xA8E80 + odd
            if word:
                STEPS.append("pokew 0xA8E80 0xC396")
                a += 2
            STEPS += [f"poke 0x{a + k:X} 0x{b:02X}" for k, b in enumerate(DATA)]
            STEPS += egc_off() + dump(0x0E80, 24)
STEPS += clear(0x0E80, 24)
