# YM2608 DAC/ADC data registers 0x10E/0x10F: EOS at a DAC write.

- Status: **CAPTURE-PENDING**
- Theme: audio

The
YM2608's DAC/ADC data registers 0x10E/0x10F are not modelled on the -86 or the Speak Board, and
no user list names them: NP2kai sets EOS at a 0x10E write (`sound/adpcmc.c:143-145`,
`case 0x0e:`), where the core's `flag[F_EOS]` (`jt08_adpcm_drvB.v`) has no 0x0E term, so a driver that
feeds the DAC through 0x10E and paces on EOS or IRQ12 would stall; the read-back differs too: with the -86 every 0x18E
read reaches the chip whatever the select
(`pc9821_opna.sv:840` `wire       chip_rd      = host_rd && !ramrd_host && !shadow_rd18e;`, whose exclusions are
Speak Board only), and a select-0x0F read answers the chip's data-port byte, not ADC data
(`:1215` `(sel_hi == 8'h0F) ? (spb ? spb_r10f : op_dout) :`); the test's 0x0E/0x0F read-back
rows set the expected bytes for both. No title is known to use them, and
following NP2kai is a marked LOCAL CHANGE with a fail-first row in `tb_pc9821_opna_adpcmb_cpu`
(write 0x10E, read 0x18C bit 2). They are chip registers, so the Xe10's -86 YM2608 answers them
without a Speak Board. Xe10 test (not yet run; no existing probe section or `docs/probes`
capture covers 0x10E): add a short section to `tools/hwprobe/adpcmb2/adpcmb2.s` (same safety
rules: interrupts off, 0x29 bits 4:0 clear, IRQ12 masked at the slave IMR, 0xA460 bit 0 set, no
ADPCM-B START). Sequence: write 0x10 <- 80 (flag reset) through 0x18C/0x18E and log 0x18C
(expect EOS clear); write 0x0E <- 00, then 0x0E <- FF, through 0x18C/0x18E (select 0x0E, then
data) and log 0x18C reads at 0, 2, 10 and 100 us after each; flag-reset again and re-read;
repeat with 0x0F <- FF (ADC) and with the 0x10 mask bit 2 set (mask byte written to 0x10 bit 2
after the reset) to see whether the mask hides it; run it twice and also read back 0x0E/0x0F
through 0x18E. Record the raw 0x18C bytes. Results: EOS (bit 2) sets after a 0x0E write and
clears at a flag reset, as NP2kai does - the core gets the 0x0E term (LOCAL CHANGE, fail-first
row with those bytes as expected values); no change in 0x18C - the register is inert on the die
and NP2kai's behaviour is a guess, so it goes to Known issues as unmodelled with no effect; a
value that depends on the data written (00 against FF) - report it, the model needs that term.
**Done when:** the adpcmb2 0x10E section is captured on the Xe10 and the core with the same
binary and committed, and the core follows it: a 0x0E term in `flag[F_EOS]` (a marked LOCAL
CHANGE) with fail-first `tb_pc9821_opna_adpcmb_cpu` rows whose expected 0x18C bytes come from
the capture, or a Known issues line if the register is inert.
