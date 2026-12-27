# DMA: 0x0439 bit 2, and how far the 0x29 mode-1 carry reaches.

- Status: **UNVERIFIED (INFERRED)**
- Theme: interrupts

Measured and followed: 0x29 modes 0 and 2 wrap the address inside its 64 KiB bank, modes 1 and 3 carry into
the bank (`docs/probes/XAUTO2-XE10-DMAK.TXT:36-46`, WRAP rows). Two parts rest on MAME alone
(`src/mame/nec/pc9801.cpp`, `dma_read_byte`):

- mode 1's carry stays in the bank's low nibble (bank 0F wraps to 00), mode 3's goes on to 10; the core does
  this;
- with 0x0439 bit 2 set the DMA address is masked to 1 MiB; the core ignores the bit.

Affected: a mode-1 transfer across a 1 MiB boundary, or software that sets the bit. None known.

**Xe10 test:** first run XE10N `/DMAK` on the core with the Xe10's binary and the scratch disk, which has not
been done. Then extend the WRAP row (`tools/hwprobe/xe10t/sec_dmak.inc`): READ DATA with the buffer 0x200
below the 0F/10 bank boundary in modes 1 and 3, and in mode 3 with 0x0439 bit 2 set. Where the second half
lands is the answer.

**Done when:** the rows are committed and the bank-0F rows of `tb_pc9821_dmac_engine` E8 take their expected
addresses from them.
