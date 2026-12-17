# The `0x09A0` query at 31 kHz: indices 04, 07, 08, 09 and 0x0D.

- Status: **CAPTURE-PENDING**
- Theme: video

Now:
`gdc_ff2_query` (`pc9821_iobus.sv`) ORs the GDC clock bit 1 into every index but 0x0A
(`gdc_ff2_query = (idx == 8'h0A) ? ret : (ret | {6'b0, s[8], 1'b0});`; `s[8]` is `gdc_clock[1]`,
set by a 0x6A write of 0x84/0x85 and `s[7]` = `gdc_clock[0]` by 0x82/0x83 in `pc9821_crtc.sv`).
NP2kai does the same for all indices (`io/gdc.c` `gdc_i9a0`, `ret |= (gdc.clock & 2)` after the
switch; index 09 returns `gdc.clock & 1`, 04 `mode2 & 1`, 07 `mode2>>2 & 1`, 08 `mode2>>3 & 1`,
0A `analog 256`, 0D `analog 256E`; clock writes `io/gdc.c` `case 0x82..0x85`). The Xe10
contradicts it at 0x0A only: `docs/probes/XAUTO2-XE10-RAST2.TXT`
`STATE RAST2 mode=48 ... q0A=01` and `mode=31 ... q0A=00` (same BIOS 0x6A traffic on the core
reads `q0A=03`/`02`, `docs/probes/core/XAUTO2-CORE-RAST2-fbd1d1a7-s10.TXT`, so the core's clock
bits are set there; on the Xe10 that they are set is an inference, never read). Every other
index on the Xe10 was read only in 24 kHz / 16-colour states with the clock bits unknown
(`STATE ID q04=00 q07=00 q08=00`; `STATE PKAB q04=01`, `STATE MISAL2`). So the Xe10 may mask the
bit only at 0x0A, at every index (the bits then do not appear in the query at all), or the bits
were never set. Software: none known reads these indices at 31 kHz. Core pins:
`tb_pc9821_readback_sysports` ("P1 clock bit 1 ORs into the answer", index 0x0A cases),
`tb_pc9821_gdc_port_reads`. **Xe10 test:** extend `vc_mstate`
(`tools/hwprobe/xe10t/sec_vcom.inc`, used by `/RAST2`, `/GDCM`, `/GDCRUN`, `/GVST`; the
`STATE RAST2 mode=48` and `mode=31` rows come from it, after `INT 18h AH=30h BH=31` and `BH=21`)
so each STATE row also prints `q00= q04= q07= q08= q09= q0B= q0D=` through `query9a0` (OUT 0x9A0
idx, OUT 0x5F, IN 0x9A0), beside the existing `q0A=`. For the clock bits not to rest on BIOS
inference, run in `/RAST2` after the mode=31 row (the existing run restores state afterwards;
add the restore lines to `rs_line` as the section does): OUT 0x6A 0x83 and 0x85, print the seven
queries as `STATE RAST2 clk=11`; 0x82 and 0x85 as `clk=10`; 0x83 and 0x84 as `clk=01`; 0x82 and
0x84 as `clk=00`; restore the as-found clock (read back from index 09 and the mode=31 row's
clock state first). Run with `XE10L /RAST2 /O RAST2.TXT`, the same binary on the core, commit
the capture under `docs/probes/`. Reading: (a) q09/q04/q07/q08/q0D carry 02 with clock[1] set
and 00 with it clear -> the OR holds at every index except 0x0A: keep the code, add the
per-index rows to the benches; (b) bit 1 absent everywhere -> drop the OR (NP2kai's is wrong, as
the 0x0B/0x0A cases already show); (c) bit 1 appears at some indices only -> a per-index mask in
`gdc_ff2_query` from the table; (d) q09 reads 00 at `clk=11` -> the Xe10 does not hold clock[0]
writes and the state bits must be cut. Index 00 and 0B (constant FF) confirm the OR does not
apply there. **Done when:** the capture is in `docs/probes/` and `gdc_ff2_query` follows its
rows for indices 00/04/07/08/09/0B/0D, with a fail-first case per changed index in
`tb_pc9821_readback_sysports` (expected values from the capture rows; it must FAIL on the
present OR) and `tb_pc9821_gdc_port_reads` kept; the core re-runs the same binary and its rows
match the Xe10's.
