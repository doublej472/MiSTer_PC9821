# PC-9801-86 analog sum: the board's ceiling above +6.37 dB.

- Status: **CAPTURE-PENDING**
- Theme: audio

The -86 board's join sums the YM2608 and PCM wide and unclamped
(`pc9821_snd86_analog.sv:2` "summed wide and unclamped"), and the only saturation on the path is the
output word's (`pc9821_audio_out.sv:189` `.SHIFT(17), .DW(20), .OW(16),`): at the OSD's Output level
0 dB about +2.8 dB above a full-scale PCM at A0 (the 16-bit word over the PCM's 23.8k peak), +8.8 dB
at -6 dB and +14.8 dB at -12 dB. The Xe10's line out stays
linear through +6.37 dB re that PCM: PCM at A0 with six FM channels in phase and SSG at 15
(`docs/probes/XAUD-XE10-decode.txt:142` `HEADRM CEILING last_linear=PF6S@6.37 first_compressed=none`).
At Output level 0 dB the core clips mixes between +2.8 and +6.37 dB that the Xe10 passes; the
-6 dB step passes them. Between +6.37 and +8.8 dB the board's behaviour is unmeasured. Affected: at
-6 dB only mixes louder than every HEADRM row (PCM at full scale over six in-phase FM channels at
TL 0); none known.
**Xe10 capture:** a HEADRM extension with rows beyond PF6S (PCM with the FM and SSG raised past
+6.4 dB re the PCM alone, for example the PCM at full scale on both channels in phase with FM
and the ADPCM-B), adding one source at a time in 1 kHz steps so the take shows at which sum the
peaks flatten and whether they round (an op-amp rail) or cut flat; recorded at the HEADRM2 gain,
the core first with the same binary. **Done when:** the extension is committed with its levels
decoded against each side's 100 Hz row and, if the board compresses below +8.8 dB, the one clamp
(hard or soft, as the take's peaks show) moves to the measured ceiling
(`docs/dev/policies.md`, "One clamp at the authentic junction"), with a fail-first bench at the
measured worst case.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- reference book, https://vtda.org/docs/computing/NEC/PC-9800TechnicalDataBookHARDWARE+OCR_1993.pdf: The NEC PC-9800 Technical Data Book (Hardware, 1993), section 14.3 PC-9821, p.266 block diagram: YM2608 feeds VOL1 (to the LINE OUT MIX) and VOL2 (to the A/D MIX).
- reference book, https://vtda.org/docs/computing/NEC/PC-9800TechnicalDataBookHARDWARE+OCR_1993.pdf: No PC-9801-86 schematic, YM3433B datasheet, or post-filter and op-amp values were found online.
