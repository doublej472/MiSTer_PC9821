# XE10N /IDEK misdirected DOS writes on the Xe10's boot CF.

- Status: **CAPTURE-PENDING**
- Theme: storage

During `/IDEK`'s run on the Xe10 some DOS writes of `IDEK.TXT` went astray. In
`docs/probes/XAUTO-XE10-IDEK.TXT` bytes 3,820-4,095 repeat bytes 2,796-3,071, and 4,096-5,119 are NUL. Another
file on the volume held a copy of a directory sector. Lost rows: the result of ABT_B0, ABT_00, `F8SN`,
`RLAT_*`, `SHAPE_INSW`, `SHAPE_INW` and most of `SHAPE_INB`. The file system checks clean, and later writes
were right. The volume is NEC DOS 6.2, FAT12, data from LBA 346, CHS 8x17.

About ten flushes fell between the `ABT_B0` and `MULT` marks, each with the bank and IRQ switched back. **Not
established:** which access causes it. Candidates: the 512 `in al` reads of 0x0640, the read at the last LBA,
the F8, B0 or 00 aborts, a changed CHS translation or multiple count, or the probe's own switching.

**A related core difference:** 512 `in al` reads of 0x0640 complete a sector on the Xe10
(`st=50 err=00 blk=1 drq0=14 xfer=92 end=108`). The core advances only on 0x0641, so the row times out. NP2kai
maps only word reads (`io/iocore.c:758-762`). Software: none known.

**Core run:** none of `XE10N /IDEK` is committed. It needs no scratch CF; take it first.

**Xe10 test** (attended, on a scratch copy of the boot CF, `CHKDSK` clean): a section `/IDEKW` beside `/IDEK`.

1. CRC-16 per 32 sectors from LBA 0 to the partition's end (79,696).
2. Run one case with `/IDEK`'s switching, then append a 2,600-byte tagged file in four 650-byte pieces, each
   followed by AH=68h.
3. CRC again. Any changed sector outside the directory, the FAT and the file is a stray: log its LBA, first 16
   bytes and CRC. Read the file back through DOS and by LBA.
4. Around each flush log IDENTIFY words 54-59, 0x0642-0x064E, 0x0432, 0x064C, 0x074C, 0x0433 and the slave
   IMR.

Cases, three times each, the CF copied again after a stray: C0 none; C1 8 READ SECTORS at LBA 1000 by
`rep insw`; C2 by `in ax`; C3 by `in al` with `ck` and `ck_ref`; C4 all three; C5 `RLAT_*`; C6 `ABT_E4`,
`ABT_B0`, `ABT_00`, `F8SN`; C7 the replay from the `ABT_B0` to the `MULT` mark with its flushes; C8 the full
`/IDEK`.

C3 or C4 only: byte reads upset the card. C1 or C2: any PIO read does. C0: the write pattern or DOS. Only
C6-C8: halve them. None in three runs: not reproducible, and `/IDEK` stays attended.

**Done when:** the table is committed and the cause named or shown not to recur; `/IDEK` avoids it or is
documented as attended; the lost rows and the core's run are captured (`F8SN` for
`todo/storage/ata-status-answers.md` (a)); and, if byte reads end a sector, `tb_pc9821_ata_datapath` asserts
it, fail-first.
