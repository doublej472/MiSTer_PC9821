# HDI capacity: two multiplies in one clk_sys cycle, and no bench at the earliest completion.

- Status: **WORK**
- Theme: storage

In `pc9821_hdd_image` the HDI capacity's geometry is `geom_sh = sectors/track x heads`, then
`geom_sectors = geom_sh x cylinders`. Both are combinational in one cycle, a DSP feeding a DSP, ahead of the
single `pc9821_static_stage` (`u_geom`) that registers the product. The header words fill those fields (words
10, 12 and 14) while the probe runs. The engine delivers a sector's words in address order, at most one per
cycle, and completes after the last word. So the products have many cycles to settle before `hdi_take` reads
them.

**The change** was built and benched on `lane/plat-dsp-cones` (commit 4c9182b30, deleted with its branch).
`geom_sh` gets its own register, so each multiply has its own cycle. With the stage after it, the product
then trails the header fields by two edges. That adds no guest-visible cycle.

**Bench case:** a stub probe in `tb_pc9821_hdi_img` delivers only the 16 header words, one per cycle, and
completes in the next cycle. That is two edges after the cylinders word, the earliest completion an in-order
walk allows. Six remounts in a row change one field at a time (17/2/2, 17/2/3, 17/5/3, 63/5/3, 63/16/7 with
HeaderSize 4096, then 63/16/7 with HeaderSize 8192). The file is 4096 + 1 MiB. Each mount must load
NP2kai's total, cylinders x sectors x surfaces (`fdd/sxsihdd.c`), clamped to the sectors after the header:
68, 102, 255, 945, 2048 and 2040. Two mutations should fail it: a third register stage, and products that do
not update while the probe runs.

**Done when:** each multiply has its own cycle and the static stage's check covers the two-stage depth, and the
bench case passes and kills both mutations.
