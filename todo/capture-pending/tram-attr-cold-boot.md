# Cold-boot TRAM attribute bytes at 0xA3FE0-0xA3FFC.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The text RAM's
power-up image of the memory-switch tail (`src/pc9821/core/pc9821_text_mem.sv`
`.INIT_BYTES(256'h81e1_00e1_00e1_01e1_00e1_0ce1_05e1_4800),` at `.INIT_OFFSET(14'h2FF0)`) seeds
E1 into the attribute cells at 0xA3FE4-0xA3FFC from `docs/probes/MEMSW.TXT`, a capture taken
after DOS, while the bench calls the E1 at 0xA3FE0 DOS's and seeds 00 there
(`tests/pc9821/tb_pc9821_tram_attr_pack.sv` "0xA3FE0 is seeded 00, the capture's E1 there is
DOS's"). Which bytes the machine holds before DOS writes the screen is unmeasured. Affected
software: none known (DOS rewrites the screen). **Xe10 test:** boot a probe before DOS loads
(a boot-sector or ITF-menu path) and dump 0xA3FE0-0xA3FFF, both bytes of each cell; core first.
**Done when:** the capture is committed and the seed and the bench follow it, the bench
asserting the capture's bytes.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- reference book, https://vtda.org/docs/computing/NEC/PC-9800TechnicalDataBookHARDWARE+OCR_1993.pdf: The NEC databook (HARDWARE 1993, section 6.3 memory switches) says memory switches are 'held in non-volatile memory (part of the text VRAM)', that writes to this area are normally prohibited (enabled with OUT 68h,0Dh, then storing e.g.
