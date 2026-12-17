# I/O and memory-window access cost: the CG, open-bus and ROM windows.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The Xe10 I/O timing table prices the measured ports and the GVRAM, but the CG window
(0xA4000), the ROM windows (0xCC000, 0xD8000, 0xE8000, 0xF8000) and the open-bus holes have no
row; the core charges them its default memory timing. The capture is committed
(`docs/probes/XAUTO2-XE10-IOK.TXT`, run 1 `XAUTO-XE10-IOK.TXT`;
`tools/hwprobe/xe10t/sec_iok.inc` K11.2-K11.7): per access the CG window costs 814 ns,
C0000/D0000 747, CC000 744, A5000 429, E0000 in digital mode 429 (stores 362), D8000 210 and
E8000/F8000 57-65 (but those two rows time L1 hits: the shadowed ROM is cacheable, nothing is
flushed between windows, and only the first window is cold, max `art=34`, about 407 ns a line
fill; their uncached cost is unmeasured), and code run from GVRAM is about 10x (K7) and 31x
(K7L) slower than from RAM by the rows' PIT columns (18x and 37x net of the control; the ARTIC
medians of 5 ticks are too coarse to quote). The `W8_0071` row's pit column is invalid by
design (it rewrites channel 0, the harness's timebase); only its ARTIC column counts. An uncommitted core run of the same binary read CG 264, C0000 143, CC000 213-235, A5000 140, E0000 140/76
ns in Xe10 timing mode, so the core is faster in every window but two: E8000/F8000 (210 ns) and the misaligned 0x71-0x73 / 0xA1-0xA3 port reads (1.4-2.2x the machine) are slower on the core.
Trade T59 (`docs/dev/trade-candidates.md`) names this capture as the one it lacked (its evidence cites the K7 rows). Affected:
programs that read the CG window in a loop (font readers, kanji renderers) and code run from
VRAM; speed only. Pricing the windows adds guest-visible latency, so it is raised, not decided here; the E8000/F8000 and misaligned-port cost is lost performance.
XE10M v2 `/IOK` ME8000L/MF8000L time the line-fill cost; a re-capture on the Xe10 and the core
settles the cacheable-window cost.
**Done when:** the core's run is committed under `docs/probes/core/`, each window the owner
chooses to price gets a row in `tools/gen/xe10_classes.csv` with a fail-first `tb_pc9821_io_class`
case (expected cost from the capture), and the E8000/F8000 and misaligned-port reads are no
slower than the capture's, judged against an uncached E8000/F8000 row (WBINVD before each
window, or CR0.CD as K1C does) run on the core and the Xe10.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- reference book, https://vtda.org/docs/computing/NEC/PC-9800TechnicalDataBookHARDWARE+OCR_1993.pdf: The databook states that GRCG operation holds the CPU in WAIT and monopolises the bus ('GRCG動作中は、CPUにWAITがかかり…パスが占有されるためDMA転送レートが低下する';
