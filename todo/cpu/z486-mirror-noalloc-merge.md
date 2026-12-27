# Merge the z486 0xFA0000 mirror fix and push its fork branch.

- Status: **WORK**
- Theme: cpu

While 0x043B bit 2 is clear (power-on and DOS, `docs/probes/KIT2-XE10-RISKY-43B.TXT:5`) the core mirrors
0xA0000-0xFFFFF at 0xFA0000-0xFFFFFF. z486 classed that range DIRECT, so code run from VRAM or the E plane through
the mirror stayed in the I-cache after a store through the low alias, a GDC draw or a page flip.

The fork's branch `vram-mirror-noalloc` (844f4a9 on bfed818, not pushed) adds a window mirror (`MIRROR_ENABLE`,
`MIRROR_OFFSET`; the preset uses 0xF00000): 0xFA0000-0xFBFFFF and 0xFE0000-0xFE7FFF are NO_ALLOC, the rest stays
DIRECT as its low copy. `lane/z486-mirror-noalloc` (head 7ee116fb4) vendors it, extends `tb_pc9821_vram_code`
(16 failures before, pass after) and updates the docs. Follow-up: also classify the always-active PEGC linear
VRAM mirror `0xFFF00000-0xFFF7FFFF` (`ALIAS1` in `pc9821_memory_subsystem.sv`) as `Z486_CACHE_NO_ALLOC`.

Gates: the fork's `test-release` (x87 run by hand once the SingleStepTests data was linked), Dhrystone CPI 1.653
unchanged; in the core 516/516 benches, boot golden 1722164, `check_z486_patch_diff` against 844f4a9; 6 seeds of
`base`: 3 deployable, best seed 3 (clk_sys -5.125, hdmi +0.134), seed 5 below the floor (-0.479). No matched
sweep of the unchanged tree was run.

**Done when:** the owner approves the merge, the lane merges, a core that vendors 844f4a9 passes
`mister_regress.py --go`, and then the fork branch is pushed with the owner's approval.
