# Three benches hold a dozen glyph bitmaps from the machine's font.

- Status: **WORK**
- Theme: reverification

`tests/pc9821/tb_pc9821_gdc_text.sv`, `tests/pc9821/tb_pc9821_cg_read_path.sv` and
`tests/pc9821/tb_pc9821_font_fetch.sv` use real font cells as stimulus. No other file carries font
data.
**Done when:** the three use invented patterns, the one-byte 0x09-0x0B CRC check in
`tb_pc9821_cg_read_path.sv` runs on a synthetic glyph with its own CRC, and each bench still fails on
the mutant it was written for.
