# 31 kHz on an analog VGA monitor.

- Status: **NEEDS RE-VERIFICATION**
- Theme: reverification

The 31 kHz mode has been checked over HDMI only (`docs/user/troubleshooting.md`, "Not implemented"). The rates
are asserted in simulation (`tb_pc9821_crt31k_video`, within 3 ppm of `docs/probes/CRT31K.TXT`,
`MODE 31K htotal_dots=800 vtotal=449`), never measured at the VGA connector.

| mode | line | frame | active | HFP/HS, VFP/VS |
|---|---|---|---|---|
| 24 kHz native | 848 dots, 24.83 kHz | 440 lines, 56.4 Hz | 640x400 | 80/64, 7/8 |
| 24 kHz doubled | 49.66 kHz | 880 lines | 640x800 | VS 3 doubled lines |
| 31 kHz (never doubled) | 800 dots, 31.46 kHz | 449 lines, 70.07 Hz | 640x400 | 32/64, 13/2 |

Both syncs leave the core active low; whether `sys_top` changes that is not established. The VGA convention
for 400 lines is negative H with positive V (from memory, not checked against a source), so a monitor may take
the picture for a 480-line mode and size it wrongly.

**Test** (a MiSTer with a VGA monitor, or a meter that shows the rates; no Xe10): `HSB.EXE IGDC:31` holds the
mode; `tools/hwprobe/crt31k` shows it only briefly. Photograph each.

- (a) `Native 24kHz`: 24.8 kHz, 56.4 Hz. (b) `Doubled 49kHz`: 49.7 kHz.
- (c) 31 kHz, under both settings: 31.46 kHz, 70.07 Hz, stable and centred.
- (d) 24 -> 31 -> 24 kHz regains sync (the PLL relocks).

**Done when:** the measured rates are recorded and the sentence in `troubleshooting.md` is removed or
narrowed. A failing mode is its own item with the monitor's reported timing.
