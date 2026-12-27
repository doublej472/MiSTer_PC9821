# CPUSUITE triage packs: same-binary runs on the core and the Xe10.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The triage2 pack (`tools/hwprobe/cpusuite/triage2`, built by `gen_cpusuite.py`) has run on neither machine.
The original triage pack has no core run; its z486 side comes from the fork's bench. Rows 1, 4 and 6 of
`todo/cpu/cpusuite-silicon.md` wait on them.

**Done when:** triage2 has run on the core, then the same binary on the Xe10; the original pack has run on the
core; and the captures are committed with the pack's identity in their BEGIN rows.
