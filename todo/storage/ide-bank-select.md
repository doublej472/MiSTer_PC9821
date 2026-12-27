# IDE bank-select `0x0432`: what the measured rows leave open.

- Status: **CAPTURE-PENDING**
- Theme: storage

**Measured and followed:** writes of 00/01/02/03/2A/80 read back 00/01/00/01/22/00
(`docs/probes/KIT1-XE10-IDE1.TXT`), and 04/06/07/10/20/22/23/40 read 00/00/01/10/20/22/23/FF
(`docs/probes/KIT2-XE10-IDE2.TXT:4-18`). With bit 2 set, 0x0642-0x064E, 0x074C and 0x074E read that byte,
while the data port stays with the bank's device (`tb_pc9821_readback_ata`, `tb_pc9821_atapi_b2_data`). 0x0433
bit 0 is bank 0's interrupt, gated by nIEN. NP2kai and qemu-pc98 model none of the bit-2 state.

**Open:**

- **(a)** In the bit-2 state, do a write, the 0x064E acknowledge and the data port reach the device? The core
  lets writes and the data port through and does not acknowledge.
- **(b)** Banks 02 and 03: only 0x064E (00/04) and 0x074E (00/04) are measured; not modelled.
- **(c)** 23 read bank 0's registers although bit 0 is set. Either bits 5 and 1 override bit 0, or the empty
  bank 1 answered alike.
- **(d)** 0x0433 bit 1 (bank 1's interrupt) was never seen, because that machine had no ready device there
  (`ran=0`). With the CDU76E-NE on bank 1 and its INTRQ up, 0x0433 bit 0 read 0 before every `LAID_K` withdraw
  (`docs/probes/D3C-XE10-LTA.TXT:66`-`:80`, `early=32`); the core read it set (`early=0`,
  `docs/probes/core/D3C-CORE-rc17-s5-LTA.TXT:62`-`:76`). Bit 1 was not sampled.

Affected: NECCDD.SYS and NECCD.SYS use 07 only briefly, then 01; Windows 95's driver reads 0x0433. None is
known to use 02, 03, 21 or 23.

**Xe10 test** (extend `/IDE2`, `ide2_mode` in `tools/hwprobe/xe10cfg/xe10cfg_ext.inc`; the two-disk setup of
`todo/capture-pending/ide-second-disk.md`; core first; IF = 0, IRQ9 masked, 0x0432 and 0x064C restored):

1. Explain why `IDE2C w=01` did not run in kit 2 although kit 1 read st=50.
2. (b) The full task file, 0x074C, 0x074E and 0x0433 at 02 and 03.
3. (c) A different marker in 0x0646 on each bank; read it at 00, 01, 20, 21, 22, 23, 03, 02.
4. (a) At 07 write a marker to 0x0646 and read it at 01 and 00. IDENTIFY at 01, read two words at 07, the
   other 254 at 01: does word 2 follow? CHECK POWER MODE at 01 with nIEN clear, read 0x064E at 07, then 0x0433
   at 01: is bit 1 still set?
5. (d) 0x0433 at 01 and 00 while a bank-1 command pends.

**Done when:** the rows are captured on both sides and followed, with fail-first rows in
`tb_pc9821_readback_ata` and `tb_pc9821_atapi_b2_data`; and on a card NECCDD.SYS finds the CD and Windows 95's
disk driver works.
