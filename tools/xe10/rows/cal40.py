# docs/dev/calendar.md, short sets: a 40-bit TIME SET after a 48-bit set whose top byte (the year)
# is 00, 01, 10, 98 or 99, to pin which byte the seconds take (KIT15-XE10-CALS3.TXT:28-32: 11 after BASE, 19 after a
# top byte of 98). Each case: the 48-bit set 37 26 15 14 52 <top>, the 40-bit set 30 45 12 15 63, then two TIME
# READs (48 bits each, port 0x33 bit 0 before each clock, LSB first). Then the 1-bit sets (S1_1, S1_0) after BASE.
# The clock is read as found first (AF); calset.py sets it again afterwards. hwclock must not touch the RTC during
# the run.
from cal_common import *

PRE = (0x37, 0x26, 0x15, 0x14, 0x52)
S40 = (0x30, 0x45, 0x12, 0x15, 0x63)
STEPS = ["title uPD4990A 40-bit TIME SET after 48-bit sets with top bytes 00 01 10 98 99; 1-bit sets after BASE",
         "case AF"] + read48() + ["endcase"]
for top in (0x00, 0x01, 0x10, 0x98, 0x99):
    STEPS += [f"case S40_{top:02X}"] + set_bits(PRE + (top,), 48) + read48()
    STEPS += set_bits(S40, 40) + read48() + read48() + ["endcase"]
for b in (1, 0):
    STEPS += [f"case S1_{b}"] + set_bits(BASE, 48) + set_bits((b,), 1) + read48() + ["endcase"]
STEPS += ["case BASE"] + set_bits(BASE, 48) + read48() + ["endcase"]
