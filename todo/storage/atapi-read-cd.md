# ATAPI READ CD (0xBE) and READ CD MSF (0xB9).

- Status: **WORK**
- Theme: storage

NP2kai implements both
(`cbus/atapicmd.c` dispatch 0xBE at l.330, 0xB9 at l.336; `atapi_cmd_read_cd` l.811,
`atapi_cmd_read_cd_msf` l.917); the core aborts them: `pc9821_atapi.sv` opcode `case` ends in
`default: t_sendabort;` after the comment "0xBE READ CD / 0xB9 READ CD MSF are implemented by
NP2kai ... and not here", a divergence from the primary reference. NP2kai's behaviour, to be
matched (the sector-type field `cdb[1]` is ignored; the RTL has no READ CD path):
- 0xBE: LBA = cdb[2..5], count = cdb[6..8] (24 bits), data selection = cdb[9]. Count 0 completes
  (`cmddone`, no data); an LBA beyond `totals` or an unreadable sector ends
  `atapi_dataread_errorend`: CHECK, ILLEGAL REQUEST, ASC 0x21 (the core's existing read-error
  answer).
- Track type comes from the sector's track (`trk[i].adr_ctl == TRACKTYPE_AUDIO`; a sector in no
  track counts as audio): an audio sector returns all 2352 bytes whatever cdb[9] says. The PCD
  header's table already holds each track's control nibble (`cue2pcd.py header()`:
  `ctrl | (lba << 8)` at 16 + 4 * i; the core keeps only `ctrl0` and `tracks` and reads the rest
  for READ TOC from the header buffer).
- A data sector is built from the raw 2352 bytes: bits 7/6:5 select sync (bit 7, only with a
  header), header (cdb[9] bits 6:5 = 01 or 11), subheader (10 or 11), user data (bit 4) and
  EDC/ECC (bit 3). Sync = raw[0..11] (12), header = raw[12..15] (4), a subheader without user
  data = 8 zero bytes, user data = raw[24..2071] (2048, `rawdata + 12 + 4 + 8`: right for MODE2
  form 1, shifted 8 bytes for MODE1), EDC/ECC = raw[2064..2351] (288,
  `rawdata + 12 + 4 + 2048`). Bytes are concatenated in that order; the count is their sum (0 if
  nothing is selected: DRQ with 0 bytes). With sync+header+data+EDC/ECC (0xF8) the reply is 2352
  bytes, user data only (0x10) 2048 bytes copied from raw+24.
- The reply's byte count is `drv->cy = bufsize` (up to 2352), so `atapi_dataread_end`'s 2048 is
  overwritten; interrupt reason IO, DRQ, interrupt as READ(10). The next sectors of a
  multi-sector count are served by ideio.c's `IDETC_ATAPIREAD` arm (l.1639) which calls plain
  `atapi_dataread`: plain 2048-byte cooked reads of the following LBAs, not READ CD answers.
  Match this or raise it.
- `sxsicd_readraw` (`fdd/sxsicd.c` l.76) FAILS when the track's sector size is 2048
  (`secsize == 2048 && !isPhysicalCD`): READ CD on a plain ISO answers ILLEGAL REQUEST / 0x21
  (NP2kai's intent: its `atapi_cmd_read_cd` passes a null drive to `atapi_dataread_errorend`
  there, so that path is untested in NP2kai); it works on a PCD and on the raw 2352-byte image
  the core mounts (`tb_pc9821_atapi` C28).
- 0xB9: start = cdb[3..5] (M,S,F), end = cdb[6..8]; BCD when NEC mode (`damsfbcd`, set by MODE
  SENSE page 0x0F, already in the RTL) else binary; pos = (M*60+S)*75+F; count = end - pos (0 if
  end <= pos); pos - 150 (0 if below 150); then `atapi_cmd_read_cd(pos, count)` with cdb[9] as
  the data selection (a plain MSF CDB has no such byte at cdb[9]; NP2kai reads it regardless).
  Needed in RTL: a 1176-word reply buffer (the current one is 1024 words,
  `dp_words <= 11'd1024`), a per-reply byte count in place of the fixed `cy <= 16'd2048`, the
  track-type lookup from the PCD header buffer, the sync/header/user/EDC offsets in the block
  fetch (`e_off_add`, `e_n`), and the MSF decode; roughly 300-500 RTL lines plus benches. GET
  CONFIGURATION (0x46) keeps NP2kai's little-endian feature header and 512-byte reply, and READ
  SUB-CHANNEL its 0x12 length, both MMC deviations NP2kai has. Software: none known; no PC-98
  driver or title in the tree issues 0x46, 0xBE or 0xB9 (the CD-ROM players read with READ(10)).
  Open points for the owner: NP2kai's MODE1 user-data offset (+24) contradicts MMC (+16) and
  MAME's `t10mmc.cpp` READ CD (`case T10MMC_CMD_READ_CD`, l.603 and l.942, which also rejects illegal field combinations); follow
  NP2kai unless a title needs MMC. **Done when:** a bench (extend `tb_pc9821_atapi`, fail-first
  against the current abort) issues 0xBE on the PCD and raw 2352 images of C28 for cdb[9] =
  0xF8, 0x10, 0x00, 0x90, 0xA0, 0xE0, 0x08, a sector in an audio track (2352 bytes) and an
  out-of-range LBA, and 0xB9 in binary and BCD MSF (with count <= 0 and pos < 150), and checks
  the byte count in 0x644/0x648/0x64A and the bytes against the image offsets above, the
  expected values taken from NP2kai's code as quoted (never from the RTL); a plain ISO answers
  0x21; and a multi-sector 0xBE continues with 2048-byte reads. Optional Xe10 test (the drive is
  a Sony CDU76E-class unit, so its answers show what the real drive does, but NP2kai stays the
  reference): add a READ CD row beside `READ10WARM` in `tools/hwprobe/xe10t/sec_storage.inc`'s
  `/CD` section (a MODE1 data disc inserted; the existing capture
  `docs/probes/XE10T-XE10-CD.TXT` holds no READ CD row, and its drive timed out every media
  command): packet 0xBE with
  LBA 16, count 1, cdb[9] = 0xF8 then 0x10, record status, error, byte count (0x648/0x64A) and
  the first 32 bytes. A 2352/2048 count means the drive matches NP2kai; an abort or a shifted
  user-data offset is a real divergence to report here before building.
