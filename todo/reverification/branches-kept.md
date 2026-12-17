# Branches kept for a look.

- Status: **DECISION (OWNER)**
- Theme: reverification

Development branches that hold work neither merged nor tracked elsewhere (`docs/dev/lanes.md`, "Clean up
old lanes regularly"). All are far behind and would conflict in `pc9821_system.sv`,
`pc9821_iobus.sv` and the todo and trade files.

| branch | what it holds | proposal |
|---|---|---|
| `lane/th05-audio` | pcm86/opna state machines that never wait forever on a lost event; iobus lanes one step ahead with registered chip selects; a registered YM2608 clock enable (a LOCAL PATCH in `src/opna/`) | a todo item |
| `lane/timing-hygiene` | th05-audio's commits plus registered mount/eject, the HDI capacity behind two register stages, an `img_size` false path, a `jt12_div` enable patch | the non-reverted five, with th05-audio |
| `lane/sdram-perf` | SDRAM options, off (WRITE_CHAIN, REFRESH_TRIM, REFRESH_PAIR, PREACT_BANK, SDRAM_STATS), and fixes (DQM high through power-up, registered resp_valid strobes, an ADQM=0 gather with no byte enabled closes its row) | the fixes as a todo item, the options as trade rows |
| `lane/tv480i-revive` | interlaced TV output (VIDEO_TVI_EN, OSD "TV interlaced") | a trade row, or drop |
| `lane/egc-maskstep` | the two EGC produce steps share one `mask_step`, proved value-identical | a trade row |
| `lane/grcg-timing` | compile-time `--vram-machine-timing` / `--grcg-rmw-ns`, a diagnostic; overlaps trade T28 | a todo item, or drop |
| `lane/hdmi-native` | a patch of `sys/sys_top.v` plus `sys/vga_dbl.v`; breaks the frozen-`sys/` rule | upstream in Template_MiSTer, or drop |
| `lane/disk-mech` | the floppy mechanism model (deferred for its area) | stays as its record |
| `lane/z486-6stage-tlb8x4` | the 8x4 PLRU TLB on the six-stage core, an evaluation | a trade row, or drop |
| `lane/z486-revendor` | an M10K-saving re-vendor of an earlier CPU (trade T96) | drop: the CPU it patches is replaced |
| `lane/exittrim` | the SDRAM write exit trim held off; `docs/probes/GALF-SPEED.md`, "Build changes move the window", refutes its reason | drop |
| `lane/plat-dsp-cones` | registered ATAPI MSF products (superseded, trade T95) and HDI geometry products | drop after one look at the HDI half |
| `lane/cdda-msf` | the first MSF walk, superseded by the merged one (trade T95) | drop |

The branches `lane/contracts-all` and `lane/sim-snapshot` are tracked by
`todo/tooling/interface-range-contracts.md` and `todo/tooling/system-tier-snapshots.md`.

**Done when:** each branch above is merged, tracked by a named todo item or trade row, or deleted.
