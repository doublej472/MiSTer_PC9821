# DMA above 16 MiB: the extended address registers 0x0E05-0x0E0B.

- Status: **WORK**
- Theme: interrupts

**WORK** (medium
priority).
`src/pc9821/core/pc9821_iobus.sv` decodes `hit[HX_0E05]`/`HX_0E07`/`HX_0E09`/`HX_0E0B`
(:757-760 `assign hit[HX_0E05] = (hb_0E && lb_05);`; the Xe10 firmware writes them at POST,
BANK4@0xFCB81-0xFCB9E) and drops the write: they sit in the empty arm
of `hit[HX_00A7]` through `hit[HX_0FAC]: ;` (:1788-1791; :1789
`hit[HX_0E00], hit[HX_0E02], hit[HX_0E05], hit[HX_0E07],`), and the dmac's
register index (`dma_idx`, `pc9821_dmac.sv` `idx[4:0]`) has no entry for them. The dmac already
carries the address as `reg [30:0] ch_addr [0:3]` (:54 `reg [30:0] ch_addr [0:3];`), counts it
over all 31 bits (`addr_base`, `cur_addr_q`), and drives `mem_addr`/`mem_addr_nx` as 32 bits to
the memory subsystem (its `dma_mirror` tests `dma_addr_nx[31:24]` and an address at or above RAM
goes through the normal map), so only the write path is missing. Every bank write at 0x21-0x27
zeroes bits 30:24 (`ch_addr[..][30:24] <= 7'd0`, the `cpu_bank` arm, and `cur_addr_nx`'s copy of
it), as NP2kai `dmac_o21` does (`io/dmac.c:242`). Correct (NP2kai, the only reference with it):
`dmac_oe05` (`io/dmac.c:296-317`) stores the byte in the channel's address bits 31:24
(`adrs.b[DMA32_HIGH + DMA16_HIGH] = dat`, :312) and uses `dat & 0x7f` for its start/last-address
copies (:314-315); the channel is `((port - 0x05) & 0x07) >> 1` (0x0E05..0x0E0B = channels
0..3), bound at :355-358; there is no read handler (the ports read as unmapped). MAME's
pc9801.cpp does not map them. The Xe10 answers a read there: its PORTS row
(`docs/probes/XAUTO2-XE10-DMAK.TXT:31`, `tools/hwprobe/xe10t/sec_dmak.inc`) reads 0x0E05,
0x0E07, 0x0E09 and 0x0E0B as `70` each, as found, and the core reads them so (`pc9821_iobus.sv`
`hit[HX_0E05], hit[HX_0E07], hit[HX_0E09], hit[HX_0E0B]: lane_rdata = 8'h70;`,
`tb_pc9821_dma_regs` case 25); what a write does to the read-back is not captured. The
core keeps 7 bits (30:24), as the item's ch_addr width and NP2kai's `& 0x7f` have it; whether
bit 7 (address bit 31) acts on a real machine is unknown. The write takes effect on the
channel's address register at once; mid-transfer behaviour is not modelled by any reference
(follow the bank write's `S_FIN`/`cur_addr_nx` handling). Effect today: with RAM Size above 16M
a DMA buffer at or above 16 MiB lands at the same offset below 16 MiB, missing its buffer and
overwriting low memory. Software: none known; a 32-bit driver with a DMA buffer above 16 MiB
(Windows 95's floppy path, a DOS extender) is the likely user; real-mode DOS buffers stay below
1 MiB. **Done when:** `tests/pc9821/tb_pc9821_dma_regs.sv` (or `tb_pc9821_dmac.sv`) gets a
fail-first case, expected values from NP2kai `dmac_oe05`/`dmac_o21` (bytes, not RTL): program
channel 2 (address 0x1000, bank 0x23 = 0x00, count 3), write 0x0E09 = 0x01 through the iobus,
run a 4-byte device-to-memory transfer and find the bytes at 0x01001000 and none at 0x00001000;
a write of 0x0E05 changes channel 0 only (0x0E07 ch1, 0x0E0B ch3); a later 0x23 bank write
(channel 2's bank port) clears bits 30:24 again, while an address byte write at 0x09 (channel 2's
address port) does not
(NP2kai `dmac_o01` leaves the high byte); a memory-side bench (`tb_pc9821_dma_route`) shows a DMA
address above the RAM
Size reaches the SDRAM. Then Windows 95 at RAM Size 64M copies a file to and from a floppy image
intact on a card. What a written value reads back is a new row (DMAK's PORTS row extended
to write 0x0E09 = 0x01, then read back 0x0E09 and, after a 0x23 bank write, 0x0E09 again); until
it exists the ports read the as-found `70` whatever is written, and the core follows NP2kai for
the write's effect on the address unless that row shows otherwise.
