# EGC conformance suite v1.3: real-hardware captures

Results of `PC98_EGC_CONFORMANCE` v1.3 (`RUNALL.BAT`) on a real PC-9821 and on this core. They are the oracle
for the EGC's compare and colour-key path, replayed by `tb_pc9821_egc_compare` and `tb_pc9821_egc_regs`.

**The machine.** The folder name says Xe10, and the generated vectors call it a "PC-9821 V166". The suite's own
`MACHINE.TXT` was left blank, so no file here settles which it was.

## Files

`xe10/` is the real machine, the oracle. `mister/` is the same binaries on an earlier build of this core, whose
failures show what was missing then.

| File | What it covers |
|---|---|
| `EGCALL.CSV` | every group in one run |
| `EGCREAD.CSV` | read, compare, read shifter, colour key |
| `EGCWRITE.CSV` | write, ALU, `PLOAD_W`, write shifter, state |
| `EGCROP.CSV` | all 256 ternary ROPs |
| `EGCSHFT.CSV` | write shifter and length |
| `EGCQUIRK.CSV` | legacy and reserved registers |
| `*.RC`, `SUMMARY.TXT`, `FAILED.TXT` | the suite's verdicts |
| `README.TXT`, `FINGERPR.TXT` | the suite's own text |

The `EGC*.EXE` programs are third-party and not committed. Neither their developer notes nor their decoders were
distributed, so the meaning of each row comes from these CSVs, NP2kai and MAME.

## Reading a row

```
id,status,detail,aB,aR,aG,aI,eB,eR,eG,eI
```

`a*` are the four plane values read back; `e*` are the suite's expectation.

- **PASS** on the real machine is an oracle.
- **INFO** is a fingerprint, not an error and not an oracle.
- **FAIL** on both machines is not a core bug. `W50_CPU_H` is the only such row, and it is left alone.

The two sides give identical `EGCROP` (256 of 256 pass) and `EGCSHFT` (276 of 278 pass, 2 INFO) files, so ROP and
shifter arithmetic agree with the hardware.

## The vectors made from it

`tools/gen/gen_egc_compare_vectors.py` rebuilds each test's stimulus from the machine's answers and writes
`tests/pc9821/egc_xe10_vectors.svh`. Run it with `--check` after touching anything that feeds the vectors.

Of the 262 `EGCALL` rows the machine passes and the captured build fails, 241 are replayed there. Twelve more are covered
by separate sections:

- `RD02_PAT_S0` to `S3` in `tb_pc9821_egc_compare`: a `PLOAD_R` read latches the selected pattern plane only.
- `W00` and `W01` in `tb_pc9821_egc_regs`, section D.

Nine are not replayed, because the capture does not fix their stimulus: `CK02_M0`, `CK02_M1`, `CK02_D0`, `CK02_D1`,
`CK03_M_L`, `CK03_M_H`, `CK04_MASK`, `CK04_DST` and `RD22_PATSEL`.

Two things the columns show:

- Bit 13 alone enables the compare, also with the pattern source set to PAT (`RD22_PATSEL`).
- The `CK00`/`CK01` `*_DST` rows are a masked write done by software, `dst = (src & ~mask) | (data & mask)`, not a
  hardware overlay.

The cases with a rebuilt stimulus also run as Linux rows on the Xe10 (`tools/xe10/rows/egcconf.py`;
[`docs/dev/xe10-linux.md`](../../dev/xe10-linux.md#the-conformance-suites)).
