# DMA: 0x0439 bit 2 and the 0x29 mode-1 carry width.

- Status: **UNVERIFIED (INFERRED)**
- Theme: interrupts

The core
follows the Xe10's 0x29 bound modes: modes 0 and 2 wrap the address inside its 64 KiB bank and
modes 1 and 3 carry into the bank (`docs/probes/XAUTO2-XE10-DMAK.TXT:36-46`, WRAP rows from
banks 03 and 04; `tb_pc9821_dmac_engine` E8;
`pc9821_dmac.sv:152` `wire [30:0] addr_step = !bound_cur[0] ? {cur_addr_q[30:16], addr_lin[15:0]}`). Two parts rest on MAME alone: mode 1's carry stays inside the
bank's low nibble (bank 0F wraps to 00) and mode 3's runs on to 10 (MAME
`src/mame/nec/pc9801.cpp` `dma_read_byte`, `case 1:`/`case 3:`); no capture crosses a 1 MiB
boundary. And MAME masks the DMA address to 1 MiB when 0x0439 bit 2 is set; the core does not.
Affected: a transfer in mode 1 whose buffer crosses a 1 MiB boundary (a 32-bit driver's buffer
above 1 MiB), and any program that sets 0x0439 bit 2. **Xe10 test:** extend DMAK's WRAP row
(`tools/hwprobe/xe10t/sec_dmak.inc`): a READ DATA with the buffer 0x200 before the 0x0F/0x10
bank boundary in modes 1 and 3, and once in mode 3 with 0x0439 bit 2 set; where the second half
lands is the answer.
No core run of XE10N `/DMAK` (the Xe10's binary) is committed under `docs/probes/core/`, so the
WRAP, BANK23 and E0004 rows have never been compared like-for-like; that run, on the core with
the scratch disk, comes before the extension. Its PORTS row reads the bank registers and 0x11
after the probe's own marker DMA, and is labelled so.
**Done when:** the rows are committed and `pc9821_dmac.sv` follows them,
with `tb_pc9821_dmac_engine` E8's bank-0F rows taking their expected addresses from them.
