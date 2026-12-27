# `0x043B` bit 3 with no write.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

Bit 3 reads 1 after a write (F3 -> FB, F7 -> FF; `docs/probes/KIT2-XE10-RISKY-43B.TXT`). With no write it
moves, even between two reads in a row: `F3 F3`, `F3 FB`, `FB F3` and once `F1 FB` in the `PORT 043B` rows of
the `docs/probes/XE10CFG-XE10-*.TXT` files, F3 in `docs/probes/MEMSW-XE10-MEMSW0.TXT`,
`docs/probes/MEMSW-XE10-P6KEPT.TXT` and `docs/probes/SHADOWW.TXT`, but FB throughout in
`docs/probes/KIT1-XE10-CFG0.TXT`, `docs/probes/XE10T-XE10-AUDIT.TXT` and most PROBE2 dumps. The core reads FB,
or FF with bit 2 set. NP2kai returns only bit 2 (`io/necio.c:15-23`); MAME has a commented-out stub. Only bit
2 has a function (the 15-16 MiB space), so no software is known to be affected.

**Xe10 test:** a `/B3` section in `tools/hwprobe/risky`, with no write to 0x043B in the run, core first:

1. 65536 back-to-back reads; print how many have bit 3 clear, the number of changes and the longest run of
   each value.
2. The same, sampling PIT channel 0 and the vertical-sync bit (0x60 bit 5) with each read; print the rate per
   sync state and per eighth of the PIT period.
3. Repeat 1 with the L1 off and on, from a cold power-on, and after 10 minutes.

A steady fraction that follows a phase is a live signal. A random flicker that grows with warm-up is an
undriven line. Never clear means the earlier F3s came from what ran before those probes.

**Kit 13 (step 3):** steps 1 and 2 are settled: 65536 reads in a row all FB, and 0 clears in every sync
state and every eighth of the PIT period (`docs/probes/KIT13-XE10-P43B.TXT:26`, `:28`), as the core; the
first boot after the power cycle reads FB too (`docs/probes/KIT13-XE10-CFG1.TXT:17`). Step 3 (L1 off, cold,
after 10 minutes) stays, in the attended session.

**Kit 15:** the attended P43B runs were not made. The cold run needs the machine off for 10 minutes, and the
Xe10's SETUP may have no CPU cache item: none is in `docs/dev/bios-setup.md`, which lists every row seen on
the machine. The re-run splits them: `RUNP43B` (on for 10 minutes), `RUNP43C` (optional, after 10 minutes
off) and `RUNP43L` (only if SETUP shows a cache item). An L1-off run without SETUP needs a probe that sets
CR0.CD itself.

**Xe10 run:** `tools/xe10/rows/p43b.py` (P43B warm in batch XL0; P43BCOLD and P43B10M after a cold power-on, batch
XC).

**XL0, the warm leg** (`docs/probes/LNX-XE10-P43B.TXT`, under Linux, 110 min after boot): 0x043B reads FF (bit 2
set under Linux); bit 3 fell once, after 293 back-to-back reads (`O n=293 v=0xf7 us=938`), while every other bit
held for its 131 ms poll. Kit 13 read 65536 FB under DOS. Port 0x063F bit 3 flickered in the same session
(`todo/capture-pending/port-063f-bit3.md`). The cold legs (XC) stay.

**Done when:** the capture is committed, and either the core drives the bit from the named signal with a
fail-first row in `tb_pc9821_readback_sysports`, or the 0x043B comment in `pc9821_iobus.sv` cites the capture
as noise.
