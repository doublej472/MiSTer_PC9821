# Dhrystone 2.1 numbers - the z486 CPU

The two exact Dhrystone gates, what each measures, and how the core compares with a real Xe10. A change
may move a gate, but must report the new value with per-change attribution.

| gate | command | exact value |
|---|---|---|
| CPU, idealised memory | `make -C src/z486/tests dhrystone JOBS=4` | **201346 cycles / 121837 instructions / CPI 1.653** |
| CPU on the core's SDRAM controller | `python3 tools/testing/dhrystone_real.py` | **235346 cycles** |

The first isolates the CPU: a memory or controller change does not move it. The second moves with both,
so a controller change is judged by it.

## The contract

The gate runs 200 iterations and counts everything: reset, init, the loop and validation. The run is
deterministic. The direct form, in `src/z486/tests/dhrystone/`:

```sh
python3 run_dhrystone.py --iters 200  --cycles 2000000
python3 run_dhrystone.py --iters 500  --cycles 2000000    # a second point, for the loop slope
```

`make -C src/z486/tests dhrystone-pc98` runs the same binary with the PC-98 memory-map template, which
is what the core instantiates. It also reads **201346 cycles**.

The loop is 568 instructions per iteration. For reference, a real 486 does about 680 Dhrystone/s/MHz,
or 0.387 DMIPS/MHz, with 1757 Dhrystone/s = 1 DMIPS.

## What the harness measures

The harness runs the bare `z486` on a fixed testbench clock with a behavioural memory model. It reads no
PLL, qsf or build-profile setting, so the result is the same in every profile. It is not a board
throughput number. Scaling it by the clock ignores the board's memory latency and I/O.

**The harness memory is faster than the board's** (`src/z486/tests/dhrystone/tb_dhrystone.sv`):

| access | harness | board, 90 MHz |
|---|---|---|
| first beat of a read | 5 cycles | about 8-9 cycles |
| one dword store | busy 3 cycles | busy 7 cycles |

## The second line: Dhrystone on the real controller

```sh
python3 tools/testing/dhrystone_real.py [--expect N]
```

This builds the fork's `tb_dhrystone.sv` with every memory access timed by the core's SDRAM backend
(90 MHz, CL2, ADQM=1, FAST_GRADE=0) against `tests/pc9821/sdram_chip_model.sv`, with its protocol, -7
AC and tREFI checks on. The binary is `dhrystone-pc98`'s.

- The count starts at the first accepted access, so the controller's 200 us power-up wait is not in it.
- The run makes 136 line reads and 25856 stores.
- The value is pinned in the tool (`PINNED`). `--expect N` checks another figure; `--expect 0` only
  reports.

## Where the number comes from

The vendored CPU is upstream z486's six-stage core plus the fork's PC-98 series
([`z486-local-patch.md`](z486-local-patch.md)). Each row is one CPU at `--iters 200`, 121837
instructions, with the core's two boot lines when it is vendored:

| CPU | cycles | CPI | real controller | boot golden | boot, real controller |
|---|---|---|---|---|---|
| upstream `283d04e` (wide-uop) + the fork's series | 215865 | 1.772 | 251306 | 1706045 | 1706058 |
| upstream `f150aef` (six-stage) alone | 201345 | 1.653 | - | - | - |
| `f150aef` + series, fork `00bc9d6` | 201362 | 1.653 | 235229 | 1706047 | 1706067 |
| the same series, fork `998bcb0` | 201345 | 1.653 | 235210 | 1706047 | 1706067 |
| fork `f8331ef`, `514cf42`, `c6bfa23` and `cf1ada8` | 201346 | 1.653 | 235211 | 1706055 | 1706068 |
| `cf1ada8`, refreshes three clocks earlier to keep 7812.5 ns | 201346 | 1.653 | 235346 | 1706055 | 1706063 |
| fork `a1d05b8` and `8fd4d86` (the gate values) | **201346** | 1.653 | **235346** | **1706047** | **1706063** |

The boot columns predate the VSYNC request at the end of the sync pulse, which moves both by the pulse:
the gates are now 1722164 and 1722180.

- The six-stage pipeline accounts for -14520 cycles.
- The series up to `00bc9d6` costs 17. `998bcb0` takes them back: the prefetch-alias check no longer
  flushes fetched code on a false match.
- The `f8331ef` row adds the I/O-ordering, map-refetch, REP single-step, snoop-read, expand-down and
  double-#SS fixes. A load now waits behind an IN or OUT.
- `a1d05b8` takes 8 cycles off the boot: LGDT and LIDT reach their operand sooner. With those two
  routines as before, the boot is 1706055 again.

## On the card, against a real Xe10

`tools/hwprobe/speed` (`SPEED`) runs the gate's Dhrystone objects and a set of timing loops, the same
binary on both machines; `speed_decode.py A B` gives the ratios. The machine is
`docs/probes/KIT2-XE10-SPEED.TXT`. The core is `docs/probes/core/SPEED-CORE-8b39fce8e-s1.TXT`, at CPU Speed
Full and CPU IO port timing Xe10 on the 90 MHz `base` profile.

| row | Xe10 | core | core speed / Xe10 |
|---|---|---|---|
| Dhrystone 2.1, 100000 iterations | 51,149 /s (29.1 DMIPS) | 79,942 /s (45.5 DMIPS) | 1.56x |
| `dec ecx / jnz` loop | 50.0 ns | 44.4 ns | 1.13x |
| 4 register ALU ops, net | 80.0 ns | 55.6 ns | 1.44x |
| `in al,dx` at 0x02 / 0xA0, net | 802 / 651 ns | 789 / 644 ns | equal |
| `rep movsd` / `rep stosd`, RAM | 15.2 / 41.1 MB/s | 31.3 / 50.2 MB/s | 2.1x / 1.2x |
| `rep lodsb`, RAM | 16.2 MB/s | 27.5 MB/s | 1.7x |
| `rep stos` to the blue plane, byte / word / dword | 7.05 / 14.1 / 14.4 MB/s | 6.9 / 13.9 / 14.4 MB/s | equal |
| `rep stosw` to text VRAM | 14.1 MB/s | 13.8 MB/s | equal |

Code bound by the CPU or RAM runs faster on the core. I/O and VRAM run at the machine's rate, within 2 %.
