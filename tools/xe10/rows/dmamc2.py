# What sets the DMAC's status bits 7:4 after a master clear, and whether
# a verify transfer runs on an unmasked channel with no device request, with the command register at 00 and at 40.
# After the clear 0x11 read F0 and 0x1F FF (docs/probes/LNX-XE10-DMAMC.TXT). In the 8237 the command register's
# bit 6 selects active-low DREQ, so a clear that leaves the lines reading active would read F0 in bits 7:4 (8237
# datasheet, status and command registers); a channel unmasked with its request active runs its transfer and sets
# its TC bit (bits 3:0).
# Every channel is first set to mode 4x (single, verify: no memory or I/O cycle), bank 0x0A, address 9n1m, count
# 0003 and masked, as in dmamc.py. Each unmask row leaves one channel unmasked while 0x11 is polled for its TC bit (at
# most 200 reads), then masks it again and reads its count. Put back: every channel masked, the command at 00 (the
# master clear's value; the BIOS's own value cannot be read, and the next POST writes it), the flip-flop cleared, the
# bank registers as found. dmamc.py's software requests ran each channel's verify the same way.
BANK = {0: 0x27, 1: 0x21, 2: 0x23, 3: 0x25}   # NP2kai io/dmac.c: 0x21 ch1, 0x23 ch2, 0x25 ch3, 0x27 ch0
STEPS = ["title DMAC after a master clear: status bits 7:4 with the command at 00 and 40, and verify runs on an "
         "unmasked channel"]
for ch, port in BANK.items():
    STEPS.append(f"save bk{ch} 0x{port:X}")
STEPS += ["echo AF", "inb 0x11", "inb 0x1F"]


def program():
    out = ["outb 0x1F 0x0F"]
    for ch in range(4):
        out += [f"outb 0x17 0x{0x40 | ch:02X}", f"outb 0x{BANK[ch]:X} 0x0A", "outb 0x19 0x00",
                f"outb 0x{1 + 4 * ch:X} 0x{0x10 + ch:02X}", f"outb 0x{1 + 4 * ch:X} 0x{0x90 + ch:02X}",
                f"outb 0x{3 + 4 * ch:X} 0x03", f"outb 0x{3 + 4 * ch:X} 0x00"]
    return out


def count(ch):
    return ["outb 0x19 0x00", f"inb 0x{3 + 4 * ch:X}", f"inb 0x{3 + 4 * ch:X}"]


STEPS += program()
STEPS += ["echo MASTER_CLEAR", "outb 0x1B 0x00", "inb 0x11", "inb 0x11", "inb 0x1F"]
STEPS += program()
STEPS += ["echo CMD40", "outb 0x11 0x40", "inb 0x11", "inb 0x11"]
STEPS += ["echo CMD00", "outb 0x11 0x00", "inb 0x11", "inb 0x11"]
for cmdv in (0x00, 0x40):
    STEPS += program() + [f"outb 0x11 0x{cmdv:02X}", f"echo UNMASK_CMD{cmdv:02X}", "inb 0x11"]
    for ch in range(4):
        STEPS += [f"echo CH{ch}_CMD{cmdv:02X}", f"outb 0x15 0x{ch:02X}",
                  f"poll 0x11 0x{1 << ch:02X} 0x{1 << ch:02X} 200", "inb 0x11", "inb 0x11",
                  f"outb 0x15 0x{0x04 | ch:02X}"] + count(ch)
STEPS += ["echo RESTORE", "outb 0x1F 0x0F", "outb 0x11 0x00", "outb 0x19 0x00"]
for ch, port in BANK.items():
    for v in range(16):
        STEPS.append(f"ifsave bk{ch} 0x0F 0x{v:02X} outb 0x{port:X} 0x{v:02X}")
STEPS += ["inb 0x11", "inb 0x1F", "inb 0x21", "inb 0x23", "inb 0x25", "inb 0x27"]
