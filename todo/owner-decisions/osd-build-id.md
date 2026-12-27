# Build identification in the OSD.

- Status: **DECISION (OWNER)**
- Theme: owner-decisions

**Owner question:** choose the OSD's build identification: (a) the build date, the Template_MiSTer
convention, though a fit can then no longer be rebuilt from the source alone; (b) a release tag edited per
release, which keeps fits reproducible while a development build shows the last tag; or (c) none, with a report
naming the GitHub release. **Recommended:** (b). This is an OSD and reproducibility preference, which the policy
does not cover.

The OSD string ends with a bare `"V,v"` (`z486_mister.sv`), so neither a user nor a report can tell which
release runs. The framework's `sys/build_id.tcl` already writes `BUILD_DATE` to `build_id.v` before each
compile, but nothing includes it.

**Options:**

- (a) **The date,** the Template_MiSTer convention. The netlist then changes every day, so a fit can no longer
  be rebuilt from the source alone and seed sweeps carry a build date. The attribution hash of
  `tools/fit/check_fit.py` already excludes `build_id.v`.
- (b) **A release tag** in the string (`"V,v1.0"`), edited per release. Fits stay reproducible; a development
  build shows the last tag.
- (c) **None.** A report names the GitHub release.

**Done when:** (a) or (b) shows on a card (a screenshot in the regression),
`tools/check/check_osd_contract.py` and `tools/check/check_wiring.py` pass, and `docs/dev/fitting.md` or
`docs/dev/releasing.md` states the consequence; or (c) is recorded in `docs/dev/policies.md`.
