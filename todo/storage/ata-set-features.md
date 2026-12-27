# ATA SET FEATURES subcommands and the power commands E2, E3, E6.

- Status: **UNVERIFIED (INFERRED)**
- Theme: storage

SET FEATURES aborts only subcommand AA, as measured (`docs/probes/XAUTO2-XE10-IDEKI.TXT`, EF_0M), and accepts
every other. STANDBY (E2), IDLE (E3) and SLEEP (E6) abort, while E0 and E1 complete. Nothing else is measured
on the Xe10's CF, and NP2kai's answers are its own choice. Affected: Windows 95's ATA driver and power
utilities, which send 02, 82, 03, 66, CC and the standby commands; none known broken.

**Xe10 test:** XE10N `/IDEK` rows, core first: features 02, 03 (SC = a PIO mode), 55, 66, 82, AA, BB, CC and
an undefined value; then E2, E3 and E6 with SC = 0. Log status, ERROR, the task file and the interrupt. E6
comes last, with a soft reset after it.

**Done when:** the rows are committed and followed with fail-first cases in `tb_pc9821_ata_ideki`, and the
word 53/64 leg of `tb_pc9821_ata_advertised` sends subcommand 03 with a PIO mode (it now sends features 00).
