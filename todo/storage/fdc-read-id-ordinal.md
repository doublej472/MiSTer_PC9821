# FDC READ ID ordinal after SEEK or RECALIBRATE.

- Status: **CAPTURE-PENDING**
- Theme: storage

**Option (C) under the Xe10-matching policy (ce67148b3):** the Xe10 row decides. **Row:** after a RECALIBRATE
and after a SEEK of 1 and 10 cylinders, on a formatted 2HD track of 8 sectors and on a track of one header
(drive 1, a scratch disk), READ ID immediately on the interrupt, 32 times each, logging R and the ARTIC time from
the interrupt to the result. The core runs it first. If R is fixed, or is fixed by the seek distance, the core
follows that rule with a fail-first bench. If R is spread over the track, the header depends on where the
disk happens to be in its rotation: the core keeps (A), and `docs/dev/known-differences.md` lists it.

After a SEEK or RECALIBRATE the core's READ ID answers the track's first header; NP2kai sets `crcn` = 1, so it
answers the second. The real chip answers the next header that passes the head, which neither models. NP2kai's
value taken as is fails on a track with one header (its own walk, `diskimage/fd/fdd_d88.c:507-547`;
`tb_pc9821_fdc_seek_track` S1), so it needs a wrap at the header count, also in
`tests/pc9821/pc9821_fdd_media_ref.sv`.

**Options:** (A) keep the first header, recorded as a divergence in `pc9821_fdc.sv` as now; (B) NP2kai's
second header with the wrap; (C) an Xe10 row first: READ ID right after a SEEK (core first).

**Done when:** the row is captured, and the core either follows its rule with a fail-first bench or lists
the difference in `docs/dev/known-differences.md`.
