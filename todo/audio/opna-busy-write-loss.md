# OPNA BUSY, write loss and the 0x188 read details.

- Status: **CAPTURE-PENDING**
- Theme: audio

**CAPTURE-PENDING** (the read details).
The BUSY rule, the write loss during BUSY and the timer-at-write rule are measured and settled
(`docs/dev/pc9821-port-status.md`, "OPNA BUSY, write loss and the timers"). The +0 status bits 6:2
are those of the last byte read through 0x18A, 0x18C or 0x18E (any read the board answers; a
closed 0x18C/0x18E read leaves them): `docs/probes/KIT2-XE10-OPNA4.TXT` RD29_O then S3A,
`docs/probes/XE10T-XE10-OPNA2.TXT` B2B_SSG and IDC (extension closed and open), and
`XAUTO2-XE10-OPNIRQ1.TXT`/`-OPNIRQ2.TXT` for bits 3:2; the core follows it (`pc9821_opna.sv`
`xs_bus`, its +0 read `{wrq_busy, xs_bus, op_dout[1:0]}`; `tb_pc9821_opna_st188`,
`tb_pc9821_opna_kit1`, `tb_pc9821_opna_opnirq`). **Open:** whether a closed 0x18A read that
the board answers FF latches 7C into bits 6:2 or leaves them, and the as-found +2 read;
`docs/dev/known-differences.md` lists the remaining read-back details
meanwhile. BUSY: every data write is busy for about 25 us on the machine, so what the trials
call a short tail is the latency before BUSY rises (point (3) below); the core's never-busy idle
queue is a leniency for the owner (`docs/dev/trade-candidates.md`).
- Machine facts. Bit 5 reads set at +0 in `X IDC st=27` (`XE10T-XE10-OPNA2.TXT:28-29`, ext
  closed and open alike, after the SSG 0x0B writes; the as-found `ID st=03` just before has it
  clear), B2B_SSG `st=A3/A7/A5/A9` (`:421-427`), B2B_TMR i=0,1 `st=29` (`:429-430`; i=2.. read
  `01`, so it is transient) and kit 2's `S3A_A0 st188=29` (`KIT2-XE10-OPNA4.TXT:168`) beside
  `st18C=09` read in the same step (bit 5 at +0 only); the core reads `st=03` in
  `IDC` (`XE10T-CORE-opnasafe-OPNA2.TXT:28`). Bits 6 and 4 are set too: the kit-1 YM29 run's
  handler read `st_isr=7C` (`docs/probes/KIT1-XE10-YM29.TXT:14` `st_isr=7C`), the OR of its +0
  reads (`tools/hwprobe/ym29/ym29.s:746-747` `or      [isr_st], al`), so bits 6-2 were all seen
  at +0 there, in the lost-interrupt state `todo/audio/ym2608-read-map.md` chases (one cause may
  explain both). Nothing
  records which write or select turns bit 5 on at +0.
- References. The YM2608 die (YM2608-LLE `fmopna_impl.c:5656-5704`) answers the +0 read
  (`read0`) with only BUSY, timer B, timer A, and the +4 read (`read2`) with those plus EOS (bit
  2), BRDY (bit 3), ZERO (bit 4) and `ad_start_l[0]` (bit 5, ADPCM-B started/playing); bit 6 is
  never driven. ymfm names them `STATUS_ADPCM_B_EOS/BRDY/ZERO/PLAYING` = 0x04/0x08/0x10/0x20
  (`ymfm_opn.h:493-496`) and returns only A/B/BUSY from
  `ym2608::read_status` (`ymfm_opn.cpp:1040-1046`). NP2kai returns `s.status` at +0
  (`board86.c:54-58`). So +0 bits 5:2 on the machine come from the -86 board's merge of the +4
  status, not from the chip's +0 read.
- Bit 5 as ADPCM-B "playing": the machine's `0x18C` reads in `ADPCMB2-XE10.TXT` (`R` rows)
  carry 0x20 while a feed plays (`R 21..24`, `31..34`, `41..44`, 28 rows each), which +0 then
  shows after such a read (the bits 6:2 rule above).
