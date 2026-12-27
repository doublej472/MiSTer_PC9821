# IDE read-back with an absent device: drive/head after an SRST, and bank 1's task file.

- Status: **CAPTURE-PENDING**
- Theme: storage

- **(a) Drive/head after SRST.** The core keeps bits 7:4, as NP2kai's drvreset, so device 1 or LBA stays
  selected; ATA's reset signature selects device 0. EXECUTE DEVICE DIAGNOSTIC writes 00, as measured
  (`docs/probes/XAUTO-XE10-IDEK.TXT`, DIAG `regs=01010100000050`). `tb_pc9821_ata_conform`
  (`srst_clears_head_select`) pins NP2kai's A0. No Xe10 row reads 0x064C after an SRST.
- **(b) The CD's bank.** Settled: with device 1 selected, 0x0640-0x064E read 0E and 0x074C and 0x074E read 0F
  (`docs/probes/KIT13-XE10-IDE6402.TXT:22`); with device 0, a 0x0644 write leaves the interrupt reason and
  0x074E reads 02 (`:23`, `docs/probes/KIT1-XE10-IDEPROBE.TXT:23`). `tb_pc9821_atapi` C1 asserts them. The CD's
  drive/head at power-up and 0x074E with a head other than 0 are unmeasured.

Affected: a driver that resets with device 1 selected and polls without writing 0x064C again (a Linux/98 or
ESDI_506 retry); none known to break.

**Xe10 test** (core first): (a) with the SRST row of `todo/storage/ata-status-answers.md`: 0x064C <- F7, set
and clear SRST, read 0x064C, 0x064E and 0x0642, then write A0 and read again.

**Done when:** the (a) rows are committed and followed, with fail-first rows in `tb_pc9821_ata_conform`.
