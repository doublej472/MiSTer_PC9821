# Text attribute rendering has no Xe10 image.

- Status: **UNVERIFIED (INFERRED)**
- Theme: video

The underline row (from BL and PL), the vertical line's pixel column 4, the semigraphics cell, the blink duty
and period, and the reverse and secret rules follow NP2kai and QEMU; no picture of the machine shows them. The
blink period also follows CSRFORM's blink-rate field BR, as in NP2kai, with 64 frames at BR = 0; whether the
machine couples them is unmeasured. Affected: every text program that uses these attributes; a wrong row or
period is visible but harmless.

**Xe10 test:** a new `tools/hwprobe/txtmode` state, core first, filmed:

- every attribute bit alone and in pairs on a test glyph, and a semigraphics pattern, at the default and at a
  changed BL and PL;
- one row of blinking cells with the cursor shown, 10 s each at BR = the BIOS's, 2, 8 and 31, and with the
  steady-cursor bit; print CSRFORM on the screen and restore it.

**Done when:** the film is committed and each attribute matches it, with a fail-first `tb_pc9821_text_modes`
row for each that differs.
