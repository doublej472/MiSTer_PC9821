# Fitting: seed sweeps, timing and area

How to run fits, how to judge them, and which fit may be deployed. The build itself is in
[`build.md`](build.md); where the critical paths are is in [`timing.md`](timing.md).

A "seed" is the fitter's random start. The same source gives a different placement, and a different timing
result, per seed. So every question about timing or area is asked over several seeds.

## Seed sweeps

**Bulk fits run on the fit host, not on a workstation.** Each Quartus container takes about 3.4 GB, and a
multi-seed sweep can exhaust the memory.

```sh
FIT_HOST=<ssh host> python3 tools/fit/remote_fit.py run --label X -- --profile base --seeds 1-6 --jobs 3
```

This fits the working tree, waits, fetches the results to `.build/remote-fit/<run-id>/` and prints the
ranking. Everything after `--` goes to `tools/fit/seed_sweep.py`.

A local sweep is only for a one-off when no host is reachable. Bound it and watch it:

```sh
FIT_SLOT_DIR=<dir> FIT_SLOT_MAX=3 python3 tools/fit/seed_sweep.py --profile base --count 6 --jobs 3
```

| `seed_sweep.py` option | does |
|---|---|
| `--count N`, `--seeds 1,5-8` | how many seeds, or which |
| `--dir DIR` | a fresh sweep directory |
| `--report` | only rank the finished seeds |
| `--restart-stale` | refit seeds of another source or profile; the old ones are kept as `seedNNN.stale-<time>` |
| `--retry-failed` | refit seeds whose verdict is `failed` |
| `--trust-existing` | accept summaries that carry no identity |
| `--slot-dir DIR`, `--slot-max N` | share a limit on concurrent fits (`FIT_SLOT_DIR`, `FIT_SLOT_MAX`) |
| `--slot-all`, `--max-load L` | also count other launchers' containers; wait on host load |

**What a seed records.** Each `seedNNN/` holds `output_files/` and a `summary.txt`, written last. The summary
has the clock margins and an identity hash of the configuration, the RTL source and the fit settings. A
re-run skips seeds whose identity matches and refuses (exit 1) when it finds another design's seeds.

