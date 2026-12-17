# DMA bank ports `0x21/0x23/0x25/0x27`: low-nibble width.

- Status: **NEEDS RE-VERIFICATION**
- Theme: reverification

Core:
`pc9821_dmac.sv` stores the whole written byte as address bits 23:16
(`cpu_bank ? {7'd0000000, din, addr_base[15:0]}`), so a DMA run uses all 8 bank bits, and the
read returns only the low nibble
(`pc9821_dmac.sv:346` `dout_comb = {4'b0000, ch_addr[idx[1:0] + 2'd1][19:16]};`, the port
`pc9821_iobus.sv:915` `.dout_comb(dma_reg_dout),` wires; the DMAC has no registered read
copy; cited to
`docs/probes/RDBACK.TXT:153-156`). The port-to-channel map is `((port>>1)+1)&3` (NP2kai
`io/dmac.c:235`). The only measurement is one marker: `0xA5` written reads `05` on all four
ports (`RDBACK.TXT:153-156`; `0x25` held `0E` before, `0x21/0x23/0x27` held `00`; each `back=`
equals `before`). One marker cannot tell what is stored from what is read: (a) a 4-bit latch,
with bits 7:4 discarded on write (a DMA bank above 0x0F would then wrap); (b) an 8-bit latch
with a read that masks to the low nibble (the current core); (c) a different mapping for the
upper bits. NP2kai's IA32 build stores the byte unmasked (`dmac_o21`:
`dmach->adrs.b[DMA32_HIGH + DMA16_LOW] = dat`, `io/dmac.c:237`; the non-IA32 build masks
`& 0x0f`, `:240`) and has no read handler (`io/dmac.c:337`). MAME's PC-98 drivers have no DMA
bank register, and no qemu-pc98 checkout is available here to cite. Affected software: none
known. A guest that DMAs above 1 MB (a floppy or IDE transfer with bank >= 0x10) would see the
difference between (a) and (b), and so would a program that reads the bank back. **Xe10 test:**
extend `/RDBACK` in `tools/hwprobe/probe2/probe2.s` (`rdback_round`, DMA block at the "DMA bank
registers" comment; DX = port, BL = marker; it does cli, read before, write, read after,
restore, read back). Add rounds for each of `0x21/0x23/0x25/0x27` with markers `5A`, `F0`, `10`,
`80`, `FF`, `0F`. Do not run a DMA while it runs. Record `before/after/back` per marker.
Expected if the read masks the nibble: after = marker & 0x0F. Meaning: `5A->0A`, `F0->00`,
`10->00`, `80->00`, `FF->0F` confirm a low-nibble read (the core's read is right). Any marker
that gives a bit above 3 (e.g. `F0->F0`, `10->10`) means the width is wider than 4 and the
core's read mask is wrong. An after that is not marker & 0x0F (e.g. `5A->05`) means the bits are
mapped differently. This settles the READ side only. To settle the STORE side, run a second
step: a dmaroute-style floppy READ DATA (`tools/hwprobe/dmaroute/dmaroute.s`, channel 2, bank
`0x23`) with the bank set to `0x10` and address 0x0000, 32 bytes. Compare the bytes at physical
0x100000 with those at 0x000000 via the CPU. Bytes landing at 0x100000 mean an 8-bit store (the
core's behaviour); bytes landing at 0x000000 mean the bank is 4 bits wide on write. Run it only
after the read-side result, and restore the bank to its found value. **Done when:** the capture
row(s) are committed under `docs/probes/` and `tb_pc9821_dma_regs.sv` (the
`rd_is(16'h0021, ...)` checks after `wr(16'h0021, 8'hA5)`) gains a write/read-back for each new
marker, with expected values from the capture rows, never from the RTL. The DMAC is then changed
only if the capture disagrees (the new rows must FAIL on the current RTL first). If it agrees,
the bench rows lock the nibble in, the NEEDS RE-VERIFICATION tag is dropped and this item
closes.
