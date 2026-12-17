# Graphics GDC drawing cases: replay the GDCRUN arc and mask rows.

- Status: **WORK**
- Theme: video

The Xe10
captures are committed (`docs/probes/XAUTO-XE10-GDCRUN.TXT`, `XAUTO2-XE10-GDCRUN.TXT`, XE10L
`/GDCRUN`, `tools/hwprobe/xe10t/sec_gdcrun.inc`, rows from `gdcfig_gen.py --xe10l`) and are
read against the core's RTL on (a) and (b), not against a core capture: no core run of
`/GDCRUN` (or `/GVST`) is committed under `docs/probes/core/`, so the same binary is run on
the core (`mkauto`) and compared with `xe10t_decode.py --compare` before a core value is cited; the
EAD rows (c) are replayed by `tb_pc9821_gdc2_write` CHECK 11
(a 20-bit walk). Two runs differ only in the status byte's bit 6 (HBLANK) on a few rows
(`GCH_D1MS`, `GCH_IDLE`, `ARC5_0`), which no bench may compare. (a) **Arcs.**
`tb_pc9821_gdc2_figure` asserts radii 1-100 in all eight octants against a transcription of
NP2kai's `gdcsub_vectc` circle (`arc_s`: round(r - sqrt(r^2 - i^2)), r = D + 1); the
`ARC5/20/63/127_0..7` rows are every dot on `arc_s` (`xe10t_decode.py` `gdcrun`), as are the
GDCFIG circles in `docs/probes/KIT1-XE10-GDCFIG.BIN` (r = 15, 40, 70, 95 on plane G, DM = 19
arcs r = 55, the CCCC-patterned r = 30 on plane B; `gvdump_decode.py --compare` against
`docs/probes/core/KIT1-CORE-rc-e6db0f05-s3-GDCFIG.BIN` differs only at planes R and G, rows
372-385 (14 rows), x 360 and 362-375, the last GCHRD character only, which that core drew through
the GRCG:
`docs/dev/trade-candidates.md` T103; that core dump is from a build before the GCHRD start
delay, the per-unit GRCG route and the 20-bit EAD changed the draw path, so a current core's
GDCFIG dump (GDCFIG + GVDUMP) is owed before "matches dot for dot" (`pc9821_gdc2.sv`, `docs/dev/gdc.md`)
is cited, and before the rows 372-385 difference is called a divergence or an artefact of that older
build). No bench replays the machine's own pixels. (b) **Partial
multi-bit MASK.** `WDAT_M00FF` reads `csrr=25 43 F0 00 FF` (MASK FF00, EAD unmoved, one word),
and `WDAT_M0F0F`/`5555` and `LINE_M*` follow the one-bit rotate the core runs (`adv_mask_w`;
MAME `upd7220.cpp` `next_pixel`). The r = D + 1 arc rule is the datasheet's and MAME's; NP2kai's
arc differs (the probe review's p05-5), so the arc bench's citation is checked against them.
**Done when:** a generator (like
`tools/gen/gen_gdc_draw_vectors.py`) turns the GDCFIG.BIN circles and the GDCRUN `ARC*` rows into a
vector file that a bench replays through the arc engine with fail-first proof (a radius mutant
fails), and the `WDAT_M*`/`LINE_M*` rows become `tb_pc9821_gdc2_write` checks whose expected
words and CSRR bytes are the capture's.
