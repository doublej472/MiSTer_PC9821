# EXECUTE DEVICE DIAGNOSTIC (0x90): device 1 and the ATAPI model.

- Status: **WORK**
- Theme: capture-pending

Device 0 on the ATA path is measured and followed: st=50, err=01
(`docs/probes/XAUTO-XE10-IDEK.TXT:48`, `X IDEK DIAG st=50 err=01`), and INTRQ only with nIEN clear
(`docs/probes/XUNI-XE10-IDEKI.TXT`, DG_0I `ent=1`, DG_1I `ent=0`).

**The interrupt.** Both `pc9821_ata.sv` and `pc9821_atapi.sv` raise it with nIEN clear, whatever the DEV bit, as
ATA-3 says (https://www.pjrc.com/docs/specs/disk/ata3r6_8.html) and kit 14 measured (below); NP2kai raises none on
the ATAPI bank (`cbus/ideio.c:814-835`). Affected software: none known; the BIOS polls.

**Xe10 test** (`/IDEKI`, `sec_idekirq.inc`, core first): the DG kind with device byte B0, and on the ATAPI
drive's bank, each in modes M, I and S with nIEN 0 and 1; the tag in `xe10t_decode.py` with a selftest; BSY
timed in ARTIC ticks for the first and a repeated diagnostic after a known idle time.

**Kit 14 step 37, measured** (`docs/probes/KIT14-XE10-IDEDG.TXT`; core `docs/probes/core/KIT14-CORE-beca58581-s1-IDEDG.TXT`):

- CF bank, device byte B0 (device 1 absent), nIEN 0, mode M (`:28`): INTRQ rises 2 ticks after BSY clears in
  all three trials; nIEN 1 (`:36`) never. Status 50, err 01, sc/sn 01, signature 0000. The core matches
  every field except the time. Settled: the DEV bit is ignored and device 0 interrupts, as ATA-3 says and
  `pc9821_ata.sv` does; L4 can cite `:28`.
- BSY on the CF lasts 206-212 ARTIC ticks (0.67-0.69 ms, 80-83 samples) in EVERY trial, not only the first
  (t=3 follows 500 ms idle). The earlier `/IDEKI` rows held it about 208 polls only in the first trial of a
  group and 3-15 in the next two, so what sets the length is still unknown. The core clears it in 2-3 ticks. Not modelled: it would add a counter and
  guest-visible time to a command the BIOS issues.
- ATAPI bank, device byte A0, nIEN 0, mode M (`:44`): INTRQ rises 2 ticks after BSY clears in all three
  trials; nIEN 1 (`:52`) never. BSY lasts 4178-4187 ticks (13.6 ms). Afterwards status 00, err 01, sc 03,
  sn 01, signature 0002, device/head 00. The core (after NP2kai) raises no interrupt, clears BSY at once and
  shows the ATAPI signature EB14 with device/head A0, sc 01.

**Kit 15 step 18** (`docs/probes/KIT15-XE10-IDEDG2.TXT`): sc 03 / 0002 is the drive's resting state from POST.
With no reset before it (`:28-34`) the diagnostic leaves sc 03, signature 0002 (BSY about 4180 ticks); after a
DEVICE RESET or an SRST (`:36` on) it leaves err 01, sc 01, sn 01, signature EB14, device/head 00 (BSY about
7324 ticks), and INTRQ rises with nIEN 0 only. `pc9821_atapi.sv` now raises the interrupt and clears device/head
on 0x90, 0x08 and SRST, mirrored in the reference model (`tb_pc9821_atapi` C2b). BSY time is not modelled. The
interrupt is guest-visible: a MiSTer run with the CD-ROM is owed.

**Done when:** the MiSTer run boots and reads the CD-ROM with the change, and L4 cites the capture.
