# `0x989x`: bits 0-2 of the latch.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

0x9892 and 0x9894 each latch bit 3
from a write whose high nibble is 0 (`docs/probes/KIT2-XE10-RISKY-989.TXT`: 08 reads F8, 55, AA
and the put-back F0 are ignored; the POST's bit-3 branch clears it with 00, BANK4@0x4AF5;
`pc9821_iobus.sv` `r9892_b3`/`r9894_b3` (read `{4'hF, bit3, 3'b000}`; write
`if (lane_wdata[7:4] == 4'h0) r989x_b3 <= lane_wdata[3]`), `tb_pc9821_iobus`). Bits 0-2 read 0
always: only 00 and 08 were taken, and the firmware's clock path writes the table's low nibble
to 0x9892 and 08-0F to 0x9894 (BANK4@0x1C75-0x1C99). Not captured: a clear by 00 from the set
state (the capture's 00 rows ran from an already clear latch, and the put-back F0 is ignored, so
the capture ends with 9892 = 9894 = F8; the clear is only the POST's), any value with low bits
set, any value with a non-zero high nibble and bit 3 set (18) or clear (80) against the opposite
latch state. A guest that writes 08 to 0x9894 sends the next POST through the clock branch (00,
00, 98E0 <- 05, `out 0xF0`, then a normal POST); that reboot is not run on the core. Software
affected: none known (only the ITF/POST touches 0x989x; no NP2kai or MAME model of 0x9892/0x9894
exists in the reference trees). **Xe10 test:** extend `tools/hwprobe/risky/risky.s` `item_989`
(today: patterns `pat989` = 00, 55, AA, 08 per port in `p989` order, then the as-found put-back,
all five ports read after each write and a timed CPU loop) with a second sweep `/989B`, same
ROW/W989 line format so `risky_decode.py` and the `docs/probes/KIT2-*-RISKY-*.TXT` naming still
apply, one port per run, a power-cycle after each. Per port (9892, then 9894 in a separate run;
never leave 9894 bit 3 set at exit): write 00 and read all five (baseline F0), then 01, 02, 04,
07, 0F, 10, 18, 80, 88, FF each preceded by a 00 write (latch clear), then from the set state
(write 08 first) 80, 88, 07, 00, and 0F then 00. Record the five reads after every write and the
loop ticks. Always finish with 00 written to the port (high nibble 0, so bit 3 really clears),
not the as-found F0 put-back. Outcomes: 01/02/04/07 read F0-F7 = bits 0-2 latch, the core's
constant 0 is wrong; 0F = F8 only = the core is right on the low bits; 18 reads F8 = the
high-nibble gate is wrong (the latch takes bit 3 whatever bits 7:4); 18 F0 and 80 from the set
state leaves F8 = the gate is right; 00 from the set state reads F0 = the clear is a plain
write; 98E0 or loop ticks moving after any row = a write that is more than a latch. **Reboot
test (separate run, last):** write 08 to 0x9894 only, `out 0xF0` or reset, film and record the
next POST (clock branch: the 00, 00, 98E0 <- 05 sequence, then a normal POST), then confirm the
following boot is normal and 9894 reads F0; then run the same binary on the core.
**Done when:** the capture above is committed under `docs/probes/` and `tb_pc9821_iobus` carries
one row per captured value (expected reads from the capture rows, not from the RTL) that FAILS
on the current RTL for any value whose capture differs, and the reboot after `0x9894 <- 08` has been run on the core and its POST path matches the capture (or is recorded as a divergence).

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- reference book, https://www.webtech.co.jp/company/doc/undocumented_mem/io_cpu.txt: io_cpu.txt defines 0x9892 and 0x9894 as the 'CPU wait adjust' pair (target: PC-9801DA..BX3, PC-H98, 'PC-9821', i.e.
- reference book, https://www.webtech.co.jp/company/doc/undocumented_mem/index.html: Reference tools: the full text set UNDOCUMENTED 9801/9821 Vol.2 (Kodaka/Kono, 1994-97, hosted by the publisher) is available as plain text at https://www.webtech.co.jp/company/doc/undocumented_mem/<name>.txt (CP932): io_pic, io_dma, io_cal, io_kb, io_syste, io_disp, io_tcu, io_tstmp, io_prn, io_rs, ...

A public source disagrees with the capture here; the capture stands, and this item's test re-measures the row.
