# The PIC's late-acknowledge window, 63 clocks, has no measured length.

- Status: **DECISION (OWNER)**
- Theme: reverification

**(D) was chosen on the condition that the slave-hold row confirm a hold on the slave's request inputs. Batch D4
(kit 17, below) does not confirm it for IR4: the YM2608's own timer A flag falls as late as the slave's IRR bit, so
IR4's window is the device's. (D) is not built; the choice returns to the owner** (options after "Kit 17,
measured"). `docs/dev/policies.md` "Behaviour" applies: match the Xe10, and timing may be faster, never slower.

`pc9821_pic.sv` answers an INTA with a just-withdrawn request's own vector for 63 `clk_sys` clocks (`late_n`). The
Xe10 gives the own vector after a poll withdraws slave IRQ9 (`docs/probes/KIT13-XE10-IRACE1.TXT`, WDS rows), with
the late entries up to nine one-byte instructions after the `in` (`ipl=` offsets 4, 7, 10). No capture gives the
window's length, and 63 is not derived from one.

**Kit 15 step 4, measured** (`docs/probes/KIT15-XE10-LATEW.TXT:27-41`): IDE IRQ9 withdrawn by the 0x064E poll with
IF = 0, then K one-byte `nop`s, `sti`, `nop`, `nop`, `cli`. Of 64 events per K, entries after the withdraw:

| K | 0 | 1 | 2 | 4 | 8 | 16 | 32 | 64 |
|---|---|---|---|---|---|---|---|---|
| own vector (`late`) | 41 | 43 | 42 | 39 | 37 | 29 | 33 | 18 |
| 0x0F, no ISR bit (`s0f`) | 18 | 17 | 19 | 24 | 23 | 24 | 16 | 13 |

Every entry lands after `sti; nop`. A `nop` takes 10.5 ns (WDS K64 against K0: 64 nops add 1.64 PIT counts a
pass, `KIT13-XE10-IRACE1.TXT:27`, `:41`). The share still entering, 0.94 at K = 0 to 0.48 at K = 64 (0.7 us),
fits a fall of the line at a time uniform over about 0.05-1.4 us after the read. Among entries, 30-45 % find
the line gone at the INTA (0x0F), which puts the first INTA about 0.3-0.4 us after the sample. The core reads
`late=0` at every K (`docs/probes/core/KIT15-CORE-ef429141d-s10-LATEW.TXT:27-41`).

**Where the hold sits: the IDE source, not the PIC.**

- The master path holds nothing: VSYNC withdrawn by `out 64h` with IF = 1 gives `late=0 s0f=0` at every K
  (`docs/probes/KIT15-XE10-IRACE6.TXT:27-41`, WDV).
- The slave and cascade drop at once on a mask: MKS (`docs/probes/KIT14-XE10-IRACE5.TXT:27-41`) has `late=0`,
  `s0f=0`, `s17=0`, and a slave mask clears master IRR bit 7 at once (`docs/probes/XE10T-XE10-AUDIT.TXT:174`,
  `n0f=0`).
- WDS does not contradict LATEW. LATEW withdraws an INTRQ that has been up for long. WDS mostly withdraws one
  that has not risen yet: in CTS 360 of 512 INTRQs reach the CPU after the poll that saw BSY clear
  (`KIT13-XE10-IRACE1.TXT:43`, `127:360`). WDS's late share grows with the loop period (61 to 162 of 512, `:27`,
  `:41`), with s0f near 0: there the line rose at or after the read and lasted past the INTA.
- A drive controller that serves the status read on a tick of about 1.4 us explains all rows. Which part holds
  the line is still open: the CF card, or the board's IDE path.

No reference holds the line. NP2kai clears IRR on the 0x64E read (`cbus/ideio.c:1432` `pic_resetirq(IDE_IRQ);`).
MAME clears it on the status read (`machine/atahle.cpp:630` `set_irq(CLEAR_LINE);`) and drops IRR with the line
(`machine/pic8259.cpp:79` `m_irr &= ~mask;`).

