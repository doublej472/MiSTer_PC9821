# Reset hygiene: what each reset clears, against the real machine.

- Status: **WORK**
- Theme: reverification

`tools/check/check_reset_coverage.py` proves every state register starts from a known value. It does not say
which reset clears it. The core has several: power-up, the OSD reset, the CPU reset through port 0xF0 (and the
warm-boot path the BIOS takes) and per-device software resets. A register cleared by the wrong one shows up as
state surviving a reboot, or as state a reboot should keep being lost.

**Plan:** list each module's reset input and what it clears; for each reset, compare against the reference
(NP2kai's reset handlers, MAME's `device_reset` versus `machine_reset`, Xe10 observations in `docs/probes/`).
Record findings as todo items with fail-first benches.

**Done when:** every module family has a recorded answer for each reset.
