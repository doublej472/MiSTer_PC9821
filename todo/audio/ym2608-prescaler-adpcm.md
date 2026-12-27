# The ADPCM-A and ADPCM-B rates do not follow the YM2608 prescaler.

- Status: **VERIFIED (HW)**
- Theme: audio

The prescaler selects 0x2D-0x2F change the FM, timer and SSG rates, but `jt12_div` counts the two ADPCM
enables from the master clock, so they keep their /6 rates at /3 and /2. On the Xe10 both follow the prescaler,
as the die does (YM2608-LLE, `prescaler_latch`) and as ymfm does (both ADPCM engines once per FM sample). No PC-98
driver is known to write the selects.

The Xe10 (`docs/probes/LNX-XE10-SND-PRESC-decode.txt`, /6 taken from D6B, the /6 block after the other selects;
the core's run of the same script, `snd86core.py presc`, keeps every ADPCM row at 1.000):

| row | /3 against /6 | /2 against /6 | core |
|---|---|---|---|
| Timer A, 256 counts | 0.500 | 0.331 | 0.501, 0.333 |
| BD length at -20 dB | 0.488 | 0.315 | 1.000 |
| RIM length at -20 dB | 0.492 | 0.313 | 1.000 |
| HH length at -20 dB | 0.588 | 0.506 | 1.000 |
| BD lowest spectral peak | 45 -> 90 Hz | 45 -> 127 Hz | 45 Hz |
| ADPCM-B EOS from memory (start 0, stop 8) | 0.630 | 0.517 | 1.001, 0.999 |

The EOS ticks (1523, 955, 773) fit a fixed 387 ticks plus 1136 ticks divided by the prescaler within 7 ticks.
HH's noise tail and the capture's 20 kHz band blur its length; its -20 dB time still shrinks. The BRDY rows do not
measure the chip: the tool's loop was slower than the byte take (221 ARTIC ticks a round, BRDY already set at every
first poll), so they read 1.000 everywhere.

The run's first /6 block (D6) is drowned for 3.2 s by full-scale noise below 100 Hz, from the run's first
prescaler writes (2F, 2D, the first of the session) to the rhythm dump after BD; the D6B block is clean. It is
unexplained and is the reason for a rerun.

Also at /2 the FM channel reads 6.0 dB lower than at /6 and /3 (`FM_D2 dbfs=-37.29` against -31.28); the SSG does
not change; the core does not change either.

**Done when:** the ADPCM enables derive from the prescaled clock (`clk_en`, so the 666 kHz enable is every second
FM enable) in a LOCAL block recorded in `docs/dev/opna-vendoring.md`, with a fail-first bench holding the table's
ratios; `tb_pc9821_opna_cen` changes with it (it holds the enables against upstream's form), and the memory
handshakes in `jt08_adpcm_drvB.v`, which count `cen`, are checked at the faster rates. The /2 FM level gets its
own item if a driver is found that uses /2.
