# Build identification in the OSD.

- Status: **DECISION (OWNER)**
- Theme: owner-decisions

Now: CONF_STR ends with a bare
`"V,v"` (`z486_mister.sv:247` `"V,v"`, after `CONF_STR_MT32_INFO,`), so the OSD shows no
version and the shipped RBF is undated. The framework already generates the date: the Quartus
pre-flow script `sys/build_id.tcl` (wired by
`PRE_FLOW_SCRIPT_FILE "quartus_sh:sys/build_id.tcl"`, `sys/sys.tcl:216` `set_global_assignment -name PRE_FLOW_SCRIPT_FILE`)
writes `build_id.v` containing ``
`define BUILD_DATE "YYMMDD" `` (the day of the compile, git-ignored,
`.gitignore:43` `build_id.v`), but nothing in the tree includes it, so the macro is unused. A user or a report therefore cannot tell which release is running. **Options.** (a) Date: add `` `include
"build_id.v" `` to `z486_mister.sv` and make the last entry `"V,v",`BUILD_DATE`` (the
Template_MiSTer convention; `sys/` stays untouched). Cost: the CONF_STR constant changes with
every day a fit is started, so the same source gives a different netlist and a different
placement per day; `tools/fit/check_fit.py:49` `EXCLUDE_NAMES = (` already excludes `build_id.v`
from its attribution hash (`EXCLUDE_NAMES`), so the source hash stays stable, but a fit can no
longer be reproduced from the source alone and the seed-sweep numbers (`docs/dev/fitting.md`: ALM
and timing vary per source variant) are quoted for a build that cannot be rebuilt bit-identical.
(b) Release tag: a fixed string in the CONF_STR (`"V,v1.0"`), edited per release:
fit-deterministic, but a manual step in the release procedure and a lane or dev build shows the
last tag. (c) Unversioned: change nothing; `docs/dev/policies.md` records that the core is
unversioned and that a report names the release it runs (the GitHub release's name). Cost: no
on-screen identification. Not established here: whether the date field of the OSD version
string has any length limit beyond hps_io's `STRLEN` (it is the CONF_STR size).
**Decision:** (a), (b) or (c). **Done when:** (a)/(b): the OSD shows the chosen string on a card
(screenshot in the regression), `tools/check/check_osd_contract.py` and `check_wiring.py` pass, and
`docs/dev/fitting.md` states that the source hash excludes `build_id.v` and that fits of one source
differ by day (a seed sweep is quoted with its build date) or (b) that the tag is part of the
release procedure; (c): `docs/dev/policies.md` records the core as unversioned and names the
release's name as what a report quotes. No bench applies: the OSD string has no RTL
behaviour, so the check is the on-card screenshot and the contract scripts.
