# DMA above 16 MiB: the hardware check and the address a bank write leaves.

- Status: **WORK**
- Theme: interrupts

Writes to 0x0E05, 0x0E07, 0x0E09 and 0x0E0B set address bits 30:24 of DMA channels 0-3, as NP2kai (`io/dmac.c`
`dmac_oe05`); a bank write (0x21-0x27) clears them. Benches: `tb_pc9821_dma_regs`, `tb_pc9821_dmac_autoinit`,
`tb_pc9821_dma_route`, `tb_pc9821_dma_vram`. The likely users are 32-bit drivers (Windows 95's floppy path, a DOS
extender).

- **Read-back: settled.** Each port reads the byte written with bits 6:4 set, bit 7 kept, and a bank write leaves
  it (`docs/probes/LNX-XE10-DMAHI.TXT`: 0x0E09 <- 01 reads 71 before and after 0x23 <- 00, 81 reads F1, 0x0E05 <-
  FF reads FF, 00 reads 70 again). The core follows (`tb_pc9821_dma_regs` rows 30-37). Twice bit 4 read 0 (0x0E05
  as found, and 0x0E07 after 0x0E05 <- FF, both `60`); nothing here explains it.
- **Open: the address.** The core's address still follows NP2kai: a bank write clears bits 30:24 and a carry out of
  bit 23 reaches them (`tb_pc9821_dma_vram` B1). The machine's register keeps its byte across a bank write, so a
  transfer probably uses it, but no capture runs one above 16 MiB, nor shows whether bits 6:4 and 7 reach the
  address or a carry out of bit 23 changes the byte.

**Xe10 test:** a floppy read into a buffer above 16 MiB, with 0x0E09 written before and after the bank write
(the fitted RAM permitting), and the buffer and 0x0E09 read afterwards.

**Done when:** Windows 95 at RAM Size 64M copies a file to and from a floppy image intact, and the address follows
a transfer above 16 MiB with a fail-first row in `tb_pc9821_dma_vram`.
