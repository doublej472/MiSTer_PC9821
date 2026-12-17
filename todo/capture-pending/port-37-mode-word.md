# 0x37 mode word (bit 7 set) is ignored.

- Status: **UNVERIFIED (INFERRED)**
- Theme: capture-pending

The system port's
control register takes only bit-set/reset words
(`pc9821_iobus.sv:1709` `hit[HX_0037]: if (lane_wdata[7:4] == 4'd0) begin`); a write with bit 7
set, an 8255 mode word, is dropped. The 8255 clears every output latch (port C included) on a
mode write (datasheet, not re-fetched here), and WIN.COM writes 0x92 there. On the core port C
(the beeper, the RS-232C masks and the shut-down bit) keeps its value; on the machine it may
clear. Affected: Windows 95's startup; whatever port C held (the beeper's enable, the masks).
**Xe10 test:** xe10cfg `/WR` row (plan E): 0x35 read, 0x37 <- 0x92, 0x35 read, the as-found
value put back. **Done when:** the row is committed and the mode word follows it, with a
fail-first `tb_pc9821_iobus` row (expected 0x35 after the write from the capture).

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- datasheet, https://lwlin.me.berkeley.edu/me102B/8255.pdf: The Intel 8255A datasheet says 'All of the output registers, including the status flip-flops, will be reset whenever the mode is changed' (Berkeley-hosted copy, line 241 of the text).
- reference book, https://www.webtech.co.jp/company/doc/undocumented_mem/index.html: Reference tools: the full text set UNDOCUMENTED 9801/9821 Vol.2 (Kodaka/Kono, 1994-97, hosted by the publisher) is available as plain text at https://www.webtech.co.jp/company/doc/undocumented_mem/<name>.txt (CP932): io_pic, io_dma, io_cal, io_kb, io_syste, io_disp, io_tcu, io_tstmp, io_prn, io_rs, ...
