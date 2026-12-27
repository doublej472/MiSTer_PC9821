# DMA bank ports `0x21/0x23/0x25/0x27`: low-nibble width.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The core stores the whole byte as address bits 23:16 and reads back only the low nibble (`pc9821_dmac.sv`).
The one measured marker is A5, which reads 05 on all four ports (`docs/probes/RDBACK.TXT:153-156`). It cannot
tell an 8-bit latch with a masked read (the core) from a 4-bit latch, where a bank above 0F would wrap, or
from another bit order. NP2kai's IA32 build stores the byte unmasked, its other build masks with 0F
(`io/dmac.c`, `dmac_o21`), and it has no read handler. MAME has no such register. Affected: a guest that DMAs
above 1 MiB, or reads the bank back; none known.

**Xe10 test** (core first):

1. Read side: extend `/RDBACK` in `tools/hwprobe/probe2/probe2.s` (`rdback_round`) with markers 5A, F0, 10,
   80, FF and 0F on each port, with no DMA running. 0A, 00, 00, 00, 0F, 0F confirm the nibble read.
2. Store side, after that: a floppy READ DATA as in `tools/hwprobe/dmaroute/dmaroute.s` with bank 0x23 = 10
   and address 0000, 32 bytes. Bytes at 0x100000 mean an 8-bit store; at 0x000000, a 4-bit one. Restore the
   bank.

**Kit 14 step 10: step 1 settled.** Every port reads the low nibble of each marker (5A:0A F0:00 10:00 80:00
FF:0F 0F:0F, `docs/probes/KIT14-XE10-DMABK.TXT:26-29`); the core matches and `tb_pc9821_dma_regs` asserts the rows.
0x25 read 0E as found on both. Step 2, the store side, needs a floppy and is open.

**Kit 15 attended step DMABK2** (`docs/probes/KIT15-XE10-ATT-DMABK2.TXT:289-317`, case B1): with 0x23 = 10 and
address 1000, the floppy DMA's 32 bytes land at 0x001000 (`:312`, the 0x001000 view), and 0x101000 is unchanged
(`:308`). The core keeps the whole byte and would store at 0x101000. Not yet followed: MAME masks the DMA address to
1 MiB when 0x0439 bit 2 is set, and the row does not record 0x0439, so a 4-bit bank and that mask give the same
answer. Making the bank four bits also breaks the 0xFF-bank rows of `tb_pc9821_dma_vram` B1,
`tb_pc9821_dmac_engine` E7d and `tb_pc9821_dmac_autoinit`, which run at 0xFFFFFF. **Kit 16:** print 0x0439 and
repeat B1 with 0x0439 bit 2 cleared.

**Xe10 run XL0** (`docs/probes/LNX-XE10-SYSRD.TXT`): under Linux 0x0439 reads B0 (`:32`) and the bank ports 00, 00,
0E, 00 (`:35`-`:54`). That does not settle the kit 16 question: the ITF writes B4 on its cold branch (BANK4@0x40EC,
the state row of `tb_pc9821_ports_sweep`) and the Linux loader clears bit 2 before the kernel (linux-pc98
`bootsimple/pc98/io-sys.S`, `andb $0xfb, %al` on port 0x439). So bit 2 was most likely set under DOS when DMABK2
ran, and DMABK2 still cannot tell a 4-bit bank from MAME's 1 MiB mask. The core resets 0x0439 to 00 and keeps the
whole byte, so it reads B0 after the same two writes. The kit 16 step stays: B1 with 0x0439 bit 2 cleared.

**Done when:** the rows are committed and `tb_pc9821_dma_regs` has a write and read-back for each marker from
them; the DMAC changes only where a row fails first.
