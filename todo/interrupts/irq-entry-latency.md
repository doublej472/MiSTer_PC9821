# IRQ2, IRQ12 and IRQ15 entry latency: the core enters four PIT counts early.

- Status: **NEEDS RE-VERIFICATION**
- Theme: interrupts

XE10M `/IRQS` LAT rows, in PIT counts (min/median/max of 16):

| row | Xe10 (`docs/probes/XAUTO2-XE10-IRQS.TXT`) | core (`docs/probes/core/XAUTO2-CORE-8b39fce8e-s1-IRQS.TXT`) |
|---|---|---|
| `LAT_IRQ2` | 11/12/18 | 7/8/10 |
| `LAT_IRQ12` | 11/12/16 | 7/8/10 |
| `LAT_IRQ15` | 11/12/39 | 7/8/10 |

The core's median is four counts, about 1.6 us, short.

The window is wider than request-to-handler: it holds two 0x71 reads, the STI, the INT sequence, a push and a
latch write, and an 8-bit 0x71 read alone is about 790 ns on the Xe10. Compare `lat` less `LAT_IRQn_CTL`, the
same window with no interrupt. The probe has that row; the committed captures do not, so both sides run again.

**Kit 13 (step 8):** median request-to-entry less the control row, in PIT counts, Xe10 against core: IRQ2
12-8 against 8-7, IRQ12 12-8 against 8-7, IRQ15 13-8 against 8-7 (`docs/probes/KIT13-XE10-IRQS.TXT:43-52`,
`docs/probes/core/KIT13-CORE-9511e55a0-s3-IRQS.TXT:43-52`). The Xe10 enters 1.6-2.0 us after the request, the
core 0.4 us; the INTA bridge answers its two cycles in 1 and 3 clocks. Matching it adds about 1.2-1.6 us per
interrupt, so it belongs in `docs/dev/trade-candidates.md` as the owner's decision.
the Xe10's IRQ9 reached the CPU after the poll had taken it (`todo/interrupts/intr-fall-delay.md`).

**Done when:** the current core's `/IRQS` capture (CPU IO port timing Xe10, CPU Speed Full) and the Xe10's with the
control row are committed with their README rows, and either the medians less the control agree within one
count and a bench pins them, or the difference is a row in `docs/dev/trade-candidates.md`, since matching it
adds latency.
