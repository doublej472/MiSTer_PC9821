# Character generator (ports 0xA1-0xA9, the 0xA4000 window): the Xe10 captures

What a CPU reads back from the character generator, where the Xe10 differs from NP2kai. The RTL is
`src/pc9821/video/pc9821_cg.sv`. The software-DIP record held in the same store is in
[`bios-setup.md`](bios-setup.md).

A two-byte character is selected by its column in 0xA1 and its row in 0xA3. A one-byte character has
0xA1 = 0x00 and its code in 0xA3. 0xA5 bit 5 selects the half of a wide glyph. The bytes are read
through port 0xA9 or the 0xA4000 window. For the classes below the window's even page holds no glyph
data. Capture names are files in `docs/probes/`.

## CG window dummy page per class and row

The even page reads a constant that depends on the class and the row. NP2kai uses one shared dummy
page for all classes; the captures outrank it.

| class or row | even page | capture |
|---|---|---|
| gaiji (user characters) | 0x8F, read-only | `VRAM.TXT`; `KIT1-XE10-CG0-USERCG.TXT:518` |
| one-byte (ANK) | 0xFF | `KIT1-XE10-CG0-USERCG.TXT:533` |
| rows 0x09-0x0B | 0xFF | `KIT2-XE10-CG2-USERCG.TXT:758`; `XE10CG3-XE10-CG-USERCG.TXT:906`, `:954` |
| rows 0x0C-0x0F | 0xFF | `KIT2-XE10-CG2-USERCG.TXT:806`; `XE10CG3-XE10-CG-USERCG.TXT:1002` |
| row 0x58 | 0x8F | `KIT2-XE10-CG2-USERCG.TXT:822` |
| rows 0x59-0x5C | 0xFF | `XE10CG3-XE10-CG-USERCG.TXT:1146`; `KIT1-XE10-CG0-USERCG.TXT:710` |
| rows 0x5D-0x5F | 0x8F | `XE10CG3-XE10-CG-USERCG.TXT:1290` |

- Writes to the gaiji even page are dropped. In that capture the odd page reads 0x00 for all eight rows.
- Rows 0x09-0x0B read 0x00 on the odd page with 0xA5 bit 5 clear.
- In the captures' `CGX` rows, CRC 6A4B is 16 bytes of 0xFF, A0DD is 16 of 0x8F and 6A0A is 16 of 0x00.

## The window of a one-byte code: 64 bytes

A one-byte code's window repeats every 64 bytes, not 32. Where address bit 5 is clear the 32 bytes
are the glyph: even bytes 0xFF, odd bytes the 16 rows. Where bit 5 is set, even bytes read 0xFF and
odd bytes 0x00, the blank right half of an 8-dot cell. 0xA5 bit 5 makes no difference. Two-byte codes
repeat every 32 bytes. Evidence: the CGRAW dumps of codes 0041 and 0042 (both 0xA5 settings) against
2110 and 2100 in `KIT13-XE10-CG4A.TXT:1456-1463` and `KIT13-XE10-CG4B.TXT:1456-1463`.

## Row byte 0x00

A two-byte code with 0xA3 = 0x00 reads 0x00 through the port, both halves, and through the window,
both pages, for every column 0x01-0x2F in both boots (`KIT13-XE10-CG4A.TXT:1404-1450`, `CGX 2100 P20=6A0A`). Port
0xA9 reads 00 for 0xA3 = 00 and 80 in columns 01, 21, 2F and 7E as well, and 0xA3 bit 7 is ignored for the others
(`LNX-XE10-CGJIS.TXT`). The core fetches nothing for such a code and answers 00.

## One-byte codes 0x09-0x0B on port 0xA9

A one-byte code 0x09, 0x0A or 0x0B reads its ANK glyph through port 0xA9. The
bytes are the same as on the window's odd page, for both settings of 0xA5 bit 5
(`XE10CG3-XE10-CG-USERCG.TXT:729`, `:873`, `:921`). NP2kai reads zeros there; the capture outranks it.

A two-byte code in rows 0x09-0x0B is different: it reads 0x00 with 0xA5 bit 5 clear.

## Rows past FONT.ROM's grid

FONT.ROM's kanji grid ends with row 0x5C (`FONT_SIZE = 0x46800` in `tools/images/pack_layout.py`).
A CPU read of rows 0x5D-0x7F returns 0x00, through the port and the window, as NP2kai's zeroed font
image does.

The machine has no fixed answer to copy. In rows 0x5D-0x5F most columns read as zeros in one kit's two
boots, with different non-zero columns in each (`XAUTO2-XE10-CG3A-USERCG.TXT`,
`XAUTO2-XE10-CG3B-USERCG.TXT`). Another run read few zero columns
(`XE10CG3-XE10-CG-USERCG.TXT:1257-1400`). Row 0x58, inside the grid, shows the same noise. The
column rule below does not hold in rows 0x5D-0x5F either.

The text display's own glyph fetch is not affected: it reads the pack bytes at the computed address.

## Column below 0x20 and 0xA1/0xA3/0xA5 read-back

**Column below 0x20.** A CPU read of columns 0x01..0x1F returns column 0x20's glyph of the same row,
through port 0xA9 and the window alike (`docs/probes/KIT1-XE10-CG0-USERCG.TXT:534`, rows 0x01, 0x10,
0x22 and 0x5C).

**Register read-back.** 0xA1, 0xA3 and 0xA5 read 2F, 57 and 0F at the DOS prompt and 0xA9 reads 00.
0xA7, 0xAB, 0xAD and 0xAF read FF. Evidence: `PORTS.TXT`, repeated by `VRAM.TXT`, `MEMSW.TXT`,
`PIT-fixed.TXT`, `PITPH.TXT`, `RDBACK.TXT` and `WIPE-rerun.TXT`. NP2kai has a read handler only at
0xA9.
