# 200-line graphics: which raster line is blanked, and whether text shows on it.

- Status: **CAPTURE-PENDING**
- Theme: video

With MODE FF1 bit 4 set the core blanks graphics on the odd raster line of
each pair and keeps text there, with NP2kai's parity and its correction when VTOTAL is odd
(`pc9821_crtc.sv:1230` `wire feed_odd = vline[0] ^ ((vline + 10'd2 >= VTOTAL) && VTOTAL[0]);`,
`pc9821_crtc.sv:1232` `assign gfx_odd_line = v_mode1_200 && (at_line_tick ? feed_odd : vline[0]);`;
NP2kai vram/makegrph.c and vram/sdraw.mcr's p_2i, as
`pc9821_gdc2.sv:69` `odd line of a 200-line pair is text only` cites). No capture or document
shows the Xe10's 200-line picture; `todo/video/display-latch-frame.md` times the mode switch, not the line layout.
Affected: every 200-line graphics title, most of the PC-9801 era's games: a wrong parity shifts
the picture one raster line against text, and a wrong text rule drops or doubles text on the
blanked lines. **Xe10 test:** a G200 screen in `tools/hwprobe/txtmode/txtmode.s`, filmed in
`todo/video/text-attr-image.md`'s session: plane B with every graphics line set, an underlined ANK row on the top text
row and one mid-screen, held 5 s with 0x68 <- 08 (bit 4 clear) and 5 s with 0x68 <- 09 (bit 4
set), at 24 kHz and with the 31 kHz select; filmed close up or captured from the analog output,
the blanked lines counted against the underline. The same binary on the core, with MiSTer
screenshots. **Done when:** the film or capture is committed and the parity and the text rule
follow it, with a fail-first `tb_pc9821_interleave_200` row whose expected line pattern is the
capture's.
