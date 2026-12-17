# CD-DA line level against FM on the Xe10.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The OSD "CD audio" field at
0 dB puts a full-scale CD sample at the same level as the FM junction's rail (`z486_mister.sv`
passes `cdda` at `VOLUME_L/R` 4'b1111 into the mix at unity), and the mix sums it with the -86
board, at the output word's full scale at the OSD's Output level 0 dB. NP2kai's default is -6 dB (davolume 128 of 255,
`sdl/ini.c:704`); nothing measures the machine. **Xe10 capture:** with a known-good ATAPI
drive, a CD-DA track holding a 1 kHz sine at 0 dBFS and at -20 dBFS, played in the same take as
SNDTEST's TL 0 FM reference sine, recorded at the session's usual input gain; the CD level is
read against the FM sine. The OSD "CD audio" field stays the user's control; the capture decides
only which step is the default. **Done when:** the recording is committed, the CD audio
default step is the one nearest the captured ratio, and `tb_pc9821_osd_cd_volume` asserts that
step's level against the ratio within 1 dB.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- reference book, https://vtda.org/docs/computing/NEC/PC-9800TechnicalDataBookHARDWARE+OCR_1993.pdf: The NEC PC-9800 Technical Data Book (Hardware, 1993), section 14.3 PC-9821, p.266 block diagram: YM2608 feeds VOL1 (to the LINE OUT MIX) and VOL2 (to the A/D MIX).
