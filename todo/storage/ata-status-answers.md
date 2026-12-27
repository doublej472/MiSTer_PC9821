# ATA status answers: READ NATIVE MAX, SET MULTIPLE 1, DEVICE RESET, the spec-derived readings and SRST.

- Status: **CAPTURE-PENDING**
- Theme: storage

- **(a) READ NATIVE MAX (0xF8)** answers ST 51, ERROR 04 and sets Sector Count and Number to 01. The capture
  (`docs/probes/XE10Z-XE10.TXT:218-219`) had loaded neither, so the Number may be the BIOS's. The probe's
  `F8SN` row loads SC=5A SN=A5 CL=3C first, but its result was lost (`todo/storage/xe10n-idek.md`). Software:
  none known.
- **(b) SET MULTIPLE (0xC6).** The Xe10's CF accepts 1 and aborts 2-255
  (`docs/probes/XAUTO-XE10-IDEK.TXT:59-68`). The core accepts 1 and NP2kai's 2-128 (`tb_pc9821_ata_multiple`). For
  the maintainer: whether to abort 2-128 as the card does. Not recommended: drivers for hard disks set those, and
  the capture describes that card, not the platform. 0 is unmeasured.
- **(c) DEVICE RESET (0x08) on the CD's bank.** The probe gave up after about 0.1 s with BSY still set
  (`docs/probes/KIT1-XE10-IDEPROBE.TXT:94-95`, `80`, `80`). The core answers 00/01 at once; NP2kai gives ERROR
  81 without device 1 (`cbus/ideio.c:845-858`).
- **(d) From a specification or inferred:** IDENTIFY word 1 clamps at FFFF (the CF reports 1E8A, and word 54 =
  E259, so 16383 is no limit there); a command that reaches LBA 0FFFFFFF is refused; an out-of-range READ
  MULTIPLE or write gives ERROR 04, where only READ SECTORS is measured (IDNF); a READ SECTORS that starts
  inside and runs past the end aborts up front.
- **(e) SRST held after a drained block.** While SRST is held the core reads 00, but if a block was in flight
  the end of the drain sets 50. NP2kai keeps 00 until the clear edge (`cbus/ideio.c:1275-1296`). ATA reads
  BSY. The Xe10 has not been probed. Affected: a driver that polls between the two writes.

**Xe10 test** (attended, a scratch CF, core first):

1. `XE10N /IDEK` for `F8SN`: SN = 01, measured; SN = A5 or SC = 5A, not rewritten.
2. `ideprobe`, section DIAG: after 0x08 on bank 1 poll 0x074C (not 0x064E) with ARTIC times until BSY clears,
   31 s at most; then 0x064E, 0x0642, 0x0644-0x064C, 0x0433 and IRQ9. The same on bank 0 (`51/04` expected).
3. A new `SRST` row beside `F8SN` (IRQ9 masked): idle, then with a READ SECTORS of 8 in flight: 0x074C <- 06,
   read 0x074C, 0x064E and 0x0642-0x064C for 5 ms, 0x074C <- 00, poll and read the task file.
4. `/IDEKI` rows for a run that straddles the last sector, and for READ MULTIPLE and a write out of range.

**Done when:** (a), (c), (d)
and (e) follow the captures with fail-first rows in `tb_pc9821_ata_conform`, `tb_pc9821_atapi` C2,
`tb_pc9821_ata_ideki` and `tb_pc9821_ata_srst_race`; and the word 1 clamp and the LBA refusal cite a source in
`tb_pc9821_ata_idcyl` and `tb_pc9821_ata_range` or go.
