# The 0x0530/0x0531 cells (size cell `0x89`) at a second RAM size.

- Status: **VERIFIED (HW)**
- Theme: capture-pending

VERIFIED (HW) at 32 MiB; CAPTURE-PENDING for a second size. The 0x0530/0x0531 pair is twenty
cells indexed by bits 7 and 3:0 of the 0x0530 latch: at 32 MiB the Xe10 reads 0x79=10, 0xF9=1E,
0x00-0x09 = 10 10 20 20 20 20 7E 7E 10 10, 0x80-0x89 = 0E 1E 1E 1E 1E 1E 00 00 0E 1E and 0xFF=00
(`docs/probes/XUNI-XE10-MEMRW.TXT`), so 0x79 aliases 0x09 and 0xF9 aliases 0x89 (bits 6:4 not
decoded), and 0xF9 = 1E agrees with the earlier `docs/probes/MEMSW-XE10-MEMSW0.TXT:145-146`.

**Core model** (`pc9821_iobus.sv` `msw_cell`, `msw_seed`): the twenty cells, each answering the
32 MiB Xe10's byte until a guest write; the size cell 0x89 answers total MiB minus 2 (the one
measured point; 0x0E at the 16 MiB OSD default), covered by `tb_pc9821_iobus`. The ITF programs
every cell itself: `BANK4@0xF921E` writes 7E to 0x00-0x09 and 00 to 0x80-0x89, the sizing path
writes index/data pairs at `BANK4@0xF8C12`, a warm start restores them from the CG store at
`BANK4@0xFA437`, and `BANK4@0xF8DE4` copies 0x00-0x09 and 0x80-0x89 into that store, so the cells
are a writable register file (base and limit per bank, by the pairing) and the power-up bytes
answer only the reads before the firmware's writes. No reference models the pair: NP2kai has no
0x530/0x531 handler and MAME answers 0 on 0x0530-0x0533 as an unmodelled "SIMM control unit"
(`src/mame/nec/pc9801.cpp:1008`).

**Xe10 test:** the same `/MEMRW` (`tools/hwprobe/probe2`, `sec_memrw`) at a RAM size other than
32 MiB (remove or swap a SIMM; record the BIOS `MEMORY` line): which cells scale with RAM
(0x80/0x88 = 0E and 0x81-0x85/0x89 = 1E may all be limits), and the opt-in `/MEMRW WRITE` marker
test at 0x79/0x09.

**Done when:** the second size is captured and the core's power-up bytes follow it for every
cell that scales, with a fail-first bench.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- reference book, https://www.webtech.co.jp/company/doc/undocumented_mem/io_mem.txt: The ports 0x0530/0x0531 are NOT a memory-switch index/data pair.

The XUNI capture and the ITF's own use agree with it: the pair is a per-bank base/limit register file, not the memory switches.
