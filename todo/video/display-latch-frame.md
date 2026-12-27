# Display state latched once per frame.

- Status: **UNVERIFIED (INFERRED)**
- Theme: video

The core applies DISP, the 40-column, SG and 16-colour modes, the pitch, the scroll start, the cursor form and
the 200-line select at the frame's end, and takes the graphics GDC's pitch and scroll partitions at the
frame's end or a START (`pc9821_crtc.sv`, `pc9821_gdc2.sv`). That is NP2kai's rule, which renders a frame from
its starting state. The Xe10 applies a palette write at once
(`docs/probes/XE10T-XE10-RASTER.TXT:27`, `P RASTER TOGGLE frames=283`, a visible split).
`docs/probes/FLIP.TXT` shows the same for a page flip (0xA4), but does not say which machine it is from.
Affected: split screens and status bars on a scrolling field that change a mode, the scroll or a partition in
mid-frame; none known broken.

**Xe10 test:** new raster phases in XE10L (XE10T.COM is at its size limit), each a write at a fixed line,
filmed, core first: GSCROLL2 (a partition's start), MODE16, DISP, GSTART, TSAD (the text scroll start),
200LINE, COL40, and HBLTOG (a toggle at the blank's rise). A split means the write applies at once; a
whole-frame change means a latch.

**Done when:** the phases are committed and each state's latch point follows them, with a fail-first bench per
changed state.
