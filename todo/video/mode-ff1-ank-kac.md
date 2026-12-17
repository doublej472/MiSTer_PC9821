# Mode flip-flop 1 (port 0x68) bits 3 and 5: the 8x8 ANK font and KAC.

- Status: **WORK**
- Theme: video

**WORK** (bit 3) /
**CAPTURE-PENDING** (bit 5). `pc9821_crtc.sv` latches both bits (data 06/07 and 0A/0B; reset
`mode1 <= 8'h98`) and reads them back (`io_dout_r = {1'b0, mode1[6:0]}`), but nothing else reads
`mode1[3]` or `mode1[5]`. The Xe10 reads 0x68 = 0x18 at power-on, bit 3 set
(`docs/probes/KIT1-XE10-CFGWR.TXT`, the `MODE68` rows). **Bit 3**: SET selects the 8x16 ANK
font, CLEAR the 8x8 one. NP2kai: `vram/maketext.c:261-272` (set: `0x80000 + code<<4`; clear:
`0x82000 + code<<4` and `curx |= multiple`, `multiple` :162 is 0x20, the line doubling, only
while the bit is clear and `crt15khz & 1` is 0), the CG window `io/cgrom.c:22` (clear:
`+0x2000`); MAME `nec/pc9801_v.cpp:89` (`FONTSEL_REG` 3 = bit 3; 16 rows when set, else 8),
:95-99 (clear and C/R line count >= 16: 8x8 doubled),
:249 (`m_char_rom[tile*size + FONTSEL*0x800 + row]`) and `nec/pc9801.cpp:281-284` (the CG window
reads the same two areas). The real FONT.ROM holds the 8x8 ANK at `[0x0000:0x0800]` (256 x 8
bytes; 'A' = `18 24 42 7E 42 42 42 00`) and the 8x16 at `[0x0800:0x1800]`, checked on the Xe10
dump. Core now: the text fetch (`ank_rd_addr = fetch_fo ? {code_lo_r, f_raster[3:1]}`,
`pc9821_crtc.sv`) and the CG window (`cg_ank_win_addr`/`cg_ank_port_addr`, `pc9821_cg.sv`)
always read the 8x16 block RAM `u_ank`, which `tools/images/pack_layout.py` fills from
`FONT.ROM[0x800:0x1800]` only (the 0x80000 region holds the whole FONT.ROM, 8x8 included, so the
pack needs no change; the RAM load and its size do). NP2kai's BIOS clears the bit on every INT 18h
AH=0Ah (`bios/bios18.c:140` `gdc.mode1 &= ~(0x2d);`) and sets it again only with DIP SW 1-1
clear, together with the 400-line rows of `crtdata[]` (`:145-146` `gdc.mode1 |= 0x08;`,
`crt += 2;`); it stays clear on the 200-line rows, the 15 kHz mode the core lacks (Known issues), so only a program that writes 0x68 = 06 itself reaches it. MAME's comment
names two titles that run 8x8 text with C/R >= 16 in 24 kHz mode (`pc9801_v.cpp:92-94`); the 8
raster case's doubling is unmeasured on the Xe10. **Bit 5 (KAC, dot access)**: two readings
disagree. NP2kai: while set, `gdc.bitac = 0`, so every text cell is taken as a one-byte ANK code
(`io/gdc.c:447`, `vram/maketext.c:259`), unless its `uPD72020` option is on; `bios18.c:157-158`
sets it for INT 18h AH=0Ah mode bit 3. MAME: the text path does not read it; the CG window uses
`!KAC` as bit 12 of the font offset for codes 0x56/0x57 and in the 0xA9 font read
(`pc9801_v.cpp:419`, :504; `pc9801.cpp:301`, :325), with the comment "HACK: don't know yet how
KAC works" (`pc9801.cpp:319`). Which the Xe10 does is not captured. Software: none known for
either bit. **Test (Xe10, extend `tools/hwprobe/txtmode`, a new state after the seven; same
binary on the core first):** with the standard 25-line screen, TRAM holding ANK text, a kanji
row and a JIS row with attribute bytes, (a) `out 0x68,06` (bit 3 clear), hold 450 VSYNCs,
photograph; `out 0x68,07`, restore; (b) `out 0x68,0B` (KAC set), hold, photograph,
`out 0x68,0A`; (c) with each setting read the CG window: write 0xA1 = 0x41, read 0xA9 for line
0..15 (and for 0x2056 with 0xA5 = 0 then 1), log the bytes. Results: (a) 8x16 glyphs unchanged
means the bit does nothing at 24 kHz (keep the core, close the bit-3 text half; the CG bytes
still decide the window); 8x8 cells doubled means NP2kai/ MAME; a different height or garbage is
a new fact to implement from the photograph; (b) kanji kept means MAME (bit 5 does not touch
text); kanji replaced by ANK-per-byte pairs means NP2kai. **Done when:** the 8x8 ANK rows
(`FONT.ROM[0:0x800]`) are loadable into the ANK block RAM and the text fetch and CG window
select them while `mode1[3]` is clear, with a fail-first bench whose expected rows are the real
FONT.ROM bytes for 'A' (8x8: `18 24 42 7E 42 42 42 00`, each row doubled when the cell is 16
raster lines; 8x16 row 0 `00 00 00 08 14 22 41 41 41 41 7F 41 41 41 00 00` from
`[0x0800+0x41*16]`, same dump) and the NP2kai/MAME layout above; and the Xe10 capture above is
taken and bit 5 follows it (or is closed as not honoured) with a fail-first bench built from
that capture.
