# Display state latched once per frame.

- Status: **UNVERIFIED (INFERRED)**
- Theme: video

**UNVERIFIED (INFERRED)** (medium priority). The
text side applies DISP, the 40-column and SG modes, the 16-colour mode, the pitch, the scroll
start and the cursor form at the frame's end
(`pc9821_crtc.sv:735-750` `if (frame_end && cfg_dirty_sync[1]) begin`), and the 200-line
select likewise
(`pc9821_crtc.sv:1223` `else if (pixel_ce && frame_end) v_mode1_200 <= mode1[4];`), and the graphics GDC's pitch and scroll partitions are
snapshotted at the frame's end or a START
(`pc9821_gdc2.sv:844-854` `if (w_start || (pixel_ce && frame_end)) v_lr2 <= gdc2_lr;`). That
is NP2kai's rule (it renders a whole frame from the state at its start). The Xe10 applies at
least the palette at the write: `RASTER TOGGLE` changes a palette entry mid-frame and the
machine shows the split (`docs/probes/XE10T-XE10-RASTER.TXT:27` `P RASTER TOGGLE frames=283`).
A page flip (0xA4) also applies at the write: `docs/probes/FLIP.TXT` shows the split, though whether it was
taken on an Xe10 is not recorded. Affected: raster effects that change a mode, the scroll or a partition
mid-frame (split screens, status bars on a scrolling field); none known broken. **Xe10 test:**
new raster phases, each writing at a fixed line and filmed (`/RASTER` has only the palette
phases SPLIT, TOGGLE and DTOGGLE, `tools/hwprobe/xe10t/sec_raster.inc:16` `SPLIT   (16-colour analogue`, and XE10T.COM is
at its size limit, `tools/hwprobe/xe10t/README.md:41` `XE10T.COM is at its size limit`, so the
phases go into the video binary XE10L): GSCROLL2 (a partition's start address), MODE16, DISP, GSTART, TSAD (the text scroll
start), 200LINE, COL40 and HBLTOG (a toggle at the blank's rise). A split in the picture means
the write applies at once; a whole-frame change means a latch. **Done when:** the phases are
committed and each state's latch point follows them, with a fail-first bench per changed state
(expected line of the change from the film).
