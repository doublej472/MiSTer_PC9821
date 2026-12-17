# ATA task file after a multi-sector transfer.

- Status: **UNVERIFIED (INFERRED)**
- Theme: storage

After a READ or
WRITE of several sectors the core leaves the address registers one past the last sector moved
(`pc9821_ata.sv:552` `task automatic advance_taskfile(input [27:0] next_lba);`, stepped after
each sector, after NP2kai's `incsec`), as NP2kai does; ATA leaves them at the last sector
transferred (standard, not
re-fetched here). Affected: a driver that reads the task file back to resume or report a
position; none known. **Xe10 test:** an `/IDEKI` row: READ SECTORS of 2 and of 8 from
a known LBA and CHS, then the task file read back after the last word. **Done when:** the row
is committed and the core's address after the transfer follows it, with a fail-first case in
`tb_pc9821_ata_ideki`.
