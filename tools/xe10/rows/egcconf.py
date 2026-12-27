"""The EGC conformance suite (PC98_EGC_CONFORMANCE v1.3) as Linux probe rows: the cases whose stimulus is pinned.

The suite is distributed as binaries only and its CSVs record the four planes read back, not the register program.
tools/gen/gen_egc_compare_vectors.py rebuilds the stimulus of the compare-read, colour-key, PLOAD_R and colour-gate
families from the machine's own answers (its docstring gives the checks); this file runs those stimuli as port and
plane-window steps, in the order tb_pc9821_egc_compare and tb_pc9821_egc_regs (section D) drive them, keeping the
suite's case names. FG and BG are written only with 0x04A2 bits 13-14 selecting them (the suite's own v1.3 note,
docs/probes/egc-conformance/README.TXT), and the mask after 0x04A2 is back to PAT. Every other case is skipped:
`SKIPPED` names them and why.
"""

import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "gen"))
import gen_egc_compare_vectors as gev  # noqa: E402

from egc_common import PLANES, plain, egc_on, egc_off, regs  # noqa: E402

SKIPPED = []


def seed(off, quad):
    return [f"poke 0x{PLANES[p] + off:X} 0x{quad[p] & 0xFF:02X} 0x{quad[p] >> 8:02X}" for p in range(4)]


def dump2(off):
    out = []
    for p in range(4):
        out += [f"dump 0x{PLANES[p] + off:X} 2"]
    return out


def clear(off):
    return [f"fill 0x{PLANES[p] + off:X} 2 0x00" for p in range(4)]


def setup(access, sel, ope, fg, msk=0xFFFF):
    """The register program: FG under the FG selector, then 0x04A2 back to `sel`, then the mask."""
    return regs((0x4A0, access), (0x4A2, 0x4000 | sel), (0x4A6, fg), (0x4A2, sel), (0x4A4, ope),
                (0x4A8, msk), (0x4AC, 0x0000), (0x4AE, 0x000F))


def compare_case(rid, data, fg, access, plane, byte_op, lane, off):
    out = [f"case {rid}"] + plain() + seed(off, data) + egc_on()
    out += setup(0xFFF0 | access, (plane << 8) | plane, 0x2000, fg)
    a = PLANES[plane] + off
    out += [f"peek 0x{a + lane:X} 1"] if byte_op else [f"peekw 0x{a:X}"]
    return out + egc_off() + clear(off)


def ck_case(rid, src, mask, data, off, fg):
    """The colour-key write: the compare read, then the Xe10's mask (the capture's) in 0x04A8 and one masked word
    store per plane with ACCESS enabling that plane only (tb_pc9821_egc_compare section 4)."""
    out = [f"case {rid}_DST"] + plain() + seed(off, src) + egc_on()
    out += setup(0xFFF0, 0x0000, 0x2000, fg) + [f"peekw 0x{PLANES[0] + off:X}"]
    for p in range(4):
        out += regs((0x4A0, 0xFFF0 | (0xF & ~(1 << p))), (0x4A4, 0x0000), (0x4A8, mask))
        out += [f"pokew 0x{PLANES[p] + off:X} 0x{data[p]:04X}"]
    return out + egc_off() + dump2(off) + clear(off)


def pat_case(k, retained, newly):
    out = [f"case RD02_PAT_S{k}"] + plain() + seed(0x100, retained) + seed(0x200, newly) + seed(0x300, (0,) * 4)
    out += egc_on()
    for p in range(4):
        out += setup(0xFFF0, (p << 8) | p, 0x0100, 0) + [f"peekw 0x{PLANES[p] + 0x100:X}"]
    out += setup(0xFFF0, (k << 8) | k, 0x0100, 0) + [f"peekw 0x{PLANES[k] + 0x200:X}"]
    out += setup(0xFFF0, 0x0000, 0x1000, 0) + [f"pokew 0x{PLANES[0] + 0x300:X} 0x0000"]
    out += egc_off() + dump2(0x300)
    for off in (0x100, 0x200, 0x300):
        out += clear(off)
    return out


def gate_case(rid, sel, key, ignored):
    """0x4A6/0x4AA written with 0x04A2 bits 13-14 at PAT are dropped (tb_pc9821_egc_regs section D)."""
    out = [f"case {rid}"] + plain() + clear(0x700) + egc_on()
    out += regs((0x4A2, 0x0000), (0x4A8, 0xFFFF), (0x4A0, 0xFFF0), (0x4A4, 0x1000), (0x4AC, 0x0000),
                (0x4AE, 0x000F), (0x4A2, sel << 8), (0x4A6, key), (0x4AA, key), (0x4A2, 0x0000),
                (0x4A6, ignored), (0x4AA, ignored), (0x4A2, sel << 8))
    out += [f"pokew 0x{PLANES[0] + 0x700:X} 0x0000"]
    return out + egc_off() + dump2(0x700) + clear(0x700)


def suite():
    xe10, mister = gev.read_capture("xe10"), gev.read_capture("mister")
    v = gev.build(xe10, mister)
    steps = ["title EGC conformance suite (PC98_EGC_CONFORMANCE v1.3): the cases with a rebuilt stimulus"]
    steps += ["outb 0x9A0 0x04", "save c16 0x9A0", "outb 0x9A0 0x07", "save egc 0x9A0"]
    done = set()
    for rid, data, exp, fg, access, plane, byte_op, lane, off in v.cmp:
        steps += compare_case(rid, data, fg, access, plane, byte_op, lane, off)
        done.add(rid)
    for rid, src, mask, dst, data, off, fg in v.ck:
        steps += ck_case(rid, src, mask, data, off, fg)
        done.add(rid + "_DST")
    rows, retained, newly = gev.read_pat_family(xe10)
    for k in range(4):
        steps += pat_case(k, retained, newly)
        done.add(f"RD02_PAT_S{k}")
    for row, sel, key, ignored in gev.read_colour_gate(xe10, mister):
        steps += gate_case(row.id, sel, key, ignored)
        done.add(row.id)
    steps += ["endcase"] + egc_off() + ["ifsave egc 0x01 0x01 outb 0x6A 0x07", "ifsave egc 0x01 0x01 outb 0x6A 0x05",
                                        "outb 0x6A 0x06", "ifsave c16 0x01 0x00 outb 0x6A 0x00"]
    SKIPPED[:] = [(rid, "its register program and VRAM set-up are not recorded (binary-only suite)")
                  for rid in sorted(xe10) if rid not in done]
    return steps
