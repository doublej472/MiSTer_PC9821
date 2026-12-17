# Bus mouse: the counter read rules rest on NP2kai and MAME.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

`pc9821_mouse.sv` follows NP2kai's io/mouseif.c bookkeeping, not a measured uPD8255 interface:
the latch clamps to +-127
(`pc9821_mouse.sv:125` `latch_x <= (cnt_x > 16'sd127) ? 8'h7F : (cnt_x < -16'sd128) ? 8'h80 : cnt_x[7:0];`);
for four reads after a latch the counter read is clamped
(`pc9821_mouse.sv:81` `wire [7:0] sel_byte = (limitcounter != 3'd0)`), which NP2kai's own
comment calls an overflow guard (`mouseif_limitcounter = 4; // XXX:`); a read with port C bit 7
clear returns the live 16-bit count's low byte, which wraps
(`pc9821_mouse.sv:79` `wire signed [15:0] sel_axis = portc[6] ? (portc[7] ? {{8{latch_y[7]}}, latch_y} : cnt_y)`);
the latch zeroes the count but keeps the newest packet
(`pc9821_mouse.sv:130` `cnt_x <= latch_edge ? (pkt ? dx : 16'sd0) : (pkt ? (cnt_x + dx) : cnt_x);`);
and the middle button is port A bit 6 from MAME, where NP2kai forces the bit high
(`pc9821_mouse.sv:4` `Buttons L bit 7, R bit 5, active low`). No probe has moved the
mouse on the Xe10: the 0x7FD9 rows are idle reads
(`docs/probes/KIT1-XE10-CFG0.TXT:21` `PORT 7FD9=EF EF`,
`docs/probes/XAUTO2-XE10-CFG0.TXT:21` `PORT 7FD9=E1 E1`); the as-found 0x7FDD
(`docs/probes/KIT1-XE10-CFG0.TXT:23` `PORT 7FDD=18 18`) matches the core's port C formula.
Affected: every mouse-driven title and the MOUSE.COM and QMOUSE drivers: a fast flick or a read
without HC set sees a clamped or wrapped delta, a candidate cause of the "pointer jumps" rows in
the compatibility list; a program that tests the middle button reads a bit the machine may not
wire. **Xe10 test:** a new attended section `/MOUSEK` in XE10M
(`tools/hwprobe/xe10t/l_m_tab.inc`, beside `todo/interrupts/mouse-irq13.md`'s IRQ13 rows; not in `/ALL`), IRQ13 masked,
0x7FDF and 0xBFDB restored after: IDLE (latch by port C bit 7 0->1, read the X and Y low and
high nibbles, 20 times 50 ms apart); NOLATCH (HC clear, the four nibbles 64 times 1 ms apart
while a banner asks for a slow move right); SAT (latches 500 ms apart during a fast flick, the
raw bytes logged); GUARD (one latch during motion, then the same axis read 8 times back to
back); CLEAR (two latches 1 ms apart with the mouse still); BTN (port A's high nibble while
left, right and middle are each held 2 s); STRAP (0x7FDD under mode words 0x93 and 0x92). On
the core the same binary runs with the moves driven by `tools/mister/zclick.py --move-only`
(which needs a middle-button option and one large move for SAT), the host deltas logged; on the
Xe10 the owner moves the mouse and presses the buttons. **Done when:** both captures are
committed and `pc9821_mouse.sv` follows them, with fail-first `tb_pc9821_mouse` rows whose
expected values are the capture's.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- reference book, https://vtda.org/docs/computing/NEC/PC-9800TechnicalDataBookHARDWARE+OCR_1993.pdf: Databook mouse chapter (uPD8255A): port C bit 7 HC 'when it goes 0 to 1, the current counter value is copied to the read buffer, then cleared and counting restarts'.
