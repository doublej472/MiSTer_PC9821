# Analog RGB level law and the 256-colour DAC depth.

- Status: **UNVERIFIED (INFERRED)**
- Theme: video

**UNVERIFIED (INFERRED)** (medium
priority). The core turns a 4-bit analog palette value into 8 bits by nibble replication
(`pc9821_video_mixer.sv:95` "Nibble replication", after NP2kai's `pal_makeskiptable`), the digital
palette's 1-bit guns into full scale
(`pc9821_gfx_palette.sv:193-204` `assign digpal[0] = { (d0 & 8'h20) ? 4'hF : 4'h0,`) and passes
the 256-colour palette's 8 bits per gun through
(`pc9821_gfx_palette.sv:115` `assign colour256  = {lane_qb[1], lane_qb[0], lane_qb[2]};`).
Nobody has measured the Xe10's RGB output: its DAC's step law (linear, or a gamma), the level
of digital and text white against analog 15, and whether the 256-colour path has 8 bits or
fewer per gun. This is the video counterpart of the -86 volume table. Affected: every picture's
brightness and gradients; small per step, visible in 256-colour ramps. **Xe10 test:** a DAC
LEVELS screen (a new probe): 16 bars per gun at analog 0-15, digital and text white beside analog 15,
and a 256-colour ramp of each gun, measured on a digitised
capture of the analog output (each bar's mean level).
**Done when:** the measurement is committed and the conversion follows it (a table if not
linear), with a fail-first bench whose expected levels are the capture's.
