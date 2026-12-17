# Printer 0x40: the DC1 SELECT-BUSY one-shot.

- Status: **VERIFIED (HW)**
- Theme: capture-pending

Seven consecutive
0x11 bytes written to the printer data port arm a one-shot busy that the next 0x42 read clears
(`pc9821_iobus.sv:1777` `if (lane_wdata == 8'h11) begin`, the count and the flag on the lines
after it): a workaround NP2kai adds for a driver that checks a DC1-selected printer, not a
property of the 8255 port. The machine shows no one-shot with no printer attached: XE10T `/KBDK`'s PRN row
(`tools/hwprobe/xe10t/sec_kbdk.inc` `qk_prn`) writes 0x11 to 0x40 seven times, each followed by
a PSTB pulse and two 0x42 reads, and every read is 94, bit 2 set
(`docs/probes/XAUTO2-XE10-KBDK.TXT:70` `X KBDK PRN v=0094819494949494949494949494949494`; run 1
`XAUTO-XE10-KBDK.TXT` the same), where NP2kai and the core clear bit 2 at the read after the
seventh write. Affected: a program that writes DC1 bytes to the printer and then polls BUSY
(printer detection); none known. **Done when:** a fail-first `tb_pc9821_iobus` row replays the
seven DC1 writes and expects 0x42 bit 2 set (from the capture), the one-shot is removed (or
kept as an owner decision if software is found that needs NP2kai's behaviour), and the core's
`/KBDK` run of the same binary is committed under `docs/probes/core/`.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- reference book, https://vtda.org/docs/computing/NEC/PC-9800TechnicalDataBookHARDWARE+OCR_1993.pdf: The databook printer chapter (uPD8255A; data port 0x40, signal registers 0x42/0x44) lists the 0x42 status bits and says INTE is not visible.
