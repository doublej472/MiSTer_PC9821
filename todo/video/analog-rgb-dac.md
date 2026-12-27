# The 256-colour palette's DAC depth (the 16-colour level law is measured).

- Status: **UNVERIFIED (INFERRED)**
- Theme: video

The core makes 8 bits from a 4-bit analog palette value by repeating the nibble (NP2kai's
`pal_makeskiptable`), takes the digital palette's guns at full scale, and passes the 256-colour palette's 8
bits a gun through.

**Measured (batch XL1, `docs/probes/LNX-XE10-RGBDAC.TXT`, `LNX-XE10-RGBDAC-decode.txt`):** through the capture
path (a scaler, full scale 251), each gun's analog step n reads 0 16 33 50 66 83 100 117 133 150 167 184 201 217
234 251 (GREY, RED, GREEN and BLUE alike, the other guns 0, each screen grabbed twice). That is 17n scaled to 251
within one code: the nibble repeat. Digital colours read 251 on every lit gun, and digital 8-15 repeat 0-7.
The reverse-video text white reads 251.3 over both the analog and the digital screens. So digital and text white
equal analog 15. `tb_pc9821_video_mixer` holds the core's 16 steps to the capture. This is the path's code, not
a voltage: a non-linear DAC that the scaler undoes would read the same.

**Open:** whether the 256-colour path has 8 bits a gun, and its step law. Affected: 256-colour ramps.

**Xe10 test:** a 256-colour ramp of each gun (8-bit palette values 00-FF), grabbed beside the
16-colour grey bars so both are on the same path; take each bar's median level.

**Done when:** the 256-colour ramp is measured and the conversion follows it, with a fail-first bench if it
differs.
