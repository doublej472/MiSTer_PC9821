# Puts the uPD4990A back after cal40.py: a 48-bit TIME SET of this host's local time when the row is compiled, plus
# XE10_CAL_LEAD seconds (default 3, the time to the set on the machine), then a TIME READ. Wire order and weekday
# (0 = Sunday) as sec_calset.inc's qc_base.
import datetime
import os

from cal_common import *

t = datetime.datetime.now() + datetime.timedelta(seconds=int(os.environ.get("XE10_CAL_LEAD", "3")))


def bcd(v):
    return ((v // 10) << 4) | (v % 10)


WIRE = (bcd(t.second), bcd(t.minute), bcd(t.hour), bcd(t.day), (t.month << 4) | ((t.weekday() + 1) % 7),
        bcd(t.year % 100))
STEPS = [f"title uPD4990A set to the host's local time {t:%Y-%m-%d %H:%M:%S}", "case SET"] + set_bits(WIRE, 48)
STEPS += read48() + ["endcase"]
