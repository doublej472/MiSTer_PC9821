# SFNM unblocks every master level below IR7 while a slave is in service, once priority is rotated.

- Status: **WORK**
- Theme: interrupts

`pc9821_pic.sv` takes the in-service cascade bit out of the whole priority
block under SFNM (`isr_blk_src = isr_eff & 8'h7F`). At the default priority nothing ranks below
IR7, but after an OCW2 rotate (0xC0+L with L != 7, or 0xA0/0xE0) a lower-ranked master level
nests inside a slave handler before its master EOI. NP2kai's `pic_irq` scans from the priority
pointer and stops at the in-service cascade bit (`io/pic.c`); MAME lets only the cascade IR
through (`pic8259.cpp` `irq_timer_tick`). **References disagree:** the core's exemption follows
QEMU (`pc9821_pic.sv:53-54` "exempts the cascade input from the priority block"), while NP2kai
and MAME, higher in the evidence order, both keep the lower master levels blocked; the fix
follows them. No Xe10 capture: the picrot SFNM rows would settle it. **Done when:** under SFNM only
IR7 itself is unblocked
by its in-service bit, with a fail-first row in `tb_pc9821_pic_ref` (OCW2 0xC1, an IRQ12 in
service, IR1 held: no INTR until the master EOI).
