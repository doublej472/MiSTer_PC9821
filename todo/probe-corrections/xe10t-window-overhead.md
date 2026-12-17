# XE10T timed windows: the fixed per-window overhead in gross store periods.

- Status: **WORK**
- Theme: probe-corrections

A
`time_call` window (`tools/hwprobe/xe10t/lib.inc` `time_call`) holds, besides the n accesses
and their shell, a fixed part (the opening `pit_read`'s two 0x71 reads, the call and the case's
set-up and the closing `pit_read`'s prologue): near-empty controls read about 11-14 PIT counts
(`ctl_pit=11/12/16`, `ctl_pit=13/14/22` in `docs/probes/XE10T-XE10.TXT`). Blocking accesses
subtract it through their control; posted stores take their period from the gross per unit,
so each carries O/n: under 1 ns at n = 8192 (XE10T), 4-5 ns at n = 1024 (/MISAL) and up to
about 9 ns at n = 512 (/RDLAT), the rows `pc9821_xe10_timing_pkg.sv`'s store constants and
`tb_pc9821_xe10_latency` and `tb_pc9821_grcg_present` take. Also, a window's ARTIC start is
sampled 3-4 I/O cycles after the edge `artic_sync` sees, close to one ARTIC period, so `art=`
carries a start error of up to one tick (plausible; the PIT column does not). Affected: the
Xe10 I/O timing mode's store prices, by a few ns. **Done when:** O is fitted from the
committed rows (the controls, or one store at two n), the decoder reports `(pit - O) / n`,
the store constants are refitted from it with their benches failing first on the old values,
and the per-unit figures under about 100 ARTIC ticks are taken from the PIT column.
