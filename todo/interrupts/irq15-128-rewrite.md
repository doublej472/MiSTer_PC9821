# IRQ15: a back-to-back clear and rewrite of 0x128 delays the calendar tick a period.

- Status: **WORK**
- Theme: interrupts

XE10M `/IRQS` CALPH (`todo/capture-pending/irq15-line-masked.md` has the method) measures, for d = 1..15 ms after a
fall, the k=D rows (`0x128 <- cfg & 7F` then `cfg` back to back) equal to the k=W rows (one
write of `cfg`) within 3 ARTIC ticks, f2f one period in every row
(`docs/probes/XAUTO2-XE10-IRQS.TXT:50-60` (CALPH)): a clear-and-rewrite loses no fall on the
machine. The core's run of the same binary puts every k=D row one period late
(`docs/probes/core/XAUTO2-CORE-IRQS-fbd1d1a7-s10.TXT:50-60` (CALPH): cfg 80 k=D,
d = 1..15: `9291..4992` against the machine's `4493..193`, both at `:52`), because `pc9821_calendar.sv`'s
`tick_off_wr = tick_we && (!tick_din[7] || tick_din[1:0] == 2'd2)` drives the line low and only
the end of a later tick's low pulse raises it. Both of `todo/capture-pending/irq15-line-masked.md`'s models (A: a bit-7 clear does
not drive the line; B: it drives it low and a bit-7-set write raises it at once) reproduce
every d >= 1 row, so the fix needs no capture; `todo/capture-pending/irq15-line-masked.md`'s k=C leg later picks between them for
the line's level while bit 7 stays clear. Software: none known (the BIOS and DOS programs set
bit 7 before unmasking IRQ15). **Done when:** a fail-first bench (in
`tb_pc9821_calendar_tick_phase` or a new one) replays the d >= 1 CALPH rows for cfg 80/81/83,
k=W and k=D, quoting `XAUTO2-XE10-IRQS.TXT:50-60` (CALPH) (w2f within +-4 ticks at the
instance's clock, f2f exactly one period), fails on the present core and passes once
`pc9821_calendar.sv` follows the k=D rows (model A or B, the simpler); the core's run of XE10M
`/IRQS` then matches those rows.
