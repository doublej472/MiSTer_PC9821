# Cold-boot TRAM attribute bytes at 0xA3FE0-0xA3FFC.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The text RAM powers up with E1 in the attribute cells 0xA3FE4-0xA3FFC, taken from `docs/probes/MEMSW.TXT`, a
capture made after DOS had started. `tb_pc9821_tram_attr_pack` calls the E1 at 0xA3FE0 DOS's and expects 00
there. What the machine holds before DOS writes the screen is unmeasured. Affected: none known; DOS rewrites
the screen.

**Xe10 test:** dump 0xA3FE0-0xA3FFF, both bytes of each cell, from a boot sector before DOS loads; core first.

**Done when:** the capture is committed and the seed and the bench follow it.
