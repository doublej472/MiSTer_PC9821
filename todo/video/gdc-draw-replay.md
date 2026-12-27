# Graphics GDC drawing cases: replay the GDCRUN arc and mask rows.

- Status: **WORK**
- Theme: video

The Xe10's `/GDCRUN` captures (`docs/probes/XAUTO-XE10-GDCRUN.TXT`, `docs/probes/XAUTO2-XE10-GDCRUN.TXT`) and
GDCFIG dump (`docs/probes/KIT1-XE10-GDCFIG.BIN`) hold pixels no bench replays. The EAD rows are replayed
(`tb_pc9821_gdc2_write` CHECK 11).

- **(a) Arcs.** `tb_pc9821_gdc2_figure` checks radii 1-100 against NP2kai's `gdcsub_vectc`. The captured
  `ARC5/20/63/127_0..7` rows and the GDCFIG circles (r = 15, 40, 70, 95 on plane G, r = 55 arcs, the
  CCCC-patterned r = 30 on plane B) all lie on round(r - sqrt(r^2 - i^2)) with r = D + 1, the rule of the data
  sheet and MAME. Whether NP2kai's own arc has it is disputed; check the bench's citation.
- **(b) Masks of several bits.** `WDAT_M00FF` reads `csrr=25 43 F0 00 FF` (one word, EAD unmoved);
  `WDAT_M0F0F`, `WDAT_M5555` and `LINE_M*` follow the one-bit rotate (`adv_mask_w`; MAME `next_pixel`).

Do not compare status bit 6 (HBLANK): it differs between the two runs on `GCH_D1MS`, `GCH_IDLE` and `ARC5_0`.

**Also owed:** a current core GDCFIG dump. The committed one
(`docs/probes/core/KIT1-CORE-rc-e6db0f05-s3-GDCFIG.BIN`) is older than three changes to the draw path and
differs in the last character's planes R and G (rows 372-385, x 360-375). It is in
`todo/capture-pending/core-probe-runs.md`, as is the core's GDCRUN.

**Done when:** a generator like `tools/gen/gen_gdc_draw_vectors.py` turns the circles and ARC rows into
vectors that a bench replays through the arc engine, and a radius mutant fails; and the `WDAT_M*` and
`LINE_M*` rows are `tb_pc9821_gdc2_write` checks on the captured words and CSRR bytes.
