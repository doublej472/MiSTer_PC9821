"""Shared steps for the EGC rows: plane windows, the EGC on and off, and NP2kai's register reset values."""

PLANES = (0xA8000, 0xB0000, 0xB8000, 0xE0000)   # B, R, G, I at access page 0
RESET = ((0x4A0, 0xFFF0), (0x4A2, 0x00FF), (0x4A4, 0x0000), (0x4A6, 0x0000), (0x4A8, 0xFFFF), (0x4AA, 0x0000),
         (0x4AC, 0x0000), (0x4AE, 0x000F))      # NP2kai mem/memegc.c egc_reset()


def plain():
    """GRCG off, EGC mode off, 16 colours, access page 0."""
    return ["outb 0x7C 0x00", "outb 0x6A 0x07", "outb 0x6A 0x04", "outb 0x6A 0x06", "outb 0x6A 0x01",
            "outb 0xA6 0x00"]


def egc_on():
    return ["outb 0x6A 0x07", "outb 0x6A 0x05", "outb 0x6A 0x06", "outb 0x7C 0x80"]


def egc_off():
    return [f"outw 0x{p:X} 0x{v:04X}" for p, v in RESET] + plain()


def regs(*pv):
    return [f"outw 0x{p:X} 0x{v:04X}" for p, v in pv]


def poke(off, data, plane):
    return [f"poke 0x{PLANES[plane] + off:X} " + " ".join(f"0x{b:02X}" for b in data)]


def dump(off, n):
    out = []
    for p in range(4):
        out += [f"echo plane {p} 0x{off:04X}", f"dump 0x{PLANES[p] + off:X} {n}"]
    return out


def clear(off, n):
    return [f"fill 0x{PLANES[p] + off:X} {n} 0x00" for p in range(4)]
