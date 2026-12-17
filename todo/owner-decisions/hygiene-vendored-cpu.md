# Release hygiene: is the vendored CPU tree scanned?

- Status: **DECISION (OWNER)**
- Theme: owner-decisions

`todo/tooling/published-tree-hygiene.md` plans
a hygiene check for dated attributions and owner-worded lines in every tracked text file (not
written yet: `tools/check/check_release_hygiene.py` checks only machine names and home paths).
`src/z486/` is a plain copy of the fork (AGENTS.md, "The CPU: fork first"), so its residue (the
dated review files under `src/z486/docs/`, comments in its tests and RTL) can only be cleaned by
a fork commit and a re-vendor. **Decision:** scan `src/z486/` (the fork is cleaned first, and
the check fails until it is re-vendored) or allowlist it wholesale (the fork's docs are out of
the check). **Done when:** the choice is recorded in the allowlist file `todo/tooling/published-tree-hygiene.md`'s check introduces
(proposed: `tools/hygiene_allow.txt`; an entry with its reason) or as a fork cleanup that `todo/tooling/published-tree-hygiene.md`'s check then covers.
