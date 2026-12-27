# uPD7220 commands the GDCs drop or only partly follow: RDAT's open cases, ZOOM's display zoom, VECTE's T and combined figure types.

- Status: **CAPTURE-PENDING**
- Theme: video

Software: none known. NP2kai lacks (a) and (c), so a title tested on it does not depend on them.

- **(b) RESET (00, 01, 09)** is built: it ends a draw, and keeps EAD and MASK, one dot past the last dot drawn
  (kit 14 `docs/probes/KIT14-XE10-GRST.TXT`: `R00_FIGD csrr=E4 6E F0 80 00 d=71`, `R09_IDLE csrr0=2341F00FF0`;
  `tb_pc9821_gdc2_reset`; MAME clears both). The blank follows the Xe10: kit 15's photographs
  (`docs/probes/KIT15-XE10-PHOTOS.TXT`, GBLANK) show RESET 00 with the SYNC bytes blanking the graphics until START,
  and RESET 09 not blanking. Open: after RESET 09 and the same SYNC bytes the Xe10's picture is narrower (the right
  sixth black), about two lines higher, and plane R's bar is gone, before and after START; after RESET 00 and START
  it is unchanged. The core takes the bytes alike after 00 and 09. Clearing the FIFO is still MAME's
  (`upd7220.cpp:1214-1262`). Kit 16 (attended): RESET 09 with the SYNC bytes, then the same bytes again after
  RESET 00, photographed, and CSRR after each.
- **(a) RDAT (A0, B0, B8)** is built from kit 14 step 28 (`docs/probes/KIT14-XE10-RDAT.TXT`) and the Linux
  conformance rows (`docs/probes/LNX-XE10-CONF_GDCRDAT.TXT`, `LNX-XE10-CONF_GDCRDX.TXT`): DC words along the WRITE
  walk, the bytes in the GDC's bit order, DC 0 reading nothing (`docs/dev/gdc.md`, byte WDAT and RDAT;
  `tb_pc9821_xe10_lnx_core`). Open, none of it captured:
  - MASK other than FFFF: every captured RDAT with data ran under FFFF;
  - the GRCG or EGC on during RDAT: the core reads the plane as stored;
  - the read-ahead: the Xe10 fills its 16-byte FIFO ahead of the CPU (`TAIL_P0 b=2000F04000`: six steps on after
    one word of seven), the core four bytes, so a command sent with data unread leaves another CSRR;
  - type 1 (A8): the core reads nothing.
- **(c) ZOOM's DISP nibble** is dropped, as in NP2kai. MAME shows each line DISP+1 times (`:1361`, `:1861`).
- **(d) VECTE with the T bit or several type bits:** the core picks one figure. NP2kai draws each set type in
  turn, T as a patterned run (`io/gdc.c:211-225`). MAME draws types 0, 1, 4 and 8 only. Kit 14 step 29: P1 10
  never ended on the Xe10 and stopped the machine in the BIOS after it; P1 18, 28 and 38 did not run
  (`todo/video/gdc-figd-gc-endless.md`, which carries (d) from here).

**Xe10 test:** a new probe `tools/hwprobe/gdcrdat` like `gdcfig`, core first:

1. RDAT: GRCG off, plane 0 filled with 64 words of distinct bytes (low = 2i, high = 2i+1); CSRW to word 0x20,
   ZOOM 0, FIGS with DIR 0-7 and DC = 0, 1, 2, 5, 6, 7; then A0, B0 and B8; poll for bit 0 (65536 at most)
   before each byte and log status, polls and byte; CSRR for the end address; a new command on an unread tail;
   again with a different plane 1.
2. RESET: during a long FIGD, 00; 09 with eight SYNC bytes, then CSRR; 00 with three FIGS bytes queued, then a
   clean command; the display after 00 and 09 (kit 15 GBLANK).
3. ZOOM: a 16-line ruler, then 46 with 10, 30 and 00; photographs.
4. VECTE: FIGS P1 = 10, 18, 28 and 38 with TEXTW F0F0, then a plane dump.

**Kit 14 steps 28, 36 and 29** (`XE10O /RDAT, /GRST, /VECTE`, `tools/hwprobe/xe10kit14/README.md`): tests 1, 2 (without the display-blank check) and 4; test 3 needs photographs.

**Done when:** (a)'s open cases, (c) and (d) follow a capture with benches, or close as not honoured; and test 2 confirms or
corrects what (b) takes from MAME (`tb_pc9821_gdc2_reset`).
