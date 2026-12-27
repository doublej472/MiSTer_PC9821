# Branches kept for a look.

- Status: **WORK**
- Theme: reverification

**Settled, row by row; no owner decision is left.** `lane/egc-maskstep`: refused, recorded as a refused trade
row and the branch deleted: over six seeds it frees no ALMs in the whole design and puts one seed below the
`pll_hdmi` floor. `lane/disk-mech`: T117, the seek time matched to the Xe10 erring faster, is taken after
this release, under a device-timing option to be added (`todo/owner-decisions/trade-rows-raised.md`), and the
branch is a starting point for `todo/storage/disk-mechanics.md`. `lane/exittrim`: deleted, since its
reason is refuted.

Development branches with work that is neither merged nor tracked elsewhere (`docs/dev/lanes.md`, "Clean up
old lanes regularly"). All are far behind and would conflict in `pc9821_system.sv`, `pc9821_iobus.sv` and the
trade file.

| branch | what it holds | proposal |
|---|---|---|
| `lane/egc-maskstep` | the two EGC produce steps share one `mask_step`, proved value-identical (`egc_mask_step`). Seeds 2-7: EGC about 58 ALMs fewer, total ALMs flat, `pll_hdmi` one seed of six below the -0.35 ns floor (base: none) | a trade row |
| `lane/disk-mech` | the floppy mechanism model (deferred for its area) | stays as its record |
| `lane/exittrim` | the SDRAM write exit trim held off; `docs/probes/GALF-SPEED.md`, "Build changes move the window", refutes its reason | drop |
| `lane/z486-readports` | the fork's scratch `readports` branch vendored (cadf5a1, 9f4ccf397): the MMU request takes its segment from its requester, and the string-store reuse reads ES's base. Seeds 2-13 against base (seed 11 of the change did not finish; `rp-base-20261221-192836`, `rp-base2-20261221-210014`, `rp-change-20261221-192858`, `rp-change2-20261221-210038`): `clk_sys` unchanged, too little area freed to be worth merging | not merged; drop with the fork branch |

**Done when:** each branch is merged, tracked by a named todo item or trade row, or deleted.
