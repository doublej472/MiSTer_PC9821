# IDE read-back with an absent device: drive/head after an SRST, and bank 1's task file.

- Status: **CAPTURE-PENDING**
- Theme: storage

(a) The SRST clear edge keeps Device/Head bits 7:4
(`pc9821_ata.sv:1058-1059` `drive_head[3:0] <= 4'd0;`, after NP2kai's drvreset, which keeps a
separate `dr`), while EXECUTE DEVICE DIAGNOSTIC writes 00 (`pc9821_ata.sv:708` `drive_head    <= 8'h00;`,
from the Xe10's CF: `docs/probes/XAUTO-XE10-IDEK.TXT` DIAG `regs=01010100000050`), and
`tb_pc9821_ata_conform.sv:370` `check("srst_clears_head_select", value, 8'hA0)` pins NP2kai.
With device 1 or LBA selected before an SRST, device 1 stays selected after it, where ATA's
reset signature leaves device 0; the guest cannot read DEV back, because 0x064C reads 0E with
device 1 selected (`pc9821_ata.sv:460` `16'h064C: io_dout = slave_sel ? 8'h0E : drive_head;`).
No Xe10 row reads 0x064C after an SRST, and `todo/storage/ata-status-answers.md` (e)'s planned SRST row reads only status.
(b) Bank 1 with DEV = 1 follows the IDE640 row
(`docs/probes/XAUTO2-XE10-IDE640.TXT:7` `IDE bank=01 dh=B0 r640=0E r641=FF FF r64E=0E r64C=0E`;
`tb_pc9821_atapi` C1). Unmeasured there: 0x0642-0x064A, which return the CD's own registers,
0x074C (00, ATA-3's absent-device STATUS) and 0x074E (pc9821_ata's answer). Bank 0's absent
device reads 0E at 0x0642-0x064C but STATUS 00
(`docs/probes/XAUTO2-XE10-IDE640.TXT:4` `IDE bank=00 dh=B0 r640=06 r641=FF FF r64E=00 r64C=0E`),
so bank 0's answers cannot stand for bank 1's. The CD's drive/head at power-up (00 in
`pc9821_atapi.sv`'s reset) is unmeasured too: the bank-1 row with no write
(`docs/probes/XAUTO2-XE10-IDE640.TXT:5` `IDE bank=01 dh=-- r640=A0 r641=FF FF r64E=50 r64C=A0`)
was read after the BIOS had selected the drive. Affected: a driver that SRSTs with device 1 or
LBA selected and polls without rewriting 0x064C (a Linux/98 or Windows 95 ESDI_506 retry), and
a slave probe on the CD's bank; none known to break. **Xe10 test:** (a) with `todo/storage/ata-status-answers.md` (e)'s
SRST row (`tools/hwprobe/xe10t/sec_idek.inc`): write 0x064C = F7, set and clear SRST, read
0x064C, 0x064E and 0x0642 with no other write between, then write A0 and read them again. (b)
an IDE640 extension (`tools/hwprobe/ide640/ide640.s`): bank 1, 0x064C = B0, 0x0644 = 55 and
0x0646 = AA, then read 0x0642-0x064E, 0x074C and 0x074E; the same with 0x064C = A0. The same
binaries on the core first. **Done when:** the rows are committed and the SRST edge and the
CD's absent-device answers follow them, with fail-first rows in `tb_pc9821_ata_conform`
(`srst_clears_head_select`) and `tb_pc9821_atapi` C1 whose expected values are the capture's.
