# `mister_load.sh` and an RBF with no timing record.

- Status: **DECISION (OWNER)**
- Theme: owner-decisions

`hdmi_gate`
(`tools/mister/mister_hdmi_gate.sh`, called by both deploy paths: `tools/mister/mister_load.sh` as
`hdmi_gate output_files/artifact-timing.json "$RBF" || exit 1` just before the RBF is copied to
the card, and `tools/mister/deploy_mister.sh` (`make deploy`) just before it stages the RBF) refuses a below-floor margin, an unparsable record and a record
whose `rbf_sha256` is another RBF's, but returns 0 (deploys) in two cases: the file is absent
(`echo "  no $timing: this RBF's pll_hdmi margin is NOT recorded"` ... `return 0`) and the
record has no setup value (`records no pll_hdmi margin: cannot check it` ... `return 0`). The
`--selftest` pins both as passing (`"no margin must warn, not refuse"`,
`"absent file must warn"`, `"no setup value must warn, not refuse"`). `docs/dev/fitting.md` ("The
framework `pll_hdmi` margin is a deploy gate") states the same: such an RBF is "unrecorded, not
verified". So an RBF copied without its record, or a pre-guard build, bypasses the gate
AGENTS.md describes ("the `pll_hdmi` floor and load screen gate a deploy"), although a
below-floor placement can wedge the HDMI scaler on load (`docs/dev/fitting.md`: the one
hardware-confirmed wedge, TNS -23.1). `tools/build.py` writes the record through
`tools/fit/fit_metrics.py --write-artifact` on every build, so a locally built RBF always has one;
only a hand-copied or old RBF lacks it. The `--no-copy` and `--packs-only` paths do not reach
the gate (no RBF is deployed). Affected software: none; this is deploy tooling. **Options.** (A)
Refuse: both lenient branches print the error and `return 1` unless `--allow-marginal-hdmi` (the
existing escape, message "deploying it unchecked"). Cost: a deliberate deploy of an old or
foreign RBF needs the flag, and an RBF from a sweep must be
copied together with its `artifact-timing.json`. Gain: the gate has no silent
bypass. (B) Warn (today): no workflow cost, but the gate is advisory for any unrecorded RBF, so
`docs/dev/fitting.md` must say the gate covers recorded RBFs only and the release-candidate
procedure must require the deploy log to show a `pll_hdmi margin ... ns` line (the release
already needs the 10-load screen, which would catch a wedge, but only after the deploy).
Recommendation: A for the absent-file case; the no-margin-field case is the same class and
should refuse too. **Done when:** (A) both branches refuse without `--allow-marginal-hdmi` and
deploy with it, the three selftest cases above flip to "must be refused" with an added "the
escape must override" case for the absent file and the no-margin record,
`bash tools/mister/mister_load.sh --selftest` prints PASS (it fails before the change because the old
cases expect a pass), and the `docs/dev/fitting.md` sentence ("unrecorded, not verified") is
replaced by the refusal rule; or (B) `docs/dev/fitting.md` records warn as the rule and AGENTS.md's
Releases paragraph / the release-candidate procedure requires the deploy log to show the margin
line.
