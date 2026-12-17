# Published-tree hygiene: attributions, internal labels and a check.

- Status: **WORK**
- Theme: tooling

`docs/dev/policies.md` ("Documentation and wording") bans attributions ("decided on <date>"), dated
decisions, history narration and internal labels in the published tree.
`tools/check/check_release_hygiene.py` checks only machine names (an untracked list) and home paths
(`HOME_RE`); nothing checks the rest. Residue, from `git grep` over the tracked tree at this
commit (the dates inside `docs/probes/` captures and their file names, a pinned upstream commit
and a deadline still ahead are facts and stay):
- `tools/check/check_osd_contract.py` (two messages that say "the owner").
- Benches, claim line, header and `tools/gen/gen_bench_sources.py` manifest entry (regenerated into
  `tests/pc9821/bench_sources.sh`) kept identical on ONE line: `tb_pc9821_pal256_equiv` ("the owner's decision,
  the pre-change behaviour"), `tb_pc9821_atapi_xe10_tur` ("the owner reports ... faulty
  (2026-11-12)"), `tb_pc9821_setup_osd`, `tb_pc9821_setup_record`, `tb_pc9821_cg_read_path:256`
  and `tb_pc9821_cg_window:205` ("the owner's Xe10 as found").
- Vendored `src/z486/tests/programs/*.asm` (`cr3_walk_race_fault.asm:12` "pending an owner",
  `pc98_a20_bit20.asm:4` "the owner's"): NOT editable here (AGENTS.md "The CPU: fork first");
  the cleanup is a fork commit, re-vendored as a plain copy.
    - Docs: `docs/dev/opna-vendoring.md` lines 41, 77, 106-107 (a quoted approval), 112 ("the
  timing-hygiene lane's"), 137, 282; `docs/dev/bios-setup.md`'s floppy-mode row and its "Before
  this field" sentence (history wording).
- Also dated or owner-worded lines in `tools/hwprobe/*` generators/READMEs, `tools/fit/`,
  `tools/check/check_powerup_init.py`, `tools/check/check_sdram_pins.py`, `tools/debug/decode_telemetry.py` and
  several benches (`git grep -nE '20[0-9]{2}-[0-9]{2}-[0-9]{2}'` over `src tests tools`): each is classified, not bulk-edited. False positives that must pass: the hardware
  sense of "owner" (`check_cpu_domain.py:268` `the owner lock releases`, `pc9821_gvram_arb`
  "in-flight owner", the EGC/GRCG owner mux, `OWNER` bench names), `todo/` and
  `AGENTS.md`/`TODO.md` ("an open owner decision" is the status-tag vocabulary), `docs/probes/`
  capture dates, `docs/dev/mister-testing.md:43` `shared card holds the owner's main core, its`
  (rule for a shared card). **Rewrite rule:** state the fact and its source or cite the rule
  that carries it (a trade row `docs/dev/trade-candidates.md Tnn`, an `item NN`, `docs/dev/policies.md`
  "Defaults favour running software", the capture file). Examples: the `dmaaddr` exception cites
  T89 and states "ld_addr is a data snapshot, not a clock enable" with no approval quote; "the
  owner's choice, 0 dB default" becomes "the 0 dB default is the unity level the CD-DA channel
  shipped at (docs/dev/policies.md)"; "the owner's Xe10 as found" becomes "the captured Xe10"; "the
  owner reports the drive is faulty (2026-11-12)" becomes the fact the capture supports (the
  drive's CHECK answers are not a trusted reference until a known-good drive is captured) with
  no person or date. A comment that is only history is deleted. Wording is neutral; no behaviour
  changes, so no RTL change except comment lines (a Quartus compile is still run for `src/`
  edits per AGENTS.md). **The check:** extend `tools/check/check_release_hygiene.py` (own `--selftest`
  cases, run unconditionally, not only when the names file exists) with (a) a dated attribution
  rule: an ISO date `20YY-MM-DD` on a line in a comment/claim/message context within the same
  line as `owner`, `maintainer`, `approved`, `accepted`, `decided`, `chose` or a quoted approval
  ("yes, go with"), and (b) an `owner'?s? (decision|choice|order|approval|report|ruling)` /
  `the owner (ran|reports|accepted|attached)` phrase rule, over every tracked text file, with an
  allowlist file `tools/hygiene_allow.txt` (path glob plus the exact allowed phrase, each entry
  with a one-line reason) for the false positives above and for `docs/probes/`, `todo/`,
  `AGENTS.md`, `TODO.md`, `docs/dev/policies.md` (the rule's own text). Whether `src/z486/` is
  scanned or allowlisted wholesale is `todo/owner-decisions/hygiene-vendored-cpu.md`. **Done
  when:** the inventory above is clean (or its remainder is allowlisted with reasons);
  `python3 tools/check/check_release_hygiene.py --selftest` has a case that FAILS on the pre-fix text
  (e.g. the quoted `dmaaddr` approval line and `// the owner's choice (2026-10-31)`) and passes
  on the reworded one, and a mutation that removes a rule makes `--selftest` fail; the run on
  the tree passes (exit 0 with the names file, 2 SKIP without, never a false pass);
  `python3 tools/gen/gen_bench_sources.py --check`, `tools/testing/check_tests.py` (claim on one line),
  `tools/check/check_osd_contract.py`, `build_profile.py --check` and `--selftest`, the benches whose
  claims moved (`python3 tools/bench.py <name>`, one per call), and a Quartus map for the `src/`
  comment edits all pass; the boot golden is unchanged (comments only). Expected values need no
  hardware source: this item changes wording, not behaviour.
