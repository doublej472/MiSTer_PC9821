# IRQ15: the line while 0x128 bit 7 is clear.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

**CAPTURE-PENDING** for the line state while
bit 7 stays clear (the k=C leg below); the d >= 1 k=D rows the core misses are `todo/interrupts/irq15-128-rewrite.md` (WORK).
The tick is free-running: the Xe10's first falls after `0x128 <- 81`/`80`/`83` land inside one
period (`docs/probes/KIT2-XE10-AUDIT2.TXT:31-41`, `docs/dev/calendar.md`). `pc9821_calendar.sv` runs
one 1/64 s chain with 1/32 s and 1/16 s taps, and a write does not restart it
(`tb_pc9821_calendar_tick_phase`). **Core now.** `pc9821_calendar.sv`
`tick_off_wr = tick_we && (!tick_din[7] || tick_din[1:0] == 2'd2)` drives `tick_line_nx` to 0
and clears `tick_low`; nothing raises the line again except the end of a tick's low pulse
(`tick_low == 1`), which only an enabled tick starts. So after a bit-7-clear write the line
stays low until the next tick of the rate written next, which pulses an already-low line: no
fall, then a rise, and the next fall one period later. That is why every k=D row of the core is
one period late. The "line is held low" with bit 7 clear is marked inferred, not measured, in
`docs/dev/calendar.md` (the one low start, `cfg=FF mode=N first=0`, is a line left low by an earlier
off state that rose at +9462, a 1/32 s grid point although rate 3 is 1/16 s). **Machine.** XE10M
`/IRQS` CALPH (`tools/hwprobe/xe10t/sec_irqs.inc`, `qs_calrow`, `qs_fall`) with the slave IRR
bit 7 sampled (IR7 masked): `0x128 <- 80`, wait for a fall, wait d = 0..15 ms, then
`0x128 <- cfg` (k=W) or `cfg & 7F` then `cfg` back to back (k=D); w2f = ARTIC ticks (307.2 kHz)
from the last write to the next fall, f2f = that fall to the next. `qs_fall` first waits for the
bit to be 1, then for its 1->0. Xe10 (`docs/probes/XAUTO2-XE10-IRQS.TXT:50-60`): for d = 1..15
the k=D w2f rows equal the k=W rows within 3 ticks (cfg 80 k=D `4493,4185,...,193`; cfg 81 k=D
`4491,4186,...,194`; cfg 83 k=D `14096,13787,...,9796`), f2f is 4801 / 9602 / 19204 in every
row. So a back-to-back clear-and-rewrite loses no fall on the machine. At d = 0 (the write a few
us after the fall, inside the 1-2 tick low pulse) k=D differs from k=W: cfg 81 9598 (W 4798),
cfg 83 9598 (W 19201), cfg 80 4797 (same as W); not explained by any model here. The core's run
of the same binary (`docs/probes/core/XAUTO2-CORE-IRQS-fbd1d1a7-s10.TXT:50-60`) matches every
k=W row (cfg 80 `4796..193`, cfg 81 `4796..193`, cfg 83 `19196..9793`) and puts every k=D row
one period late: cfg 80 `9596..4992`, cfg 81 `14396..9794`, cfg 83 `33596..28992`. **Open (needs
the Xe10).** What the line does while bit 7 stays clear, and whether the d = 0 k=D rows follow
from it. Two models reproduce all d >= 1 rows: (A) a bit-7-clear write does not drive the line
(it stays at its pulse generator's level, only the interrupt is masked off); (B) the line drops
while bit 7 is clear (as the core) and a write with bit 7 set raises it at once. They differ in
what a window sampled after a bit-7-clear write shows. Software affected: none known (the BIOS
and DOS programs read 0x128 and unmask IRQ15 after setting bit 7); the item is exactness on a
probe-visible edge. **Xe10 test.** Add a CALPH k=C leg to `qs_calrow` (`sec_irqs.inc`; the
unattended kit XE10M, run on the core first, then the Xe10, the same binary, the capture
committed under `docs/probes/`): IR7 masked, `0x128 <- 80`, `qs_fall`, wait d = 0 and 8 ms,
`0x128 <- cfg & 7F` for cfg 80, 81, 83 and for 0x82, read IRR bit 7 immediately and then for 100
ms (as `a2_calirr`, `sec_audit2.inc`) record the level at the first sample, rises, falls and
their ARTIC times; then `0x128 <- cfg` and record the first fall as in k=W. Results: line high
with no falls through the window = model A (the core must stop driving the line low on a
bit-7-clear or rate-2 write, and the window's pulses must be suppressed); line low through the
window with a rise only at a later write or at a 1/32 s grid point = model B (keep the
drive-low, add the immediate rise on a bit-7-set write, and take the rise grid from the
capture); pulses continue unchanged = the clear only masks the interrupt. Also record d = 0 k=D
rows again to see whether 9598 repeats. **Done when:** the k=C capture is committed, its result
(A, B or masked-only) and the d = 0 rows are asserted by `todo/interrupts/irq15-128-rewrite.md`'s bench, `pc9821_calendar.sv`
follows them, and the core's run of XE10M `/IRQS` matches the Xe10's rows.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- datasheet, https://renesas.com/en/document/dst/upd4990a-data-sheet: uPD4990A datasheet: the TP output is a 50 %-duty square wave at 64 Hz (or 256/2048/4096 Hz), so a 1/64 s tick has about a 7.8 ms low phase.
