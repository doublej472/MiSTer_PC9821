# ATAPI MODE SELECT with no data-out phase.

- Status: **CAPTURE-PENDING**
- Theme: storage

The core, like NP2kai (`cbus/atapicmd.c:345-348`, `:1021-1041`), ends MODE SELECT(10) (0x55) at once without
taking the parameter list; SP = 1 gives ILLEGAL REQUEST / INVALID FIELD, and MODE SELECT(6) (0x15) aborts. A
page 0x0E (audio volume) written by a host is lost, and MODE SENSE returns constants. MAME takes the list in a
data-out phase for both commands (`t10mmc.cpp:155-160`, `:499-504`, `:1620-1655`) but only logs the volume.
The Xe10's drive has never been sent the command. Affected: none known; NECCDD.SYS and PATACD.SYS are not
shown to use it.

**Xe10 test:** built as `CDPROBE /A` row A-MODE (dosrun batch D2), with a data-out leg in cdprobe's `pkt_run`.
Per case: bank 1, features 0, byte-count limit 0800 (cdprobe's), the CDB, then 0x0644, 0x064E, 0x0648/0x064A,
ERROR, the bytes sent and the times to DRQ and completion.

- (a) `55 10 00 00 00 00 00 00 00 00`: no list; expect GOOD, no DRQ.
- (b) `5A 00 0E 00 00 00 00 00 18 00`: page 0x0E as found.
- (c) `55 10 00 00 00 00 00 00 18 00`: does DRQ rise with 0x0644 = 00? If so, write 8 zero bytes, then
  `0E 0E 04 00 00 00 00 4B 01 FF 02 FF 00 00 00 00` with the volumes changed to 80.
- (d) page 0x0E again, current and changeable (CDB byte 2 = 0E, 4E).
- (e) `15 10 00 00 14 00` with a 20-byte list.
- (f) (c) with SP = 1 (`55 11`) and with PF = 0 (`55 00`).

DRQ in (c): the core needs a data-out phase, and (d) says whether page 0x0E is stored. GOOD at once: the core
is right; note it under Known issues. A sense error for any CDB: that becomes the core's answer, in place of
0x15's abort too.

As built: (c) uses the page as found with both volumes 80, (e) volumes 40; SP = 1 is sent only with the page the
drive reports as current, after the page as found is written back and only if they are equal; the page as found
is written back (SP = 0) at the end and checked. The core: (a) and (c) GOOD with no DRQ
(`docs/probes/core/CDPROBE-CORE-rc-9aa4d36ec-s5-AUDIO.TXT:872`, `out=0`), (e) ABORTED COMMAND (`:919`), SP = 1
ILLEGAL REQUEST 05/24/00 (`:975`).

**Done when:** the capture is committed and the core answers each CDB as the drive does, with a fail-first
`tb_pc9821_atapi` case for each difference.
