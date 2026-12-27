# ATAPI READ CD (0xBE) and READ CD MSF (0xB9).

- Status: **WORK**
- Theme: storage

NP2kai implements both (`cbus/atapicmd.c`, `atapi_cmd_read_cd` at :811, `atapi_cmd_read_cd_msf` at :917); the
core aborts them. No PC-98 driver or title is known to send them; the CD players read with READ(10).

**NP2kai's behaviour, to be matched:**

- **0xBE:** LBA = cdb[2..5], count = cdb[6..8], selection = cdb[9]; the sector type in cdb[1] is ignored.
  Count 0 completes without data. A bad LBA: CHECK, ILLEGAL REQUEST, ASC 21.
- **An audio sector** (or one in no track) returns all 2352 bytes whatever cdb[9] says. The PCD header holds
  each track's control nibble (`cue2pcd.py`, `header()`).
- **A data sector** is built from the raw bytes in this order: sync (bit 7, only with a header) raw[0..11];
  header (bits 6:5 = 01 or 11) raw[12..15]; subheader (10 or 11) without user data, 8 zero bytes; user data
  (bit 4) raw[24..2071]; EDC/ECC (bit 3) raw[2064..2351]. F8 gives 2352 bytes, 10 gives 2048, nothing selected
  gives DRQ with 0 bytes.
- **Later sectors** of a multi-sector count come as plain 2048-byte reads (`ideio.c`, `IDETC_ATAPIREAD`).
- **A plain 2048-byte ISO** answers ILLEGAL REQUEST / 21 (`fdd/sxsicd.c`, `sxsicd_readraw`); a PCD or a raw
  2352 image works.
- **0xB9:** start cdb[3..5], end cdb[6..8] as M,S,F, BCD in NEC mode (page 0x0F), else binary; count = end -
  start (0 if not positive), position less 150 (not below 0), then as 0xBE.

User data at +24 is right for MODE2 form 1 only; for MODE1, MMC and MAME (`t10mmc.cpp:603`, `:942`) use +16.
The proposal is to follow NP2kai unless a title needs MMC.

**RTL needed:** a 1176-word reply buffer (1024 now), a byte count per reply, the track-type lookup, the field
offsets and the MSF decode; about 300-500 lines.

**Optional Xe10 row** (`/CD`, a MODE1 disc, a known-good drive): 0xBE at LBA 16, count 1, selection F8 and 10;
status, byte count and the first 32 bytes.

**Done when:** `tb_pc9821_atapi` fails on the abort, then checks 0xBE on the C28 images for F8, 10, 00, 90,
A0, E0 and 08, an audio sector, a bad LBA, a plain ISO and a multi-sector count, and 0xB9 in binary and BCD
with the edge cases, all against the rules above.
