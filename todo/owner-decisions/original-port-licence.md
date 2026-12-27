# Licence of the original MiSTer port's surviving code.

- Status: **DECISION (OWNER)**
- Theme: owner-decisions

**Owner (2026-12-22):** held. The original core 'should' have been Apache-2.0, but that may have covered only the
z486 CPU; no action for now.

**Owner question:** for each file that holds the original port's code, choose (a) a licence or written grant
from the author (already asked); (b) rewriting the lines, which is small work except for `sdram.v`, which needs
the SDRAM gates and a fit sweep, and `z486_mister.sv`; or (c) shipping as now, with the status unsettled.
**Recommended:** (c) while the author answers; (b) for the small files (`uart_tx_V2.v`, the two SDRAM glue
modules, the INTA bridge and the build files) if no answer comes before the next release; and (a) for
`sdram.v` and `z486_mister.sv`. This is a legal question, which the policy does not cover.

Some files still hold code from nand2mario's z486_MiSTer port, which states no licence
(https://github.com/nand2mario/z486_MiSTer has no LICENSE file; his z486 CPU repository is Apache-2.0). The
project's Apache-2.0 grant covers only its own lines there. `NOTICE` part 5 lists the files as "licence to be
confirmed"; the maintainer has asked the author. It does not block a release.

**Surviving lines** (`git blame -w -M -C`): `z486_mister.sv` 614/1604 (also ao486 and Template ancestry,
GPL-2-or-later), `src/memory/sdram.v` 345/2315, `src/memory/split_sdram_backend.sv` 72/169,
`src/memory/sdram_sync_bridge.sv` 30/163, `src/common/uart_tx_V2.v` 83/100,
`src/pc9821/interrupts/pc9821_inta_bridge.sv` 0 by blame but 35 % of its 8-token shingles, `z486_mister.qsf`
84/156, `z486_mister.qpf` 2/2, `z486_mister.clk_sys_top_setup.tcl` 6/12, `backend.qip` 11/125,
`tools/profile/pll_0002.qip` 4/4, `Makefile` 7/45, `.gitignore` 23/97, `build_profile.py` 91/2617,
`tools/fit/fit_metrics.py` 5/303, `tools/check/check_sdram_pins.py` 3/166, `tools/profile/z486_mister.sdc.in`
(not measured).

**Options**, per file:

- (a) A licence or a written grant from the author. Any permissive licence, or GPL-2-or-later, can be recorded
  in `NOTICE`.
- (b) Rewrite the lines. The build files are a few generated lines each; `uart_tx_V2.v`, the two SDRAM glue
  modules and the INTA bridge are small; `sdram.v` needs the full SDRAM gates and a fit sweep;
  `z486_mister.sv` is the largest and stays GPL-2-or-later.
- (c) Ship as now, with the status unsettled.

Also open: where these files came from before the port (the SDRAM controller and the top level follow
MiSTer-devel code), and a licence statement from odiaboeeu for the game-port and MIDI wiring (11 lines of
`z486_mister.sv`).

**Done when:** every file has a confirmed licence in `NOTICE` part 5, with its source, or no surviving line;
and the "Licensing" paragraph of `docs/dev/pc9821-port-status.md` no longer cites this item.
