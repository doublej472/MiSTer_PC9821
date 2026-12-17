# OPNAX `/G`: row 1F carries the FM timers, and OPNIRQ2's COLD row is not after a reboot.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

`gate_row` leaves the BIOS's timers A and B running (the boot leaves
`st188=03`), and row 1F sets 0x29 bits 0-1, so its IRQ count mixes timer and ADPCM causes
(`docs/probes/XAUTO2-XE10-OPNAXG.TXT:9` `GATE r29=1F irqs=0099 isr_st=08 st0=08 st_end=0D`,
bit 0 set at the end; run 1 shows `isr_st=09`), and the row counts the 20 ms idle tail with the
transfer. Separately, `mkauto.py` runs `OPNAX /G` and `XE10Q /OPNIRQ` in one boot (step
OPNIRQ2), so its COLD `wa=935` against the core's `wa=2` is a same-boot divergence after
OPNAX, not what survives a reboot, though `pc9821_system.sv`'s reboot-reset comment cites it
so (`// (docs/probes/XAUTO2-XE10-OPNIRQ2.TXT COLD wa=935, core wa=2).`); the reboot reset rests on
the IRQS entry and on OPNIRQ1's COLD row. Affected: the ADPCM-B IRQ count (T99,
`tb_pc9821_opna_brdy_return`) and the reboot reset's evidence. **Xe10 test:** `gate_row` (which reads 0x188 at the row start) stops and clears the timers before each row; a kit step runs OPNAX `/G`, reboots, then `/OPNIRQ`. **Done when:**
both are committed, the comment and `docs/probes/README.md` cite them, and the same-boot gap
(935 against 2) is named or followed with a fail-first bench.
