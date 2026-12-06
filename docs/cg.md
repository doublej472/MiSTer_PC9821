# Character generator (ports 0xA1-0xA9, the 0xA4000 window): the Xe10 captures

The evidence behind `src/pc9821/video/pc9821_cg.sv`. The software-DIP record and mirror the CG
store carries are in [`bios-setup.md`](bios-setup.md).

## CG window dummy page per class and row

NP2kai's `cgwindowset` gives every class one shared dummy page for unused low pages
(`io/cgrom.c:18` `low = 0x7fff0`, `:33-36` `high = low`). The Xe10 does not: the even-page byte is
keyed on class and row (0xA5 bit 5 set/clear reads, XE10CFG /CG CGX table; CRC 6A4B = 16 x 0xFF,
A0DD = 16 x 0x8F).

| class / row | even page | capture |
|---|---|---|
| gaiji (user CG) | 0x8F | `docs/probes/VRAM.TXT`; `KIT1-XE10-CG0-USERCG.TXT:518` `CGW 1056 00 8FFF8F02`. The odd page reads 0x00 for all eight rows and even writes are dropped: the even page is read-only |
| one-byte (ANK) | 0xFF | `KIT1-XE10-CG0-USERCG.TXT:533` `CGX 0001 P20=A97D P00=A97D W20E=6A4B` (0010, 0022, 005C alike) |
| two-byte row 0x5C | 0xFF | `KIT1-XE10-CG0-USERCG.TXT:710` `CGX 215C P20=AB09 P00=4386 W20E=6A4B` (every 0xA1 = 0x01..0x2F) |
| two-byte row 0x09 | 0xFF | `KIT2-XE10-CG2-USERCG.TXT:758` `CGX 2109 P20=2195 P00=6A0A W20E=6A4B W20O=2195 W00E=6A4B W00O=6A0A`; its odd page with 0xA5 bit 5 clear reads 0x00 |
| two-byte row 0x0C | 0xFF | `KIT2-XE10-CG2-USERCG.TXT:806` `CGX 210C P20=6A0A P00=6A0A W20E=6A4B` |
| two-byte row 0x58 | 0x8F | `KIT2-XE10-CG2-USERCG.TXT:822` `CGX 0158 P20=6A0A P00=6A0A W20E=A0DD`; not row 0x5C's 0xFF, although both references decode 0x58-0x5F as one class (NP2kai `cgwindowset` 0x58-0x60 arm) |
| rows 0x0A, 0x0B | 0xFF; odd (bit 5 clear) 0x00, as row 0x09 | `docs/probes/XE10CG3-XE10-CG.TXT:908` `CGX 210A ...`, `:956` `CGX 210B ...` |
| rows 0x0D-0x0F | 0xFF, as row 0x0C | `XE10CG3-XE10-CG.TXT:1004` `CGX 210D P20=4F50 P00=8AE2 W20E=6A4B` |
| rows 0x59-0x5B | 0xFF, as row 0x5C | `XE10CG3-XE10-CG.TXT:1148` |
| rows 0x5D-0x5F | 0x8F, as row 0x58 | `XE10CG3-XE10-CG.TXT:1292` `CGX 215D ... W20E=A0DD`, `:1259` `CGX 005D ... W20E=6A4B`; their odd page and port reads are unstable (see "Rows past FONT.ROM's grid"), so their block byte is not asserted |

Kit 3 (`XE10CG3-XE10-CG.TXT`) walks every 0xA1 = 0x00..0x2F.

## One-byte codes 0x09-0x0B on port 0xA9

A one-byte code 0x09, 0x0A or 0x0B (0xA1 = 0x00) reads its ANK glyph through port 0xA9, the same
bytes as the window's odd page, under both 0xA5 bit-5 settings:
`XE10CG3-XE10-CG.TXT:731` `CGX 0009 P20=0461 P00=0461 W20E=6A4B W20O=0461`, `:875` `CGX 000A
P20=45E2`, `:923` `CGX 000B P20=6F68` (CRC-16/CCITT-FALSE of the pack's FONT.ROM[0x890], [0x8A0],
[0x8B0], the ANK slots of those codes). NP2kai's port decoder takes them as ver0.78 codes and reads a
zeroed slot (`io/cgrom.c:197`, `font/font.c:145-151`); the core follows the capture. A two-byte code
with a low byte of 0x09-0x0B keeps the ver0.78 arm (0x00 with 0xA5 bit 5 clear).

## Rows past FONT.ROM's grid

FONT.ROM's kanji grid ends with row 0x5C (`tools/pack_layout.py` `FONT_SIZE = 0x46800`); a two-byte
code in rows 0x5D-0x7F addresses past it. A CPU read there (port 0xA9 and the window) serves 0x00:
NP2kai's `fontrom` is zero past the rows it loads (`font/font.c` `ZeroMemory(fontrom,
FONTMEMORYSIZE)`, `font/fontv98.c` `v98knjcpy(fontrom, v98fnt, 0x58, 0x5d);`), and 0x00 is the
majority of the automated kit's reads. The machine's residue there is unstable: in rows 0x5D-0x5F, 0xA1 = 0x00..0x2F, the two boots of the automated kit's second run read 33-41 of 48 columns per row as all-zero blocks (CRC 6A0A; `docs/probes/XAUTO2-XE10-CG3A.TXT`, `XAUTO2-XE10-CG3B.TXT`), with different non-zero columns in each boot and often only one of the two halves non-zero, while kit 3's run read only 6-9 zero columns per row (`XE10CG3-XE10-CG.TXT:1259-1402`), so no fixed byte reproduces it. Row 0x58, inside the grid, shows the same
per-read noise on the machine. The column-below-0x20 rule does not hold in those rows either. The
text display's own glyph fetch is unchanged: it reads the pack bytes at the computed address.

## Column below 0x20 and 0xA1/0xA3/0xA5 read-back

**Column below 0x20.** The Xe10 answers a CPU read of such a code with column 0x20's glyph of the
same row. XE10CFG /CG's CGX table (`docs/probes/KIT1-XE10-CG0-USERCG.TXT:534` `CGX 0101 P20=6A0A
P00=6A0A`, 16 zero bytes per half) reads 0xA1 = 0x01..0x1F like 0xA1 = 0x20 in all four rows it
walks (zeros in rows 0x01/0x10/0x22, 0xFF in row 0x5C: `CGX 015C P20=6A4B P00=6A4B`), through port
0xA9 and the window alike.

**Register read-back.** `docs/probes/PORTS.TXT` (probe2 `tab_latches` scan, no writes) reads
`00A1=2F 00A3=57 00A5=0F 00A9=00`, with the open 0xA7/0xAB/0xAD/0xAF reading FF; `VRAM.TXT`,
`MEMSW.TXT`, `PIT-fixed.TXT`, `PITPH.TXT`, `RDBACK.TXT` and `WIPE-rerun.TXT` repeat the four bytes
(seven read-only captures). NP2kai attaches a read handler only at 0xA9 (`io/cgrom.c:240-243`).
