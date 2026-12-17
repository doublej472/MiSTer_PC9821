# The -86 word's re-sampling into the 2.4576 MHz mixer leaves a rising floor near -68 dB at 20 kHz.

- Status: **UNVERIFIED (INFERRED)**
- Theme: audio

`tb_pc9821_snd86_lineout` reads, at the 48 kHz output, what its least-squares fit of a tone leaves
over 0-24 kHz: -84 to -87 dB re the tone for tones under 3 kHz, rising about 6 dB per octave to
-68.3 dB for FM at 20 kHz, -68.9 dB for SSG at 20.8 kHz and -68.7 dB for the PCM at 19.3 kHz,
alike for all three sources. A floor that tracks the tone's frequency and not its source is the
signature of timing error: the -86 word crosses from `clk_sys` to `CLK_AUDIO` through
`pc9821_sample_cdc` (`docs/dev/clock-domains.md` row A1) and is taken once per 2.4576 MHz mixer frame,
neither of which is locked to the YM2608's enable, so each step of the word lands up to one frame
late. The same bench feeds the right channel the negated signal and reads left + right at the
output: 2-3 LSB at 1 kHz, growing with the tone to 31-37 LSB at 16-20 kHz, a sample-time
difference between the channels of a few tens of ns although both words cross together. The Xe10 has no such path (its line out is one analog sum). Affected: a noise floor 68 dB
under a full-scale tone at the top of the band; inaudible under the tone, small. **Done when:** a
bench taps the word before and after the crossing and the mixer and locates the floor, and either
the floor is recorded as accepted or a phase-correct re-sampling (as `pc9821_audio_interp` does for
CD-DA) is raised to the maintainer as an area trade.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- hobbyist page or inference, https://patents.google.com/patent/US7345600: The -68 dB floor (a floor that rises with tone frequency) matches an asynchronous 499.2 kHz-to-2.4576 MHz capture with no fractional-time information.
- hobbyist page or inference, https://github.com/jotego/jtcores/blob/master/modules/jtframe/doc/audio.md: A cheaper option than any interpolator is to avoid the asynchronous step at 2.4576 MHz: the sample crossing carries a value that changes only every ~16 cen ticks (499.2 kHz), so the jitter is purely the quantised sampling instant (up to 1 frame = 407 ns).
