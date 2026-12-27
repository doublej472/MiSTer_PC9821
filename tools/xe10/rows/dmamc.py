# The DMAC master clear (0x1B), the all-mask register 0x1F and status bits 7:4.
# Every channel is programmed harmlessly first: mode 4x (single, verify: no memory or I/O cycle, 8237 datasheet),
# bank 0x0A and address 9n1m (0xA9n1m, in plane B), count 0003, and masked. Then 0x1F and 0x11 are read, and the
# byte flip-flop is left set by one address-byte read before the master clear, so the first read after it shows
# whether the clear reset the flip-flop. After it: 0x1F, 0x11 and the address and count bytes (no flip-flop clear),
# then a software request (0x13 <- 04|n) per channel with the status read after each, and the request cleared.
# Put back: requests cleared, every channel masked (0x1F <- 0F), the flip-flop cleared, the bank registers as found
# (they read their low nibble, docs/probes/XAUTO2-XE10-DMAK.TXT BANK23). The 8237 master clear sets every mask and
# clears the flip-flop, command and status; NP2kai's clears the addresses and counts only.
BANK = {0: 0x27, 1: 0x21, 2: 0x23, 3: 0x25}   # NP2kai io/dmac.c: 0x21 ch1, 0x23 ch2, 0x25 ch3, 0x27 ch0
STEPS = ["title DMAC master clear: 0x1F, 0x11, flip-flop, addresses and counts, then software requests on each channel"]
for ch, port in BANK.items():
    STEPS.append(f"save bk{ch} 0x{port:X}")
STEPS += ["echo AF", "inb 0x1F", "inb 0x11"]
STEPS += ["outb 0x1F 0x0F"]
for ch in range(4):
    STEPS += [f"outb 0x17 0x{0x40 | ch:02X}", f"outb 0x{BANK[ch]:X} 0x0A", "outb 0x19 0x00",
              f"outb 0x{1 + 4 * ch:X} 0x{0x10 + ch:02X}", f"outb 0x{1 + 4 * ch:X} 0x{0x90 + ch:02X}",
              f"outb 0x{3 + 4 * ch:X} 0x03", f"outb 0x{3 + 4 * ch:X} 0x00"]


def regs_read(ff_clear):
    out = []
    for ch in range(4):
        if ff_clear:
            out.append("outb 0x19 0x00")
        out += [f"inb 0x{1 + 4 * ch:X}", f"inb 0x{1 + 4 * ch:X}", f"inb 0x{3 + 4 * ch:X}", f"inb 0x{3 + 4 * ch:X}"]
    return out


STEPS += ["echo PROGRAMMED"] + regs_read(True) + ["inb 0x1F", "inb 0x11"]
STEPS += ["echo FF_SET", "outb 0x19 0x00", "inb 0x01"]
STEPS += ["echo MASTER_CLEAR", "outb 0x1B 0x00", "inb 0x1F", "inb 0x11", "inb 0x1F"]
STEPS += ["echo AFTER_NO_FF_CLEAR"] + regs_read(False)
STEPS += ["echo AFTER_FF_CLEAR"] + regs_read(True) + ["inb 0x11"]
for ch in range(4):
    STEPS += [f"echo REQ{ch}", f"outb 0x13 0x{0x04 | ch:02X}", "inb 0x11", "inb 0x11", "inb 0x1F",
              f"outb 0x13 0x{ch:02X}", "inb 0x11"]
STEPS += ["echo RESTORE", "outb 0x1F 0x0F", "outb 0x19 0x00"]
for ch, port in BANK.items():
    for v in range(16):
        STEPS.append(f"ifsave bk{ch} 0x0F 0x{v:02X} outb 0x{port:X} 0x{v:02X}")
STEPS += ["inb 0x11", "inb 0x1F", "inb 0x21", "inb 0x23", "inb 0x25", "inb 0x27"]
