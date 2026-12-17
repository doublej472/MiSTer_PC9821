# IRQ9 is withdrawn on the IDE status read only while masked.

- Status: **CAPTURE-PENDING**
- Theme: storage

The slave PIC withdraws IRQ9 only masked (`WD_MASK` bit 1, `WD_UNMASKED` bit 1 clear), the case
`docs/probes/IRQWD.TXT` measured (`IRQ9  IDE 0x64E ack trig=01 latch_irr=12 postack_irr=10`).
NP2kai clears the IRR on every 0x064E read with nIEN clear, whatever the IMR
(`cbus/ideio.c` `ideio_i64e`, `io/pic.c:267-275`), as `todo/audio/mpu-ir6-withdraw.md` does for IR6.
A driver that polls the disk with IF = 0 and IRQ9 unmasked gets a stale INT 11h after STI.

The committed capture read the IRR only after a possible 256-word IDENTIFY drain and the bank
restore, so its clear is not pinned on the status read, and its IRQ12 row is VOID (the as-found
slave IRR bit 4 was set). IRQWD now reads the IRR right after the 0x064E read and again after the
drain, and prints the status byte and the bank. **Xe10 test:** IRQWD again, on the core and then the
Xe10, with one more IRQ9 row taken with the slave IMR bit 1 clear and IF = 0.
**Done when:** the capture is committed and `WD_UNMASKED` bit 1 follows it, with a fail-first
row.
