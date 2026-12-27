# TXTMODE residuals: CSRR's last two bytes, BDA 0x0716, a CRTC write mid-picture.

- Status: **CAPTURE-PENDING**
- Theme: video

- **(a) CSRR on the text GDC** ends in FF FF on the machine
  (`docs/probes/KIT2-XE10-TXTMODE.TXT:8`, `docs/probes/XAUTO2-XE10-GDCM.TXT:58`, `d=74 03 00 FF FF`), and the
  core returns a constant FF FF. On a uPD7220 those bytes are the MASK register, which CSRW's fourth byte and
  MASK set (MAME `upd7220.cpp`, `COMMAND_CURD`); the graphics GDC follows that. Whether the text GDC's MASK
  can be written is unknown. Software: none known.
- **(b) BIOS byte 0x0716** reads 82 on the machine and 00 on the core
  (`docs/probes/KIT2-XE10-TXTMODE.TXT:6`, `docs/probes/core/KIT2-CORE-TXTMODE.TXT:6`). No store in the BIOS
  image names that address directly. The writer, and whether both runs booted the same disk, are unknown.
- **(c) A 0x70-0x7A write in mid-picture** acts at once on the core and once per frame in NP2kai
  (`maketext()`). No capture; no known software.

**Xe10 test** (core first):

1. A `MASK` section in `tools/hwprobe/xe10t/sec_gdcm.inc`, CSRR after each step: as found; `4A 00 00`;
   `4A 55 AA`; `49 00 00 50`; `49 00 00`; after a SYNC; then restore `4A FF FF` and the as-found CSRW. Bytes
   that follow the writes (and 20 00 after the fourth step) mean a MASK register, reset to FFFF if it comes
   back after the SYNC. FF FF throughout: the constant is right.
2. The same disk on both sides: dump 0000:0700-07FF at the DOS prompt, after TXTMODE's first step, and at
   exit.

**Done when:** (a) is captured and followed with a fail-first row in `tb_pc9821_readback_gdc`; (b) the writer
of 0x0716 is known and the byte matches, or the disk explains it; and (c) is captured or closed as not needed.
