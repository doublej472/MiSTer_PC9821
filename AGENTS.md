# AGENTS.md - working in this repository

A PC-9821 (NEC Xe10) core for MiSTer, built on the vendored z486 CPU. This page holds the rules and the
everyday commands. [`docs/README.md`](docs/README.md) indexes the rest; user guides are in `docs/user/`.

## Repository layout

- `z486_mister.sv` is the top level, `src/pc9821/` the PC-98 core, `tests/pc9821/` the benches, `tools/` the
  scripts. The full map is in [`docs/dev/layout.md`](docs/dev/layout.md).
- Build output goes under `.build/` or `tests/pc9821/build/`. Temporary files go in `.build/<task>/`.
- Open work is one file per item, `todo/<theme>/<slug>.md`, indexed in [`todo/README.md`](todo/README.md).
  After adding or closing one, run `python3 tools/gen/gen_todo_index.py`.

## Evidence: where expected values come from

Strongest first: real-hardware captures (`docs/probes/`), observations of the real machine, NP2kai, qemu-pc98,
MAME / ymfm, ReC98. Our own RTL and benches are never evidence
([details](docs/dev/policies.md#evidence-where-expected-values-come-from)).

## The rules that bind every change

The full text is in [`docs/dev/policies.md`](docs/dev/policies.md).

- **Match the Xe10** unless the behaviour is a quirk that would break games; timing may be faster only under
  CPU IO port timing `Fast`; `Xe10` matches, erring faster. Device timing has no mode yet: devices keep their
  current timing in both modes until a device-timing option after this release
  ([details](docs/dev/policies.md#behaviour)).
- **Fail-first benches.** A behavioural fix ships with a bench that fails before it and passes after, with
  expected values from the reference.
- **Pulses, strobes and one-shot events** follow
  [the single-cycle event rule](docs/dev/single-cycle-event-discipline.md). Read it before adding one.
- **Rates come from the device**, not from `clk_sys` counts.
- **Check what a register's read port returns**, not only what writes do.
- **One clamp in the audio sum**, at the authentic junction.
- **A module is correct over its ports' full range**, or declares a narrower one that an assertion and a
  producer-side proof hold.
- **A knob that changes constants is a compile-time parameter**, not a runtime mux.
- **A power-up value lives on an internal register**, never on an output-port initializer.
- **Comments carry only external facts**, cited and short. A `file:NNN` citation quotes its target.
- **Never reduce performance or add guest-visible latency** to meet timing. Raise the trade with the maintainer.
- **The boot golden is a canary** (`CYCLES used=1722164`): explain any change to it.
- **Generated files:** fix the generator, then regenerate.
- **OSD defaults run the most software.** Fixed design decisions are not reopened by a change.
- **SDRAM timings meet the slowest supported module** ([`docs/dev/sdram.md`](docs/dev/sdram.md)).
- **Never quote a single fit.** The `pll_hdmi` floor and load screen gate a deploy
  ([`docs/dev/fitting.md`](docs/dev/fitting.md#timing-and-area-facts)).
- **Docs are short and state the current design**, in neutral wording, with no history. README is for users only.
- **Licence:** our code is Apache-2.0. Anything taken from elsewhere keeps its licence and is listed in `NOTICE`.
- **Git:** name the paths you commit, never `git add -A`. No AI co-author or attribution lines.
- **Never search the whole filesystem** or a home directory. Report a missing file instead.

### Frozen and vendored trees

- `sys/` is byte-identical to Template_MiSTer. Never edit it.
- `src/opna/` is vendored. Change it only with a marked `LOCAL` block recorded in
  [`docs/dev/opna-vendoring.md`](docs/dev/opna-vendoring.md).

### The CPU: fork first

`src/z486/` is a plain copy of the z486 fork: never edit it here. Change the fork, pass its
`make -C tests test-release JOBS=4`, then re-vendor as [`docs/dev/z486-local-patch.md`](docs/dev/z486-local-patch.md)
describes. Push the fork only after a hardware run of a core that vendors the commit.

## Firmware pack (runtime inputs)

`make pack PC98_DUMPS=<dir>` builds the 1 MiB pack from the user's own dumps. Never commit a pack, a disk image or
a guest binary. The pack must hold the YM2608 rhythm ROM (`OPNA_ADPCM.ROM`): a zero-filled region is not silence,
it turns every drum into a loud sawtooth.

## Building

Verilator-clean is not Quartus-clean, so any RTL change needs a compile. Quartus runs in a container:

```
rm -rf .build/quartus && python3 build_profile.py base && \
  timeout 300 python3 tools/build.py --log .build/compile.log; grep -cE "^Error" .build/compile.log
```

Zero errors means it maps, not that it fits: see [`docs/dev/build.md`](docs/dev/build.md) and
[`docs/dev/fitting.md`](docs/dev/fitting.md).

## Gates (run before declaring a change done)

While working: `python3 tools/bench.py <name>`, or `--changed pc9821` for every bench your change touches. Before a
small merge: those benches, `python3 tools/check/check_lint.py`, `python3 tools/gen/gen_bench_sources.py --check` and
the static checks. Before a release, and after a large batch of merges: everything in
[`docs/dev/gates.md`](docs/dev/gates.md). Run heavy gates one at a time, each inside
`systemd-run --user --scope -p MemoryMax=16G -p MemorySwapMax=0`. A run that needs a booted machine can start from a
boot snapshot, `tests/pc9821/run_boot_snap.sh` ([`docs/dev/testing.md`](docs/dev/testing.md#snapshots-of-a-system-tier)).

A change the guest can see also passes `tools/mister/mister_regress.py --go` on a real MiSTer, on copies of disk
images, with the screenshots checked by eye ([`docs/dev/mister-testing.md`](docs/dev/mister-testing.md)). On a
release candidate, `tools/mister/gallery_diff.py` finds the gallery titles whose picture changed. Before a title's
failure is called a core bug, run it on the Xe10 from a `tools/hwprobe/keyscr/mkgamekit.py --tree` kit
([`docs/dev/xe10-linux.md`](docs/dev/xe10-linux.md)).

## Working with several agents (worktrees)

One writer per worktree, made with `tools/worktree.py new <name>`. Commit often, merge one lane at a time, and never
merge into a tree while a gate runs on it ([`docs/dev/lanes.md`](docs/dev/lanes.md)).

## Releases

Public `main` holds one squashed commit per release. The checklist is in
[`docs/dev/releasing.md`](docs/dev/releasing.md). Nothing is pushed without the maintainer's approval.
