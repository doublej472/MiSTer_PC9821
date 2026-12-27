# XE15D /SHRA2's c16=1 rows NONE, W4AC5 and W4AE (docs/probes/KIT15-XE10-SHRA2.TXT, tools/hwprobe/xe10t/sec_k15d.inc
# and sec_k14d.inc K4SH), replayed through the runner to check it against the DOS kit.
from egc_common import *

STEPS = ["title XE15D /SHRA2 rows NONE, W4AC5, W4AE (16 colours) replayed: 0x0F00-0x0F0F of the four planes"]
for name, mid in (("NONE", []), ("W4AC5", regs((0x4AC, 0x0005))), ("W4AE", regs((0x4AE, 0x003F)))):
    STEPS += [f"echo row {name}"] + plain()
    for p in range(4):
        STEPS += poke(0x0F00, [p * 0x40 + i for i in range(16)], p)
    STEPS += egc_on()
    STEPS += regs((0x4A0, 0xFFF0), (0x4A2, 0x00FF), (0x4A8, 0xFFFF), (0x4A4, 0x0CF0), (0x4AC, 0x0004), (0x4AE, 0x003F))
    STEPS += ["pokew 0xA8F00 0x1234 0x5678"] + mid + ["pokew 0xA8F04 0x9ABC 0xDEF0"]
    STEPS += egc_off() + dump(0x0F00, 16)
STEPS += clear(0x0F00, 16)
