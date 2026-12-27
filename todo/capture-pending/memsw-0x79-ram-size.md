# The 0x0530/0x0531 cells (size cell `0x89`) at a second RAM size.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The pair is twenty cells, indexed by bits 7 and 3:0 of the 0x0530 latch. At 32 MiB the Xe10 reads 00-09 =
`10 10 20 20 20 20 7E 7E 10 10`, 80-89 = `0E 1E 1E 1E 1E 1E 00 00 0E 1E`, 79 = 10, F9 = 1E, FF = 00
(`docs/probes/XUNI-XE10-MEMRW.TXT`). undoc98 (`io_mem.txt`) and the ITF's use agree that it is a writable
base/limit register file: the ITF fills it at BANK4@0xF921E and 0xF8C12, and saves it at 0xF8DE4.

The core answers the 32 MiB bytes until the guest writes, except that cell 89 is total MiB minus 2, a rule
from that single point (`pc9821_iobus.sv`, `msw_cell`). NP2kai and MAME model nothing here. Affected: only
reads made before the firmware writes the cells.

**Xe10 test:** probe2 `/MEMRW` with a SIMM removed or swapped, noting the BIOS `MEMORY` line, and the opt-in
`/MEMRW WRITE` marker test at 79/09. Cells 80/88 (0E) and 81-85/89 (1E) may all scale.

**Done when:** the second size is committed and every cell that scales follows it, with a fail-first bench.
