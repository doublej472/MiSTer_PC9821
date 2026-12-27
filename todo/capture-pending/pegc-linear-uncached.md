# The PEGC linear window 0xF00000 kept out of the L1.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The z486 preset classes 0xF00000-0xF7FFFF NO_ALLOC, so neither L1 holds a line of it, as for A0000-BFFFF and
E0000-E7FFF. 0xF00000 and the packed bank at 0xA8000 are one VRAM (NP2kai `mem/memvga.c` `memvgaf_rd8`), and
0xE0102 bit 0 switches the window. On the Xe10 a word stored through 0xA8000 reads back at 0xF00000 and the other
way round, also after a WBINVD (`docs/probes/XE10Y-XE10-RUN3-APER2.TXT:30`, `X CELLS APER`). PAR_2PA steps EDI by
4, so a cached line would cost the same bus reads as no cache. Kit 15 settles data loads (below); code fetches stay open. `tb_pc9821_vram_code` holds the core.

**Kit 15 PARS (settled): the Xe10 keeps no data line of the window.** 512 word loads at one address, 0xF00100,
cost what the same loads at A800:0100 cost, in one boot: 750.2 against 749.4 ns net at 24 kHz on a graphics line,
610.4 against 606.4 off it, 676.3 against 667.6 and 563.5 against 559.5 in mode 48
(`docs/probes/KIT15-XE10-APERC.TXT:280`, `:288`, `:320`, `:328`, `:755`, `:763`, `:795`, `:803`, nop 0, PIT net of
the control loop). A cached window would make PARS a hit. The core is the same: PARS equals PKRS, 716.8 ns at
`2PA`, 4.5 % fast (`docs/probes/core/KIT15-CORE-ef429141d-s10-APERC.TXT:280`, `:288`). X APER and every row's
checksum match the Xe10.

**Open: COHERE**, whether a code fetch from the window keeps a line. In protected mode with a 16-bit code selector
based at 0xF00000: A800:0040 <- `B0 A1 CB`, far call 0010:0040, A800:0041 <- A2, the call again. Then A800:0080
<- `B0 B1 CB`, a call, 0xE0102 <- 00, A800:0081 <- B2, 0xE0102 <- 01, the call again. Print the four AL values.
A1 A2 B1 B2 means the code fetch keeps no line. A1 A1 or B1 B1 means it does. No harness has the protected-mode
far call yet.

**Done when:** the COHERE capture is committed. If the Xe10 keeps a code line, restore DIRECT for the window in
the fork, with the bench's expected values taken from the rows.
