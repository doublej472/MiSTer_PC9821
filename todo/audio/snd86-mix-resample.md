# The -86 word's re-sampling into the 2.4576 MHz mixer leaves a rising floor near -68 dB at 20 kHz.

- Status: **UNVERIFIED (INFERRED)**
- Theme: audio

`tb_pc9821_snd86_lineout` measures what is left over 0-24 kHz after a tone is fitted at the 48 kHz output: -84
to -87 dB for tones under 3 kHz, rising about 6 dB per octave to -68.3 dB (FM, 20 kHz), -68.9 dB (SSG, 20.8
kHz) and -68.7 dB (PCM, 19.3 kHz). With the right channel fed the negated signal, left + right leaves 2-3 LSB
at 1 kHz and 31-37 LSB at 16-20 kHz.

A floor that follows the frequency and not the source points to timing error. The word changes at 499.2 kHz
and is taken once per 2.4576 MHz mixer frame through `pc9821_sample_cdc`, so each step lands up to one frame
(407 ns) late. The Xe10 has no such path. Affected: a small floor under loud high tones, inaudible there.

**Done when:** a bench taps the word before and after the crossing and locates the floor, and it is either
recorded as accepted, or a phase-correct re-sampling (as `pc9821_audio_interp` does for CD-DA) is raised to
the maintainer as an area trade.
