# Beeper: its waveform, its volume ladder and the software-DIP bank it follows.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

**CAPTURE-PENDING** (the ladder, bank and waveform). The beeper's level against FM is not a
question: the Xe10's beeper is a separate speaker with its own volume dial, so the OSD
Beeper level is a free choice. The core takes the beeper volume from 0x871E
bits 3:2 of the bank 0x8F1F bit 6 selects: `pc9821_iobus.sv`
`assign beep_vol = sdip_ctrl[6] ? sdip_vol_b : sdip_vol_a;` (the two shadows load from sdip[3] /
sdip[15] writes, power-up from `sdip_powerup(3)` = 0x3E, so code 3, and `sdip_powerup(15)` =
0x80, so code 0 = mute); the volume reaches the audio mix as `beep_vol` (`pc9821_audio_mix.sv`,
linear 0/1/2/3 x 1024 peak to peak, NP2kai `io/dipsw.c:44-57`, `sound/beepg.c`). The machine's two banks read
as bank A `3E` and bank B `80` at idx 3 (`docs/probes/XE10CFG-XE10-CFG0.TXT` rows
`SDIPA0 7C 02 76 3E ...`, `SDIPB 8F 80 80 ...`). So while bank B is selected the beeper would be
muted. The ITF selects bank B during POST (`BANK4@0x47A`, `@0x7E9`, `BANK3@0x2E9`) and every
firmware accessor returns the select to 0x80 straight after (`tools/hwprobe/xe10cfg/xe10cfg.s`
header, `BANK3@0x22E6-0x22F7`), so no known software beeps with bank B selected: the effect is a
POST-time beep at most, none known for DOS software. The core's ladder rests on NP2kai alone,
which has no banks and no 0x8F1F select (`docs/probes/RDBACK.TXT:162` only shows the 0x871E bits
3:2 read back in bank A). Two more core choices rest on nothing measured: the beeper swings
about zero and sits at zero while gated off, as NP2kai's `sound/beepg.c` generator does, at
+-vol x 512 (`pc9821_audio_mix.sv:69` `wire [19:0] beep_s    = !beep_on ? 20'd0 : speaker ? beep_half : -beep_half;`),
where NP2kai swings +-vol x 1024, so the core's beep is 6 dB lower; and its level against FM and the -86's
attenuation (0xA466) are taken as given, although nothing shows the Xe10's beeper reaches the
-86 board's line out at all (it may be the internal speaker only). **The capture.** XE10T
`/BEEP` (`tools/hwprobe/xe10t/sec_audk.inc`, "BEEP (K9.14)", the XAUTO step `AUDBEEP`) plays an
FM reference (BREF), then for bank A (0x8F1F = 80) and bank B (0x8F1F = C0) each low nibble 0-F
of 0x871E (write, read-back, the beeper on for 0.7 s at PIT channel 1's 2 kHz, the as-found byte
put back), then PIT channel 1 divisors 0100-FFFF at the as-found volume, and BREF again; its
rows are `X BEEP Av|Bv t= on= off= wr= rb= back=` and `X BEEP Pdddd`. The decoder exists:
`tools/hwprobe/xe10t/xauto_audio.py` `an_beep` prints each segment's level against BREF per
channel, the floor and the 0x871E read-back. **The decode**
(`docs/probes/XAUTO2-XE10-AUDBEEP.TXT`, `-decode.txt`; run 1's `XAUTO-XE10-AUDBEEP.TXT` likewise, every segment at -95 dB or below): every beeper segment, both banks and all 16 codes, sits near the recording floor (about -95 to -110 dB against the BREF FM reference; the
regenerated decodes read `heard=no` on every row of both runs), so no beeper tone reaches the
-86
board's line out. That rests on absence alone: `/BEEP` switches the beeper only through INT
18h AH=17h/18h and never checks that it sounded (no read of port 0x35's buzzer bit, no direct
0x37 <- 06/07 row, no microphone reference), and its P rows report the strongest peak (hum),
not the beeper at its frequency. `/BEEP` now logs 0x35 after each on and off
(`c35on=`/`c35off=`) and opens with the Q row (the beeper switched directly through 0x37 <-
06/07,
`tools/hwprobe/xe10t/sec_audk.inc`), so the next XE10A `/BEEP` run first shows whether the
beeper sounded at all; every written nibble reads back in both banks (`rb=` equals `wr=`, bank B
included, `X BEEP
B1 ... wr=81 rb=81`), consistent with the core's two shadows. The ladder, the bank it follows,
the level and the waveform cannot be read at the line out. **Next:** a `BEEPLVL` row, which no
probe defines yet (write it as an XE10T `/BEEP` variant recorded at a speaker tap or microphone
instead of the -86 line out: beeper code 3 at 0xA466 select-000 attenuation 0 and 8, both
0x8F1F banks, every 0x871E code), for the ladder, bank and waveform. The bus-mouse strap at 0x7FDD follows the same select
(`pc9821_iobus.sv:1030` `wire [2:0] mouse_dip_strap = sdip_ctrl[6] ? sdip_mstrap_b : sdip_mstrap_a;`):
bank A's 0x841E (7C) gives strap 00 and 0x7FDD = F8, bank B's (8F) gives 11 and FB, while 0x31
bit 4 and 0x00BE take bank A only, so the core follows three policies; NP2kai has one DIP image
(io/mouseif.c mouseif_i7fdd). A row that reads 0x7FDD, 0x31 and 0x00BE with 0x8F1F = 80 and
then C0 (0x8F1F restored) settles the rule for all of them. **Done when:** the BEEPLVL row is committed, the core's
run of the same binary matches it, and `tb_pc9821_beeper`
fails before and passes after a change to the measured behaviour: the bank it follows, the
ladder and the waveform (bipolar if measured so, with no DC step). Expected values come only
from the capture rows.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- reference book, https://vtda.org/docs/computing/NEC/PC-9800TechnicalDataBookHARDWARE+OCR_1993.pdf: The same databook page draws BEEP into the speaker and headphone node, with a tap onto the LINE OUT wire.
