# Trade candidates: area and timing bought with latency or performance

This is the maintainer's decision list. Each entry is a change that saves area, gains timing or fixes
behaviour at a cost in latency or performance. The T-numbers are stable IDs that code, benches and
`todo/` items cite.

- [Open](#open): waiting for the maintainer's decision.
- [Taken](#taken): shipped, with the cost that was accepted. Do not undo one to win back the cost.
- [Refused](#refused) and [Obsolete](#obsolete-or-not-a-trade): do not propose these again
  without new evidence.

Area matters because the design fills almost every LAB of the device
([`timing.md`](timing.md), "Current numbers").

## Rules

- **Raise latency and performance trades; do not decide them.** If a change costs time but the guest
  reads the same values, price both sides and add an entry here.
- **Quote the machine's own cost** where a capture in `docs/probes/` has it. A cost that stays under
  the machine's number is fidelity-neutral and easy to accept.
- **Behaviour changes are out of scope.** A value read differently, a feature removed or a
  capture-pinned timing exceeded is not a trade, whatever the area win.

Standing precedents:

- **Input latency:** up to about 1 ms added in the core is acceptable. USB polling already varies by
  milliseconds. The same values must still arrive in the same order.
- **Storage latency** is malleable, because real drives are slow. Prefer a cost that a capture
  bounds. A stall on a device that waits on `rdy` loses no data.
- **The I/O stall budget** is the user's choice in the OSD: CPU IO port timing Fast (default) or Xe10.
- **Main-RAM latency** near a 486/33 with 60 ns FPM DRAM is fine.

**How to price.** Whole-design area moves by about 30 LABs between seeds. Price a candidate
module-alone with `tools/fit/res_exp_map.py`, and confirm a LAB claim with a seed sweep per side.
Figures marked "est." were never built.

## Open

[`trade-rows-raised.md`](../../todo/owner-decisions/trade-rows-raised.md) tracks the decisions, and
lists the limits of the captures some entries quote. "None" under Costs means no guest-visible cost.

| ID | Change | Saves or gains | Costs |
|---|---|---|---|
| T10 | Remove the hard disk's read-ahead buffer | 15 ALMs and a sector buffer | slower PIO sectors |
| T16 | PCM write FIFO 4 deep -> 2 | 46 flops | more lossless write stalls |
| T19 | DMA live channel registers -> memory | about 20 LABs of flops | unmeasured; needs a redesign |
| T20 | Disk burst 8 sectors -> 16 or 32 | at best 8 % per sector | area; longer worst-case tail |
| T25 | RECALIBRATE on an empty drive answers as the Xe10 does | fidelity | possibly a slower boot |
| T26 | One more register before the SDRAM pins | pin timing | +1 cycle per read |
| T33 | PEGC store buffer depth 8 -> 4 | 446 ALMs | PEGC stores 21-22 % slower |
| T34 | PEGC gather size 4 -> 3 | 220 ALMs | PEGC column stores 12 % slower |
| T39 | Ungate the block adapter's LBA outputs | about 96 ALUTs | none, if the ARM side behaves |
| T42 | PEGC age counters -> one shared counter | about 50 ALMs (est.) | a store may drain up to 1 us late |
| T55 | Exact YM2608 clock-enable counter | about 20 ALMs (est.) | events drift by 0.19 ppb |
| T56 | Capture CD audio without a handshake | about 20 ALMs (est.) | gives up a synchroniser |
| T61 | Pack registers harder in the fit | 53 LABs mean | 0.24 ns of clk_sys |
| T63 | Assemble text-window lines by shifting | 9 ALMs alone, 45 in fits | none; Quartus failed on it |
| T68 | One GRCG presentation register in the arbiter | 279 ALMs | +1 clk_sys on 32-bit GRCG stores |
| T73 | One-hot CPU response mux | unmeasured | none |
| T76 | Give the second hard disk its own engine | overlapped IDE banks | about 674 ALMs and a window |
| T83 | Hold CPU prefetch behind some stores | fidelity | possibly CPU speed |
| T90 | Keep the SDRAM row open for follow-on stores | Dhrystone 9-12 % faster | 0.9-1.4 ns of clk_sys |
| T98 | Pace the graphics GDC at the Xe10's rate | fidelity | slower GDC drawing |
| T101 | Pace EGC reads at the Xe10's rate | fidelity | EGC reads about 2.6x slower |
| T104 | L1 fill prefers an invalid way | fewer refills (est.) | some area (est.) |
| T107 (2) | Share multipliers in two audio filters | 2 DSP blocks | 0.8-0.9 us per stage |
| T112 | Charge an I/O after a non-I/O instruction as the Xe10 does | fidelity | +16-22 ns on such I/O in Xe10 timing |
| T113 | Physical synthesis at `Normal` effort without combinational resynthesis | 1,590 ALMs, no LABs | 0.4 ns `clk_sys`, 0.25 ns `pll_hdmi` (6 seeds) |
| T117 | Time floppy SEEK and RECALIBRATE at the drive's step rate | fidelity | about 3-6 ms per cylinder stepped |
| T118 | Four SDRAM controller timing options | fewer SDRAM busy clocks (unmeasured) | none known; needs a fit |
| T119 | The Intel486 TLB shape: 8 sets x 4 ways, pseudo-LRU | fidelity | half the entries; area unmeasured |

### T10: no read-ahead in `pc9821_ata`

One sector buffer instead of two. Per-sector PIO time stays far under the Xe10's 143.2 us
(`docs/probes/IDELAT-clean.TXT`). The win is small, so take it along with another change.

### T16: `pc9821_pcm86_buf` write FIFO at 2 entries

The FIFO takes port 0xA46C writes. A shallower one raises `io_wr_wait` more often under SDRAM
contention, and loses nothing. No capture bounds it.

### T19: `pc9821_dmac` live `ch_addr`/`ch_count` in memory

The engine and the CPU's register path read different channels in the same cycle. The move needs a
pre-read stage, a second port and merged read-modify-writes. It cannot be done without changing the
I/O bus's same-cycle register read. The programmed copies are already in M10K (T37, T94).

### T20: wider disk bursts

Costs 4 or 12 more M10K and 20-50 ALMs (est.). The gain is nearly zero at the MiSTer's own
file-window speed. The tail after a broken pattern grows from 645 us to about 2.9 ms. A sector takes
97.5 us at width 8, against the Xe10's 143.2 us. Widths above 8 do not build today:
`gen_burst_width_check` refuses them, because the slot decode is three bits.

### T25: RECALIBRATE on an empty floppy drive

The core answers 0x28, as NP2kai does. The Xe10 and qemu answer 0x68.

- 0x28 can make the boot pay about 150 one-second waits if its settle loop is calibrated short.
- The Xe10 marks FDD unit 0 present in `DISK_EQUIP` (0x55C), which needs an answer of the 0x28 kind
  (`docs/probes/itf-paired-7287bed6/*/D2*.TXT`).
- Re-measure first with CPU IO port timing at Xe10 (T1), where 0x28 may cost nothing.
- A decision for 0x68 ships with a RECALIBRATE check in `tb_pc9821_fdc_conform`. Its expected value,
  0x68 plus the unit number, comes from `docs/probes/XE10T-XE10-FDC2B.TXT`, UNIT rows.

The drive's other status bytes are [`fdc-empty-drive.md`](../../todo/storage/fdc-empty-drive.md).

### T117: floppy seek time

The core finishes a SEEK or RECALIBRATE in `RECAL_CYCLES` (20 us) whatever the distance. On the Xe10 the interrupt
comes after about (16 - SRT) x 1.03 ms per cylinder plus about 1 ms (`docs/probes/XE10FD-XE10-FDW.TXT` SEEK rows:
SPECIFY C1 gives 1568, 12845 and 50632 ARTIC ticks for 1, 10 and 40 cylinders; AF gives 2214, 19153, 75819; DF 1253,
9688, 38034). During the move MSR reads CB alone, then RQM|CB with the drive's busy bit, then RQM with the busy bit
until the interrupt (`docs/probes/XE10FD-XE10-F2A.TXT` `MSRSK40 ... msr0=10 log=091@6,081@13,181@50426`); the core
shows CB alone, then the interrupt with RQM and the busy bit.

- Taking it adds the machine's seek time to every head move, read from SRT, as a count of ARTIC-rate ticks.
- Software that times a seek, or issues commands to the other drive during one, would then see the machine's
  answer. None is known.

T117 is taken as work after this release, under a device-timing option to be added, as T98 is
(`todo/storage/disk-mechanics.md`). Until then the seek keeps its current time in both modes.

### T118: SDRAM controller timing options

Four compile-time options for `sdram.v` (commits 215dcbc3c and
eb64d75b5). Each was off by default, and with all four off the controller was
pin-identical to the one without them (`check_sdram_pin_equiv`, five configurations). Each one moves
guest-visible timing. Judge them with the real-controller lines ([`testing.md`](testing.md#real-controller-measurements))
and a fit.

| option | change | the rule it rests on |
|---|---|---|
| `REFRESH_TRIM` | REFRESH leaves for IDLE as soon as the next ACT lands tRC after the last AUTO REFRESH, 2 clocks earlier than today | tRC from the last refresh |
| `REFRESH_PAIR` | on a 128 MB module, chip 1's AUTO REFRESH goes the clock after chip 0's, not tRC later | tRFC is per device; the other chip sees a deselect |
| `PREACT_BANK` | a read's pre-ACT to another bank or chip waits only for the DQM rule, not tRC and tRP | DQM is A[12:11] on both chips, and read data is masked by DQM two clocks earlier (AS4C32M16SB Rev 1.4, Read command) |
| `WRITE_CHAIN` | `ADQM = 1` only: a single-dword store to the running store's chip, bank and row is accepted during its low half; the running store's high half goes without auto-precharge and the next store's halves follow on the next two clocks; a pending refresh ends the chain | the row is open; the last store precharges as a lone store does |

- `REFRESH_TRIM` and `REFRESH_PAIR` move chip 1's refresh and the exits to new cycle constants:
  `REF1_AT = REFRESH_PAIR ? 1 : T_RC`, and with `REFRESH_TRIM` an exit at `T_RC - 2` for one chip and
  `REF1_AT + T_RC - 2` for two. A decision at cycle X puts the next ACT on the pins at X + 3.
- `PREACT_BANK` applies only when the pick's `{chip, bank}` differs from the running read's and the read is not a
  split second segment. The ACT may then go once `cycle >= rd_cas0 + total halves + CAS - 3`.
- `tb_pc9821_sdram_wchain`: 8 same-row stores take 1 ACT and 17 clocks with `WRITE_CHAIN`, and 8 ACTs and 51
  clocks without. Every byte read back, and both chips' protocol, -7 AC and tREFI checks held through a
  3000-store stream. `WRITE_CHAIN` does the same job as T90, without its live row compare, so price the two
  against each other.
- `tb_pc9821_sdram`'s ACT and REFRESH spacing check ignores the chip select, so `REFRESH_PAIR` fails it by
  design. Taking that option means making the check per chip.
- The branch also had `SDRAM_STATS`, a simulation-only census (`+define+SDRAM_STATS`). It counted accepts by
  kind, refreshes, busy and queued cycles, and an open-page verdict for each accept (hit, conflict, or empty
  bank, with every AUTO REFRESH clearing the open rows). It also binned same-row accepts by the IDLE clocks since
  the previous transaction. It prices T90 and `WRITE_CHAIN` before a fit.

### T119: the Intel486 TLB shape in z486

`paging_tlb` is 32 sets x 2 ways (64 entries) with one LRU bit per set. The Intel486's TLB is 8 sets x 4 ways
(32 entries) with pseudo-LRU, and TR6/TR7 address its entries by set and way (Intel486 PRM 10.3). The fork keeps
the 8 x 4 version at commit `2a0aca7`, on the six-stage core. It changes `paging_tlb.sv`, with
`reg [2:0] plru [7:0]`, and the test program `real_far_tail.asm`. It halves the entries, so more page walks.

The one 6-seed sweep did not finish, so it gives no area figure. Seeds 3 and 4 failed to fit on their first
attempt, needing 4198 and 4202 LABs of 4191. The six-stage base at the same seeds measured 4197 and 4206 LABs,
the same within the 30-LAB seed spread. Price it with `tools/fit/res_exp_map.py` and a Dhrystone run first.
It can only come in through the fork.

### T26: registered SDRAM command word

19 flops and about 14 % fewer reads per second. Second choice: the cycle-free look-ahead (`rc_next`)
is already in, and placement constraints do not help.

### T33 and T34: smaller PEGC store buffer

| | T33, depth 4 | T34, `GATHER_K` 3 |
|---|---|---|
| byte stream | 21 % slower | - |
| column stream | 22 % slower | 12 % slower |
| margin over a 640x400 frame | 1.49x | 1.69x |
| the bench's rate-model floor | fails | passes the K = 3 floor |

T34 is the milder one. Together they leave 1.09x, which is not recommended. Judge both against the
captured rates: `docs/probes/XE10W-XE10-MIS2RUN1.TXT`, PKW, PKD and PKR rows. The 24 kHz rate has two
states, described in [`gvram-store-period.md`](../../todo/video/gvram-store-period.md).

### T39: ungated LBA outputs in `pc9821_block_share`

Safe only if the ARM reads `sd_lba` just for a slot whose read or write bit is set. `sys/hps_io.sv`
reports the LBA word unconditionally, so this tree cannot show that. The maintainer has to confirm
how Main_MiSTer uses the word.

### T42: one shared age counter in `pc9821_pegc_storebuf`

Each entry would keep an 8-bit time stamp instead of its own counter. An entry that waits more than
255 clk_sys behind a stalled drain looks young again. Its drain can then slip by one more 1 us hold
window under a saturating store stream. Residency is guest-visible. The shipped counters are exact,
and `tb_pc9821_pegc_storebuf_equiv` pins them.

### T55: exact YM2608 clock enable

`pc9821_opna` makes the 7.9872 MHz enable with a 32-bit accumulator that runs 0.19 ppb slow. An exact
counter at 80 MHz steps 312 and wraps at 3125. After about 64 s its enables are one clk_sys away from
the accumulator's, and every chip-rate event follows. No capture bounds an error this small. The same
question applies to `pc9821_pcm86`'s `phase`, at 0.2 ppm.

### T56: CD audio without `audio_cdc`

The samples change about 139 `CLK_AUDIO` cycles before the capture edge, so a direct capture is
stable. It would need a false path in the SDC. The question is whether a stability argument may
replace the synchroniser every other audio crossing uses.

### T61: `ALM_REGISTER_PACKING_EFFORT HIGH`

Over six same-seed pairs: 3 to 76 fewer LABs, and clk_sys between 1.11 ns worse and 0.26 ns better.
`build_profile.py` pins LOW on purpose. The change is the tag `archive/t61-alm-pack`.
`QII_AUTO_PACKED_REGISTERS` does nothing on this device.

### T63: `pc9821_window_responder` by shifting

Value-identical. Combined with T60 and the I/O bus predecode it gave no fit on seeds 2-5, because of
Quartus internal errors. With T60 alone the CPU came out about 950 ALMs larger on seeds 2 and 4.
Revisit after the next Quartus change.

### T68: the GRCG presentation register in `pc9821_gvram_arb`

839 -> 560 ALMs module-alone. The costs are 112.5 -> 125.0 ns for a 32-bit read-modify-write store and
137.5 -> 150.0 ns for a 32-bit tile burst, at 80 MHz. Both stay under the captures. It is compiled out
below 80 MHz.

These figures are against a tree without T28. T28 now ships a presentation register with the same
delay inside `pc9821_grcg`, so price T68 again on top of it.

Its sweep failed the `pll_hdmi` guard (3 of 5 seeds above the floor, against 4 of 5) and gained no
clk_sys. Take it only if the area is needed and a six-seed sweep per side clears the floor. Tags:
`archive/int-p1a`, `archive/p1a-gvram`, and `archive/p1-gvram-measure` for the bench.

### T73: one-hot CPU response mux in `pc9821_memory_subsystem`

Proven value-identical (tag `archive/tb-response-cut`). Platform paths sit behind the CPU's, so it
cannot move the worst slack until the CPU's paths improve. Related platform cuts are the tag
`archive/plat-heads`: 0.19 ns better clk_sys, 12 more LABs. Take a new path census before using them.

### T76: two IDE banks on one transfer engine

The shared form ships: one `pc9821_ata` engine and one read-ahead window serve both disks. The open
question is whether to build the second engine and window instead.

- A command to one bank while the other transfers waits for it, and reads BSY meanwhile.
- Reading two disks alternately restarts the read-ahead each time.
- The Xe10's IDE ROM and Linux/98 use one bank at a time. NP2kai completes a command on whichever bank
  is selected. Overlapped use by a protected-mode driver is unmeasured.

### T83: prefetch hold behind a store with displacement and immediate

On the Xe10, code up to 32 bytes past such a store still runs its old bytes, and up to 16 bytes past
other stores. Captures: `docs/probes/KIT1-XE10-SM.TXT`, `KIT2-XE10-SM2.TXT`. The likely cause is the
486's extra decode clock (Intel486 PRM timing footnote 22). One exception in the captures has no known
mechanism. This is a CPU fork change. The cost may be one clock per such store, unmeasured.

### T90: SDRAM same-row write follow-on

A store in the same chip, bank and row is written without a new row activation. The code is the tag
`archive/sd-impl` (commit c83f5b3b). The figures are from 90 MHz and an earlier CPU:

| | not taken | live row compare | `CHAIN_KEY_REG` |
|---|---|---|---|
| clk_sys between same-row stores | 7 | 4 | 5 |
| Dhrystone, real controller | 271,807 | 240,330 | 246,490 |
| mean clk_sys slack, 6 seeds | -5.13 ns | -6.51 ns | -6.05 ns |
| seeds above the `pll_hdmi` floor | - | 4 of 6 | 6 of 6 |

With the live compare, a run of sequential stores falls from 145,938 to 83,898 cycles.

### T98: graphics GDC pacing

| | Xe10 | Core default |
|---|---|---|
| WRITE commands | about 1400 ns per word | unpaced; FIFO FULL never reached |
| figure drawing | 1401 ns per dot | 14 dot clocks (0.665 us) per dot |

The rates are from `docs/probes/gdc-conformance`, GDCTIME. Pacing would also keep DRAWING set as long
as the machine does. No title is known to depend on it. In the one compared, a logo with a screen
wipe, the wipe took 0.33 s unpaced and 0.35 s with both paces.

Both paces are build options, 0 in every preset: `--gdc-write-pace N` and `--gdc-fig-pace N`, in ns.
`tb_pc9821_gdc2_pace` checks a paced build: 1400 ns matches the rows up to 513 words, 1401 ns all of
them. T98 is taken as work after this release, under a device-timing option to be added
([`policies.md`](policies.md#behaviour); question 3 of `todo/owner-decisions/trade-rows-raised.md`). The CPU IO
port timing option does not select it, and until then every preset is unpaced in both modes.

### T101: EGC read pacing in the Xe10 I/O timing

The Xe10 takes 676.9-677.5 ns net per same-page read and write row, flat over 1-4 planes
(`docs/probes/EGCP.TXT`). The core takes 263.9 ns (T41). The Xe10 timing table has no row for EGC
requests ([`gvram-timing.md`](gvram-timing.md)), and `tb_pc9821_egc_xe10_pace` bounds the core from
above only. Taking this means a class-table row for 677 ns and a fail-first bench. The area is not
priced. The core's own capture is still due
([`xe10t-core-run.md`](../../todo/capture-pending/xe10t-core-run.md)).

### T112: I/O after a non-I/O instruction

`docs/probes/KIT13-XE10-MISAL2.TXT` `IOOB_3` and `IOIB_3` (an `out` or `in` pair with `inc dx` and `dec dx`
between) exceed two back-to-back accesses by 57.2 and 70.0 ns on the Xe10, and by about 25 ns on the core
(`docs/probes/core/KIT13-CORE-9511e55a0-s3-MISAL2.TXT`, the same binary). Matching it adds 16-22 ns to each such
I/O in the Xe10 setting. Fast is unchanged. Not built; it needs a fail-first case in
`tb_pc9821_io_latency_profile`.

### T104: L1 fill into an invalid way first

The Intel486 data sheet fills an invalid way before choosing a victim. `src/z486/l1_cache.sv` takes the
PLRU victim even when the set has an invalid way. The change adds a priority pick over the valid bits.
It belongs in the CPU fork first, and moves the boot golden and Dhrystone.

### T107: audio DSP sharing

Four independent parts, with different states:

1. **Taken.** The PC-9801-86 join uses the multiplier of `pc9821_snd86_analog` instead of its own. It
   saves 1 DSP block and 137 registers for 14 more ALMs. Output words are identical and 4 clk_sys
   later. An 0xA466 write after the clock enable before the strobe acts 2.0 us later. Bench:
   `tb_pc9821_snd86_join`.
2. **Open.** Run filter stages A and B of `pc9821_audio_out` with one multiplier each (the FIR
   engine's `SERIAL` mode). It saves 2 DSP blocks at about the same ALMs. The whole mix comes out
   19-22 `CLK_AUDIO` later per stage. Stage C has no spare cycles.
3. **Closed.** Narrower accumulators free no fabric, because T109 keeps them in the DSP blocks.
4. **Taken.** `pc9821_audio_volume` reads the CD and MT32 words once per mixer frame (`ONCE`). It saves
   33 ALMs and 102 registers. A word that changes mid-frame reaches the mix at the next frame, at most
   0.0027 dB at 20 kHz. Bench: `tb_pc9821_audio_volume_once`.

### T113: physical synthesis effort

The fitter adds about 1,600 ALMs to synthesis's estimate on the base profile, most of it physical synthesis
at `Extra` effort with combinational resynthesis on. The option is a build_profile override, off by default:
`--qsf-set PHYSICAL_SYNTHESIS_EFFORT=NORMAL --qsf-set PHYSICAL_SYNTHESIS_COMBO_LOGIC=OFF`. Six seeds per side
on `7b12ec351` (`area-7b12ec351-base-20261219-164038`, `area-7b12ec351-t113-20261219-164048`):

| | current settings | T113 |
|---|---|---|
| deployable seeds | 3 of 6 (1, 2, 5) | 2 of 6 (1, 5) |
| ALMs needed | 41,367-41,498 (mean 41,433) | 39,789-39,899 (mean 39,843) |
| LABs | 4,189-4,191 of 4,191 | 4,181-4,191 of 4,191 |
| `clk_sys` setup slack | -5.04 to -6.00 ns (mean -5.38) | -5.39 to -6.08 ns (mean -5.77) |
| `pll_hdmi` `other_setup` | mean -0.216 ns, 1 of 6 at or above 0 | mean -0.464 ns, none at or above 0 |
| `pll_hdmi` TNS below -5 ns | 1 seed | 3 seeds |
| best seed | 5: `clk_sys` -5.041, `pll_hdmi` -0.118, TNS -1.4 | 5: `clk_sys` -5.809, `pll_hdmi` -0.337, TNS -2.8 |

T113 frees about 1,590 ALMs, but the fitter still fills every LAB, `clk_sys` loses about 0.4 ns and
`pll_hdmi` about 0.25 ns. A full LAB count is the fitter spreading logic, not the limit: both sides placed 6 of 6.
**Disposition (owner, 2026-12-19):** held in reserve, not default. Take it when a sweep's seeds fail placement
(error 170012), with a six-seed sweep per side to confirm.

## Taken

"None" means no guest-visible cost. Entries with a link have more below.

| ID | What ships | Accepted cost |
|---|---|---|
| T1 | OSD CPU IO port timing Xe10 charges each port class its captured time | 290 ALMs; see [T1](#t1-io-timing) |
| T2 | Software DIP store in block memory | an OSD "Reset DIPs" may skip one byte the guest writes in that cycle |
| T6 | Keyboard key-state table in memory | one cycle per key event |
| T7 | Floppy served one block per HPS handshake | 92 us per block |
| T8 | No read-ahead for the floppy | as T7 |
| T9 | One block adapter for hard disks and floppies (`pc9821_block_share`) | one side waits for the other's handshake |
| T12 | No beat bypass in `pc9821_cg` | one clk_sys on the first 0xA9 read after a glyph burst |
| T14 | SSG read shadow in M10K | none; 1 M10K |
| T17 | Second floppy drive as per-drive state behind one engine | a mount waits for the other drive's current command |
| T18 | Keyboard table in M10K instead of MLAB | none; 1 M10K |
| T21 | Posted, byte-combining PEGC store buffer (`pc9821_pegc_storebuf`) | area; it must drain eagerly, or stale entries show as stripes |
| T23 | Same-row gather sessions with byte masks on `A[12:11]` | about 135 ALMs (est.); see [T23](#t23-pegc-gather-sessions) |
| T24 | Each DMA write snoops its CPU cache line | none; the alternative stalled the CPU 136 clk_sys per completion |
| T28 | GRCG stores presented from a register at 80 MHz and up | one clk_sys; see [T28](#t28-grcg-presentation-register) |
| T36 | SDRAM controller on clk_sys, no clock crossing | lower peak bandwidth; see [T36](#t36-same-clock-sdram) |
| T37 | Storage area pass | a few late updates; see [T37](#t37-storage-area-pass) |
| T40 | Every preset fits with `OPTIMIZATION_TECHNIQUE AREA` | none; about 11 fewer LABs than SPEED |
| T41 | Plane-serial EGC engine | 2-3 clk_sys per unit; see [T41](#t41-plane-serial-egc) |
| T50 | 16-colour palette in MLAB with a write bypass (`pc9821_gfx_palette`) | none; proof `tools/equiv/gfx_palette_mlab.sv` |
| T57 | Audio area pass | none; see [T57](#t57-audio-area-pass) |
| T58 | SDRAM CAS latency 3 at 100 MHz and up | one clock per read there; see [T58](#t58-cas-latency-at-100-mhz) |
| T59 | The CPU caches no code from the graphics windows | code there is read again on each run; see [T59](#t59-graphics-windows-not-cached) |
| T60 | PEGC buffer entries share one copy of address bits 26:19 | none; see [T60](#t60-shared-pegc-address-bits) |
| T77 | OPNA status reads wait behind ADPCM-B flag writes | the CPU can stall; see [T77](#t77-opna-status-read-hold) |
| T80 | Smaller HDI geometry probe in `pc9821_hdd_image` | none; value-identical |
| T81 | OSD Audio page (PC-9801-86, Beeper, CD levels) | 26 ALMs; no added latency |
| T82 | Every machine reset clears the ITF's saved port table | full POST; see [T82](#t82-cleared-port-table-on-reset) |
| T84 | Registered byte and abort handoff to the floppy medium | at most one clk_sys per byte; see [T84](#t84-floppy-handoff-cycle-counts) |
| T85 | Disk media commands wait one clock for their range checks | see [T85](#t85-media-command-wait) |
| T86 | Registered inputs and products in the PC-9801-86 join | a fixed, inaudible audio delay; see [T86](#t86-pc-9801-86-join) |
| T87 | The CPU's DMA snoop comes only from a register | one clk_sys on the invalidate; see [T87](#t87-and-t111-dma-snoops) |
| T88 | CD sector offset computed in two steps | one clk_sys per CD fetch; see [T88](#t88-cd-offset) |
| T89 | DMA byte address taken two cycles before its load | one clk_sys per DMA byte; see [T89](#t89-dma-address-snapshot) |
| T91 | A machine reset waits for the end of the video frame | up to one frame; see [T91](#t91-t92-and-t93-keeping-the-display-in-sync) |
| T92 | The video PLL follows a 0x09A8 change held for 1.5 ms | the picture switches 1.5 ms late; see [T92](#t91-t92-and-t93-keeping-the-display-in-sync) |
| T93 | The raster runs through resets and pack loads | up to one frame of boot; see [T93](#t91-t92-and-t93-keeping-the-display-in-sync) |
| T94 | FIR histories and DMA autoinitialize copies packed | none; 6 fewer M10K; see [T94](#t94-packed-memories) |
| T95 | Serial M:S:F arithmetic in `pc9821_atapi` (`MSF_SERIAL`) | PLAY AUDIO MSF completes up to 2.0 us later |
| T97 | Smaller ADPCM-B RAM adapter | one more clock per resident byte; see [T97](#t97-adpcm-b-ram-adapter) |
| T99 | ADPCM-B BRDY returns 1 us after an idle flag reset | one more IRQ12 edge; see [T99](#t99-and-t100-opna-flag-timing) |
| T100 | Register 0x29's IRQ enables act at the write | 16 registers; see [T100](#t99-and-t100-opna-flag-timing) |
| T102 | EGC byte accesses that load the pattern fetch the whole word | one clk_sys each; see [T102](#t102-egc-pattern-load) |
| T103 | GCHRD starts drawing 2.24 us after its command | 2.24 us per GCHRD; see [T103](#t103-gchrd-start-delay) |
| T105 | The line doubler and the 15 kHz interlacer share RAM | 30 ALMs; see [T105](#t105-shared-video-line-ram) |
| T107 (1), (4) | Audio DSP sharing | see [T107](#t107-audio-dsp-sharing) |
| T109 | Audio accumulators inside the DSP blocks | none; see [T109](#t109-audio-accumulators-in-dsp-blocks) |
| T110 | Six-stage CPU core | slower real-mode far calls; see [T110](#t110-six-stage-cpu) |
| T111 | The CPU gets a free edge after five snooped ones | DMA 1.2x slower at 12 MHz and below; see [T111](#t87-and-t111-dma-snoops) |
| T114 | The interlacer's upper pool in M10K rows of 2048 x 5 | 1 more M10K; see [T114](#t114-interlacer-upper-pool-by-2048-words) |
| T115 | The IDENTIFY page's constant words from an M10K ROM | 1 more M10K; see [T115](#t115-identify-constants-in-an-m10k-rom) |
| T116 | Area review: 25 cuts with no behaviour change | none; see [T116](#t116-area-review) |

Benches that hold the rows without a section:

- T6: `tb_pc9821_kbd_pipeline`. T7: `tb_pc9821_block_hostcost`, pattern 8.
- T9: `tb_pc9821_block_share`. T12: `tb_pc9821_font_fetch`.
- T17: `tb_pc9821_fdd_two_units`. T21 and T23: `tb_pc9821_pegc_store_rate`.
- T81: `tb_pc9821_audio_mix`, `tb_pc9821_audio_levels`.
- T95: `tb_pc9821_atapi_msf`, `tb_pc9821_atapi_equiv`.

T7 stays under the Xe10's 143.2 us per sector, a figure measured on IDE.

### T1: I/O timing

In the Xe10 setting every priced access is 4.5-6x slower, and the EGC file's even read about 75x. The
values are the captured times in `docs/probes/XE10T-XE10.TXT`, /IO. `tb_pc9821_io_latency_profile` pins
both tables. The Xe10 hold is computed in two S_IOWAIT stages. Summing it in S_IDLE is a -7.8 ns path,
so keep them. Fast still holds a `0x5F` write for 1744 ns, because the firmware calibrates its delay
loops on it.

### T23: PEGC gather sessions

The column stream stays above the 14.44 MB/s a 640x400 frame needs. Without gathering it reaches about
6 MB/s. Wiring: [`sdram.md`](sdram.md), "DQM wiring".

### T28: GRCG presentation register

At a clk_sys of 80 MHz or more, `pc9821_grcg` presents a store from its latched form one clk_sys after
capture. `cl_cap` is constant 0 and `cl_arm` starts the period. Below 80 MHz this is compiled out.

- 16-bit read-modify-write and tile stores stay at 100 ns at 80, 90 and 100 MHz. The store's period
  hides the extra clock.
- A 32-bit read-modify-write takes 10 clk_sys instead of 9 at 80 and 90 MHz (125.0 and 111.1 ns). It is
  unchanged at 100 MHz.
- A 32-bit tile burst takes one more clk_sys at every clock (150.0, 144.4 and 140.0 ns).
- The EGC and CPU IO port timing `Xe10` do not change.

**The condition:** it is compiled in only where every shape stays under its Xe10 capture.
Store latency in ns therefore depends slightly on clk_sys, and that is allowed.

| Shape | Xe10, ns | Capture |
|---|---|---|
| 16-bit read-modify-write | 103.9 | `GFX2.TXT` |
| 32-bit read-modify-write | 201.9 | derived from `GFX2.TXT` and the XE10T dword/word ratio |
| 16-bit tile | 166.9 | `XE10X-XE10-RDLAT1.TXT` |
| 32-bit tile | 182.8 | `XE10Y-XE10-CELLS.TXT` |

`tb_pc9821_grcg_present` checks it. At 90 MHz it gained no worst clk_sys slack, but total negative slack
improved from -61.7k to -50.6k ns and all six seeds cleared the `pll_hdmi` floor, against five.

### T36: same-clock SDRAM

The shipping build runs clk_sys and the SDRAM at 90 MHz. This saves 466 ALMs and improves every
latency: at 80 MHz a dword read is 33 % faster and a line fill 19 %. Bandwidth is lower than with a 2:1
SDRAM clock: the store stream by 19 %, and the read ceiling is 128 instead of 160 MB/s. A 2:1 crossing
is ruled out, because the SDRAM part stops at about 120 MHz. The bandwidth benches therefore report the
2:1 budgets and do not assert them.

### T37: storage area pass

It slims `pc9821_ata`, `pc9821_fdd_media`, `pc9821_dmac`, `pc9821_atapi` and `pc9821_fdc`. Two things the
guest could see move, and nothing else:

- IDENTIFY words 1, 54, 57 and 58 follow a new capacity or geometry within 96 clk_sys instead of about
  64. The first such word is read at least 54 port accesses later.
- A CPU write to the active DMA channel's programmed copy, in the one clock before its autoinitializing
  terminal count, is seen one clock late.

Benches: `tb_pc9821_ata_range`, `tb_pc9821_fdd_media_width`, `tb_pc9821_dmac_autoinit`,
`tb_pc9821_atapi_equiv`.

### T41: plane-serial EGC

`pc9821_egc` handles one plane per clk_sys. It falls from 2298 to 1355 ALMs module-alone. Values are
bit-identical (`tb_pc9821_egc_serial_equiv`).

- A write unit takes 3 more clk_sys, which the CPU's loop hides: a 16-bit write drains in 15 clk_sys
  behind a 24 clk_sys loop.
- A read unit takes 2-3 more. A read and write row is 262.5 ns net at 80 MHz and 420 ns at 50 MHz, or
  263.9 ns on a MiSTer. The Xe10 takes 676.9-677.5 ns (`docs/probes/EGCP.TXT`). Bench:
  `tb_pc9821_egc_xe10_pace`.
- **Unmeasured:** a 32-bit EGC store drains in about 27 clk_sys, against about 24 in the parallel
  engine. A store loop shorter than that would wait. No capture covers this shape.

### T57: audio area pass

Covers the FIR engines, the volume stage, `pc9821_pcm86` and `cdda`. Lockstep benches hold the last
two: `tb_pc9821_pcm86_equiv` and `tb_pc9821_cdda_equiv`. `tools/formal/check_fir_acc_bound.py` proves
the accumulator width. Two interface rules follow:

- the volume stage's `samples_out` is meaningful only on `valid`;
- the PCM buffer's `buf_base` must be 32 KiB aligned.

### T58: CAS latency at 100 MHz

`src/memory/sdram.v` uses CL2 only below 100 MHz (`CAS_I`). The shipping 90 MHz build is CL2.

- At 100 MHz on two boards, CL2 failed on one board in 9 of 11 placements. CL3 passed on both boards in
  4 of 6; the other two failed on an internal path, not the SDRAM. 95 MHz CL2 passed the full
  regression on both.
- A single dword read goes from 50 to 60 ns, and a 16-byte line fill from 110 to 120 ns.
- `tb_pc9821_sdram_sync` pins the cutover. It rests on the hardware evidence. 10 ns is also the
  AS4C32M16SB's shortest CL2 clock period ([`sdram.md`](sdram.md#timing-rules)).

### T59: graphics windows not cached

The z486 preset classes the VGA window (0xA0000-0xBFFFF), the device window (0xE0000-0xE7FFF) and the PEGC
linear window (0xF00000-0xF7FFFF) NO_ALLOC. An instruction fetch there reads a 16-byte line and keeps none, so
code runs the bytes the window holds now after an access-page write, a GDC draw, a GRCG store, a PEGC bank
change, a store through the packed bank to the VRAM 0xF00000 shows, or a write to 0xE0102 bit 0. That write
needs no cache flush, because no line of the window exists. NP2kai has no code cache and fetches through the
window functions (`i386c/cpumem.c` `memp_read8_codefetch`). The rest of the aperture, the ROMs and
0xC0000-0xDFFFF, and 0xF80000-0xFFFFFF stay DIRECT, and their code is cached. Data loads in every one of these
windows go to the bus each time.

The GVRAM arbiter charges a line read one period, at its first byte: four plain reads with CPU IO port timing Fast,
2910 ns with Xe10 (the K7 run from A800 net of the same run from RAM, `docs/probes/XAUTO2-XE10-IOK.TXT`).
The prefetcher asks for the next line of such a window only when half the last one is used, so a loop
inside one line runs from the queue. `run_vram_code.sh` times the IOK binaries, worst of three trials, in us:

| CPU | K7 Fast | K7 Xe10 | K7L Fast | K7L Xe10 |
|---|---|---|---|---|
| Full | 62.5 | 95.2 | 15.3 | 17.0 |
| 33 MHz | 63.4 | 96.1 | 35.7 | 37.4 |
| 25 MHz | 63.8 | 96.6 | 46.0 | 47.7 |
| 16 MHz | 64.9 | 97.6 | 69.9 | 71.6 |
| Xe10 | 100.1 | 100.1 | 801.6 | 801.6 |

Word loads at 0xF00100 and at A800:0100 cost the same, 578 and 571 ns each at Full with CPU IO port timing Xe10 (155
and 147 ns with Fast), against the Xe10's 721 ns (PAR_2PA) and 733 ns (PKRS), net of their control rows.

A line fetch under a GRCG compare read (0x7C = 8x) or with the EGC on reads the planes plainly, where
NP2kai fetches compare bytes. No program is known to run code in that state.

Kit 14's /VCODE (`docs/probes/KIT14-XE10-VCODE.TXT`) shows the Xe10 running the new bytes after every change,
as the core does, and fetching a window's code again on every pass: a loop of 48 bytes in A800 takes 7853 PIT
counts against 362 from RAM (`:64`, `:56`). No window runs code slower on the core (A800 7368, a PEGC bank 1872
against 5854: `docs/probes/core/KIT14-CORE-beca58581-s1-VCODE.TXT:64`, `:44`).

### T60: shared PEGC address bits

All postable stores lie in one 512 KiB window, so one copy of the high bits is enough; a simulation
assertion holds that. The pair-adjacency test must stay 18 bits wide. At 17 bits the window's last and
first dwords look adjacent. Held by `tb_pc9821_pegc_storebuf_equiv` and
`tools/formal/check_storebuf_head_inv.py`.

### T77: OPNA status-read hold

A read of 0x188 or 0x18C waits while a write to ADPCM-B registers 0x100, 0x108 or 0x110 is still queued
(`io_rd_hold` in `pc9821_opna.sv`). Without the hold the guest reads flags it has already reset. The CPU
takes no interrupt during the hold:

- no wait with an idle queue;
- up to about 0.86 ms for a driver that polls BUSY, such as PMD;
- up to about 1.7 ms for a guest that ignores BUSY and fills the 128-word queue.

The real machine answers at once. The stall is better than dropping requests. Timer flags, timer
registers and the 0x29 enables (T100) never wait. Bench: `tb_pc9821_opna_flagsync`.

### T82: cleared port table on reset

The reset walk in `pc9821_cg.sv` (`CG_RESTORE_LEN` 40) clears the saved table length. Otherwise the ITF
replays its factory install on every second reset and overrides the OSD's floppy mode and DIP settings.
The cost is the full POST instead of the ITF's fast path, about 1-5 s from reset to DOS when booting
from the first hard disk. Revisit when
[`software-dip-store.md`](../../todo/capture-pending/software-dip-store.md) is captured.

### T84: floppy handoff cycle counts

`pc9821_fdc` registers the byte and abort handoff to `pc9821_fdd_media` (`adv_q`, `din_q`, `abort_q`).
This cuts the path from the CPU's I/O decode into the medium: 439-465 failing endpoints per seed become
0-35. The unregistered form also hangs when a DOR reset lands in the cycle of a media request.

The handoff costs at most one clk_sys per byte:

- a DMA or PIO byte costs 0;
- a sector end, and each 512-byte block fetch or write-back, costs 1;
- a byte right behind its predecessor costs 1: padding after a terminal count, and FORMAT's filler.

A 2HD byte takes about 16 us on the drive. `tb_pc9821_fdc_handoff` asserts these exact counts, in
clk_sys. "Shipped" also includes one clk_sys per host block handshake and one per DMA byte (T89).

| Case | Unregistered | Shipped | Handshakes | DMA bytes |
|---|---|---|---|---|
| H1: DMA READ, 8 sectors | 47,018 | 55,248 | 23 | 8,192 |
| H2: DMA WRITE, 8 sectors | 67,644 | 75,891 | 39 | 8,192 |
| H3: PIO READ, 2 x 1024 bytes | 9,520 | 9,526 | 5 | 0 |
| H5: DMA WRITE, 300 bytes + 724 of padding | 4,609 | 5,638 | 4 | 300 |
| H11: raw FORMAT, 8 x 1024 and 32 ID bytes | 26,884 | 35,147 | 39 | 32 |

In H3 the program polls MSR every other cycle, so the five handshakes move it by 0, 2, 2, 1 and 1.
H11's unregistered count is derived, not measured: the filler alone (26,700) plus the 184 clk_sys the 32 ID
bytes take on the shipped design less T89's one per DMA byte.

### T85: media-command wait

READ and WRITE commands in `pc9821_ata` start `MEDIA_WAIT` clk_sys after their 0x064E write, one later
than without the wait. The range checks are two register stages behind the task file. Without the wait,
one 32-bit OUT at 0x064C checks the previous head number. `tb_pc9821_ata_range` covers it. The Xe10's
command-to-DRQ time is thousands of times longer (`docs/probes/IDELAT-clean.TXT`, READ1 rows).

### T86: PC-9801-86 join

Before this cut a volume multiply ran straight into the clock crossing's holding register and missed
timing in 29 of 86 fits. Each miss was a click in the output. The inputs, products and sum in
`pc9821_snd86_analog` are now registered, so the holding register loads from a register. Keep it that
way. Both sound devices are delayed equally, and no port reads the output. T107 (1) gives the cycle
count and area.

### T87 and T111: DMA snoops

**T87.** Every accepted DMA write sets a held snoop in `pc9821_cpu_bus_bridge`, and the CPU takes it at
its next enabled edge. This cuts the DMA path out of both L1 caches. For one clk_sys, a CPU read of the
line just written can still hit the old data. DMA speed at Full does not change.

**T111.** At 12 MHz and below, a CPU clock is longer than a DMA byte. The hold alone would put a snoop
on every CPU edge and freeze stores, I/O and interrupts for a whole burst. After five snooped edges in
a row, `snoop_rest` keeps the next one free. For a 1024-byte floppy burst at 90 MHz:

| CPU Speed | Longest CPU stall, without -> with | DMA time, without -> with |
|---|---|---|
| 12 MHz | 85.2 -> 2.6 us | 85.2 -> 102.3 us |
| 8 MHz | 127.9 -> 3.8 us | 127.9 -> 153.4 us |
| 1 MHz | 1022.9 -> 30.0 us | 1022.9 -> 1226.9 us |
| 0.5 MHz | 2045.9 -> 60.0 us | 2045.9 -> 2453.9 us |

Full, 33, 25 and 16 MHz are unchanged. The drive itself needs 16.4 ms for 1024 bytes. A free edge after
every snoop was rejected: it doubles DMA time at 12 MHz and below. Checked by
`tb_pc9821_bridge_snoop_hold` and `run_dma_snoop_throttle.sh`.

### T88: CD offset

`pc9821_atapi` registers the raw `* 2352` product on its own (E_CALC), then adds and selects (E_SET).
Registering the whole offset instead only moves the failing path. A miss on it fetches the wrong
sector.

### T89: DMA address snapshot

`pc9821_dmac` has a state S_SEL between S_IDLE and S_FIRST. It takes the byte's address (`ld_addr`) two
cycles before the load. The path through the memory map needs 13.3-14.9 ns, more than one 11.1 ns
clock. The snapshot makes it an exact two-cycle path, and the `pc9821_mc_dmaaddr` multicycle times it
as one (`tools/timing/sdc_exceptions.tsv`, `mc_dmaaddr_*`). `ld_addr` is written only at S_IDLE's accept
or in S_SEL.

Each DMA byte takes one clk_sys more. Bytes, order and terminal count are unchanged. The floppy is the
only DMA client. Benches: `tb_pc9821_fdc_handoff` (T84's counts), `tb_pc9821_dmac_engine` E6,
`tb_pc9821_dma_vram` A1 and A2.

### T91, T92 and T93: keeping the display in sync

A frame of odd length, or a relocked video clock, makes the MiSTer reprogram its HDMI output. A TV then
loses sync for seconds.

- **T91.** A reset request waits for the raster's last dot (`pc9821_reset_align`). It starts at most
  17.72 ms later on the 24 kHz raster and 14.27 ms on the 31 kHz one. Bench: `tb_pc9821_raster_hold`.
- **T92.** The ITF toggles 0x09A8 bit 0 in a 256-edge burst at every POST. `pc9821_vpll_ctl` ignores a
  change until it has held for 1.5 ms (`STABLE`, 75,000 clocks of 50 MHz). That is 20.8 % more than the
  burst's longest run, 1242.0 us at CPU Speed 0.5 MHz with CPU IO port timing Xe10. The raster itself switches at
  once, so the guest sees no change. Bench: `tb_pc9821_vpll_burst`.
- **T93.** The raster keeps running while a reset is held and while a pack loads
  (`pc9821_raster_reseed`). The CPU starts at the first frame end after the pack lands, at most 17.72 ms
  later. The boot golden includes this wait: 775563 clk_sys at the bench's 50 MHz, 830856 with FAST_MEM,
  763571 plus 1 on the real controller. The boot after the wait is cycle-identical. Bench:
  `tb_pc9821_raster_hold`.

### T94: packed memories

The left and right histories share one word in each FIR engine. Five DMA autoinitialize copies sit in
two memories, because an M10K word has at most four byte enables. Proofs:
`tools/formal/check_seq_equiv.py --proof fir_hist_pack` and `--proof dmac_org_pack`.

### T97: ADPCM-B RAM adapter

`pc9821_adpcmb_ram` falls from 1,052 to 568 LUTs for one more M10K. A resident byte answers in 3 clocks
instead of 2, and the chip never waits. A control write after a stream that stops mid-word waits for the
write-back and fetch. That costs 37 clocks at clk_sys 25 MHz, 2 at 133 MHz, and nothing at 50-120 MHz.

### T99 and T100: OPNA flag timing

**T99.** `BRDY_RET` in `jt08_adpcm_drvB.v` brings BRDY back 8 chip clocks (1.00 us) after a flag reset
with the unit idle, as on the Xe10. The alternative took 18-36 us. With 0x29 bit 3 set, a guest that
resets BRDY and leaves the unit idle gets one more IRQ12 edge. Captures:
`docs/probes/XAUTO2-XE10-OPNK.TXT` ADB_BR, `docs/probes/XAUTO2-XE10-OPNAXG2.TXT`. Bench:
`tb_pc9821_opna_brdy_return`.

**T100.** Bits 4-0 of register 0x29 act when the guest writes them, not when the queue drains. One case
waits: an ADPCM enable written behind a queued ADPCM-B flag write (`irq_hold`), which avoids a stale
flag. Bit 7 stays queued. Capture: `docs/probes/XAUTO2-XE10-OPNIRQ1.TXT`. Bench:
`tb_pc9821_opna_irq29_write`.

### T102: EGC pattern load

After a byte access, the Xe10's pattern register holds the whole aligned word
(`docs/probes/XAUTO2-XE10-GVST.TXT`, PWB and PRB rows). The core reads the other byte too, when ope[9:8]
is 10 on a store or 01 on a read. At 90 MHz, back to back:

| Access | clk_sys | Machine row |
|---|---|---|
| byte store, ope 1200 | 15 -> 16 (177.8 ns) | none for this shape; a word store under ope 1400 takes 149.5 ns |
| byte compare read, ope 3100 | 20 -> 21 (233.3 ns) | under the compare read's 679.5 ns |

Word and dword accesses do not change. Benches: `tb_pc9821_egc_mask_pattern`,
`tb_pc9821_egc_xe10_pace`.

### T103: GCHRD start delay

A character draw starts 2.24 us after its command (`GCH_START_NS` in `pc9821_gdc2.sv`), and DRAWING
stays clear until then. A guest that turns the GRCG off right after the command therefore gets a plain
draw, as on the Xe10 (`docs/probes/XAUTO2-XE10-GDCRUN.TXT`, GCH_D0 and GCH_IDLE rows).

The machine's DRAWING rises between 1.60 and 2.88 us. Two rows read it at 2.24 us and disagree, so a
fixed delay can match only one. Figure draws (FIGD) and WRITE commands start at once. Bench:
`tb_pc9821_gdc2_grcg_off`, checks 5-6. Open questions:
[`gdc-figure-start.md`](../../todo/video/gdc-figure-start.md).

### T114: interlacer upper pool by 2048 words

`pc9821_interlacer`'s `mem_up` (21,376 x 10) is built as 11 rows of two 2048 x 5 M10K (22 blocks) with an
11:1 read mux, where 1024-word rows take 21 blocks and a 21:1 mux. The array and its ports are unchanged, so
the picture is identical. Synthesis: 48 ALMs fewer (`mem_up`'s RAM block 104 -> 54 ALUTs), one more
M10K.

### T115: IDENTIFY constants in an M10K ROM

`pc9821_ata` reads the IDENTIFY page's constant words from a 256 x 16 ROM at `pio_byte[8:1]`; the
geometry and capacity words (1, 54-58, 60, 61) stay in logic. The ROM answers one clock after the word
pointer moves. Through `pc9821_iobus`, the next data-lane sample comes at least 5 clocks after a move
(`tb_pc9821_ata_ident_window`: REP INSW, INSB pairs and a restarted page, every word against
`docs/probes/IDE.TXT`); a planted lag of 6 clocks fails it. ATA/ATAPI-6 PIO mode 4's cycle time is 120 ns,
six 50 MHz clocks. Synthesis: 46 ALMs fewer, one more M10K.

### T116: area review

Each cut is proven by a `tools/formal/check_seq_equiv.py` PROOFS entry with planted errors, or by the
micro-equivalence named. Synthesis on the base profile: `map_alms` 39,664 -> 39,432, registers 38,190 ->
37,829, block memory unchanged. Module rows are ALUTs / registers.

| Module | Cut | ALUTs / registers | Proof |
|---|---|---|---|
| `pc9821_gdc2` | WRITE job reads the parser's registers at load; CSRR/LPEN read live; `d_left` 14 bits | -35 / -112 | `gdc2_pend_live`, `gdc2_snd_live`, `gdc2_dleft14` |
| `pc9821_crtc` | one cell index and incrementer for the text fetch | -20 / 0 | `crtc_cell_index` |
| `pc9821_iobus` | MEMSW seeds in the M10K's initial content; hold lanes in pairs; constant 0x0534 strap | -58 / -59 | `iobus_msw_seed`, `iobus_hold_pairs`, `iobus_trims` |
| `pc9821_kbd` | response as a sequence id, count and lock bits | -3 / -10 | `kbd_resp_id` |
| `pc9821_mpu` | no `msg_buf[2]` | -3 / -8 | `mpu_msg_buf2` |
| `pc9821_fdd_media` | header bytes land in `hdr_*`; track-pointer and status flags; one scan counter | -22 / -96 | `fdd_hdr_direct`, `fdd_tp0_flag`, `fdd_status_flags`, `fdd_scan_counter` |
| `pc9821_block_share` | grant from the held `a_req_lba`; engine's `ext_mounted` tied high | -15 / -33 | `share_req_hold`, `share_ext_mounted` |
| `pc9821_ata` | block size as a mask; 12-bit stride, PIO index in words | -21 / -5 | `ata_block_mask`, `ata_stride12` |
| `pc9821_atapi` | BCD converters over 0-59 and 0-74 | -14 / -3 | `atapi_bcd_narrow` |
| `pc9821_pegc_storebuf` | a registered aged flag per entry | -19 / +8 | `storebuf_aged` |
| `sdram_sync_bridge` | `dout0` is the controller's word; no hold between responses | -64 / -32 | `bridge_dout0` |
| `sdram` | power-up counter as a 15-bit LFSR | -20 / 0 (module alone) | `sdram_rst_lfsr` |
| `pc9821_snd86_analog` | one rounding adder; one easing step for both gains | -57 / +5 | `snd86_round_share` (micro), `snd86_gain_rotate` |
| `pc9821_pcm86` | threshold stored as written | -25 / 0 | `pcm86_thr` |
| `pc9821_audio_volume` | accumulators sized from `PEAK` | -25 / -15 | `audio_volume_acc_width` |

Contracts the cuts rest on, each with a simulation assertion: `pc9821_block_share` needs `a_req_lba` and
`a_req_unit` held from request to done (`pc9821_hdd_image` holds them); `sdram_sync_bridge`'s `dout0` is
defined only with `resp_valid0`, and every reader samples it only then. `pc9821_fdd_media`'s `hdr_*` are
defined where `pc9821_fdc` reads them: a READ ID's `hdrv` and the ordered-read compare. A machine reset in the one clock of a 0x0531 write
drops that MEMSW byte, where the M10K took it before (`iobus_msw_seed` excludes that clock).

Two `pc9821_egc` cuts with recorded proofs, `egc_mask_step` and `egc_feed_lo`, are not in the tree: they wait
until the cause of a Brah - Choushinden sprite-edge regression is known.

### T105: shared video line RAM

With both converters built, the line doubler uses six banks of the 15 kHz interlacer's ring
(`pc9821_video_out`, `POOL_EN`). The two never run together. This saves 6 M10K. After the user switches
the analog setting, doubling starts up to 17.7 ms late, or the 15 kHz picture is black for up to about
22.5 ms. The steady picture is identical (`tb_pc9821_video_pool`). See
[`video-clock.md`](video-clock.md#the-15-khz-output).

### T109: audio accumulators in DSP blocks

About 194 fewer ALMs for 2 more DSP blocks, across the five audio arithmetic modules. Every output a
consumer samples is unchanged. Proof: `tools/equiv/audio_dsp_floor.sv`, run by
`tools/formal/check_micro_equiv.py`.

### T110: six-stage CPU

The pipeline refills after every transfer that loads CS. A real-mode far CALL and RETF pair takes 45
clocks, against 36 in the CPU it replaced and 35.6 on the Xe10 (`docs/probes/XE10T-XE10.TXT`, CALLF
row). The fork's `real_far_tail` bounds 16 pairs at 721 clocks. This is a deliberate difference, not a
bug ([`policies.md`](policies.md), "Fixed design decisions"). In return Dhrystone takes 6.7 % fewer
cycles. Numbers: [`dhrystone-numbers.md`](dhrystone-numbers.md).

## Refused

| ID | Change | Why not |
|---|---|---|
| T5 | Palette display table in memory | behaviour: it moves a dot, and the pipeline has no spare stage |
| T15 | Simpler SSG DC block and FM/SSG join | behaviour: it changes the captured balance (`SNDTEST-balance-2026-09-25.txt`) |
| T31 | Build without ALSA audio or YC video | both features stay; only the `trace` preset drops ALSA |
| T32 | z486 without TLB test registers or hardware breakpoints | a real i486 has both |
| T43 | One shared decrement engine in `pc9821_pit` | 14-17 LABs, near noise; clk_sys 0.21 ns worse on 5 of 6 seeds |
| T67 | Smaller z486: no breakpoints, no TLB test, shorter store queue, no victim line | features stay; the last two cost 1.19 % and 1.46 % of Dhrystone |
| T71 | z486: wide shifter operand capture | clk_sys 0.324 ns worse |
| T72 | z486: registered 00/FF flags beside the load datum | no gain on two seeds |
| T74 | z486 area batch | fails the `pll_hdmi` guard on both draws |
| T78 | 5 ms keyboard release debounce | not needed, and above the 1 ms input precedent |
| T79 | CD audio ring of 4096 words instead of 6144 | slow microSD reads need the cover; see below |
| T106 | Pack the 256-colour palette into two M10K | rests on an unproven CRTC write contract, for one M10K |
| T108 | One shared engine for all `CLK_AUDIO` filter stages | does not fit the schedule; at most about 50 ALMs |

- **T67** would save 174, 187, 151 and 121 ALMs, in that order. If LABs are needed later, a chosen cut
  becomes a fork parameter with a bench for the non-default value.
- **T67, T71, T72 and T74** were priced on the CPU the six-stage core replaced.
- **T72** has a related cut for the GRCG datum, tag `archive/cpu-datum-flags`. Revisit it only if the
  GVRAM write port (C7) becomes the slowest path.
- **T79** saves 7 M10K but cuts the read-ahead cover from 10.4 to 7 sectors. The worst microSD reads take
  nearly half a second. See [`cdda-ring-depth.md`](../../todo/storage/cdda-ring-depth.md).
- **T108:** only stages A and B could merge. Stage C alone needs 1235 of 2560 clocks, and the volume
  stage uses its multiplier every clock.

## Obsolete or not a trade

These were priced on the CPU that the six-stage core replaced. Price a CPU change anew against the
cones in [`timing.md`](timing.md#the-cones).

| ID | Was about |
|---|---|
| T3 | TLB array in clocked memory; the current TLB reads from MLAB copies (`tb_pc9821_z486_tlb_window`) |
| T27 | Retiring at microcode loop tops |
| T30 | Another pipeline stage on the D2 decisions |
| T64 | Registered branch decision |
| T65 | Registered decode entry before the microcode ROM |
| T66 | Registered TLB/L1 hit before a direct load |
| T69 | Carry-save address add |
| T70 | Narrow shifter operand capture |
| T75 | Real-mode interrupt vector read through the L1 probe: 1 clock faster warm, boot golden 1 cycle longer |
| T96 | Packed microcode ROM and cache tags (fork branch `m10k-pack`) |

Others:

- **T4** (EGC operand buffers as simple dual-port memory): the plane-serial EGC's
  `S_FEED -> S_STEP_LO -> S_STEP_HI` pipeline reads three consecutive ring slots across two cycles, so
  `u_ebuf_e`/`u_ebuf_o` run as 32x32 simple dual-port M10Ks (-2 M10Ks, zero latency cost).
- **T11** (drop the `identify_cylinders` clamp in `pc9821_ata`) costs nothing and saves at most 4 ALMs.
  Do it when the file is next touched.
- **T38** (drop the unused HPS image slot 3) is obsolete: slot 3 carries the second hard disk.

Retired T-numbers, never reused: T13, T22, T29, T35, T44-T49, T51-T54, T62.
