# The ADPCM-A and ADPCM-B rates do not follow the YM2608 prescaler.

- Status: **UNVERIFIED (INFERRED)**
- Theme: audio

The core honours the 0x2D-0x2F prescaler selects for the FM, the timers and the SSG
(docs/dev/opna-vendoring.md, `tb_pc9821_opna_presc`), but the vendored `jt12_div` counts the
ADPCM-A and ADPCM-B enables (`clk_en_666`, `clk_en_111`, `clk_en_55`) from the master clock
alone, so the rhythm and the ADPCM-B unit keep their /6 rates at /3 and /2. The die runs every
unit from the one prescaled clock (YM2608-LLE `fmopna_impl.c` prescaler_latch), and ymfm clocks
both ADPCM engines once per FM sample (`ym2608::clock_fm_and_adpcm`), so at /3 and /2 the drums
and an ADPCM-B stream would play 2x and 3x faster on the machine. No PC-98 driver known writes
the selects. **Xe10 capture:** none; a rhythm key-on's length at /6 and at /2 (the
`XAUD` line-out session's PRESC rows play nothing) would confirm it. **Done when:** the ADPCM
enables derive from the prescaled clock (the ADPCM-B memory handshakes in `jt08_adpcm_drvB.v`
count `cen` and need checking at the faster rates), with a fail-first bench, or the capture shows
the rates fixed.