**How the report ranks.** By clk_sys slack, among the seeds that pass the [deploy gates](#deploy-gates). It
exits nonzero when none does.

**Sharing a machine.** Fits run at the lowest CPU priority with idle I/O (`QUARTUS_NICE`, default 19;
0 = normal). `tools/build.py` refuses to start while a live build of the same tree owns `.build/quartus`.

### Keeping fit results

A seed's `output_files/` is the only record of that placement: the RBF, the SOF and every report. Clean the
`seedNNN/tree/` copies freely. Delete `output_files/` only in an occasional cleanup, when disk space runs
short, and only for fits that no longer matter. A fit still matters when it is:

- the bitstream on a test card, behind a public release, or the current release baseline;
- a fit of the current code, or a comparison that an open lane or todo item relies on;
- a placement that a document or todo item cites as evidence and that has not been re-measured since.

A fit of code older than the last merged structural change can go once its figures are recorded in the docs or
todo items. Keep a list of the directories removed.

## Fitting on another machine (`tools/fit/remote_fit.py`)

The host needs ssh with keys, python3, rsync and a container runtime (`--remote-env
CONTAINER_RUNTIME=docker`).

`run` copies the working tree to `~/fits/<run-id>/tree` on the host: tracked files as on disk, plus untracked
files under 1 MiB that are not ignored. It starts the sweep in its own session there, waits, and fetches the
whole sweep. Nothing is deleted on either side.

| command or option | does |
|---|---|
| `status`, `fetch`, `report`, `list` | act on a run; `--run-id` goes before the command (default: the last launch) |
| `run --no-wait` | launch and return |
| `run --slot-max N` | limit concurrent fits on the host, all containers counted (default 12) |
| `run --max-load L` | hold new fits above this load (default: the core count) |
| `run --min-other-setup`, `--min-positive`, `--min-seeds`, `--min-sdram-io` | the deploy gates, applied on the host and to the fetched report |
| `--shared-dir DIR` (before `run`; or `FIT_SHARED_DIR`) | use a network directory mounted at the same path on both machines |

The fetch fails on a partial transfer, and when a passed seed came back without its RBF or `sdram_io.txt`.

With `--shared-dir`, the run lives in `<dir>/<run-id>/` and nothing is copied back: `.build/remote-fit/<run-id>`
is a symlink to its sweep. `run` first checks that the host sees the same directory, and stops if not.

## Deploy gates

A bitstream goes on a card, or into a release, only when its seed passes all of these:

1. `pll_hdmi` setup slack at or above **-0.35 ns**.
2. SDRAM I/O slack at or above **0 ns** at every corner.
3. Not in the load-wedge class.
4. The load screen on each test card, with no wedge.

The report applies the first three. They protect against a "wedge": a load that leaves the MiSTer's HDMI
scaler stuck, so the card shows no valid picture and takes no screenshot, for any core, until it is
[cleared](mister-testing.md#screenshots).

### The `pll_hdmi` floor

**The framework `pll_hdmi` margin is a deploy gate.** The HDMI scaler and OSD are frozen framework logic, and
their worst slack varies with the seed.

- **Deploy floor: `other_setup >= -0.35 ns`.** `other_setup` in `metrics.json` is the worst framework clock,
  `pll_hdmi` in every fit of this tree. Aim for `>= 0`. A seed below the floor is never BEST, and a sweep with
  no seed above it fails. Ship below it only with the maintainer's sign-off and a hardware keymap smoke test.
- **The floor is not a wedge screen.** Seeds above it have wedged, so the load screen gates every deploy.
- **A `pll_hdmi` TNS below -5 ns is a caution.** One hardware-confirmed wedge is TNS -23.1, others -2.7 and 0.
  Prefer TNS 0; do not quote TNS as a proven mechanism.
- **Read the floor at the slow 100 C model**, as `metrics.json` does. The slow -40 C model is up to about 0.3 ns
  worse.

| option (`seed_sweep.py`, `remote_fit.py run`) | sets |
|---|---|
| `--min-other-setup NS` | the floor (default -0.35; `none` disables it) |
| `--min-positive` | accept only `pll_hdmi` above 0 |
| `--min-seeds N` | no verdict from fewer measured seeds |

`tools/build.py` writes the margin to `output_files/artifact-timing.json` beside the RBF, with the RBF's
sha256. `tools/mister/mister_load.sh` and `tools/mister/deploy_mister.sh` refuse an RBF below the floor, a
record they cannot parse, and a record whose `rbf_sha256` is another RBF's, unless `--allow-marginal-hdmi` is
passed. An RBF without that file, or a record without a margin, is unrecorded, not verified: the loader warns
and deploys it, and the margin is unknown.

### The SDRAM I/O gate

Every fit records the setup and hold slacks of the SDRAM pins at every timing corner
(`output_files/sdram_io.txt`). `--min-sdram-io NS` (default 0; `none` disables it) refuses a seed below it or
without the record. Why 0, and how the hardware window is measured: [`sdram-margin.md`](sdram-margin.md).

### The load screen

STA cannot predict a wedge, so a deployed RBF also passes a load screen: 10 loads on each of two cards, with
0 wedges in its 20 loads.

```sh
python3 tools/mister/mister_load_loop.py --build X=<rbf> --build B=<known-good rbf> \
    --loads 10 --block 1 --menu-every 2 --reboot-on-wedge --go
```

Run it on a card you may reboot, and run a candidate suspected of wedging there first. Each load is judged
twice:

- **The onset check** (`--onset SECONDS`, default 8) reads the scaler's frame header at `0x20000000` from the
  load. It passes when the header is present and its frame counter moves over the last second. No header is a
  wedge, and the tool measures k, how many 16-byte beats the frame is out of step. A header whose counter stands
  still is `frozen`, and fails.
- **The screenshot check** fails on a missing screenshot, a black frame, and a screenshot that could not be
  fetched.

Any failure fails that build (exit 1). What the result means:

- **It is a stability check, not a wedge-rate measurement.** A build that wedges on 2.5 % of loads still passes
  60 % of the time. Give a suspect build (a marginal `pll_hdmi`, or a wedge seen in use) `--loads 50` per card,
  which such a build passes 8 % of the time.
- **A regression run cannot replace it**: it loads a core only a few times.
- **A wedge is a verdict on the RBF loaded just before it**, which can be the previous item's, never on the card's
  uptime.

### The load-wedge class

**The signature is the global clock assignment** (fit.rpt, "Global & Other Fast Signals"). A seed is in the
class when all three hold:

| signal | global line |
|---|---|
| `h2f_user0_clk`, the scaler port's clock | GCLK9 |
| `h2f_rst_n` | GCLK10 |
| `FPGA_CLK2_50` | GCLK11 |

Of the seeds that went through a load screen, 11 of 16 in the class wedged on every load, and 0 of 28 outside it
ever did. The class appears at seeds 4 and 6 only, so it costs a sweep about a third of its seeds. `pll_hdmi`
slack does not separate its wedging seeds from its clean ones.

**The tools gate on it.** `tools/fit/fit_metrics.py` records `wedge_class` in `metrics.json` and
`artifact-timing.json`. `seed_sweep.py --report` never makes such a seed BEST (`--allow-wedge-class` lifts this,
only with a passed load screen). The deploy scripts refuse it without `--allow-marginal-hdmi`.

**The class is a signature, not a proven cause.** A seed outside it still needs the load screen. What is known of
the fault: the HPS SDRAM controller's port for the scaler stores every later write burst some beats out of step
([`tools/unwedge/README.md`](../../tools/unwedge/README.md)). Every path into and out of the port meets timing on
wedging and clean seeds alike, so the slip happens at or beyond the port, where STA does not see it. One wedge
outside the class, from a debug build loaded with no HDMI sink connected, and the open experiments are in
`todo/tooling/load-wedge-deploy-gate.md`.

## Timing and area facts

### Timing

- **Every build runs past timing closure.** `base` runs at 90 MHz (11.11 ns) with a clk_sys slack around -5.3 to
  -5.7 ns: STA alone would allow about 59-61 MHz. 95 MHz seeds run clean but closer to the margin, and 100 MHz
  depends on the seed. Past about -8 ns, a sweep's ranking is a shortlist for hardware testing, not a verdict.
- **Never quote a single fit.** Seeds of unchanged source spread by about 1 ns of worst slack and 30-50 LABs. A
  small timing or area question needs a seed sweep per side. Label a one-fit delta as such.
- **Judge a change on 6 seeds per side at least**, same profile and clock, both sides fitted in the same session on
  the same host. Accept it only if the mean and the worst `other_setup` are within 0.2 ns of the baseline, the count
  of seeds clearing the floor does not drop, and no new seed falls below it. Six seeds resolve a shift of about
  0.4-0.5 ns; make no smaller claim. `tools/fit/fit_matrix.py report --root DIR --baseline CELL` runs this check.
- **Fit against the real period.** Giving the fitter a looser or a tighter target than STA uses made both clk_sys and
  the `pll_hdmi` margin worse, in two 12-seed sweeps (`tim-relax-1300327c-20261123-155247`,
  `tim-over-834b54ef-20261123-175257`).
- **Register retiming is off** (`PHYSICAL_SYNTHESIS_REGISTER_RETIMING OFF` in every profile). It gains nothing on this
  design, and on one netlist it moved about 4,900 unchanged CPU registers and took the fit from about 40,000 to
  41,550 ALMs, where half the seeds did not fit (`rc-mt32-d243eada-20261204-121707`). `PRESERVE_REGISTER` on the CPU
  is no alternative: the design then does not fit.
- **A small logic change can move clk_sys by placement alone.** The device is about 97 % full, so extra logic moves the
  existing critical paths: a change of 56 ALUTs once cost 0.5 ns of mean slack with none of its logic on the worst
  paths. The remedy is the pipelining and area work in [`trade-candidates.md`](trade-candidates.md), not undoing a
  correct fix.

### Area

- **LABs bind, not ALMs.** A LAB holds about 9.2-9.5 ALMs in practice, so an ALM percentage overstates the headroom.
  The design is close to the device's 4,191 LABs.
- **A whole-design A&S A/B is not a price.** Resynthesis moves hundreds of ALMs on a change with no logic. Price a
  change module-alone with `tools/fit/res_exp_map.py`, both variants wired to real ports (an unwired instance is
  pruned). Or run the whole design with `NUM_PARALLEL_PROCESSORS 1`, and say so.
- **A fit's ALM total is two numbers; seeds average only one.** `tools/fit/fit_area.py compare --base ... --cand ...`
  splits it:
  - `map_alms` is the synthesis estimate, identical over every seed of one source.
  - `psyn_alms` is what the fitter adds. It moves by hundreds between neighbouring sources, the same way on every
    seed, so no seed count resolves a 100-200 ALM change in the total. LABs follow it.

  Read a cut's price from its own entities' rows, and its design-level effect from clk_sys and `pll_hdmi`.
- **Count flops, not declarations**: size a candidate from the fit's per-entity register count.
- **Moving flops into memory frees LABs.** Moving an M10K array into MLAB spends them.

### Memory inference and rewritten logic

No bench can see these traps. Keep the `map.rpt` RAM Summary row as the evidence that a memory inferred.

- A power-up value or a reset on the register that captures a memory read makes Quartus build the memory from LUTs.
- A read and a write of the same RAM in one `always` block reads as an asynchronous port and never infers. An
  asynchronous read cannot move to any memory.
- A tautological guard can let synthesis delete the logic it protects.

**A rewritten decode ships its proof**: a SAT proof over every free input bit, with planted errors it must catch
(`tools/formal/check_memmap_decode.py` is the pattern). Run it whenever the predicate's form changes.
