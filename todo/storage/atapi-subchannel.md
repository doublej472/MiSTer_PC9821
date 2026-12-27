# ATAPI READ SUB-CHANNEL formats 02h and 03h (MCN, ISRC).

- Status: **CAPTURE-PENDING**
- Theme: storage

The core and NP2kai (`cbus/atapicmd.c:1259-1327`) answer format 01h and end 02h and 03h with CHECK CONDITION
and no sense change. MAME returns zeros of the allocation length (`t10mmc.cpp:1256-1258`). The images the core
mounts carry no such codes, so the question is only what a drive says when a disc has none.

**The reply in SFF-8020i / MMC** (24 bytes, not captured): byte 1 the audio status, bytes 2-3 = 0014, byte 4
the format. 02h: byte 8 bit 7 = MCVal, bytes 9-21 the digits. 03h: byte 5 ADR/Control, byte 6 the track, byte
8 bit 7 = TCVal, bytes 9-23 the ISRC.

**Affected:** PATACD.SYS builds `42 <MSF> 40 <format>` with allocation 0x18 (its file offsets 0x7AC-0x7EA), so
an MSCDEX UPC call (IOCTL 0x0E) through it fails. It may be part of the Known issue "rejects some direct
driver calls"; no trace ties them.

**Xe10 test** (built as `CDPROBE /A` row A-SUB, dosrun batch D2, audio legs only): with an audio CD after READ TOC,
byte limit 24, `42 02 40 02 00 00 00 00 18 00 00 00` and `42 02 40 03 00 00 01 00 18 00 00 00`, stopped and
playing, then with a data disc. Log status, sense, byte count and all 24 bytes.

The core ends both formats with CHECK CONDITION and sense 00/00/00, stopped and playing
(`docs/probes/core/CDPROBE-CORE-rc-9aa4d36ec-s5-AUDIO.TXT:365-367`). The data-disc leg stays in batch F5.

**Done when:** the capture is committed, `tb_pc9821_atapi` asserts its reply or its sense, fail-first, and the
Known issues sentence names what still fails.
