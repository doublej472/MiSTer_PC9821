# Text attribute rendering has no Xe10 image.

- Status: **UNVERIFIED (INFERRED)**
- Theme: video

The text plane's
attribute effects follow NP2kai and QEMU: the underline row (placed from BL and PL), the
vertical line's pixel column 4, the semigraphics (SG) cell layout, the blink duty and period,
and the reverse/secret XOR rules. No Xe10 picture holds them. Affected: every text-mode program
that uses underline, vertical line, blink or semigraphics; a wrong row or period is visible but
harmless. **Xe10 test:** a new `tools/hwprobe/txtmode` state, an attribute grid: every attribute bit alone and in
pairs on a test glyph, an SG cell pattern, and the blink filmed for 10 s, at the default and at
a changed BL/PL; the same binary on the core, compared by eye and by the film's blink count.
The attribute blink is also derived from CSRFORM's cursor blink-rate field BR, as NP2kai's
drawscreen and maketext derive it (`tramflag.blinkdisp = ((tramflag.count & 3)?1:0);`;
`pc9821_crtc.sv:1162` `wire [6:0] cur_timing = |csr_blink_field ? {1'b0, csr_blink_field, 1'b0} : 7'd64;`),
so a program's BR changes the attribute blink period on the core and BR = 0 gives 64 frames;
whether the machine couples them is unmeasured. The film therefore also holds one row of
blinking cells with the cursor shown, 10 s each at BR = the BIOS's, 2, 8 and 31 and with the
steady-cursor bit set, CSRFORM sent through 0x62/0x60 and printed on screen, the BIOS's form
restored after.
**Done when:** the film is committed and each attribute matches it, with a fail-first
`tb_pc9821_text_modes` row (expected pixel rows and blink period from the film) for each that
differs.
