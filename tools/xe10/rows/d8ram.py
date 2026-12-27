# The IDE option-ROM window: 0xD8000-0xD9FFF with 0x053D bit 4 (the IDE option ROM's gate) clear. As found
# (0x053D reads 1F under DOS, docs/probes/SHADOW.TXT:112) the window shows the ROM. Read 0xD8000 and 0xD9FF0 with the
# gate as found, then with bit 4 clear (the other bits as read, probe2 /SHADOW's rule): read, store a pattern, read
# back; then the gate as found again and the same reads. 0x053D is written only from the value it read. Linux does
# not use the BIOS, so the gate is free here (under DOS its write hangs a machine with the IDE driver loaded,
# probe2.s sec_d8).
STEPS = ["title 0xD8000-0xD9FFF with 0x053D bit 4 clear: read, store, read back, gate put back", "save g 0x53D"]


def reads():
    return ["dump 0xD8000 32", "dump 0xD9FF0 16"]


STEPS += ["echo AF"] + reads()
for v in range(256):
    if v & 0x10:
        STEPS.append(f"ifsave g 0xFF 0x{v:02X} outb 0x53D 0x{v & ~0x10 & 0xFF:02X}")
STEPS += ["echo GATE_OFF", "inb 0x53D"] + reads()
STEPS += ["fill 0xD8000 16 0x5A 0xA5 0x3C 0xC3", "fill 0xD9FF0 16 0x96 0x69", "echo GATE_OFF_STORED"] + reads()
for v in range(256):
    STEPS.append(f"ifsave g 0xFF 0x{v:02X} outb 0x53D 0x{v:02X}")
STEPS += ["echo GATE_AF", "inb 0x53D"] + reads()
