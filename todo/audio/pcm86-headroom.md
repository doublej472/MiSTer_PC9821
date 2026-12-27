# PC-9801-86 analog sum: the board's ceiling above +6.37 dB.

- Status: **CAPTURE-PENDING**
- Theme: audio

The Xe10's line out stays linear up to +6.37 dB above a full-scale PCM at volume A0: PCM with six FM channels
in phase and SSG at 15
(`docs/probes/XAUD-XE10-decode.txt:142`, `HEADRM CEILING last_linear=PF6S@6.37 first_compressed=none`). The
core clips only at the output word: at +2.8 dB with Output level 0 dB, +8.8 dB at -6 dB and +14.8 dB at -12
dB. At 0 dB it therefore clips mixes that the Xe10 passes. Between +6.37 and +8.8 dB the board is unmeasured.
Affected at -6 dB: only mixes louder than every captured row; none known.

The NEC PC-9800 Technical Data Book (Hardware, 1993, p. 266,
https://vtda.org/docs/computing/NEC/PC-9800TechnicalDataBookHARDWARE+OCR_1993.pdf) shows only the block
diagram. No -86 schematic, YM3433B data sheet or op-amp values were found online.

**Xe10 capture:** HEADRM rows beyond PF6S, adding one source at a time (PCM at full scale in phase with FM and
ADPCM-B) in 1 kHz steps, at the HEADRM2 gain, core first. The take shows at which sum the peaks flatten, and
whether they round or cut flat.

**The Linux take does not reach it.** The HDMI capture path (RetroTINK 4K, Magewell) clips at its digital full
scale 3.65 dB above HP, the PCM at full scale at A0 (`docs/probes/LNX-XE10-SND-HEADRM-decode.txt`: HP peak -3.65
dBFS, HF6 -4.88 linear, HPF6 and HPF6S at 0.00 with 3183 and 3109 samples on the rails). Below that the path is
linear: the 0xA466 PCM steps A0-AE read within 0.2 dB of board 1 in `docs/probes/PCMVOL-steps-XE10-board2.txt`
(`LNX-XE10-SND-REFA466-decode.txt` PCM_A0-PCM_AE), the PD rows hold one gain from -24 to 0 dB within 0.01 dB
(`LNX-XE10-SND-CAL-decode.txt` PD-24-PD0), and the HEADRM rows that do not clip fit their linear model within
0.02 dB. The rails sit 3.66 dB above the PCM's full scale at A0 (`LNX-XE10-SND-CAL-decode.txt` CLIP), and the
path's floor is about -62 dBFS (FLOOR).
A take beyond +3.65 dB needs a recorder with more headroom on the line out (the XAUD recorder, or a capture path whose input gain is
set 10 dB lower, with CAL run again to scale it).

In that take the six FM channels sum about 1.4 dB below six times HREF (model levels: HF6 -4.90, HREF -19.10
dBFS). The Linux tool keys them with one 0x28 write per channel, about 107 us apart: the note-to-row time is 578 us
for HREF's one write and 1115 us for HF6's six (`docs/probes/LNX-XE10-SND-HEADRM.TXT:2382`, `L 0277 8365730
2569932 note row HF6`, after `L 0269 8344615`). At 440.1 Hz that is 17 degrees per channel, a predicted -1.15 dB;
HF6X24 (117 us, -1.38 dB predicted) measures -1.37 dB. XAUD's F6 row is linear. The shortfall is the key-on
spread, not the board.

**Linux test:** `headrm`, after `cal` measures the capture path's clip, in `tools/xe10/snd86/scripts/` ([`docs/dev/xe10-linux.md`](../../docs/dev/xe10-linux.md#sound-board-rows-snd86)).

**Done when:** the rows are committed and decoded against each side's 100 Hz row. If the board compresses
below +8.8 dB, the one clamp moves to the measured ceiling and shape (`docs/dev/policies.md`, "One clamp at
the authentic junction") with a fail-first bench.
