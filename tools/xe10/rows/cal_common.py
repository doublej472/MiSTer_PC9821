"""The uPD4990A serial sequence of the ITF, as tools/hwprobe/xe10t/sec_calset.inc carries it (qc_bit, qc_send,
qc_set, qc_read): port 0x20 bits 2:0 = 111 (serial command), bit 3 STB, bit 4 CLK, bit 5 DATA IN; DATA OUT is port
0x33 bit 0. Bytes are in wire order: sec min hour day mon|wday year, each LSB first."""

BASE = (0x00, 0x00, 0x10, 0x10, 0xA1, 0x10)   # 10:00:00, 10 Oct 2010, weekday 1 (sec_calset.inc qc_base)


def bit(b):
    d = 0x20 if b else 0x00
    return [f"outb 0x20 0x{0x07 | d:02X}", f"outb 0x20 0x{0x17 | d:02X}"]


def send(op):
    out = []
    for k in range(4):
        out += bit((op >> k) & 1)
    return out + ["outb 0x20 0x07", "outb 0x20 0x0F", "outb 0x20 0x07"]


def set_bits(data, nbits):
    """SHIFT, `nbits` bits of `data` LSB first, TIME SET, REGISTER HOLD."""
    out = send(1)
    for k in range(nbits):
        out += bit((data[k // 8] >> (k % 8)) & 1)
    return out + ["outb 0x20 0x07"] + send(2) + send(0)


def read48():
    """TIME READ, SHIFT, then 48 clocks, DATA OUT read before each (printed one bit per inb), REGISTER HOLD."""
    out = send(3) + send(1)
    for _ in range(48):
        out += ["inb 0x33", "outb 0x20 0x17", "outb 0x20 0x07"]
    return out + send(0)
