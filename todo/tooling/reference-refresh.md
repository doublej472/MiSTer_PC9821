# References: refresh the reference checkouts and re-check what they back.

- Status: **WORK**
- Theme: tooling

Expected values come from NP2kai, qemu-pc98, MAME / ymfm and ReC98 (`docs/dev/policies.md`). The local
checkouts are not updated on any schedule, and an upstream fix can change an expected value a bench quotes.

**Plan:** record each checkout's commit, update it, diff the files that benches and `file:NNN` citations name,
and re-derive any expected value whose source changed. `tools/check/check_ref_copies.py` and the citation checks
then run against the new trees.

**Done when:** each reference is at a recorded recent commit and every changed source behind a bench has been
re-checked.
