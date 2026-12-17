# 31 kHz on an analog VGA monitor.

- Status: **NEEDS RE-VERIFICATION**
- Theme: reverification

`docs/user/troubleshooting.md`
("Not implemented", last sentence) says the 31 kHz mode has not been checked on an analog VGA
monitor; the regression and capture checks use HDMI only. Pinned: the analog path runs on
`CLK_VIDEO` (`pc9821_vpll_ctl` moves the video PLL to 2 x 25 168 031 Hz when port `0x09A8` bit 0
is set) and `pc9821_video_out` sends a 31 kHz raster undoubled whatever **Analog video** says
(`docs/dev/pc9821-port-status.md` "Pixel clock"). Expected analog signal, from the BIOS 31 kHz
master SYNC block (NP2kai `bios/bios18.c:54` `gdcmastersync[2]`; the sequence HSB.EXE `IGDC:31`
and the crt31k probe send) and the Xe10 capture (`docs/probes/CRT31K.TXT`:
`MODE 31K htotal_dots=800 vtotal=449`, `RUN frames=70 ticks=306930`):
| mode | line | frame | active | HFP/HS, VFP/VS |
|---|---|---|---|---|
| 24 kHz native | 848 dots, 24.83 kHz | 440 lines, 56.4 Hz | 640x400 | 80/64, 7/8 |
| 24 kHz doubled | 49.66 kHz | 880 lines | 640x800 | VS 3 doubled lines (`pc9821_video_out.sv:160` `Doubled VSYNC is 3 doubled lines, not the GDC's`) |
| 31 kHz (never doubled) | 800 dots, 31.46 kHz | 449 lines, 70.07 Hz | 640x400 | 32/64, 13/2 |
The 31 kHz rates are asserted in simulation only (`tb_pc9821_crt31k_video`: 1600 video clocks a
line, 449 lines, 2-line VSYNC, within 3 ppm of the capture); nothing has measured them at the
VGA connector. Both syncs leave the core active-low (`pc9821_video_out` idles `hs`/`vs` at 1;
the bench uses the same polarity); whether `sys_top` changes that on the VGA pins is not
established here. Possible failure to look for: a 449-line, 31.5 kHz, 640x400 picture with
negative H and negative V sync may be taken by a monitor that sizes by sync polarity as a
480-line mode (the VGA convention is negative H with positive V for 400 lines; recalled, not
checked against a source here), so the picture is mis-sized or off-centre while the rates are
right. Software that reaches 31 kHz: `HSB.EXE IGDC:31` (stays in the mode,
`docs/user/compatibility.md` HSB row), `tools/hwprobe/crt31k`
(`tools/mister/mister_regress.py --items crt31k`; it holds 31 kHz only for the timing and then restores
24 kHz, so for a held picture use HSB or INT 18h AH=30h BH=0x31, the 640x480 256-colour mode,
whose raster NP2kai gives as `gdcmastersync[3..5]`, 31-480). **Done when:** on a MiSTer with a VGA
monitor (or a scan converter or meter that reports the sync rates), with a screenshot or photo
kept for each: (a) **Native 24kHz** at 24.8 kHz / 56.4 Hz, (b) **Doubled 49kHz** at 49.7 kHz,
(c) the 31 kHz picture (HSB `IGDC:31`, text screen) at 31.46 kHz / 70.07 Hz stable and centred,
in both OSD settings, and (d) the switch 24 -> 31 -> 24 kHz regains sync (the PLL relock is the
risk). The measured rates are written in the row; a failing mode is split into its own item with
the monitor's reported timing (polarity, line total) and, if the polarity is the cause, a
fail-first bench on the sync polarity of the 31 kHz raster with the expected value taken from
the VGA standard's 400-line convention; the Known issues sentence is then removed or narrowed to
what failed. Not an Xe10 test: no real-machine capture is needed, the Xe10 timing is already in
`CRT31K.TXT`.