**What sees it:** only code that reads 0x064E with IF = 0 while IRQ9 is pending and not yet acknowledged, then
sets IF within about 1.4 us. It re-enters the IDE ISR (`KIT15-XE10-LATEW.TXT:51` `VEC11 was=D80019BC`) or the
master IR7 handler. An IDE ISR's own status read does not: its INTA has already cleared IRR, and the edge-triggered
slave needs a new edge. No title or driver is known to depend on it.

**Options:**

- **(A) Keep.** No hold, and `late_n` stays for an INTA already in flight. Costs nothing.
- **(B) Hold INTRQ in `pc9821_ata`.** After the status read, INTRQ falls a ns-based 0.05-1.4 us later (an LFSR
  spreads it). About 20-30 ALMs and no I/O latency. It double-runs IDE ISRs in IF = 0 poll paths. The core's
  ATA is never seen busy (`docs/probes/core/KIT13-CORE-9511e55a0-s3-IRACE1.TXT:27`, `early=512`), so its counts
  would still differ from the CF's. Benches: a new `tb_pc9821_ata_intrq_hold`, and `tb_pc9821_irq_poll_race` in
  the LATEW shape against the K table.
- **(C) B, plus the 0x0F share.** This needs an INTA about 0.3 us after the sample: guest-visible latency on every
  interrupt, so it is not offered without a trade.
- **(D) A hold in `pc9821_pic`.** A hold on the master input is contradicted by WDV, and one after the mask by MKS;
  kit 16 below places it on the slave's request inputs.

**Kit 16 (`XE16P`, `tools/hwprobe/xe10t/sec_k16p.inc`, unattended; every wait ARTIC-bounded, no BIOS call, vectors and IMRs restored as `/LATEW`):**

- `LATEK`: `/LATEW` at K = 0, 16, 32, 64, 96, 128, 192, 255 (`LK_K`). The 1.4 us fit predicts no entries from
  K = 128.
