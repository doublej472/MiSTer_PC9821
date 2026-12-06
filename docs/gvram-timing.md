# GVRAM access timing: the Xe10 captures behind the GVRAM periods

The GVRAM's per-access cost is modelled from the Xe10's own captures (`pc9821_gvram_arb.sv`,
`GVRAM_RD_HOLD` and the Xe10 table; `tb_pc9821_gvram_latency`, `tb_pc9821_xe10_latency`). Every
constant is a time in ns, converted from `SYS_CLOCK_HZ`, so an access costs the same wall clock
at every profile clock. The captures are decoded by `tools/hwprobe/gfxbenc2/gfxbenc2_decode.py`
(GFX2/GFXB) and `tools/hwprobe/xe10t/xe10t_decode.py` (XE10T, XE10V, XE10W, XE10X).

## Fast timing: the three periods (GVRAM_PERIODS)

| shape | machine | capture (`docs/probes/`) |
|---|---|---|
| plain plane-window word WRITE | 142 ns (0.1420 us/word) | `GFXB.TXT` `GVRAM0(A8000) WRITE=13753 KB/s`, the plain GRCG-off fill (`rep stosw`); GFX2's PW1-PW4 rows agree to 15 % net of their control row (CTRLPW) |
| plain plane-window word READ | 478 ns (0.4784 us/word) | `GFX2.TXT` "NET OF CONTROL": PW4RW 300.0 ns/access and PLANE_COPY 320.4 ns/access each measure one plane word's read plus write (mean 310.2); the write half is GFXB's 142, so the read is 2 x 310.2 - 142 = 478.4. Cross-checks: GFXB's READ row (0.6135 us/word, `GVRAM0 READ=3184` KiB/s at the decoder's KiB = 1024, gross of its `rep lodsw` loop) and GFX2's read half of PW4RW (+1934 clk_sys/sprite over 64 reads = 604 ns/read, gross of the loop's OR) |
| PW4RW per plane access | 300.0 ns | `GFX2.TXT` (54650 - 16255) / 128 |
| PLANE_COPY per access / per word | 320.4 / 640.9 ns | `GFX2.TXT` (14038 - 3784) / 32, and 2x |
| GRCG RMW store | 104 ns (103.9) | `GFX2.TXT` GRCG_RMW - CTRLGC = (4614 - 2952) / 16 stores: the GRCG's own read-merge-write of one CPU store, whatever the plane mask. A CPU-driven four-plane RMW is 8 plane accesses (the PW4RW row) |
| busy scene, per sprite | 3743.5 clk_sys | `GFX2.TXT` GRCG_RMW 230.7 + PW4RW 2732.5 + EGC3100SP 780.3 |
| the same scene as the decoder prints it | 5117.8 clk_sys | EGC3100 (page 1 -> page 0) in place of the same-page row; the difference, +1374.3 clk_sys/sprite, is the 0xA6 access-page switch, an I/O cost, not a GVRAM plane access |

Not measured: the TCR read (no matched control row: the decoder's "the EGC and text rows are
gross-only"); the RTL charges it the READ period. The EGC rows are gross-only too, so no
EGC-specific constant exists (`docs/trade-candidates.md` T101).

## Xe10 timing: the class table

With OSD I/O timing = Xe10 every CPU access is priced from the generated class table
(`pc9821_xe10_timing_pkg`, from `tools/xe10_classes.csv`, where every row's capture is cited;
`tools/check_xe10_table.py` re-derives it). A class is the direction, the GRCG kind (plain, TDW,
RMW; a GRCG read is the TCR compare read), the width (one GVRAM word or two), the raster phase and
the display mode.

XE10X /RDLAT (`docs/probes/XE10X-XE10-RDLAT1.TXT`, `-RDLAT2.TXT`; every class swept with 0..64
nops between accesses) shows two shapes:

- **A store is rate-shaped**: the CPU work between stores hides inside the period (GW/TDW/RMW
  hidden_frac 0.84-0.93 in every mode). The table's store row is the nop-0 time per store.
- **A read is latency-shaped**: the work between reads adds to them (GRW 24V 650.9 ns at nop 0,
  1309.0 at nop 64, `XE10X-XE10-RDLAT1.TXT:230-236`; hidden_frac 0.02-0.04 for GRW, GRD and TCRW
  in every mode). The table's read row is the nop-0 row less its control loop. A rate-shaped read
  hides it instead: `docs/probes/core/XE10X-CORE-h6-85942c3c-s3-XE10-RDLAT1.TXT:230-236` reads
  653.3 -> 895.7.

**Raster phase.** On a graphics line every class runs 1.09-1.17x slower (`_A`) than in the blank
(`_V`/`_O`, which agree); the wipe's RMW fill showed it first (1.198 ms a step, 1.022 ms inside
the blank).

**Display mode.** At 31 kHz the costs are lower: GRW 572.2 / 639.8 ns net at 31 kHz against
623.9 / 697.0 at 24 kHz (`XE10X-XE10-RDLAT1.TXT:432`, `:332`, `:230`, `:130`); RMW 221.7 / 272.6
against 255.3 / 299.5 (`XE10X-XE10-RDLAT1.TXT:469`, `:369`; `XE10T-XE10.TXT:141`;
`RWIPE-XE10.TXT:16`, the GV_WR_RMW_1W rows). The 31 kHz-with-256-colours column is not measured
(the /RDLAT kit's 640x480 mode runs only the text and PEGC rows) and carries the 31 kHz rows; the
31 kHz two-word columns carry the 24 kHz rows (both marked in the CSV).

**Two GVRAM words.** A word at dword offset 1 (byte enables 0110) costs what the dword costs:
XE10V /MISAL `RMW_W1 = RMW_D0`, `TDW_W1 = TDW_D0`, `PLN_W1 = PLN_D0`; XE10W /MISAL2 `GRW_1 =
GRD_0`. A word across a dword boundary (offset 3) is two CPU accesses and costs two words:
`docs/probes/XE10V-XE10-MISAL1.TXT:47` (`RMW_W3_O ... pit=1286/1301/1310`) 517.0 ns = 1.96 x
RMW_W0_O.

**The plain two-word store is bimodal**: about 200 ns (228 on a graphics line) in some loops and
282 (322) in others (`XE10V-XE10-MISAL1.TXT:135` `PLN_W1_O ... pit=489/493/505` 195.9 against
`XE10V-XE10-MISAL2.TXT:135` `PLN_W1_O ... pit=703/708/718` 281.3; item 151). The table charges
the upper mode, which XE10T W32 reads at every device-bound point of its sweep (nop 0-16,
`XE10T-XE10.TXT:68-72`).

**The core CPU's own share of a read** (`XE10_MEM_CPU_CYC`) is a measurement of this core, not of
the machine: the unpaced read in Fast costs 155.0-155.8 ns net = 14 clk_sys at 90 MHz
(`docs/probes/core/XE10X-CORE-h6-85942c3c-s3-FAST-RDLAT1.TXT:34` `GRW_24O ... nop=64`, and the
TCRW rows alike), of which 6 are the port's request-to-response (tb_pc9821_xe10_latency's Fast
pins), so 8 clk_sys are the CPU's. The text RAM's read gives the same 8 (21 - 13).
