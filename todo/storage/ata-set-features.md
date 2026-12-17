# ATA SET FEATURES subcommands and the power commands E2, E3, E6.

- Status: **UNVERIFIED (INFERRED)**
- Theme: storage

SET FEATURES aborts only subcommand AA (measured: `XAUTO2-XE10-IDEKI.TXT` EF_0M)
and accepts every other one
(`pc9821_ata.sv:722-729` `if (features_reg == 8'hAA) abort_command(4'd6);`), and STANDBY (E2),
IDLE (E3) and SLEEP (E6) fall to the default abort, while E0/E1 complete (the BIOS's IDLE
IMMEDIATE poll). None of these is measured on the Xe10's CF beyond AA, and NP2kai's answers are
its own choice. Affected: Windows 95's ATA driver and power-management utilities, which issue
SET FEATURES 02/82/03/66/CC and the standby commands; none known broken. **Xe10 test:** XE10N
`/IDEK` rows: SET FEATURES with features 02, 03 (with SC = a PIO mode), 55, 66, 82,
AA, BB, CC and an undefined value, and E2, E3, E6 with SC = 0 (no timer), each logging status,
ERROR, the task file and the interrupt; E6 last, followed by a soft reset to wake the card.
**Done when:** the rows are committed and `pc9821_ata.sv` follows them with fail-first cases in
    `tb_pc9821_ata_ideki` (expected answers from the rows), and `tb_pc9821_ata_advertised`'s word
53/64 leg, which issues SET FEATURES with the features register left at 0x00, sends subcommand
0x03 (set transfer mode) with SC = a PIO mode from word 64, so the advertised-PIO claim is
exercised.
