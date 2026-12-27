# `mister_load.sh` and an RBF with no timing record.

- Status: **WORK**
- Theme: tooling

**Settled by `AGENTS.md` ("The `pll_hdmi` floor and load screen gate a deploy"): option (A).** With a warning
only, an RBF with no record can deploy past the floor, which is what (B) would keep.

The deploy gate (`hdmi_gate`, `tools/mister/mister_hdmi_gate.sh`) refuses a `pll_hdmi` margin below the floor,
an unreadable record and a record of another RBF. It only warns when `artifact-timing.json` is absent or has
no margin, and its selftest pins that. So a hand-copied or old RBF bypasses the gate, although a marginal
placement can wedge the HDMI scaler (`docs/dev/fitting.md`, the confirmed wedge at TNS -23.1).
`tools/build.py` writes the record on every build.

**Options:**

- (A) Refuse in both cases unless `--allow-marginal-hdmi` is given. An old or foreign RBF then needs the flag,
  and a sweep's RBF must be copied with its record. **Recommended.**
- (B) Keep the warning. The release procedure must then require the deploy log to show the margin line.

**Done when:** (A) both cases refuse, the flag overrides them, the three selftest cases ("no margin", "absent
file", "no setup value") are turned round first and fail before the change, and `docs/dev/fitting.md` states
the rule; or (B) `docs/dev/fitting.md` and `docs/dev/releasing.md` state it.
