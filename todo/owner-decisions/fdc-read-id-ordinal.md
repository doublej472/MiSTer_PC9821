# FDC READ ID ordinal after SEEK or RECALIBRATE.

- Status: **DECISION (OWNER)**
- Theme: owner-decisions

After a SEEK or
RECALIBRATE the core's READ ID answers the first header (crcn = 0); NP2kai sets crcn = 1, so its
next READ ID answers the second. Taking NP2kai's value as is makes READ ID after SEEK on a
one-header D88 track fail, in NP2kai's own walk (`diskimage/fd/fdd_d88.c:507-547`) and in
`tb_pc9821_fdc_seek_track` S1; it needs the ordinal wrapped by the track's header count in the
medium (which also touches `tests/pc9821/pc9821_fdd_media_ref.sv`). The real chip answers the
next header passing the head, which neither model times. **Done when:** the owner keeps 0
(recorded as a divergence in `pc9821_fdc.sv`, as now) or takes NP2kai's 1 with the wrap, and, if
the hardware answer is wanted, an Xe10 READ ID after SEEK row (the same binary on the core
first) is captured.
