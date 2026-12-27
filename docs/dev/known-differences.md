# Known low-level differences

Details a program could measure where the core differs from a real PC-9821Xe10 (port and register numbers are
hexadecimal). Limits a player can notice are in the
[known issues](../user/troubleshooting.md#known-issues).

- Some unused rows of the user-defined character codes read back fixed values.
- The first read of YM2608 port `18A` after start-up differs.
- An odd last byte written to a full 16-bit PC-9801-86 PCM buffer is stored. On the machine it appears not to reach
  the buffer.
- A PCM buffer that runs empty while playing, or playback started on an empty buffer, stops on the core. The machine
  often plays on from its 32 KiB RAM in laps of 64 KiB.
- Writing to port `BF` changes the floppy interface setting.
- After the last parameter of a SEEK to unit 1 with no diskette, the floppy status reads `12` (CB and the unit's
  busy bit). The machine reads `92`, with RQM too (`docs/probes/XE10FD-XE10-F2A.TXT` NRSEEK).
- A FORMAT in the other density from a D88's (2DD on a 2HD image) answers IC0 NW. The machine formats the track at
  the new density, and a D88 has no per-track density to hold it (`docs/probes/FD2DD-XE10.TXT`).
- The MIDI card is modelled as an MPU-PC98II, which answers every command at once. The Xe10's MPU-PC98 is busy
  for 27 ms after a reset, starts its clock-to-host messages about 70 ms after one, and answers a command in
  42-140 us (`docs/probes/KIT14-XE10-MPU3.TXT`, `docs/probes/KIT15-XE10-MPU4.TXT`).
- A graphics GDC figure with both the arc and the line bit set (FIGS P1 `28` or `38`) is drawn as a line. The
  machine draws the arc (`docs/probes/KIT15-XE10-VECTI.TXT` T28_K, T38_K).
- The planar graphics display walks all four SCROLL partitions in turn (`1-2-3-4-1`, as on the PC-9801 uPD7220 and
  NP2kai's default); PEGC 256-colour packed mode walks partitions 1 and 2 only. The Xe10's uPD72020 walks only
  partitions 1 and 2 in planar mode (`docs/probes/KIT15-XE10-PHOTOS.TXT` GSCR S1-S3), which hides partition 3 and
  wraps the bottom status bar of three-partition games such as Quarth on the real machine as well. Note that
  `TEXTW` parameter RAM bytes `8..15` share storage with SCROLL partitions 3 and 4, so a two-partition program whose
  first two partitions end before the bottom of the screen will also expose those bytes if it writes `TEXTW`.
- Four CPU results of the Xe10's part are not followed (`docs/probes/CPUSUITE-XE10-triage.TXT`, rows 4, 6, 7 and 8
  of `todo/cpu/cpusuite-silicon.md`). On the machine a MOV CR3 can deliver the old tables' page fault for the next
  page's prefetch; after PG is set the rest of the 16-byte line runs untranslated; a 386 gate through a 286 TSS
  leaves ESP bits 31:16 at 9B01, where the core leaves 0; and UMOV's memory forms do not reach normal memory,
  where the core runs them as MOV.
- A store into code the CPU has already prefetched, with no branch between, takes effect at once on the core. The
  Intel486 can run the old bytes (Intel SDM Vol. 3A, "Self-Modifying Code"). First Queen's tile loader patches an
  immediate 20 bytes ahead: the Xe10 draws wrong tiles, the core runs the patched value.

Open items: [`opna-busy-write-loss`](../../todo/audio/opna-busy-write-loss.md),
[`pcm86-status`](../../todo/audio/pcm86-status.md),
[`gdc-figd-gc-endless`](../../todo/video/gdc-figd-gc-endless.md),
[`first-queen-prefetch`](../../todo/cpu/first-queen-prefetch.md),
[`cpusuite-silicon`](../../todo/cpu/cpusuite-silicon.md).
