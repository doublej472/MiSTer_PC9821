# The graphics GDC's figure start: a timed row for GCHRD and FIGD.

- Status: **CAPTURE-PENDING**
- Theme: video

A GCHRD starts 2.24 us after its command with DRAWING clear until then (`pc9821_gdc2.sv`
`GCH_START_NS`; `docs/dev/trade-candidates.md` T103; `tb_pc9821_gdc2_grcg_off` CHECK 5-6), sized from
XE10L `/GDCRUN`'s GCH_D0 and GCH_IDLE rows (`docs/probes/XAUTO2-XE10-GDCRUN.TXT:261-293`) at
XE10T's I/O times: the status reads clear through the third GDC-port access after the command and
set by the fifth. The rows bracket the rise; they do not time it: the D0 st read and the IDLE row's
third poll both fall about 2.24 us after the command and read set and clear, so the core meets
one of them. GDCTIME's GCHRD rows do not show the 2.24 us as extra command-to-idle time
(`docs/probes/gdc-conformance/xe10-2.5MHz/GDCTIME.CSV` GCHR_001x001 14.0 net PIT ticks against
FIGD_DOT's 16.0), and that suite's wait rule is not in the repo. A FIGD reads DRAWING at its
command (`GDCFIFO.CSV` DRAW_BURST) and starts at once on the core; when its first dot lands is not
measured. The GCH_D104US row's exact split (R and G 14 of 28 words) also needs the figure draw at
the machine's rate, T98 (`--gdc-fig-pace`, 0 in every preset). **Next:** a `/GDCRUN` row that
polls 0xA0 from the command write and records the PIT count at the first DRAWING read, for a
GCHRD and for a FIGD line, several runs, with the GRCG turned off at known times after each to
place the first dot.
DRAWING is not a valid end-of-draw wait on the machine (P1): GCH_D104US waits twice for `(status
& 0C) == 04` after the GRCG-off and then reads DRAWING set, with only 14 of 28 words drawn
(`docs/probes/XAUTO2-XE10-GDCRUN.TXT:268` `X GDCRUN GCH_D104US st=0C`, run 1 the same), so bit 3
reads clear at moments inside a running GCHRD, and "GCH_IDLE" (after DRAWING clears) turns the
GRCG off before the first unit, as GCH_D0 does. The core's `GCH_START_NS` model rests on DRAWING
staying clear only before the start; the timed row logs every bit-3 transition with PIT stamps
from the command to 1 ms (GCHRD and FIGD) and the poll count of each idle wait, and GDCFIG's
generator waits for DRAWING to set before it waits for idle (its last character's GRCG coverage
depends on that timing today).
**Done when:** the delay is that row's figure (a fail-first
`tb_pc9821_gdc2_grcg_off` row with the PIT time), and FIGD's first dot follows its row.
