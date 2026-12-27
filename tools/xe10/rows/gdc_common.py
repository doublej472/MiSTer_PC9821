"""Shared steps for the graphics (slave) GDC rows at 0xA0 (parameter, status) and 0xA2 (command, data)."""

from egc_common import PLANES, plain, dump, clear  # noqa: F401


def cmd(c, *par):
    return [f"outb 0xA2 0x{c:02X}"] + [f"outb 0xA0 0x{p:02X}" for p in par]


def idle():
    """Status bit 2 (FIFO empty) set and bit 3 (DRAWING) clear."""
    return ["poll 0xA0 0x0C 0x04 2000"]


def csrw(word, dad=0):
    return cmd(0x49, word & 0xFF, (word >> 8) & 0xFF, (dad << 4) | ((word >> 16) & 3))


def csrr():
    out = cmd(0xE0)
    for _ in range(5):
        out += ["poll 0xA0 0x01 0x01 200", "inb 0xA2"]
    return out


def figs(p1, dc, d=0, d2=0, d1=0, dm=0, dgd=0):
    w = [v & 0x3FFF for v in (dc, d, d2, d1, dm)]
    b = [p1]
    for i, v in enumerate(w):
        b += [v & 0xFF, (v >> 8) | (dgd << 6 if i == 0 else 0)]
    return cmd(0x4C, *b)


def line(direction, n, dgd=0):
    """A line of n dots along an octant axis: DC n-1, D -(n-1), D2 -2(n-1), D1 0."""
    k = n - 1
    return figs(0x08 | direction, k, -k, -2 * k, 0, 0, dgd)


def textw(pat=0xFF):
    return cmd(0x78, *([pat] * 8))


PLANE_B = 0x4000   # GDC word address of plane B (0xA8000); R 0x8000, G 0xC000, I 0x0000
