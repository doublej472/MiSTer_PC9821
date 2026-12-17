# CPUSUITE triage packs: same-binary runs on the core and the Xe10.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The
triage2 pack (`tools/hwprobe/cpusuite/triage2`, built through `gen_cpusuite.py`) has run on
neither machine, and the original triage pack has no core run (its z486 side comes from the
fork's bench). `todo/owner-decisions/cpusuite-silicon.md` (rows 1, 4 and 6) waits on them. **Done when:** the triage2 pack
runs through CPUSUITE on the core, then the same binary on the Xe10, the original triage pack
runs on the core, and the captures are committed under `docs/probes/core/` and `docs/probes/`
with the pack's identity printed in their BEGIN rows.
