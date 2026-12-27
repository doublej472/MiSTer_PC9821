# Port 0xCC bit 4 (the drive's RDY) in the 640K interface mode.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

After a command the core shows bit 4 = RDY of the addressed drive for one drive poll (1.024 ms), then 0
(`sel_rdy` in `pc9821_fdc.sv`). The BIOS needs the bit: it reads 0xCC right after a SENSE DRIVE STATUS
(BANK7@0x7E67-0x7E7E) and with a clear bit fails every read (BANK7@0x7525-0x7535). Without it 2DD boot disks
(Romancia) do not run at Floppy mode Auto. The window's length, the choice of drive and the motor's part are
inferred:

- the Xe10 reads 64 (bit 4 clear) at the DOS prompt with a disk in drive 0
  (`docs/probes/FDMODE-XE10-FDMF0.TXT`, `docs/probes/FDMODE-XE10-FDMF1.TXT`);
- NP2kai always sets the bit (`io/fdc.c:1152-1166`); MAME gives the ready line of either drive
  (`pc9801.cpp:575-586`); undoc98 (`io_fdd.txt`) calls it the RDY pin, which suggests a level.

**Xe10 test:** `XE10G /M640` (`sec_m640.inc`, image from `mkauto.py --xuni2`), SETUP floppy mode 640K, a disk
in drive 0 only. It sends SENSE DRIVE STATUS per unit and motor state and logs 0xCC for 20 ms. The core's run
is `docs/probes/core/XUNI2-CORE-ccfd6d047s1-M640.TXT` (unit 0 `cc=74:0,64:310`, unit 1 `cc=64:0`). The older
`/FDC2 /M640` never completed the command on the machine (`docs/probes/XUNI-XE10-FDC2M.TXT`, st3=FF).

- 74, then 64 after about 310 ticks for the disk unit, 64 for the empty one: the core is right.
- Bit 4 for the empty unit too: MAME's either-drive rule. Held longer: a level. Different with the motor off:
  add a motor term.
- 64 even right after the command: bit 4 is not RDY, and the BIOS path must be read again.

**The same session also settles:**

- **0x04BE bit 4 and the 0x90/0xCC windows.** The core ties them to 0xBE bit 0 (written), not to bit 3 (the
  SETUP mode, read-only). In every capture the two move together. Add rows: in 640K mode write 0xBE <- 01, in
  1M mode 0xBE <- 00; read 0xBE, 0x04BE, 0x94, 0xCC, 0x90, 0xC8; restore.
- **IRQ10 raised and lowered while masked.** The core keeps the request; for IRQ11 the Xe10 drops it
  (`irq11_taken=0`, `docs/probes/XE10T-XE10-FDC.TXT`). The probe's RST640 row answers it. The core gives
  `irr_pre=10 ... irr_end=14` (`docs/probes/core/XE10T-FDC2-CORE-M640.TXT`).

**Done when:** the rows are committed; `sel_rdy`, `tb_pc9821_fdc_2dd_bank`, the 0x04BE rule and the slave's
withdraw mask follow them, fail-first; and their comments cite the capture.
