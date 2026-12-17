# XE10N /IDEK misdirected DOS writes on the Xe10's boot CF.

- Status: **CAPTURE-PENDING**
- Theme: storage

In the XAUTO run on the Xe10 the DOS writes of `IDEK.TXT` after `/IDEK`'s SHAPE rows (the data port
read as `rep insw`, `in ax` x256 and `in al` x512, 8 trials each; `sec_idek.inc` `nk_shape_row`)
went astray. In `docs/probes/XAUTO-XE10-IDEK.TXT` (10,092 bytes) bytes 3,820-4,095 repeat bytes
2,796-3,071, 4,096-5,119 are NUL, and from 5,120 the text is whole again: two 1,024-byte DOS sectors
of the file (NEC DOS 6.2, FAT12, data area from LBA 346 in 512-byte units, CHS 8x17). Another
step's file on the same volume held, in one DOS sector, the directory sector as written at the
commit after `ROW IDEK MULT port=064E`. The lost rows (ABT_B0's result, ABT_00, `F8SN`, `RLAT_*`,
`SHAPE_INSW`/`INW`, most of `SHAPE_INB`) are in no capture. The filesystem checks clean, and every later
write landed correctly. **Probe side:** every `nk_mark` while the device is as found (`nk_dirty` 0)
restores
IRQ 9, reselects the as-found 0x0432 bank (`nk_bankoff`), writes and commits the buffer
(`row_mark`, `out_flush`: INT 21h AH=40h, then 68h) and goes back (`nk_bankon`, `irq9_mask`);
between the `ABT_B0` mark (file offset 3,793) and the `MULT` mark that is about ten flushes, so
the lost data was in several of them, not one; `OUTBUF_HARD` (0xFF0 bytes) would also flush with
the bank switched, but this buffer never reached it. What the capture does NOT show: which
access leaves the card in the state, where the data sectors went, or whether the BIOS or the card is
at fault. Candidate causes, none established:
the `in al` x512 reads of 0x0640 (the row is whole on the Xe10:
`st=50 err=00 blk=1 drq0=14 xfer=92 end=108 irq=- irqs=0`, no `to=`, so 512 byte reads complete
a sector; the `ck`/`ck_ref` fields that say what they returned are in the lost bytes), the read
at the last LBA, the `F8` and `B0`/`00` aborts, or the sector-buffer state left by any of them;
a changed CHS translation (IDENTIFY words 54-58) or multiple count (word 59) under the BIOS's
CHS writes; the probe's own bank/IRQ switching. **Core now:** `pc9821_ata.sv` advances the
sector buffer only on a read of 0x0641 (`if (io_rd && io_addr == 16'h0641 && status_reg[3] ...`)
and answers 0x0640 with the current low byte (`16'h0640: io_dout = ...pio_word[7:0]`), so 512
`in al` reads of 0x0640 never finish the sector and SHAPE_INB times out, where the Xe10
completes it; NP2kai maps only 16-bit reads of 0x0640 (`io/iocore.c:758-762`, `ideio_r16`,
`cbus/ideio.c:1584`). Software: none known (BIOS and drivers use word transfers; nothing in the
tree reads the data port bytewise). **Test (Xe10, attended, a scratch CF that is a copy of the
boot CF, `CHKDSK` clean first):** add `/IDEKW` to XE10N beside `/IDEK` (same engine, `nk_*`):
(1) snapshot the DOS area, LBA 0 to the partition end (79,696 in the capture), as a CRC-16 per
32 sectors read by READ SECTORS, re-reading a changed group per sector; (2) per case run the
access with the bank and IRQ switching `/IDEK` uses, then with the device as found append a
2,600-byte pattern file (a distinct tag per 512 bytes) in four 650-byte pieces, each followed by
AH=68h, the cadence of the lost rows; (3) snapshot again; expected changes are only the
directory sector, the FAT sectors and the file's clusters (from the FAT chain); every other
changed sector is a stray, recorded with its LBA, first 16 bytes and CRC and matched against the
pattern, the directory and the FAT to name what landed there; read the file back through DOS and
by LBA; (4) also record, before and after each flush, IDENTIFY words 54-58 and 59,
0x0642-0x064E, 0x0432, 0x064C, 0x074C, 0x0433 and the slave IMR. Cases, each 3 times, the CF
re-copied after any stray: C0 no access (control); C1 8 READ SECTORS at LBA 1000 by `rep insw`;
C2 by `in ax` x256; C3 by `in al` x512 with `ck`/`ck_ref` kept; C4 C1, C2, C3 in order; C5 the
four `RLAT_*` rows; C6 `ABT_E4`, `ABT_B0`, `ABT_00` and `F8SN`; C7 the whole replay from the
`ABT_B0` mark to the `MULT` mark with each original flush; C8 full `/IDEK` on the scratch CF
(the original run). Meaning: strays in C3 or C4 only: byte reads at 0x0640 leave the card's
sector pointer wrong, and the core's bytewise 0x0640 read is also wrong (fix per `ck`, bench in
`tb_pc9821_ata_datapath`: 512 `in al` reads end the sector with the captured bytes, FAIL first
on the unmodified RTL); strays after C1/C2 or every read: any PIO read leaves it, compare the
word-54-59 and task-file columns; strays in C0: the cadence or DOS, not the card, so `/IDEK`
stays attended and no core change; strays only in C6/C7/C8: find the command by halving C6/C7;
none in C0-C8 over 3 runs each: not reproducible, so the item closes with `/IDEK` attended.
The committed `/IDEK` data checks compare word sums of LBA 1000, which reads all zero on the boot CF
(`ck=0000 ck_ref=0000`), so they cannot show a misdirected sector; the probe now takes the CRC-16 of
a non-blank reference sector (`I IDEK ref`, `todo/probe-corrections/xauto-split-steps.md` (e)).
**Done when:** the C0-C8 table is in `docs/probes/` (raw, with the stray LBAs), the access (or
its absence) is named, `/IDEK` is either changed to avoid it and returned to XAUTO or documented
as attended, the lost `F8SN`, `RLAT_*` and `SHAPE_*` rows exist in a capture
(`todo/storage/ata-status-answers.md` (c) needs
`F8SN`), and, if the byte-read answer differs from the core's, the bench above exists; and
the core's run of the same `/IDEK` binary is committed under `docs/probes/core/` and compared
row by row. No core run of `XE10N /IDEK` is committed, which is how the READ BUFFER answer
(now followed, `tb_pc9821_ata_ideki`) and the DIAGNOSTIC device/head
(`todo/capture-pending/ata-execute-diagnostic.md`) went unnoticed; the core run needs no
scratch CF and can be taken first.
