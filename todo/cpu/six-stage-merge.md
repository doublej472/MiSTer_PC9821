# The six-stage CPU: what its merge still owes.

- Status: **WORK**
- Theme: cpu

1. In the fork, then re-vendored: the header of `paging_tlb.sv` ("32-entry 4-way set-associative TLB with
   pseudo-LRU") and two later comments ("PLRU victim", "four-way TLB") describe a geometry the module does not
   have. It is 32 sets x 2 ways with one LRU bit per set, plus the 256-entry sidecar
   (`docs/dev/z486-local-patch.md`).
2. In the fork, then re-vendored: the seven-line NO_ALLOC comment in `z486_pc98_preset.svh`, and the window notes in
   `z486_cache_map_pkg.sv` and `z486_btb_pf.sv`, are design narration with no cited source. Cut each to the
   external fact with its citation (the windows' behaviour: `docs/dev/` sections or captures), or remove it.

**Done when:** the comments are corrected through a re-vendor.
