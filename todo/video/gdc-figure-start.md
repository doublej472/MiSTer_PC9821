# The graphics GDC's figure start and DRAWING gaps: kit 14's timed rows, waiting on T98.

- Status: **WORK**
- Theme: video

**T98 is taken after this release, under a device-timing option to be added**
(`todo/owner-decisions/trade-rows-raised.md`, question 3). The draw rate is the GDC's own timing, outside the CPU
IO port timing option; until that option exists the GDC keeps its current pace in both modes. The work: the paced
build options in every preset, matched to the Xe10 erring faster, then the first dot, the start delay and the
DRAWING gaps below.

The core starts a GCHRD 2.24 us after its command, with DRAWING (status bit 3) clear until then
(`GCH_START_NS` in `pc9821_gdc2.sv`; T103), and a FIGD at once. Kit 14 step 27 (`XE10O /FIGST`,
`docs/probes/KIT14-XE10-FIGST.TXT`, PIT at 2.4576 MHz; core `docs/probes/core/KIT14-CORE-beca58581-s1-FIGST.TXT`)
times both:

- **FIGD's dots.** The GRCG turned off n polls after a 128-dot line's command leaves r dots on plane R:
  `LS_0 dp=12 r=3`, `LS_4 dp=25 r=7`, `LS_16 dp=68 r=19`, `LS_64 dp=232 r=67`. One dot every 3.44 PIT counts
  (1.40 us, GDCTIME's 1401 ns) fits all four, with the first dot 2.6-4.3 counts (1.1-1.8 us) after the command:
  one dot period. The unpaced core draws a dot every 0.66 us from the command (`LS_0 dp=10 r=7`, `LS_64 dp=121
  r=75`).
- **Whole draws.** `LINE_POLL` takes 443-445 counts (180 us) on the Xe10, 225 (91.6 us) on the core;
  `GCH_POLL`'s GCHRD 896 counts (365 us) against 424 (172 us).
- **DRAWING inside a GCHRD** drops for 10-14 counts (4-6 us) about every 100 counts (40 us), six times a draw
  (`GCH_POLL ... tr=04@FCE1,0C@FCD3,04@FC72,0C@FC66,...`); the core shows one fall, at the end. A FIGD line has no
  gap.

Every one of these follows the draw rate, so none can be matched while the engine runs unpaced: the start delay
of one dot period, the GCHRD's gaps and the total times belong to the pacing decision T98
(`docs/dev/trade-candidates.md`). With `--gdc-fig-pace 1401` the FIGD rows would need only the first dot moved
to the end of the first period.

**Done when:** every preset paces the GDC, and the first FIGD dot and the GCHRD gaps follow these rows with a
fail-first `tb_pc9821_gdc2_pace` check on the PIT times.
