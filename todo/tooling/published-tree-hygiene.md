# Published-tree hygiene: attributions, internal labels and a check.

- Status: **WORK**
- Theme: tooling

`docs/dev/policies.md` ("Documentation and wording") bans attributions, dated decisions, history and internal
labels in the published tree. `tools/check/check_release_hygiene.py` checks only machine names and home paths.

**Left in the tree** (`src/z486/` apart, `todo/tooling/hygiene-vendored-cpu.md`):

- Owner wording in the claims of `tb_pc9821_pal256_equiv`, `tb_pc9821_atapi_xe10_tur`, `tb_pc9821_setup_osd`,
  `tb_pc9821_setup_record` and `tb_pc9821_cg_read_path` (header and `tools/gen/gen_bench_sources.py` alike,
  then regenerate), in comments of `tb_pc9821_cg_window`, `tb_pc9821_tv15k_video` and
  `tb_pc9821_opna_xe10_rows`, in two messages of `tools/check/check_osd_contract.py`, and in
  `tools/hwprobe/README.md` (kits 7-9), `tools/hwprobe/xe10t/README.md` and
  `tools/hwprobe/xe10t/sec_opna2.inc`.
- Dates that carry no fact: `sdram_sync_bench.svh`, `tb_pc9821_iobus`, `tb_pc9821_opna_xe10_rows`,
  `tb_pc9821_sdram_sync`, `xsds_128mbyte_sdram_model.sv`, `check_powerup_init.py`, `check_sdram_pins.py`,
  `check_z486_patch_diff.py`, `decode_telemetry.py`, `fit_metrics.py`, `sdshmoo_decode.py`, `mkkit1.py`,
  `sec_io.inc`, `sec_storage.inc`.

**Rewrite rule:** state the fact and its source, or cite the rule that carries it; "the owner's Xe10 as found"
becomes "the captured Xe10". Delete a comment that is only history. Capture dates, file names with dates, the
calendar benches' test dates and the upstream commit date in `docs/dev/opna-vendoring.md` stay.

**The check:** in `check_release_hygiene.py`, run always, (a) an ISO date on a line with owner, maintainer,
approved, accepted, decided or chose; (b) "owner's decision, choice, order, approval, report or ruling" and
"the owner ran, reports, accepted or attached". An allowlist, `tools/hygiene_allow.txt` (path glob, exact
phrase, reason), covers the hardware sense of "owner" (the GVRAM arbiter and its benches), `docs/probes/`,
`todo/`, `AGENTS.md`, `TODO.md`, `docs/dev/policies.md` and the shared-card rule in
`docs/dev/mister-testing.md`.

**Done when:** the list above is clean or allowlisted; `--selftest` fails on planted text of both kinds, such
as `// the owner's choice (2026-10-31)`, and when a rule is removed; the manifest, claim and OSD contract
checks pass; and a Quartus map covers any comment changed in `src/`.
