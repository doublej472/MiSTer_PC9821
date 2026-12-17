# `0x043B` bit 3 with no write.

- Status: **CAPTURE-PENDING**
- Theme: reverification

Bit 3 reads 1 after a write (F3 -> FB, F7
-> FF, `docs/probes/KIT2-XE10-RISKY-43B.TXT` rows `F3`/`F7`), but with no write it is not always
1. Reads that returned bit 3 = 0: `MEMSW-XE10-MEMSW0.TXT:111` `043B=F3`,
`MEMSW-XE10-P6KEPT.TXT:111` `F3`, `SHADOWW.TXT:111` `F3`, `XE10CFG-XE10-CFGF1.TXT:17` `F3 F3`,
`-CFGSND.TXT:17` `F3 F3`, `-CFGRB.TXT:17` `F3 F3`, `-CFGEND.TXT:17` `FB F3`,
`XE10Y-XE10-RUN3-APER2.TXT:80` (`RESTORE CELLS P043B was=FB now=F3`); `-CFGSNX.TXT:17` reads
`F1 FB` (bit 1 also 0, bit 3 set on the second read). Every `PORT` row is two reads in a row and
several differ (`F3 FB` in CFG0/CFGF0/CFGF3/CFGS1B, `FB F3` in CFGEND), so within one run the
bit moves between two consecutive reads: it is not a boot-time or write-time state. Reads that
returned FB throughout: the `:111` line of most PROBE2 dumps (R10, RDBACK, TIME, TRS, VSYNC,
...), `KIT1-XE10-CFG0.TXT:17` `FB FB`, `-CFG0B.TXT:17` `FB FB`,
`KIT2-XE10-RISKY-43B.TXT:3` `ASFOUND 043B=FB FB`, `XE10T-XE10-AUDIT.TXT:53` `v=FB v2=FB`,
`XE10Y-XE10-APER.TXT:80/139` `FB`. Writes are not what clears it: the three write rows that read
back FB after 0xF3 and 0x00 writes show bit 3 set. The core always reads FB (bit 2 clear) or FF
(`pc9821_iobus.sv`: `hit[HX_043B]: lane_rdata = sys16m_en ? 8'hFB : 8'hFF;`). References model
no bit 3: NP2kai stores `dat & 0x04` and returns it (`io/necio.c:15-23`, so reads 00/04); MAME
maps 0x0438-0x043B only as a commented-out `access_ctrl` stub (`src/mame/nec/pc9821.cpp:738`);
neither says what bit 3 follows. The decode and memory map do not depend on it (bit 2 alone
selects the 15-16 MiB space,
`pc9821_memory_subsystem.sv:230` `The 15-16 MiB system window is on while port`), so no software
is known to be affected. **Test (Xe10):** extend `tools/hwprobe/risky` with a `/B3` section (the
`/43B` section's as-found read is the model, `risky.s` `item_43b`; no write to 0x043B anywhere
in the run, so the as-found state is kept): (1) 65536 back-to-back `in al,dx` reads of 0x043B
into a buffer, then print the count of reads with bit 3 clear, the number of transitions and the
longest run of each value; (2) the same loop with the PIT channel 0 count (port 0x71, latched by
0x43) and the GDC vertical-sync bit (0x60 bit 5) sampled at each read, and print the bit-3 rate
per vsync/non-vsync and per PIT phase (8 bins); (3) repeat (1) after a WBINVD with the L1 off
(CR0 CD) and on, and (4) after a cold power-on and after 10 minutes warm, since the clearing
captures are sparse across sessions. Record counts, not single reads; decode in
`risky_decode.py`. Meaning: bit 3 clear on a stable fraction that follows vsync or a PIT phase =
a live signal (name it from the phase; model it from the device that drives it); a random
flicker that rises with warm-up = an undriven or marginal line (leave the core at 1; add a line
to `docs/user/troubleshooting.md` known issues if any title checks it); never clear in 4 x 65536
reads = the earlier F3s came from the other probes' state (find what ran before them: the F3
files are the PROBE2 `/MEMSW`, kit-1/kit-2 `XE10CFG` runs and the `/CELLS` restore). **Done
when:** the `/B3` capture is in `docs/probes/` and either (a) the bit follows a named signal and
the core drives it from the matching core signal, with a bench in
`tb_pc9821_readback_sysports.sv` whose expected 0x043B values are the capture's (fail-first
against the constant FB/FF), or (b) the bit is shown to be noise and this item is closed, the
capture cited from the 0x043B comment in `pc9821_iobus.sv`.
