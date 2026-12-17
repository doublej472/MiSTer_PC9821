# MT32-Pi on the user port: the rest of the hardware run.

- Status: **NEEDS RE-VERIFICATION**
- Theme: reverification

With a Pi on a straight cable (MPUTEST's PLAY, HDMI audio recorded), the Audio page
shows the MT32-pi entries; with UART mode not `MIDI` the MPU-PC98II is found and its music plays
on the Pi (Munt sounds channels 2-10, a real MT-32's default; FluidSynth plays the channel-1
scale too); the level steps measure -12.1 dB at `-12 dB` and silence at `Off`; `MT32-pi` `Off`
leaves no MPU in that UART mode and no Pi audio. Not yet shown: the ROM entry (the CM-32L run
measured the same as MT-32 v1, so whether the Pi changed ROM is unknown), the SoundFont entry,
`Off` handing the MIDI to MidiLink with UART mode `MIDI`, and a crossed cable. *The core now:*
`pc9821_mt32pi_link` wraps the framework's `sys/mt32pi.sv`; `z486_mister.sv` feeds it
`.osd_off (status[85])`, `.osd_fluidsynth(status[89])`, `.osd_rom (status[91:90])`,
`.osd_soundfont (status[94:92])`. The Pi polls I2C 0x45 and reads three bytes: mode
(`mode_req = reset_r ? 8'hA0 : mt32_mode_req ? 8'hA2 : 8'hA1`, `sys/mt32pi.sv`), ROM
(`rom_req = {6'd0, mt32_rom_req}`: 0 MT-32 v1, 1 MT-32 v2, 2 CM-32L) and SoundFont index (0-7).
The values reach the Pi on every poll (a continuous clk_sys-to-CLK_AUDIO crossing), so an OSD
change needs no reset. `tb_pc9821_mt32pi_link` already asserts those bytes (the CM-32L case: ROM
byte 02, SoundFont 05, then 01/07 with FluidSynth), the `Off` routing (UART carries the MPU
line, USER_OUT[1] idle, `mpu_present` back to UART mode) and the straight-cable I2S. What it
cannot show is that the Pi's firmware acts on the bytes. The Pi's firmware (mt32-pi
`src/control/mister.cpp`, fetched) compares each polled byte with its own state and queues
`SwitchSynth`, `SwitchMT32ROMSet` and `SwitchSoundFont` on a difference; it queues no display
message for them there. The core reads the bytes the Pi writes back (`pc9821_mt32pi_link.sv`
`.mt32_mode (pi_mode)`, `.mt32_rom (pi_rom)`, `.mt32_sf (pi_sf)`) into the OSD `MT32-pi info`
message and shows the Pi's display with `LCD on`/`LCD auto` (`status[96:95]`,
`docs/user/options.md`); `tb_pc9821_mt32pi_lcd` covers both in simulation only. The mode byte is unknown to the firmware's source as fetched
(A0/A1/A2 meaning is the framework's). *Crossed cable:* `sys/mt32pi.sv` measures the periods of
USER_IN[4] and USER_IN[6] and sets `crossed` when pin 4's count is not above pin 6's; it then
reads WS/data/BCLK from pins 2/5/4 instead of 5/2/6 and MIDI-in from pin 6 instead of 4. The
straight case is the only one the bench covers. Software affected: any MPU-PC98II title with a
Pi (MPUTEST, games with MIDI music). **Test (a MiSTer with the Pi; no Xe10 capture
applies):** boot DOS, run `MPUTEST` PLAY (`tools/hwprobe/mputest`), HDMI audio recorded, Pi
display or console log watched. (a) ROM: with synth `Munt` set `MT32-pi ROM` to `MT-32 v1`, then
`MT-32 v2`, then `CM-32L` during PLAY (and again with a reset between); read the ROM name on the
Pi's display or log and on the core's `MT32-pi info` = `Yes` message (what the Pi reports back), and compare the recordings of the same passage. A change on the Pi proves
the byte path; no change with the bench bytes right points to the Pi firmware (a ROM missing on
its card) or the I2C read, to be checked with a logic analyzer on pins 0 and 3. (b) SoundFont:
with `FluidSynth` step `MT32-pi SoundFont` 0 to 7 and note the Pi's reported SoundFont (and the core's
`MT32-pi info` = `Yes` message) and the timbre; slots without a file on the Pi's card are not a core fault. (c) `MT32-pi` `Off` with
UART mode `MIDI` and MidiLink running (a synth reachable through it): PLAY must sound on
MidiLink's synth, none on the Pi, and the Pi's I2S audio must be absent from the mix. (d)
Crossed cable: swap to the crossed cable; the entries must appear and audio and music behave as
in the straight run (level steps included); a Pi that stays silent or reports unavailable means
`crossed` selection fails, a channel swap or noise means the pin mapping. (e) `MT32-pi info`: `LCD on` shows the Pi's
display in the top-left corner of the picture, `LCD auto` shows it for two seconds after each
change on the display, `No` shows neither. **Done when:** (a)-(e)
are each shown on a card (the ROM and SoundFont changes read on the Pi's display or log, the Off
and crossed runs recorded over HDMI audio), the MT32-Pi line of the next release's notes
covers what was shown, and any failing part becomes its own item with its bench (fail-first,
expected bytes from the framework's `sys/mt32pi.sv`).