- As-found +2. The machine reads 00 on a fresh boot (`docs/probes/KIT1-XE10-OPNA.TXT:8`, two
  reads, and `XE10T-XE10-OPNA2.TXT:27` `d=00`); the core reads 0F (`opnasafe` `d=0F`) because
  the boot path's select/data writes are in its shadow. SSG register 7 as found reads 00 on the
  machine (`KIT1-XE10-OPNA.TXT:16`), against the references' reset seed BF. Also not modelled,
  by choice: the die's select synchronizer (a data write under about 1.5 us after its select
  becomes the address) and its pending level/key word, dropped by ANY select within one 9 us
  turn (XE10T `/OPNA3`, YM2608-LLE; `docs/dev/pc9821-port-status.md` "Write timing at the YM2608"):
  the queue's 27 us rhythm drain keeps every write a BUSY-honouring driver makes, and only
  out-of-spec sequences differ. The LLE-predicted `/OPNA3` follow-ups (a timer-B select race
  read on the PIT; the 0x18-data to 0x19-select gap swept 1-16 us) would pin it. **Affected
  software:** none known (a driver that reads +0 for anything but BUSY and the timer flags, or
  that depends on the as-found +2, has not been found; the sound is unaffected). **Xe10 test
  (new opt-in section `STAT` in XE10T, modelled on `tools/hwprobe/xe10t/sec_opna2.inc`, with a
  `ROW`/`X` format; no `/OPNA2` section exists for this yet):** run from a freshly booted DOS
  prompt, 86 board at 0x188, the built-in YM2203 off, noting the BIOS setting in the run notes.
  (1) Cold reads before any write, every access `in` only, each twice with a PIT stamp: +2, +0,
  +4, +6 with 0xA460 bit 0 clear (as `KIT1` OPNA), then the same with it set; this repeats the
  as-found +2 and adds +4/+6 on a fresh boot. (2) Echo pairs, extension open: for each state S
  below, read +4 then +0, +0 then +4, and +4,+4,+0 (three orders), 8 repeats: S0 after a 0x100
  <- 01 reset and 0x110 <- 1C; S1 timer A running (0x24/0x25 <- 3FF, 0x27 <- 15) with its flag
  set; S2 ADPCM-B playing (the `adpcmb2` TIMED feed: 0x100 <- A0 after the level and limit
  setup); S3 the same after playback ended (EOS set); S4 after 0x110 <- 80 (EOS reset) and 0x29
  <- 1F then 00. (3) A select sweep: writing selects 0x00, 0x07, 0x0B, 0x10, 0x20, 0xFF to +0
  and reading +0 (bit-5 trigger: `IDC` showed it after those selects/writes), recording the
  reads 0, 1, 2 us and 100 us after. Record per read the byte, the PIT stamp and the preceding
  access. Outcomes: +0 bit 5 equals the prior +4 bit 5 in every pair, any order -> the echo rule
  extends to bits 5:2 (the core latches `op_dout[5:2]`, or the ZERO flag's bit 4 if S-states
  show it); +0 bit 5 set with no prior +4 read -> it is the chip's own ADPCM-B started state
  merged at +0 (the core drives `{wrq_busy, 1'b0, playing, ...}` from the ADPCM-B core instead);
  bit 6 or bit 4 set (as YM29's 7C) -> a rule of its own, named by the state that sets it; +2 at
  power-up
  00 on repeat cold boots -> the core's shadow reset must seed 00 (and SSG 7 as found 00) rather
  than the boot path's 0F.
The probe review re-derives three points from rows already committed. (1) The 0x188 bits 6:2
rule (now the core's, above): `S3A_A0 st188=29` comes from
RD29_O's 0x18A read of 0x29 (`docs/probes/KIT2-XE10-OPNA4.TXT:168` `X OPNA4 S3A_A0 seen=1
st188=29`), and every OPNA2 B2B_SSG status equals 0x80 | (the previous read & 0x7C) | flags; the
STAT capture shrinks to a confirmation row (a closed 0x18A FF read, then 0x188; an open 0x18E
read of a non-08 select, then 0x188), and the opna4 decoder compares `st188 & 0x7C` with the
previous data read. (2) BUSY_ADPCMB00 was captured with 0xA460 = 40, the extension closed
(the probe never writes 0xA460; `KIT2-XE10-OPNA4.TXT:25` `a460=40`), so it is a dropped-write
row like the rhythm row, and `tb_pc9821_opna_busy` replays it so; ADPCM-B BUSY comes from
`docs/probes/XE10T-XE10-OPNA2.TXT:383` `T OPNA2 BUSY_ADB100` (extension open). (3) The BUSY trials
stop at the first clear read,
which lands a few us after the data write, before BUSY rises: in OPNA3's B2B rows 149 of the 150
writes whose own wait read `polls=1` are followed by a write that waits 17-19 polls, so every
data write is busy for about 25 us and "polls=1" does not mean "not busy"
(`docs/dev/pc9821-port-status.md` and `tb_pc9821_opna_wrq` state the rule otherwise). The core's
never-busy idle queue then is a leniency, raised as a trade row for the maintainer, not decided
here; the decoder labels the field "BUSY visible at the first read", and the BUSY trials keep
reading +0 for a fixed window after the first clear read in the next capture.
**Done when:** the STAT capture is in `docs/probes/` (and the core's
  run of the same binary in `docs/probes/core/`), the rule it shows is implemented with
  fail-first rows in `tb_pc9821_opna_opnirq` / `tb_pc9821_opna_kit1` whose expected bytes are
  the capture's, the first +2 read after power-up is 00 where the capture says so, and the Known
  issues line in `docs/user/troubleshooting.md` is trimmed to what remains; or the owner accepts
  the Known issues line as final.
