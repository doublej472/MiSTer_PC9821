# XE10T unified timing capture: the core's run.

- Status: **WORK**
- Theme: capture-pending

Both `XE10T /ALL` captures are committed, from one binary: `docs/probes/XE10T-XE10.TXT` and
`docs/probes/core/XE10T-CORE-6b0325f8f-s5-ALL.TXT`. I/O writes and single-port reads agree within 2 %. Open:

- **Interrupt entry is quicker than the machine's.** PIT counts min/median/max, Xe10 then core:
  `IRQ0_ENTRY lat_pit` 5/5/7 and 3/3/3, `INT08_SOFT swint_pit` 7/8/10 and 7/8/8, `UNMASK_ENTRY unmask_pit`
  11/12/14 and 7/8/8. A software INT costs the same, so the difference lies between the request and the
  acknowledge. No software is known to need the delay, and adding one is a cost: the maintainer's decision.
- `/EGC`: the core's EGC reads are unpaced (T101).
- `/CPU`: `todo/cpu/cpu-outliers.md`. `/IO`: `todo/capture-pending/xe10-io-timing-egc.md`.

**Done when:** the interrupt entry is decided, and the probes it replaces (`gfxbench`, `gfxbenc2`, `egcplane`,
`grcgpace`, `ioprobe`, `idelat`, and probe2's `/WIPE` W1/W5/W6 and `/TIMEREF`) are retired with their citations
moved to XE10T rows. Do not carry their numbers over: they mishandle the ARTIC wrap, `gfxbench`'s text rows
sweep several windows, and `ioprobe` wrote wrong bytes.
