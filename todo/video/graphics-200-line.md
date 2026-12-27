# 200-line graphics: which raster line is blanked, and whether text shows on it.

- Status: **CAPTURE-PENDING**
- Theme: video

With MODE FF1 bit 4 set the core blanks graphics on the odd raster line of each pair and keeps text there,
with NP2kai's parity and its correction for an odd VTOTAL (`vram/makegrph.c:155`, `vram/sdraw.mcr:199-243`).
`docs/probes/LINE200-XE10.TXT` (photographs noted by the owner) settles the graphics side: 0x68 <- 09
blanks the odd raster of each pair and 08 shows the row again, under CSRFORM LR 2 and LR 1, with the even
raster shown first under LR 1 (state C `blue black blue black`), as the core does (`tb_pc9821_interleave_200`).
The top rows may be cut off in those notes, so the parity against the text, and the text rule, stay open. Affected: every 200-line graphics title, most of the PC-9801
era's games. A wrong parity shifts the picture one raster line against the text; a wrong text rule drops or
doubles text.

**Xe10 test:** a G200 screen in `tools/hwprobe/txtmode/txtmode.s`, filmed with
`todo/video/text-attr-image.md`, core first: plane B with every graphics line set, an underlined ANK row at
the top and one in mid-screen; 5 s with 0x68 <- 08 and 5 s with 0x68 <- 09, at 24 kHz and 31 kHz. Count the
blanked lines against the underline, close up.

**Done when:** the film is committed and the parity and the text rule follow it, with a fail-first
`tb_pc9821_interleave_200` row.
