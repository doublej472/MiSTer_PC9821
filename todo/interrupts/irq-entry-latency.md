# IRQ2 and IRQ15 entry latency: the core enters three PIT counts early.

- Status: **VERIFIED (HW)**
- Theme: interrupts

XE10M `/IRQS` LAT rows time a request to the handler's first instruction in PIT counts
(min/median/max of 16): the Xe10 reads `LAT_IRQ2 lat_pit=11/12/18` and
`LAT_IRQ15 lat_pit=11/12/39` (`docs/probes/XAUTO2-XE10-IRQS.TXT:42` `T IRQS LAT_IRQ2 trials=16`,
`:48` `T IRQS LAT_IRQ15 trials=16`), the core's run of the same binary `8/9/11` and `8/9/28`
(`docs/probes/core/XAUTO2-CORE-IRQS-fbd1d1a7-s10.TXT:42` `T IRQS LAT_IRQ2 trials=16`, `:48`
`T IRQS LAT_IRQ15 trials=16`): a median three counts (about 1.2 us) short, more than
`todo/capture-pending/xe10t-core-run.md`'s
one-count rule allows. The core's `LAT_IRQ12` row timed out (no entry): the idle ADPCM-B held
IRQ12 across the reboot then, which commit 8e82a21d8 (the 0x534 reboot resets the YM2608)
addresses, so a re-run should give an IRQ12 row too. The core run's build and OSD settings (CPU
Speed, I/O timing) are not recorded in `docs/probes/core/README.md`. **Next:** re-run XE10M
`/IRQS` on the current core with the OSD settings recorded (I/O timing Xe10, CPU Speed Full) and
add the README row; if the medians still differ by more than one count, the gap is a
guest-visible latency (the PIC-to-CPU path or the CPU's INT sequence, `todo/cpu/cpu-outliers.md`),
and matching it
means adding latency: a trade the maintainer decides (`docs/dev/trade-candidates.md`), not a
contributor fix.
The LAT window is not request-to-handler: it opens at a `pit_read` after the IRR bit was already
seen with IF=0 and closes at the handler's latch OUT, so it holds two 0x71 reads, the STI, the
INT/INTA sequence, a push and the latch write (`tools/hwprobe/xe10t/sec_irqs.inc` `qs_lat`). Its
I/O share differs between the machines (an 8-bit 0x71 read is about 790 ns on the Xe10), so the
gap is compared as `lat` less `LAT_IRQn_CTL`, the same window with no interrupt; the probe has
that row, the committed captures do not, so both sides run it.
**Done when:** the current core's `/IRQS` capture is committed with its README
row, and either its LAT medians, less the control, are within one count of the machine's (a bench
pins them) or
the difference is a raised trade row.
