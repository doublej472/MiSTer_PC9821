# CD-ROM: what is unverified.

- Status: **CAPTURE-PENDING**
- Theme: storage

**CAPTURE-PENDING** ((a) is high priority: the CD-DA level
against FM rests on nothing measured). ATAPI answers follow NP2kai
`ideio.c`/`atapicmd.c` (`tb_pc9821_atapi`); `NECCD.SYS`, `NECCDD.SYS`, `NECCDM.SYS` + MSCDEX
read data and play CD-DA on the core (capture card: the played track matches the disc, pitch
ratio 1.000, speed exact, no clipping; `tools/debug/av_cdda_match.py`). Open: (a) the CD-DA level
against a real drive on the same capture chain: the OSD Audio page's "CD audio" field
(`z486_mister.sv` `CONF_STR_CD_VOL`, `status[66:64]` -> `pc9821_osd.sv` `cd_volume_code`) is a
user control meanwhile, defaulting to 0 dB; NP2kai's davolume 128 of 255 (`sdl/ini.c:704`, -6
dB; applied in `cbus/ideio.c:1739` as `davolume * vol_master / 100`) stays a reference step, and
the capture (`todo/capture-pending/cdda-line-level.md`) sets which step the default should be; (b)
XE10T `/CD` with a known-good drive: the
Xe10 capture gives UNIT ATTENTION 06/29/00 then 06/28/00 for the first TEST UNIT READYs after
power-up (`docs/probes/XE10T-XE10-CD.TXT`: `X CD TUR ... st=51 err=64 sense=06/29/00`, then
`... err=64 sense=06/28/00`, then two GOOD `st=50`), held as a waived divergence in
`tb_pc9821_atapi_xe10_tur` (its WAIVED lines) because that capture's drive (a CDU76E) is
suspected faulty: every later row of the same capture times out
(`TIMEOUT CD atapi elapsed=307237` on READ(10) cold and warm, READ TOC, PLAY AUDIO MSF, STOP;
`PLAYING audio=00`, a stale SECBUF byte, and the timings stale-start artefacts), so READ(10)
data, READ TOC and PLAY have no hardware reference at all yet.
The core answers the first TUR after a mount with NOT READY / 0x3A (0x28 in NEC mode) and the
second GOOD (`pc9821_atapi.sv`, `8'h00: // TEST UNIT READY`, `if (changed)`), as NP2kai
atapicmd.c does. **Test (a) and (b), one session on the Xe10 with a known-good ATAPI drive on
bank 1 master (a disc in it, the machine just powered up, nothing polled it):** run `XE10T /CD`
(the existing section, `tools/hwprobe/xe10t/sec_storage.inc`, rows `PROBE`, `TUR` x4,
`READ10COLD`, `READ10WARM` x4, `READTOC`, `PLAYMSF`, `PLAYING`, `STOP4E`; README table row
`/CD`) with the disc a mixed or audio-first CD, then the SAME binary on the core and
`xe10t_decode.py` compare. Record: the TUR rows' st/err/sense. If the first CHECK is again
06/29/00 and the second 06/28/00 on a drive whose READ(10) and PLAY now succeed, the drive is
good and the machine's answer is the reference: change the RTL's first-TUR and second-TUR
answers (a power-up UNIT ATTENTION 06/29 state distinct from the mount-change 06/28 one) and
turn the WAIVED lines into assertions. If it answers NOT READY or GOOD as NP2kai, the divergence
is the drive's and the waiver becomes an assertion of the core's NP2kai answer. For (a), with
the same drive playing a known track (PLAYMSF row, up to 3 s), record the Xe10's LINE OUT as
`tools/hwprobe/README.md` step 3 describes (stereo, 16-bit, AGC off, gain fixed), then record
the core's analogue or HDMI audio playing the same track at 0 dB with the same gain chain and
compare RMS of the matched window (`tools/debug/av_cdda_match.py` gives the track offset and pitch).
The ratio picks the OSD step (0, -2 ... -12 dB) that becomes the default. Every segment
carries the SNDTEST FM TL-0 reference in the same take, so the level is also read against FM.
The same session answers the CD-DA routing: the core adds CD-DA to the mix after the -86 board,
untouched by 0xA466 (`vol_cd_l` comes from the OSD only), and drops 0xA466 selects 001-100,
110 and 111 (`pc9821_pcm86.sv:278-285` `if (wr_vol && (io_din[7:5] == 3'b000))`); those
selects change no on-board source on the Xe10 (`docs/probes/PCMVOL2-steps-XE10-B1.txt`), so
they may set the CD or LINE input's level, inferred only. Play the track and write each of
selects 001-111 at attenuations 0, 8 and F. A third gap the same rows can show: the core's
ATAPI ignores the host's byte-count limit (the cylinder registers at the packet command):
it answers a full block per DRQ (`pc9821_atapi.sv:1079` `sc <= INTR_IO; cy <= 16'd2048;` for
READ(10), and the command's whole length for other data-in commands,
`pc9821_atapi.sv:960` `sc <= INTR_IO; cy <= bxfer; skc <= SKC_NONE; ascc <= ASCC_NONE;`),
where an ATAPI device splits the transfer at the limit; a driver that sets a small limit reads
past it. Add READ(10) rows at limits 512 and 2047 to `/CD`. `tools/debug/av_cdda_match.py` reads
only the first FILE of a CUE, so the
matched recording comes from a single-file sheet. **Done when:** (a) is
captured and the OSD default (and `docs/user/options.md`'s statement) follows the measured step,
and (b) is captured with a known-good drive and `tb_pc9821_atapi_xe10_tur`'s WAIVED lines become
assertions of what it reads (or the divergence is confirmed and the waiver removed); the new
rows for READ(10), READ TOC and PLAY from that capture are added to the bench as asserted
values; the 0xA466 selects' effect on CD-DA follows the recording (a fail-first
`tb_pc9821_audio_mix` row if a select moves it), and the byte-count rows are asserted in
`tb_pc9821_atapi` (the DRQ block sizes from the capture, failing on the full-block answer).

