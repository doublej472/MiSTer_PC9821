# XE10T unified timing capture: the core's run.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

One binary,
`tools/hwprobe/xe10t` (`XE10T /ALL`), covers the CPU identity, the unmeasured I/O writes, 16-bit
port reads, TRAM/CG cost, the `0xA6` drain, IRQ entry and OPNA BUSY. The Xe10 `/ALL` run is
committed (`docs/probes/XE10T-XE10.TXT`, 536 lines, every section from ID to RESTORE, no freeze;
header `sha=bb80c006ddfe967e crc=CEDE7589 size=25982`). An EGC even/odd alternation in `/IO`
freezes the machine, so that row is left out, and each device row commits a `ROW` line first.
Not yet run: the core's `/ALL` (`docs/probes/core/` holds only the OPNA, AUDIT, FDC2 and
IOT-CORE-*XE10T-IO runs; the IOT-CORE `/IO` runs are of a later build, 45520 bytes, and compare
with `--force`). **The binary must be the machine's:** the decoder compares captures of one
binary only, and the current source does not build it. The tree at commit `1b2736911` does: build
`tools/hwprobe` from `git archive 1b2736911` (`make -C tools/hwprobe xe10t/xe10t.com`), then
`xe10t_decode.py docs/probes/XE10T-XE10.TXT --binary <that .com>` prints `MATCHES the capture`.
**Core run:** boot DOS with that `XE10T.COM` on a writable drive, OSD I/O
timing Xe10 (the setting the machine rows are compared at; `status[79] = 1`) and CPU Speed Full,
then `XE10T /ALL /TAG <core build id>` with no `/QUICK` (the machine ran the default 5 repeats),
or `RUNXE` (`tools/hwprobe/xe10t/RUNXE.BAT`); about a minute, no prompts, no keys. Check the
capture's END lines, every RESTORE `OK`, CAL `verdict=OK` and the DONE CRC, commit it unmodified
as `docs/probes/core/XE10T-CORE-<build>-ALL.TXT` with a row in `docs/probes/core/README.md`
(build, seed, the OSD settings), and compare with
`python3 tools/hwprobe/xe10t/xe10t_decode.py docs/probes/XE10T-XE10.TXT <core capture>`. The
`/IRQ` section has a machine answer waiting for it: `IRQ0_ENTRY lat_pit=5/5/7`,
`INT08_SOFT swint_pit=7/8/10`, `UNMASK_ENTRY unmask_pit=11/12/14` in PIT counts (min/median/max,
`XE10T-XE10.TXT:423-432`; the PIT runs 8 counts per ARTIC tick, `CAL ratio=8.0002`). The core's
entry latency follows the comparison: a core median more than one PIT count (about 0.4 us) off
the machine's is a new item against the PIC/PIT-to-CPU path or the CPU's INT sequence (`todo/cpu/cpu-outliers.md`
records the INT/IRET outliers, which would put the core above); within one count a bench pins
it. The same run supplies the core side of `/EGC` against the machine's
`XE10T-XE10.TXT:172-219` (the decoder's net per unit: `EGCWP1`-`EGCWP4` 168.5 ns gross, flat
over 1-4 planes, with a posted-write plateau out to 8 nops; `EGCR` 698.2 gross / 679.1 net;
`EGCRW` 909.2 / 890.1, flat over 0-16 nops; the plane-serial EGC, `docs/dev/trade-candidates.md`
T41; T101 paces the read at the machine's rate, `todo/owner-decisions/trade-rows-raised.md`) and of `/CPU` (`todo/cpu/cpu-outliers.md`). Reading the
EGC result: a core `EGCR`/`EGCRW` near 263.9 ns net is the unpaced engine T41/T101 describe (so
T101's input is now measured by the same binary, not only `EGCP.TXT`); `EGCWP1`-`4` must stay
flat over planes and not exceed the machine's gross. `todo/capture-pending/xe10-io-timing-egc.md`'s `/IO` comparison in Xe10 timing
already has a core run (`docs/probes/core/IOT-CORE-XE10-XE10T-IO.TXT`) and waits on its new rows
(`todo/capture-pending/xe10-io-timing-egc.md` (a)).
`INT08_SOFT` and `UNMASK_ENTRY` are not the CPU-only part of `IRQ0_ENTRY`: their intervals
include `pit_read`'s own two 0x71 reads and return path (`INT08_SOFT swint_pit=7/8/10` exceeds
`IRQ0_ENTRY lat_pit=5/5/7`, `docs/probes/XE10T-XE10.TXT:426-427`), so the comparison is judged
on `IRQ0_ENTRY`, or on the soft rows less a measured `pit_read` tail.
**Done when:** `XE10T /ALL` has run on the core (the machine's binary), the
decoder's `.expect` file
(`xe10t_decode.py docs/probes/XE10T-XE10.TXT --emit-expect docs/probes/XE10T-XE10.expect`) and
its analysis are in `docs/probes/`, the core's `/IRQ` and `/EGC` rows are compared with the
machine's and a bench (fail-first against a core entry latency outside the machine's min..max,
expected values the three `/IRQ` rows above) cites them, and the timing probes it supersedes
(`gfxbench`, `gfxbenc2`, `egcplane`, `grcgpace`, `ioprobe`, `idelat`, `probe2`'s `/WIPE`
W1/W5/W6 and `/TIMEREF`: `tools/hwprobe/xe10t/README.md`) are retired with their citations moved
to the `.expect` file's XE10T rows. Their own rows are not transcribed: their ARTIC deltas
mishandle the counter wrap (`gfxbenc2`/`egcplane` take an unmasked 24-bit delta;
`egcplane`/`gfxbenc2`/`grcgpace`/`idelat` double-count a low-word wrap; `probe2` ignores the
24-bit wrap), `gfxbench`'s TRAM(A0000)/ATTR(A2000) rows sweep 32 KiB across several windows
rather than text RAM, and `ioprobe`'s write rows write the PIT count's low byte (`todo/capture-pending/xe10-io-timing-egc.md`).
