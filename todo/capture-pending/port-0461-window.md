# The `0x0461` window above page 9.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

Window 0 is 128 KiB at 0x80000. 0x0461 selects its page; bit 0 is not stored (it reads back value | 1).
Measured and followed: pages 00-04 and 06 are a hole (reads FFFF, stores dropped;
`docs/probes/KIT2-XE10-RISKY-461.TXT:5-17`), page 0A is RAM, not VRAM (`docs/probes/DMAROUTE-XE10.TXT` W1,
W2). The core extends the hole to 05 and 07.

For the pages above, `docs/probes/WIN.TXT:146-152` has single rows: 0C and 0E read FFFF and drop the store;
10, 41 and 7F store 5AA5. None compares the window with the memory at `page << 16`, so the alias the core uses
rests on QEMU (`pc98-mem.c`) and undoc98 (`io_mem.txt`: bits 7:1 are address bits 23:17). NP2kai has no such
window. Affected: none known; the ITF and DOS use 08, 0A and 0E. The committed core run predates the hole.

**Xe10 test:** `RISKY /461`, core first, one power cycle after it, extended to pages 05, 07, 10, 20 and 7E,
with pages 01 and 03 again (the base is now `page & FE`) and page 08 read against a page moved elsewhere. For
each page:

1. Interrupts off, set the page, WBINVD, read it back.
2. Read window words 8000:0000, 8000:0400, 9000:0000 and 9000:FFFE, and the same four physical words through
   FS with a 4 GiB limit (as `/43B`; the present code cannot reach page 10 and up).
3. Put a marker through the window and read it through FS, then the reverse, in a saved scratch cell.
4. Restore 09.

Equal both ways: an alias. FFFF while the memory holds data: a hole. Another address: the page decode differs;
search for the marker. Page 7E may lie past the installed RAM; record its size.

**Done when:** the rows are committed and every page that differs has a fail-first row in
`tb_pc9821_win0_out_of_range`; the comment at `win0_hole_page` drops "unmeasured".
