# GVRAM access timing: the Xe10 captures behind the GVRAM periods

What a CPU access to graphics memory costs on a real Xe10, and what the core charges for it. The
model is in `src/pc9821/core/pc9821_gvram_arb.sv`; `tb_pc9821_gvram_latency`,
`tb_pc9821_gvram_xe10_store` and `tb_pc9821_xe10_latency` check it.

Every constant is a time in ns, converted from `SYS_CLOCK_HZ`, so an access costs the same wall-clock
time in every build profile. The decoders are `tools/hwprobe/gfxbenc2/gfxbenc2_decode.py` (GFX2,
GFXB) and `tools/hwprobe/xe10t/xe10t_decode.py` (XE10T, XE10V, XE10W, XE10X). Capture names are files
in `docs/probes/`.

## Fast timing: the three periods (GVRAM_PERIODS)

With OSD CPU IO port timing = Fast the core charges three floors:

| constant | access | ns | source |
|---|---|---|---|
| `GVRAM_WR_HOLD` | plain plane-window word write | 142 | `GFXB.TXT` `GVRAM0(A8000) WRITE=13753 KB/s`; the GFX2 rows agree to 15 % net of control |
| `GVRAM_RD_HOLD` | plain plane-window word read | 478 | derived, see below |
| `GVRAM_GR_HOLD` | GRCG RMW store | 104 | `GFX2.TXT` (4614 - 2952) / 16 = 103.9, net of control |

**The read is derived, not measured.** GFX2's read-plus-write loops average 310.2 ns per access, and
2 x 310.2 - 142 = 478.4. The store in those loops may be partly hidden, so 478 ns is a lower figure than
the measured plain read: 623.9 ns net off a graphics line and 697.0 on one
(`docs/probes/XE10X-XE10-RDLAT1.TXT`, GRW).

**The GRCG figure is a floor under the machine's period.** XE10T times the same back-to-back store
gross at 255.6 ns (`docs/probes/XE10T-XE10.TXT:123`). The Xe10 timing below charges that kind of row.

The whole-loop figures the bench also uses, all from `GFX2.TXT`. Scene costs are in clocks of 50 MHz,
gross of the control row:

| shape | cost | derivation |
|---|---|---|
| PW4RW, per plane access | 300.0 ns | (54650 - 16255) / 128 |
| PLANE_COPY, per access / per word | 320.4 / 640.9 ns | (14038 - 3784) / 32, and twice that |
| busy scene, per sprite | 3743.5 clocks | GRCG_RMW 230.7 + PW4RW 2732.5 + EGC3100SP 780.3 |
| the same scene, as the decoder prints it | 5117.8 clocks | EGC3100 copies between pages: +1374.3 clocks for the 0xA6 page switch, an I/O cost |

**The GRCG's extra clock.** At a clk_sys of 80 MHz or more the GRCG presents a store one clock after
its capture (trade T28). The 16-bit RMW and TDW streams hide it inside their period. The 32-bit
shapes pay it and stay under their captures of 201.9 and 182.8 ns (`tb_pc9821_grcg_present`).

**Not measured:** the TCR (tile compare) read, which the RTL charges the read period, and any
EGC-specific period (`docs/dev/trade-candidates.md` T101).

## Xe10 timing: the class table

With OSD CPU IO port timing = Xe10 every CPU access is priced from a generated table. The source is
`tools/gen/xe10_classes.csv`, where every row cites its capture. `tools/check/check_xe10_table.py`
re-derives it and `pc9821_xe10_timing_pkg` holds it.

A class is the direction, the GRCG kind (plain, TDW, RMW, or the TCR read), the width (one GVRAM word
or two), the raster phase and the display mode.

**Stores and reads are charged differently** (`XE10X-XE10-RDLAT1.TXT`, `-RDLAT2.TXT`):

- A store is rate-shaped: CPU work between stores hides inside the period. The table holds the time
  per back-to-back store.
- A read is latency-shaped: work between reads adds to them. A plain read takes 650.9 ns alone and
  1309.0 with 64 nops between reads. The table holds the back-to-back row less its control loop.

**Raster phase.** On a graphics line every class runs 1.09-1.17x slower (`_A`) than in the blank
(`_V`, `_O`).

**Display mode.** Costs are lower at 31 kHz (captures in the CSV):

| class, off / on a graphics line | 24 kHz | 31 kHz |
|---|---|---|
| plain read, net (GRW) | 623.9 / 697.0 ns | 572.2 / 639.8 ns |
| RMW store | 255.3 / 299.5 ns | 221.7 / 272.6 ns |

Two columns are not measured and the CSV marks them: 31 kHz with 256 colours carries the 31 kHz rows,
and the 31 kHz two-word columns carry the 24 kHz rows.

The packed-pixel (PEGC) rows were all measured with the 256-colour display on, those in the 24 kHz and
31 kHz columns included.

**Two GVRAM words.** A 16-bit word at dword offset 1 costs what the dword costs (`XE10V` `/MISAL`,
`XE10W` `/MISAL2`). A word at offset 3 crosses a dword boundary, is two CPU accesses and costs two
words: `docs/probes/XE10V-XE10-MISAL1.TXT:47` `RMW_W3_O ... pit=1286/1301/1310`, 517.0 ns.

**The plain two-word store is bimodal.** It takes about 200 ns (228 on a graphics line) in some loops
and 282 (322) in others: `docs/probes/XE10V-XE10-MISAL1.TXT:135` `PLN_W1_O ... pit=489/493/505`
against `docs/probes/XE10V-XE10-MISAL2.TXT:135` `PLN_W1_O ... pit=703/708/718`. The table charges the
upper mode, which `docs/probes/XE10T-XE10.TXT:68-72` reads at every device-bound point. The open
question is `todo/video/gvram-store-period.md`.

**The core CPU's share of a read.** `XE10_MEM_CPU_CYC` = 8 clk_sys is subtracted from the read charge.
It is a measurement of this core, not of the machine: an unpaced read costs 14 clk_sys at 90 MHz, of
which 6 are the port's (`docs/probes/core/XE10X-CORE-h6-85942c3c-s3-FAST-RDLAT1.TXT:34`
`GRW_24O ... nop=64`).

## Line reads: code fetched from the planes

The CPU caches no code from the VGA window, `E0000-E7FFF` or the PEGC linear window (trade T59), so it reads a 16-byte line on each fetch
there. The arbiter serves the line plainly, whatever the GRCG and EGC modes, and charges it one period at
its first byte: `GVRAM_LINE_HOLD`, four plain reads, with Fast timing; `XE10_CODE_LINE_NS` = 2910 ns with
Xe10. That is the K7 run, 33 lines, from A800 net of the same run from RAM:
`docs/probes/XAUTO2-XE10-IOK.TXT:165` `K7_RAM trials=5 art=5/5/8 pit=24/25/47` and `docs/probes/XAUTO2-XE10-IOK.TXT:167`
`K7_A8 trials=5 art=34/35/36 pit=260/263/275`, (260 - 24) / 2.4576 / 33 us. `run_vram_code.sh` checks
that K7 and K7L from A800:0000 take no longer than on the Xe10.
