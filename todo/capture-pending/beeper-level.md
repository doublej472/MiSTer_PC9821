# Beeper: its waveform, its volume ladder and the software-DIP bank it follows.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The level against FM is a free choice, since the Xe10's beeper is a separate speaker with its own dial. Three
things rest on NP2kai (`io/dipsw.c:44-57`, `sound/beepg.c`) or on nothing:

- **Ladder:** linear 0/1/2/3 from 0x871E bits 3:2.
- **Bank:** the core uses the bank 0x8F1F bit 6 selects. The machine's banks read 3E (A, code 3) and 80 (B,
  code 0, mute) (`docs/probes/XE10CFG-XE10-CFG0.TXT`). NP2kai has no banks. The firmware selects B only
  briefly during POST, so no software is known to notice.
- **Waveform:** a swing about zero at +-vol x 512, where NP2kai uses x 1024.

XE10A `/BEEP` wrote every code in both banks. All read back as written, but no beeper tone was heard at the
-86 line out (-95 to -110 dB; `docs/probes/XAUTO2-XE10-AUDBEEP.TXT`, `XAUTO-XE10-AUDBEEP.TXT`). That proves
little: the probe never checked that the beeper sounded. It now logs port 0x35 and opens with a direct 0x37 <-
06/07 row. The NEC Technical Data Book (1993) draws the beeper with a tap onto LINE OUT.

0x31 bit 4, 0x00BE and the bus-mouse strap at 0x7FDD follow bank A only.

**Xe10 test** (core first): run `/BEEP` again; then a new row `BEEPLVL`, recorded at a speaker tap or
microphone: 0xA466 attenuation 0 and 8, both 0x8F1F banks, every 0x871E code; and a row that reads 0x7FDD,
0x31 and 0x00BE with 0x8F1F = 80, then C0, then restores it.

**Xe10 run XL0** (`docs/probes/LNX-XE10-BEEPSTRAP.TXT`): with 0x8F1F = 80 and C0, twice each, 0x7FDD reads 18,
0x31 E3 and 0x00BE FF under both banks, while 0x871E and 0x8F1E read 9E and 98 under 80 and 80 and 80 under C0
(`:80`, `:84`, `:86`, `:88`, `:90`). The bank select works, and none of the three straps follows it. The core took
the mouse strap from bank B's bytes under C0 (1B); it now keeps bank A's (`tb_pc9821_mouse` section 8). 0x31 and
0x00BE already follow bank A only. Under `tools/xe10/xe10core.py` the core differs only where SETUP's state differs
(0x871E 3E against 9E, 0x31 bit 4, 0x00BE's floppy mode, and the mouse PPI's mode the BIOS sets).

Open: the ladder, the waveform and whether the beeper's volume follows bank B. BEEPLVL needs a microphone.

**Done when:** the rows are committed and the ladder, bank, waveform and the three straps follow them, with a
fail-first `tb_pc9821_beeper`.
