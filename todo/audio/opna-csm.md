# CSM mode (0x27 bits 7-6 = 10) misses key-ons and can leave a note on.

- Status: **VERIFIED (HW)**
- Theme: audio

In CSM mode, timer A keys channel 3 on and off by itself. The vendored jt12 differs from the die model
(YM2608-LLE `fmopna_impl.c:962-987`, `:1523`, `:1636`, `:1662`) in three ways. They were measured by running
the same register writes through both:

- the die keys channel 3 when timer A is loaded, and again at each overflow; the core keys it at overflows only;
- with timer A at 3FF the core's key stays on after the timer is stopped; the die releases it;
- the die folds TL into the envelope at a CSM key-on and takes TL as 0 at the output; the core adds TL at the output as usual.

Upstream jt12 a91e893 ("CSM implemented") addresses all three in `jt12_kon`, `jt12_reg`, `jt12_mmr`,
`jt12_timers`, `jt12_top` and `jt12_eg`. Ported here as it is, it does not match the die on the six-channel
chip: the TL fold is lost and the note plays at full level. It needs its slot alignment checked for six channels.

The Xe10 confirms the first two (`docs/probes/LNX-XE10-SND-CSM-decode.txt`; the core's run of the same script,
`snd86core.py csm`, differs in both):

- CNT: 9 key-on pulses per run, the first 2.4 ms before the first overflow's poll, at the load; the core 8, from the
  first overflow (`onsets_ms_from_load` -2.4,16.1,.. against 16.9,35.4,..), at NA 000 and 200 alike.
- REL: at NA 3FF the tone stops when the timer is stopped with CSM kept (0x27 <- 80: `REL_STOP` -97.6 dBFS, the
  floor); the core holds it (-18.1 dBFS, the level of `REL_RUN`). Stopped straight to 00 (`REL00_STOP`), both
  release.
- TLF: the CSM pulse's level follows TL as a normal key's does on both (TL 10: -12.1 dB on the Xe10, -11.9 dB on
  the core), so the fold is not audible in a pulse's peak.

**Affected software:** none known. **Linux test:** `csm`, in `tools/xe10/snd86/scripts/` ([`docs/dev/xe10-linux.md`](../../docs/dev/xe10-linux.md#sound-board-rows-snd86)).

**Done when:** a fail-first bench with the die model's output and the Xe10's counts covers the load key-on and the release after a stop (and the TL fold, from the die), and `docs/dev/opna-vendoring.md` lists the change.
