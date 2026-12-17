# The `0x0461` window above page 9.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

Window 0 is 128 KiB at 0x80000, page
= 0x0461 value, bit 0 not stored (reads back value|1): 0x80000-0x8FFFF names page `sel`,
0x90000-0x9FFFF page `sel+1` (`pc9821_memory_map.sv`
`win0_hi = {1'b0, win0_sel} + cpu_addr_raw[16]`, `d_addr = {7'd0, win0_hi, cpu_addr[15:0]}`),
i.e. physical `page << 16`. **Measured.** Pages 0x00-0x04 and 0x06 are a hole on the real Xe10
and on the core: FFFF over the window while the memory those pages name holds data, a store
through it dropped (pages 00 and 01 stored a marker); page 08 the identity
(`docs/probes/KIT2-XE10-RISKY-461.TXT:5-17` `R461 08 rb=09`, `tools/hwprobe/risky` `/461`; core:
`win0_hole_page = (win0_sel[7:3] == 5'd0)`, `tb_pc9821_win0_out_of_range`). Pages 0x05 and 0x07
have no row: the core's hole covers them by extension. Pages 0x0A-0x7F have only the
single-window rows of `docs/probes/WIN.TXT:146-152` (`PROBE2 /WIN WRITE`, `sweep_window` in
`tools/hwprobe/probe2/probe2.s`: word at window 0 read, 5AA5 stored, read back, then the marker
searched in pages 0-0xF at the identity): 0x0A window reads 0800, stores 5AA5 (RAM, not the VRAM
at 0xA0000; `DMAROUTE-XE10.TXT` cases W1/W2, a DMA lands in the window view only; core
`win0_ram_page`); 0x0C and 0x0E read FFFF, store dropped; 0x10 reads 1234, stores 5AA5; 0x41 and
0x7F read 0000, store 5AA5; DMA at 0x10 lands in the window view and not in 0x9F000
(`DMAROUTE-XE10.TXT` case W3). So 0x10/0x41/0x7F are writable memory, but no row compares the
window with the direct address `page << 16` (the marker search stopped at page 0xF, hence
`p=FF`), so "alias of `page << 16`" is QEMU's model (`pc98-mem.c`, cited by the core comment at
`win0_ram_page`) and not a measurement. NP2kai has no 0x0461 window to compare with. Software
affected: none known above page 0x0A (the ITF and DOS use 0x08/0x0A/0x0E; `SHADOWW.TXT:216`); a
driver using a high page as a bank window would see the difference.
The `/461` rows need a fix before they decide anything above page 9: the probe takes the
window's base as `page << 16` (`tools/hwprobe/risky/risky.s` direct words and marker offset),
though bit 0 is not a stored page bit (`R461 00 rb=01`), so its odd pages compare against the
wrong memory; page 08's "identity" is circular (its direct words are read through the window
itself); and the only core run (`docs/probes/core/KIT2-CORE-RISKY-461.TXT`) predates the hole
model and disagrees with the current core. The fixed binary uses `(rb & ~1) << 16`, reads page
08 against a page moved elsewhere, and runs on the current core before the Xe10.
Page 01's marker went to physical page 00 (bit 0 is not a page bit): RISKY `/461` now uses page
& FE (page 08 is self-referential), so pages 01 and 03 are re-captured.
**Done when:** `RISKY /461`
is extended to pages 0x05, 0x07 and 0x10, 0x20, 0x7E, and the core follows the rows (a
fail-first bench for any page that differs, expected values from the capture row, in
`tb_pc9821_win0_out_of_range` with `guest_ram_bytes` above the page; pages that match change
nothing but the comment at `win0_hole_page`, which then drops "unmeasured"). **Xe10 test.** For
each page: `out 0x0461, page` with CLI, WBINVD, read-back; read four window words (8000:0000,
8000:0400, 9000:0000, 9000:FFFE) and the same four physical words directly through FS (4 GiB
limit, `unreal_fs`, A20 open and put back as `/43B` does;
`fs:[page<<16 + 0, 0x400, 0x10000, 0x1FFFE]`; the high half is page+1); then a marker both ways
at a cell inside the window, saved and restored: (a) store through the window, read the cell
through FS; (b) store through FS, read through the window. Put 0x0461 back to the as-found 09
and print the `RESTORE` line. Use the existing `R461` row format plus a `dirfs=` field (the
current code reads direct words with real-mode segments, so it cannot reach pages 0x10+; the
marker cell must be a scratch cell inside the page, not this program's own, for pages above
0x0F). Results: window == direct and both marker directions agree: alias of `page << 16`
confirmed (core unchanged); window FFFF/stores dropped while direct holds data: a hole like
pages 0-7 (extend `win0_hole_page` to that page); window equal to a different physical address
(search the marker through FS): the page decode differs (record the mapping, change `d_addr`);
window reads FFFF at a page past installed RAM (page 0x7E may exceed it; record the installed
size): open bus, which the core already gives when `addr_ge_ram` (`tb` A6, page 0x20 past RAM).
One item per run, a power-cycle after it, as the other `risky` items.

**XUNI result** (`docs/probes/XUNI-XE10-decode.txt`). R461 reads value | 1 (00 -> 01, 02 -> 03) on the Xe10 and the core alike (`docs/probes/XUNI-XE10-R461.TXT`); the page rows above 9 are still owed.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- reference book, https://www.webtech.co.jp/company/doc/undocumented_mem/io_mem.txt: io_mem.txt 'I/O 0461h' RAM window: write bits 7..1 = address bits 23..17 of INTERNAL RAM from 0x80000 up in 128 KiB units, bit 0 ignored (matches the core's page<<16 with bit 0 dropped, 'alias of page<<16').

A public source disagrees with the capture here; the capture stands, and this item's test re-measures the row.
