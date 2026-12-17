# Citations into a path no tracked file matches pass `check_line_citations.py` silently.

- Status: **WORK**
- Theme: tooling

`tools/check/check_line_citations.py` resolves a cited path against the tracked files and skips one
that matches none as external (its docstring: "a path no tracked file matches is EXTERNAL and
skipped"). A citation into an in-repo file that was deleted or renamed therefore never fails: the
z486 re-vendor removed `address_unit.sv`, `data_unit.sv`, `interrupt_controller.sv`,
`paging_unit.sv` and `x87/x87_unit.sv`, and items citing them passed the gate. **Plan:** treat a
path under a repository directory (`src/`, `tests/`, `tools/`, `docs/`, `sys/`), or
a bare file name with an extension the tree uses (`.sv`, `.v`, `.py`, `.inc`, `.s`, `.md`) that
no external-reference marker (`EXTERNAL`) qualifies, as in-repo, and fail it when no tracked
file matches; keep the external references (NP2kai, MAME, qemu, ymfm, upstream paths) skipped.
**Done when:** the check fails on such a citation, `--selftest` plants a citation of a missing
`src/` file that must fail (and an external one that must still pass), and the tree passes
after its dead citations are re-pointed or reworded.
