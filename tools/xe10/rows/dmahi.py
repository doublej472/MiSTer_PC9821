# todo/interrupts/dma-above-16m.md: what 0x0E05-0x0E0B read after a write. As found all four read 70
# (docs/probes/XAUTO2-XE10-DMAK.TXT:31). 0x0E09 (channel 2, address bits 31:24 in NP2kai io/dmac.c dmac_oe05) is
# written 01, then 81 (bit 7, address bit 31), and read back with its neighbours; then the channel's bank register
# 0x23 is written (NP2kai: a bank write clears the high bits) and they are read again. The bank register reads its
# low nibble (DMAK BANK23 `w5A=0A wFF=0F`): it is saved and written back as found; 0x0E09 ends at 00. No channel
# runs: nothing on this machine requests channel 2 without the floppy driver (pc98fd must not be loaded).
STEPS = ["title 0x0E05-0x0E0B read back after 0x0E09 <- 01 and 81, and after a 0x23 bank write",
         "save b23 0x23"]
READ = ["inb 0x0E05", "inb 0x0E07", "inb 0x0E09", "inb 0x0E0B", "inb 0x23"]
STEPS += ["echo AF"] + READ
STEPS += ["echo W01", "outb 0x0E09 0x01"] + READ
STEPS += ["echo B23_AFTER_01"]
for v in range(16):
    STEPS.append(f"ifsave b23 0x0F 0x{v:02X} outb 0x23 0x{v:02X}")
STEPS += READ
STEPS += ["echo W81", "outb 0x0E09 0x81"] + READ
STEPS += ["echo W05_FF", "outb 0x0E05 0xFF"] + READ
STEPS += ["echo B23_AFTER_81"]
for v in range(16):
    STEPS.append(f"ifsave b23 0x0F 0x{v:02X} outb 0x23 0x{v:02X}")
STEPS += READ
STEPS += ["echo RESTORE", "outb 0x0E05 0x00", "outb 0x0E09 0x00"]
for v in range(16):
    STEPS.append(f"ifsave b23 0x0F 0x{v:02X} outb 0x23 0x{v:02X}")
STEPS += READ
