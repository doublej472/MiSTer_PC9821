# Licence of the original MiSTer port's surviving code.

- Status: **DECISION (OWNER)**
- Theme: owner-decisions

The release
ships with `NOTICE` listing these files' licence as to be confirmed by their author, whom the
maintainer asks in parallel; not a release blocker, open until the author answers. These files
still carry code from nand2mario's z486_MiSTer port, which states no licence (the repository's
top-level listing at https://github.com/nand2mario/z486_MiSTer holds no LICENSE file and its
README has no licence text; nand2mario's z486 CPU repository is Apache-2.0); `NOTICE` (part 5)
lists them as "licence to be confirmed". Without a licence the default is all rights reserved,
so the project cannot relicense those lines. The project's own code is licensed under Apache-2.0
(root `LICENSE`); in these files that grant covers only the project's own contributions, not the
port's surviving lines, which this item still has to settle. Surviving share (lines by
`git blame -w -M -C`): `z486_mister.sv` 614/1604 (38 %; also ao486.sv/Template.sv ancestry,
GPL-2-or-later), `src/memory/sdram.v` 345/2315 (15 %), `src/memory/split_sdram_backend.sv`
72/169 (43 %), `src/memory/sdram_sync_bridge.sv` 30/163 (18 %), `src/common/uart_tx_V2.v`
83/100, `src/pc9821/interrupts/pc9821_inta_bridge.sv` 0 lines by blame but 35 % of its 8-token
shingles (renamed from `pic_inta_bridge.sv`, header text kept), `z486_mister.qsf` 84/156,
`z486_mister.qpf` 2/2, `z486_mister.clk_sys_top_setup.tcl` 6/12, `backend.qip` 11/125,
`tools/profile/pll_0002.qip` 4/4, `Makefile` 7/45, `.gitignore` 23/97, `build_profile.py` 91/2617 (3
%), `tools/profile/z486_mister.sdc.in` (renamed from the port's `z386_mister.sdc`, since
templated and largely rewritten; share not measured), `tools/fit/fit_metrics.py` 5/303,
`tools/check/check_sdram_pins.py` 3/166. None of the five RTL files except `z486_mister.sv` carries a
copyright or licence header of its own. **Options** (any combination, per file): (a) Ask
nand2mario to add a licence to z486_MiSTer (e.g. a GitHub issue or direct request). Cost: none
in code, but the answer is out of our hands. A permissive licence (Apache-2.0, MIT, BSD) lets
`NOTICE` part 5 record it or fold the lines into the project's grant; GPL-2-or-later is also
compatible with the GPL parts the bitstream carries (sys/, jt12) and is recordable the same way.
A written grant for these files specifically (issue comment, commit, email kept by the
maintainer) is enough without a repository-wide change. (b) Rewrite the surviving lines. Cost by
file: the small ones (`.qpf`, `.tcl`, `tools/profile/pll_0002.qip`, `.gitignore`, `Makefile`, `fit_metrics.py`,
`check_sdram_pins.py`, `build_profile.py`, the `.sdc.in`) are a few lines of generated or
boilerplate content each and can be re-derived from Quartus defaults/our generator;
`uart_tx_V2.v`, `sdram_sync_bridge.sv`, `split_sdram_backend.sv` and `pc9821_inta_bridge.sv` are
small modules that can be rewritten clean-room from their interface and the datasheet/spec;
`sdram.v` (345 lines survive) is the SDRAM controller, any rewrite touches the SDRAM timing
gates (real-controller boot golden, Dhrystone-real, `--min-sdram-io`, a fit sweep and the load
screen) and falls under the performance/latency policy; `z486_mister.sv` (614 lines, the top
level) is the largest and its ao486/Template ancestry stays GPL-2-or-later regardless. Rewrites
need a fresh Quartus compile, the gates in AGENTS.md and a card run. (c) Ship as now: `NOTICE`
part 5 states "licence to be confirmed". Cost: the grant is partial and the legal status of the
surviving lines stays unsettled. Still to do either way: trace the projects those files were
themselves copied from (many may predate the port; for example the SDRAM controller and
`z486_mister.sv` follow MiSTer-devel code) and confirm theirs; and the gameport/MIDI wiring
odiaboeeu contributed to the port (`NOTICE` part 5; 11 lines of `z486_mister.sv` by blame) needs
that contributor's licence statement in `NOTICE`, or the lines rewritten. **Done when:** every
listed file has a confirmed licence recorded in a `NOTICE` part-5 entry (with the source of the
confirmation) or no longer contains the port's code (re-measured with `git blame -w -M -C` and
the shingle check, 0 surviving lines, and removed from the part-5 list),
`docs/dev/pc9821-port-status.md`'s "Licensing" paragraph no longer cites this item, and
`python3 tools/check/check_release_hygiene.py` and `check_todo_split.py` pass. Until then a release
ships with these files listed in `NOTICE` as "licence to be confirmed".
