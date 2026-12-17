# The -86 PCM's start latency against the YM2608, measured at two rates only.

- Status: **CAPTURE-PENDING**
- Theme: audio

The XUNI ONSET rows (`docs/probes/XUNI-XE10-decode.txt` "Line out", board B1) read the PCM's onset
after an FM key-on written with it at 1.29, 1.29 ms (44.1 kHz) and 11.37, 11.58 ms (4.13 kHz) on
the Xe10, 0.94, 0.94 and 5.73, 5.75 ms on the core (the core's 4.13 kHz rows carry the onset
window's error the decode corrects for the Xe10, about 1 ms late). The core's own delay is its DAC
filter's
group delay and the first sample tick, about 25 source samples. The Xe10's extra is 0.35 ms
(about 15 samples) at 44.1 kHz and about 5.7 ms (about 24 samples) at 4.13 kHz: not one count of
samples, and with two rates a fit of a constant plus a sample count has no degree of freedom left
to test it. The two 4.13 kHz rows also differ by 0.21 ms, near one sample period (0.24 ms) (the
board's sample clock is free-running: XAUTO2 `st0=41`). The FIFO's drain is not
where the difference lives at 44.1 kHz: DRAIN CAL (`docs/probes/XUNI-XE10-PCMOVF1.TXT:14-21`
against `docs/probes/core/XUNI-CORE-6fe99a325s10-PCMOVF1.TXT:14-21`) empties 4096 bytes 5 ARTIC
ticks (16 us) later on the Xe10, the longer runs by the two crystals' 260 ppm, so the guest-visible
consumption matches and the extra is on the output side; no drain timing exists at 4.13 kHz.
The core models no extra delay until a capture fixes its form.
**Done when:** an ONSET row at every rate index 0-7, 8 trials each with the start swept across the
sample-clock phase, plus DRAIN CAL at rate index 7, gives the Xe10's delay as a function of the
rate; a delay that fits one form lands with a fail-first bench on those rows (output-side, the
guest-visible drain kept as the captures read it), and one that does not is recorded here as
measured and not modelled.