- `LATEI`: the same withdraw, then K nops (`LATEK`'s list) and one slave IRR read (OCW3 0A, bit 1); 64
  trials per K. Variants read 0x0433 bit 0 and master IRR bit 7 (the cascade). This times the pin's fall without an INTA.
- `LATEA`: `LATEW` and `LATEI` on the ATAPI drive (IDENTIFY PACKET DEVICE 0xA1). Skip it when the drive does not
  answer within 64 alternate-status reads. The same window means the board; a different one means the device.
- `LATEO`: OPNA timer A on IRQ12 (slave IR4, `docs/probes/KIT14-XE10-OPNIRQ.TXT:25` `irr_s=10`), IF = 0. Wait
  (10 ms limit) for slave IRR bit 4, withdraw by register 0x27's flag reset, then K nops and `sti; nop; nop;
  cli`. `late = s0f = 0` would put the whole hold on the IDE side.

**Kit 16, measured (batch D3):**

- `LATEK` (`docs/probes/D3-XE10-LTK.TXT:31`-`:45`): own-vector entries 55, 56, 56, 30, 20 at K = 0, 16, 32, 64, 96
  and 0 from K = 128, as the 1.4 us fit predicts.
- `LATEI` (`docs/probes/D3-XE10-LTI.TXT`): the slave IRR still shows IR1 in `hi=` 19, 16, 13, 4, 0 of 64 at
  K = 0, 16, 32, 64, 96 (`:31`-`:39`), the master's cascade bit 21, 16, 15, 7, 0 (`:63`-`:71`), while the device's
  own INTRQ bit in 0x0433 reads 0 at every K (`:47`-`:61`). The drive drops INTRQ at once; the hold sits between
  the 0x0433 latch and the slave's input.
- `LATEO` (`docs/probes/D3-XE10-LTO.TXT:31`-`:45`): OPNA timer A on IRQ12, withdrawn by its flag reset, enters
  with its own vector in 62-64 of 64 at every K to 64. The hold is not IDE's: it covers a second slave source
  and lasts longer there.
- `LATEA` hung on the ATAPI drive (`docs/probes/D3-XE10-LTA.TXT:3`): the CDU76E-NE holds the first IDENTIFY PACKET
  after a reset busy for about 2.08 s (`docs/probes/CDPROBE-XE10.TXT:45`), LATEA's 100 ms wait expired and the
  next commands went to a busy drive. The reworked row (an A1/A1/EC probe, no command into BSY or DRQ, recovery,
  an end after eight timeouts) is staged as batch D3c.
- The core reads `late=0` and `hi=0` in every row (`docs/probes/core/D3-CORE-rc17-s5-LTK.TXT:27`,
  `D3-CORE-rc17-s5-LTI.TXT:27`, `D3-CORE-rc17-s5-LTO.TXT:27`).

This overturns "Where the hold sits" above for the slave: WDV and MKS still show no hold on the master input or on
a mask, but two unrelated slave sources show one after their line falls, so (D) a hold on the slave's request
inputs (or the board's IRQ path into it) now fits better than (B). (C) still costs latency.

**Kit 16, the LATEA rerun (batch D3c, `docs/probes/D3C-XE10-LTA.TXT`):** the reworked row ran to its end on the
CDU76E-NE (bank 1).

- Command probe (`:32`): IDENTIFY PACKET held BSY 0x1014 ARTIC ticks (13.4 ms), the second one 0x4B1 (3.9 ms);
  IDENTIFY DEVICE, which the drive aborts (status 51), held it 0x9D179 (2.09 s). INTRQ was seen after each, and
  the trials used A1. The core gives 8 ticks for each (`docs/probes/core/D3C-CORE-rc17-s5-LTA.TXT:28`).
- `LAW_K` (`:34`-`:48`, 32 per K), with kit 15's CF rows for comparison (64 per K):

  | K | 0 | 1 | 2 | 4 | 8 | 16 | 32 | 64 |
  |---|---|---|---|---|---|---|---|---|
  | ATAPI `late` of 32 | 23 | 22 | 21 | 21 | 25 | 18 | 16 | 10 |
  | ATAPI `s0f` of 32 | 5 | 8 | 7 | 9 | 5 | 7 | 10 | 11 |
  | CF `late` of 64 (LATEW) | 41 | 43 | 42 | 39 | 37 | 29 | 33 | 18 |

  As shares, 0.72-0.31 on the ATAPI drive against 0.64-0.28 on the CF: the same window from a second IDE device.
  `to=` is 2, 1 and 1 at K = 0, 8 and 16; no other fault counter is set.
- `LAIS_K` (`:50`-`:64`): the slave IRR still shows IR1 in 7, 9, 3, 1 of 32 at K = 0, 16, 32, 64 and in none from
  K = 96, as `LATEI`'s CF rows (19, 16, 13, 4, 0 of 64).
- `LAID_K` (`:66`-`:80`) samples 0x0433 bit 0, which is bank 0's interrupt, so it says nothing about the ATAPI
  drive's line: it read 0 before every withdraw (`early=32`). The core read it set (`early=0`,
  `D3C-CORE-rc17-s5-LTA.TXT:62`-`:76`); `todo/storage/ide-bank-select.md` (d).
- The core reads `late=0` and `hi=0` in every row (`D3C-CORE-rc17-s5-LTA.TXT:30`-`:60`).

**What the data now support:**

- (A) remains possible and costs nothing; every capture since kit 15 differs from it.
- (B) met its reopening condition (the same window from a second IDE device), but the hold is not in the device:
  the CF's own INTRQ bit in 0x0433 falls at once (`D3-XE10-LTI.TXT:47`-`:61`) and OPNA timer A shows a hold too.
  A hold in `pc9821_ata` would also keep 0x0433 bit 0 up, which the CF rows contradict.
- (D), a hold on the slave's request inputs (or the board's IRQ path into them), fits every row: two IDE devices
  with the same window, OPNA timer A with a longer one (`D3-XE10-LTO.TXT`), and no hold on the master input (WDV)
  or after a slave mask (MKS), which acts after the input.
- (C) still needs an INTA about 0.3 us after the sample, which is guest-visible latency.

**Kit 17 (`XE17S`, batch D4, `tools/hwprobe/xe10t/sec_k17s.inc`, unattended):** the rows (D) needed. Every wait
ARTIC-bounded, no BIOS call, vectors, IMRs and OPNA registers restored as `/LATEO`, eight timeouts end a section.
K = 0, 64, 128, 192, 256, 384, 512, 768, 1024, 2048: one straight chain of 2048 nops entered at its K, so a step is
one `nop` (10.0 ns measured, below) and K = 2048 is 20.5 us. Each section first times the chain (`I <SEC> cal n=256 ...
t=`: ARTIC ticks for 256 calls per K). 64 trials per K.

- `LATEX` (`LXO_K`): `/LATEO`'s trial at those K. `ipl=` counts from the chain's `sti`.
- `LATEY`: the same withdraw with no INTA, then one read after K nops: `LYS_K` the slave IRR bit 4, `LYM_K` the master
  IRR bit 7, `LYF_K` 0x188 bit 0 (the YM2608's own timer A flag, as `LID_K` read 0x0433 for the CF).
- `LATEP`: the 86-PCM FIFO interrupt, the other source on IR4. Raised as PCMST THR raised it (127 bytes under a
  128-byte threshold, then play: `docs/probes/LNX-XE10-SND-PCMST-decode.txt:29`-`:36` `bit4_at_us=0.0`), withdrawn by the acknowledge
  (0xA468 written with bit 4 clear, play on: `tools/xe10/snd86/scripts/pcmtrk.py` THR_Rr). `LPW_K` with INTA, `LPS_K`
  the slave IRR bit 4, `LPF_K` 0xA468 bit 4. The YM2608 is kept off the line.

**Third source.** Only the 86-PCM is withdrawn by one port access, and it is IR4 again, not a third input:

- The bus mouse (IR5) has no withdraw: a 0x7FD9 read leaves the request (`docs/probes/D3-XE10-MOUI.TXT:47` `RD a=B0 pa=E1
  b=B0 c=B0`) and the line stays high across a 20 ms disable (`:33` `l0=20`).
- The FDC (IR11) is withdrawn by a SENSE INTERRUPT STATUS, a command the uPD765's microcode runs at its own pace, with
  no INT bit to read back (NP2kai `io/fdc.c` `fdc_i94`). The non-media raise is a controller reset, which leaves one or
  two pending statuses with the media (`docs/probes/XE10FD-XE10-F2A.TXT:106` `sis=C000,80`, `docs/probes/XE10FD-XE10-F2B.TXT:68`
  `sis=C000,C100,80`) and wants a reboot after it (`sec_fdc2.inc`).
- The 86-PCM's acknowledge is one 0xA468 write (NP2kai `cbus/pcm86io.c` `pcm86_oa468`: bit 4 clear clears the flag),
  with 0xA468 bit 4 as its device-side read. Its value is the question (D) asks: whether two sources on one input
  share one window.

**Predictions.** The CF's window (a fall uniform over 0.05-1.4 us) gives no entries from K = 128; LTO's 62-64 of 64 at
K = 64 already rule it out for the OPNA. A common board hold with a late YM2608 flag: `LYF_K` stays set while `LYS_K`
does, and `LPS_K` matches `LIS_K` (19, 16, 13, 4, 0 of 64 at K = 0-96, `docs/probes/D3-XE10-LTI.TXT:31`-`:39`). A hold
per input: `LYF_K` reads 0 at every K, and `LPS_K` matches `LYS_K`. `LPF_K` and `LYF_K` at 0 with `LYS_K` up place the
hold between the device and the slave's IRR, as `LID_K` did for the CF. The core: `late=0` and `hi=0` in every row.

**Kit 17, measured (batch D4, 2026-12-22, `docs/probes/D4-XE10-{LTX,LTY,LTP}.TXT`):** every section ran to its
end with no timeout and every restore OK. The chain costs 10.0 ns a nop (`D4-XE10-LTX.TXT:30` `t=26,...,1638`:
1612 ARTIC ticks over 256 calls of 2048 nops), so K = 64, 128, 192 are 0.64, 1.28, 1.92 us. Of 64 per K:

| K | 0 | 64 | 128 | 192 | 256-2048 |
|---|---|---|---|---|---|
| `LXO` own vector (`late`), INTA | 63 | 60 | 23 | 0 | 0 |
| `LXO` 0x0F (`s0f`) | 1 | 3 | 32 | 4 | 0 |
| `LYS` slave IRR bit 4 (`hi`) | 59 | 40 | 0 | 0 | 0 |
| `LYM` master IRR bit 7 (`hi`) | 54 | 48 | 0 | 0 | 0 |
| `LYF` YM2608 status bit 0, 0x188 (`hi`) | 61 | 60 | 6 | 0 | 0 |

(`D4-XE10-LTX.TXT:32`-`:50`, `D4-XE10-LTY.TXT:32`-`:90`.)

- **IR4's window is the YM2608's.** The chip's own timer A flag still reads set 0.64 us after the 0x27 reset write
  in 60 of 64 and is gone by 1.92 us, a near step at about 1.2-1.3 us. The slave IRR and the cascade fall in the
  same span or earlier, never after it. The prediction for a hold per input (`LYF_K` 0 at every K) fails: nothing
  in these rows puts a hold between the device and the slave's IRR on IR4. YM2608-LLE resets the flag and the IRQ
  pin from the same latch (`fmopna_impl.c:690`-`:698`; `:5632` `chip->o_irq_pull |= chip->status_timer_a;`), so
  the late fall is the write's path into the chip (C-bus cycle and the chip's write synchronisation), not the board.
- **With an INTA** (`LXO`) entries (late + s0f) are 64, 63, 55, 4 at K = 0, 64, 128, 192: the line still up at
  `sti` until about 1.3-1.9 us, and about half of those at K = 128 find it gone at the INTA (0x0F).
- **IR1 against IR4.** `LIS_K` (CF, `D3-XE10-LTI.TXT:31`-`:39`) reads 19, 16, 13, 4, 0 of 64 at K = 0-96 (0-1.0 us):
  a lower start and a shorter fall than `LYS_K`, so the two inputs do not share one window. On IR1 the board latch
  0x0433 bit 0 falls at once (`D3-XE10-LTI.TXT:47`-`:61`) while the IRR holds; that hold sits on the IDE path
  (latch to slave input), and no second IR1 source exists to tell the PIC's input from the IDE board's line.
- **86-PCM: no withdraw.** `LPW` enters with the flag set in 63-64 of 64 at every K, and `LPS` and `LPF` read 62-64
  of 64 up to K = 2048 (20.5 us) (`D4-XE10-LTP.TXT:32`-`:90`): after this row's raise (127 bytes under a 128-byte
  threshold, then play) the acknowledge left bit 4 set. PCMTRK's acknowledge, on a FIFO drained to the threshold,
  cleared it (`docs/probes/LNX-XE10-SND-PCMTRK.TXT:1222` `in A468 =A2`). NP2kai sets the flag again on any
  0xA468 write while the count is at or under the threshold (`cbus/pcm86io.c:97`, `:99` `g_pcm86.irqflag = 1;`),
  which fits D4 and not PCMTRK. The row says nothing on whether the 86-PCM shares IR4's window;
  `todo/audio/pcm86-ack-under-threshold.md` holds the difference.
- **The core** (`docs/probes/core/D4-CORE-xl1-s2-{LTX,LTY,LTP}.TXT`, RBF 6c0390e6 on `mister`): every count is 0 in
  every row (`D4-CORE-xl1-s2-LTX.TXT:28`, `D4-CORE-xl1-s2-LTY.TXT:28`, `D4-CORE-xl1-s2-LTP.TXT:28`). The YM2608 flag,
  IR4 and the cascade fall at the write, and the 86-PCM acknowledge clears bit 4 and the request, where the Xe10
  kept both.

**What the D4 data support:**

- (D) as sketched below, a hold on the slave's inputs, is not what IR4 shows: its late entries follow the YM2608's
  own flag. On IR1 the hold is after the 0x0433 latch, which a stage on the slave's IR1 input or one in
  `pc9821_ata`'s path to it would both reproduce; the rows cannot separate the two.
- **(E) Per source.** The YM2608's timer flag and IRQ fall about 1.2 us after the 0x27 reset write (a near step),
  in `src/opna/pc9821_opna.sv` (written here, not vendored; it clears the flags at the guest's write), and IR1's line into the slave held as `LIS_K`
  (a fall spread over about 0-1.0 us after the read), with 0x0433 bit 0 falling at once. No added latency: only a
  fall is delayed. The 86-PCM row would need redoing before its source is modelled.
- (A) stays possible and costs nothing.

**What (D) needs from the rows:** per input, the hold's length and its shape. The share curve `hi(K)` of `LYS_K` and
`LPS_K`, with `LIS_K` for IR1: a linear fall from K_a to K_b is a fall uniform over that span (the line resampled on a
clock of that period); a step is a fixed delay. If IR1's and IR4's curves agree once the device's own fall (`LYF_K`)
is taken out, the hold is common to the slave's inputs; if not, it is per input. Only IR1 and IR4 can be measured;
the other inputs keep no hold.

**(D) in `pc9821_pic.sv`, a sketch:** a stage on the slave's `ir_in` (in `pc9821_interrupts`, or a parameter of the
slave instance), so IRR, the INTA and the poll see the held level and the IMR still acts after it (MKS). A rising
request passes in the same clock as now. A falling one is held: for the resampled shape, a free-running phase counter of
period `HOLD_NS` (`HOLD_CLK = HOLD_NS * SYS_CLOCK_HZ / 1e9`, compile-time, one per input or one shared) and the fall
released at its next wrap; for a fixed delay, a down-counter loaded at the fall. A rise during the hold cancels it. The
master gets none (WDV). With the hold, the in-flight `late_n` window reduces to what it was added for, an INTA already
in flight; the 63-clock constant goes.

**Benches (fail-first):**

- `tb_pc9821_slave_hold` (new): `pc9821_interrupts` at two `SYS_CLOCK_HZ`. IR1 and IR4 raised, then dropped at every
  phase of one hold period; the slave IRR read through OCW3 at the D4/D3 sample times (the measured offset plus K x
  10.5 ns); the share set must match `LIS_K`, `LYS_K` and `LPS_K` within the binomial bound of 64 trials. The current
  RTL reads 0 at every K, so the K = 0 points fail first. Also: a rise reaches IRR in the same clock with and without
  the stage; a mask during the hold drops the slave's INT at once (MKS); master inputs unchanged (WDV, `late=0`).
- `tb_pc9821_irq_poll_race` in the LATEW shape: the own-vector share per K against kit 15's CF table and `LXO_K`, and
  the 0x0F share at 0 within the hold (no INTA added).

**Done when:** the owner picks among (A), (D) and (E) above. Whichever is built ships with fail-first benches from
the D3/D4 captures and a clean `tools/mister/mister_regress.py --go`.
