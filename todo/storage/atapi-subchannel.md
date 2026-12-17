# ATAPI READ SUB-CHANNEL formats 02h and 03h (MCN, ISRC).

- Status: **CAPTURE-PENDING**
- Theme: storage

`pc9821_atapi.sv` answers READ SUB-CHANNEL (0x42) with SubQ set only for format 01h
(`else if (cdb[3] != 8'h01) t_senderror(4'd0, 16'd0, 1'b0);`, the `8'h42` case; the 16-byte
reply is `K_SUBCH`), and ends 02h/03h with CHECK CONDITION and no sense change. SubQ clear
(`cdb[2][6]` = 0) returns the 4-byte header for any format, as NP2kai does. NP2kai does the same
for 02h/03h (`atapi_cmd_readsubch`, `cbus/atapicmd.c:1259-1327`: `case 0x01` at
:1291, `default: senderror(drv)` at :1322), and its images carry no MCN/ISRC. MAME answers
format 01h only; any other format returns an all-zero reply of the allocation length with no
error (`src/devices/machine/t10mmc.cpp:1256-1258`, `std::fill_n(data, dataLength, 0)`), so two
references disagree and neither is hardware. **Reply per SFF-8020i / MMC (spec only, no
capture):** 24 bytes (allocation 0x18). Byte 1 audio status, bytes 2-3 data length 0x0014, byte
4 format code 02h/03h. Format 02h (MCN): byte 8 bit 7 = MCVal, bytes 9-21 the 13 ASCII digits,
22-23 zero. Format 03h (ISRC): byte 5 ADR/Control, byte 6 track number (from CDB byte 6), byte 8
bit 7 = TCVal, bytes 9-23 the ISRC. A disc without the code reads with MCVal/TCVal clear and
zeroed digits. Whether an Xe10-class drive (the probed unit is a CDU76E) errors, zero-fills, or
sets the status byte like format 01h is NOT established. A disc image in the core's formats
(ISO, PCD, raw 2352) has no MCN/ISRC source, so the only question is the no-code answer.
**Affected:** PATACD.SYS builds `42 <MSF> 40 <format>` with the IOCTL's subcode as the format
and an allocation of 0x18 for formats 2 and 3 (file offsets 0x7AC-0x7EA of the driver, read from
a user-supplied copy; none is in the tree), so any MSCDEX UPC IOCTL (0x0E) through PATACD.SYS
reaches it. The Known issues line "rejects some direct driver calls" names no IOCTL; a card
trace has not tied it to this. Other software: none known. **Xe10 test:** extend
`tools/hwprobe/xe10t/sec_storage.inc`'s `/CD` section (`cdb_subq` at
:2057 `cdb_subq: .byte 0x42, 0x02, 0x40, 0x01, 0, 0, 0,` is the format-01h poll; the existing
capture `docs/probes/XE10T-XE10-CD.TXT` holds no format 02h/03h row and its TURs end GOOD
but every media command timed out). With a pressed audio CD in the first ATAPI unit, after the READ
TOC, issue through `atapi_cmd` (byte-count limit 24): `42 02 40 02 00 00 00 00 18 00 00 00`
(MCN), `42 02 40 03 00 00 01 00 18 00 00 00` (ISRC, track 1), the same with the audio playing
(after PLAY AUDIO MSF) and stopped, and one CD-ROM data disc. Record per call: status/error,
sense key/ASC (REQUEST SENSE after a CHECK), byte count, and all 24 bytes. Meaning: GOOD with a
24-byte reply and MCVal/TCVal clear = the core returns that block (header, audio status as
format 01h, zero digits); GOOD with zeros = MAME's answer; CHECK with ILLEGAL REQUEST/0x24 =
keep NP2kai's CHECK (set the sense to match); a set MCVal on a disc with a code = the digits are
real and the core still cannot supply them (list under Known issues). Decode with
`xe10t_decode.py` (add the two rows to its selftest). **Done when:** the Xe10 capture is
committed under `docs/probes/`, `tb_pc9821_atapi` asserts the reply (a new `K_SUBCH` variant,
format code in byte 4, length 0x0014, MCVal/TCVal clear) or the CHECK/sense the capture shows,
with expected bytes from the capture row; the bench fails on the current code (it answers CHECK
with unchanged sense, or a 16-byte format-01h block if no format guard); and the Known issues
sentence names what still fails or is removed.
