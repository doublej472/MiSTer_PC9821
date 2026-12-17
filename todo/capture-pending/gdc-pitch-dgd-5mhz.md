# Graphics GDC PITCH and DGD at 5 MHz.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

At the 2.5 MHz GDC clock the
graphics GDC's row step follows the guest's PITCH, halved by FIGS DGD, for WRITE and figures
alike, as the Xe10's rows measure (`docs/probes/gdc-conformance/xe10-2.5MHz/GDCADDR.CSV`
ADDR_PITCH_CARRY, e.g. `VP_039_D0 ... start=03FF0,2/E:3FF0:0000>FFFF|B:0017:0000>FFFF`;
`GDPIT0.CSV`-`GDPIT3.CSV`, e.g. `P063_D1_VLINE` steps 0x1F; `tb_pc9821_gdc2_write` CHECK 9,
`tb_pc9821_gdc2_figure_xe10`; `docs/dev/gdc.md` "Graphics GDC: draw PITCH"). No capture covers the 5
MHz GDC clock. `src/pc9821/video/pc9821_gdc2.sv` has, in the draw advance,
`wire [15:0] adv_pitch_w = {8'd0, gdc_5m ? GDC2_PITCH : (d_gd ? {1'b0, gdc2_pitch[7:1]} : gdc2_pitch)};`
with `GDC2_PITCH = 8'd40`: at 5 MHz the step is 40 words and DGD and the guest's PITCH are
ignored. `gdc_5m` is `gdc_ff2_state[7] && gdc_ff2_state[8]` (`pc9821_system.sv`, the
`.gdc_5m(...)` connection; the firmware's 5 MHz table opens `68 21 01 83 85`, 0x6A data 0x83 and
0x85). The only evidence for 40 is NP2kai's reset value
(`io/gdc.c:1107` `gdc.s.para[GDC_PITCH] = 40;`), a software default, not a measurement of a
draw; MAME `upd7220.cpp` `get_pitch` (`m_pitch >> m_figs.m_gd`) has no clock term. The 5 MHz
DISPLAY walks do read the guest's PITCH (PITCH 80 in the firmware's table, `docs/dev/gdc.md`; NP2kai
`vram/makegrex.c:286-291`, `vram/makegrph.c:147-151`), so a 5 MHz draw stepping the same PITCH
as the display is the likely answer but is unmeasured. Software affected: none known (the BIOS's
own 5 MHz mode set, `bios/bios18.c:483-487`, uses PITCH 80, so a guest that draws after it at 5
MHz through the GDC would show a 40-word step against an 80-byte-pitch display). **Xe10 test
(existing suite, no new probe):** the conformance suite `pc98-gdc-tests-v1.0-rc6` (binary-only;
`docs/probes/gdc-conformance/README.TXT` "QUICK REAL-HARDWARE PROCEDURE"). Edit `MACHINE.TXT`
(`GDC_CLOCK_RUN=5MHz`, how it was selected), set BIOS SETUP's GDC clock to 5 MHz and reboot
(SETUP: hold HELP at power-on, as `tools/hwprobe/xe10kit/RUNLIST.TXT` STEP 4 does; the suite's
banner records 0x054D/0x054C so a mismatch is visible; the 2.5 MHz capture's 0x054D was 0x50),
run `CLEAN.BAT` then `RUNADDR.BAT` and `RUNPITCH.BAT` (or `RUNFULL.BAT`), copy the whole GDCRES
directory to a new `docs/probes/gdc-conformance/xe10-5MHz/` (never merged with the 2.5 MHz set),
and compare GDCADDR ADDR_PITCH_CARRY (pitch 1/39/40/41/80/255, dir 0 and 4) and GDPIT (22
PITCHes x DGD 0/1 x dot, vline, hline, GCHRD, one-hot and full-MASK WDAT x 8 directions) row for
row with the 2.5 MHz set; first confirm the banner says `clock=5MHz` and run GDCCURS/GDCSTATE
rows unchanged. Outcomes: (a) y step = PITCH, halved by DGD, the same as 2.5 MHz: delete the
`gdc_5m ?` term so `adv_pitch_w` follows the guest's PITCH and DGD at both clocks (the common
case, and the simplest RTL); (b) y step = 40 words whatever PITCH and DGD say: the current RTL
is right, keep it and cite the capture instead of NP2kai's reset value; (c) y step = 2 x PITCH
or another function of the clock: encode it from the rows (clock-dependent shift on
`gdc2_pitch`), still a `gdc_5m` term, with DGD as measured; (d) the suite's clock does not reach
the GDC (rows identical to 2.5 MHz yet the banner says 5 MHz) would mean the select is not what
`gdc_ff2_state[8:7]` models, which is a separate finding to open. Optional rows from the same
run: a byte-width WDAT stream (GDCWDAT, which `tb_pc9821_gdc2_write` does not cover) and a CSRW
that sets CSRR byte 2 bit 2. **Done when:** the 5 MHz GDCADDR and GDPIT rows are committed under
`docs/probes/gdc-conformance/xe10-5MHz/`; `tools/gen/gen_gdc_draw_vectors.py` (its `CAP` path and
`GDPIT0..3` loop) emits a 5 MHz vector set and `tb_pc9821_gdc2_figure_xe10` plus
`tb_pc9821_gdc2_write` CHECK 9 replay it with `.gdc_5m(1'b1)` (today the benches that
instantiate the module tie it to 0, except `tb_pc9821_gdc2_equiv`, which randomises it against
its own reference), the new rows FAILING on the current module wherever the capture differs from
the 40-word step (fail-first; where the capture matches 40, the bench still pins it) and PASSING
once `adv_pitch_w` follows the capture; `tb_pc9821_gdc2_equiv`'s reference is updated only if
the RTL changes, and `docs/dev/gdc.md`, the `GDC2_PITCH` comment and `docs/dev/pc9821-port-status.md`
(the GDC WRITE paragraph's "does not cover the 5 MHz drawing step") state the measured answer.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- datasheet, https://vgamuseum.info/images/doc/upload/nec/upd7220_gdc_design_manual_version_3_1982.pdf: The uPD7220 GDC Design Manual v3 (1982) describes PITCH as 'number of words per each line in memory' and says the Figure Drawing logic increments/decrements EAD 'by 1 or by the PITCH register value' depending on direction;
