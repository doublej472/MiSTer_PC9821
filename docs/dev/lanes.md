# Working with several agents: lanes

A lane is one line of parallel work in its own git worktree. This page is the workflow and its habits. The
integrator is whoever merges the lanes and runs the gates on the result.

```sh
python3 tools/worktree.py new <name>            # .worktrees/<name>, on branch lane/<name>
python3 tools/worktree.py status <name>
python3 tools/worktree.py diff <name>
python3 tools/worktree.py merge <name> --apply
python3 tools/worktree.py rm <name>
```

## In a lane

- One writer per worktree. Give each worker an explicit working directory, a deadline, and an absolute path
  for its report.
- **Commit incrementally**, before slow validation, naming the paths you mean.
- **Workers run focused checks**: the benches that build what they change (`python3 tools/bench.py <name>`, one
  name per call), `check_lint` and `gen_bench_sources --check`. The integrator runs the full battery and the
  Quartus fits.
- **Bound every heavy job's memory.** Run simulations, the battery, the boot golden, SAT proofs and Quartus maps
  inside `systemd-run --user --scope -p MemoryMax=<8-16>G -p MemorySwapMax=0`, one heavy job per lane at a time.
  Otherwise several lanes can exhaust the machine's memory, and every running session dies with it.
- **Keep every relevant fit's whole `output_files/`** ([which fits matter](fitting.md#keeping-fit-results)). Clean
  `tests/pc9821/build/` and the sweeps' `tree/` copies freely.
- Kill a runaway process by PID, and only if its working directory is inside your own worktree. Other lanes run
  binaries with the same names.
- A queued message does not interrupt a running tool call. A lane waiting on its own fit or bench is not hung.
- Exclude build trees from searches: `rg -g'!build' -g'!.build' <pattern>`. Never search the whole filesystem
  ([rule](policies.md#git-and-searching)).
- DOS files are CRLF and docs are UTF-8. Make an edit and its `git commit` separate steps.
- A lane that uses a MiSTer follows the [hardware-test rules](mister-testing.md#rules-for-testing-on-a-mister).

## Merging

- **Merge lanes one at a time, and never into a tree while a gate runs on it**: that voids the run.
- **A small lane merges on its basic gates**: every bench that builds what it changes, `check_lint`,
  `gen_bench_sources --check` and the [static checks](gates.md#static-checks).
- **The full gate runs per batch.** The full gate, a seed sweep and the card regression, its `boot-loop` item
  included, run on the merged head once a large batch of lanes has gathered. A release candidate is cut only from
  a merged head that passed them.
- **The full battery runs on the merged head**, because a later merge can leave another lane's bench stale.
- **`boot-loop` matters for BIOS-visible changes.** A port, a DIP/SETUP value or reset state can stop the BIOS
  booting the disk on some boots only, which no bench shows. A batch holding such a lane never skips
  `boot-loop` (`--boot-count 6`, [the runner](mister-testing.md#the-scripted-regression-runner)).
- **Conflicts cluster** in `pc9821_system.sv`, `pc9821_iobus.sv`, `pc9821_crtc.sv`, `z486_mister.sv`, the audio
  chain, the generated `todo/` index (`todo/README.md`, `TODO.md`) and `tools/gen/gen_bench_sources.py`. For
  generated files, take the union in the generator and regenerate.

## Splitting the work

- **Explore cheaply, implement carefully.** A survey lane (a cheaper model) measures, ranks and writes a spec
  ready to implement, without changing design files. An implementation lane (a stronger model) builds, tests and
  gates one chosen item.
- Lanes run continuously on area, timing and correctness. The integrator verifies each lane's claims, gates, fits,
  hardware-tests and merges it, then starts the next.
- **Clean up old lanes regularly.** Remove a worktree or `lane/*` branch once its work is merged, tracked as a
  `todo/` item, or known to be unneeded. Keep one whose state is unclear, and name it in a `todo/` item.
