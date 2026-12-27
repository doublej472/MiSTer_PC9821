# I/O and memory-window access cost: the CG, open-bus and ROM windows.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The CPU IO port timing `Xe10` table has no rows for these windows, so the core charges its default memory time. Measured
on the Xe10 (`docs/probes/XAUTO2-XE10-IOK.TXT`), against an uncommitted core run of the same binary in Xe10
timing:

| access | Xe10 ns | core ns |
|---|---|---|
| CG window 0xA4000 | 814 | 264 |
| 0xC0000, 0xD0000 | 747 | 143 (0xC0000) |
| 0xCC000 | 744 | 213-235 |
| 0xA5000 | 429 | 140 |
| 0xE0000, digital mode | 429, stores 362 | 140, stores 76 |
| 0xD8000 | 210 | not recorded |
| 0xE8000, 0xF8000 | 57-65 | 210 |

The last row times L1 hits on the Xe10 (a line fill is about 407 ns), so its uncached cost is unknown. Code
run from GVRAM is 10x (K7) and 31x (K7L) slower than from RAM. Word reads at 0x71-0x73 and 0xA1-0xA3 take
1.4-2.2 times the machine's time on the core.

Two kinds of work follow. The slow windows are priced under CPU IO port timing `Xe10` and left unpriced in `Fast`, by
the Xe10-timing rule (c5138c16f); a large area cost goes to the owner with the default "build it". The places where the core is slower are lost performance. Affected: programs that read the CG
window in a loop, and code run from VRAM; speed only.

**Next:** XE10M v2 `/IOK`, whose ME8000L and MF8000L rows time the line fill, on the core and the Xe10.

**Kit 13 (step 4):** the Xe10 rows repeat XAUTO2's (`docs/probes/KIT13-XE10-IOK.TXT`). Per access, Xe10
against core: CG window 0xA4000 814 against 245 ns; 0xC0000 and 0xD0000 744-747 against 121-124; 0xCC000 747
against 191; 0xA5000 429 against 121; 0xE0000 read 429 against 121, store 362 against 111; 0xD8000 210
against 191; E8000/F8000 60 (an L1 hit) against 191, 343 for a line fill. Code run from 0xA8000 is about 19
times slower than from RAM on the Xe10 and at RAM speed on the core. Pricing the slow windows is the owner's
T59; the E8000/F8000 L1 hit is a core loss worth fixing on its own.


**XE10T:** a byte read of the CG window takes about 773 ns net (`docs/probes/XE10T-XE10.TXT:274` `CGWINR8`, pit
4042 against a control of 150 per 2048 reads). That agrees with XAUTO2 and kit 13 to within 6 %.

**One way to price it.** OSD CPU IO port timing = Xe10 already prices the GVRAM, text RAM and PEGC windows. The CG window
and EGC reads (T101) could use the same rule in `pc9821_memory_subsystem`. A CPU access presented to a priced
window would start that window's period, and the next CPU access to any priced window would wait (its valid
masked, its ready held) until the period ends. That is one access per period. Each period would start when its
access is presented, not when it is accepted, so an access alone is no slower. A read's period would be the
capture's net time, because the CPU loop overlaps it.

**Done when:** both captures are committed, each window chosen for pricing has a row in
`tools/gen/xe10_classes.csv` with a fail-first `tb_pc9821_io_class` case, and the E8000/F8000 and
misaligned-port reads are no slower than the machine's.
