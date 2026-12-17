# PIT: a count or a latch command written to a running counter.

- Status: **CAPTURE-PENDING**
- Theme: interrupts

Three
rules follow NP2kai where the Intel 8254/82C54 datasheet differs; the Xe10's PRL row already
shows this PIT following the datasheet where NP2kai differs, for mode 2
(`docs/probes/XAUTO2-XE10-IRQS.TXT:27` `X IRQS PRL lsb=512,512,512,511,512 msb=513,1040,1040,1039,1041 st=B4F4B4`).
(a) Mode 3: a count written to a running channel loads at the write; only mode 2 is deferred
(`pc9821_pit.sv:341` `if (write_load && (mode[ch] == 3'd2) && running[ch] && loaded[ch]) begin`,
then `pc9821_pit.sv:353` `count[ch] <= (mode[ch] == 3'd3) ? mode3_half(write_val, 1'b1) : write_val;`
with NULL COUNT cleared at the write). The datasheet loads a mode-3 count at the end of the
current half-cycle, NULL COUNT set until then; NP2kai (io/pit.c pit_setcount, pit_o71)
restarts as the core does, and `tb_pc9821_pit_reload_edge` pins that restart. (b) Mode 0: the
first byte of a two-byte count is only stored (`pc9821_pit.sv:321` `if (!lsb_written[ch]) begin`),
so the counter runs on and OUT can rise between the two bytes. The datasheet and MAME
(src/devices/machine/pit8253.cpp, the mode-0 LSB write `m_phase = 0; set_output(0);`, noted
there as found by experiment against the Intel text) stop the count and drive OUT low at the
first byte; NP2kai behaves as the core. (c) A second counter-latch command, or read-back status
latch, before the read samples again (`pc9821_pit.sv:281` `read_latch[ch]     <= elem_ri[ch];`
and the read-back arm above it); the datasheet ignores it until the first value is read, and
NP2kai's latchcmd overwrites as the core. Affected: (a) master.lib's BGM timer (control 0x36,
channel 0 mode 3, the count rewritten on every INT 08h) runs slow by the handler latency per
tick, and the beeper (channel 1, mode 3) restarts its phase at every frequency change; (b) a
one-shot re-armed inside its own tick (`todo/capture-pending/irq0-control-word.md`'s pattern) can raise a spurious IRQ0 between
the two OUTs; (c) a timing loop that latches twice and reads once; none known to break.
**Xe10 test:** XE10T `/IRQS`, beside `qs_prl` (`tools/hwprobe/xe10t/sec_irqs.inc:100`
`qs_prl:`).
PRL3: as PRL with control 0x36, count 0x1000 running, a two-byte rewrite to 0x2080 early in a
half-cycle; log five OUT0 intervals (ARTIC) after the LSB alone and five after the MSB, and the
0xE2 read-back status after each byte (NULL COUNT, OUT). PRL0: control 0x30, 0x1000 running;
write the LSB alone, latch and read the count twice about 100 PIT clocks apart, read the 0xE2
status, then write the MSB. PLAT: latch channel 0, wait about 100 PIT clocks, latch again, read
two bytes; then read-back 0xE2 twice with a mode change between and read the status. Run the
same XE10T on the core first and commit both captures. **Done when:** the rows are committed
and the PIT follows them, with fail-first rows in `tb_pc9821_pit_two_byte_reload` (PRL3, PRL0)
and `tb_pc9821_pit_latch_pair` (PLAT) whose expected values are the capture's, and
`tb_pc9821_pit_reload_edge` changed if PRL3 shows the deferred load.
