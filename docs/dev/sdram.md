# Supported SDRAM modules, timing and DQM wiring

Which SDRAM modules the controller is built for, the timing it must meet, and how byte masks reach the
chips. Measuring the margin is in [`sdram-margin.md`](sdram-margin.md); how the pins are clocked is in
[`build.md`](build.md#sdram-io-registers).

## The supported set

The controller and the SDC's I/O model cover x16 parts, one chip per chip select, within these limits:

| | limit |
|---|---|
| CL2 clock period | 10 ns |
| tRCD, tRP | <= 21 ns |
| tRC | <= 68 ns |
| tWR | <= 15 ns |

That covers the Alliance AS4C32M16SB (-6 and -7 grades) and the Etron EM63B165TS-6SG, on single-chip 32
and 64 MB boards and dual-chip 128 MB boards. The AS4C32M16SB-7 itself needs tRC 63 ns and tWR 14 ns
(datasheet Rev 1.4, Table 16).

A part outside the set is excluded when supporting it would cost guest-visible cycles: x8 pairs such as
the AS4C64M8SD, -8 grades, and low-power parts rated below the clock. README and
[`user/setup.md`](../user/setup.md#what-you-need) state the set in user terms, without naming modules or
chip markings.

The EM63B165TS-6SG's own figures (Etron EM63B165 datasheet Rev 2.4, Table 16, -6 column): tRCD/tRP
18 ns, tRC/tRFC 60 ns, tRAS 42 ns, tWR 12 ns, tCK at least 10 ns at CL2, tAC 6 ns at CL2 and 5.4 ns at
CL3, tOH 2.5 ns, tIS 1.5 ns, tIH 0.8 ns.

## Timing rules

- **Every timing constant meets the slowest part of the set at every preset's clock**, converted from
  nanoseconds to cycles (`ceil(t / tCK)`), never one part's figure. tRCD and tRP are 21 ns (the
  AS4C32M16SB-7's): 2 cycles at 90 MHz, 3 at 100 MHz.
- **Every access's auto-precharge respects tRAS (42 ns).** See
  [below](#auto-precharge-and-tras). The SDRAM benches check every Table 16 limit of the -7 and -6 columns
  from nanoseconds at their own clock.
- **CL2 below 100 MHz, CL3 at 100 MHz and above** (`build_profile.py`; `sdram.v` `CAS_I`). 100 MHz is the
  AS4C32M16SB's shortest CL2 clock period (10 ns, both grades), and CL2 failed there on one of two boards
  ([`trade-candidates.md`](trade-candidates.md), T58). 95 MHz CL2 passed on both.
- **Margin is measured on hardware, not taken from the model.** The SDC's model gives the SDRAM_CLK
  phase. The working phase window on each test card decides whether a clock and phase ship. The target is
  at least 1 ns on each side of the shipped phase on every test card;
  [the measured window](sdram-margin.md#7-results) is at least 2.78 ns at 90 MHz.
- **A measured window belongs to one bitstream**, because the fitter places the DQ input delay chains
  differently per seed. Ship the seed that was hardware-tested.

### Resets

Only a lost clock (`pll_locked` low, which includes power-up) runs the 200 us power-up sequence. Every other reset
drops the requesters' work but lets the access in flight finish and close its row, and refresh continues while the
reset is held, so the memory keeps its contents (`tb_pc9821_sdram_warm_reset`).

### Auto-precharge and tRAS

The AS4C32M16SB datasheet (Rev 1.4) promises no tRAS lock-out for auto-precharge, so the controller guards
it. The implied precharge begins:

- one clock after a READ with auto-precharge at burst length 1: "any subsequent command cannot occur within
  a time delay of {tRP(min.) + burst length}";
- tWR after the data of a WRITE with auto-precharge: "{(burst length -1) + tWR + tRP(min.)}".

That tWR is the part's own minimum (14 ns at -7, 12 ns at -6), the earliest the precharge can begin. The
guard therefore uses it, and not the set's 15 ns bound. At 90 MHz no shipped access is delayed. At 120 MHz
a single-dword read waits one clock.

## DQM wiring

The MiSTer module has no separate DQM pins: the byte mask travels on address lines A[12:11]. The PEGC
packed-store path relies on this for masked byte writes (trade T23).

### The module

The 128 MB add-on (the "XSDS" board and compatibles) is two x16 chips of 64 MB, 2 x AS4C32M16SB or an
equivalent part:

| property | value |
|---|---|
| per chip | 4 banks x 8192 rows x 1024 columns x 16 bits |
| bus width | 16 bits (DQ[15:0]) |
| CKE | tied to VCC on the board (no power-down or self-refresh) |
| CS | one connector line `CS1`; `CS2 = ~CS1` through an on-board inverter |

Sources:

- the official schematic (`MiSTer-devel/Hardware_MiSTer`, `releases/sdram_xsds_3.0.pdf`), which connects
  both chips' `DQML`/`DQMH` to `A11`/`A12`;
- `birdybro/SDRAMsim_MiSTer`: `CONTROLLER_GUIDE.md`, and `xsds_128mbyte_sdram_model.sv`
  (`wire chip_ldqm = Addr[11]; wire chip_udqm = Addr[12];`);
- JTFRAME's `jtframe_sdram_bank_core.v`, whose `ADQM` mode is the same scheme.

### The per-command A[12:11] contract

| command | A[12:11] carries | notes |
|---|---|---|
| ACT | row bits A12/A11 | no data transfer, so DQM is don't-care |
| READ | `00` | DQM has a 2-clock output-mask latency; this core never masks reads |
| WRITE | byte mask `{UDQM, LDQM}` | 1 = mask; captured with the write data |
| PRE | don't-care | A10 = all banks |
| MRS | `00` | per the datasheet |

### The controller

`sdram.v` drives `SDRAM_DQML`/`DQMH` from `dqm_a`, a register twin of `a[12:11]`; a simulation assertion
holds the two equal every cycle. Through the 200 us power-up wait (`INIT`), `a` holds `13'h1800` and
`dqm_a` holds `2'b11` so DQM stays high until the Mode Register Set clears `A[12:11]` to `2'b00`
(AS4C32M16SB Rev 1.4, Note 11).

The top level always builds `ADQM = 1`, so every module the core runs on must carry the standard tie. A
partial store is then one masked WRITE, and the same-row gather sessions mask each slot the same way. With
`ADQM = 0` (the parameter's default, for a module without the tie) a partial write takes
`RMW_READ -> RMW_ACT -> WRITE`; an `ADQM = 0` gather reads all partial halves before writing any, so no
later entry may merge a partial half over a half an earlier entry in the same session already touched
(asserted by `gk_contract_adqm0` in simulation).

### Verification

- `tests/pc9821/sdram_chip_model.sv` ties `LDQM = A[11]` and `UDQM = A[12]`, and applies the mask on the
  WRITE command edge.
- `tb_pc9821_sdram_adqm` proves that a masked WRITE changes exactly the enabled bytes for every
  byte-enable pattern, and that the mask does not alias a row.
