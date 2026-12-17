# CG window read during `IN 0xA9`.

- Status: **WORK**
- Theme: video

`pc9821_cg` has one RAM port (`u_cg_ram`,
`.address_a(cg_port_addr)`) that serves both the user-CG window (0xA4000-0xA4FFF) and port 0xA9.
A window read (`cg_win_rd`, from `pc9821_window_responder` `byte_rd`, one cycle) is stretched to
two by `win_rd_d` (`cg_rd_win = cg_win_rd | win_rd_d`) and steers the read address
(`cg_rd_addr = cg_rd_win ? cg_win_ram_addr : cg_ram_addr`, `cg_port_addr` takes it when no write
is in flight). The port data `cg_pattern` is `cg_ram_q` in the gaiji arm (`cg_gaiji ? cg_ram_q`)
and `io_dout` is combinational from it, so an `IN 0xA9` of a writable user-CG code that is
sampled in those two cycles returns the window's byte (row `win_row`, not `cg_line`). Only that
arm is exposed: the ANK and JIS arms read `cg_ank_port_byte` and `cg_port_word_q` (registers of
their own, `cg_blkm`), and the window's own data (`cg_win_byte_r`, gaiji arm `cg_ram_q`) is
correct because its address is selected in the same cycles. Only a DMA channel reading the
window (`S_DMA_CG_ISSUE`, `dma_route_cg`) can overlap a CPU port read; the CPU's own window
access (`S_READ_ISSUE`, `walk_cg`) cannot be in flight with its own `IN`. The store side of the
same collision is fixed (`win_pend`, `tb_pc9821_cg_win_collide`). Correct behaviour: `cgrom_ia9`
and `cgwindow` are separate handlers over the same `font[]`, so each read returns its own
address's byte regardless of the other (NP2kai `io/cgrom.c` `cgrom_ia9` :189-231, `cgwindowset`
:11-53; qemu-pc98 `pc98-vga.c` likewise). The timing of the real overlap is unknown (no capture,
none needed: the byte values are address-defined). Affected software: none known (needs a DMA
transfer out of 0xA4000 concurrent with an `IN 0xA9` of a user gaiji code). **Done when:** the
port read keeps its own address (or the window read waits for it, e.g. through the window
responder's `byte_hold`, which `S_DMA_CG_WAIT` already honours) with no added cycle on the port,
and a new bench (`tb_pc9821_cg_win_collide`'s harness) seeds code 0x2056 rows 0 and 3 with
distinct bytes (window store high page row 3 = 0x5A, `OUT 0xA9` row 0 = 0xC3, as that bench
does), then raises `cg_win_rd` for row 3 with `io_rd` of 0xA9 at row 0 in each of the cycles
`cg_win_rd` and `win_rd_d` are high and the one after: `io_dout` must read 0xC3 and
`cg_win_dout` 0x5A in every phase. Expected values are the two stored bytes (separate addresses
per the NP2kai handlers above), not the RTL's output. FAIL-FIRST: before the fix the overlapped
`IN` returns 0x5A; prove with `tools/testing/mutate_bench.py`.
