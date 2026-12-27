# What 0xA5000-0xA5FFF and 0xA7000-0xA7FFF read on the Xe10.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The core reads FF and drops stores across 0xA5000-0xA7FFF. The only cell of that range any capture reads is
0xA6000: `docs/probes/VRAM.TXT:141-142` and `VRAM2.TXT:153-154` (`A600wrote= 00 FF 55 AA`, `got= FF FF FF FF`).
0xA5000 is timed, not read: its word read costs what the other empty windows cost (`docs/probes/KIT13-XE10-IOK.TXT:116`
`MA5000`; `todo/video/gvram-store-period.md`). NP2kai returns `mem[address]` there and drops stores
(`mem/memtram.c` memtram_rd8, memtram_wr8), but its one handler covers 0xA6000 too, where the Xe10 reads FF, so
the core extends the 0xA6000 row to the whole gap. `tb_pc9821_mmio_fuzz` draws 0xA5000 and 0xA6000 under that
rule. Affected software: none known.

**Xe10 test:** the VRAM probe's write-and-read cell at segments A500, A580, A700 and A7F0, as it does at A600.

**Done when:** the capture is committed, and the core and `tb_pc9821_mmio_fuzz` follow it.
