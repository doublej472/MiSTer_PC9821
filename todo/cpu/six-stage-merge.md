# The six-stage CPU: what its merge still owes.

- Status: **WORK**
- Theme: cpu

The vendored CPU is the fork's six-stage core with the PC-98 series (`docs/dev/z486-local-patch.md`
names the commit); the fork's `main` moves to that commit when the release merges it. Still owed:

(a) **To the fork** (comments only, then a re-vendor): `src/z486/paging_tlb.sv`'s header
`// 32-entry 4-way set-associative TLB with pseudo-LRU, plus a 256-entry direct-mapped sidecar TLB`
and its comments at :66 (`PLRU victim`) and :164 (`four-way TLB`) describe a geometry the module
does not have; the module is 32 sets x 2 ways with one LRU bit per set plus the 256-entry VIPT
sidecar (`docs/dev/z486-local-patch.md`, "Differences from the i486 the fork keeps").
(b) **The boot tier's `+FAST_MEM` constant** (`tests/pc9821/tb_pc9821_boot.sv`
`BOOT_CYCLES_FAST`) was measured on an earlier CPU; a `+FAST_MEM +REBASE_CYCLES` run of the
boot tier gives the current value.

**Done when:** (a) a re-vendor carries the corrected comments with an empty diff map; (b)
`BOOT_CYCLES_FAST` asserts the vendored CPU's `+FAST_MEM` count.
