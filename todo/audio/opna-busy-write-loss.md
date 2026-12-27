# OPNA: what a 0x188 read shows in bits 6-2, and the as-found 0x18A read.

- Status: **CAPTURE-PENDING**
- Theme: audio

Settled: the BUSY rule, the write loss during BUSY and the timers (`docs/dev/pc9821-port-status.md`, "OPNA
BUSY, write loss and the timers"). Bits 6-2 of 0x188, and bit 6 of 0x18C, are those of the last byte read
through 0x18A, 0x18C or 0x18E, except a closed 0x18A read the board answers FF (selects 10-1F, 22, 29, B4-B7),
which leaves them; SSG 0E and 0F's FF does set them. The core follows that (`xs_bus`; `tb_pc9821_opna_st188`,
from `docs/probes/LNX-XE10-SND-BUSYBITS-decode.txt`). They come from the -86 board: the die's own +0 read has
only BUSY and the timer flags (YM2608-LLE `fmopna_impl.c:5656-5704`; ymfm the same).

Open:

2. The first 0x18A read after power-on: 00 on the Xe10
   (`docs/probes/KIT1-XE10-OPNA.TXT:8`, `docs/probes/XE10T-XE10-OPNA2.TXT:27`, and again from Linux after a
   cold power-on: `docs/probes/LNX-XE10-SND-ASFOUND-decode.txt` FIRST18A), 0F on the core, because the boot
   path's writes are in its shadow. SSG register 7 as found also reads 00
   (`docs/probes/KIT1-XE10-OPNA.TXT:16`; ASFOUND SELECT `r07=00`). The capture repeats, so the core follows.
3. The handler status `st_isr=7C` of the kit-1 run (`docs/probes/KIT1-XE10-YM29.TXT:14`), which may share its
   cause with `todo/audio/ym2608-read-map.md`.
4. BUSY starts a few us after a data write. Every data write is then busy for about 25 us: in the OPNA3 B2B
   rows, 149 of the 150 writes whose own wait read `polls=1` are followed by one that waits 17-19 polls. A
   trial that stops at the first clear read misses this, and `docs/dev/pc9821-port-status.md` and
   `tb_pc9821_opna_wrq` state the rule otherwise. The core's idle queue never reads busy. That is a leniency
   to raise as a trade row, not to change here. The Linux `busybits` rows disagree: BSY and B2B read 0x188
   400 times, about 1.7 us apart, from the first read after a data write, and ADDR reads it 100 times, about
   2.1 us apart, after an address write alone; none of the 40 trials (16 BSY, 16 B2B, 8 ADDR) sees BUSY
   (`docs/probes/LNX-XE10-SND-BUSYBITS-decode.txt` `changes=0:08`, `us_per_read_med=1.725` and `2.083`). The script does not set the prescaler
   (0x2D-0x2F). Run first after a cold power-on and `asfound`, with the prescaler as the BIOS left it, BSY,
   B2B and ADDR again never see BUSY (`docs/probes/LNX-XE10-SND-BUSYBITS-decode.txt`); a run with the
   prescaler written first is still to do.
5. Bit 6 of 0x18C does not always hold. After an 0x18E read of FF, 0x18C read twice gave 48,48 in a warm
   session and 48,08 after a cold power-on (`docs/probes/LNX-XE10-SND-BUSYBITS-decode.txt` EXR `xsel=08`; the
   earlier take is `git show c5ae008c0:docs/probes/LNX-XE10-SND-BUSYBITS-decode.txt`). The core holds 48, the
   rule every other 0x18C read of both takes fits, and `tb_pc9821_opna_st188` accepts either value at that one
   read. More takes with the reads spaced in time decide whether the bit decays.

Not modelled by choice: the die's select synchronizer (a data write under about 1.5 us after its select
becomes the address), and a pending level or key word dropped by a select within one 9 us turn. Only sequences
outside the chip's timing differ. Affected software: none known.

**Xe10 test:** a `STAT` section in XE10T, modelled on `sec_opna2.inc`, core first, from a fresh boot with the
built-in YM2203 off:

- before any write, read +2, +0, +4, +6 twice with PIT stamps, with 0xA460 bit 0 clear, then set;
- BUSY trials that keep reading +0 for a fixed window after the first clear read.

**Linux test:** `asfound` (point 2, first after a power-on) and `busybits` (point 4), both silent, in `tools/xe10/snd86/scripts/` ([`docs/dev/xe10-linux.md`](../../docs/dev/xe10-linux.md#sound-board-rows-snd86)).

**Done when:** the captures are committed; rows with the captured bytes are in `tb_pc9821_opna_st188`, `tb_pc9821_opna_opnirq` or
`tb_pc9821_opna_kit1`, failing first where the core differs; the first 0x18A read is 00 if the capture repeats
it; and `docs/dev/known-differences.md` lists only what remains.
