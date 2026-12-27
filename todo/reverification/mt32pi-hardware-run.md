# MT32-Pi on the user port: the rest of the hardware run.

- Status: **NEEDS RE-VERIFICATION**
- Theme: reverification

Shown on a card with a Pi and a straight cable: the OSD entries appear; MPUTEST finds the MPU-PC98II and its
music plays on the Pi (Munt on channels 2-10, FluidSynth also on channel 1); the level steps measure -12.1 dB
at `-12 dB` and silence at `Off`; `MT32-pi` `Off` leaves no MPU and no Pi audio.

`tb_pc9821_mt32pi_link` asserts the three bytes the Pi polls (mode, ROM 0-2, SoundFont 0-7) and the `Off`
routing; `tb_pc9821_mt32pi_lcd` covers the info message and the display. No bench can show that the Pi acts on
them, and the crossed cable (`crossed` in `sys/mt32pi.sv`) is covered by none. The CM-32L run measured the
same as MT-32 v1, so whether the ROM changed is unknown.

**Test** (a MiSTer with the Pi): boot DOS, run `MPUTEST` PLAY (`tools/hwprobe/mputest`), record HDMI audio,
watch the Pi's display or log.

- (a) **ROM:** with `Munt`, set `MT32-pi ROM` to `MT-32 v1`, `MT-32 v2`, `CM-32L`, with and without a reset
  between. Read the name on the Pi and in `MT32-pi info` = `Yes`. No change points to a ROM missing on the
  Pi's card or to the I2C read.
- (b) **SoundFont:** with `FluidSynth`, step 0 to 7 and note the reported number and the timbre. A slot
  without a file is not a core fault.
- (c) **`Off` with UART mode `MIDI`** and MidiLink running: the music plays on MidiLink's synth, and nothing
  on the Pi.
- (d) **Crossed cable:** entries, music and levels as with the straight one.
- (e) **`MT32-pi info`:** `LCD on` shows the Pi's display in the top-left corner, `LCD auto` for two seconds
  after each change, `No` neither.

**Done when:** (a)-(e) are shown, the release notes' MT32-Pi line covers what was shown, and each failure is
its own item with a fail-first bench.
