# Re-run xe10t CHASE64 and /TEXT.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The committed CHASE64 row chases an all-zero buffer, so it times one L1-resident self-loop, not a
stride-64 chase over 64 KiB: `docs/probes/XE10T-XE10.TXT:51` (`art=179/180/180`, about 27.6 ns a
load) is L1-hit speed. The `/TEXT` of that run left the CG code latches at 0x4421 while its RESTORE
line reported the default 00, which can affect later sections of an `/ALL` run. Both are fixed in
the probe: `XE10K` (the v2 harness) runs CHASE64 before the rows that overwrite its chain
(`tools/hwprobe/xe10t/sec_cpu.inc`), and `/TEXT` puts the latches back to 00
(`tools/hwprobe/xe10t/sec_gfx.inc`). **Test:** `XE10K /CPU` and `/TEXT` on the core, then the Xe10. **Done when:** both captures are committed
and every claim citing the old CHASE64 row cites the new one.
