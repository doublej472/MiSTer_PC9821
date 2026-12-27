# Repository layout

Where things are in the tree.

| path | what |
|---|---|
| `z486_mister.sv` | the top level (CONF_STR/OSD, hps_io, video/audio out, debug UART) |
| `z486_mister.qsf`, `.qpf` | Quartus project; the qsf ends in a block `build_profile.py` manages |
| `build_profile.py` | applies a build configuration (preset + overrides); generates the PLL and SDC |
| `src/z486/` | the 486 CPU: a plain copy of its fork (never edited here, see [`z486-local-patch.md`](z486-local-patch.md)) |
| `src/pc9821/` | the PC-98 core: system, I/O bus, memory map, CRTC/GDC/GRCG/EGC/PEGC, keyboard, mouse, ATA/ATAPI, FDC, DMA, PIC/PIT, calendar, audio, debug instruments |
| `src/opna/` | YM2608 sound: jt12/jt49/jt08, vendored from PC88_MiSTer (changed only in marked blocks) |
| `src/pcm86/` | the PC-9801-86 PCM block |
| `src/memory/` | the SDRAM controller and its requester bridges |
| `src/soc/`, `src/common/` | shared glue |
| `sys/` | the Template_MiSTer framework, byte-identical to upstream (frozen) |
| `rtl/` | the active configuration's generated PLL (git-ignored) |
| `tools/` | the everyday entry points: `build.py` (Quartus), `bench.py` (the Verilator benches), `worktree.py` (lanes) and `proc.py`, their shared helper; everything else sits in a folder by purpose |
| `tools/check/` | lint and the static contract, citation, vendoring and release-hygiene checks |
| `tools/formal/` | the SAT and equivalence proofs (`check_*_inv.py`, the interface-range contracts `check_*_contracts.py`, `check_seq_equiv.py`, the clock-domain proofs) and their shared harness |
| `tools/testing/` | bench tooling: the bench-contract check, mutation testing, Dhrystone and the X-lock benches |
| `tools/gen/` | generators of committed files: bench source lists, vectors, tables, the `todo/` index |
| `tools/fit/` | seed sweeps, remote fits, fit metrics and the checks that judge a fit |
| `tools/images/` | the firmware pack builder and checker and the disk, CD and floppy image converters; they run on a computer |
| `tools/mister/` | deploying to, driving, capturing from and regression-testing a MiSTer; `zclick.py` and `ztype.py` run ON it (uinput mouse/keyboard); nothing user-facing is installed on the card |
| `tools/debug/` | decoders and analysers of debug-UART captures and audio recordings |
| `tools/profile/` | the PLL and SDC templates the configuration is generated from, and the PLL's `pll_0002.qip` |
| `tools/timing/` | the path census and `pll_hdmi` placement scripts (`QUARTUS_POST_STA_TCL`) |
| `tools/equiv/` | yosys equivalence harnesses for value-identical rewrites (`tools/formal/check_micro_equiv.py`) |
| `tools/hwprobe/` | DOS probe programs that measure a real PC-9821 |
| `tools/xe10/` | the Linux probe-row runner for the reference Xe10, its row files, the conformance-suite driver `xe10conf.py`, the core-side runner `xe10core.py`, and `snd86/`, the PC-9801-86 kit |
| `tests/pc9821/` | Verilator benches, the integrated boot/userdisk/portharness tiers, the z486 suite runner; `diagnostic/` is the boot tiers' test ROM pack (original code, no NEC bytes) |
| `docs/` | `README.md`, the index; `CONTRIBUTING.md`, where a contributor starts |
| `docs/dev/` | the developer documents |
| `docs/user/` | the user guides README links: setup, OSD options, images, input, DOS and Windows 95, hardware, troubleshooting and known issues, the compatibility list |
| `docs/probes/` | raw captures from a real Xe10: the source of the hardware facts benches assert |
| `todo/`, `TODO.md` | the open-work list, one file per item under a theme directory (`todo/<theme>/<slug>.md`); `todo/README.md` is the generated index, `TODO.md` the short root index |

The repo root holds only `README.md`, `AGENTS.md`, `TODO.md`, `LICENSE`, `NOTICE`, `LICENSES/` (licence texts NOTICE names) and the build
files (`Makefile`, `build_profile.py`, the Quartus project, the top level, `backend.qip` and
`z486_mister.clk_sys_top_setup.tcl`, a minimal STA session). Build
output goes under `.build/` (Quartus, scratch) or `tests/pc9821/build/` (Verilator); both are
ignored. Put temporary files in `.build/<task>/` or an ignored `scratch/`, never in the tree.
