# ATA task file after a multi-sector transfer.

- Status: **UNVERIFIED (INFERRED)**
- Theme: storage

After a READ or WRITE of several sectors the core leaves the address one past the last sector, after NP2kai's
`incsec`. The ATA standard leaves it at the last sector moved (from memory, not checked against the text).
Affected: a driver that reads the position back; none known.

**Xe10 test:** an `/IDEKI` row, core first: READ SECTORS of 2 and of 8 from a known LBA and CHS, then the task
file after the last word.

**Done when:** the row is committed and followed, with a fail-first case in `tb_pc9821_ata_ideki`.
