# EXECUTE DEVICE DIAGNOSTIC (0x90): device 1 and the ATAPI model.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

Device 0 on the ATA path is measured and followed: the Xe10 answers 0x90 with st=50 err=01 and the
task file `regs=01010100000050` (`docs/probes/XAUTO-XE10-IDEK.TXT:48` `X IDEK DIAG st=50 err=01`), and
raises INTRQ with nIEN clear (`docs/probes/XUNI-XE10-IDEKI.TXT` DG_0I, `ent=1`) but not with nIEN set
(DG_1I, `ent=0`), as `pc9821_ata.sv` does (`tb_pc9821_ata_ideki` DIAG,
`tb_pc9821_ata_conform.sv:397` `check_machine("diagnostic_irq", {15'b0, irq}, 16'd1);`).

**Open: device 1 and the ATAPI model.** `pc9821_ata.sv` also accepts 0x90 with device 1 selected
(`slave_ignores = drive_head[4] && (cmd != 8'h90)`) and raises the interrupt, while
`pc9821_atapi.sv` raises none
(`8'h90: begin   // EXECUTE DEVICE DIAGNOSTIC: drvreset, ERROR 0x01, no interrupt`), as NP2kai's
`ideio_o64e` returns after the resets with no `setintr` (`cbus/ideio.c:814-835`). No capture records
INTRQ for either. `tb_pc9821_ata_linux_probe` L4 asserts the interrupt with device 1 selected on
ATA-3 alone (its ERROR 0x0E is the machine's: `docs/probes/XAUTO-XE10-IDEK.TXT` UNIT1). ATA-3 rev 6
says the DEV bit is ignored by the command
(https://www.pjrc.com/docs/specs/disk/ata3r6_8.html). Software that depends on it: none known (the
BIOS and NP2kai-era drivers poll status after 0x90).

**Open: the BSY time, not modelled.** In each group of the capture (DG_0M, DG_0I, DG_0S) the first
trial holds BSY (0x064E D0) for about 208 polls (`seq=0D0@5,250@214`) and the next two for 3-15; the
core answers in 1-3. The length follows state the rows do not separate (the first diagnostic after
the group's setup), so a constant would be wrong for one of the two.

**Xe10 test.** `/IDEKI` (`tools/hwprobe/xe10t/sec_idekirq.inc`) has the DG kind for device byte A0.
Add a kind with device byte B0 and the same command to the ATAPI drive's bank (both read-only on the
media), each in the section's modes M, I and S with nIEN 0 and 1, the tag in `xe10t_decode.py`'s
`IDEKI_TAG` with a synthetic-row selftest; and time BSY in ARTIC ticks for the first and for a
repeated diagnostic after a known idle period. Same binary on the core. An interrupt on the ATAPI
drive means `pc9821_atapi.sv` raises it when nIEN is clear (NP2kai cited as the divergence); none
with device 1 selected means `pc9821_ata.sv` drops it there and L4 changes.

**Done when:** the rows are committed under `docs/probes/`, both models follow them with a fail-first
check whose expected values quote the capture, and L4 cites the capture.
