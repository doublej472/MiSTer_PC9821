# todo/video/egc-compare-read-shifted.md: which ope bits make a CPU word load through the EGC return the shifted
# plane data (the Xe10's SHRA3 C8 loads, docs/probes/LNX-XE10-SHRA3.TXT:42-53) rather than the compare mask (the
# conformance reads under ope 2000, docs/probes/LNX-XE10-CONF_EGC.TXT). Source bytes p*0x40 + i at 0x0E00-0x0E1F of
# each plane, FG 0, 4A2 = 00FF (or 01FF: read plane 1), length 2F; four word loads from 0x0E00 per case, then the
# destination-free dump. Cases vary bit 13 (compare), bits 12:11 (source), bits 9:8 (shifter input) and the shift.
from egc_common import *

CASES = (("O2000_S00", 0x2000, 0x0000, 0x00FF), ("O2000_S08", 0x2000, 0x0008, 0x00FF),
         ("O2000_S80", 0x2000, 0x0080, 0x00FF), ("O29F0_S00", 0x29F0, 0x0000, 0x00FF),
         ("O29F0_S08", 0x29F0, 0x0008, 0x00FF), ("O29F0_S80", 0x29F0, 0x0080, 0x00FF),
         ("O29F0_S80R1", 0x29F0, 0x0080, 0x01FF), ("O2900_S80", 0x2900, 0x0080, 0x00FF),
         ("O2100_S80", 0x2100, 0x0080, 0x00FF), ("O2800_S80", 0x2800, 0x0080, 0x00FF),
         ("O09F0_S80", 0x09F0, 0x0080, 0x00FF), ("O09F0_S80R1", 0x09F0, 0x0080, 0x01FF),
         ("O0100_S80", 0x0100, 0x0080, 0x00FF), ("O0000_S80", 0x0000, 0x0080, 0x00FF),
         ("O0000_S80R1", 0x0000, 0x0080, 0x01FF), ("O2AF0_S80", 0x2AF0, 0x0080, 0x00FF),
         ("O29F0_S10", 0x29F0, 0x1000, 0x00FF))
STEPS = ["title EGC word loads under ope 2000/29F0/2900/2100/2800/09F0/0100/0000/2AF0 with shift 00/08/80/1000"]
STEPS += plain()
for p in range(4):
    STEPS += poke(0x0E00, [p * 0x40 + i for i in range(32)], p)
for name, ope, sft, a2 in CASES:
    STEPS += [f"echo row {name}"] + plain() + egc_on()
    STEPS += regs((0x4A0, 0xFFF0), (0x4A2, a2), (0x4A8, 0xFFFF), (0x4A6, 0x0000), (0x4A4, ope), (0x4AC, 0x0000),
                  (0x4AE, 0x002F), (0x4AC, sft))
    STEPS += [f"peekw 0x{0xA8E00 + 2 * k:X}" for k in range(4)]
    STEPS += egc_off()
STEPS += dump(0x0E00, 32) + clear(0x0E00, 32)
