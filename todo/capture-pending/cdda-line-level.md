# CD-DA line level against FM on the Xe10.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

With the OSD's CD audio at 0 dB, a full-scale CD sample is as loud as the FM path's full scale. NP2kai's
default is -6 dB (davolume 128 of 255, `sdl/ini.c:704`). Nothing measures the machine.

**Xe10 capture:** with a known-good ATAPI drive, a CD-DA track with a 1 kHz sine at 0 dBFS and at -20 dBFS, in
the same take as SNDTEST's TL 0 FM sine, at the usual input gain.

**Done when:** the recording is committed, the OSD's default step is the one nearest the captured ratio, and
`tb_pc9821_osd_cd_volume` asserts that step within 1 dB.