**ATAPI READ across a disc change: the sense.** **UNVERIFIED (INFERRED).** A mount during an
active READ(10) ends the command with CHECK CONDITION, ILLEGAL REQUEST, ASC 0x21 after the
buffered sector drains (`pc9821_atapi.sv` `rd_medchg`, `tb_pc9821_atapi` C30): NP2kai's answer
only (`atapicmd.c:586`/`:705`/`:796` set `drv->asc = 0x21` when `sxsi_read` fails). A real MMC
drive more likely reports UNIT ATTENTION 6/28 (medium may have changed) or NOT READY 2/3A, and a
driver that decodes the sense takes a different path. Affected software: none known
(MSCDEX/NECCDD read errors only). No XE10T row does this yet. **Test:** extend `/CD` with a row
`READSWAP`: READ(10) of 64 sectors from LBA 16, the host reads the first sector's 2048 bytes,
then waits up to 10 s for the operator (prompt on screen) to press the drive's eject button and
close a different disc, polling the status (BSY/DRQ/ERR) with the ARTIC deadline; then REQUEST
SENSE, then TEST UNIT READY x2 with REQUEST SENSE after each CHECK. Record st/err, bytes read,
and each sense triple. Outcomes: 6/28 or 2/3A with no 0x21 means the RTL's `rd_medchg` sense and
C30 change to that; 5/21 matches NP2kai and the item is closed after a CD title is checked
across a swap on a card. A drive that refuses the eject (prevent-removal) or finishes the read
before the swap is a non-result: lengthen the READ. **Done when:** the capture is on a
known-good drive, and RTL and C30 follow it, or NP2kai's answer is accepted.

**ATAPI READ CAPACITY: count or last LBA, and with no medium.** **CAPTURE-PENDING.** The core
returns the sector count (`pc9821_atapi.sv` `8'h25: t_build(K_CAP, 12'd8, 16'd8)`, bench C6/C7:
`{0,0,0,ISO_SECS,0,0,8,0}`) and succeeds with no disc, as NP2kai does
(`atapicmd.c:318`, `atapi_cmd_read_capacity`: `totals` as is, and the not-READY error is skipped
for `IDETYPE_CDROM`); MMC returns the last LBA (count minus one) and NOT READY 2/3A with an
empty drive. Affected: a driver that sizes the disc from READ CAPACITY (none known on the PC-98
set; NECCD/MSCDEX use the TOC). **Test:** add rows to `/CD` (it currently has no READ CAPACITY):
READ CAPACITY (CDB 25 00 x10) with the disc after the TURs have settled, with the byte count at
8, then, after the operator ejects the disc (prompted), the same READ CAPACITY and a REQUEST
SENSE. Record the 8 returned bytes, st/err, sense. Outcomes: LBA field = the disc's sector count
(the PROBE disc's size, as READ TOC's lead-out gives) confirms the core; count minus one means
the RTL returns last LBA; CHECK with 2/3A on the empty drive means the RTL must fail it. **Done
when:** READ CAPACITY with a disc and with the tray empty is captured on the Xe10's CD drive (a
known-good one) and the RTL follows it with a bench whose values are the capture's.
