# XE10T timed windows: the fixed overhead inside the gross store periods.

- Status: **WORK**
- Theme: probe-corrections

A `time_call` window (`tools/hwprobe/xe10t/lib.inc`) holds a fixed 11-14 PIT counts besides its accesses
(`ctl_pit=11/12/16`, `ctl_pit=13/14/22` in `docs/probes/XE10T-XE10.TXT`). Reads subtract it; posted stores do
not. Each store period is therefore too long by under 1 ns at n = 8192, 4-5 ns at n = 1024 (`/MISAL`) and up
to 9 ns at n = 512 (`/RDLAT`). The store constants of `pc9821_xe10_timing_pkg.sv`, `tb_pc9821_xe10_latency`
and `tb_pc9821_grcg_present` carry it. The ARTIC column may also start up to one tick late; the PIT column
does not.

**Done when:** the overhead is fitted from the committed rows, the decoder reports `(pit - O) / n`, the
constants are refitted with their benches failing first, and figures under about 100 ARTIC ticks come from the
PIT column.
