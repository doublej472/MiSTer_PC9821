# CD-ROM: what is unverified.

- Status: **CAPTURE-PENDING**
- Theme: storage

The ATAPI answers follow NP2kai (`tb_pc9821_atapi`); NECCD.SYS, NECCDD.SYS and NECCDM.SYS with MSCDEX read
data and play CD-DA on the core. The only Xe10 capture (`docs/probes/XE10T-XE10-CD.TXT`) is from a drive
suspected faulty: its READ(10), READ TOC, PLAY and STOP rows all time out. So nothing below has a hardware
reference. One Xe10 session with a **known-good ATAPI drive** on bank 1 settles it, with the same binary on
the core first.

- **(a) CD-DA level and routing.** The level against FM is `todo/capture-pending/cdda-line-level.md`. The core
  drops 0xA466 selects 001-111; they change no on-board source on the Xe10
  (`docs/probes/PCMVOL2-steps-XE10-B1.txt`), so they may set the CD or LINE input. Play a track and write each
  select at attenuation 0, 8 and F, recorded.
- **(b) The first TEST UNIT READY.** The capture gives 06/29/00, then 06/28/00, then GOOD. The core, as
  NP2kai, gives NOT READY / 3A (28 in NEC mode), then GOOD; `tb_pc9821_atapi_xe10_tur` prints the difference
  as WAIVED. Run `XE10T /CD` right after power-up with a disc in. If the good drive also gives 29 then 28, the
  core takes it, with a power-up state apart from the mount-change one.
- **(c) The byte-count limit.** The core ignores the host's limit and gives a full block per DRQ; an ATAPI
  device splits at the limit, so a driver with a small limit reads past it. Add READ(10) rows with limits 512
  and 2047.
- **(d) READ across a disc change.** The core ends with 05/21, as NP2kai (`atapicmd.c:586`); a drive more
  likely gives 06/28 or 02/3A. New row `READSWAP`: READ(10) of 64 sectors from LBA 16, read one sector, swap
  the disc at the prompt (10 s), poll; then REQUEST SENSE and two TEST UNIT READYs with sense. A drive that
  will not eject, or finishes first, gives no result.
- **(e) READ CAPACITY.** The core returns the sector count, and succeeds with no disc, as NP2kai
  (`atapicmd.c:318`); MMC returns the last LBA, and 02/3A when empty. New rows: `25 00` x10 with the disc,
  then with the tray empty and REQUEST SENSE. READ TOC's lead-out gives the size to compare with.

**(e) built:** `CDPROBE /A` rows A-CAP (READ CAPACITY x10 beside the TOC's lead-out) and A-TRAY (PREVENT ALLOW,
eject, READ CAPACITY, REQUEST SENSE and TEST UNIT READY with the tray open, load, TEST UNIT READY until ready,
READ TOC), dosrun batch D2. The core gives last LBA 3000 for a lead-out at LBA 3000 (`docs/probes/core/CDPROBE-CORE-rc-9aa4d36ec-s5-AUDIO.TXT:197`); it refuses
the eject and load (05/24/00, `:1069`), so its tray-open rows run with the disc in (`:1082`).

`tools/debug/av_cdda_match.py` gives a recording's track offset and pitch; it reads only the first FILE of a
CUE, so use a single-file sheet.

**Done when:** the session is committed; each answer is followed or confirmed, with the WAIVED lines turned
into assertions and fail-first rows in `tb_pc9821_atapi`, `tb_pc9821_atapi_xe10_tur` and
`tb_pc9821_audio_mix`; and the READ(10), READ TOC and PLAY rows are asserted too.
