# ATAPI SRST leaves a pending CD interrupt.

- Status: **WORK**
- Theme: storage

`pc9821_atapi.sv`'s 0x074C SRST
path does not clear `irq_pend`, while `pc9821_ata.sv`'s does and MAME negates INTRQ on the SRST
edge (`src/devices/machine/atahle.cpp:863-868`, `set_irq(CLEAR_LINE)` at :865). An unacknowledged CD request survives an `06h, 00h` reset pair and
holds IRQ9 (`ata_irq | cd_irq`) high, so the next hard-disk completion makes no edge. No guest
path to an unacknowledged CD request at reset is known. **Done when:** SRST clears the CD's
`irq_pend`, with a fail-first row in `tb_pc9821_atapi`.
